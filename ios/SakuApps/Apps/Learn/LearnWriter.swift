import SwiftUI
import WebKit
import UniformTypeIdentifiers

// SakuLearn "Writer": the AI discussion / essay pipeline (web: components/DiscussionAIModal.jsx) and the
// Humanizer (web: pages/Humanizer.jsx). Server: app.py /api/assignments/:id/ai-type, /ai-discuss/*,
// /api/humanizer/*. This file: wire models, LearnStore calls and the UI pieces both screens share.
// Screens: LearnWriter2.swift (LWriterScreen, LWriterEntry), LearnWriter3.swift (result cards, demo),
// LearnHumanizer.swift (LHumanizerScreen).
//
// The pipeline rows carry many optional, loosely typed JSON columns (some still raw strings when the
// server could not parse them), so they are read with JSONSerialization instead of strict Decodable.

// MARK: - Loose JSON

enum LWriterJSON {
    static func object(_ d: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any]) ?? [:]
    }
    /// A JSON column that may still be a string holding JSON.
    static func parsed(_ v: Any?) -> Any? {
        if v is NSNull { return nil }
        if let s = v as? String, let f = s.first, f == "{" || f == "[",
           let d = s.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) { return o }
        return v
    }
    static func str(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }
    /// Non-empty string or nil.
    static func text(_ v: Any?) -> String? {
        guard let s = str(v), !s.isEmpty else { return nil }
        return s
    }
    static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) ?? Double(s).map { Int($0) } }
        return nil
    }
    static func dbl(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
    static func bool(_ v: Any?) -> Bool {
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }
    static func dict(_ v: Any?) -> [String: Any]? { parsed(v) as? [String: Any] }
    static func list(_ v: Any?) -> [Any]? { parsed(v) as? [Any] }
    static func strings(_ v: Any?) -> [String] { (list(v) ?? []).compactMap { str($0) } }
    /// Numbers the way the web app prints them (12 not 12.0, 12.5 stays 12.5).
    static func num(_ v: Double) -> String {
        v.rounded() == v ? String(Int(v)) : String(format: "%g", v)
    }
    static func words(_ s: String?) -> Int {
        guard let s else { return 0 }
        return s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

// MARK: - Models

struct LWriterLog: Equatable {
    let time: String
    let level: String
    let message: String
    init(_ d: [String: Any]) {
        time = LWriterJSON.str(d["time"]) ?? ""
        level = LWriterJSON.str(d["level"]) ?? "info"
        message = LWriterJSON.str(d["message"]) ?? ""
    }
}

struct LWriterDetector: Equatable {
    let detector: String
    let status: String
    let score: Double?
    let passed: Bool
    let error: String?
    let note: String?
    init(_ d: [String: Any]) {
        detector = LWriterJSON.str(d["detector"]) ?? "Detector"
        status = LWriterJSON.str(d["status"]) ?? ""
        score = LWriterJSON.dbl(d["score"])
        passed = LWriterJSON.bool(d["passed"])
        error = LWriterJSON.text(d["error"])
        note = LWriterJSON.text(d["note"])
    }
    static func list(_ v: Any?) -> [LWriterDetector]? {
        guard let d = LWriterJSON.dict(v) else { return nil }
        return (LWriterJSON.list(d["results"]) ?? []).compactMap { ($0 as? [String: Any]).map(LWriterDetector.init) }
    }
}

struct LWriterUpload: Identifiable, Equatable {
    let id: Int
    let filename: String
    let pages: Int?
    let chars: Int?
    let title: String?
    init(_ d: [String: Any]) {
        id = LWriterJSON.int(d["id"]) ?? LWriterJSON.int(d["file_id"]) ?? 0
        filename = LWriterJSON.str(d["filename"]) ?? "file.pdf"
        pages = LWriterJSON.int(d["pages"])
        chars = LWriterJSON.int(d["chars"])
        title = LWriterJSON.text(d["title"])
    }
}

struct LWriterQuality: Equatable {
    let overall: String?
    let readability: String?
    let wordCount: Int?
    let missed: [String]
    init(_ d: [String: Any]) {
        overall = LWriterJSON.text(d["overall_quality"])
        readability = LWriterJSON.text(d["readability"])
        wordCount = LWriterJSON.int(d["word_count"])
        missed = LWriterJSON.strings(d["questions_missed"])
    }
}

struct LWriterRequirements: Equatable {
    let questions: [String]
    let wordMin: Int?
    let wordMax: Int?
    init(_ d: [String: Any]) {
        questions = LWriterJSON.strings(d["specific_questions"])
        wordMin = LWriterJSON.int(d["word_count_min"])
        wordMax = LWriterJSON.int(d["word_count_max"])
    }
}

struct LWriterReply: Equatable {
    let author: String
    let original: String
    let reply: String
    init(_ d: [String: Any]) {
        author = LWriterJSON.str(d["author"]) ?? "Classmate"
        original = LWriterJSON.str(d["original"]) ?? ""
        reply = LWriterJSON.str(d["reply"]) ?? ""
    }
}

struct LWriterContext: Equatable {
    struct Item: Equatable {
        let title: String
        let type: String
        let chars: Int
        let status: String
        let detail: String?
        let truncated: Bool
    }
    struct Module: Equatable {
        let name: String
        let items: [Item]
        let totalItems: Int
        let itemsRead: Int
        let totalChars: Int
    }
    struct File: Equatable { let filename: String; let pages: Int; let chars: Int }
    struct Book: Equatable { let title: String; let cover: String? }
    struct Verification: Equatable { let verified: Bool; let message: String; let missing: [String] }

    let modules: [Module]
    let totalChars: Int
    let peerPosts: Int
    let files: [File]
    let books: [Book]
    let verification: Verification?
    let truncated: Bool

    init(_ d: [String: Any], peerStyle: [String: Any]?) {
        modules = (LWriterJSON.list(d["modules"]) ?? []).compactMap { m -> Module? in
            guard let m = m as? [String: Any] else { return nil }
            let items: [Item] = (LWriterJSON.list(m["items"]) ?? []).compactMap { i -> Item? in
                guard let i = i as? [String: Any] else { return nil }
                return Item(title: LWriterJSON.str(i["title"]) ?? "", type: LWriterJSON.str(i["type"]) ?? "",
                            chars: LWriterJSON.int(i["chars"]) ?? 0, status: LWriterJSON.str(i["status"]) ?? "empty",
                            detail: LWriterJSON.text(i["detail"]), truncated: LWriterJSON.bool(i["truncated"]))
            }
            return Module(name: LWriterJSON.str(m["name"]) ?? "", items: items,
                          totalItems: LWriterJSON.int(m["total_items"]) ?? items.count,
                          itemsRead: LWriterJSON.int(m["items_read"]) ?? items.filter { $0.status == "read" }.count,
                          totalChars: LWriterJSON.int(m["total_chars"]) ?? 0)
        }
        totalChars = LWriterJSON.int(d["total_chars"]) ?? 0
        let pp = LWriterJSON.int(d["peer_posts"]) ?? 0
        peerPosts = pp > 0 ? pp : (LWriterJSON.int(peerStyle?["posts_sampled"]) ?? 0)
        files = (LWriterJSON.list(d["uploaded_files"]) ?? []).compactMap { f -> File? in
            guard let f = f as? [String: Any] else { return nil }
            return File(filename: LWriterJSON.str(f["filename"]) ?? "", pages: LWriterJSON.int(f["pages"]) ?? 0,
                        chars: LWriterJSON.int(f["chars"]) ?? 0)
        }
        books = (LWriterJSON.list(d["textbooks"]) ?? []).compactMap { b -> Book? in
            guard let b = b as? [String: Any] else { return nil }
            return Book(title: LWriterJSON.str(b["title"]) ?? "", cover: LWriterJSON.text(b["cover_url"]))
        }
        if let v = LWriterJSON.dict(d["verification"]) {
            let missing: [String] = (LWriterJSON.list(v["missing"]) ?? []).map { m -> String in
                if let s = m as? String { return s }
                let o = m as? [String: Any]
                return "\(LWriterJSON.str(o?["textbook"]) ?? "") \(LWriterJSON.str(o?["chapters"]) ?? "")"
            }
            verification = Verification(verified: LWriterJSON.bool(v["verified"]),
                                        message: LWriterJSON.str(v["message"]) ?? "", missing: missing)
        } else {
            verification = nil
        }
        truncated = LWriterJSON.bool(d["truncated"])
    }
}

/// The latest discussion_automations row for an assignment (GET ai-discuss/status), never "none".
struct LWriterStatus: Equatable {
    let id: Int?
    let status: String
    let phase: String
    let phaseDetail: String?
    let profile: String?
    let assignmentType: String?
    let finalText: String
    let error: String?
    let captchaNeeded: Bool
    let captchaDetector: String?
    let citationsEnabled: Bool
    let detection: [LWriterDetector]?
    let quality: LWriterQuality?
    let requirements: LWriterRequirements?
    let questions: [String]
    /// nil when the column is empty (the web app then offers "Generate Replies").
    let replies: [LWriterReply]?
    let notes: [String]
    let context: LWriterContext?
    let updatedAt: String?

    init(_ d: [String: Any]) {
        id = LWriterJSON.int(d["id"])
        status = LWriterJSON.str(d["status"]) ?? "none"
        phase = LWriterJSON.str(d["phase"]) ?? ""
        phaseDetail = LWriterJSON.text(d["phase_detail"])
        profile = LWriterJSON.text(d["profile"])
        assignmentType = LWriterJSON.text(d["assignment_type"])
        finalText = LWriterJSON.text(d["final_text"]) ?? LWriterJSON.text(d["humanized_text"]) ?? LWriterJSON.text(d["generated_text"]) ?? ""
        error = LWriterJSON.text(d["error"])
        captchaNeeded = LWriterJSON.bool(d["captcha_needed"])
        captchaDetector = LWriterJSON.text(d["captcha_detector"])
        citationsEnabled = LWriterJSON.bool(d["citations_enabled"])
        detection = LWriterDetector.list(d["detection_results_json"])
        quality = LWriterJSON.dict(d["quality_check_json"]).map(LWriterQuality.init)
        requirements = LWriterJSON.dict(d["requirements_json"]).map(LWriterRequirements.init)
        questions = (LWriterJSON.list(d["user_input_questions_json"]) ?? []).compactMap { q -> String? in
            if let s = q as? String { return s }
            return LWriterJSON.str((q as? [String: Any])?["question"])
        }
        replies = LWriterJSON.list(d["reply_texts_json"]).map { arr in arr.compactMap { ($0 as? [String: Any]).map(LWriterReply.init) } }
        notes = LWriterJSON.strings(d["pipeline_notes"])
        if let c = LWriterJSON.dict(d["context_analysis"]) {
            context = LWriterContext(c, peerStyle: LWriterJSON.dict(d["peer_style_json"]))
        } else {
            context = nil
        }
        updatedAt = LWriterJSON.text(d["updated_at"])
    }
}

/// The latest humanizer_jobs row (GET /api/humanizer/status -> {job}).
struct LWriterHumanJob: Equatable {
    var id: Int
    var status: String
    var phase: String
    var phaseDetail: String?
    var profile: String
    var inputText: String
    var finalText: String
    var detection: [LWriterDetector]?
    var notes: [String]
    var error: String?
    var captchaNeeded: Bool
    var captchaDetector: String?

    init(_ d: [String: Any]) {
        id = LWriterJSON.int(d["id"]) ?? 0
        status = LWriterJSON.str(d["status"]) ?? ""
        phase = LWriterJSON.text(d["phase"]) ?? "stealthwriter"
        phaseDetail = LWriterJSON.text(d["phase_detail"])
        profile = LWriterJSON.text(d["profile"]) ?? "casual"
        inputText = LWriterJSON.str(d["input_text"]) ?? ""
        finalText = LWriterJSON.text(d["final_text"]) ?? LWriterJSON.text(d["sw_humanized_text"]) ?? ""
        detection = LWriterDetector.list(d["detection_results_json"])
        notes = LWriterJSON.strings(d["pipeline_notes"])
        error = LWriterJSON.text(d["error"])
        captchaNeeded = LWriterJSON.bool(d["captcha_needed"])
        captchaDetector = LWriterJSON.text(d["captcha_detector"])
    }

    /// What the web app shows the moment you press Humanize / Regenerate, before the server answers.
    static func pending(input: String, profile: String) -> LWriterHumanJob {
        var j = LWriterHumanJob([:])
        j.id = -1; j.status = "processing"; j.phase = "stealthwriter"; j.phaseDetail = "Starting StealthWriter"
        j.inputText = input; j.profile = profile
        return j
    }
}

struct LWriterOption: Identifiable, Equatable {
    let key: String
    let label: String
    let desc: String
    var id: String { key }

    static let profiles: [LWriterOption] = [
        LWriterOption(key: "casual", label: "Casual", desc: "Relaxed college student tone"),
        LWriterOption(key: "formal", label: "Formal", desc: "College-level academic writing"),
        LWriterOption(key: "sttp", label: "STTP", desc: "Straight to the point"),
    ]
    static let formats: [LWriterOption] = [
        LWriterOption(key: "none", label: "None", desc: "No formatting applied"),
        LWriterOption(key: "mla", label: "MLA", desc: "MLA 9th Edition (Times New Roman, double-spaced, Works Cited)"),
        LWriterOption(key: "apa", label: "APA", desc: "APA 7th Edition (Times New Roman, double-spaced, References)"),
    ]
    static func profileLabel(_ key: String?) -> String {
        profiles.first { $0.key == key }?.label ?? (key ?? "")
    }
}

/// Per-assignment choices the web app keeps in localStorage (ai-type-<id>, ai-paras-<id>).
enum LWriterMemory {
    static func type(_ aid: Int) -> String? { UserDefaults.standard.string(forKey: "learn.ai-type-\(aid)") }
    static func setType(_ aid: Int, _ t: String) { UserDefaults.standard.set(t, forKey: "learn.ai-type-\(aid)") }
    static func paragraphs(_ aid: Int) -> Int {
        let v = UserDefaults.standard.integer(forKey: "learn.ai-paras-\(aid)")
        return v > 0 ? v : 2
    }
    static func setParagraphs(_ aid: Int, _ n: Int) { UserDefaults.standard.set(n, forKey: "learn.ai-paras-\(aid)") }
}

// MARK: - Store calls

extension LearnStore {
    private func wPath(_ aid: Int, _ tail: String) -> String { "api/assignments/\(aid)/ai-discuss/\(tail)" }

    /// GET as a loose JSON object, with the same one retry `fetch` uses for a busy server.
    func writerGet(_ path: String, timeout: TimeInterval = 30) async throws -> [String: Any] {
        do { return LWriterJSON.object(try await api.raw("GET", path, timeout: timeout).0) }
        catch let e as APIError {
            switch e {
            case .offline, .server(500, _), .server(502, _), .server(504, _): break
            default: throw e
            }
            try await Task.sleep(nanoseconds: 900_000_000)
            return LWriterJSON.object(try await api.raw("GET", path, timeout: timeout).0)
        }
    }

    @discardableResult
    func writerSend(_ method: String, _ path: String, json: Any? = nil, timeout: TimeInterval = 30) async throws -> [String: Any] {
        LWriterJSON.object(try await api.raw(method, path, json: json, timeout: timeout).0)
    }

    // Type detection (GET ai-type -> {type: discussion|essay|other, confidence})
    func writerAIType(_ aid: Int) async throws -> String? {
        LWriterJSON.text(try await writerGet("api/assignments/\(aid)/ai-type")["type"])
    }

    /// The web app's rule (AssignmentDetail.jsx): saved manual choice, then discussion_topic, then the
    /// server's essay detection (only asked for open online_text_entry work). nil = no AI button.
    func writerEffectiveType(_ a: LAssignment) async -> String? {
        if let m = LWriterMemory.type(a.id) { return m }
        let types = a.submissionTypes
        if types.contains("discussion_topic") { return "discussion" }
        if a.quiz_id != nil || types.contains("external_tool") { return nil }
        let gradedButMissing = a.sub_state == "graded" && a.isMissing && a.submitted_at == nil
        let locked = a.locked_for_user?.value ?? false
        guard types.contains("online_text_entry"), a.sub_state != "graded" || gradedButMissing, !locked else { return nil }
        return (try? await writerAIType(a.id)) == "essay" ? "essay" : nil
    }

    // Start-screen helpers
    func writerRequirements(_ aid: Int) async throws -> [String: Any] { try await writerGet(wPath(aid, "requirements")) }
    func writerFormat(_ aid: Int) async throws -> [String: Any] { try await writerGet(wPath(aid, "format-detect")) }

    func writerUploads(_ aid: Int) async throws -> [LWriterUpload] {
        let o = try await writerGet(wPath(aid, "uploads"))
        return (LWriterJSON.list(o["files"]) ?? []).compactMap { ($0 as? [String: Any]).map(LWriterUpload.init) }
    }

    /// Multipart upload of one reference PDF (field "file").
    func writerUpload(_ aid: Int, data: Data, filename: String) async throws -> LWriterUpload {
        let boundary = "SakuApps-\(UUID().uuidString)"
        var body = Data()
        let safe = filename.replacingOccurrences(of: "\"", with: "_")
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: application/pdf\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        let (out, _) = try await api.body("POST", wPath(aid, "upload"), data: body,
                                          contentType: "multipart/form-data; boundary=\(boundary)", timeout: 180, retry: true)
        let o = LWriterJSON.object(out)
        guard LWriterJSON.bool(o["ok"]) else {
            throw APIError.server(status: 500, message: LWriterJSON.text(o["error"]) ?? "Upload failed")
        }
        return LWriterUpload(o)
    }

    func writerDeleteUpload(_ aid: Int, _ fid: Int) async throws { try await writerSend("DELETE", wPath(aid, "uploads/\(fid)")) }

    // Pipeline
    func writerStatus(_ aid: Int) async throws -> LWriterStatus? {
        let o = try await writerGet(wPath(aid, "status"))
        let s = LWriterJSON.str(o["status"]) ?? "none"
        return s == "none" ? nil : LWriterStatus(o)
    }

    func writerLogs(_ aid: Int) async throws -> [LWriterLog] {
        let o = try await writerGet(wPath(aid, "logs"), timeout: 20)
        return (LWriterJSON.list(o["logs"]) ?? []).compactMap { ($0 as? [String: Any]).map(LWriterLog.init) }
    }

    func writerStart(_ aid: Int, profile: String, type: String, paragraphs: Int, format: String) async throws {
        try await writerSend("POST", wPath(aid, "start"), json: ["profile": profile, "assignment_type": type,
                                                                 "paragraph_count": paragraphs, "citation_format": format] as [String: Any])
    }
    func writerInput(_ aid: Int, answers: [String: String]) async throws {
        try await writerSend("POST", wPath(aid, "input"), json: ["answers": answers])
    }
    func writerEdit(_ aid: Int, text: String) async throws {
        try await writerSend("POST", wPath(aid, "edit"), json: ["text": text])
    }
    func writerRevise(_ aid: Int, suggestion: String) async throws {
        try await writerSend("POST", wPath(aid, "revise"), json: ["suggestion": suggestion])
    }
    func writerRegenerate(_ aid: Int) async throws { try await writerSend("POST", wPath(aid, "regenerate"), json: [String: Any]()) }
    func writerReplies(_ aid: Int) async throws { try await writerSend("POST", wPath(aid, "replies"), json: [String: Any]()) }
    func writerCitations(_ aid: Int, enabled: Bool) async throws {
        try await writerSend("POST", wPath(aid, "citations"), json: ["enabled": enabled])
    }
    func writerReset(_ aid: Int) async throws { try await writerSend("DELETE", wPath(aid, "reset")) }

    /// Posts the discussion entry, or submits the essay as online_text_entry (Canvas write).
    func writerPost(_ aid: Int) async throws { try await writerSend("POST", wPath(aid, "post"), json: [String: Any](), timeout: 120) }

    /// Renders the essay PDF on the server and submits it as online_upload (Canvas write).
    func writerUploadPDF(_ aid: Int, text: String) async throws {
        let o = try await writerSend("POST", wPath(aid, "upload-pdf"), json: ["text": text], timeout: 180)
        guard LWriterJSON.bool(o["ok"]) else {
            throw APIError.server(status: 500, message: LWriterJSON.text(o["error"]) ?? "PDF upload failed")
        }
    }

    /// Renders the essay PDF on the server; returns a temporary file for the share sheet.
    func writerPDF(_ aid: Int, text: String) async throws -> URL {
        let (data, http) = try await api.raw("POST", wPath(aid, "pdf"), json: ["text": text], timeout: 120)
        var name = "Essay.pdf"
        if let cd = http.value(forHTTPHeaderField: "Content-Disposition"), let r = cd.range(of: "filename=\"") {
            let rest = cd[r.upperBound...]
            if let end = rest.firstIndex(of: "\""), rest.startIndex < end { name = String(rest[..<end]) }
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-"))
        try data.write(to: dest)
        return dest
    }

    /// The CAPTCHA browser's screen (noVNC behind the same Caddy site), exactly what the web app iframes.
    var writerCaptchaURL: URL { api.url("novnc/vnc.html?autoconnect=true&resize=scale&reconnect=true&reconnect_delay=2000") }

    // Humanizer
    func humanizerStatus() async throws -> LWriterHumanJob? {
        let o = try await writerGet("api/humanizer/status")
        guard let j = LWriterJSON.dict(o["job"]) else { return nil }
        let job = LWriterHumanJob(j)
        return job.status == "cancelled" ? nil : job
    }
    func humanizerLogs() async throws -> [LWriterLog] {
        let o = try await writerGet("api/humanizer/logs", timeout: 20)
        return (LWriterJSON.list(o["logs"]) ?? []).compactMap { ($0 as? [String: Any]).map(LWriterLog.init) }
    }
    func humanizerStart(text: String, profile: String) async throws {
        try await writerSend("POST", "api/humanizer/start", json: ["text": text, "profile": profile])
    }
    func humanizerEdit(text: String, jobId: Int?) async throws {
        var body: [String: Any] = ["text": text]
        if let jobId, jobId > 0 { body["job_id"] = jobId }
        try await writerSend("POST", "api/humanizer/edit", json: body)
    }
    func humanizerRegenerate() async throws { try await writerSend("POST", "api/humanizer/regenerate", json: [String: Any]()) }
    func humanizerReset() async throws { try await writerSend("DELETE", "api/humanizer/reset") }
}

// MARK: - Shared UI

/// Sliding segmented choice (Profile / Format), like the web app's ai-profile-toggle.
struct LWriterSegmented: View {
    let options: [LWriterOption]
    @Binding var selection: String
    @Namespace private var ns
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(spacing: Space.s) {
            HStack(spacing: 0) {
                ForEach(options) { o in
                    Button {
                        withAnimation(Motion.standard) { selection = o.key }
                    } label: {
                        Text(o.label)
                            .font(Type_.callout.weight(.semibold))
                            .foregroundStyle(selection == o.key ? Palette.bg : Palette.text2)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background {
                                if selection == o.key {
                                    RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                                        .fill(accent)
                                        .matchedGeometryEffect(id: "seg", in: ns)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == o.key ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            if let d = options.first(where: { $0.key == selection })?.desc {
                Text(d).font(Type_.caption).foregroundStyle(Palette.text3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .contentTransition(.opacity)
            }
        }
    }
}

/// A button that turns into a progress bar while its request runs (the web app's ActionButton).
struct LWriterActionButton: View {
    let title: String
    var busyText: String? = nil
    let busy: Bool
    var primary = true
    var enabled = true
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @State private var stepText = "Initializing..."
    @Environment(\.appAccent) private var accent

    var body: some View {
        ZStack {
            if busy {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(accent.opacity(0.10))
                        RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(accent.opacity(0.22))
                            .frame(width: max(0, g.size.width * progress))
                    }
                }
                .frame(height: 50)
                .overlay {
                    HStack(spacing: Space.s) {
                        ProgressView().controlSize(.small).tint(accent)
                        Text(busyText ?? stepText).font(Type_.callout.weight(.semibold)).foregroundStyle(accent)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(accent.opacity(0.3), lineWidth: 1))
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            } else if primary {
                Button(action: action) { Text(title) }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!enabled)
                    .transition(.opacity)
            } else {
                Button(action: action) { Text(title) }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(!enabled)
                    .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: busy)
        .task(id: busy) {
            guard busy else { progress = 0; stepText = "Initializing..."; return }
            progress = 0
            try? await Task.sleep(nanoseconds: 40_000_000)
            withAnimation(.easeOut(duration: 9)) { progress = 0.92 }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if Task.isCancelled { return }
            stepText = "Setting up pipeline..."
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if Task.isCancelled { return }
            stepText = "Almost ready..."
        }
    }
}

/// One step of a pipeline progress list.
struct LWriterPhaseRow: Identifiable {
    let id: String
    let number: Int
    let label: String
    let done: Bool
    let current: Bool
    let detail: String?
}

struct LWriterPhaseList: View {
    let rows: [LWriterPhaseRow]
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { r in
                HStack(spacing: Space.m) {
                    ZStack {
                        Circle().fill(r.done ? Palette.ok : (r.current ? accent : Palette.surface3))
                        if r.done {
                            Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.bg)
                        } else {
                            Text("\(r.number)").font(.system(size: 12, weight: .bold).monospacedDigit())
                                .foregroundStyle(r.current ? Palette.bg : Palette.text3)
                        }
                    }
                    .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.label).font(r.current ? Type_.callout.weight(.semibold) : Type_.callout)
                            .foregroundStyle(r.current ? Palette.text : Palette.text2)
                        if r.current, let d = r.detail {
                            Text(d).font(Type_.caption).foregroundStyle(Palette.text3)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                    }
                    Spacer(minLength: 0)
                    if r.current { ProgressView().controlSize(.small).tint(accent) }
                }
                .padding(.vertical, 10)
                .opacity(!r.done && !r.current ? 0.35 : 1)
                .animation(Motion.standard, value: r.current)
                .animation(Motion.standard, value: r.done)
            }
        }
    }
}

/// Monospaced live log, newest at the bottom, follows new lines.
struct LWriterLogPanel: View {
    let title: String
    let logs: [LWriterLog]
    let live: Bool
    let time: (String) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(live ? Palette.ok : Palette.text3).frame(width: 6, height: 6)
                SectionLabel(text: title)
            }
            .padding(.horizontal, Space.m).padding(.vertical, Space.s)
            Divider().overlay(Palette.line)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if logs.isEmpty {
                            Text("No logs yet").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text3)
                                .frame(maxWidth: .infinity).padding(Space.m)
                        }
                        ForEach(logs.indices, id: \.self) { i in
                            let l = logs[i]
                            (Text(time(l.time)).foregroundStyle(Palette.text3) + Text("  ") + Text(l.message)
                                .foregroundStyle(LWriterLogPanel.tint(l.level)))
                                .font(.system(size: 11, design: .monospaced))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .id(i)
                        }
                    }
                    .padding(.horizontal, Space.m).padding(.vertical, 6)
                }
                .frame(maxHeight: 220)
                .onAppear { if !logs.isEmpty { proxy.scrollTo(logs.count - 1, anchor: .bottom) } }
                .onChange(of: logs.count) { _, n in
                    guard n > 0 else { return }
                    withAnimation(Motion.quick) { proxy.scrollTo(n - 1, anchor: .bottom) }
                }
            }
        }
        .background(Palette.bg, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    static func tint(_ level: String) -> Color {
        if level == "error" { return Palette.bad }
        if level == "warn" || level == "warning" { return Palette.warn }
        return Palette.text2
    }

    /// "2026-12-10T14:03:22.123" -> "14:03:22" (the discussion modal's format).
    static func clock(_ t: String) -> String {
        guard let r = t.range(of: "T") else { return "" }
        return String(t[r.upperBound...].prefix(8))
    }
    /// Local time like the Humanizer page (toLocaleTimeString).
    static func localTime(_ t: String) -> String {
        guard let d = LTime.parse(t) else { return clock(t) }
        let f = DateFormatter()
        f.dateFormat = "h:mm:ss a"
        return f.string(from: d)
    }
}

/// "AI Detection" card. `infoRows` adds the Humanizer's extra "info" status.
struct LWriterDetectionCard: View {
    let results: [LWriterDetector]
    var infoRows = false
    @State private var open: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "AI Detection").padding(.horizontal, Space.l).padding(.vertical, Space.m)
            ForEach(results.indices, id: \.self) { i in
                let r = results[i]
                VStack(alignment: .leading, spacing: 6) {
                    Divider().overlay(Palette.line)
                    HStack {
                        Text(r.detector).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        Spacer()
                        Text(verdict(r)).font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(color(r))
                        if let why = help(r) {
                            Button {
                                withAnimation(Motion.quick) { open = open == i ? nil : i }
                            } label: {
                                Image(systemName: "questionmark").font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Palette.text3)
                                    .frame(width: 20, height: 20)
                                    .background(Palette.surface3, in: Circle())
                                    .frame(width: 32, height: 32)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Why: \(why)")
                        }
                    }
                    .padding(.horizontal, Space.l)
                    if open == i, let why = help(r) {
                        Text(why).font(Type_.caption).foregroundStyle(Palette.text3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, Space.l)
                            .transition(.opacity)
                    }
                }
                .padding(.bottom, Space.s)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func pct(_ r: LWriterDetector) -> String { r.score.map { LWriterJSON.num($0) } ?? "null" }

    private func verdict(_ r: LWriterDetector) -> String {
        if r.status == "skipped" { return "Skipped" }
        if infoRows && r.status == "info" { return r.score != nil ? "\(pct(r))%" : (r.note ?? "N/A") }
        return r.passed ? "\(pct(r))% Pass" : "\(pct(r))% Fail"
    }
    private func color(_ r: LWriterDetector) -> Color {
        if r.status == "skipped" || (infoRows && r.status == "info") { return Palette.text3 }
        return r.passed ? Palette.ok : Palette.bad
    }
    private func help(_ r: LWriterDetector) -> String? {
        if r.status == "skipped" { return infoRows ? (r.error ?? r.note) : r.error }
        if infoRows && r.status == "info" { return r.error ?? r.note }
        return nil
    }
}

/// "CAPTCHA Required": the detector browser's screen over noVNC, solved by hand; the pipeline resumes itself.
struct LWriterCaptchaCard: View {
    let url: URL
    let detector: String?

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(Palette.warn).frame(width: 3)
            VStack(alignment: .leading, spacing: Space.s) {
                Label("CAPTCHA Required — \(detector ?? "Detector")", systemImage: "exclamationmark.circle")
                    .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.warn)
                Text("Solve the CAPTCHA below to continue detection. The pipeline will resume automatically.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    if Demo.isOn {
                        ZStack {
                            Color.black
                            VStack(spacing: Space.s) {
                                Image(systemName: "display").font(.system(size: 28)).foregroundStyle(Palette.text3)
                                Text("Remote browser").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                        }
                    } else {
                        LWriterVNC(url: url)
                    }
                }
                .frame(height: 400)
                .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            }
            .padding(Space.l)
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// noVNC needs JavaScript and a WebSocket (/websockify on the same site); load once, never reload on redraw.
struct LWriterVNC: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.isOpaque = false
        v.backgroundColor = .black
        v.scrollView.backgroundColor = .black
        v.scrollView.isScrollEnabled = false
        v.scrollView.bounces = false
        // noVNC sits behind the SakuLearn login (Caddy forward-auth), so hand the web view the app's session cookie first.
        let store = cfg.websiteDataStore.httpCookieStore
        let cookies = HTTPCookieStorage.shared.cookies(for: url) ?? []
        let group = DispatchGroup()
        for c in cookies {
            group.enter()
            store.setCookie(c) { group.leave() }
        }
        let target = url
        group.notify(queue: .main) { v.load(URLRequest(url: target)) }
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
    static func dismantleUIView(_ v: WKWebView, coordinator: ()) { v.stopLoading() }
}

/// Multi-line input with a placeholder, fixed height (scrolls inside), app styling.
struct LWriterEditor: View {
    @Binding var text: String
    var placeholder = ""
    var height: CGFloat = 200
    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder).font(Type_.body).foregroundStyle(Palette.text3)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(Type_.body)
                .foregroundStyle(Palette.text)
                .scrollContentBackground(.hidden)
                .tint(Palette.info)
        }
        .padding(Space.s)
        .frame(height: height)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

struct LWriterShareItem: Identifiable { let url: URL; var id: String { url.absoluteString } }

struct LWriterShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

/// Small grey "Show / Hide pipeline logs" text button.
struct LWriterLogToggle: View {
    @Binding var shown: Bool
    var body: some View {
        Button {
            withAnimation(Motion.standard) { shown.toggle() }
        } label: {
            Label(shown ? "Hide pipeline logs" : "Show pipeline logs", systemImage: "terminal")
                .font(Type_.caption.weight(.medium))
                .foregroundStyle(Palette.text3)
                .padding(.vertical, Space.s)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
