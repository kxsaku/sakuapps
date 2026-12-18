import Foundation

// Wire models for ~/sakulaunch/backend/app.py.

struct ClaudeAuth: Codable, Equatable {
    let state: String          // ok | expiring | logged_out | no_oauth | missing | unreadable
    let ok: Bool?
    let dispatchable: Bool?
    let message: String?
    let days_left: Double?
    var canDispatch: Bool { dispatchable ?? (state == "ok" || state == "expiring") }
    /// The website hides the warning when all is well, and when the credential file can't be read
    /// (that state never blocks dispatch).
    var shouldWarn: Bool { state != "ok" && state != "unreadable" }
}

struct LaunchStatus: Codable, Equatable {
    let unlocked: Bool
    let has_pin: Bool?
    let has_passkeys: Bool?
    let needs_enrollment: Bool?
    let default_model: String
    let default_cwd: String
    let models: [String]
    let model_options: [ModelOption]?
    let claude_auth: ClaudeAuth

    /// Choices to show: the server's labelled list, else its bare ids.
    var choices: [ModelOption] {
        if let o = model_options, !o.isEmpty { return o }
        return models.map { ModelOption(id: $0, label: $0.capitalized, family: $0.capitalized, note: nil) }
    }
    func label(_ id: String) -> String {
        if let o = choices.first(where: { $0.id == id }) { return o.label }
        switch id {
        case "opus": return "Newest Opus"
        case "fable": return "Newest Fable"
        case "sonnet": return "Newest Sonnet"
        case "haiku": return "Newest Haiku"
        default: return id
        }
    }
}

struct ModelOption: Codable, Equatable, Identifiable, Hashable {
    let id: String
    let label: String
    let family: String
    let note: String?
}

struct TmuxSession: Codable, Identifiable, Equatable {
    let name: String
    let socket: String
    let managed: Bool
    let created_at: Double?
    let attached: Bool
    let windows: Int
    let is_claude: Bool
    let commands: [String]?
    /// The chat's name as set in the Claude app (follows renames); nil for an unnamed chat or an old server.
    let title: String?
    var id: String { socket + "/" + name }
    var label: String { (title?.isEmpty == false) ? title! : name }
    /// "Claude, up 25m" like the website (first pane command for a plain shell).
    var kind: String {
        if is_claude { return "Claude" }
        if let c = commands?.first, !c.isEmpty { return c }
        return "shell"
    }
    func meta(now: Date) -> String {
        (label == name ? "" : name + " · ") + kind + ", up " + Uptime.text(created_at, now: now)
    }
    var created: Date? { created_at.map { Date(timeIntervalSince1970: $0 / 1000) } }
}
struct SessionList: Codable { let sessions: [TmuxSession] }
struct SessionURL: Codable { let url: String? }

struct SpawnResult: Codable, Equatable {
    let ok: Bool?
    let session: String?
    let url: String?
    let warning: String?
}

struct LinkStart: Codable { let link_id: String; let key_id: String; let fingerprint: String; let url: String }
struct Challenge: Codable { let challenge: String }
struct Ticket: Codable { let ticket: String }

struct DeviceRow: Codable, Identifiable, Equatable {
    let id: Int
    let key_id: String
    let label: String?
    let fingerprint: String
    let created_at: Double
    let last_used_at: Double?
}
struct DeviceList: Codable { let devices: [DeviceRow] }

struct AuditRow: Codable, Identifiable, Equatable {
    let ts: Double
    let action: String
    let target: String?
    var id: String { "\(ts)\(action)" }
}
struct AuditList: Codable { let audit: [AuditRow] }

struct Passkey: Codable, Identifiable, Equatable {
    let id: Int
    let label: String
    let created_at: Double
    let last_used_at: Double?
}
struct PasskeyList: Codable { let passkeys: [Passkey] }

/// Port of the website's uptime(): "2d 3h", "4h 12m", "25m", "under a minute".
enum Uptime {
    static func text(_ ms: Double?, now: Date) -> String {
        guard let ms else { return "" }
        var s = max(0, Int(now.timeIntervalSince1970 - ms / 1000))
        let d = s / 86400; s -= d * 86400
        let h = s / 3600; s -= h * 3600
        let m = s / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "under a minute"
    }
}

/// Port of the website's fmtTime(): a time today, else "Dec 9 3:05 PM".
enum WhenText {
    static func text(_ ms: Double?, now: Date = Demo.isOn ? Demo.fixedNow : Date()) -> String {
        guard let ms, ms > 0 else { return "—" }
        let d = Date(timeIntervalSince1970: ms / 1000)
        let t = DateFormatter(); t.locale = Locale(identifier: "en_US")
        t.dateFormat = Calendar.current.isDate(d, inSameDayAs: now) ? "h:mm a" : "MMM d h:mm a"
        return t.string(from: d)
    }
}

enum Ago {
    static func text(_ d: Date?, now: Date = Demo.isOn ? Demo.fixedNow : Date()) -> String {
        guard let d else { return "" }
        let s = Int(now.timeIntervalSince(d))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(s / 60) min ago" }
        if s < 86400 { return "\(s / 3600) h ago" }
        return "\(s / 86400) d ago"
    }
}


struct NotifySetup: Decodable {
    let server: String
    let username: String
    let password: String
    let token: String
    let topic: String
}

/// GET /api/widget/token: the read-only token for the Home Screen widget (only after an unlock).
struct WidgetToken: Decodable { let token: String }
