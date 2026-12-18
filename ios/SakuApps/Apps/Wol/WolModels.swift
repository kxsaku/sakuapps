import SwiftUI

// WolHost, WolUPS and the time/format helpers live in Shared/WolStatus.swift (the widget decodes the same reply).

private extension KeyedDecodingContainer {
    func soft<T: Decodable>(_ type: T.Type, _ key: Key) -> T? { (try? decodeIfPresent(type, forKey: key)) ?? nil }
}

/// POST /api/hosts/<id>/power, /api/group/power, /api/vms/<name>/power.
struct WolPowerReply: Codable {
    var ok: Bool?
    var job_id: String?
    var dry_run: Bool?
    var commands: [String]?
    /// A retry of a request the server already had: `job_id` is the original job.
    var deduped: Bool?
    /// Nothing was run (already on / already off).
    var noop: Bool?
    var message: String?
    var error: String?
    /// Group calls: what each stage runs, and the machines left out (busy or unable).
    var plan: [Stage]?
    var skipped: [Skip]?

    struct Stage: Codable { var host: String?; var order: Int?; var commands: [String]? }
    struct Skip: Codable { var host: String?; var reason: String? }
}

/// GET /api/jobs/<id>: a power action as it runs, step by step.
struct WolJob: Codable, Equatable, Identifiable {
    struct Step: Codable, Equatable, Hashable {
        var t: WolStamp?
        var host: String?
        var msg: String
        var ok: Bool?

        enum CodingKeys: String, CodingKey { case t, host, msg, ok }
        init(t: WolStamp? = nil, host: String? = nil, msg: String, ok: Bool? = nil) { self.t = t; self.host = host; self.msg = msg; self.ok = ok }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            t = c.soft(WolStamp.self, .t)
            host = c.soft(String.self, .host)
            msg = c.soft(String.self, .msg) ?? ""
            ok = c.soft(Bool.self, .ok)
        }
    }

    var id: String
    var kind: String            // host | group | vm
    var action: String
    var hosts: [String]
    var state: String           // queued | running | waiting | done | failed | cancelled
    var steps: [Step]
    var started: WolStamp?
    var finished: WolStamp?
    var dry_run: Bool

    enum CodingKeys: String, CodingKey { case id, kind, action, hosts, state, steps, started, finished, dry_run }
    init(id: String, kind: String, action: String, hosts: [String], state: String, steps: [Step] = [],
         started: WolStamp? = nil, finished: WolStamp? = nil, dry_run: Bool = false) {
        self.id = id; self.kind = kind; self.action = action; self.hosts = hosts; self.state = state; self.steps = steps
        self.started = started; self.finished = finished; self.dry_run = dry_run
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = c.soft(String.self, .kind) ?? "host"
        action = c.soft(String.self, .action) ?? ""
        hosts = c.soft([String].self, .hosts) ?? []
        state = c.soft(String.self, .state) ?? "running"
        steps = c.soft([Step].self, .steps) ?? []
        started = c.soft(WolStamp.self, .started)
        finished = c.soft(WolStamp.self, .finished)
        dry_run = c.soft(Bool.self, .dry_run) ?? false
    }

    var isOver: Bool { ["done", "failed", "cancelled"].contains(state) }
    var failed: Bool { state == "failed" }
    func steps(for host: String) -> [Step] { steps.filter { $0.host == nil || $0.host == host } }
}

/// GET /api/plan?action=: the default "everything" selection, in order.
struct WolPlan: Codable, Equatable {
    struct Item: Codable, Equatable, Identifiable {
        var id: String
        var include: Bool
        var order: Int
        var reason: String?

        enum CodingKeys: String, CodingKey { case id, include, order, reason }
        init(id: String, include: Bool, order: Int, reason: String? = nil) { self.id = id; self.include = include; self.order = order; self.reason = reason }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id)
            include = c.soft(Bool.self, .include) ?? false
            order = c.soft(Int.self, .order) ?? 0
            reason = c.soft(String.self, .reason)
        }
    }
    var action: String
    var hosts: [Item]
}

/// GET /api/vms: Hyper-V guests on the main server.
struct WolVM: Codable, Equatable, Identifiable {
    var name: String
    var state: String           // running | off | saved | paused | starting | stopping | other
    var uptime_s: Double?
    var cpu_pct: Double?
    var mem_mb: Double?
    var protected: Bool
    var note: String?
    var id: String { name }

    enum CodingKeys: String, CodingKey { case name, state, uptime_s, cpu_pct, mem_mb, protected, note }
    init(name: String, state: String, uptime_s: Double? = nil, cpu_pct: Double? = nil, mem_mb: Double? = nil,
         protected: Bool = false, note: String? = nil) {
        self.name = name; self.state = state; self.uptime_s = uptime_s; self.cpu_pct = cpu_pct; self.mem_mb = mem_mb
        self.protected = protected; self.note = note
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        state = c.soft(String.self, .state) ?? "other"
        uptime_s = c.soft(Double.self, .uptime_s)
        cpu_pct = c.soft(Double.self, .cpu_pct)
        mem_mb = c.soft(Double.self, .mem_mb)
        protected = c.soft(Bool.self, .protected) ?? false
        note = c.soft(String.self, .note)
    }

    var running: Bool { state == "running" }
    var word: String {
        switch state {
        case "running": return "Running"
        case "off": return "Off"
        case "saved": return "Saved"
        case "paused": return "Paused"
        case "starting": return "Starting"
        case "stopping": return "Stopping"
        default: return state.capitalized
        }
    }
    var tone: Tone {
        switch state {
        case "running": return .ok
        case "starting": return .info
        case "stopping": return .warn
        case "saved", "paused": return .info
        default: return .neutral
        }
    }
}

struct WolVMsReply: Codable { var vms: [WolVM] }

/// GET /api/events: what happened, newest first.
struct WolEvent: Codable, Equatable, Identifiable {
    var t: WolStamp?
    var host: String?
    var action: String
    var ok: Bool?
    var msg: String?
    var source: String?         // app | schedule | watcher | widget
    var id: String { "\(t?.date.timeIntervalSince1970 ?? 0)|\(host ?? "")|\(action)|\(msg ?? "")" }

    enum CodingKeys: String, CodingKey { case t, host, action, ok, msg, source }
    init(t: WolStamp?, host: String?, action: String, ok: Bool?, msg: String?, source: String?) {
        self.t = t; self.host = host; self.action = action; self.ok = ok; self.msg = msg; self.source = source
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = c.soft(WolStamp.self, .t)
        host = c.soft(String.self, .host)
        action = c.soft(String.self, .action) ?? ""
        ok = c.soft(Bool.self, .ok)
        msg = c.soft(String.self, .msg)
        source = c.soft(String.self, .source)
    }
}

struct WolEventsReply: Codable { var events: [WolEvent] }

/// GET /api/schedules: daily wake / shutdown times (America/Los_Angeles), weekdays 0 = Monday.
struct WolSchedule: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var hosts: [String]
    var action: String          // wake | shutdown
    var time: String            // "HH:MM"
    var days: [Int]
    var enabled: Bool
    var next_run: WolStamp?

    enum CodingKeys: String, CodingKey { case id, name, hosts, action, time, days, enabled, next_run }
    init(id: String, name: String, hosts: [String], action: String, time: String, days: [Int], enabled: Bool, next_run: WolStamp? = nil) {
        self.id = id; self.name = name; self.hosts = hosts; self.action = action; self.time = time; self.days = days
        self.enabled = enabled; self.next_run = next_run
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.soft(String.self, .id) ?? (c.soft(Int.self, .id).map(String.init) ?? UUID().uuidString)
        name = c.soft(String.self, .name) ?? ""
        hosts = c.soft([String].self, .hosts) ?? []
        action = c.soft(String.self, .action) ?? "wake"
        time = c.soft(String.self, .time) ?? "07:00"
        days = c.soft([Int].self, .days) ?? []
        enabled = c.soft(Bool.self, .enabled) ?? true
        next_run = c.soft(WolStamp.self, .next_run)
    }

    var body: [String: Any] {
        ["name": name, "hosts": hosts, "action": action, "time": time, "days": days.sorted(), "enabled": enabled]
    }

    /// "7:30 AM"
    var timeText: String {
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return time }
        let h = p[0] % 12 == 0 ? 12 : p[0] % 12
        return String(format: "%d:%02d %@", h, p[1], p[0] < 12 ? "AM" : "PM")
    }

    var daysText: String {
        let s = Set(days)
        if s.count == 7 { return "Every day" }
        if s == [0, 1, 2, 3, 4] { return "Weekdays" }
        if s == [5, 6] { return "Weekends" }
        if s.isEmpty { return "Never" }
        let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return s.sorted().map { names[$0 % 7] }.joined(separator: " ")
    }

    static func blank() -> WolSchedule {
        WolSchedule(id: "", name: "", hosts: [], action: "wake", time: "07:00", days: [0, 1, 2, 3, 4], enabled: true)
    }
}

struct WolSchedulesReply: Codable { var schedules: [WolSchedule] }

// MARK: - Words and colours

extension WolPower {
    var tone: Tone {
        switch self {
        case .on: return .ok
        case .waking: return .info
        case .shutting_down, .restarting: return .warn
        case .off, .unknown: return .neutral
        }
    }
    var color: Color {
        switch self {
        case .on: return Palette.ok
        case .waking: return Palette.info
        case .shutting_down, .restarting: return Palette.warn
        case .off: return Palette.text3
        case .unknown: return Palette.text3.opacity(0.6)
        }
    }
}

enum WolAction: String, CaseIterable, Identifiable {
    case wake, shutdown, restart, hibernate, cancel
    var id: String { rawValue }

    var title: String {
        switch self {
        case .wake: return "Wake"
        case .shutdown: return "Shut down"
        case .restart: return "Restart"
        case .hibernate: return "Hibernate"
        case .cancel: return "Cancel timer"
        }
    }
    /// "Shutting down Atlas"
    var doing: String {
        switch self {
        case .wake: return "Waking"
        case .shutdown: return "Shutting down"
        case .restart: return "Restarting"
        case .hibernate: return "Hibernating"
        case .cancel: return "Cancelling"
        }
    }
    var destructive: Bool { self == .shutdown || self == .restart || self == .hibernate }
    var symbol: String {
        switch self {
        case .wake: return "power"
        case .shutdown: return "power"
        case .restart: return "arrow.clockwise"
        case .hibernate: return "moon"
        case .cancel: return "xmark"
        }
    }

    static func word(_ raw: String) -> String {
        switch raw {
        case "wake": return "Wake"
        case "shutdown": return "Shut down"
        case "restart": return "Restart"
        case "hibernate": return "Hibernate"
        case "cancel": return "Timer cancelled"
        case "start": return "Start"
        case "save": return "Save"
        default: return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

extension WolHost {
    var kindWord: String {
        switch kind {
        case "desktop": return "Desktop"
        case "server": return "Server"
        case "nas": return "Storage"
        case "pi": return "Raspberry Pi"
        case "laptop": return "Laptop"
        default: return kind.capitalized
        }
    }
    var roleWord: String {
        switch role {
        case "core": return "Core"
        case "storage": return "Storage"
        case "compute": return "Compute"
        case "client": return "Client"
        default: return role.capitalized
        }
    }
    /// "Server · Core", or just "Storage" when kind and role say the same thing.
    var kindLine: String { kindWord == roleWord ? kindWord : "\(kindWord) · \(roleWord)" }
    var symbol: String {
        switch kind {
        case "desktop": return "desktopcomputer"
        case "nas": return "externaldrive"
        case "pi": return "cpu"
        case "laptop": return "laptopcomputer"
        default: return "server.rack"
        }
    }
    var wakeWord: String? {
        switch wake_via {
        case "direct": return "Wakes directly"
        case "pi-relay": return "Wakes through the Pi"
        case "none": return "Cannot be woken remotely"
        default: return nil
        }
    }
}

// MARK: - Live status, logs, backup wake path

/// GET /api/live?since=&wait=: the whole picture, as soon as it changes (304 when nothing did).
struct WolLiveReply: Decodable {
    var version: Int?
    var hosts: [WolHost]?
    var updated_at: WolStamp?
    var ups: [WolUPS]?
    var jobs: [WolJob]?

    enum CodingKeys: String, CodingKey { case version, hosts, updated_at, ups, jobs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = c.soft(Int.self, .version) ?? c.soft(Double.self, .version).map { Int($0) }
        hosts = c.soft([WolHost].self, .hosts)
        updated_at = c.soft(WolStamp.self, .updated_at)
        ups = c.soft([WolUPS].self, .ups)
        jobs = c.soft([WolJob].self, .jobs)
    }
}

/// GET /api/logs: the server's own log (wollog rows: t, lvl, ev, src, rid, host, job, ... any other fields),
/// redacted, newest first. Rows without a `msg` get one made from their fields.
struct WolLogLine: Decodable, Equatable, Identifiable {
    var t: WolStamp?
    var level: String
    var kind: String
    var msg: String
    var host: String?
    var action: String?
    var request_id: String?
    var job_id: String?
    var ok: Bool?
    var src: String?
    var seq: Int = 0
    var id: String { "\(seq)|\(t?.date.timeIntervalSince1970 ?? 0)|\(msg.prefix(40))" }

    init(t: WolStamp?, level: String, kind: String, msg: String, host: String? = nil, action: String? = nil,
         request_id: String? = nil, job_id: String? = nil, ok: Bool? = nil, src: String? = nil) {
        self.t = t; self.level = level; self.kind = kind; self.msg = msg; self.host = host; self.action = action
        self.request_id = request_id; self.job_id = job_id; self.ok = ok; self.src = src
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    /// Keys shown in their own places, never in the made-up message.
    private static let known: Set<String> = ["t", "at", "ts", "lvl", "level", "ev", "kind", "event", "msg", "message", "host",
                                             "action", "rid", "request_id", "job", "job_id", "ok", "src", "rx", "run", "n"]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        func str(_ k: String) -> String? {
            let key = AnyKey(stringValue: k)
            if let s = try? c.decodeIfPresent(String.self, forKey: key) { return s }
            if let d = try? c.decodeIfPresent(Double.self, forKey: key) {
                return d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String(format: "%.2f", d)
            }
            if let b = try? c.decodeIfPresent(Bool.self, forKey: key) { return b ? "true" : "false" }
            if let a = try? c.decodeIfPresent([String].self, forKey: key) { return a.joined(separator: ",") }
            return nil
        }
        t = (try? c.decodeIfPresent(WolStamp.self, forKey: AnyKey(stringValue: "t"))) ?? nil
        if t == nil { t = (try? c.decodeIfPresent(WolStamp.self, forKey: AnyKey(stringValue: "at"))) ?? nil }
        level = str("lvl") ?? str("level") ?? "info"
        kind = str("ev") ?? str("kind") ?? str("event") ?? ""
        host = str("host")
        action = str("action")
        request_id = str("rid") ?? str("request_id")
        job_id = str("job") ?? str("job_id")
        ok = (try? c.decodeIfPresent(Bool.self, forKey: AnyKey(stringValue: "ok"))) ?? nil
        src = str("src")
        if let m = str("msg") ?? str("message"), !m.isEmpty {
            msg = m
        } else if kind == "request", let method = str("method") {
            msg = "\(method) \(str("path") ?? str("route") ?? "") \(str("code") ?? "")" + (str("ms").map { " (\($0) ms)" } ?? "")
        } else {
            let rest = c.allKeys.map(\.stringValue).filter { !Self.known.contains($0) }.sorted()
            msg = rest.prefix(8).compactMap { k in str(k).map { "\(k)=\($0.prefix(80))" } }.joined(separator: "  ")
        }
    }

    var isError: Bool { level == "error" || ok == false }
    var tone: Tone {
        if level == "error" || ok == false { return .bad }
        if level == "warn" || level == "warning" { return .warn }
        if ok == true { return .ok }
        return .neutral
    }
}

struct WolLogsReply: Decodable {
    var logs: [WolLogLine]
    enum CodingKeys: String, CodingKey { case logs, entries, lines }
    init(logs: [WolLogLine]) { self.logs = logs }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var l = c.soft([WolLogLine].self, .logs) ?? c.soft([WolLogLine].self, .entries) ?? c.soft([WolLogLine].self, .lines) ?? []
        for i in l.indices { l[i].seq = i }
        logs = l
    }
}

/// GET /api/relay/config: how to reach the wake-only backup path on the Pi when SakuWoL itself is down.
struct WolRelayConfig: Codable, Equatable {
    struct Host: Codable, Equatable, Identifiable {
        var id: String
        var name: String?
    }
    var urls: [String]
    var token: String
    var hosts: [Host]

    enum CodingKeys: String, CodingKey { case urls, url, token, hosts }
    init(urls: [String], token: String, hosts: [Host]) { self.urls = urls; self.token = token; self.hosts = hosts }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var u = c.soft([String].self, .urls) ?? []
        if let one = c.soft(String.self, .url), !u.contains(one) { u.insert(one, at: 0) }
        urls = u
        token = c.soft(String.self, .token) ?? ""
        if let hs = c.soft([Host].self, .hosts) { hosts = hs }
        else { hosts = (c.soft([String].self, .hosts) ?? []).map { Host(id: $0, name: nil) } }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(urls, forKey: .urls)
        try c.encode(token, forKey: .token)
        try c.encode(hosts, forKey: .hosts)
    }

    func allows(_ id: String) -> Bool { hosts.isEmpty || hosts.contains { $0.id == id } }
}

// MARK: - Outbox

/// A power action the phone has not handed to the server yet (or does not know the server got). Kept on disk, so
/// it survives the app being closed. The same `id` (request_id) goes with every try; the server returns the
/// original job for a repeat, so a retry after a lost reply never runs anything twice.
struct WolIntent: Codable, Equatable, Identifiable {
    enum State: String, Codable { case waiting, sending, expired, failed }

    var id: String                  // request_id
    var kind: String                // host | group | vm
    var target: String              // host id, VM name, or "group"
    var hosts: [String]             // group members (host ids)
    var action: String              // wake | shutdown | restart | hibernate | cancel | start | save
    var delay_s: Int?
    var confirm: String?
    var label: String               // "Shut down Forge"
    var requestedAt: Date           // when it was tapped; the server judges age from this
    var state: State = .waiting
    var attempts: Int = 0
    var lastError: String?
    var lastTry: Date?
    var viaRelay = false
    /// Practice mode at the moment of the tap (nil only for items saved by an older build).
    var dryRun: Bool? = nil

    /// Shutdown, restart, hibernate, group off, VM shutdown/save: only good for 2 minutes. Wakes: 15.
    var destructive: Bool { !["wake", "start", "cancel"].contains(action) }
    var lifetime: TimeInterval { destructive ? 120 : 900 }
    var expires: Date { requestedAt.addingTimeInterval(lifetime) }
    func isExpired(_ now: Date = Date()) -> Bool { now >= expires }
    /// Sent at least once without a clear answer (lost reply, app closed mid-send): only SakuWoL knows whether it
    /// arrived. After it expires the phone asks once more with the SAME request id - the server answers with the
    /// original job if it arrived, or refuses it as too old if it did not - so the phone never says "not sent" for
    /// something that ran. It keeps asking (whenever SakuWoL answers) for up to a day, the server's memory of ids.
    var mayHaveArrived: Bool { attempts > 0 }
    var checking: Bool { isExpired() && mayHaveArrived }
    /// Nothing more to learn: never left the phone, or past the server's 24 h memory.
    func isDead(_ now: Date = Date()) -> Bool {
        isExpired(now) && (!mayHaveArrived || now >= requestedAt.addingTimeInterval(86_400 - 600))
    }

    var path: String {
        switch kind {
        case "group": return "api/group/power"
        case "vm": return "api/vms/\(target.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? target)/power"
        default: return "api/hosts/\(target)/power"
        }
    }

    func body(dryRun: Bool) -> [String: Any] {
        // sent_at lets the server judge the age by this phone's own clock when the two clocks disagree.
        var b: [String: Any] = ["action": action, "request_id": id, "requested_at": WolIntent.iso(requestedAt),
                                "sent_at": WolIntent.iso(Date())]
        if kind == "group" { b["hosts"] = hosts }
        if let delay_s { b["delay_s"] = delay_s }
        if let confirm { b["confirm"] = confirm }
        if dryRun { b["dry_run"] = true }
        return b
    }

    static func iso(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: d)
    }
}

/// A job the phone started and still wants to see finish (kept on disk; re-attached after a restart or reconnect).
struct WolTracked: Codable, Equatable, Identifiable {
    var id: String                  // job id
    var requestId: String
    var label: String
    var hosts: [String]
    var action: String
    var started: Date
    var finished = false
}

extension String {
    /// "storage first, so..." -> "Storage first, so..."
    var wolSentence: String { isEmpty ? self : prefix(1).uppercased() + dropFirst() }
}
