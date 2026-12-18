import Foundation

// Compiled into BOTH the SakuApps app and the SakuAppsWidget extension (see project.yml).
// Nothing here may use app-only code: the extension cannot see the app module.
//
// GET /api/hosts on the SakuWoL server (~/sakuwol, contract in ~/sakuwol/API.md). Decoding is lenient: a missing
// field falls back to a safe default, so a newer or older server never blanks the screen.

/// A server time: ISO 8601 text or seconds since 1970, whichever the server sends.
struct WolStamp: Codable, Equatable, Hashable {
    let date: Date

    init(_ date: Date) { self.date = date }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Double.self) {
            date = Date(timeIntervalSince1970: n > 10_000_000_000 ? n / 1000 : n)
            return
        }
        let s = try c.decode(String.self)
        if let d = WolStamp.parse(s) { date = d; return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a time: \(s)")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(date.timeIntervalSince1970)
    }

    static func parse(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        if let d = f.date(from: s) { return d }
        // "2026-12-18T08:11:00" (no zone): read as UTC.
        let g = DateFormatter()
        g.locale = Locale(identifier: "en_US_POSIX")
        g.timeZone = TimeZone(identifier: "UTC")
        for p in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
            g.dateFormat = p
            if let d = g.date(from: s) { return d }
        }
        return nil
    }
}

private extension KeyedDecodingContainer {
    func soft<T: Decodable>(_ type: T.Type, _ key: Key) -> T? { (try? decodeIfPresent(type, forKey: key)) ?? nil }
}

struct WolCapabilities: Codable, Equatable {
    var wake = false
    var shutdown = false
    var restart = false
    var hibernate = false
    var cancel = false

    init(wake: Bool = false, shutdown: Bool = false, restart: Bool = false, hibernate: Bool = false, cancel: Bool = false) {
        self.wake = wake; self.shutdown = shutdown; self.restart = restart; self.hibernate = hibernate; self.cancel = cancel
    }

    enum CodingKeys: String, CodingKey { case wake, shutdown, restart, hibernate, cancel }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        wake = c.soft(Bool.self, .wake) ?? false
        shutdown = c.soft(Bool.self, .shutdown) ?? false
        restart = c.soft(Bool.self, .restart) ?? false
        hibernate = c.soft(Bool.self, .hibernate) ?? false
        cancel = c.soft(Bool.self, .cancel) ?? false
    }
}

/// An action that has been asked for and has not finished: a wake in progress, or a shutdown on a timer.
struct WolPending: Codable, Equatable {
    var action: String
    /// When it was asked for, or (for a timer) when it fires; see `fires`.
    var at: WolStamp?
    /// Seconds until it is expected to finish (wake) or fire (timer), as of the reply.
    var eta_s: Double?

    enum CodingKeys: String, CodingKey { case action, at, eta_s }
    init(action: String, at: WolStamp? = nil, eta_s: Double? = nil) { self.action = action; self.at = at; self.eta_s = eta_s }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = c.soft(String.self, .action) ?? ""
        at = c.soft(WolStamp.self, .at)
        eta_s = c.soft(Double.self, .eta_s)
    }
}

struct WolLastAction: Codable, Equatable {
    var action: String
    var at: WolStamp?
    var ok: Bool?

    enum CodingKeys: String, CodingKey { case action, at, ok }
    init(action: String, at: WolStamp? = nil, ok: Bool? = nil) { self.action = action; self.at = at; self.ok = ok }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = c.soft(String.self, .action) ?? ""
        at = c.soft(WolStamp.self, .at)
        ok = c.soft(Bool.self, .ok)
    }
}

/// Whether SakuWoL can reach the machine's controls (ssh / DSM API / WinRM), from its last status check or command.
struct WolControl: Codable, Equatable {
    var ok: Bool?
    var at: WolStamp?
    var error: String?

    enum CodingKeys: String, CodingKey { case ok, at, error }
    init(ok: Bool? = nil, at: WolStamp? = nil, error: String? = nil) { self.ok = ok; self.at = at; self.error = error }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.soft(Bool.self, .ok)
        at = c.soft(WolStamp.self, .at)
        error = c.soft(String.self, .error)
    }
}

/// One machine SakuWoL can power.
struct WolHost: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var kind: String            // desktop | server | nas | pi | laptop
    var role: String            // core | storage | compute | client
    var ip: String?
    var mac: String?
    var os: String?
    var state: String           // on | off | waking | shutting_down | restarting | unknown
    var since: WolStamp?
    var ping_ms: Double?
    var uptime_s: Double?
    var boot_time: WolStamp?
    var capabilities: WolCapabilities
    var wake_via: String?       // direct | pi-relay | none
    var notes: [String]
    var warnings: [String]
    var protected: Bool
    var pending: WolPending?
    var last_action: WolLastAction?
    var control: WolControl?

    enum CodingKeys: String, CodingKey {
        case id, name, kind, role, ip, mac, os, state, since, ping_ms, uptime_s, boot_time, capabilities, wake_via
        case notes, warnings, protected, pending, last_action, control
    }

    init(id: String, name: String, kind: String, role: String, ip: String? = nil, mac: String? = nil, os: String? = nil,
         state: String, since: WolStamp? = nil, ping_ms: Double? = nil, uptime_s: Double? = nil, boot_time: WolStamp? = nil,
         capabilities: WolCapabilities = WolCapabilities(), wake_via: String? = nil, notes: [String] = [], warnings: [String] = [],
         protected: Bool = false, pending: WolPending? = nil, last_action: WolLastAction? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.role = role; self.ip = ip; self.mac = mac; self.os = os
        self.state = state; self.since = since; self.ping_ms = ping_ms; self.uptime_s = uptime_s; self.boot_time = boot_time
        self.capabilities = capabilities; self.wake_via = wake_via; self.notes = notes; self.warnings = warnings
        self.protected = protected; self.pending = pending; self.last_action = last_action
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = c.soft(String.self, .name) ?? id
        kind = c.soft(String.self, .kind) ?? "server"
        role = c.soft(String.self, .role) ?? "compute"
        ip = c.soft(String.self, .ip)
        mac = c.soft(String.self, .mac)
        os = c.soft(String.self, .os)
        state = c.soft(String.self, .state) ?? "unknown"
        since = c.soft(WolStamp.self, .since)
        ping_ms = c.soft(Double.self, .ping_ms)
        uptime_s = c.soft(Double.self, .uptime_s)
        boot_time = c.soft(WolStamp.self, .boot_time)
        capabilities = c.soft(WolCapabilities.self, .capabilities) ?? WolCapabilities()
        wake_via = c.soft(String.self, .wake_via)
        notes = c.soft([String].self, .notes) ?? []
        warnings = c.soft([String].self, .warnings) ?? []
        protected = c.soft(Bool.self, .protected) ?? false
        pending = c.soft(WolPending.self, .pending)
        last_action = c.soft(WolLastAction.self, .last_action)
        control = c.soft(WolControl.self, .control)
    }

    // MARK: meaning

    var power: WolPower { WolPower(rawValue: state) ?? .unknown }
    /// Uptime now, from the boot time (the server's uptime_s is as of its reply; replies only come on change).
    var uptimeNow: Double? {
        guard power == .on else { return nil }
        if let b = boot_time?.date { let u = Date().timeIntervalSince(b); if u >= 0 { return u } }
        return uptime_s
    }
    var isOn: Bool { power == .on }
    /// Counts as on for the "4 of 7 on" summary: up, or on its way down.
    var countsOn: Bool { power == .on || power == .shutting_down || power == .restarting }
    var isMoving: Bool { power == .waking || power == .shutting_down || power == .restarting }
    var canWakeNow: Bool { capabilities.wake && (power == .off || power == .unknown) }
    var canShutNow: Bool { capabilities.shutdown && power == .on }
    /// Answers ping, but its controls (ssh / DSM API / WinRM) did not answer at the last check.
    var controlDown: Bool { power == .on && control?.ok == false }
    /// A shutdown (or other action) on a timer that has not fired yet.
    var timer: WolPending? {
        guard let p = pending, ["shutdown", "restart", "hibernate"].contains(p.action), !isMoving else { return nil }
        return p
    }
}

/// The power state, in one place, so every screen and the widget say the same words.
enum WolPower: String {
    case on, off, waking, shutting_down, restarting, unknown

    var word: String {
        switch self {
        case .on: return "On"
        case .off: return "Off"
        case .waking: return "Waking"
        case .shutting_down: return "Shutting down"
        case .restarting: return "Restarting"
        case .unknown: return "No answer"
        }
    }
}

struct WolHostsReply: Codable, Equatable {
    var hosts: [WolHost]
    var updated_at: WolStamp?

    enum CodingKeys: String, CodingKey { case hosts, updated_at }
    init(hosts: [WolHost], updated_at: WolStamp? = nil) { self.hosts = hosts; self.updated_at = updated_at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hosts = try c.decode([WolHost].self, forKey: .hosts)
        updated_at = c.soft(WolStamp.self, .updated_at)
    }

    var onCount: Int { hosts.filter(\.countsOn).count }
}

/// GET /api/ups.
struct WolUPS: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var status: String          // online | on_battery | low_battery | unknown
    var charge_pct: Double?
    var runtime_s: Double?
    var load_pct: Double?
    var watts: Double?

    enum CodingKeys: String, CodingKey { case id, name, status, charge_pct, runtime_s, load_pct, watts }
    init(id: String, name: String, status: String, charge_pct: Double? = nil, runtime_s: Double? = nil,
         load_pct: Double? = nil, watts: Double? = nil) {
        self.id = id; self.name = name; self.status = status; self.charge_pct = charge_pct
        self.runtime_s = runtime_s; self.load_pct = load_pct; self.watts = watts
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.soft(String.self, .id) ?? UUID().uuidString
        name = c.soft(String.self, .name) ?? "UPS"
        status = c.soft(String.self, .status) ?? "unknown"
        charge_pct = c.soft(Double.self, .charge_pct)
        runtime_s = c.soft(Double.self, .runtime_s)
        load_pct = c.soft(Double.self, .load_pct)
        watts = c.soft(Double.self, .watts)
    }

    var onBattery: Bool { status == "on_battery" || status == "low_battery" }
    var statusWord: String {
        switch status {
        case "online": return "On mains"
        case "on_battery": return "On battery"
        case "low_battery": return "Battery low"
        default: return "Unknown"
        }
    }
}

struct WolUPSReply: Codable, Equatable { var ups: [WolUPS] }

enum WolFormat {
    /// "4 d 3 h", "3 h 12 min", "12 min", "40 s".
    static func duration(_ s: Double?) -> String? {
        guard let s, s >= 0 else { return nil }
        let t = Int(s)
        if t < 60 { return "\(t) s" }
        if t < 3600 { return "\(t / 60) min" }
        if t < 86_400 { let m = (t % 3600) / 60; return m == 0 ? "\(t / 3600) h" : "\(t / 3600) h \(m) min" }
        let h = (t % 86_400) / 3600
        return h == 0 ? "\(t / 86_400) d" : "\(t / 86_400) d \(h) h"
    }

    /// "0:42", "12:05", "1:02:09".
    static func clock(_ s: Double) -> String {
        let t = max(0, Int(s.rounded(.down)))
        if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) }
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    static func ping(_ ms: Double?) -> String? {
        guard let ms else { return nil }
        return ms < 1 ? "<1 ms" : "\(Int(ms.rounded())) ms"
    }

    /// "today", "tomorrow" or "Fri" (for a date within the next week).
    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "today" }
        if cal.isDateInTomorrow(d) { return "tomorrow" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEE"
        return f.string(from: d)
    }

    static func clockTime(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "h:mm a"
        return f.string(from: d)
    }

    static func time(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "h:mm a" : "EEE h:mm a"
        return f.string(from: d)
    }
}

// MARK: - SakuWoL widget link

/// The link between SakuWoL (in the app) and its widget. Same App Group container as the other widgets, its own
/// files (`wol-link.json`, `wol-rejected`). The token is read only: it can list machines, never power them.
extension WidgetLink {
    /// WidgetKit kind of the SakuWoL widget.
    static let wolKind = "SakuWoLStatus"
    /// Same origin as WolStore.origin.
    static let wolDefaultOrigin = "https://sakuwol.saku.local:9573"

    private static func wolFile(_ name: String) -> URL? {
        container?.appendingPathComponent("Library/Application Support/SakuLaunchWidget", isDirectory: true)
            .appendingPathComponent(name)
    }

    static func readWolLink() -> Link? {
        guard let url = wolFile("wol-link.json"), let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Link.self, from: d)
    }

    @discardableResult
    static func writeWolLink(_ link: Link) -> Bool {
        guard let url = wolFile("wol-link.json"), let d = try? JSONEncoder().encode(link) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch { return false }
    }

    static func clearWolLink() {
        for n in ["wol-link.json", "wol-rejected"] {
            if let u = wolFile(n) { try? FileManager.default.removeItem(at: u) }
        }
    }

    static func markWolRejected() {
        guard let url = wolFile("wol-rejected") else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data("1".utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static var wolRejected: Bool { wolFile("wol-rejected").map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    static func clearWolRejected() { if let u = wolFile("wol-rejected") { try? FileManager.default.removeItem(at: u) } }
}
