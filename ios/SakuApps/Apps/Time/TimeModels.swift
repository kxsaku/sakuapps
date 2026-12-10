import Foundation

// Wire models for the SakuTime backend (~/sakutime/backend/app.py). Field names match the JSON exactly.

enum DayStatus: String, Codable, CaseIterable, Identifiable {
    case work, holac, sick, pto, holiday, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .work: return "Work"
        case .holac: return "Holiday hours"
        case .sick: return "Sick"
        case .pto: return "PTO"
        case .holiday: return "Holiday"
        case .off: return "Off"
        }
    }
    var hasHours: Bool { self == .work || self == .holac }
}

enum RunResult: String, Codable {
    case planned, entered, verified, mismatch, failed, skipped
    var tone: Tone {
        switch self {
        case .verified, .entered: return .ok
        case .mismatch: return .warn
        case .failed: return .bad
        case .skipped, .planned: return .neutral
        }
    }
    /// Calendar chip colour (the website colours Entered blue and Verified green).
    var chipTone: Tone { self == .entered ? .info : tone }
    var word: String {
        switch self {
        case .verified: return "Verified"
        case .entered: return "Entered"
        case .mismatch: return "Mismatch"
        case .failed: return "Failed"
        case .skipped: return "Skipped"
        case .planned: return "Rehearsal"
        }
    }
}

struct SiteRun: Codable, Equatable {
    let result: RunResult
    let hours: Double?
    let message: String?
    let screenshots: [String]
    let ts: Double?
}

struct Day: Codable, Identifiable, Equatable {
    let date: String
    let status: DayStatus
    let hours: Double?
    let note: String?
    let source: String          // default | override | holiday
    let start: String?
    let planned: Double
    let sites: [String: SiteRun?]
    var id: String { date }

    var deltek: SiteRun? { sites["deltek"] ?? nil }
    var ukg: SiteRun? { sites["ukg"] ?? nil }
    var dayNumber: Int { Int(date.suffix(2)) ?? 0 }
    var isOverride: Bool { source == "override" }

    enum CodingKeys: String, CodingKey { case date, status, hours, note, source, start, planned, sites }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        date = try c.decode(String.self, forKey: .date)
        status = try c.decode(DayStatus.self, forKey: .status)
        hours = try c.decodeIfPresent(Double.self, forKey: .hours)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "default"
        start = try c.decodeIfPresent(String.self, forKey: .start)
        planned = try c.decodeIfPresent(Double.self, forKey: .planned) ?? 0
        sites = try c.decodeIfPresent([String: SiteRun?].self, forKey: .sites) ?? [:]
    }
}

struct ReconRow: Codable, Equatable {
    let date: String
    let ukg: Double?
    let deltek: Double?
    let planned: Double?
    let mismatch: Bool
}
struct ReconTotal: Codable, Equatable { let ukg: Double; let deltek: Double; let mismatch: Bool }
struct ReconPeriod: Codable, Equatable { let start: String; let end: String; let ukg: Double; let deltek: Double; let mismatch: Bool }
struct Reconcile: Codable, Equatable {
    let days: [ReconRow]
    let month: ReconTotal
    let periods: [ReconPeriod]
    let ukg_anchor_known: Bool
}
struct Reminder: Codable, Equatable, Hashable { let kind: String; let text: String }

struct Month: Codable, Equatable {
    let ym: String
    let today: String
    let days: [Day]
    let reconcile: Reconcile
    let reminders: [Reminder]
    let paused: Bool
    let pause_flag: Bool
    let stage: Int
    let default_start: String
    let active: [String: String]      // date -> running | queued
    let now_hm: String
    let login_blocked: [String]
}

struct RunRow: Codable, Identifiable, Equatable {
    let id: Int
    let ts: Double
    let site: String
    let kind: String
    let date: String?
    let result: String            // kept as text so an unknown result never breaks the whole list
    let hours: Double?
    let message: String?
    var res: RunResult? { RunResult(rawValue: result) }
}

struct Codes: Codable, Equatable {
    var ukg: [String: String]
    var deltek: [String: String]
}
struct CodesReply: Codable {
    let codes: Codes
    let updated_at: String?            // milliseconds since 1970, as text
    var updatedText: String {
        guard let u = updated_at, let ms = Double(u) else { return "Using the defaults" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US")
        f.timeZone = TimeZone(identifier: "America/Los_Angeles"); f.dateFormat = "MMM d, yyyy 'at' h:mm a"
        return "Last changed " + f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
}

struct SessionState: Codable { let authed: Bool; let has_pin: Bool }
struct SaveDayReply: Codable { let catchup: String? }
struct BatchReply: Codable { let ok: Bool?; let message: String?; let skipped: [String]?; let error: String? }
struct BulkReply: Codable { let ok: Bool; let count: Int }
struct PauseReply: Codable { let paused: Bool; let pause_flag: Bool }

enum SiteName {
    static func label(_ s: String) -> String { s == "ukg" ? "UKG" : "Deltek" }
}

extension Double {
    /// 8 -> "8", 7.5 -> "7.5", 7.25 -> "7.25"
    var hoursText: String {
        if self == rounded() { return String(Int(self)) }
        var s = String(format: "%.2f", self)
        while s.hasSuffix("0") { s.removeLast() }
        return s
    }
}

enum Dates {
    static let iso: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static func date(_ s: String) -> Date { iso.date(from: s) ?? Date() }
    static func format(_ s: String, _ pattern: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US")
        f.timeZone = TimeZone(identifier: "America/Los_Angeles"); f.dateFormat = pattern
        return f.string(from: date(s))
    }
}
