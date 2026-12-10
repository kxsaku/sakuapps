import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// SakuLearn "Work" area: the full assignment page (AssignmentDetail.jsx), graded discussions, the submission
// form, quiz info, external tools, Smart Study and Summary, and the link router used by Canvas HTML and modules.
// Second half (discussion thread, editor, Canvas HTML view, media, page and file screens, demo) is in LearnWork2.swift.

// MARK: - Models

/// A Canvas value that may arrive as a string or a number (grades, rubric points).
struct LWorkFlexString: Decodable, Hashable {
    let value: String
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let f = try? c.decode(Double.self) { value = LWorkFmt.num(f) }
        else { value = "" }
    }
}

struct LWorkFlexDouble: Decodable, Hashable {
    let value: Double?
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let f = try? c.decode(Double.self) { value = f }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
}

/// GET /api/assignments/:id (app.py api_assignment): the DB row plus a live Canvas submission merge.
struct LWorkAssignment: Decodable, Identifiable, Hashable {
    let id: Int
    let course_id: Int?
    let name: String?
    let description: String?
    let due_at: String?
    let unlock_at: String?
    let lock_at: String?
    let points_possible: Double?
    let submission_types_json: String?
    let allowed_extensions_json: String?
    let html_url: String?
    let quiz_id: Int?
    let discussion_topic_id: Int?
    let external_tool_tag_json: String?
    let rubric_json: String?
    let lock_explanation: String?
    let locked_for_user: FlexBool?
    let manually_locked: FlexBool?
    let sub_state: String?
    let score: Double?
    let sub_grade: LWorkFlexString?
    let submitted_at: String?
    let graded_at: String?
    let attempt: FlexInt?
    let late: FlexBool?
    let missing: FlexBool?
    let excused: FlexBool?
    let course_name: String?
    let course_code: String?
    let canvas_url: String?
    let submission_comments_json: String?

    var title: String { name ?? "Assignment" }
    var types: [String] { LWorkText.strings(submission_types_json) }
    var extensions: [String] { LWorkText.strings(allowed_extensions_json).map { $0.lowercased() } }
    var isQuiz: Bool { (quiz_id ?? 0) != 0 }
    var isExternalTool: Bool { types.contains("external_tool") }
    var isDiscussion: Bool { types.contains("discussion_topic") }
    var isOnlineText: Bool { types.contains("online_text_entry") }
    var lockedForUser: Bool { locked_for_user?.value ?? false }
    var isMissing: Bool { missing?.value ?? false }
    var isLate: Bool { late?.value ?? false }

    var toolName: String? {
        guard let s = external_tool_tag_json, let d = s.data(using: .utf8),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let t = o["resource_title"] as? String
        return (t ?? "").isEmpty ? nil : t
    }

    /// The Canvas page for this assignment, built from the browser-facing Canvas domain when the server sends it.
    var canvasAssignmentURL: String? {
        let base = (canvas_url ?? "").replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        if !base.isEmpty, let c = course_id { return "\(base)/courses/\(c)/assignments/\(id)" }
        return html_url
    }

    var rubric: [LWorkRubricItem] {
        guard let d = rubric_json?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([LWorkRubricItem].self, from: d)) ?? []
    }
    var comments: [LWorkComment] {
        guard let d = submission_comments_json?.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([LWorkComment].self, from: d)) ?? []
    }
}

struct LWorkRubricItem: Decodable, Hashable {
    let description: String?
    let long_description: String?
    let points: LWorkFlexDouble?
}

struct LWorkComment: Decodable, Hashable {
    let author_name: String?
    let comment: String?
    let created_at: String?
}

/// GET /api/assignments/:id/quiz-info (read-only since the Oct 27 fix).
struct LWorkQuizInfo: Decodable {
    struct Quiz: Decodable {
        let title: String?
        let time_limit: Double?
        let question_count: Int?
        let points_possible: Double?
        let allowed_attempts: Int?
        let scoring_policy: String?
        let quiz_type: String?
        let one_question_at_a_time: Bool?
        let html_url: String?
    }
    struct Attempt: Decodable {
        let attempt: Int?
        let score: Double?
        let kept_score: Double?
    }
    struct Open: Decodable {
        let id: Int?
        let attempt: Int?
        let answered: Int?
        let total: Int?
    }
    let quiz: Quiz
    let attempts: [Attempt]?
    let attempts_used: Int?
    let needs_browser: Bool?
    let open_submission: Open?
}

struct LWorkStudy: Decodable {
    let guide: String?
    let cached: Bool?
    let items_processed: Int?
    let items_failed: Int?
    let modules_included: Int?
    let error: String?
}

struct LWorkSummary: Decodable {
    struct Usage: Decodable { let total_tokens: Int? }
    let summary: String?
    let title: String?
    let usage: Usage?
}

struct LWorkSummaryRequest: Hashable {
    let type: String          // page | assignment | html | text
    let contentId: String?
    let courseId: Int?
    let text: String?
    let title: String?
}

/// POST /api/inbox/upload reply (used for discussion attachments).
struct LWorkAttachmentRef: Decodable, Identifiable, Hashable {
    let id: Int
    let display_name: String?
    let size: FlexInt?
    let content_type: String?
}

/// A file the user picked, copied into the app's temporary folder so it can be read later.
struct LWorkPickedFile: Identifiable, Hashable {
    let id: UUID
    let name: String
    let url: URL
    let size: Int
    let mime: String
}

// MARK: - Links (CanvasContent rewriteCanvasLinks + ModuleList routing)

/// An in-app destination for a Canvas link. `module(courseId:)` means the course page (its modules).
enum LWorkLink: Hashable {
    case assignment(Int)
    case page(courseId: Int, url: String)
    case discussion(courseId: Int, topicId: Int)
    case file(courseId: Int, fileId: Int)
    case module(courseId: Int)
    case external(URL)
}

enum LWorkRouter {
    /// utils.js rewriteCanvasLinks, same patterns in the same order.
    static func canvasLink(_ href: String) -> LWorkLink? {
        if let m = match(#"/courses/(\d+)/pages/([^?#]+)"#, href), let c = Int(m[0]) { return .page(courseId: c, url: m[1]) }
        if let m = match(#"/courses/(\d+)/assignments/(\d+)"#, href), let a = Int(m[1]) { return .assignment(a) }
        if let m = match(#"/courses/(\d+)/discussion_topics/(\d+)"#, href), let c = Int(m[0]), let t = Int(m[1]) {
            return .discussion(courseId: c, topicId: t)
        }
        if let m = match(#"/courses/(\d+)/modules/?$"#, href), let c = Int(m[0]) { return .module(courseId: c) }
        if let m = match(#"/courses/(\d+)/files/(\d+)"#, href), let c = Int(m[0]), let f = Int(m[1]) { return .file(courseId: c, fileId: f) }
        if let m = match(#"/courses/(\d+)/?$"#, href), let c = Int(m[0]) { return .module(courseId: c) }
        return nil
    }

    /// Any href from Canvas HTML: an in-app route when it is a Canvas page we show natively, otherwise an
    /// absolute URL (relative links resolve against the Canvas site).
    static func resolve(_ href: String, base: URL?) -> LWorkLink? {
        let h = href.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty || h.hasPrefix("#") || h.lowercased().hasPrefix("javascript:") { return nil }
        if let l = canvasLink(h) { return l }
        if let u = URL(string: h), u.scheme != nil { return .external(u) }
        if let b = base, let u = URL(string: h, relativeTo: b)?.absoluteURL { return .external(u) }
        return nil
    }

    /// ModuleList.jsx handleItemClick. `assignments` lets a Quiz item find the assignment that wraps it.
    static func moduleItem(type: String, contentId: Int?, pageUrl: String?, htmlUrl: String?, externalUrl: String?,
                           courseId: Int, assignments: [LAssignment]) -> LWorkLink? {
        func ext(_ s: String?) -> LWorkLink? { s.flatMap { URL(string: $0) }.map { LWorkLink.external($0) } }
        switch type {
        case "SubHeader": return nil
        case "Assignment": return contentId.map { LWorkLink.assignment($0) }
        case "Quiz":
            if let a = assignments.first(where: { $0.quiz_id != nil && $0.quiz_id == contentId }) { return .assignment(a.id) }
            return contentId.map { LWorkLink.assignment($0) }
        case "Page":
            if let p = pageUrl, !p.isEmpty { return .page(courseId: courseId, url: p) }
            if let h = htmlUrl, let m = match(#"/pages/([^?#]+)"#, h) { return .page(courseId: courseId, url: m[0]) }
            return nil
        case "Discussion": return contentId.map { LWorkLink.discussion(courseId: courseId, topicId: $0) }
        case "File": return contentId.map { LWorkLink.file(courseId: courseId, fileId: $0) }
        case "ExternalUrl": return ext(externalUrl) ?? ext(htmlUrl)
        case "ExternalTool": return ext(htmlUrl)
        default: return ext(htmlUrl)
        }
    }

    /// Convenience for the existing module model. LModule.Item has no `page_url`; pass it when the model gains it.
    static func moduleItem(_ item: LModule.Item, pageUrl: String? = nil, courseId: Int, assignments: [LAssignment]) -> LWorkLink? {
        moduleItem(type: item.type, contentId: item.content_id, pageUrl: pageUrl, htmlUrl: item.html_url,
                   externalUrl: item.external_url, courseId: courseId, assignments: assignments)
    }

    static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        var out: [String] = []
        for i in 1..<max(1, m.numberOfRanges) {
            let r = m.range(at: i)
            out.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return out
    }
}

/// The screen for any in-app link (assignment, page, discussion, file). `.module` and `.external` render nothing:
/// the caller routes `.module` to the course page and presents `.external` in `SafariSheet`.
struct LWorkModuleItemDestination: View {
    @ObservedObject var store: LearnStore
    let link: LWorkLink
    let onTakeQuiz: (Int, Int, Int) -> Void
    let onAIWrite: (LWorkAssignment, String) -> Void
    let onCanvasLink: (LWorkLink) -> Void

    init(store: LearnStore, link: LWorkLink, onTakeQuiz: @escaping (Int, Int, Int) -> Void,
         onAIWrite: @escaping (LWorkAssignment, String) -> Void, onCanvasLink: @escaping (LWorkLink) -> Void) {
        self.store = store; self.link = link
        self.onTakeQuiz = onTakeQuiz; self.onAIWrite = onAIWrite; self.onCanvasLink = onCanvasLink
    }

    var body: some View {
        switch link {
        case .assignment(let id):
            LWorkAssignmentScreen(store: store, assignmentId: id, onTakeQuiz: onTakeQuiz, onAIWrite: onAIWrite, onCanvasLink: onCanvasLink)
        case .page(let c, let u):
            LWorkPageScreen(store: store, courseId: c, pageURL: u, onCanvasLink: onCanvasLink)
        case .discussion(let c, let t):
            LWorkDiscussionScreen(store: store, courseId: c, topicId: t, onCanvasLink: onCanvasLink)
        case .file(let c, let f):
            LWorkFileScreen(store: store, courseId: c, fileId: f)
        case .module, .external:
            EmptyView()
        }
    }
}

// MARK: - Store calls

extension LearnStore {
    func workAssignment(_ id: Int) async throws -> LWorkAssignment {
        try await fetchKept("api/assignments/\(id)", timeout: 30)
    }

    func workQuizInfo(_ id: Int) async throws -> LWorkQuizInfo {
        try await fetchKept("api/assignments/\(id)/quiz-info", timeout: 40)
    }

    /// The dashboard's row for an assignment (title, course, due), for drawing a page header before it loads.
    func knownAssignment(_ id: Int) -> LAssignment? {
        guard let d = dashboard else { return nil }
        if let m = d.missing?.first(where: { $0.id == id }) { return m }
        for list in d.grouped_upcoming.values {
            if let a = list.first(where: { $0.id == id }) { return a }
        }
        return nil
    }

    /// Keyword-based "discussion" / "essay" / "other" (no AI, no writes).
    func workAIType(_ id: Int) async -> String? {
        struct R: Decodable { let type: String? }
        let r: R? = try? await fetch("api/assignments/\(id)/ai-type", timeout: 30)
        return r?.type
    }

    /// Mints a one-time LTI launch URL for an external-tool assignment. Never retried or prefetched.
    func workLaunchURL(_ id: Int) async throws -> URL? {
        struct R: Decodable { let url: String? }
        let d = try await api.raw("GET", "api/assignments/\(id)/launch-url", timeout: 30).0
        let r: R = try api.decodeJSON(d)
        return r.url.flatMap { URL(string: $0) }
    }

    /// Local "can't earn points" override used by the Dashboard (moves the item to Locked, or back).
    func workSetLock(_ id: Int, locked: Bool) async throws {
        try await api.raw(locked ? "POST" : "DELETE", "api/assignments/\(id)/lock")
    }

    func workAssignmentDiscussion(_ id: Int) async throws -> LWorkTopic {
        try await fetch("api/assignments/\(id)/discussion", timeout: 40)
    }

    func workDiscussion(course: Int, topic: Int) async throws -> LWorkTopic {
        try await fetch("api/courses/\(course)/discussions/\(topic)", timeout: 40)
    }

    /// Posts to Canvas: a top-level entry (`entry == nil`) or a reply to an entry. For graded discussions the
    /// first entry is the submission; `assignmentId` makes the server re-sync that submission.
    func workReply(course: Int, topic: Int, entry: Int?, html: String, assignmentId: Int?, attachmentIds: [Int]) async throws {
        var body: [String: Any] = ["message": html]
        if let assignmentId { body["assignment_id"] = assignmentId }
        if !attachmentIds.isEmpty { body["attachment_ids"] = attachmentIds }
        let path: String
        if let entry { path = "api/courses/\(course)/discussions/\(topic)/entries/\(entry)/reply" }
        else { path = "api/courses/\(course)/discussions/\(topic)/reply" }
        try await api.raw("POST", path, json: body, timeout: 60)
    }

    /// One multipart `file` field, the way the web app's FormData uploads are sent.
    func workMultipart(_ path: String, file: LWorkPickedFile, timeout: TimeInterval = 180) async throws -> Data {
        let data = try Data(contentsOf: file.url)
        let boundary = "SakuApps-\(UUID().uuidString)"
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        let safe = file.name.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        add("--\(boundary)\r\n")
        add("Content-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\n")
        add("Content-Type: \(file.mime)\r\n\r\n")
        body.append(data)
        add("\r\n--\(boundary)--\r\n")
        return try await api.body("POST", path, data: body, contentType: "multipart/form-data; boundary=\(boundary)", timeout: timeout, retry: true).0
    }

    /// Discussion and message attachments (Canvas "conversation attachments" folder).
    func workInboxUpload(_ file: LWorkPickedFile) async throws -> LWorkAttachmentRef {
        let d = try await workMultipart("api/inbox/upload", file: file)
        return try api.decodeJSON(d)
    }

    /// Step 1-2 of a file submission: puts the file into the assignment's submission files.
    func workUploadSubmissionFile(course: Int, assignment: Int, file: LWorkPickedFile) async throws -> Int {
        struct R: Decodable { let file_id: Int?; let error: String? }
        let d = try await workMultipart("api/courses/\(course)/assignments/\(assignment)/upload", file: file)
        let r: R = try api.decodeJSON(d)
        guard let id = r.file_id else { throw APIError.server(status: 400, message: r.error ?? "Upload failed for \(file.name)") }
        return id
    }

    /// The real submission (a new attempt on Canvas).
    func workSubmit(course: Int, assignment: Int, body: [String: Any]) async throws {
        try await api.raw("POST", "api/courses/\(course)/assignments/\(assignment)/submit", json: body, timeout: 90)
    }

    /// Inline image for the rich text editor; returns the embeddable (verifier-signed) URL.
    func workRCEUpload(_ file: LWorkPickedFile) async throws -> String {
        struct R: Decodable { let location: String?; let error: String? }
        let d = try await workMultipart("api/canvas/rce-upload", file: file)
        let r: R = try api.decodeJSON(d)
        guard let loc = r.location, !loc.isEmpty else { throw APIError.server(status: 400, message: r.error ?? "Image upload failed") }
        return loc
    }

    func workStudy(course: Int, assignment: Int, regenerate: Bool) async throws -> LWorkStudy {
        let d = try await api.raw("POST", "api/courses/\(course)/assignments/\(assignment)/study",
                                  json: ["regenerate": regenerate], timeout: 125).0
        return try api.decodeJSON(d)
    }

    func workSummarize(_ r: LWorkSummaryRequest) async throws -> LWorkSummary {
        var body: [String: Any] = ["type": r.type, "text": r.text ?? "", "title": r.title ?? "Content"]
        if let c = r.contentId { body["content_id"] = c }
        if let c = r.courseId { body["course_id"] = c }
        let d = try await api.raw("POST", "api/content/summarize", json: body, timeout: 90).0
        return try api.decodeJSON(d)
    }

    func workPage(course: Int, url: String) async throws -> LWorkPage {
        let raw = url.removingPercentEncoding ?? url
        let enc = raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
        return try await fetch("api/courses/\(course)/pages/\(enc)", timeout: 40)
    }

    func workFileInfo(course: Int, file: Int) async throws -> LWorkFileInfo {
        try await fetch("api/courses/\(course)/files/\(file)/url", timeout: 30)
    }

    /// Downloads a Canvas file through the server (counts as a Canvas view).
    func workFileDownload(_ file: Int, name: String) async throws -> URL {
        try await api.download("api/files/\(file)/proxy", as: name, retry: true)
    }

    /// Sessionless LTI launch for an embedded tool (login-equivalent, single use).
    func workLTILaunch(course: Int, url: String) async throws -> URL? {
        struct R: Decodable { let url: String? }
        let d = try await api.raw("GET", "api/lti/launch?course_id=\(course)&url=\(LWorkText.uri(url))", timeout: 30).0
        let r: R = try api.decodeJSON(d)
        return r.url.flatMap { URL(string: $0) }
    }

    /// Instructure Media resolve. Returns the raw JSON (handed straight to the web view) only when it has sources.
    func workLTIMediaJSON(course: Int, url: String) async throws -> String? {
        let d = try await api.raw("GET", "api/lti/media?course_id=\(course)&url=\(LWorkText.uri(url))", timeout: 60).0
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let sources = o["sources"] as? [Any], !sources.isEmpty else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Canvas media through the server proxy (DASH is joined server-side); saved to a temporary file.
    func workMediaStream(_ url: String, name: String) async throws -> URL {
        try await api.download("api/media/stream?url=\(LWorkText.uri(url))", as: name, retry: true)
    }

    func workMediaThumbnail(_ url: String) async -> UIImage? {
        guard let d = try? await api.raw("GET", "api/media/thumbnail?url=\(LWorkText.uri(url))", timeout: 60).0 else { return nil }
        return UIImage(data: d)
    }
}

// MARK: - Formatting and text helpers (utils.js ports)

enum LWorkFmt {
    /// JS number printing for scores: up to two decimals, no trailing zeros.
    static func num(_ v: Double) -> String {
        let r = (v * 100).rounded() / 100
        if r == r.rounded(), abs(r) < 1e12 { return String(Int(r)) }
        var s = String(format: "%.2f", r)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }

    private static let dateTimeF: DateFormatter = {
        let f = DateFormatter(); f.timeZone = LTime.zone; f.locale = Locale(identifier: "en_US"); f.dateFormat = "MMM d h:mm a"; return f
    }()

    /// utils.js formatDateTime ("Dec 10 11:59 PM"), always Pacific.
    static func dateTime(_ s: String?) -> String {
        guard let d = LTime.parse(s) else { return "" }
        return dateTimeF.string(from: d)
    }

    /// utils.js timeAgo.
    static func ago(_ s: String?) -> String {
        guard let d = LTime.parse(s) else { return "" }
        let sec = Int(LTime.now.timeIntervalSince(d))
        if sec < 60 { return "just now" }
        let m = sec / 60
        if m < 60 { return "\(m)m ago" }
        let h = m / 60
        if h < 24 { return "\(h)h ago" }
        return "\(h / 24)d ago"
    }

    /// Attachment chip size (B / KB / MB, one decimal).
    static func size(_ n: Int) -> String {
        if n < 1024 { return "\(n) B" }
        if n < 1_048_576 { return String(format: "%.1f KB", Double(n) / 1024) }
        return String(format: "%.1f MB", Double(n) / 1_048_576)
    }

    /// Submission file list size (KB without decimals, MB with one).
    static func fileSize(_ n: Int) -> String {
        n < 1_048_576 ? String(format: "%.0f KB", Double(n) / 1024) : String(format: "%.1f MB", Double(n) / 1_048_576)
    }

    /// utils.js gradeColor (percentage).
    static func gradeColor(_ pct: Double?) -> Color {
        guard let p = pct else { return Palette.text3 }
        if p >= 90 { return Palette.ok }
        if p >= 80 { return Palette.info }
        if p >= 60 { return Palette.warn }
        return Palette.bad
    }
}

enum LWorkText {
    static func strings(_ s: String?) -> [String] {
        guard let s, let d = s.data(using: .utf8), let a = try? JSONSerialization.jsonObject(with: d) as? [Any] else { return [] }
        return a.compactMap { $0 as? String }
    }

    /// A Swift string as a JavaScript string literal (JSON escaping, `/` escaped so `</script>` is safe).
    static func jsLiteral(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let t = String(data: d, encoding: .utf8), t.count >= 2 else { return "\"\"" }
        return String(t.dropFirst().dropLast())
    }

    /// encodeURIComponent.
    static func uri(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Escape for an HTML attribute value.
    static func attr(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}",
        "rsquo": "\u{2019}", "lsquo": "\u{2018}", "ldquo": "\u{201C}", "rdquo": "\u{201D}",
        "mdash": "\u{2014}", "ndash": "\u{2013}", "hellip": "\u{2026}", "copy": "\u{00A9}", "reg": "\u{00AE}",
        "trade": "\u{2122}", "bull": "\u{2022}", "middot": "\u{00B7}", "deg": "\u{00B0}", "times": "\u{00D7}",
        "divide": "\u{00F7}", "laquo": "\u{00AB}", "raquo": "\u{00BB}", "eacute": "\u{00E9}", "egrave": "\u{00E8}",
        "aacute": "\u{00E1}", "iacute": "\u{00ED}", "oacute": "\u{00F3}", "uacute": "\u{00FA}", "ntilde": "\u{00F1}",
        "uuml": "\u{00FC}", "ouml": "\u{00F6}", "auml": "\u{00E4}", "ccedil": "\u{00E7}", "shy": "",
    ]

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = ""
        var i = s.startIndex
        while i < s.endIndex {
            if s[i] == "&", let semi = s[i...].prefix(12).firstIndex(of: ";") {
                let name = String(s[s.index(after: i)..<semi])
                if let r = entity(name) {
                    out += r
                    i = s.index(after: semi)
                    continue
                }
            }
            out.append(s[i])
            i = s.index(after: i)
        }
        return out
    }

    private static func entity(_ name: String) -> String? {
        if name.hasPrefix("#x") || name.hasPrefix("#X") {
            guard let v = UInt32(name.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) else { return nil }
            return String(Character(u))
        }
        if name.hasPrefix("#") {
            guard let v = UInt32(name.dropFirst()), let u = Unicode.Scalar(v) else { return nil }
            return String(Character(u))
        }
        return named[name.lowercased()]
    }

    /// utils.js canvasTextToPlain: Canvas HTML fragments to text with line breaks kept.
    static func plain(_ str: String?) -> String {
        guard var s = str, !s.isEmpty else { return "" }
        s = s.replacingOccurrences(of: "\r\n?", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "\n", with: " ")
        s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "</(p|div|li|h[1-6]|tr)>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<(script|style)\\b[^>]*>[\\s\\S]*?</\\1>", with: "", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        s = decodeEntities(s)
        s = s.replacingOccurrences(of: "[ \\t\\u00A0]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// utils.js parseLockExplanation: readable text plus the course modules link (hidden JS anchors dropped).
    static func lock(_ str: String?) -> (text: String, modules: String?) {
        guard let s = str, !s.isEmpty else { return ("", nil) }
        var modules: String?
        if let re = try? NSRegularExpression(pattern: #"href\s*=\s*["']([^"']+)["']"#, options: [.caseInsensitive]) {
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
                let href = decodeEntities(ns.substring(with: m.range(at: 1)))
                if href.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil, href.contains("/modules") {
                    modules = href
                    break
                }
            }
        }
        var t = s.replacingOccurrences(of: #"<([a-z0-9]+)\b[^>]*style\s*=\s*["'][^"']*display:\s*none[^"']*["'][^>]*>[\s\S]*?</\1>"#,
                                       with: "", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"<div\b[^>]*class\s*=\s*["'][^"']*spinner[^"']*["'][^>]*>\s*</div>"#,
                                   with: "", options: [.regularExpression, .caseInsensitive])
        return (plain(t), modules)
    }

    /// SubmissionForm.jsx htmlIsEmpty: an editor with no typed content still emits markup like "<p><br></p>".
    static func htmlIsEmpty(_ html: String) -> Bool {
        if html.isEmpty { return true }
        let txt = html.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let embed = html.range(of: "<(img|iframe|video|audio|table)\\b", options: [.regularExpression, .caseInsensitive]) != nil
        return txt.isEmpty && !embed
    }

    /// Regex replace with a closure (for the markdown ports).
    static func replace(_ s: String, _ pattern: String, _ f: (String) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        let ns = s as NSString
        var out = s
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
            guard let r = Range(m.range, in: out) else { continue }
            out.replaceSubrange(r, with: f(ns.substring(with: m.range)))
        }
        return out
    }

    private static func rx(_ s: String, _ pattern: String, _ template: String) -> String {
        s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    /// SmartStudyModal.jsx renderMarkdown.
    static func studyHTML(_ text: String) -> String {
        if text.isEmpty { return "" }
        var h = replace(text, "```[\\s\\S]*?```") { m in
            var code = String(m.dropFirst(3))
            code = code.replacingOccurrences(of: "^\\w*\\n", with: "", options: .regularExpression)
            if code.count >= 3 { code = String(code.dropLast(3)) }
            return "<pre><code>" + code.replacingOccurrences(of: "<", with: "&lt;") + "</code></pre>"
        }
        h = rx(h, "`([^`]+)`", "<code>$1</code>")
        h = rx(h, "(?m)^#### (.+)$", "<h4>$1</h4>")
        h = rx(h, "(?m)^### (.+)$", "<h3>$1</h3>")
        h = rx(h, "(?m)^## (.+)$", "<h2>$1</h2>")
        h = rx(h, "(?m)^# (.+)$", "<h1>$1</h1>")
        h = rx(h, "\\*\\*\\*(.+?)\\*\\*\\*", "<strong><em>$1</em></strong>")
        h = rx(h, "\\*\\*(.+?)\\*\\*", "<strong>$1</strong>")
        h = rx(h, "\\*(.+?)\\*", "<em>$1</em>")
        h = rx(h, "(?m)^[-*] (.+)$", "<li>$1</li>")
        h = rx(h, "(?m)^\\d+\\. (.+)$", "<li>$1</li>")
        h = h.replacingOccurrences(of: "\n\n", with: "</p><p>")
        h = h.replacingOccurrences(of: "\n", with: "<br/>")
        h = rx(h, "((?:<li>.*?</li>(?:<br/>)?)+)", "<ul>$1</ul>")
        h = replace(h, "<ul>([\\s\\S]*?)</ul>") { m in m.replacingOccurrences(of: "<br/>", with: "") }
        return tidyBlocks("<p>\(h)</p>")
    }

    /// SummaryModal.jsx markdownToHtml.
    static func summaryHTML(_ md: String) -> String {
        if md.isEmpty { return "" }
        var h = rx(md, "\\*\\*([^*]+)\\*\\*", "<strong>$1</strong>")
        h = rx(h, "\\*([^*]+)\\*", "<em>$1</em>")
        h = rx(h, "(?m)^- (.+)", "<li>$1</li>")
        h = rx(h, "(?m)^\\d+\\. (.+)", "<li>$1</li>")
        h = rx(h, "(<li>.*</li>\\n?)+", "<ul>$0</ul>")
        h = h.replacingOccurrences(of: "\n\n", with: "</p><p>")
        h = h.replacingOccurrences(of: "\n", with: "<br/>")
        return tidyBlocks("<p>\(h)</p>")
    }

    /// The web renderers leave <br/> and empty <p> next to headings and lists; a browser collapses most of
    /// that, WKWebView with our tighter CSS shows it as big gaps. Drop line breaks that touch a block tag.
    static func tidyBlocks(_ html: String) -> String {
        var h = html
        let block = "(?:h[1-6]|ul|ol|li|pre|p)"
        h = rx(h, "(?:<br/>\\s*)+(</?\(block)\\b)", "$1")
        h = rx(h, "(</?\(block)\\b[^>]*>)\\s*(?:<br/>\\s*)+", "$1")
        h = rx(h, "<p>\\s*</p>", "")
        return h
    }

    struct Section: Identifiable { let id: String; let title: String; let body: String }

    /// SummaryModal.jsx parseSections: "## Title" blocks, keyed like the web app; one "Summary" block otherwise.
    static func sections(_ markdown: String) -> [Section] {
        var parts: [String] = []
        if let re = try? NSRegularExpression(pattern: "(?m)^## ") {
            let ns = markdown as NSString
            var last = 0
            for m in re.matches(in: markdown, range: NSRange(location: 0, length: ns.length)) {
                parts.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
                last = m.range.location + m.range.length
            }
            parts.append(ns.substring(from: last))
        } else {
            parts = [markdown]
        }
        var out: [Section] = []
        for part in parts where !part.isEmpty {
            let lines = part.components(separatedBy: "\n")
            let title = (lines.first ?? "").trimmingCharacters(in: .whitespaces)
            let body = lines.dropFirst().joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if body.isEmpty { continue }
            let key = title.lowercased().replacingOccurrences(of: "\\s+", with: "_", options: .regularExpression)
                .replacingOccurrences(of: "[^a-z_]", with: "", options: .regularExpression)
            let s = Section(id: key, title: title, body: body)
            if let i = out.firstIndex(where: { $0.id == key }) { out[i] = s } else { out.append(s) }
        }
        if out.isEmpty { out = [Section(id: "summary", title: "Summary", body: markdown)] }
        return out
    }
}

// MARK: - Assignment screen (pages/AssignmentDetail.jsx)

struct LWorkAssignmentScreen: View {
    @ObservedObject var store: LearnStore
    let assignmentId: Int
    let onTakeQuiz: (Int, Int, Int) -> Void          // courseId, quizId, assignmentId
    let onAIWrite: (LWorkAssignment, String) -> Void  // assignment, "discussion" | "essay"
    let onCanvasLink: (LWorkLink) -> Void

    @State private var a: LWorkAssignment?
    @State private var loadError: String?
    @State private var stateOverride: String?
    @State private var quiz: LWorkQuizInfo?
    @State private var quizLoading = false
    @State private var quizFailed = false
    @State private var quizAsked = false
    @State private var aiType: String?
    @State private var aiChecked = false
    @State private var manualType: String?
    @State private var web: IdentifiedURL?
    @State private var studyOpen = false
    @State private var summaryOpen = false
    @State private var summaryCache: LWorkSummary?
    @State private var launching = false
    @State private var demoDone = false
    @Environment(\.openURL) private var openURL
    @Environment(\.appAccent) private var accent

    init(store: LearnStore, assignmentId: Int, onTakeQuiz: @escaping (Int, Int, Int) -> Void,
         onAIWrite: @escaping (LWorkAssignment, String) -> Void, onCanvasLink: @escaping (LWorkLink) -> Void) {
        self.store = store
        self.assignmentId = assignmentId
        self.onTakeQuiz = onTakeQuiz
        self.onAIWrite = onAIWrite
        self.onCanvasLink = onCanvasLink
        _manualType = State(initialValue: UserDefaults.standard.string(forKey: "learn.ai-type-\(assignmentId)"))
        // Last kept replies: the page draws at once; `load` (which runs right away) refreshes it in place.
        _a = State(initialValue: store.kept("api/assignments/\(assignmentId)", as: LWorkAssignment.self))
        _quiz = State(initialValue: store.kept("api/assignments/\(assignmentId)/quiz-info", as: LWorkQuizInfo.self))
    }

    private var subState: String? { stateOverride ?? a?.sub_state }
    private var base: URL? { URL(string: a?.canvas_url ?? "") ?? store.canvasBase }

    /// The web app re-reads every 5 s while the item is ungraded (the server merges live Canvas state).
    private var pollActive: Bool {
        guard a != nil else { return false }
        let s = subState
        return s == nil || s == "unsubmitted" || s == "submitted"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let a {
                    content(a)
                } else if let loadError {
                    Banner(tone: .bad, text: loadError)
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                } else {
                    skeleton
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xxl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle(a?.title ?? store.knownAssignment(assignmentId)?.name ?? "Assignment")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task(id: pollActive) {
            guard pollActive else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                await load()
            }
        }
        .refreshable { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
        .sheet(isPresented: $studyOpen) {
            if let a {
                LWorkStudySheet(store: store, courseId: a.course_id ?? 0, assignmentId: a.id, name: a.title)
            }
        }
        .sheet(isPresented: $summaryOpen) {
            if let a {
                LWorkSummarySheet(store: store, request: LWorkSummaryRequest(type: "assignment", contentId: String(a.id),
                                                                            courseId: a.course_id, text: nil, title: a.title),
                                  cache: $summaryCache)
            }
        }
    }

    // MARK: loading

    private func load() async {
        do {
            let x = try await store.workAssignment(assignmentId)
            if a == nil { withAnimation(Motion.standard) { a = x } } else { a = x }
            loadError = nil
            if x.sub_state == "submitted" || x.sub_state == "graded" { stateOverride = nil }
            if x.isQuiz && !quizAsked {
                quizAsked = true
                Task { await loadQuiz() }
            }
            if !aiChecked {
                aiChecked = true
                Task { await checkAIType(x) }
            }
            if Demo.isOn && !demoDone {
                demoDone = true
                if Demo.screen == "learn.work.study" { studyOpen = true }
                if Demo.screen == "learn.work.summary" { summaryOpen = true }
            }
        } catch is CancellationError {
        } catch {
            if a == nil { loadError = LFmt.clean(error) }
        }
    }

    private func loadQuiz() async {
        quizLoading = true
        do { quiz = try await store.workQuizInfo(assignmentId) } catch { quizFailed = true }
        quizLoading = false
    }

    /// Essay detection, same gate as the web app (text entry, not graded unless missing, not locked).
    private func checkAIType(_ x: LWorkAssignment) async {
        if x.isDiscussion || x.isQuiz || x.isExternalTool { return }
        let gradedButMissing = x.sub_state == "graded" && x.isMissing && x.submitted_at == nil
        if x.isOnlineText && (x.sub_state != "graded" || gradedButMissing) && !x.lockedForUser {
            if let t = await store.workAIType(assignmentId) { aiType = t }
        }
    }

    private func effectiveType(_ a: LWorkAssignment) -> String? {
        if let manualType { return manualType }
        if a.isDiscussion { return "discussion" }
        if aiType == "essay" { return "essay" }
        return nil
    }

    private func setManual(_ t: String) {
        withAnimation(Motion.quick) { manualType = t }
        UserDefaults.standard.set(t, forKey: "learn.ai-type-\(assignmentId)")
    }

    // MARK: links

    private func openHref(_ href: String) {
        guard let link = LWorkRouter.resolve(href, base: base) else { return }
        route(link)
    }

    private func route(_ link: LWorkLink) {
        if case .external(let u) = link { openExternal(u) } else { onCanvasLink(link) }
    }

    private func openExternal(_ u: URL) {
        if u.scheme == "http" || u.scheme == "https" { web = IdentifiedURL(url: u) } else { openURL(u) }
    }

    private func openExternal(_ s: String?) {
        if let s, let u = URL(string: s) { openExternal(u) }
    }

    // MARK: content

    @ViewBuilder private func content(_ a: LWorkAssignment) -> some View {
        Group {
            if a.lockedForUser { LWorkLockBanner(a: a, onOpen: openHref) }
            if let cn = a.course_name, !cn.isEmpty {
                Text(cn.components(separatedBy: " : ").first ?? cn)
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                    .padding(.bottom, -Space.s)
            }
            headerCard(a)
            if a.isQuiz {
                LWorkQuizCard(info: quiz, loading: quizLoading || (!quizAsked && quiz == nil), failed: quizFailed,
                              onTake: { onTakeQuiz(a.course_id ?? 0, a.quiz_id ?? 0, a.id) },
                              onStudy: { studyOpen = true },
                              onCanvas: { openExternal($0 ?? a.canvasAssignmentURL) })
            }
            if a.isExternalTool { toolCard(a) }
        }
        Group {
            if let d = a.description, !d.isEmpty { instructions(a, d) }
            if a.isDiscussion && a.discussion_topic_id != nil {
                LWorkDiscussionSection(store: store, assignmentId: a.id, courseId: a.course_id ?? 0, base: base,
                                       onSubmitted: { stateOverride = "submitted" }, onLink: openHref)
            }
            if !a.isQuiz && !a.isExternalTool && !a.isDiscussion && !a.lockedForUser {
                LWorkSubmissionForm(store: store, a: a, subState: subState, onSubmitted: { Task { await load() } })
            }
            rubric(a)
            comments(a)
        }
    }

    private var skeleton: some View {
        let known = store.knownAssignment(assignmentId)
        return VStack(alignment: .leading, spacing: Space.l) {
            if let k = known, let cn = store.course(k.course_id)?.name, !cn.isEmpty {
                Text(cn.components(separatedBy: " : ").first ?? cn)
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            } else {
                Placeholder(width: 60, height: 12)
            }
            Card {
                if let k = known {
                    Text(k.name).font(Type_.headline).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Placeholder(width: 240, height: 18)
                }
                HStack(spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 4) { Placeholder(width: 30, height: 10); Placeholder(width: 90, height: 14) }
                    VStack(alignment: .leading, spacing: 4) { Placeholder(width: 30, height: 10); Placeholder(width: 40, height: 14) }
                }
            }
            Placeholder(width: 90, height: 12)
            Card {
                ForEach([1.0, 0.9, 0.95, 0.7, 0.8], id: \.self) { w in
                    GeometryReader { g in Placeholder(width: g.size.width * w, height: 12) }.frame(height: 12)
                }
            }
        }
    }

    private func headerCard(_ a: LWorkAssignment) -> some View {
        Card {
            HStack(alignment: .top, spacing: Space.s) {
                Text(a.title).font(Type_.headline).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !a.isExternalTool, let u = a.html_url.flatMap({ URL(string: $0) }) {
                    Button { openExternal(u) } label: {
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.text3)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open in Canvas")
                }
            }
            meta(a)
            typePills(a)
            scoreBox(a)
            submissionLines(a)
        }
    }

    private func meta(_ a: LWorkAssignment) -> some View {
        LWorkFlow(spacing: Space.l, rowSpacing: Space.s) {
            if let due = a.due_at, !due.isEmpty {
                LWorkField(label: "Due") { Text(LWorkFmt.dateTime(due)).font(Type_.callout).foregroundStyle(Palette.text) }
            }
            if let p = a.points_possible {
                LWorkField(label: "Points") { Text(LWorkFmt.num(p)).font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text) }
            }
            if let s = subState, !s.isEmpty {
                LWorkField(label: "Status") { status(a) }
            }
        }
    }

    @ViewBuilder private func status(_ a: LWorkAssignment) -> some View {
        if a.isMissing { Pill(text: "Missing", tone: .bad) }
        else if a.isLate { Pill(text: "Late", tone: .warn) }
        else if subState == "graded" { Pill(text: "Graded", tone: .ok) }
        else if subState == "submitted" { Pill(text: "Submitted", tone: .info) }
        else { Text("Not submitted").font(Type_.callout).foregroundStyle(Palette.text2) }
    }

    @ViewBuilder private func typePills(_ a: LWorkAssignment) -> some View {
        let eff = effectiveType(a)
        let canManual = eff == nil && a.isOnlineText && !a.isQuiz && !a.isExternalTool
        let showAI = (eff == "discussion" || eff == "essay")
            && (subState != "graded" || (a.isMissing && a.submitted_at == nil)) && !a.lockedForUser
        if a.isQuiz || a.isExternalTool || eff != nil || canManual || showAI {
            LWorkFlow(spacing: 6, rowSpacing: 6) {
                if a.isQuiz { Pill(text: "Quiz", tone: .info) }
                if a.isExternalTool { Pill(text: "External Tool") }
                if let eff {
                    Button { setManual(eff == "discussion" ? "essay" : "discussion") } label: {
                        let tint = eff == "essay" ? Palette.info : Palette.ok
                        HStack(spacing: 4) {
                            Text(eff == "essay" ? "Essay" : "Discussion")
                            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.6)
                        }
                        .font(Type_.micro)
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(tint.opacity(0.14), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Switches between discussion and essay")
                }
                if canManual {
                    Button { setManual("essay") } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 8, weight: .bold))
                            Text("Use as Essay")
                        }
                        .font(Type_.micro)
                        .foregroundStyle(Palette.text2)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .overlay(Capsule().strokeBorder(Palette.info.opacity(0.4), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    }
                    .buttonStyle(.plain)
                }
                if showAI {
                    Button { onAIWrite(a, eff ?? "discussion") } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bolt.fill").font(.system(size: 10, weight: .bold))
                            Text("Complete with AI")
                        }
                        .font(Type_.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(accent.opacity(0.3), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Quiz scoring policy can keep a better attempt than the synced score (web app does the same).
    private func displayScore(_ raw: Double) -> Double {
        var s = raw
        if let q = quiz?.quiz, let atts = quiz?.attempts, !atts.isEmpty {
            if q.scoring_policy == "keep_highest" {
                let best = atts.map { $0.kept_score ?? $0.score ?? 0 }.max() ?? 0
                if best > s { s = best }
            } else if q.scoring_policy == "keep_latest", let last = atts.last {
                s = last.kept_score ?? last.score ?? s
            }
        }
        return (s * 100).rounded() / 100
    }

    @ViewBuilder private func scoreBox(_ a: LWorkAssignment) -> some View {
        if subState == "graded", let raw = a.score {
            let s = displayScore(raw)
            let pts = a.points_possible ?? 0
            let pct: Double? = pts > 0 ? s / pts * 100 : nil
            VStack(spacing: 4) {
                Text("\(LWorkFmt.num(s)) / \(pts > 0 ? LWorkFmt.num(pts) : "?")")
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .foregroundStyle(LWorkFmt.gradeColor(pct))
                if let g = a.sub_grade?.value, !g.isEmpty {
                    Text(g).font(Type_.callout).foregroundStyle(Palette.text2)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(Space.m)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        }
    }

    @ViewBuilder private func submissionLines(_ a: LWorkAssignment) -> some View {
        if a.submitted_at != nil || a.graded_at != nil {
            VStack(alignment: .leading, spacing: 4) {
                if let s = a.submitted_at, !s.isEmpty {
                    let n = a.attempt?.value ?? 0
                    Text("Submitted: \(LWorkFmt.dateTime(s))" + (n > 1 ? " (attempt \(n))" : ""))
                }
                if let g = a.graded_at, !g.isEmpty {
                    Text("Graded: \(LWorkFmt.dateTime(g))")
                }
            }
            .font(Type_.caption)
            .foregroundStyle(Palette.text3)
        }
    }

    private func toolCard(_ a: LWorkAssignment) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "External Tool")
            Card {
                HStack(spacing: Space.m) {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Palette.info)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.toolName ?? "External Tool").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        Text("Opens in a browser sheet").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
                Button { Task { await launch(a) } } label: {
                    Text(launching ? "Launching..." : "Launch External Tool")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(launching)
                Button("Open in Canvas") { openExternal(a.canvasAssignmentURL) }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// ExternalToolCard.handleLaunch: a fresh one-time launch URL, or the Canvas assignment page if that fails.
    private func launch(_ a: LWorkAssignment) async {
        launching = true
        defer { launching = false }
        let url = (try? await store.workLaunchURL(a.id)) ?? nil
        if let url { openExternal(url) } else { openExternal(a.canvasAssignmentURL) }
    }

    private func instructions(_ a: LWorkAssignment, _ html: String) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                SectionLabel(text: "Instructions")
                Spacer()
                LWorkSummarizeButton(cached: summaryCache != nil) { summaryOpen = true }
            }
            Card {
                LWorkCanvasContent(store: store, html: html, courseId: a.course_id, base: base, onLink: openHref)
            }
        }
    }

    @ViewBuilder private func rubric(_ a: LWorkAssignment) -> some View {
        let rows = a.rubric
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Rubric")
                ForEach(Array(rows.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Text(LWorkText.plain(item.description)).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if let p = item.points?.value {
                                Text("\(LWorkFmt.num(p)) pts").font(Type_.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(Palette.text2)
                            }
                        }
                        let long = LWorkText.plain(item.long_description)
                        if !long.isEmpty {
                            Text(long).font(Type_.caption).foregroundStyle(Palette.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                }
            }
        }
    }

    @ViewBuilder private func comments(_ a: LWorkAssignment) -> some View {
        let rows = a.comments
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Comments")
                ForEach(Array(rows.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(c.author_name ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                            Spacer()
                            Text(LWorkFmt.dateTime(c.created_at)).font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        Text(c.comment ?? "").font(Type_.callout).foregroundStyle(Palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                }
            }
        }
    }
}

// MARK: - Small building blocks

/// Wrapping row (pills, meta fields).
struct LWorkFlow: Layout {
    var spacing: CGFloat = 8
    var rowSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            let w = min(s.width, maxW)
            if x > 0 && x + w > maxW { x = 0; y += rowH + rowSpacing; rowH = 0 }
            x += w + spacing
            rowH = max(rowH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            let w = min(s.width, bounds.width)
            if x > bounds.minX && x + w > bounds.maxX { x = bounds.minX; y += rowH + rowSpacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: w, height: s.height))
            x += w + spacing
            rowH = max(rowH, s.height)
        }
    }
}

struct LWorkField<Value: View>: View {
    let label: String
    @ViewBuilder var value: Value
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            value
        }
    }
}

/// Compact accent button (Post, Submit inside forms).
struct LWorkCompactPrimaryStyle: ButtonStyle {
    @Environment(\.appAccent) private var accent
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Type_.callout.weight(.semibold))
            .foregroundStyle(enabled ? Palette.bg : Palette.text3)
            .padding(.horizontal, Space.l)
            .frame(minHeight: 36)
            .background(enabled ? accent : Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

/// LockBanner: shown only for Canvas locks (`locked_for_user`).
struct LWorkLockBanner: View {
    let a: LWorkAssignment
    let onOpen: (String) -> Void
    var body: some View {
        let lock = LWorkText.lock(a.lock_explanation)
        HStack(alignment: .top, spacing: Space.m) {
            Image(systemName: "lock.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.warn)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text("This assignment is locked").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                if !lock.text.isEmpty {
                    Text(lock.text).font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
                if let m = lock.modules {
                    Button { onOpen(m) } label: {
                        Text("View course modules").font(Type_.caption.weight(.semibold)).underline().foregroundStyle(Palette.text)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
                if let u = a.unlock_at, !u.isEmpty {
                    Text("Available from \(LWorkFmt.dateTime(u))").font(Type_.caption).foregroundStyle(Palette.text2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .background(Palette.warn.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.warn.opacity(0.3), lineWidth: 1))
    }
}

// MARK: - Quiz info (display only; taking a quiz is routed out through onTake)

struct LWorkQuizCard: View {
    let info: LWorkQuizInfo?
    let loading: Bool
    let failed: Bool
    let onTake: () -> Void
    let onStudy: () -> Void
    let onCanvas: (String?) -> Void

    var body: some View {
        if loading && info == nil {
            Card { ProgressView().tint(Palette.text3).frame(maxWidth: .infinity, minHeight: 40) }
        } else if let info {
            details(info)
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Quiz")
                Card {
                    Text("This assignment is a Canvas quiz." + (failed ? " Detailed quiz info unavailable." : ""))
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    HStack(spacing: Space.s) {
                        Button("Take Quiz", action: onTake).buttonStyle(LWorkCompactPrimaryStyle())
                        Spacer(minLength: 0)
                        Button { onStudy() } label: { Label("Study", systemImage: "book") }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                        Button("Canvas") { onCanvas(nil) }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
    }

    private func details(_ info: LWorkQuizInfo) -> some View {
        let q = info.quiz
        let used = info.attempts_used ?? 0
        let allowed = q.allowed_attempts ?? -1
        let pending = info.open_submission
        let allUsed = allowed > 0 && used >= allowed
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Quiz Details")
            Card {
                LWorkFlow(spacing: Space.l, rowSpacing: Space.s) {
                    if let n = q.question_count {
                        stat("Questions", "\(n)")
                    }
                    if let t = q.time_limit { stat("Time Limit", "\(LWorkFmt.num(t)) min") } else { stat("Time Limit", "None", muted: true) }
                    stat("Attempts", allowed == -1 ? "Unlimited" : "\(used) of \(allowed)")
                    if let p = q.scoring_policy, !p.isEmpty {
                        stat("Scoring", p == "keep_highest" ? "Best score kept" : (p == "keep_latest" ? "Latest score kept" : p))
                    }
                }
                if let atts = info.attempts, !atts.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Previous Attempts").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                            .padding(.bottom, 4)
                        ForEach(Array(atts.enumerated()), id: \.offset) { i, at in
                            if i > 0 { Divider().overlay(Palette.line) }
                            HStack {
                                Text("Attempt \(at.attempt ?? i + 1)").font(Type_.callout).foregroundStyle(Palette.text)
                                Spacer()
                                Text(at.score.map { "\(LWorkFmt.num($0)) pts" } ?? "In progress")
                                    .font(Type_.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                if let pending {
                    HStack(alignment: .top, spacing: Space.s) {
                        Image(systemName: "clock").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.warn)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Attempt in progress").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.warn)
                            Text(pending.total != nil
                                 ? "\(pending.answered ?? 0) of \(pending.total ?? 0) answered. Resume it or let AI finish it."
                                 : "This quiz is still open. Resume it or let AI finish it.")
                                .font(Type_.caption).foregroundStyle(Palette.text2)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(Space.m)
                    .background(Palette.warn.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.warn.opacity(0.35), lineWidth: 1))
                }
                if allUsed && pending == nil {
                    Text("All attempts used").font(Type_.callout).foregroundStyle(Palette.text3)
                        .frame(maxWidth: .infinity).padding(.vertical, Space.s)
                } else {
                    Button(pending != nil ? "Resume Quiz" : (used > 0 ? "Retake Quiz" : "Take Quiz"), action: onTake)
                        .buttonStyle(PrimaryButtonStyle())
                    Button(action: onTake) {
                        Label(pending != nil ? "Continue with AI" : "Auto-Complete with AI", systemImage: "sparkles")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    HStack(spacing: Space.s) {
                        Button { onStudy() } label: { Label("Study", systemImage: "book").frame(maxWidth: .infinity) }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                        Button { onCanvas(q.html_url) } label: { Text("Canvas").frame(maxWidth: .infinity) }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
    }

    private func stat(_ label: String, _ value: String, muted: Bool = false) -> some View {
        LWorkField(label: label) {
            Text(value).font(Type_.callout.weight(muted ? .regular : .semibold).monospacedDigit())
                .foregroundStyle(muted ? Palette.text2 : Palette.text)
        }
    }
}

// MARK: - Submission form (components/SubmissionForm.jsx)

struct LWorkSubmissionForm: View {
    @ObservedObject var store: LearnStore
    let a: LWorkAssignment
    let subState: String?
    let onSubmitted: () -> Void

    enum Mode { case text, url, file }
    @State private var mode: Mode?
    @State private var text = ""
    @State private var url = ""
    @State private var files: [LWorkPickedFile] = []
    @State private var submitting = false
    @State private var progress: Double = 0
    @State private var status = ""
    @State private var showForm: Bool?
    @State private var photosOpen = false
    @State private var filesOpen = false

    init(store: LearnStore, a: LWorkAssignment, subState: String?, onSubmitted: @escaping () -> Void) {
        self.store = store; self.a = a; self.subState = subState; self.onSubmitted = onSubmitted
    }

    private var canText: Bool { a.types.contains("online_text_entry") }
    private var canUrl: Bool { a.types.contains("online_url") }
    private var canFile: Bool { a.types.contains("online_upload") }
    private var initialShow: Bool { subState == nil || subState == "unsubmitted" }

    var body: some View {
        if canText || canUrl || canFile {
            Group {
                if !(showForm ?? initialShow) && mode == nil {
                    Button("Resubmit") { withAnimation(Motion.standard) { showForm = true } }
                        .buttonStyle(SecondaryButtonStyle())
                } else {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "Submit")
                        switch mode {
                        case .none: choices
                        case .some(.text): textMode
                        case .some(.url): urlMode
                        case .some(.file): fileMode
                        }
                    }
                }
            }
            .onAppear {
                if showForm == nil { showForm = initialShow }
                if Demo.isOn && Demo.screen == "learn.work.text" && canText && mode == nil { mode = .text; showForm = true }
            }
        }
    }

    private var choices: some View {
        HStack(spacing: Space.s) {
            if canText { Button("Text Entry") { pick(.text) }.buttonStyle(PrimaryButtonStyle()) }
            if canUrl { Button("URL") { pick(.url) }.buttonStyle(PrimaryButtonStyle()) }
            if canFile { Button("File Upload") { pick(.file) }.buttonStyle(PrimaryButtonStyle()) }
        }
    }

    private func pick(_ m: Mode) { withAnimation(Motion.standard) { mode = m } }

    private func cancel() {
        withAnimation(Motion.standard) {
            if mode == .file { files = [] }
            mode = nil
        }
    }

    private var textMode: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            LWorkRichEditor(store: store, html: $text, mode: .canvas, placeholder: "Compose your submission\u{2026}",
                            minHeight: 320, canvasURL: a.canvas_url)
            HStack(spacing: Space.s) {
                Button(submitting ? "Submitting..." : "Submit") { Task { await submit() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(submitting || LWorkText.htmlIsEmpty(text))
                Button("Cancel") { cancel() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .frame(height: 50)
                    .disabled(submitting)
            }
        }
    }

    private var urlMode: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            TextField("https://...", text: $url)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(Type_.body)
                .foregroundStyle(Palette.text)
                .padding(.horizontal, Space.m)
                .frame(height: 48)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            HStack(spacing: Space.s) {
                Button(submitting ? "Submitting..." : "Submit") { Task { await submit() } }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(submitting || url.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("Cancel") { cancel() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .frame(height: 50)
                    .disabled(submitting)
            }
        }
    }

    private var fileMode: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if !a.extensions.isEmpty {
                Text("Allowed: " + a.extensions.map { "." + $0 }.joined(separator: ", "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Menu {
                Button("Photo Library", systemImage: "photo.on.rectangle") { photosOpen = true }
                Button("Files", systemImage: "folder") { filesOpen = true }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "arrow.up.doc").font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.text2)
                    Text("Tap to choose files").font(Type_.callout).foregroundStyle(Palette.text2)
                    if !files.isEmpty { Text("Tap again to add more").font(Type_.caption).foregroundStyle(Palette.text3) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.xl)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                    .strokeBorder(Palette.lineStrong, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
            }
            .disabled(submitting)
            if !files.isEmpty {
                VStack(spacing: 4) {
                    ForEach(files) { f in
                        HStack(spacing: Space.s) {
                            Text(f.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                            Text(LWorkFmt.fileSize(f.size)).font(Type_.caption).foregroundStyle(Palette.text3)
                            Spacer(minLength: Space.s)
                            if !submitting {
                                Button { withAnimation(Motion.quick) { files.removeAll { $0.id == f.id } } } label: {
                                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.text3)
                                        .frame(width: 28, height: 28)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Remove \(f.name)")
                            }
                        }
                        .padding(.leading, Space.m)
                        .padding(.vertical, 4)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                        .transition(.opacity)
                    }
                }
            }
            if submitting && !status.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(status).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                    ProgressView(value: progress).tint(Palette.info)
                }
            }
            HStack(spacing: Space.s) {
                Button(submitting ? "Uploading..." : "Upload\(files.count > 1 ? " \(files.count) Files" : "") & Submit") {
                    Task { await submit() }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(submitting || files.isEmpty)
                Button("Cancel") { cancel() }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .frame(height: 50)
                    .disabled(submitting)
            }
        }
        .modifier(LWorkPickers(photos: $photosOpen, files: $filesOpen, onPick: addFiles))
    }

    private func ext(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return "" }
        return String(name[name.index(after: dot)...]).lowercased()
    }

    private func addFiles(_ picked: [LWorkPickedFile]) {
        let allowedExt = a.extensions
        if allowedExt.isEmpty {
            withAnimation(Motion.quick) { files += picked }
            return
        }
        let ok = picked.filter { allowedExt.contains(ext($0.name)) }
        let rejected = picked.filter { !allowedExt.contains(ext($0.name)) }.map { $0.name }
        if !rejected.isEmpty {
            store.toaster.show("Not allowed: \(rejected.joined(separator: ", ")). Accepted: \(allowedExt.map { "." + $0 }.joined(separator: ", "))",
                               tone: .bad, seconds: 6)
        }
        if !ok.isEmpty { withAnimation(Motion.quick) { files += ok } }
    }

    private func submit() async {
        guard let cid = a.course_id else { return }
        submitting = true
        defer { submitting = false; progress = 0; status = "" }
        do {
            switch mode {
            case .some(.text) where !LWorkText.htmlIsEmpty(text):
                try await store.workSubmit(course: cid, assignment: a.id, body: ["submission_type": "online_text_entry", "body": text])
                store.toaster.show("Submitted!", tone: .ok)
                text = ""
            case .some(.url) where !url.trimmingCharacters(in: .whitespaces).isEmpty:
                try await store.workSubmit(course: cid, assignment: a.id, body: ["submission_type": "online_url", "url": url])
                store.toaster.show("Submitted!", tone: .ok)
                url = ""
            case .some(.file) where !files.isEmpty:
                var ids: [Int] = []
                for (i, f) in files.enumerated() {
                    status = "Uploading \(i + 1) of \(files.count): \(f.name)"
                    withAnimation(Motion.standard) { progress = Double(i) / Double(files.count) }
                    ids.append(try await store.workUploadSubmissionFile(course: cid, assignment: a.id, file: f))
                }
                withAnimation(Motion.standard) { progress = 1 }
                status = "Submitting..."
                try await store.workSubmit(course: cid, assignment: a.id, body: ["submission_type": "online_upload", "file_ids": ids])
                store.toaster.show("Submitted!", tone: .ok)
                files = []
            default:
                return
            }
            withAnimation(Motion.standard) { mode = nil }
            onSubmitted()
        } catch {
            store.report(error)
        }
    }
}

// MARK: - Smart Study and Summary (SmartStudyModal.jsx, SummaryModal.jsx, SummarizeButton.jsx)

struct LWorkSummarizeButton: View {
    let cached: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(cached ? "View Summary" : "Summarize", systemImage: "doc.text")
                .font(Type_.caption.weight(.semibold))
                .foregroundStyle(cached ? Palette.ok : Palette.info)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background((cached ? Palette.ok : Palette.info).opacity(0.12),
                            in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct LWorkStudySheet: View {
    let store: LearnStore
    let courseId: Int
    let assignmentId: Int
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var loading = true
    @State private var error: String?
    @State private var result: LWorkStudy?

    init(store: LearnStore, courseId: Int, assignmentId: Int, name: String) {
        self.store = store; self.courseId = courseId; self.assignmentId = assignmentId; self.name = name
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(name).font(Type_.callout).foregroundStyle(Palette.text2)
                    if loading {
                        VStack(spacing: Space.s) {
                            ProgressView().controlSize(.large).tint(Palette.text3)
                            Text("Analyzing course content...").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                            Text("May take 15-30 seconds").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.xxl)
                        .transition(.opacity)
                    } else if let error {
                        Banner(tone: .bad, text: error)
                        Button("Retry") { Task { await generate(false) } }.buttonStyle(SecondaryButtonStyle())
                    } else if let r = result, let g = r.guide {
                        if r.cached == true { Pill(text: "Using cached study guide", tone: .info) }
                        let mods = r.modules_included ?? 0
                        let failed = r.items_failed ?? 0
                        Text("Analyzed \(r.items_processed ?? 0) items from \(mods) module\(mods != 1 ? "s" : "")" + (failed > 0 ? " (\(failed) unavailable)" : ""))
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                        Card {
                            Text(LWorkRichText.attributed(LWorkText.studyHTML(g), size: 15))
                                .foregroundStyle(Palette.text)
                                .tint(Palette.info)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .transition(.opacity)
                    }
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle("Smart Study")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if result?.guide != nil && !loading {
                        Button { Task { await generate(true) } } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Regenerate")
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .task { if result == nil { await generate(false) } }
    }

    private func generate(_ regenerate: Bool) async {
        withAnimation(Motion.standard) { loading = true; error = nil }
        do {
            let r = try await store.workStudy(course: courseId, assignment: assignmentId, regenerate: regenerate)
            if r.guide == nil { throw APIError.server(status: 500, message: r.error ?? "No study guide returned") }
            withAnimation(Motion.standard) { result = r }
        } catch is CancellationError {
        } catch {
            self.error = LFmt.clean(error)
        }
        withAnimation(Motion.standard) { loading = false }
    }
}

struct LWorkSummarySheet: View {
    let store: LearnStore
    let request: LWorkSummaryRequest
    @Binding var cache: LWorkSummary?
    @Environment(\.dismiss) private var dismiss
    @State private var summary: LWorkSummary?
    @State private var loading = false
    @State private var error: String?
    @State private var expanded: Set<String> = []

    init(store: LearnStore, request: LWorkSummaryRequest, cache: Binding<LWorkSummary?>) {
        self.store = store; self.request = request; self._cache = cache
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if loading {
                        VStack(spacing: Space.s) {
                            ProgressView().controlSize(.large).tint(Palette.text3)
                            Text("Generating summary...").font(Type_.callout).foregroundStyle(Palette.text3)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Space.xxl)
                    }
                    if let error { Banner(tone: .bad, text: error) }
                    if let s = summary, !loading {
                        ForEach(LWorkText.sections(s.summary ?? "")) { sec in section(sec) }
                        if let t = s.usage?.total_tokens {
                            Text("Tokens used: \(t.formatted())").font(Type_.caption).foregroundStyle(Palette.text3)
                                .frame(maxWidth: .infinity)
                                .padding(.top, Space.s)
                        }
                    }
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle(summary?.title.map { "Summary: \($0)" } ?? "Content Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
        .presentationDragIndicator(.visible)
        .task { await start() }
    }

    private func section(_ sec: LWorkText.Section) -> some View {
        let isOpen = expanded.contains(sec.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.standard) { if isOpen { expanded.remove(sec.id) } else { expanded.insert(sec.id) } }
            } label: {
                HStack {
                    Text(sec.title).font(Type_.headline).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.text3)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(Space.l)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                Text(LWorkRichText.attributed(LWorkText.summaryHTML(sec.body), size: 15))
                    .foregroundStyle(Palette.text2)
                    .tint(Palette.info)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], Space.l)
                    .transition(.opacity)
            }
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
    }

    private func start() async {
        if summary != nil { return }
        if let cache {
            summary = cache
            expanded = Set(LWorkText.sections(cache.summary ?? "").map { $0.id })
            return
        }
        loading = true
        do {
            let s = try await store.workSummarize(request)
            expanded = Set(LWorkText.sections(s.summary ?? "").map { $0.id })
            withAnimation(Motion.standard) { summary = s }
            cache = s
        } catch is CancellationError {
        } catch {
            self.error = LFmt.clean(error)
        }
        loading = false
    }
}
