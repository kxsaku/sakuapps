import SwiftUI
import Combine

// SakuLearn quizzes: a 1:1 port of the web app's QuizTaker (components/QuizTaker.jsx), the quiz details card
// (QuizInfoCard in pages/AssignmentDetail.jsx) and the background-job card (components/QuizBgJobsWidget.jsx).
// Wire shapes follow ~/sakulearn/backend/app.py (quiz-info, start, questions, answer, complete, browser-take,
// browser-take jobs, auto-complete SSE, study/status, autocheck).
//
// This file: models, LearnStore calls (incl. the SSE stream), the screen's state machine and demo fixtures.
// LearnQuiz2.swift: every view.

// MARK: - Flexible scalars

/// A JSON scalar shown as text (scores and AI answers arrive as numbers or strings).
struct LQuizText: Decodable, Hashable {
    let value: String
    init(_ s: String) { value = s }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let f = try? c.decode(Double.self) { value = LFmt.num(f) }
        else if let b = try? c.decode(Bool.self) { value = b ? "true" : "false" }
        else if let a = try? c.decode([LQuizText].self) {
            // multiple-answer questions: a list of picks
            value = a.map { $0.value }.filter { !$0.isEmpty }.joined(separator: ", ")
        } else if let m = try? c.decode([String: LQuizText].self) {
            // fill-in / dropdown / matching questions: {"blank": "answer"}
            let keys = m.keys.sorted()
            value = keys.map { k in "\(k): \(m[k]?.value ?? "")" }.joined(separator: "; ")
        }
        else { value = "" }
    }
}

/// A list of JSON scalars that may also arrive as one bare value (or something unusable). Never fails.
struct LQuizTextList: Decodable, Hashable {
    let items: [LQuizText]
    init(_ items: [LQuizText]) { self.items = items }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { items = [] }
        else if let a = try? c.decode([LQuizText].self) { items = a.filter { !$0.value.isEmpty } }
        else if let one = try? c.decode(LQuizText.self) { items = one.value.isEmpty ? [] : [one] }
        else { items = [] }
    }
}

/// A JSON number that may arrive as a string ("85").
struct LQuizNum: Decodable, Hashable {
    let value: Double
    init(_ v: Double) { value = v }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let f = try? c.decode(Double.self) { value = f }
        else if let s = try? c.decode(String.self) { value = Double(s.replacingOccurrences(of: "%", with: "")) ?? 0 }
        else { value = 0 }
    }
    var int: Int { Int(value.rounded()) }
}

private func lqNull(_ v: Any?) -> Any { v ?? NSNull() }

// MARK: - Quiz info (GET /api/assignments/:id/quiz-info)

struct LQuizInfo: Decodable {
    struct Quiz: Decodable {
        var title: String? = nil
        var time_limit: Int? = nil
        var question_count: Int? = nil
        var points_possible: LQuizNum? = nil
        var allowed_attempts: Int? = nil
        var scoring_policy: String? = nil
        var quiz_type: String? = nil
        var one_question_at_a_time: FlexBool? = nil
        var html_url: String? = nil
    }
    struct Attempt: Decodable, Hashable {
        let attempt: Int?
        let score: LQuizNum?
        let kept_score: LQuizNum?
        let started_at: String?
        let finished_at: String?
    }
    struct Open: Decodable, Hashable {
        let id: Int?
        let attempt: Int?
        let started_at: String?
        let answered: Int?
        let total: Int?
    }
    var quiz: Quiz? = nil
    var attempts: [Attempt]? = nil
    var can_retake: FlexBool? = nil
    var attempts_used: Int? = nil
    var attempts_remaining: Int? = nil
    var needs_browser: FlexBool? = nil
    var open_submission: Open? = nil
    var error: String? = nil

    /// What the web app passes when quiz-info could not be read: only the Canvas link, no attempts used.
    static func fallback(htmlURL: String?) -> LQuizInfo {
        LQuizInfo(quiz: Quiz(html_url: htmlURL), attempts_used: 0)
    }

    var allowed: Int { quiz?.allowed_attempts ?? -1 }
    var used: Int { attempts_used ?? 0 }
    var allUsed: Bool { allowed > 0 && used >= allowed }
    var needsBrowser: Bool { needs_browser?.value ?? false }
    var oneAtATime: Bool { quiz?.one_question_at_a_time?.value ?? false }

    static func scoring(_ policy: String?, best: String = "Highest score kept") -> String? {
        guard let p = policy, !p.isEmpty else { return nil }
        switch p {
        case "keep_highest": return best
        case "keep_latest": return "Latest score kept"
        default: return p
        }
    }

    /// The score the assignment header should show (AssignmentDetail.jsx): Canvas keeps the best or the latest
    /// attempt, which the synced score may not reflect yet. Rounded to 2 places like the web app.
    func displayScore(base: Double) -> Double {
        var s = base
        let list = attempts ?? []
        if quiz?.scoring_policy == "keep_highest", !list.isEmpty {
            let best = list.map { $0.kept_score?.value ?? $0.score?.value ?? 0 }.max() ?? 0
            if best > s { s = best }
        } else if quiz?.scoring_policy == "keep_latest", let last = list.last {
            s = last.kept_score?.value ?? last.score?.value ?? s
        }
        return (s * 100).rounded() / 100
    }
}

// MARK: - Taking (start / questions / answer / complete)

struct LQuizSubmission: Decodable, Hashable {
    let id: Int
    let attempt: Int?
    let validation_token: String?
}
private struct LQuizStartReply: Decodable { let quiz_submissions: [LQuizSubmission]? }

struct LQuizOption: Decodable, Hashable, Identifiable {
    let id: Int
    let text: String?
    let html: String?
    let left: String?
    let blank_id: String?
    private enum K: String, CodingKey { case id, text, html, left, blank_id }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decode(FlexInt.self, forKey: .id))?.value ?? 0
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        html = try? c.decodeIfPresent(String.self, forKey: .html)
        left = try? c.decodeIfPresent(String.self, forKey: .left)
        blank_id = (try? c.decodeIfPresent(LQuizText.self, forKey: .blank_id))?.value
    }
    /// The option as the web app renders it: html when present, else text.
    var markup: String { (html?.isEmpty == false ? html : nil) ?? text ?? "" }
}

struct LQuizMatch: Decodable, Hashable {
    let match_id: Int
    let text: String?
    private enum K: String, CodingKey { case match_id, text }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        match_id = (try? c.decode(FlexInt.self, forKey: .match_id))?.value ?? 0
        text = try? c.decodeIfPresent(String.self, forKey: .text)
    }
}

/// An answer in Canvas's own shapes: choice id, list of ids, text, blank -> text, or key -> id (matching, dropdowns).
enum LQAnswer: Equatable, Decodable {
    case choice(Int)
    case multi([Int])
    case text(String)
    case blanks([String: String])
    case picks([String: Int])

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let i = try? c.decode(Int.self) { self = .choice(i); return }
        if let f = try? c.decode(Double.self) { self = .text(LFmt.num(f)); return }
        if let s = try? c.decode(String.self) { self = .text(s); return }
        if let a = try? c.decode([Int].self) { self = .multi(a); return }
        if let m = try? c.decode([String: Int].self) { self = .picks(m); return }
        if let m = try? c.decode([String: LQuizText].self) { self = .blanks(m.mapValues { $0.value }); return }
        if let pairs = try? c.decode([[String: FlexInt]].self) {      // Canvas matching: [{answer_id, match_id}]
            var m: [String: Int] = [:]
            for p in pairs { if let a = p["answer_id"]?.value, let b = p["match_id"]?.value { m[String(a)] = b } }
            self = .picks(m); return
        }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "unknown answer shape")
    }

    var choiceId: Int? {
        switch self {
        case .choice(let i): return i
        case .text(let s): return Int(s)
        default: return nil
        }
    }
    var ids: [Int] {
        switch self {
        case .multi(let a): return a
        case .choice(let i): return [i]
        default: return []
        }
    }
    var string: String {
        switch self {
        case .text(let s): return s
        case .choice(let i): return String(i)
        default: return ""
        }
    }
    var map: [String: String] {
        switch self {
        case .blanks(let m): return m
        case .picks(let m): return m.mapValues { String($0) }
        default: return [:]
        }
    }
    var isBlank: Bool {
        switch self {
        case .text(let s): return s.isEmpty
        case .multi(let a): return a.isEmpty
        case .blanks(let m): return m.values.allSatisfy { $0.isEmpty }
        case .picks(let m): return m.isEmpty
        case .choice: return false
        }
    }
    /// JSON value for PUT /api/quiz-submissions/:id/answer, exactly as the web app sends it.
    var json: Any {
        switch self {
        case .choice(let i): return i
        case .multi(let a): return a
        case .text(let s): return s
        case .blanks(let m): return m
        case .picks(let m): return m
        }
    }
}

struct LQuizQuestion: Decodable, Identifiable, Hashable {
    let id: Int
    let position: Int?
    let question_type: String?
    let question_text: String?
    let points_possible: LQuizNum?
    let answers: [LQuizOption]?
    let matches: [LQuizMatch]?
    let answer: LQAnswer?

    private enum K: String, CodingKey { case id, position, question_type, question_text, points_possible, answers, matches, answer }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = (try? c.decode(FlexInt.self, forKey: .id))?.value ?? 0
        position = (try? c.decodeIfPresent(FlexInt.self, forKey: .position))?.value
        question_type = try? c.decodeIfPresent(String.self, forKey: .question_type)
        question_text = try? c.decodeIfPresent(String.self, forKey: .question_text)
        points_possible = try? c.decodeIfPresent(LQuizNum.self, forKey: .points_possible)
        answers = try? c.decodeIfPresent([LQuizOption].self, forKey: .answers)
        matches = try? c.decodeIfPresent([LQuizMatch].self, forKey: .matches)
        answer = try? c.decodeIfPresent(LQAnswer.self, forKey: .answer)
    }
    static func == (a: LQuizQuestion, b: LQuizQuestion) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var type: String { question_type ?? "" }
    var options: [LQuizOption] { answers ?? [] }

    /// Blank names in "[name]" order, as the web app finds them (fill-in and dropdown questions).
    var blanks: [String] {
        guard let t = question_text, let re = try? NSRegularExpression(pattern: "\\[(\\w+)\\]") else { return [] }
        let ns = t as NSString
        var out: [String] = []
        for m in re.matches(in: t, range: NSRange(location: 0, length: ns.length)) where m.numberOfRanges > 1 {
            let b = ns.substring(with: m.range(at: 1))
            if !out.contains(b) { out.append(b) }
        }
        return out
    }
}

// MARK: - AI hint (POST /api/courses/:c/assignments/:a/autocheck)

struct LQuizHint: Decodable {
    let suggested_answer: LQuizText?
    let confidence: LQuizNum?
    let reasoning: String?
    let sources: LQuizTextList?
}

enum LQuizHintState {
    case loading
    case ready(LQuizHint)
    case failed(String)
}

// MARK: - AI auto-complete stream (POST .../auto-complete, text/event-stream)

/// One question in a finished run: API runs send suggested_answer, browser runs send selected_answer.
struct LQuizResult: Decodable, Hashable {
    let number: Int?
    let question: String?
    let type: String?
    let suggested_answer: LQuizText?
    let selected_answer: LQuizText?
    let confidence: LQuizNum?
    let reasoning: String?
    let web_verified: FlexBool?
    let sources: LQuizTextList?
    let skipped: FlexBool?
    let answered: FlexBool?
    let needs_manual: FlexBool?

    var answerText: String { suggested_answer?.value ?? selected_answer?.value ?? "" }
    var conf: Int { confidence?.int ?? 0 }
    var verified: Bool { web_verified?.value ?? false }
}

struct LQuizEvent: Decodable {
    let type: String
    let phase: String?
    let message: String?
    let total: Int?
    let question: Int?
    let question_type: String?
    let text: String?
    let confidence: LQuizNum?
    let web_verified: FlexBool?
    let suggested: LQuizText?
    let reasoning: String?
    let mapped: FlexBool?
    let skipped: FlexBool?
    let needs_access_code: FlexBool?
    let score: LQuizText?
    let questions: [LQuizResult]?
    let avg_confidence: LQuizNum?
    let method: String?
    let unanswered: [LQuizText]?
    let answered_count: Int?
    let total_answerable: Int?
}

/// A question the AI has decided on (the live list under the progress bar).
struct LQuizStep: Identifiable, Hashable {
    let id = UUID()
    let question: Int
    let confidence: Int
    let webVerified: Bool
    let suggested: String
    let reasoning: String
    let mapped: Bool
    let skipped: Bool
}

// MARK: - Background browser jobs (POST browser-take?background, GET/DELETE /api/browser-take/job/:id)

struct LQuizJob: Decodable {
    struct Answered: Decodable, Hashable {
        let n: Int?
        let answer: LQuizText?
        let confidence: LQuizNum?
    }
    struct Outcome: Decodable {
        let score: LQuizText?
        let submitted: FlexBool?
        let dry_run: FlexBool?
        let questions: [LQuizResult]?
        let error: String?
    }
    var id: String? = nil
    var course_id: Int? = nil
    var quiz_id: Int? = nil
    var dry_run: FlexBool? = nil
    var started_at: Double? = nil
    var phase: String? = nil
    var message: String? = nil
    var current_question: Int? = nil
    var total_questions: Int? = nil
    var answered: [Answered]? = nil
    var result: Outcome? = nil
    var state: String? = nil
}

/// A job this phone tracks (the web app keeps the same list in localStorage "quizBgJobs").
struct LQuizTracked: Codable, Hashable {
    let job_id: String
    let course_id: Int
    let quiz_id: Int
    let quiz_title: String
    let started_at: Double            // ms since 1970, like the web app
}

enum LQuizJobsBook {
    static let key = "learn.quizBgJobs"
    static let changed = Notification.Name("learn.quizBgJobsChanged")

    /// Tracked jobs, pruning anything older than 2 hours (the server forgets them then too).
    static func load() -> [LQuizTracked] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([LQuizTracked].self, from: d) else { return [] }
        let cutoff = Date().timeIntervalSince1970 * 1000 - 7200 * 1000
        let fresh = list.filter { $0.started_at > cutoff }
        if fresh.count != list.count { save(fresh) }
        return fresh
    }
    static func save(_ list: [LQuizTracked]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: key) }
    }
    static func add(_ j: LQuizTracked) {
        var list = load()
        list.removeAll { $0.job_id == j.job_id }
        list.append(j)
        save(list)
        NotificationCenter.default.post(name: changed, object: nil)
    }
    static func remove(_ id: String) {
        save(load().filter { $0.job_id != id })
        NotificationCenter.default.post(name: changed, object: nil)
    }
}

// MARK: - HTML helpers

enum LQuizHTML {
    /// The web app's stripHtml (tags out, the common entities decoded, trimmed).
    static func strip(_ html: String?) -> String {
        guard let html, !html.isEmpty else { return "" }
        var s = html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Options with pictures (or other markup plain text can't show) are drawn as HTML.
    static func needsWeb(_ html: String) -> Bool {
        let l = html.lowercased()
        return l.contains("<img") || l.contains("<math") || l.contains("<table") || l.contains("<sup") || l.contains("<sub")
    }
}

// MARK: - LearnStore calls

extension LearnStore {
    func quizInfo(_ assignmentId: Int) async throws -> LQuizInfo {
        let info: LQuizInfo = try await fetch("api/assignments/\(assignmentId)/quiz-info", timeout: 60)
        if let e = info.error { throw APIError.server(status: 400, message: e) }
        return info
    }

    /// Whether a Smart Study guide exists (turns on the AI Auto-Check toggle while taking).
    func quizHasStudySession(course: Int, assignment: Int) async -> Bool {
        struct S: Decodable { let exists: Bool? }
        let s: S? = try? await fetch("api/courses/\(course)/assignments/\(assignment)/study/status")
        return s?.exists ?? false
    }

    /// Starts (or, on Canvas 409, resumes) an attempt. Uses one of the allowed attempts and starts the timer.
    func quizStart(course: Int, quiz: Int, accessCode: String) async throws -> LQuizSubmission {
        let body: [String: Any] = accessCode.isEmpty ? [:] : ["access_code": accessCode]
        let r: LQuizStartReply = try await api.send("POST", "api/courses/\(course)/quizzes/\(quiz)/start", json: body, timeout: 60)
        guard let s = r.quiz_submissions?.first else {
            throw APIError.server(status: 0, message: "Failed to start quiz attempt")
        }
        return s
    }

    func quizQuestions(course: Int, quiz: Int, submission: Int) async throws -> [LQuizQuestion] {
        let qs: [LQuizQuestion] = try await api.send("GET", "api/courses/\(course)/quizzes/\(quiz)/questions?submission_id=\(submission)", timeout: 60)
        return qs.sorted { ($0.position ?? 0) < ($1.position ?? 0) }
    }

    func quizSaveAnswers(_ sub: LQuizSubmission, _ answers: [Int: LQAnswer]) async throws {
        let list: [[String: Any]] = answers.keys.sorted().compactMap { k -> [String: Any]? in
            guard let v = answers[k] else { return nil }
            return ["id": k, "answer": v.json]
        }
        if list.isEmpty { return }
        let body: [String: Any] = ["attempt": lqNull(sub.attempt), "validation_token": lqNull(sub.validation_token), "quiz_questions": list]
        try await api.raw("PUT", "api/quiz-submissions/\(sub.id)/answer", json: body, timeout: 30)
    }

    /// Submits the attempt for grading.
    func quizComplete(course: Int, quiz: Int, _ sub: LQuizSubmission) async throws {
        let body: [String: Any] = ["attempt": lqNull(sub.attempt), "validation_token": lqNull(sub.validation_token)]
        try await api.raw("POST", "api/courses/\(course)/quizzes/\(quiz)/submissions/\(sub.id)/complete", json: body, timeout: 60)
    }

    func quizAutocheck(course: Int, assignment: Int, _ q: LQuizQuestion) async throws -> LQuizHint {
        let body: [String: Any] = [
            "question_html": q.question_text ?? "",
            "question_text": LQuizHTML.strip(q.question_text),
            "question_type": q.question_type ?? "",
            "answer_options": q.options.map { $0.text ?? "" },
            "answer_options_html": q.options.map { $0.markup },
        ]
        return try await api.send("POST", "api/courses/\(course)/assignments/\(assignment)/autocheck", json: body, timeout: 60)
    }

    /// Starts a background browser take on the server. Returns the job id. `dryRun` answers without submitting.
    func quizBrowserTake(course: Int, quiz: Int, dryRun: Bool) async throws -> String {
        struct R: Decodable { let job_id: String? }
        var path = "api/courses/\(course)/quizzes/\(quiz)/browser-take?background=1"
        if dryRun { path += "&dry_run=1" }
        let r: R = try await api.send("POST", path, json: ["background": true, "dry_run": dryRun], timeout: 15)
        guard let id = r.job_id, !id.isEmpty else { throw APIError.server(status: 0, message: "The server did not start a job.") }
        return id
    }

    func quizJob(_ id: String) async throws -> LQuizJob { try await api.send("GET", "api/browser-take/job/\(id)", timeout: 15) }

    /// Every job the server knows from the last 2 hours (to pick up jobs after a reinstall or from the web app).
    func quizJobs() async throws -> [LQuizJob] {
        struct R: Decodable { let jobs: [LQuizJob]? }
        let r: R = try await api.send("GET", "api/browser-take/jobs", timeout: 15)
        return r.jobs ?? []
    }

    func quizDismissJob(_ id: String) async {
        _ = try? await api.raw("DELETE", "api/browser-take/job/\(id)", timeout: 15)
    }

    /// POST .../auto-complete and read its event stream line by line ("data: {json}"), calling `onEvent` for each.
    /// Uses the APIClient's own URLSession, so the session cookie (and demo mode) apply.
    func quizAutoComplete(course: Int, quiz: Int, body: [String: Any], onEvent: (LQuizEvent) -> Void) async throws {
        var req = URLRequest(url: api.url("api/courses/\(course)/quizzes/\(quiz)/auto-complete"))
        req.httpMethod = "POST"
        // Idle limit between bytes, not a total limit. The server's browser path can stay silent for more than
        // 10 minutes (page loads, human-pace answering), so this is generous.
        req.timeoutInterval = 3600
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        for (k, v) in api.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        var reauthed = false
        var streaming = false                // true once the server accepted the run and events are flowing
        let decoder = JSONDecoder()
        while true {
            do {
                let (bytes, resp) = try await api.session.bytes(for: req)
                guard let http = resp as? HTTPURLResponse else { throw APIError.offline("No reply") }
                if http.statusCode == 401 {
                    bytes.task.cancel()
                    if !reauthed, let re = api.reauth { reauthed = true; try await re(); continue }
                    throw APIError.unauthorized
                }
                guard (200..<300).contains(http.statusCode) else {
                    var data = Data()
                    for try await b in bytes {
                        data.append(b)
                        if data.count > 65_536 { break }
                    }
                    let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                    throw APIError.server(status: http.statusCode, message: msg ?? "Error \(http.statusCode)")
                }
                streaming = true
                for try await line in bytes.lines {
                    guard line.hasPrefix("data: ") else { continue }
                    guard let d = String(line.dropFirst(6)).data(using: .utf8),
                          let ev = try? decoder.decode(LQuizEvent.self, from: d) else { continue }
                    onEvent(ev)
                }
                return
            } catch let e as URLError where e.code == .cancelled {
                throw CancellationError()
            } catch let e as URLError {
                if streaming {
                    // The run lives on the server, not in this connection: losing the stream does not stop it.
                    throw APIError.offline("Lost the connection to the run. The run may still be going on the server. "
                                           + "Check Canvas before trying again.")
                }
                throw APIError.offline(APIClient.describe(e))
            }
        }
    }
}

// MARK: - Screen state (QuizTaker)

enum LQuizPhase: Equatable {
    case ready, loading, taking, submitting, submitted, error, autoRunning, autoDone, autoIncomplete
}

enum LQuizAutoStart: Hashable { case take, ai }

@MainActor
final class LQuizModel: ObservableObject {
    let store: LearnStore
    let courseId: Int
    let quizId: Int
    let assignmentId: Int?

    @Published var info: LQuizInfo?
    @Published var infoLoading = true
    @Published var phase: LQuizPhase = .ready
    @Published var questions: [LQuizQuestion] = []
    @Published var answers: [Int: LQAnswer] = [:]
    @Published var submission: LQuizSubmission?
    @Published var error: String?
    @Published var elapsed = 0
    @Published var flagged: Set<Int> = []
    @Published var current = 0
    @Published var accessCode = ""
    @Published var needsAccessCode = false
    @Published var apiRefused = false
    @Published var confirmUnanswered: Int?        // set -> the view asks "Submit anyway?"

    // AI Auto-Check while taking
    @Published var hasStudySession = false
    @Published var autoCheck = false
    @Published var hints: [Int: LQuizHintState] = [:]
    @Published var hintOpen: Set<Int> = []

    // AI auto-complete
    @Published var autoPhase = ""
    @Published var autoMessage = ""
    @Published var autoSteps: [LQuizStep] = []
    @Published var autoResult: LQuizEvent?
    @Published var autoCurrent = 0
    @Published var autoTotal = 0
    @Published var autoText = ""
    @Published var autoThinking = false
    @Published var autoSpeed = "lightspeed"        // "lightspeed" | "normal" (human pace)

    @Published var backgroundBusy = false
    @Published var openURL: IdentifiedURL?

    var visible = false
    var leave: (() -> Void)?
    private var startedAt: Date?
    private var clock: Task<Void, Never>?
    private var autosave: Task<Void, Never>?

    init(store: LearnStore, courseId: Int, quizId: Int, assignmentId: Int?, info: LQuizInfo?) {
        self.store = store
        self.courseId = courseId
        self.quizId = quizId
        self.assignmentId = assignmentId
        self.info = info
        self.infoLoading = info == nil && assignmentId != nil
        if info == nil && assignmentId == nil { self.info = .fallback(htmlURL: store.canvas("courses/\(courseId)/quizzes/\(quizId)")?.absoluteString) }
    }

    var quiz: LQuizInfo.Quiz? { info?.quiz }
    var openSub: LQuizInfo.Open? { info?.open_submission }
    var canvasOnly: Bool { (info?.needsBrowser ?? false) || apiRefused }
    var timeLimit: Int? { quiz?.time_limit.flatMap { $0 > 0 ? $0 * 60 : nil } }
    var remaining: Int? { timeLimit.map { max($0 - elapsed, 0) } }
    var title: String { quiz?.title ?? "Quiz \(quizId)" }

    func answered(_ q: LQuizQuestion) -> Bool {
        guard let a = answers[q.id] else { return false }
        return !a.isBlank
    }
    var answeredCount: Int { questions.filter { answered($0) }.count }

    // MARK: loading

    func load() async {
        if let aid = assignmentId, infoLoading {
            do {
                let i = try await store.quizInfo(aid)
                withAnimation(Motion.standard) { info = i }
            } catch is CancellationError {
                return
            } catch {
                let url = store.canvas("courses/\(courseId)/assignments/\(aid)")?.absoluteString
                withAnimation(Motion.standard) { info = .fallback(htmlURL: url) }
            }
            infoLoading = false
        }
        if let aid = assignmentId {
            hasStudySession = await store.quizHasStudySession(course: courseId, assignment: aid)
        }
    }

    // MARK: Take on Canvas

    func openOnCanvas() {
        if let s = quiz?.html_url, let u = URL(string: s) { openURL = IdentifiedURL(url: u) }
    }

    // MARK: manual taking

    func startQuiz() async {
        if canvasOnly { openOnCanvas(); return }
        withAnimation(Motion.standard) { phase = .loading; error = nil }
        do {
            let sub = try await store.quizStart(course: courseId, quiz: quizId, accessCode: accessCode)
            submission = sub
            let qs = try await store.quizQuestions(course: courseId, quiz: quizId, submission: sub.id)
            var pre: [Int: LQAnswer] = [:]
            for q in qs { if let a = q.answer, !a.isBlank { pre[q.id] = a } }
            questions = qs
            answers = pre
            current = 0
            flagged = []
            withAnimation(Motion.standard) { phase = .taking }
            startClock()
        } catch is CancellationError {
            phase = .ready
        } catch {
            let msg = error.localizedDescription
            var status = 0
            if case APIError.server(let s, _) = error { status = s }
            withAnimation(Motion.standard) {
                if msg.lowercased().contains("access code") {
                    needsAccessCode = true
                    phase = .ready
                } else if status == 501 || msg.contains("needs_browser") || msg.contains("501") || msg.contains("Not Implemented") {
                    // The API can't serve this quiz. The user chose to answer it themselves, so offer Canvas,
                    // never a silent switch to AI.
                    apiRefused = true
                    phase = .ready
                } else {
                    self.error = LFmt.clean(error)
                    phase = .error
                }
            }
        }
    }

    private func startClock() {
        clock?.cancel(); autosave?.cancel()
        startedAt = Date()
        elapsed = 0
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.phase == .taking, let t = self.startedAt else { return }
                self.elapsed = Int(Date().timeIntervalSince(t))
                if let r = self.remaining, r <= 0 {          // time is up: submit what there is
                    await self.submit(force: true)
                    return
                }
            }
        }
        autosave = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, !Task.isCancelled, self.phase == .taking else { return }
                await self.save()
            }
        }
    }

    private func stopClock() { clock?.cancel(); autosave?.cancel() }

    func save() async {
        guard let sub = submission else { return }
        try? await store.quizSaveAnswers(sub, answers)
    }

    func set(_ qid: Int, _ value: LQAnswer) { answers[qid] = value }

    func toggleFlag(_ qid: Int) {
        if flagged.contains(qid) { flagged.remove(qid) } else { flagged.insert(qid) }
    }

    func go(_ i: Int) {
        guard questions.indices.contains(i) else { return }
        withAnimation(Motion.standard) { current = i }
        fetchHintIfNeeded()
    }

    /// Submit. Unless forced (timer ran out / user confirmed), blanks ask first, like the web app's confirm().
    func submit(force: Bool = false) async {
        guard phase == .taking, let sub = submission else { return }
        if !force {
            let blank = questions.filter { !answered($0) }.count
            if blank > 0 { confirmUnanswered = blank; return }
        }
        withAnimation(Motion.standard) { phase = .submitting }
        do {
            await save()
            try await store.quizComplete(course: courseId, quiz: quizId, sub)
            stopClock()
            withAnimation(Motion.standard) { phase = .submitted }
            finished(after: 2)
        } catch is CancellationError {
        } catch {
            self.error = LFmt.clean(error)
            withAnimation(Motion.standard) { phase = .error }
        }
    }

    /// The web app returns to the assignment ~2 s after onComplete and reloads it.
    private func finished(after seconds: Double) {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self else { return }
            await self.store.refresh(force: true)
            if self.visible { self.leave?() }
        }
    }

    // MARK: AI Auto-Check

    func setAutoCheck(_ on: Bool) {
        autoCheck = on
        fetchHintIfNeeded()
    }

    func fetchHintIfNeeded() {
        guard autoCheck, phase == .taking, let aid = assignmentId, questions.indices.contains(current) else { return }
        let q = questions[current]
        if hints[q.id] != nil { return }
        hints[q.id] = .loading
        Task { [weak self] in
            guard let self else { return }
            do {
                let h = try await self.store.quizAutocheck(course: self.courseId, assignment: aid, q)
                withAnimation(Motion.standard) {
                    self.hints[q.id] = .ready(h)
                    self.hintOpen.insert(q.id)
                }
            } catch {
                self.hints[q.id] = .failed(LFmt.clean(error))
            }
        }
    }

    func toggleHint(_ qid: Int) {
        withAnimation(Motion.standard) {
            if hintOpen.contains(qid) { hintOpen.remove(qid) } else { hintOpen.insert(qid) }
        }
    }

    // MARK: AI auto-complete (SSE)

    /// `mode: "continue"` resumes an open attempt. The stream is not tied to this screen: like the web app,
    /// leaving the page lets the run finish on the server.
    func startAuto(continueAttempt: Bool) {
        withAnimation(Motion.standard) {
            phase = .autoRunning
            autoPhase = "preparing"
            autoMessage = continueAttempt ? "Resuming your open attempt..." : "Initializing AI auto-complete..."
            autoSteps = []
            autoResult = nil
            autoCurrent = 0
            autoTotal = 0
            autoText = ""
            autoThinking = false
            error = nil
        }
        var body: [String: Any] = ["speed": autoSpeed]
        if !accessCode.isEmpty { body["access_code"] = accessCode }
        if continueAttempt { body["mode"] = "continue" }
        let course = courseId, quiz = quizId
        Task { [self] in
            do {
                try await store.quizAutoComplete(course: course, quiz: quiz, body: body) { ev in self.handle(ev) }
                if phase == .autoRunning {          // stream ended without a verdict
                    error = "The connection closed before the quiz finished. Check Canvas before trying again."
                    withAnimation(Motion.standard) { phase = .error }
                }
            } catch is CancellationError {
            } catch {
                self.error = LFmt.clean(error)
                withAnimation(Motion.standard) { phase = .error }
            }
        }
    }

    private func handle(_ ev: LQuizEvent) {
        withAnimation(Motion.standard) {
            switch ev.type {
            case "phase":
                autoPhase = ev.phase ?? autoPhase
                autoMessage = ev.message ?? autoMessage
                if ev.phase == "submitting" { autoThinking = false }
            case "progress":
                if let m = ev.message { autoMessage = m }
                if let t = ev.total, t > 0 { autoTotal = t }
            case "answering":
                autoCurrent = ev.question ?? autoCurrent
                autoTotal = ev.total ?? autoTotal
                autoText = ev.text ?? ""
                autoThinking = true
                autoMessage = "Reading question \(autoCurrent) of \(autoTotal)…"
            case "answered":
                autoCurrent = ev.question ?? autoCurrent
                autoThinking = false
                autoSteps.append(LQuizStep(
                    question: ev.question ?? 0,
                    confidence: ev.confidence?.int ?? 0,
                    webVerified: ev.web_verified?.value ?? false,
                    suggested: ev.suggested?.value ?? "",
                    reasoning: ev.reasoning ?? "",
                    mapped: ev.mapped?.value ?? true,
                    skipped: ev.skipped?.value ?? false))
            case "complete":
                autoResult = ev
                phase = .autoDone
                if !visible {
                    let s = ev.score.map { " Score: \($0.value)." } ?? ""
                    store.toaster.show("\(title) was completed by AI.\(s)", tone: .ok, seconds: 6)
                }
                finished(after: 5)
            case "incomplete":
                autoResult = ev
                phase = .autoIncomplete
                if !visible { store.toaster.show("\(title) was NOT submitted. It needs your review.", tone: .warn, seconds: 8) }
            case "error":
                if ev.needs_access_code?.value ?? false {
                    needsAccessCode = true
                    phase = .ready
                } else {
                    error = ev.message ?? "Something went wrong"
                    phase = .error
                    if !visible { store.toaster.show("\(title): \(error ?? "")", tone: .bad, seconds: 8) }
                }
            default: break
            }
        }
    }

    // MARK: background browser take

    func runInBackground(dryRun: Bool) async {
        backgroundBusy = true
        defer { backgroundBusy = false }
        do {
            let id = try await store.quizBrowserTake(course: courseId, quiz: quizId, dryRun: dryRun)
            LQuizJobsBook.add(LQuizTracked(job_id: id, course_id: courseId, quiz_id: quizId, quiz_title: title,
                                           started_at: Date().timeIntervalSince1970 * 1000))
            store.toaster.show(dryRun ? "Dry run started in the background" : "Quiz running in the background", tone: .ok)
            finished(after: 2)
        } catch is CancellationError {
        } catch {
            self.error = "Failed to move to background: " + LFmt.clean(error)
            store.toaster.show(self.error ?? "", tone: .bad, seconds: 6)
        }
    }

    func disappeared() {
        visible = false
        if phase == .taking { Task { await save() } }
    }

    func backToReady() { withAnimation(Motion.standard) { phase = .ready } }
}

// MARK: - Demo fixtures (invented; demo mode only)

enum LearnDemoQuiz {
    private static let host = "https://canvas.example.edu"

    static func handle(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)? {
        let p = path.split(separator: "/").map(String.init)          // ["api", ...]
        guard p.first == "api" else { return nil }

        // /api/assignments/:id/quiz-info
        if method == "GET", p.count == 4, p[1] == "assignments", p[3] == "quiz-info", let id = Int(p[2]) {
            switch id {
            case 9102: return (200, info(quiz: 77, title: "Quiz 9: Confidence Intervals", open: false, used: 0, allowed: 2))
            case 9111: return (200, info(quiz: 70, title: "Quiz 7: Sampling", open: false, used: 1, allowed: 1))
            default: return (400, ["error": "Not a quiz assignment"])
            }
        }
        // /api/browser-take/...
        if p.count >= 2, p[1] == "browser-take" {
            if method == "GET", p.count == 3, p[2] == "jobs" {
                let list: [[String: Any]] = Demo.screen == "learn.quiz.jobs" ? [job("d3m0a1b2"), job("d3m0c3d4")] : []
                return (200, ["jobs": list] as [String: Any])
            }
            if p.count == 4, p[2] == "job" {
                if method == "DELETE" { return (200, ["ok": true]) }
                return (200, job(p[3]))
            }
            return nil
        }
        // /api/quiz-submissions/:id/answer
        if method == "PUT", p.count == 4, p[1] == "quiz-submissions", p[3] == "answer" {
            return (200, ["quiz_submission_questions": [] as [Any]] as [String: Any])
        }
        // /api/courses/:c/assignments/:a/(study/status|autocheck)
        if p.count >= 5, p[1] == "courses", p[3] == "assignments" {
            if method == "GET", p.count == 7, p[5] == "study", p[6] == "status" {
                return (200, ["exists": true, "created_at": ISO8601DateFormatter().string(from: Demo.fixedNow.addingTimeInterval(-86400))] as [String: Any])
            }
            if method == "POST", p.count == 6, p[5] == "autocheck" { return (200, hint(body)) }
            return nil
        }
        // /api/courses/:c/quizzes/:q/...
        guard p.count >= 5, p[1] == "courses", p[3] == "quizzes" else { return nil }
        let action = p.count > 5 ? p[5] : ""
        switch (method, p.count, action) {
        case ("POST", 6, "start"):
            return (200, ["quiz_submissions": [submission()]] as [String: Any])
        case ("GET", 6, "questions"):
            return (200, questions())
        case ("POST", 8, "submissions") where p[7] == "complete":
            return (200, ["quiz_submissions": [submission()]] as [String: Any])
        case ("POST", 6, "browser-take"):
            return (200, ["ok": true, "job_id": "d3m0e5f6", "state": "running"] as [String: Any])
        case ("POST", 6, "auto-complete"):
            return (200, Data(stream(partial: Demo.screen == "learn.quiz.ai.running").utf8))
        default:
            return nil
        }
    }

    private static func info(quiz: Int, title: String, open: Bool, used: Int, allowed: Int) -> [String: Any] {
        var q: [String: Any] = [:]
        q["title"] = title
        q["time_limit"] = 30
        q["question_count"] = 9
        q["points_possible"] = 20
        q["allowed_attempts"] = allowed
        q["scoring_policy"] = "keep_highest"
        q["quiz_type"] = "assignment"
        q["one_question_at_a_time"] = false
        q["html_url"] = "\(host)/courses/502/quizzes/\(quiz)"
        let iso = ISO8601DateFormatter()
        var attempts: [[String: Any]] = []
        if used > 0 {
            let a: [String: Any] = ["attempt": 1, "score": 15.5, "kept_score": 15.5,
                                    "started_at": iso.string(from: Demo.fixedNow.addingTimeInterval(-200_000)),
                                    "finished_at": iso.string(from: Demo.fixedNow.addingTimeInterval(-198_800))]
            attempts.append(a)
        }
        var d: [String: Any] = [:]
        d["quiz"] = q
        d["attempts"] = attempts
        d["can_retake"] = used < allowed
        d["attempts_used"] = used
        d["attempts_remaining"] = allowed - used
        d["needs_browser"] = false
        if open {
            let o: [String: Any] = ["id": 8801, "attempt": 1, "answered": 3, "total": 9]
            d["open_submission"] = o
        } else {
            d["open_submission"] = NSNull()
        }
        return d
    }

    private static func submission() -> [String: Any] {
        ["id": 8801, "attempt": 1, "validation_token": "demo-token", "workflow_state": "untaken"]
    }

    private static func opt(_ id: Int, _ text: String, blank: String? = nil) -> [String: Any] {
        var d: [String: Any] = ["id": id, "text": text, "html": ""]
        if let blank { d["blank_id"] = blank }
        return d
    }

    private static func q(_ id: Int, _ pos: Int, _ type: String, _ html: String, _ opts: [[String: Any]],
                          matches: [[String: Any]] = [], answer: Any = NSNull()) -> [String: Any] {
        var d: [String: Any] = [:]
        d["id"] = id
        d["position"] = pos
        d["question_type"] = type
        d["question_text"] = html
        d["answers"] = opts
        d["matches"] = matches
        d["answer"] = answer
        d["flagged"] = false
        return d
    }

    private static func questions() -> [[String: Any]] {
        let q1 = q(301, 1, "multiple_choice_question",
                   "<p>A 95% confidence interval for a mean is (12.1, 15.3). What is the sample mean?</p>",
                   [opt(1, "12.1"), opt(2, "13.7"), opt(3, "15.3"), opt(4, "3.2")], answer: 2)
        let q2 = q(302, 2, "true_false_question",
                   "<p>With everything else the same, a larger sample gives a narrower confidence interval.</p>",
                   [opt(11, "True"), opt(12, "False")])
        let q3 = q(303, 3, "multiple_answers_question",
                   "<p>Which of these change the width of a confidence interval? Select all that apply.</p>",
                   [opt(21, "Sample size"), opt(22, "Confidence level"), opt(23, "Sample standard deviation"), opt(24, "The name of the variable")])
        let q4 = q(304, 4, "numerical_question",
                   "<p>A sample of 36 has a standard deviation of 12. What is the standard error of the mean?</p>", [])
        let q5 = q(305, 5, "short_answer_question",
                   "<p>Which Greek letter is used for the population mean?</p>", [])
        let q6 = q(306, 6, "fill_in_multiple_blanks_question",
                   "<p>The critical value for 95% confidence is about [z95], and for 99% it is about [z99].</p>", [])
        let m1: [[String: Any]] = [["match_id": 901, "text": "Spread of a sampling distribution"],
                                   ["match_id": 902, "text": "Half the width of an interval"],
                                   ["match_id": 903, "text": "Long-run share of intervals that capture the parameter"]]
        let q7 = q(307, 7, "matching_question", "<p>Match each term to its meaning.</p>",
                   [opt(31, "Standard error"), opt(32, "Margin of error"), opt(33, "Confidence level")], matches: m1)
        let q8 = q(308, 8, "multiple_dropdowns_question",
                   "<p>The margin of error [moe] as the sample grows, and the interval [width] as the confidence level rises.</p>",
                   [opt(41, "shrinks", blank: "moe"), opt(42, "grows", blank: "moe"),
                    opt(43, "gets narrower", blank: "width"), opt(44, "gets wider", blank: "width")])
        let q9 = q(309, 9, "essay_question",
                   "<p>In two or three sentences, explain what \"95% confident\" means for an interval you computed.</p>", [])
        return [q1, q2, q3, q4, q5, q6, q7, q8, q9]
    }

    private static func hint(_ body: Any?) -> [String: Any] {
        let type = ((body as? [String: Any])?["question_type"] as? String) ?? ""
        let answer: String = type == "true_false_question" ? "True" : (type == "multiple_choice_question" ? "13.7" : "See the Week 12 notes")
        return ["suggested_answer": answer, "confidence": 88,
                "reasoning": "The sample mean sits at the centre of the interval: (12.1 + 15.3) / 2 = 13.7.",
                "sources": ["Week 12: Estimating a Mean", "Lecture slides: Confidence Intervals"]]
    }

    private static func job(_ id: String) -> [String: Any] {
        let now = Date().timeIntervalSince1970
        var d: [String: Any] = [:]
        d["id"] = id
        d["course_id"] = 502
        d["quiz_id"] = id == "d3m0c3d4" ? 70 : 77
        d["dry_run"] = false
        d["started_at"] = now - 95
        let answered: [[String: Any]] = [["n": 1, "answer": "13.7", "confidence": 92],
                                         ["n": 2, "answer": "True", "confidence": 95],
                                         ["n": 3, "answer": "Sample size, Confidence level, Sample standard deviation", "confidence": 74]]
        d["answered"] = answered
        if id == "d3m0c3d4" {
            d["state"] = "done"; d["phase"] = "done"; d["message"] = "Complete — score 18 / 20"
            d["current_question"] = 9; d["total_questions"] = 9
            d["result"] = ["score": "18 / 20", "submitted": true, "questions": [] as [Any]] as [String: Any]
        } else {
            d["state"] = "running"; d["phase"] = "answering"; d["message"] = "Q4: A sample of 36 has a standard deviation of 12. What is"
            d["current_question"] = 4; d["total_questions"] = 9
            d["result"] = NSNull()
        }
        return d
    }

    private static func ev(_ d: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: d), let s = String(data: data, encoding: .utf8) else { return "" }
        return "data: \(s)\n\n"
    }

    private static func stream(partial: Bool) -> String {
        let texts = ["A 95% confidence interval for a mean is (12.1, 15.3). What is the sample mean?",
                     "With everything else the same, a larger sample gives a narrower confidence interval.",
                     "Which of these change the width of a confidence interval? Select all that apply.",
                     "A sample of 36 has a standard deviation of 12. What is the standard error of the mean?",
                     "Which Greek letter is used for the population mean?",
                     "The critical value for 95% confidence is about [z95], and for 99% it is about [z99].",
                     "Match each term to its meaning.",
                     "The margin of error [moe] as the sample grows, and the interval [width] as the confidence level rises.",
                     "In two or three sentences, explain what \"95% confident\" means for an interval you computed."]
        let picks = ["13.7", "True", "Sample size, Confidence level, Sample standard deviation", "2", "μ (mu)",
                     "z95: 1.96, z99: 2.576", "Standard error → spread; Margin of error → half width; Confidence level → long-run share",
                     "moe: shrinks, width: gets wider", "If we repeated the sampling many times, about 95% of the intervals built this way would contain the true mean."]
        let types = ["multiple_choice_question", "true_false_question", "multiple_answers_question", "numerical_question",
                     "short_answer_question", "fill_in_multiple_blanks_question", "matching_question",
                     "multiple_dropdowns_question", "essay_question"]
        let confs = [96, 94, 81, 90, 88, 85, 72, 91, 64]
        let why = ["The sample mean is the midpoint of the interval.",
                   "Standard error falls as n grows, so the margin shrinks.",
                   "Width depends on n, the confidence level and the spread; the variable's name does not matter.",
                   "SE = s / √n = 12 / 6 = 2.",
                   "Greek mu stands for the population mean.",
                   "Standard normal critical values from the Week 12 table.",
                   "Definitions from the Week 12 reading.",
                   "Larger n lowers the margin; higher confidence widens the interval.",
                   "Confidence describes the method's long-run capture rate, not one interval."]
        var out = ev(["type": "phase", "phase": "preparing", "message": "Finding quiz assignment..."])
        out += ev(["type": "phase", "phase": "context", "message": "Gathering course module content..."])
        out += ev(["type": "progress", "message": "Loaded cached study context"])
        out += ev(["type": "phase", "phase": "starting", "message": "Starting quiz attempt..."])
        out += ev(["type": "phase", "phase": "questions", "message": "Loading quiz questions..."])
        out += ev(["type": "progress", "message": "9 questions loaded", "total": 9])
        out += ev(["type": "phase", "phase": "answering", "message": "AI answering questions..."])
        var results: [[String: Any]] = []
        let upto = partial ? 4 : texts.count
        for i in 0..<upto {
            out += ev(["type": "answering", "question": i + 1, "total": 9, "question_type": types[i], "text": texts[i]])
            out += ev(["type": "answered", "question": i + 1, "total": 9, "confidence": confs[i], "web_verified": i % 3 == 0,
                       "suggested": picks[i], "reasoning": why[i], "mapped": true])
            var r: [String: Any] = [:]
            r["number"] = i + 1; r["question"] = texts[i]; r["suggested_answer"] = picks[i]
            r["confidence"] = confs[i]; r["reasoning"] = why[i]; r["web_verified"] = i % 3 == 0
            r["sources"] = i % 3 == 0 ? ["Week 12: Estimating a Mean"] : [] as [String]
            results.append(r)
        }
        if partial {
            out += ev(["type": "answering", "question": 5, "total": 9, "question_type": types[4], "text": texts[4]])
            return out
        }
        out += ev(["type": "phase", "phase": "submitting", "message": "Saving 9 answer(s) to Canvas..."])
        out += ev(["type": "progress", "message": "Canvas confirmed 9/9 answers saved"])
        out += ev(["type": "phase", "phase": "submitting", "message": "All questions answered — submitting quiz..."])
        let total = confs.reduce(0, +)
        out += ev(["type": "complete", "message": "Quiz submitted — all questions answered!", "questions": results,
                   "total_answered": 9, "total_questions": 9, "avg_confidence": Double(total) / 9.0, "method": "api"])
        return out
    }
}
