import CoreLocation
import Foundation
import MapKit
import Network
import UIKit

/// SakuSpoof's private activity log: what the phone saw while a location was simulated, sent to the owner's own
/// SakuSpoof server so a hold or trip can be understood afterwards. Always silent, never blocks, off in demo mode.
///
/// Positions: a fix is logged only if it was taken while a simulated location was running, and only once a later
/// status reply says that it still was. Nothing else here ever carries coordinates. No PINs, tokens or search text.
@MainActor
final class SpoofTelemetry: NSObject, CLLocationManagerDelegate {
    static let shared = SpoofTelemetry()

    private weak var store: SpoofStore?
    private let on = !Demo.isOn

    // MARK: queue

    private var lines: [Data] = []
    private var bytes = 0
    private var loaded = false
    private var flushing = false
    private var droppedWhileFlushing = 0
    private var nextTry = Date.distantPast
    private var failures = 0
    private var seq = 0
    private let run = String(UUID().uuidString.prefix(8))
    private var bgTask = UIBackgroundTaskIdentifier.invalid
    private let disk = DispatchQueue(label: "spoof.telemetry", qos: .utility)
    private static let cap = 2_000_000
    private static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("spoof-telemetry.jsonl")
    }()

    /// Record one event. Values: String, Int, Double, Bool; anything that can't be written is left out.
    func log(_ ev: String, _ fields: [String: Any?] = [:], at: Date = Date()) {
        guard on else { return }
        seq += 1
        var row: [String: Any] = ["ev": ev, "at": (at.timeIntervalSince1970 * 1000).rounded() / 1000, "run": run, "n": seq]
        for (k, v) in fields {
            switch v {
            case let s as String: row[k] = String(s.prefix(300))
            case let b as Bool: row[k] = b
            case let i as Int: row[k] = i
            case let d as Double: if d.isFinite { row[k] = d }
            default: break
            }
        }
        guard JSONSerialization.isValidJSONObject(row), let d = try? JSONSerialization.data(withJSONObject: row), d.count < 3500 else { return }
        append(d)
    }

    /// "API 502: ..." for the log.
    static func text(_ e: Error) -> String {
        if case APIError.server(let code, let m) = e { return "HTTP \(code): \(m)" }
        if e is APIError { return e.localizedDescription }
        let n = e as NSError
        return "\(n.domain) \(n.code): \(n.localizedDescription)"
    }

    /// A place's name; never a bare coordinate.
    static func name(_ s: String) -> String {
        s.isEmpty || s.range(of: #"^\s*-?\d+\.\d+"#, options: .regularExpression) != nil ? "unnamed point" : s
    }

    private func append(_ d: Data) {
        lines.append(d)
        bytes += d.count + 1
        if bytes > Self.cap {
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
            var u = url
            var v = URLResourceValues()
            v.isExcludedFromBackup = true
            try? u.setResourceValues(v)
        }
    }

    /// Sends what is queued. Never signs in, never shows anything; keeps the events on any failure.
    private func flush() async {
        guard on, loaded, !flushing, Date() >= nextTry, let store, store.gate == .open, !lines.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        for _ in 0..<8 {
            var n = 0, size = 0
            while n < lines.count, n < 400, size < 400_000 { size += lines[n].count; n += 1 }
            guard n > 0 else { break }
            let events = lines[0..<n].compactMap { try? JSONSerialization.jsonObject(with: $0) }
            droppedWhileFlushing = 0
            do {
                try await store.api.raw("POST", "api/telemetry", json: ["events": events], retry: false, timeout: 15)
            } catch APIError.server(let code, _) where code == 400 || code == 413 {
                // Unreadable to the server: it always would be. Drop this batch.
            } catch {
                failures += 1
                nextTry = Date().addingTimeInterval(min(300, 20 * pow(2, Double(min(failures, 4)))))
                return
            }
            failures = 0
            let gone = min(max(0, n - droppedWhileFlushing), lines.count)
            bytes -= lines[0..<gone].reduce(0) { $0 + $1.count + 1 }
            lines.removeFirst(gone)
            rewrite()
        }
    }

    // MARK: life

    /// Called once, when the store is made.
    func attach(_ s: SpoofStore) {
        guard on, store == nil else { return }
        store = s
        let url = Self.file
        disk.async { [weak self] in
            let old = ((try? Data(contentsOf: url)) ?? Data()).split(separator: 10).map { Data($0) }
                .filter { (try? JSONSerialization.jsonObject(with: $0)) is [String: Any] }
            Task { @MainActor in self?.restored(old) }
        }
        let nc = NotificationCenter.default
        func watch(_ n: Notification.Name, _ body: @escaping @MainActor (SpoofTelemetry) -> Void) {
            nc.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { body(self) } }
            }
        }
        watch(UIApplication.didBecomeActiveNotification) { $0.becameActive() }
        watch(UIApplication.willResignActiveNotification) { $0.phase("inactive"); $0.lastBeat = nil }
        watch(UIApplication.didEnterBackgroundNotification) { $0.backgrounded() }
        watch(UIApplication.protectedDataWillBecomeUnavailableNotification) { t in if t.simulating { t.log("lock", ["locked": true]) } }
        watch(UIApplication.protectedDataDidBecomeAvailableNotification) { t in if t.simulating { t.log("lock", ["locked": false]) } }

        path.pathUpdateHandler = { [weak self] p in
            let kind = p.status != .satisfied ? "none" : p.usesInterfaceType(.wifi) ? "wifi"
                : p.usesInterfaceType(.cellular) ? "cellular" : "other"
            let vpn = p.availableInterfaces.contains { $0.name.hasPrefix("utun") }
            Task { @MainActor in self?.network(kind, vpn) }
        }
        path.start(queue: .main)

        Task { @MainActor [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let self else { return }
                self.tick()
            }
        }
    }

    private func restored(_ old: [Data]) {
        lines = old + lines
        bytes = lines.reduce(0) { $0 + $1.count + 1 }
        loaded = true
        takeWidgetEvents()
        Task { await flush() }
    }

    private func tick() {
        guard UIApplication.shared.applicationState == .active else { return }
        // Nobody is polling the status any more (SakuSpoof was left): stop reading positions too.
        if let s = lastStatus, Date().timeIntervalSince(s) > 60, afterTask == nil { stopFixes() }
        Task { await flush() }
    }

    private func becameActive() {
        phase("active")
        takeWidgetEvents()
        nextTry = .distantPast
        startBeat()
        Task { await flush() }
    }

    private func backgrounded() {
        phase("background")
        stopFixes()
        if afterTask != nil { log("after_clear", ["note": "left the app before the checks finished"]) }
        afterTask?.cancel()
        afterTask = nil
        beat?.invalidate()
        beat = nil
        guard !lines.isEmpty, bgTask == .invalid else { return }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "spoof.telemetry") { [weak self] in
            MainActor.assumeIsolated { self?.endBackground() }
        }
        Task { await flush(); endBackground() }
    }

    private func endBackground() {
        guard bgTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTask)
        bgTask = .invalid
    }

    private func phase(_ p: String) { if simulating { log("phase", ["phase": p]) } }

    private func takeWidgetEvents() {
        guard on else { return }
        for e in WidgetLink.takeSpoofEvents() {
            log("widget", ["what": e["what"], "ok": e["ok"], "ms": e["ms"], "result": e["result"]],
                at: (e["at"] as? Double).map { Date(timeIntervalSince1970: $0) } ?? Date())
        }
    }

    // MARK: session

    private var lastSession: Date?
    private var seen = false

    /// SakuSpoof was opened on screen.
    func opened() {
        guard on else { return }
        seen = true
        startBeat()
        if let t = lastSession, Date().timeIntervalSince(t) < 1800 { return }
        lastSession = Date()
        let info = Bundle.main.infoDictionary ?? [:]
        var sys = utsname()
        uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let dev = UIDevice.current
        dev.isBatteryMonitoringEnabled = true
        let auth: String
        switch manager.authorizationStatus {
        case .notDetermined: auth = "not asked"
        case .denied: auth = "denied"
        case .restricted: auth = "restricted"
        case .authorizedAlways: auth = "always"
        case .authorizedWhenInUse: auth = "when in use"
        @unknown default: auth = "unknown"
        }
        log("session", ["app": info["CFBundleShortVersionString"] as? String, "build": info["CFBundleVersion"] as? String,
                        "ios": dev.systemVersion, "model": model, "low_power": ProcessInfo.processInfo.isLowPowerModeEnabled,
                        "battery": Double(dev.batteryLevel) < 0 ? nil : (Double(dev.batteryLevel) * 100).rounded(),
                        "charging": dev.batteryState == .charging || dev.batteryState == .full,
                        "location": auth, "precise": manager.accuracyAuthorization == .fullAccuracy,
                        "net": net, "vpn": vpnOn, "app_group": WidgetLink.groupAvailable,
                        "widget_linked": WidgetLink.readSpoofLink() != nil, "widget_rejected": WidgetLink.spoofRejected])
    }

    // MARK: network

    private let path = NWPathMonitor()
    private var net: String?
    private var vpnOn: Bool?

    private func network(_ kind: String, _ vpn: Bool) {
        guard kind != net || vpn != vpnOn else { return }
        let first = net == nil
        net = kind
        vpnOn = vpn
        if simulating, !first { log("network", ["net": kind, "vpn": vpn]) }
    }

    // MARK: hangs (main thread stuck over a second, while SakuSpoof has been opened)

    private var beat: Timer?
    private var lastBeat: TimeInterval?

    private func startBeat() {
        guard on, beat == nil, seen else { return }
        lastBeat = nil
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.beatNow() }
        }
        RunLoop.main.add(t, forMode: .common)
        beat = t
    }

    private func beatNow() {
        let now = ProcessInfo.processInfo.systemUptime
        if let l = lastBeat, now - l > 1.25, UIApplication.shared.applicationState == .active {
            log("hang", ["ms": Int((now - l) * 1000)])
        }
        lastBeat = UIApplication.shared.applicationState == .active ? now : nil
    }

    // MARK: what the status says

    private var simulating = false
    private var simKey: String?
    private var simSince = Date.distantFuture
    private var lastStatus: Date?
    private var shownHealth: String?
    private var pollFails = 0
    private var lastFailLogged = Date.distantPast
    private var isTrip = false

    func pollFailed(_ e: Error) {
        guard on else { return }
        pollFails += 1
        guard Date().timeIntervalSince(lastFailLogged) > 60 || pollFails == 1 else { return }
        lastFailLogged = Date()
        log("poll_fail", ["error": Self.text(e), "fails_in_a_row": pollFails, "net": net, "simulating": simulating])
    }

    /// Each status reply. `asked`: when the request left (a fix taken before that happened while it still ran).
    /// `fake`: where the simulated dot was until now.
    func status(_ s: SpoofStatus, active: Bool, asked: Date, fake: CLLocationCoordinate2D?) {
        guard on else { return }
        if pollFails > 0 { log("poll_ok", ["after_fails": pollFails]); pollFails = 0; lastFailLogged = .distantPast }
        lastStatus = Date()
        if let fake { lastFake = fake }
        let shown = "\(s.running)|\(s.health ?? "")|\(s.trip?.phase ?? "")|\(s.clear_ok == false)"
        if shown != shownHealth {
            shownHealth = shown
            log("status", ["running": s.running, "health": s.health, "phase": s.trip?.phase, "travel": s.trip?.travel,
                           "plan": s.trip?.plan_id, "clear_ok": s.clear_ok, "ended_why": s.ended_why,
                           "accepted_ago": s.seconds_since_accepted])
        }
        let key = "\(s.started ?? 0)|\(s.trip?.plan_id ?? "")"
        if active {
            isTrip = s.trip != nil && s.trip?.phase != "arrived"
            if !simulating || key != simKey { pending = []; simSince = Date() }
            simulating = true
            simKey = key
            let ok = pending.filter { $0.at <= asked }
            pending.removeAll { $0.at <= asked }
            for f in ok { log("fix", f.fields, at: f.at) }
            afterTask?.cancel()
            afterTask = nil
            startFixes()
        } else {
            let ended = simulating
            simulating = false
            simKey = nil
            stopFixes()
            if ended { afterClear() }
        }
    }

    func tripDrift(shown: Double, server: Double) {
        if abs(shown - server) > 3 { log("trip_drift", ["shown_t": (shown * 10).rounded() / 10, "server_t": server]) }
    }

    // MARK: positions

    private struct Fix { let at: Date; let fields: [String: Any?] }
    private var pending: [Fix] = []
    private var lastFix = Date.distantPast
    private var lastLocation: CLLocation?
    private var lastFake: CLLocationCoordinate2D?
    private var updating = false
    private var afterTask: Task<Void, Never>?
    private lazy var manager: CLLocationManager = {
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyBest
        return m
    }()

    /// Only if already allowed: this never asks.
    private var allowed: Bool {
        let a = manager.authorizationStatus
        return a == .authorizedWhenInUse || a == .authorizedAlways
    }

    private func startFixes() {
        guard on, !updating, allowed, UIApplication.shared.applicationState == .active else { return }
        updating = true
        manager.startUpdatingLocation()
    }

    /// Stops reading positions and forgets any not yet known to be simulated ones.
    func stopFixes() {
        pending = []
        if updating { manager.stopUpdatingLocation(); updating = false }
    }

    private func got(_ l: CLLocation) {
        lastLocation = l
        let now = Date(), age = now.timeIntervalSince(l.timestamp)
        guard simulating, afterTask == nil, l.timestamp >= simSince, age < 10,
              now.timeIntervalSince(lastFix) >= (isTrip ? 2 : 15) else { return }
        lastFix = now
        if pending.count > 200 { pending.removeFirst() }
        pending.append(Fix(at: l.timestamp, fields: [
            "lat": (l.coordinate.latitude * 1e6).rounded() / 1e6, "lon": (l.coordinate.longitude * 1e6).rounded() / 1e6,
            "speed": l.speed, "course": l.course, "hacc": l.horizontalAccuracy, "age": (age * 10).rounded() / 10,
            "simulated": l.sourceInformation?.isSimulatedBySoftware]))
    }

    /// Did the real location come back? Says how far from the simulated spot, never where.
    private func afterClear() {
        afterTask?.cancel()
        guard let spot = lastFake else { return }
        guard allowed else { log("after_clear", ["note": "no location permission"]); return }
        guard UIApplication.shared.applicationState == .active else { return }
        lastLocation = nil
        updating = true
        manager.startUpdatingLocation()
        let ended = Date()
        afterTask = Task { @MainActor [weak self] in
            for s in [5.0, 20, 60] {
                try? await Task.sleep(nanoseconds: UInt64(max(0, s - Date().timeIntervalSince(ended)) * 1e9))
                guard let self, !Task.isCancelled else { return }
                if let l = self.lastLocation {
                    let d = SpoofGeo.metres(l.coordinate, spot)
                    self.log("after_clear", ["after_s": Int(s), "still_fake": l.sourceInformation?.isSimulatedBySoftware,
                                             "dist_bucket": d < 100 ? "under 100 m" : d < 1000 ? "100 m-1 km" : "over 1 km",
                                             "age": Date().timeIntervalSince(l.timestamp).rounded()])
                } else {
                    self.log("after_clear", ["after_s": Int(s), "note": "no fix"])
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.afterTask = nil
            self.stopFixes()
            self.lastLocation = nil
            self.lastFake = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in self.got(l) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
