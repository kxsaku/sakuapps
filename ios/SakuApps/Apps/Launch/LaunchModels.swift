import Foundation

// Wire models for ~/sakulaunch/backend/app.py.

struct ClaudeAuth: Codable, Equatable {
    let state: String          // ok | expiring | logged_out | no_oauth | missing | unreadable
    let ok: Bool?
    let dispatchable: Bool?
    let message: String?
    let days_left: Double?
    var canDispatch: Bool { dispatchable ?? (state == "ok" || state == "expiring") }
}

struct LaunchStatus: Codable, Equatable {
    let unlocked: Bool
    let has_pin: Bool?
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
    var id: String { socket + "/" + name }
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
