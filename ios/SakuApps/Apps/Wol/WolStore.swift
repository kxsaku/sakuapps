import LocalAuthentication
import SwiftUI
import UIKit
import WidgetKit

/// SakuWoL: turn the home machines on and off. Server: ~/sakuwol (Flask behind Caddy :9573 on docker-host), which
/// owns every action once it has it: a phone that loses its connection mid-action never leaves a job half done.
///
/// Connection rules (phone side):
/// - Every power action gets a request_id when it is tapped and keeps it on every retry; the server answers a
///   repeat with the original job, so a retry after a lost reply never runs anything twice.
/// - No connection: the action waits in a persistent outbox (survives the app closing) and is sent when SakuWoL
///   answers again. Wakes wait up to 15 min, shutdowns and other destructive actions 2 min (the server refuses
///   older ones too).
/// - SakuWoL down (its host is off): wakes go through the backup path on the Pi, nothing else is offered.
/// - Live state: one long-poll (GET /api/live) while SakuWoL is on screen and the app is active; nothing else polls.
@MainActor
final class WolStore: ObservableObject {
    static let host = "sakuwol.saku.local"
    static let origin = "https://\(WolStore.host):9573"
    let api = APIClient(base: URL(string: WolStore.origin + "/")!)
    let toaster = Toaster()

    enum Gate: Equatable {
        case checking, enterPin, createPin, setupCode, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }

    /// How the phone reaches SakuWoL right now.
    enum Reach: Equatable {
        case unknown
        /// SakuWoL answers.
        case direct
        /// SakuWoL does not answer, the Pi's backup wake path does (wake only).
        case relay
        /// There is a network, but neither answers (off home Wi-Fi without Tailscale, or the server is off).
        case serverDown(String)
        /// The phone has no network at all.
        case noInternet

        var word: String {
            switch self {
            case .unknown: return "Connecting"
            case .direct: return "Live"
            case .relay: return "Backup path"
            case .serverDown: return "Server not answering"
            case .noInternet: return "No connection"
            }
        }
        var tone: Tone {
            switch self {
            case .direct: return .ok
            case .relay: return .warn
            case .unknown: return .neutral
            case .serverDown, .noInternet: return .bad
            }
        }
        var isDirect: Bool { self == .direct }
        var key: String {
            switch self {
            case .unknown: return "unknown"
            case .direct: return "direct"
            case .relay: return "relay"
            case .serverDown: return "server_down"
            case .noInternet: return "no_internet"
            }
        }
    }

    @Published var gate: Gate = .checking
    @Published private(set) var reach: Reach = .unknown
    @Published private(set) var hosts: [WolHost] = []
    @Published private(set) var updatedAt: Date?
    /// False while the machines on screen come from the last run (kept on disk), before the first fresh reply.
    @Published private(set) var fresh = false
    @Published private(set) var ups: [WolUPS] = []
    @Published private(set) var upsLoaded = false
    @Published private(set) var jobs: [String: WolJob] = [:]
    @Published private(set) var tracked: [WolTracked] = []
    @Published private(set) var outbox: [WolIntent] = []
    @Published private(set) var vms: [WolVM] = []
    @Published private(set) var vmsLoaded = false
    @Published private(set) var vmsError: String?
    @Published private(set) var events: [WolEvent] = []
    @Published private(set) var eventsLoaded = false
    @Published private(set) var schedules: [WolSchedule] = []
    @Published private(set) var schedulesLoaded = false
    @Published private(set) var logs: [WolLogLine] = []
    @Published private(set) var logsLoaded = false
    @Published private(set) var logsError: String?
    @Published private(set) var relay: WolRelayConfig?
    /// Host ids (and "group", VM names) with a send in flight: their buttons wait (no double taps).
    @Published private(set) var sending: Set<String> = []
    /// The host whose detail sheet a deep link asked for.
    @Published var openHost: String?
    /// Practice mode: every action is sent with dry_run, so the server shows the commands and runs nothing.
    @Published var dryRun = UserDefaults.standard.bool(forKey: "wol.dryRun") {
        didSet { UserDefaults.standard.set(dryRun, forKey: "wol.dryRun") }
    }

    private static let pinKey = "wol.pin"
    private static let widgetTokenKey = "wol.widget.token"
    private static let relayKey = "wol.relay"
    static let hostsPath = "api/hosts"
    static let upsPath = "api/ups"
    private let flight = SingleFlight()
    private var lastRefresh: Date?
    private var version = 0
    private var etag: String?
    private var liveSupported = true
    private var widgetSignature: String?
    private var widgetLinking = false
    private var outboxTask: Task<Void, Never>?
    private var jobsTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    /// The long-poll in flight (cancelled when the network path changes).
    private var liveTask: Task<Bool, Error>?
    private var lastProbe = Date.distantPast
    private var lastUPS = Date.distantPast
    private var lastVMs = Date.distantPast
    private var watchers = 0
    /// Demo screens only: the connection state to show, whatever the demo server says.
    private var demoReach: Reach?

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
        if let r: WolHostsReply = api.peek(Self.hostsPath) {
            hosts = r.hosts
            updatedAt = api.snapshotAge(Self.hostsPath).map { Date().addingTimeInterval(-$0) }
        }
        if let u: WolUPSReply = api.peek(Self.upsPath) { ups = u.ups; upsLoaded = true }
        if !hosts.isEmpty, Keychain.get(Self.pinKey) != nil { gate = .open }
        relay = Keychain.get(Self.relayKey).flatMap { try? JSONDecoder().decode(WolRelayConfig.self, from: Data($0.utf8)) }
        WolTelemetry.shared.attach(self)
        restoreQueue()
        WolPath.shared.onChange = { [weak self] ok, kind, vpn in self?.pathChanged(ok, kind, vpn) }
        WolPath.shared.start()
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        }
        WolDemo.prepare(self)
    }

    // MARK: derived

    func host(_ id: String) -> WolHost? { hosts.first { $0.id == id } }
    var onCount: Int { hosts.filter(\.countsOn).count }
    var mainUPS: WolUPS? { ups.first { $0.onBattery } ?? ups.first }

    /// A job running on this host right now (a timer still waiting to fire does not count: the card shows its
    /// countdown and Cancel instead).
    func activeJob(for id: String) -> WolJob? {
        for t in tracked where !t.finished && t.hosts.contains(id) {
            if let j = jobs[t.id] { if !j.isOver && j.state != "waiting" { return j } else { continue } }
            return WolJob(id: t.id, kind: "host", action: t.action, hosts: t.hosts, state: "running")
        }
        return jobs.values.first { !$0.isOver && $0.state != "waiting" && $0.hosts.contains(id) }
    }

    /// The newest job for this host, finished or not (detail sheet steps).
    func latestJob(for id: String) -> WolJob? {
        let mine = tracked.filter { $0.hosts.contains(id) }.sorted { $0.started > $1.started }
        for t in mine { if let j = jobs[t.id] { return j } }
        return nil
    }

    func queued(for id: String) -> WolIntent? { outbox.first { $0.target == id || $0.hosts.contains(id) } }

    /// Buttons for this host wait while something is already happening to it.
    func isBusy(_ id: String) -> Bool {
        // An old item that is only being checked ("did it arrive?") does not hold the buttons: the server's own
        // busy / already-off checks cover a new tap.
        sending.contains(id) || activeJob(for: id) != nil
            || (queued(for: id).map { $0.state != .expired && $0.state != .failed && !$0.checking } ?? false)
    }

    var relayUsable: Bool { reach == .relay && relay != nil }

    func relayCanWake(_ h: WolHost) -> Bool {
        guard let relay, h.capabilities.wake || h.wake_via == "pi-relay" else { return false }
        return relay.allows(h.id)
    }

    // MARK: sign-in

    func enter() async {
        WolTelemetry.shared.session(reach: reach.key)
        WolTelemetry.shared.log("open", ["reach": reach.key, "outbox": outbox.count])
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 4 { return }
            await refreshOpen()
        } else {
            await start()
        }
    }

    func start() async {
        await flight.run { [weak self] in await self?.startNow() }
    }

    private func startNow() async {
        let optimistic = gate == .open
        if !optimistic { gate = .checking }
        do {
            struct S: Decodable {
                let pin_set: Bool?
                let logged_in: Bool?
                let unlocked: Bool?
            }
            let (data, http) = try await call("GET", "api/auth/status", timeout: 12, retryAuth: false)
            guard (200..<300).contains(http.statusCode) else { throw APIError.server(status: http.statusCode, message: "Error \(http.statusCode)") }
            let s = try api.decodeJSON(data, as: S.self)
            if s.logged_in == true || s.unlocked == true { await opened(); return }
            if s.pin_set == false {
                // Demo screen `wol.setup` shows the setup-code step that follows choosing the first PIN.
                gate = Demo.isOn && Demo.screen == "wol.setup" ? .setupCode : .createPin
                return
            }
            if Keychain.get(Self.pinKey) != nil, (try? await reauthenticate()) != nil { await opened(); return }
            if gate != .enterPin { gate = .enterPin }
        } catch is CancellationError {
        } catch {
            if optimistic { return }                      // keep showing the last machines; the banner says why
            if !hosts.isEmpty || relay != nil {
                // Never signed in this run, but this phone has used SakuWoL before: show the kept machines (and
                // the backup wake path) instead of a dead end.
                withAnimation(Motion.standard) { gate = .open }
                return
            }
            gate = .unreachable(error.localizedDescription)
        }
    }

    private func opened() async {
        if gate != .open { withAnimation(Motion.standard) { gate = .open } }
        await refreshOpen()
        await linkWidget()
        await loadRelayConfig()
        kickOutbox()
    }

    func refreshOpen() async {
        lastRefresh = Date()
        async let a: Void = refreshHosts()
        async let b: Void = refreshUPS()
        _ = await (a, b)
    }

    private func reauthenticate() async throws {
        guard let pin = Keychain.get(Self.pinKey) else {
            if hosts.isEmpty { gate = .enterPin }
            throw APIError.unauthorized
        }
        let (_, http) = try await call("POST", "api/auth/login", json: ["pin": pin], timeout: 15, retryAuth: false)
        if http.statusCode == 401 || http.statusCode == 400 {
            Keychain.set(nil, for: Self.pinKey)
            gate = .enterPin
            WolTelemetry.shared.log("auth", ["result": "saved PIN refused"])
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else { throw APIError.server(status: http.statusCode, message: "Sign-in failed (\(http.statusCode))") }
        WolTelemetry.shared.log("auth", ["result": "signed in again"])
    }

    /// The PIN chosen on the create screen, kept only until the server's setup code is entered.
    private var pendingPin: String?

    func submitPin(_ pin: String, creating: Bool) async -> String? {
        do {
            let (data, http) = try await call("POST", creating ? "api/auth/set-pin" : "api/auth/login", json: ["pin": pin],
                                              timeout: 15, retryAuth: false)
            if http.statusCode == 401 { return "Wrong PIN" }
            // First PIN: the server sends a setup code to this phone so nobody else on the network can pick the PIN.
            if creating, http.statusCode == 403, Self.errorCode(data) == "setup_code_required" {
                pendingPin = pin
                WolTelemetry.shared.log("auth", ["result": "setup code requested"])
                withAnimation(Motion.standard) { gate = .setupCode }
                return nil
            }
            guard (200..<300).contains(http.statusCode) else { return Self.message(data) ?? "Error \(http.statusCode)" }
            Keychain.set(pin, for: Self.pinKey)
            await opened()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func submitSetupCode(_ code: String) async -> String? {
        guard let pin = pendingPin else { gate = .createPin; return "Choose your PIN again" }
        do {
            let (data, http) = try await call("POST", "api/auth/set-pin", json: ["pin": pin, "setup_code": code],
                                              timeout: 15, retryAuth: false)
            if (200..<300).contains(http.statusCode) {
                pendingPin = nil
                Keychain.set(pin, for: Self.pinKey)
                WolTelemetry.shared.log("auth", ["result": "pin set with setup code"])
                await opened()
                return nil
            }
            switch Self.errorCode(data) {
            case "bad_setup_code": return "That code is wrong"
            case "setup_code_required": return "That code expired. A new one was sent."
            default: return Self.message(data) ?? "Error \(http.statusCode)"
            }
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        _ = try? await call("POST", "api/auth/logout", timeout: 10, retryAuth: false)
        Keychain.set(nil, for: Self.pinKey)
        Keychain.set(nil, for: Self.widgetTokenKey)
        api.forgetSnapshots()
        WidgetLink.clearWolLink()
        hosts = []
        gate = .enterPin
    }

    // MARK: requests

    /// Every SakuWoL call goes through here: one X-Request-ID per call, the session cookie, one silent sign-in on a
    /// 401, and the connection state updated from what happened. Returns any HTTP status (callers decide);
    /// throws only for no reply at all.
    func call(_ method: String, _ path: String, json: Any? = nil, rid: String = UUID().uuidString.lowercased(),
              timeout: TimeInterval = 20, headers: [String: String] = [:], retryAuth: Bool = true,
              quiet: Bool = false) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: api.url(path))
        req.timeoutInterval = timeout
        req.httpMethod = method
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        req.setValue(rid, forHTTPHeaderField: "X-Request-ID")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await api.session.data(for: req)
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch let e as URLError {
            if !quiet { serverFailed(e) }
            throw APIError.offline(APIClient.describe(e))
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError.offline("No reply") }
        serverAnswered()
        if http.statusCode == 401, retryAuth {
            try await reauthenticate()
            return try await call(method, path, json: json, rid: rid, timeout: timeout, headers: headers, retryAuth: false, quiet: quiet)
        }
        return (data, http)
    }

    /// GET + decode, 2xx only.
    func fetch<T: Decodable>(_ path: String, as type: T.Type = T.self, timeout: TimeInterval = 20) async throws -> T {
        let (data, http) = try await call("GET", path, timeout: timeout)
        if http.statusCode == 401 { throw APIError.unauthorized }
        guard (200..<300).contains(http.statusCode) else {
            throw APIError.server(status: http.statusCode, message: Self.message(data) ?? "Error \(http.statusCode)")
        }
        return try api.decodeJSON(data, as: T.self)
    }

    static func message(_ data: Data) -> String? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (o["message"] as? String) ?? (o["error"] as? String)
    }
    static func errorCode(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
    }

    // MARK: connection

    private func serverAnswered() {
        guard reach != .direct, demoReach == nil else { return }
        let was = reach
        withAnimation(Motion.standard) { reach = .direct }
        WolTelemetry.shared.log("reach", ["from": was.key, "to": "direct"])
        WolTelemetry.shared.kick()
        kickOutbox()
        kickJobs()
        if was != .unknown, gate == .open { Task { await loadRelayConfig() } }
    }

    private func serverFailed(_ e: URLError) {
        if !WolPath.shared.satisfied || e.code == .notConnectedToInternet {
            setReach(.noInternet)
            return
        }
        probeSoon()
    }

    private func setReach(_ r: Reach) {
        guard r != reach else { return }
        let was = reach
        withAnimation(Motion.standard) { reach = r }
        WolTelemetry.shared.log("reach", ["from": was.key, "to": r.key])
    }

    private func pathChanged(_ ok: Bool, _ kind: String, _ vpn: Bool) {
        WolTelemetry.shared.log("network", ["ok": ok, "net": kind, "vpn": vpn])
        // The open long-poll rode the old network: drop it; watch() reconnects on the new one right away.
        liveTask?.cancel()
        if !ok { setReach(.noInternet); return }
        // A network came back (or changed): find out at once whether SakuWoL answers.
        probeSoon(force: true)
    }

    private func becameActive() {
        guard !Demo.isOn else { return }
        if reach != .direct { probeSoon(force: true) }
        kickOutbox()
        kickJobs()
    }

    /// Is SakuWoL there? If not, is the backup path? One check at a time, at most every few seconds.
    func probeSoon(force: Bool = false) {
        guard !Demo.isOn, probeTask == nil else { return }
        if !force, Date().timeIntervalSince(lastProbe) < 4 { return }
        probeTask = Task { @MainActor [weak self] in
            await self?.probe()
            self?.probeTask = nil
        }
    }

    private func probe() async {
        lastProbe = Date()
        if !WolPath.shared.satisfied { setReach(.noInternet); return }
        var why = "SakuWoL did not answer"
        do {
            let (_, http) = try await call("GET", "api/auth/status", timeout: 6, retryAuth: false, quiet: true)
            if http.statusCode < 500 { return }                      // serverAnswered() already set .direct
            why = "SakuWoL answered \(http.statusCode)"
        } catch is CancellationError {
            return
        } catch {
            why = error.localizedDescription
        }
        if await relayHealthy() { setReach(.relay); return }
        setReach(WolPath.shared.satisfied ? .serverDown(why) : .noInternet)
    }

    // MARK: live status

    /// Runs while SakuWoL is on screen and the app is active (cancelled by the caller's task otherwise).
    /// One long-poll at a time: a cheap request about every 25 s when nothing changes, an instant reply when
    /// something does. UPS every 30 s; nothing else.
    func watch() async {
        guard !Demo.isOn else { return }
        watchers += 1
        defer { watchers -= 1 }
        var failures = 0
        var connected = false
        while !Task.isCancelled {
            if gate != .open { try? await Task.sleep(nanoseconds: 1_000_000_000); continue }
            if Date().timeIntervalSince(lastUPS) > 30 { Task { await refreshUPS() } }
            do {
                if liveSupported {
                    // The long-poll runs in its own task so a network switch (Wi-Fi <-> cellular, Tailscale up/down)
                    // can drop it at once: its old connection would otherwise hang until the 40 s timeout.
                    let t = Task { @MainActor [weak self] () throws -> Bool in try await self?.liveOnce() ?? false }
                    liveTask = t
                    let changed: Bool
                    do {
                        changed = try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
                        liveTask = nil
                    } catch is CancellationError where !Task.isCancelled {
                        liveTask = nil
                        WolTelemetry.shared.log("live_reconnect", ["why": "network changed"])
                        connected = false
                        continue
                    }
                    if !connected { connected = true; WolTelemetry.shared.log("live_connect", ["version": version]) }
                    if !changed && Task.isCancelled { break }
                } else {
                    await refreshHosts()
                    let fast = tracked.contains { !$0.finished } || hosts.contains(where: \.isMoving)
                    try? await Task.sleep(nanoseconds: fast ? 2_000_000_000 : 5_000_000_000)
                }
                failures = 0
            } catch is CancellationError {
                break
            } catch {
                if connected { connected = false; WolTelemetry.shared.log("live_drop", ["error": WolTelemetry.text(error)]) }
                failures += 1
                // Back off: 2, 4, 8, 15, 15... s. The path monitor and foregrounding retry sooner on their own.
                let wait = min(15.0, pow(2, Double(min(failures, 4))))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    /// One long-poll. True when the state changed.
    private func liveOnce() async throws -> Bool {
        let (data, http) = try await call("GET", "api/live?since=\(version)&wait=25", timeout: 40)
        switch http.statusCode {
        case 304:
            return false
        case 200..<300:
            let r = try api.decodeJSON(data, as: WolLiveReply.self)
            if let v = r.version { version = v }
            if let hs = r.hosts { applyHosts(hs, updated: r.updated_at?.date) } else { await refreshHosts() }
            if let u = r.ups { applyUPS(u) }
            if let js = r.jobs { for j in js { mergeJob(j) } }
            return true
        case 404:
            liveSupported = false
            WolTelemetry.shared.log("live_unsupported", [:])
            return false
        case 401:
            throw APIError.unauthorized
        default:
            throw APIError.server(status: http.statusCode, message: Self.message(data) ?? "Error \(http.statusCode)")
        }
    }

    func refreshHosts() async {
        do {
            var h: [String: String] = [:]
            if let etag, !hosts.isEmpty { h["If-None-Match"] = etag }
            let (data, http) = try await call("GET", Self.hostsPath, timeout: 20, headers: h)
            if http.statusCode == 304 { fresh = true; return }
            guard (200..<300).contains(http.statusCode) else { return }
            etag = http.value(forHTTPHeaderField: "ETag")
            let r = try api.decodeJSON(data, as: WolHostsReply.self)
            api.remember(Self.hostsPath, data: data)
            applyHosts(r.hosts, updated: r.updated_at?.date, remember: false)
        } catch is CancellationError {
        } catch {}
    }

    private func applyHosts(_ new: [WolHost], updated: Date?, remember: Bool = true) {
        let before = Dictionary(hosts.map { ($0.id, $0.state) }, uniquingKeysWith: { a, _ in a })
        if new != hosts {
            // Only state changes move things; numbers (ping, uptime) update in place.
            let moved = new.map(\.id) != hosts.map(\.id) || new.contains { before[$0.id] != $0.state }
            if moved { withAnimation(Motion.standard) { hosts = new } } else { hosts = new }
        }
        for h in new where before[h.id] != nil && before[h.id] != h.state {
            WolTelemetry.shared.log("state_seen", ["host": h.id, "from": before[h.id] ?? "", "to": h.state])
        }
        updatedAt = updated ?? Date()
        if !fresh { fresh = true }
        if remember, let d = try? JSONEncoder().encode(WolHostsReply(hosts: new, updated_at: updated.map { WolStamp($0) })) {
            api.remember(Self.hostsPath, data: d)
        }
        nudgeWidget()
    }

    func refreshUPS() async {
        lastUPS = Date()
        do {
            let (data, http) = try await call("GET", Self.upsPath, timeout: 15)
            guard (200..<300).contains(http.statusCode) else { return }
            let r = try api.decodeJSON(data, as: WolUPSReply.self)
            api.remember(Self.upsPath, data: data)
            applyUPS(r.ups)
        } catch {}
    }

    private func applyUPS(_ u: [WolUPS]) {
        if u != ups { withAnimation(Motion.standard) { ups = u } }
        upsLoaded = true
    }

    // MARK: actions

    /// Face ID (or the passcode) before anything destructive. Always true in demo mode.
    func confirmWithFaceID(_ reason: String) async -> Bool {
        if Demo.isOn { return true }
        let ctx = LAContext()
        ctx.localizedFallbackTitle = "Use Passcode"
        let t0 = Date()
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            WolTelemetry.shared.log("faceid", ["ok": ok, "reason": reason, "ms": Int(Date().timeIntervalSince(t0) * 1000)])
            return ok
        } catch {
            WolTelemetry.shared.log("faceid", ["ok": false, "reason": reason, "error": WolTelemetry.text(error)])
            return false
        }
    }

    /// One machine. The caller has already done Face ID / the typed confirm for destructive actions.
    func power(_ h: WolHost, _ action: WolAction, delay: Int? = nil, confirm: String? = nil) async {
        guard !sending.contains(h.id) else { return }
        // State-aware: nothing to do (the server checks too).
        if action == .wake, h.isOn { toaster.show("\(h.name) is already on", tone: .ok); return }
        if action.destructive, h.power == .off { toaster.show("\(h.name) is already off"); return }
        let label = delay.map { "\(action.title) \(h.name) in \(WolFormat.duration(Double($0)) ?? "")" } ?? "\(action.title) \(h.name)"
        let intent = WolIntent(id: UUID().uuidString.lowercased(), kind: "host", target: h.id, hosts: [h.id], action: action.rawValue,
                               delay_s: delay, confirm: confirm, label: label, requestedAt: Date(), dryRun: dryRun)
        WolTelemetry.shared.log("action_tap", ["request_id": intent.id, "host": h.id, "action": action.rawValue,
                                               "delay_s": delay, "reach": reach.key, "protected": h.protected])
        // SakuWoL is down: a wake can still go out through the Pi.
        if action == .wake, reach == .relay || reach.key == "server_down", relayCanWake(h) {
            if await wakeViaRelay(h, rid: intent.id) { return }
        }
        await submit(intent)
    }

    /// Several machines in the plan's order (All on / All off).
    func group(_ action: String, hosts ids: [String], confirm: String?) async -> String? {
        let intent = WolIntent(id: UUID().uuidString.lowercased(), kind: "group", target: "group", hosts: ids, action: action,
                               delay_s: nil, confirm: confirm,
                               label: action == "wake" ? "Wake \(ids.count) machines" : "Shut down \(ids.count) machines",
                               requestedAt: Date(), dryRun: dryRun)
        WolTelemetry.shared.log("action_tap", ["request_id": intent.id, "group": ids.joined(separator: ","), "action": action, "reach": reach.key])
        if action == "wake", reach == .relay || reach.key == "server_down", relay != nil {
            var sent = 0
            // One request id per machine: the relay answers a repeated id with the first reply, so a shared id would
            // wake only the first machine.
            for id in ids { if let h = host(id), relayCanWake(h), await wakeViaRelay(h, rid: "\(intent.id)-\(id)", quiet: true) { sent += 1 } }
            if sent > 0 { toaster.show("Wake sent to \(sent) through the Pi", tone: .warn); return nil }
        }
        return await submit(intent)
    }

    func vmPower(_ vm: WolVM, _ action: String, confirm: String?) async {
        let word = action == "start" ? "Start" : action == "save" ? "Save" : "Shut down"
        let intent = WolIntent(id: UUID().uuidString.lowercased(), kind: "vm", target: vm.name, hosts: [], action: action, delay_s: nil,
                               confirm: confirm, label: "\(word) \(vm.name)", requestedAt: Date(), dryRun: dryRun)
        WolTelemetry.shared.log("action_tap", ["request_id": intent.id, "vm": vm.name, "action": action, "reach": reach.key])
        await submit(intent)
    }

    /// Into the outbox first (so a closed app or a lost reply keeps it), then one send right away.
    @discardableResult
    private func submit(_ intent: WolIntent) async -> String? {
        var i = intent
        i.state = .sending
        withAnimation(Motion.standard) { outbox.append(i) }
        saveQueue()
        let outcome = await send(i.id)
        if case .waiting = outcome {
            WolTelemetry.shared.log("queued", ["request_id": i.id, "action": i.action, "target": i.target, "reach": reach.key])
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            let mins = i.destructive ? "2 minutes" : "15 minutes"
            toaster.show("Waiting for a connection. It sends by itself for the next \(mins).", tone: .warn, seconds: 5)
            kickOutbox()
        }
        if case .sent(let job) = outcome { return job }
        return nil
    }

    enum SendOutcome { case sent(String?), waiting, expired, failed(String) }

    /// One try for one outbox item. Removes it when the server took it (or refused it for good).
    @discardableResult
    private func send(_ id: String) async -> SendOutcome {
        guard let idx = outbox.firstIndex(where: { $0.id == id }) else { return .failed("gone") }
        var i = outbox[idx]
        if i.isDead() {
            update(id) { $0.state = .expired; $0.lastError = i.mayHaveArrived ? "Unknown whether it arrived - see History" : "Not sent in time" }
            WolTelemetry.shared.log("outbox_expired", ["request_id": id, "action": i.action, "target": i.target, "attempts": i.attempts])
            return .expired
        }
        // Expired after a try with no clear answer: this send only ASKS (same request id, same requested_at). SakuWoL
        // answers with the original job if it arrived, or 409 stale_request if it never did - nothing new can run.
        let checking = i.checking
        if checking { WolTelemetry.shared.log("outbox_check", ["request_id": id, "action": i.action, "attempts": i.attempts]) }
        let key = i.kind == "group" ? "group" : i.target
        sending.insert(key)
        defer { sending.remove(key) }
        i.attempts += 1
        update(id) { $0.attempts = i.attempts; $0.lastTry = Date(); $0.state = .sending }
        // Practice mode is fixed when the action is tapped: switching it off later never turns a queued practice
        // action into a real one.
        let practice = i.dryRun ?? dryRun
        WolTelemetry.shared.log("send_attempt", ["request_id": id, "attempt": i.attempts, "reach": reach.key, "dry_run": practice])
        let t0 = Date()
        do {
            let (data, http) = try await call("POST", i.path, json: i.body(dryRun: practice), rid: id, timeout: 25)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            let r = try? api.decodeJSON(data, as: WolPowerReply.self)
            switch http.statusCode {
            case 200..<300:
                WolTelemetry.shared.log("server_ack", ["request_id": id, "job_id": r?.job_id, "deduped": r?.deduped, "noop": r?.noop,
                                                       "dry_run": r?.dry_run, "ms": ms, "status": http.statusCode])
                removeIntent(id)
                accepted(i, reply: r)
                return .sent(r?.job_id)
            case 409:
                let code = r?.error ?? Self.errorCode(data) ?? ""
                WolTelemetry.shared.log(code == "stale_request" ? "stale" : code == "busy" ? "busy" : "error",
                                        ["request_id": id, "status": 409, "error": code, "ms": ms])
                if code == "stale_request" {
                    // SakuWoL never got it (it would have answered with the original job): truly not sent.
                    update(id) { $0.state = .expired; $0.lastError = checking ? "Never reached SakuWoL - nothing ran" : "Too old to send safely" }
                    return .expired
                }
                let msg: String
                switch code {
                case "busy": msg = "\(name(i.target)) is busy with another action. Try again when it finishes."
                case "confirm_required": msg = "This machine needs its name typed to confirm."
                default: msg = r?.message ?? Self.message(data) ?? "Refused (409)"
                }
                removeIntent(id)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                toaster.show(msg, tone: .bad, seconds: 6)
                return .failed(msg)
            case 401:
                update(id) { $0.state = .waiting; $0.lastError = "Waiting for sign-in" }
                return .waiting
            case 500...:
                // The server had a problem; it may come right. Keep it (same request_id, so no double run).
                update(id) { $0.state = .waiting; $0.lastError = "Server error \(http.statusCode)" }
                WolTelemetry.shared.log("error", ["request_id": id, "status": http.statusCode, "ms": ms])
                return .waiting
            default:
                let msg = r?.message ?? Self.message(data) ?? "Refused (\(http.statusCode))"
                WolTelemetry.shared.log("error", ["request_id": id, "status": http.statusCode, "error": msg, "ms": ms])
                removeIntent(id)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                toaster.show(msg, tone: .bad, seconds: 6)
                return .failed(msg)
            }
        } catch is CancellationError {
            update(id) { $0.state = .waiting }
            return .waiting
        } catch {
            // No reply: it may or may not have arrived. Keep it; the retry carries the same request_id.
            update(id) { $0.state = .waiting; $0.lastError = error.localizedDescription }
            WolTelemetry.shared.log("send_failed", ["request_id": id, "error": WolTelemetry.text(error), "reach": reach.key])
            return .waiting
        }
    }

    private func accepted(_ i: WolIntent, reply r: WolPowerReply?) {
        if r?.noop == true || (r?.job_id == nil && r?.message != nil) {
            toaster.show(r?.message ?? "Nothing to do", tone: .neutral)
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let skipped = (r?.skipped ?? []).compactMap { s in s.host.map { name($0) + (s.reason.map { " (\($0))" } ?? "") } }
        if !skipped.isEmpty {
            WolTelemetry.shared.log("group_skipped", ["request_id": i.id, "skipped": skipped.joined(separator: "; ")])
        }
        if r?.dry_run == true {
            let cmds = (r?.commands ?? []).count + (r?.plan ?? []).reduce(0) { $0 + ($1.commands?.count ?? 0) }
            toaster.show("Practice run: \(cmds) command\(cmds == 1 ? "" : "s") shown, nothing run", tone: .info, seconds: 5)
        } else if !skipped.isEmpty {
            toaster.show("Started. Left out: " + skipped.joined(separator: ", "), tone: .warn, seconds: 6)
        } else if i.checking {
            toaster.show("It did arrive: \(i.label)", tone: .ok, seconds: 5)
        } else if i.state == .waiting || i.attempts > 1 {
            toaster.show("Sent: \(i.label)", tone: .ok)
        }
        if let job = r?.job_id {
            if !tracked.contains(where: { $0.id == job }) {
                let hostsIn = i.kind == "vm" ? ["vm:\(i.target)"] : i.hosts
                withAnimation(Motion.standard) {
                    tracked.append(WolTracked(id: job, requestId: i.id, label: i.label, hosts: hostsIn, action: i.action, started: Date()))
                }
                saveQueue()
            }
            kickJobs()
        }
        if i.kind == "vm" { lastVMs = .distantPast; Task { await loadVMs(force: true) } }
    }

    private func name(_ id: String) -> String { host(id)?.name ?? id }

    private func update(_ id: String, _ f: (inout WolIntent) -> Void) {
        guard let i = outbox.firstIndex(where: { $0.id == id }) else { return }
        var copy = outbox[i]
        f(&copy)
        if copy != outbox[i] { withAnimation(Motion.standard) { outbox[i] = copy } }
        saveQueue()
    }

    private func removeIntent(_ id: String) {
        withAnimation(Motion.standard) { outbox.removeAll { $0.id == id } }
        saveQueue()
    }

    /// The user gave up on a waiting action.
    func cancel(_ i: WolIntent) {
        WolTelemetry.shared.log("outbox_cancel", ["request_id": i.id, "state": i.state.rawValue, "attempts": i.attempts])
        removeIntent(i.id)
    }

    /// An expired (or failed) item, tried again as a NEW request (new id, new time). Destructive ones need Face ID again.
    func retry(_ i: WolIntent) async {
        if i.destructive {
            guard await confirmWithFaceID(i.label) else { return }
        }
        removeIntent(i.id)
        var n = i
        n.id = UUID().uuidString.lowercased()
        n.requestedAt = Date()
        n.state = .waiting
        n.attempts = 0
        n.lastError = nil
        n.dryRun = (i.dryRun ?? false) || dryRun          // a retry is never MORE real than the tap or the current mode
        WolTelemetry.shared.log("outbox_retry", ["request_id": n.id, "was": i.id, "action": i.action])
        await submit(n)
    }

    /// Sends what waits, whenever SakuWoL answers, with backoff. Runs only while there is something to send.
    func kickOutbox() {
        guard outboxTask == nil, demoReach == nil, outbox.contains(where: { $0.state == .waiting || $0.state == .sending }) else { return }
        outboxTask = Task { @MainActor [weak self] in
            var failures = 0
            while let self, !Task.isCancelled {
                // Expire what is too old (an item that may have arrived stays, to ask SakuWoL), and stop when
                // nothing is left to send.
                for i in self.outbox where (i.state == .waiting || i.state == .sending) && i.isDead() {
                    self.update(i.id) { $0.state = .expired; $0.lastError = i.mayHaveArrived ? "Unknown whether it arrived - see History" : "Not sent in time" }
                    WolTelemetry.shared.log("outbox_expired", ["request_id": i.id, "action": i.action, "attempts": i.attempts])
                }
                let pending = self.outbox.filter { $0.state == .waiting || $0.state == .sending }
                if pending.isEmpty { break }
                var progressed = false
                if UIApplication.shared.applicationState != .background, self.gate == .open {
                    for i in pending {
                        // Wakes can go out through the Pi while SakuWoL is down.
                        if i.action == "wake", !i.isExpired(), self.reach == .relay, i.kind == "host", let h = self.host(i.target), self.relayCanWake(h) {
                            if await self.wakeViaRelay(h, rid: i.id) { self.removeIntent(i.id); progressed = true; continue }
                        }
                        if self.reach == .noInternet { break }
                        switch await self.send(i.id) {
                        case .waiting: break
                        default: progressed = true
                        }
                        if self.reach != .direct { break }
                    }
                }
                if progressed { failures = 0 } else { failures += 1 }
                if self.reach != .direct { self.probeSoon() }
                let wait = progressed ? 0.5 : min(20.0, 2 * pow(1.6, Double(min(failures, 6))))
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
            self?.outboxTask = nil
        }
    }

    // MARK: jobs

    /// Follows the jobs this phone started until they finish. While the live connection is open it already
    /// carries every job change, so this only asks for jobs it has not seen there. Without it: every 2 s for a
    /// running job, every 30 s for a timer waiting to fire.
    func kickJobs() {
        guard jobsTask == nil, tracked.contains(where: { !$0.finished }) else { return }
        jobsTask = Task { @MainActor [weak self] in
            var asked: [String: Date] = [:]
            while let self, !Task.isCancelled {
                let open = self.tracked.filter { !$0.finished }
                if open.isEmpty { break }
                if UIApplication.shared.applicationState == .active, self.reach == .direct || self.reach == .unknown {
                    let live = self.watchers > 0 && self.liveSupported
                    var due: [String] = []
                    for t in open {
                        let j = self.jobs[t.id]
                        if live && j != nil && j?.dry_run != true { continue }
                        let every: TimeInterval = j?.state == "waiting" ? 30 : 2
                        if let a = asked[t.id], Date().timeIntervalSince(a) < every - 0.2 { continue }
                        asked[t.id] = Date()
                        due.append(t.id)
                    }
                    // One request for every job that is due (GET /api/jobs?ids=a,b,c).
                    if due.count == 1 { await self.followJob(due[0]) } else if !due.isEmpty { await self.followJobs(due) }
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            self?.jobsTask = nil
        }
    }

    private func followJob(_ id: String) async {
        do {
            let (data, http) = try await call("GET", "api/jobs/\(id)", timeout: 15)
            if http.statusCode == 404 {
                markFinished(id)                       // the server no longer knows it (restarted long ago)
                return
            }
            guard (200..<300).contains(http.statusCode) else { return }
            let j = try api.decodeJSON(data, as: WolJob.self)
            mergeJob(j)
        } catch {}
    }

    private func followJobs(_ ids: [String]) async {
        struct R: Decodable { var jobs: [WolJob]?; var missing: [String]? }
        do {
            let (data, http) = try await call("GET", "api/jobs?ids=\(ids.joined(separator: ","))", timeout: 15)
            if http.statusCode == 404 { for id in ids { await followJob(id) }; return }      // older server
            guard (200..<300).contains(http.statusCode) else { return }
            let r = try api.decodeJSON(data, as: R.self)
            for j in r.jobs ?? [] { mergeJob(j) }
            for id in r.missing ?? [] { markFinished(id) }
        } catch {}
    }

    private func mergeJob(_ j: WolJob) {
        let old = jobs[j.id]
        if old != j { withAnimation(Motion.standard) { jobs[j.id] = j } }
        if (old?.steps.count ?? 0) < j.steps.count {
            WolTelemetry.shared.log("job_seen", ["job_id": j.id, "state": j.state, "steps": j.steps.count, "last": j.steps.last?.msg])
        }
        if j.isOver, let t = tracked.first(where: { $0.id == j.id }), !t.finished {
            markFinished(j.id)
            WolTelemetry.shared.log("job_done", ["job_id": j.id, "request_id": t.requestId, "state": j.state, "dry_run": j.dry_run])
            finishedToast(j, t)
            Task { await refreshHosts() }
        }
    }

    private func finishedToast(_ j: WolJob, _ t: WolTracked) {
        let failedStep = j.steps.last(where: { $0.ok == false })?.msg
        switch j.state {
        case "done":
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show(j.dry_run ? "Practice run finished: \(t.label)" : "Done: \(t.label)", tone: .ok)
        case "failed":
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            toaster.show(failedStep ?? "\(t.label) failed", tone: .bad, seconds: 8)
        case "cancelled":
            toaster.show("Cancelled: \(t.label)")
        default: break
        }
    }

    private func markFinished(_ id: String) {
        guard let i = tracked.firstIndex(where: { $0.id == id }) else { return }
        tracked[i].finished = true
        // Keep finished jobs for ten minutes (the detail sheet shows their steps), then forget them.
        tracked.removeAll { $0.finished && Date().timeIntervalSince($0.started) > 600 }
        saveQueue()
    }

    // MARK: outbox on disk

    private struct Saved: Codable {
        var outbox: [WolIntent]
        var tracked: [WolTracked]
    }
    private static var queueFile: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("wol-queue.json")
    }

    private func saveQueue() {
        guard !Demo.isOn else { return }
        let s = Saved(outbox: outbox, tracked: tracked)
        guard let d = try? JSONEncoder().encode(s) else { return }
        try? d.write(to: Self.queueFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func restoreQueue() {
        guard !Demo.isOn, let d = try? Data(contentsOf: Self.queueFile), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        // Something "sending" when the app was closed may or may not have arrived: send again with the same id.
        outbox = s.outbox.map { var i = $0; if i.state == .sending { i.state = .waiting }; return i }
        tracked = s.tracked.filter { !$0.finished || Date().timeIntervalSince($0.started) < 600 }
        if !outbox.isEmpty || tracked.contains(where: { !$0.finished }) {
            WolTelemetry.shared.log("restored", ["outbox": outbox.count, "jobs": tracked.filter { !$0.finished }.count])
        }
        kickOutbox()
        kickJobs()
    }

    // MARK: backup wake path (Pi)

    func loadRelayConfig() async {
        guard !Demo.isOn else { return }
        guard let res = try? await call("GET", "api/relay/config", timeout: 15), (200..<300).contains(res.1.statusCode),
              let c = try? api.decodeJSON(res.0, as: WolRelayConfig.self), !c.token.isEmpty, !c.urls.isEmpty else { return }
        if c != relay {
            relay = c
            if let enc = try? JSONEncoder().encode(c) { Keychain.set(String(decoding: enc, as: UTF8.self), for: Self.relayKey) }
            WolTelemetry.shared.log("relay_config", ["urls": c.urls.count, "hosts": c.hosts.count])
        }
    }

    private func relayHealthy() async -> Bool {
        guard let relay else { return false }
        for u in relay.urls {
            guard let url = URL(string: u + "/health") else { continue }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
            if let res = try? await Self.relaySession.data(for: req), let h = res.1 as? HTTPURLResponse, h.statusCode == 200 {
                return true
            }
        }
        return false
    }

    private static let relaySession: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.waitsForConnectivity = false
        if Demo.isOn { c.protocolClasses = [DemoURLProtocol.self] }
        return URLSession(configuration: c)
    }()

    /// Wake through the Pi. "Sent" is all it can say (no status from there).
    @discardableResult
    func wakeViaRelay(_ h: WolHost, rid: String, quiet: Bool = false) async -> Bool {
        guard let relay else { return false }
        for u in relay.urls {
            guard let url = URL(string: u + "/wake") else { continue }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(relay.token)", forHTTPHeaderField: "Authorization")
            req.setValue(rid, forHTTPHeaderField: "X-Request-ID")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["host": h.id, "request_id": rid])
            let t0 = Date()
            let res = try? await Self.relaySession.data(for: req)
            let code = (res?.1 as? HTTPURLResponse)?.statusCode ?? 0
            WolTelemetry.shared.log("relay_result", ["request_id": rid, "host": h.id, "status": code, "via": url.host ?? "",
                                                     "ms": Int(Date().timeIntervalSince(t0) * 1000), "ok": code == 200])
            // 429 too_fast = this machine got a wake from the Pi in the last 5 s (a double tap): already sent.
            let tooFast = code == 429 && (res.flatMap { Self.errorCode($0.0) } == "too_fast")
            if code == 200 || tooFast {
                if !quiet {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    toaster.show("Wake sent to \(h.name) through the Pi", tone: .warn, seconds: 5)
                }
                return true
            }
            if code == 401 || code == 403 || code == 404 || code == 429 { break }
        }
        return false
    }

    // MARK: secondary screens

    func plan(_ action: String) async throws -> WolPlan {
        try await fetch("api/plan?action=\(action)")
    }

    func loadVMs(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastVMs) > 30 else { return }
        lastVMs = Date()
        do {
            let r: WolVMsReply = try await fetch("api/vms", timeout: 30)
            if r.vms != vms { withAnimation(Motion.standard) { vms = r.vms } }
            vmsError = nil
        } catch is CancellationError {
        } catch {
            vmsError = error.localizedDescription
        }
        vmsLoaded = true
    }

    func loadEvents() async {
        do {
            let r: WolEventsReply = try await fetch("api/events?limit=100")
            if r.events != events { withAnimation(Motion.standard) { events = r.events } }
        } catch {}
        eventsLoaded = true
    }

    func loadSchedules() async {
        do {
            let r: WolSchedulesReply = try await fetch("api/schedules")
            if r.schedules != schedules { withAnimation(Motion.standard) { schedules = r.schedules } }
        } catch {}
        schedulesLoaded = true
    }

    /// `confirmAll`: the editor's typed "ALL" for a shutdown schedule with a protected machine. Never sent
    /// implicitly; a plain on/off toggle keeps the server's earlier confirm for the same machines.
    func saveSchedule(_ s: WolSchedule, confirmAll: Bool = false) async -> Bool {
        var body = s.body
        if confirmAll, s.action == "shutdown", s.hosts.contains(where: { host($0)?.protected == true }) { body["confirm"] = "ALL" }
        do {
            let (data, http) = try await call(s.id.isEmpty ? "POST" : "PUT", s.id.isEmpty ? "api/schedules" : "api/schedules/\(s.id)", json: body)
            guard (200..<300).contains(http.statusCode) else { throw APIError.server(status: http.statusCode, message: Self.message(data) ?? "Error \(http.statusCode)") }
            WolTelemetry.shared.log("schedule_saved", ["id": s.id, "action": s.action, "enabled": s.enabled])
            await loadSchedules()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return true
        } catch {
            report(error)
            return false
        }
    }

    func setEnabled(_ s: WolSchedule, _ on: Bool) async {
        // Turning a shutdown schedule on arms a future shutdown: Face ID first, like saving one.
        if on, s.action == "shutdown", !(await confirmWithFaceID("Turn on a shutdown schedule")) {
            if let i = schedules.firstIndex(where: { $0.id == s.id }) { schedules[i].enabled = false }
            return
        }
        var c = s
        c.enabled = on
        if let i = schedules.firstIndex(where: { $0.id == s.id }) { schedules[i].enabled = on }
        if !(await saveSchedule(c)), let i = schedules.firstIndex(where: { $0.id == s.id }) { schedules[i].enabled = s.enabled }
    }

    func deleteSchedule(_ s: WolSchedule) async {
        let before = schedules
        withAnimation(Motion.standard) { schedules.removeAll { $0.id == s.id } }
        do {
            let (data, http) = try await call("DELETE", "api/schedules/\(s.id)")
            guard (200..<300).contains(http.statusCode) else { throw APIError.server(status: http.statusCode, message: Self.message(data) ?? "Error \(http.statusCode)") }
        } catch {
            withAnimation(Motion.standard) { schedules = before }
            report(error)
        }
    }

    func loadLogs(host: String?, errorsOnly: Bool) async {
        var q = "api/logs?limit=200"
        if let host { q += "&host=\(host)" }
        if errorsOnly { q += "&errors=1" }
        do {
            let r: WolLogsReply = try await fetch(q)
            withAnimation(Motion.standard) { logs = r.logs }
            logsError = nil
        } catch is CancellationError {
        } catch {
            logsError = error.localizedDescription
        }
        logsLoaded = true
    }

    func report(_ e: Error) {
        if e is CancellationError { return }
        toaster.show(e.localizedDescription, tone: .bad, seconds: 6)
    }

    // MARK: widget

    func linkWidget() async {
        guard !Demo.isOn, gate == .open, !widgetLinking else { return }
        widgetLinking = true
        defer { widgetLinking = false }
        var token = Keychain.get(Self.widgetTokenKey)
        if token == nil || WidgetLink.wolRejected {
            struct T: Decodable { let token: String }
            guard let t: T = try? await fetch("api/widget/token"), !t.token.isEmpty else { return }
            token = t.token
            Keychain.set(t.token, for: Self.widgetTokenKey)
        }
        guard let token else { return }
        let current = WidgetLink.readWolLink()
        if current?.token != token || current?.origin != Self.origin || WidgetLink.wolRejected {
            if WidgetLink.writeWolLink(.init(token: token, origin: Self.origin, linkedAt: Date())) {
                WidgetLink.clearWolRejected()
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.wolKind)
            }
        }
    }

    /// Reloads the widget only when what it shows changed.
    private func nudgeWidget() {
        guard !Demo.isOn else { return }
        let sig = hosts.map { "\($0.id):\($0.state)" }.joined(separator: ",") + "|" + (mainUPS?.status ?? "")
        guard sig != widgetSignature else { return }
        let first = widgetSignature == nil
        widgetSignature = sig
        if !first { WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.wolKind) }
    }

    // MARK: demo

    func demoSet(hosts h: [WolHost]? = nil, ups u: [WolUPS]? = nil, reach r: Reach? = nil, outbox o: [WolIntent]? = nil,
                 jobs j: [WolJob]? = nil, tracked t: [WolTracked]? = nil, relay rc: WolRelayConfig? = nil) {
        guard Demo.isOn else { return }
        if let h { hosts = h; fresh = true; updatedAt = Date() }
        if let u { ups = u; upsLoaded = true }
        if let r { reach = r; demoReach = r == .direct ? nil : r }
        if let o { outbox = o }
        if let j { for x in j { jobs[x.id] = x } }
        if let t { tracked = t }
        if let rc { relay = rc }
    }
}

extension WolStore: WarmableStore {
    /// Silent: the session cookie or the PIN saved in the Keychain, never the PIN screen.
    func warm() async {
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshOpen()
        } else {
            await start()
        }
    }
}
