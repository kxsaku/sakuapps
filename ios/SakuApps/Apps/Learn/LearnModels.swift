import SwiftUI

// SakuLearn wire types for ~/sakulearn/backend/app.py (read-only routes only).
// SQLite booleans arrive as 0/1, so flags use FlexBool. Canvas times are UTC ISO strings;
// every date is shown and bucketed in Pacific time (LTime).

/// The fallback a `LLenient` string takes when the server sends null, a non-string or nothing at all.
protocol LLenientDefault { static var fallback: String { get } }
enum LBlank: LLenientDefault { static var fallback: String { "" } }
enum LUntitled: LLenientDefault { static var fallback: String { "Untitled" } }

/// A String field that never fails its whole response: null, a missing key or a non-string becomes the
/// default ("" or "Untitled"). Callers still see a plain String. Missing keys are handled by the
/// KeyedDecodingContainer overload below (the synthesized decoder calls `decode`, not `decodeIfPresent`).
@propertyWrapper
struct LLenient<D: LLenientDefault>: Decodable, Hashable {
    var wrappedValue: String
    init(wrappedValue: String) { self.wrappedValue = wrappedValue }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { wrappedValue = D.fallback }
        else if let s = try? c.decode(String.self) { wrappedValue = s }
        else if let i = try? c.decode(Int.self) { wrappedValue = String(i) }
        else { wrappedValue = D.fallback }
    }
}

extension KeyedDecodingContainer {
    func decode<D>(_ type: LLenient<D>.Type, forKey key: Key) throws -> LLenient<D> {
        (try? decodeIfPresent(type, forKey: key)) ?? LLenient<D>(wrappedValue: D.fallback)
    }
}

struct FlexInt: Decodable, Hashable {
    let value: Int
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let i = try? c.decode(Int.self) { value = i }
        else if let s = try? c.decode(String.self) { value = Int(s) ?? 0 }
        else if let f = try? c.decode(Double.self) { value = Int(f) }
        else { value = 0 }
    }
}

struct LCourse: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let code: String?
    let status: String?
    let is_service: Bool?
    let current_score: Double?
    let current_grade: String?
    let term_name: String?
    let workflow_state: String?

    var isActive: Bool { (status ?? "active") == "active" }
    var isService: Bool { is_service ?? false }
    /// "CS 101 : Intro to Computers" -> "Intro to Computers"
    var shortName: String {
        if let r = name.range(of: " : ") { return String(name[r.upperBound...]) }
        return name
    }
    var shortCode: String {
        if let c = code, !c.isEmpty { return c }
        if let r = name.range(of: " : ") { return String(name[..<r.lowerBound]) }
        return name
    }
}

struct LAssignment: Decodable, Identifiable, Hashable {
    let id: Int
    let course_id: Int?
    let name: String
    let due_at: String?
    let unlock_at: String?
    let lock_at: String?
    let points_possible: Double?
    let sub_state: String?
    let score: Double?
    let sub_grade: String?
    let submitted_at: String?
    let graded_at: String?
    let html_url: String?
    let late: FlexBool?
    let missing: FlexBool?
    let excused: FlexBool?
    let locked_for_user: FlexBool?
    let lock_explanation: String?
    let quiz_id: Int?
    let discussion_topic_id: Int?
    let submission_types_json: String?
    let description: String?
    let course_name: String?
    let course_code: String?
    let manually_locked: FlexBool?
    let rubric_json: String?
    let submission_comments_json: String?
    let canvas_url: String?

    var due: Date? { LTime.parse(due_at) }
    var isLate: Bool { late?.value ?? false }
    var isMissing: Bool { missing?.value ?? false }
    var isExcused: Bool { excused?.value ?? false }
    var isLocked: Bool { (locked_for_user?.value ?? false) || (manually_locked?.value ?? false) }
    var submissionTypes: [String] {
        guard let s = submission_types_json, let d = s.data(using: .utf8),
              let a = try? JSONSerialization.jsonObject(with: d) as? [String] else { return [] }
        return a
    }
    var kind: Kind {
        if quiz_id != nil || submissionTypes.contains("online_quiz") { return .quiz }
        if discussion_topic_id != nil || submissionTypes.contains("discussion_topic") { return .discussion }
        if submissionTypes.contains("external_tool") { return .tool }
        if submissionTypes.contains(where: { $0.hasPrefix("online_") }) { return .submit }
        return .other
    }
    enum Kind { case quiz, discussion, tool, submit, other }

    var statusText: (String, Tone)? {
        if isExcused { return ("Excused", .neutral) }
        if let s = score, let p = points_possible, p > 0, sub_state == "graded" || graded_at != nil {
            return ("\(LFmt.num(s)) / \(LFmt.num(p))", s / p >= 0.7 ? .ok : (s / p >= 0.6 ? .warn : .bad))
        }
        if isMissing { return ("Missing", .bad) }
        switch sub_state {
        case "submitted", "pending_review": return (isLate ? "Submitted late" : "Submitted", .info)
        case "graded": return ("Graded", .ok)
        default: return nil
        }
    }
}

struct LActivity: Decodable, Identifiable, Hashable {
    let type: String
    @LLenient<LUntitled> var title: String
    let course_name: String?
    let course_id: Int?
    let timestamp: String?
    let id: Int
    let author: String?
    let score: Double?
    let points_possible: Double?
    let grade: String?
    var key: String { "\(type)-\(id)" }
}

struct LAnnouncement: Decodable, Identifiable, Hashable {
    let id: Int
    @LLenient<LUntitled> var title: String
    let message: String?
    let posted_at: String?
    let author_name: String?
    let course_id: Int?
    let course_name: String?
}

struct LSyncLog: Decodable, Hashable {
    let started_at: String?
    let completed_at: String?
    let status: String?
    let items_synced: Int?
    let error_text: String?
}

struct LGradeCourse: Decodable, Hashable {
    let course_id: Int
    let course_name: String
    let code: String?
    let score: Double?
    let grade: String?
    let gpa: Double?
}

struct LCompleted: Decodable, Hashable {
    let course_id: Int
    let course_name: String
    let code: String?
    let term_name: String?
    let term_start: String?
    let score: Double?
    let grade: String?
    let gpa: Double?
}

struct LGPA: Decodable, Hashable {
    let gpa: Double?
    let courses_counted: Int?
    let courses: [LGradeCourse]?
    let cumulative_gpa: Double?
    let cumulative_courses_counted: Int?
    let completed: [LCompleted]?
}

struct LDashboard: Decodable {
    let courses: [LCourse]
    let gpa: LGPA?
    let grouped_upcoming: [String: [LAssignment]]
    let missing: [LAssignment]?
    let announcements: [LAnnouncement]?
    let activity: [LActivity]?
    let last_sync: LSyncLog?
}

struct LSyncStatus: Decodable {
    struct Progress: Decodable { let status: String?; let step: String?; let percent: Int? }
    let progress: Progress?
    let last_sync: LSyncLog?
    let token_status: String?
    let token_error_at: String?
}

struct LForecast: Decodable {
    struct Item: Decodable, Hashable { let id: Int; let name: String; let course_name: String?; let estimated_hours: Double? }
    struct Day: Decodable, Hashable {
        let date: String
        let day_name: String?
        let day_num: Int?
        let intensity: String?
        let total_hours: Double?
        let assignments: [Item]
    }
    struct Summary: Decodable { let assignments: Int?; let hours: Double?; let intensity: String? }
    let days: [Day]
    let this_week_summary: Summary?
}

struct LCourseGrades: Decodable {
    struct Group: Decodable, Identifiable {
        let id: Int
        @LLenient<LUntitled> var name: String
        let weight: Double?
        let earned: Double?
        let possible: Double?
        let percentage: Double?
        let assignments: [LAssignment]
    }
    let canvas_score: Double?
    let canvas_grade: String?
    let weighted_percentage: Double?
    let weighted_grade: String?
    let grade_source: String?
    let groups: [Group]
}

struct LModule: Decodable, Identifiable {
    struct Item: Decodable, Identifiable, Hashable {
        let id: Int
        @LLenient<LUntitled> var title: String
        @LLenient<LBlank> var type: String
        let html_url: String?
        let external_url: String?
        let content_id: Int?
        let page_url: String?
        let completed: FlexBool?
    }
    let id: Int
    let name: String
    let state: String?
    let items_count: Int?
    let items_completed_count: Int?
    let items: [Item]
}

struct LDiscussion: Decodable, Identifiable, Hashable {
    let id: Int
    @LLenient<LUntitled> var title: String
    let posted_at: String?
    let last_reply_at: String?
    let author_name: String?
    let discussion_subentry_count: Int?
    let unread_count: Int?
}

struct LCalendar: Decodable {
    struct Event: Decodable, Identifiable, Hashable {
        let id: Int
        @LLenient<LUntitled> var title: String
        let start_at: String?
        let end_at: String?
        let context_code: String?
    }
    let events: [Event]
    let assignments: [LAssignment]
}

struct LSearch: Decodable {
    struct Hit: Decodable, Identifiable, Hashable {
        let id: Int
        let name: String?
        let title: String?
        let due_at: String?
        let posted_at: String?
        let course_id: Int?
        let course_name: String?
        var label: String { name ?? title ?? "" }
    }
    let courses: [LCourse]?
    let assignments: [Hit]?
    let announcements: [Hit]?
    let modules: [Hit]?
}

struct LProductivity: Decodable {
    struct Timing: Decodable { let early: Int?; let on_time: Int?; let last_minute: Int?; let late: Int? }
    let total_submissions: Int?
    let avg_hours_before_due: Double?
    let current_streak: Int?
    let longest_streak: Int?
    let timing: Timing?
}

// Canvas conversations (Inbox). Canvas shapes, so everything is optional.
struct LParticipant: Decodable, Hashable { let id: Int?; let name: String? }
struct LConversation: Decodable, Identifiable, Hashable {
    let id: Int
    let subject: String?
    let workflow_state: String?
    let last_message: String?
    let last_message_at: String?
    let message_count: Int?
    let participants: [LParticipant]?
    let context_name: String?
    var unread: Bool { workflow_state == "unread" }
}
struct LMessage: Decodable, Identifiable, Hashable {
    struct Attachment: Decodable, Hashable { let id: Int?; let display_name: String?; let url: String? }
    let id: Int
    let author_id: Int?
    let body: String?
    let created_at: String?
    let attachments: [Attachment]?
}
struct LConversationDetail: Decodable {
    let id: Int
    let subject: String?
    let messages: [LMessage]?
    let participants: [LParticipant]?
}
struct LUnread: Decodable { let unread_count: FlexInt? }

struct LComment: Decodable, Hashable { let author_name: String?; let comment: String?; let created_at: String? }
struct LRubric: Decodable, Hashable { let description: String?; let long_description: String?; let points: Double? }

// MARK: - Time (always Pacific)

enum LTime {
    static let zone = TimeZone(identifier: "America/Los_Angeles")!
    static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }
    static var now: Date { Demo.isOn ? Demo.fixedNow : Date() }

    private static let plain: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    private static let day: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = zone; f.dateFormat = "yyyy-MM-dd"; return f
    }()

    /// Canvas "…Z", Python "…+00:00" with microseconds, or a bare "yyyy-MM-dd" (Pacific day).
    static func parse(_ s: String?) -> Date? {
        guard var s, !s.isEmpty else { return nil }
        if s.count == 10 { return day.date(from: s) }
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
            s.removeSubrange(dot..<end)
        }
        if s.hasSuffix("+00:00") { s = String(s.dropLast(6)) + "Z" }
        if !s.contains("Z"), !s.contains("+"), s.count == 19 { s += "Z" }
        return plain.date(from: s)
    }

    private static func fmt(_ pattern: String) -> DateFormatter {
        let f = DateFormatter(); f.timeZone = zone; f.locale = Locale(identifier: "en_US"); f.dateFormat = pattern; return f
    }
    static let timeF = fmt("h:mm a")
    static let dayF = fmt("EEE, MMM d")
    static let shortF = fmt("MMM d")
    static let weekdayF = fmt("EEEE")
    static let monthF = fmt("MMMM yyyy")
    static let keyF = fmt("yyyy-MM-dd")

    static func key(_ d: Date) -> String { keyF.string(from: d) }

    /// "Today 11:59 PM", "Tomorrow 9:00 AM", "Friday 11:59 PM" (this week), "Mon, Dec 21 11:59 PM".
    static func due(_ d: Date?) -> String {
        guard let d else { return "No due date" }
        let cal = calendar
        let t = timeF.string(from: d)
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        switch days {
        case 0: return "Today \(t)"
        case 1: return "Tomorrow \(t)"
        case -1: return "Yesterday \(t)"
        case 2..<7: return "\(weekdayF.string(from: d)) \(t)"
        default: return "\(dayF.string(from: d)) \(t)"
        }
    }

    static func ago(_ s: String?) -> String { Ago.text(parse(s), now: now) }
}

enum LFmt {
    static func num(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%.1f", v)
    }
    static func pct(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0) } ?? "–" }
    static func gpa(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "–" }

    /// Letter for a percentage when the server sends none (Canvas often leaves current_grade empty).
    static func letter(_ pct: Double?) -> String? {
        guard let p = pct else { return nil }
        switch p {
        case 90...: return "A"
        case 80..<90: return "B"
        case 70..<80: return "C"
        case 60..<70: return "D"
        default: return "F"
        }
    }

    /// Canvas HTML -> readable text for previews.
    static func plain(_ html: String?) -> String {
        guard let html, !html.isEmpty else { return "" }
        var s = html.replacingOccurrences(of: "<br\\s*/?>|</p>|</div>|</li>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&ldquo;", "“"), ("&rdquo;", "”"), ("&mdash;", "—"), ("&ndash;", "–")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = s.replacingOccurrences(of: "\n\\s*\n+", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Server errors about Canvas carry raw request text with URLs; never show that.
    static func clean(_ e: Error) -> String {
        let m = e.localizedDescription
        if m.contains("http") || m.count > 160 { return "Canvas didn't answer. Try again in a minute." }
        return m
    }
}

/// Courses carry no colour from Canvas here, so each gets a steady one from its id.
enum LColor {
    static let set: [Color] = ([0x7FB2F0, 0xF0A36E, 0x8FD18F, 0xD88FD0, 0xE6C86A, 0x6FCFCF, 0xA59BF0, 0xEF8A8A] as [UInt32]).map { Color(hex: $0) }
    static func of(_ id: Int?) -> Color { set[abs(id ?? 0) % set.count] }
}
