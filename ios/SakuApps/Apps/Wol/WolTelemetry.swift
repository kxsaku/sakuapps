import Foundation
import Network
import UIKit

/// SakuWoL's flight recorder on the phone: every tap, Face ID result, queued action, network change, send attempt,
/// server answer and job step the app saw, with the request_id that ties it to the server's own log lines
/// (~/.sakuwol/logs on docker-host, read with `wollog --phone`).
///
/// Events wait in a ring buffer on disk (survives the app being closed) and go to POST /api/telemetry in batches
/// whenever SakuWoL answers. Never blocks, never shows anything, off in demo mode. No PINs, tokens or cookies.
@MainActor
final class WolTelemetry {
    static let shared = WolTelemetry()

    struct Line: Identifiable, Equatable {
        let id: Int
        let at: Date
        let ev: String
        let text: String
        let tone: Tone
        static func == (a: Line, b: Line) -> Bool { a.id == b.id }
    }

    private weak var store: WolStore?
    private let on = !Demo.isOn
    private var lines: [Data] = []
    private var bytes = 0
    private var loaded = false
    private var flushing = false
    private var droppedWhileFlushing = 0
    private var nextTry = Date.distantPast
    private var failures = 0
    private var seq = 0
    let run = String(UUID().uuidString.prefix(8)).lowercased()
    private var bgTask = UIBackgroundTaskIdentifier.invalid
    private let disk = DispatchQueue(label: "wol.telemetry", qos: .utility)
    private static let cap = 1_500_000
    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("wol-telemetry.jsonl")
    }()

    /// The most recent events, for the in-app Activity log ("This phone").
    private(set) var recent: [Line] = []

    /// Events waiting to be sent.
    var queued: Int { lines.count }

    /// Record one event. Values: String, Int, Double, Bool; anything else is left out.
    func log(_ ev: String, _ fields: [String: Any?] = [:], at: Date = Date()) {
        seq += 1
        var row: [String: Any] = ["ev": ev, "at": (at.timeIntervalSince1970 * 1000).rounded() / 1000, "run": run, "n": seq]
        var shown: [String] = []
        for (k, v) in fields.sorted(by: { $0.key < $1.key }) {
            switch v {
            case let s as String: row[k] = String(s.prefix(300)); shown.append("\(k)=\(s.prefix(60))")
            case let b as Bool: row[k] = b; shown.append("\(k)=\(b)")
            case let i as Int: row[k] = i; shown.append("\(k)=\(i)")
            case let d as Double: if d.isFinite { row[k] = d; shown.append("\(k)=\((d * 100).rounded() / 100)") }
            default: break
            }
        }
        let bad = ev == "error" || ((fields["ok"] ?? nil) as? Bool) == false || ev == "outbox_expired" || ev == "live_drop"
        recent.insert(Line(id: seq, at: at, ev: ev, text: shown.joined(separator: "  "), tone: bad ? .bad : .neutral), at: 0)
        if recent.count > 300 { recent.removeLast(recent.count - 300) }
        guard on else { return }
        guard JSONSerialization.isValidJSONObject(row), let d = try? JSONSerialization.data(withJSONObject: row), d.count < 3500 else { return }
        append(d)
    }

    /// "HTTP 409: busy" for the log.
    static func text(_ e: Error) -> String {
        if case APIError.server(let code, let m) = e { return "HTTP \(code): \(m)" }
        if e is APIError { return e.localizedDescription }
        let n = e as NSError
        return "\(n.domain) \(n.code): \(n.localizedDescription)"
    }

    private func append(_ d: Data) {
        lines.append(d)
        bytes += d.count + 1
        if bytes > Self.cap {
            // Ring buffer: drop the oldest tenth.
            var n = 0, freed = 0
            while n < lines.count, freed < Self.cap / 10 { freed += lines[n].count + 1; n += 1 }
            lines.removeFirst(n)
            bytes -= freed
            if flushing { droppedWhileFlushing += n }
            rewrite()
            return
        }
        let url = Self.file
        disk.async {
            let out = d + Data([10])
            if let h = try? FileHandle(forWritingTo: url) {
                defer { try? h.close() }
                _ = try? h.seekToEnd()
                try? h.write(contentsOf: out)
            } else {
                try? out.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                var u = url
                var v = URLResourceValues()
                v.isExcludedFromBackup = true
                try? u.setResourceValues(v)
            }
        }
    }

    private func rewrite() {
        guard loaded else { return }
        let all = lines, url = Self.file
        disk.async {
            if all.isEmpty { try? FileManager.default.removeItem(at: url); return }
            var out = Data()
            for l in all { out.append(l); out.append(10) }
            try? out.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Sends what is queued, in batches. Never signs in, never shows anything; keeps the events on any failure.
    func flush() async {
        guard on, loaded, !flushing, Date() >= nextTry, let store, store.gate == .open, store.reach == .direct, !lines.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        for _ in 0..<8 {
            var n = 0, size = 0
            while n < lines.count, n < 400, size < 400_000 { size += lines[n].count; n += 1 }
            guard n > 0 else { break }
            let events = lines[0..<n].compactMap { try? JSONSerialization.jsonObject(with: $0) }
            droppedWhileFlushing = 0
            do {
                let (_, http) = try await store.call("POST", "api/telemetry", json: ["events": events], timeout: 15, retryAuth: false, quiet: true)
                if http.statusCode == 400 || http.statusCode == 413 {
                    // Unreadable to the server: it always would be. Drop this batch.
                } else if !(200..<300).contains(http.statusCode) {
                    throw APIError.server(status: http.statusCode, message: "telemetry")
                }
            } catch {
                failures += 1
                nextTry = Date().addingTimeInterval(min(300, 15 * pow(2, Double(min(failures, 4)))))
                return
            }
            failures = 0
            let gone = min(max(0, n - droppedWhileFlushing), lines.count)
            bytes -= lines[0..<gone].reduce(0) { $0 + $1.count + 1 }
            lines.removeFirst(gone)
            rewrite()
        }
    }

    /// Called once, when the store is made.
    func attach(_ s: WolStore) {
        store = s
        guard on else { loaded = true; return }
        let url = Self.file
        disk.async { [weak self] in
            let old = ((try? Data(contentsOf: url)) ?? Data()).split(separator: 10).map { Data($0) }
                .filter { (try? JSONSerialization.jsonObject(with: $0)) is [String: Any] }
            Task { @MainActor in self?.restored(old) }
        }
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.nextTry = .distantPast; self?.kick() }
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.backgrounded() }
        }
    }

    private func restored(_ old: [Data]) {
        lines = old + lines
        bytes = lines.reduce(0) { $0 + $1.count + 1 }
        loaded = true
        kick()
    }

    func kick() { Task { await flush() } }

    private func backgrounded() {
        guard on, !lines.isEmpty, bgTask == .invalid else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "wol.telemetry") { [weak self] in
            MainActor.assumeIsolated { self?.endBackground() }
        }
        Task { await flush(); endBackground() }
    }

    private func endBackground() {
        guard bgTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTask)
        bgTask = .invalid
    }

    /// Once per app launch, when SakuWoL first opens.
    private var sessionLogged = false
    func session(reach: String) {
        guard !sessionLogged else { return }
        sessionLogged = true
        let info = Bundle.main.infoDictionary ?? [:]
        var sys = utsname()
        uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        log("session", ["app": info["CFBundleShortVersionString"] as? String, "build": info["CFBundleVersion"] as? String,
                        "ios": UIDevice.current.systemVersion, "model": model, "reach": reach,
                        "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled,
                        "widget_linked": WidgetLink.readWolLink() != nil])
    }
}

// MARK: - Network path

/// Wraps NWPathMonitor: tells the store when the phone has no network at all, and when a network came back.
@MainActor
final class WolPath {
    static let shared = WolPath()
    private let monitor = NWPathMonitor()
    private(set) var satisfied = true
    private(set) var kind = "unknown"
    private(set) var vpn = false
    private var started = false
    var onChange: (@MainActor (_ satisfied: Bool, _ kind: String, _ vpn: Bool) -> Void)?

    func start() {
        guard !started, !Demo.isOn else { return }
        started = true
        monitor.pathUpdateHandler = { [weak self] p in
            let ok = p.status == .satisfied
            let kind = !ok ? "none" : p.usesInterfaceType(.wifi) ? "wifi" : p.usesInterfaceType(.cellular) ? "cellular"
                : p.usesInterfaceType(.wiredEthernet) ? "wired" : "other"
            let vpn = p.availableInterfaces.contains { $0.name.hasPrefix("utun") || $0.name.hasPrefix("ipsec") }
            Task { @MainActor in
                guard let self else { return }
                let changed = ok != self.satisfied || kind != self.kind || vpn != self.vpn
                self.satisfied = ok
                self.kind = kind
                self.vpn = vpn
                if changed { self.onChange?(ok, kind, vpn) }
            }
        }
        monitor.start(queue: .main)
    }
}
