import SwiftUI

// MARK: - Result cards (ready view)

/// "Quality Check": three rings (word count vs. minimum, overall quality, readability).
struct LWriterQualityCard: View {
    let quality: LWriterQuality
    let minWords: Int
    let animated: Bool

    private static let scoreMap: [String: Double] = ["excellent": 100, "good": 80, "fair": 55, "poor": 25]
    private static func color(_ v: Double) -> Color { v >= 80 ? Palette.ok : (v >= 55 ? Palette.warn : Palette.bad) }
    private static func cap(_ s: String?) -> String {
        guard let s, let f = s.first else { return "?" }
        return f.uppercased() + s.dropFirst()
    }

    var body: some View {
        let minW = minWords > 0 ? minWords : 150
        let wc = quality.wordCount ?? 0
        let wordScore = min(100, (Double(wc) / Double(minW) * 100).rounded())
        let q = Self.scoreMap[quality.overall ?? ""] ?? 0
        let r = Self.scoreMap[quality.readability ?? ""] ?? 0
        return Card {
            SectionLabel(text: "Quality Check")
            HStack(spacing: Space.s) {
                ring(wordScore, wc > 0 ? "\(wc)" : "?", "Words")
                ring(q, Self.cap(quality.overall), "Quality")
                ring(r, Self.cap(quality.readability), "Readability")
            }
            if !quality.missed.isEmpty {
                Text("Missed: \(quality.missed.joined(separator: ", "))")
                    .font(Type_.caption).foregroundStyle(Palette.bad)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
            }
        }
    }

    private func ring(_ value: Double, _ display: String, _ label: String) -> some View {
        let c = Self.color(value)
        return VStack(spacing: 4) {
            ZStack {
                Circle().stroke(Palette.surface3, lineWidth: 5)
                Circle()
                    .trim(from: 0, to: animated ? CGFloat(value / 100) : 0)
                    .stroke(c, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(display)
                    .font(.system(size: display.count > 6 ? 12 : (display.count > 4 ? 13 : 17), weight: .bold).monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
            }
            .frame(width: 76, height: 76)
            Text(label).font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text3)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(display)")
    }
}

struct LWriterRequirementsCard: View {
    let req: LWriterRequirements
    var body: some View {
        Card {
            SectionLabel(text: "Requirements")
            if !req.questions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(req.questions.indices, id: \.self) { i in
                        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.ok)
                            Text(req.questions[i]).font(Type_.callout).foregroundStyle(Palette.text2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if let lo = req.wordMin, lo > 0 {
                Text("Word count: \(lo)-\(req.wordMax.map { String($0) } ?? "no max")")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
    }
}

struct LWriterNotesCard: View {
    let title: String
    let notes: [String]
    var bullets = true
    var body: some View {
        Card {
            SectionLabel(text: title)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(notes.indices, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        if bullets { Circle().fill(Palette.text3).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 } }
                        Text(notes[i]).font(Type_.caption).foregroundStyle(Palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

struct LWriterRepliesSection: View {
    let replies: [LWriterReply]
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Replies to Classmates").padding(.horizontal, Space.xs).padding(.top, Space.s)
            ForEach(replies.indices, id: \.self) { i in
                let r = replies[i]
                Card {
                    (Text("Reply to ").foregroundStyle(Palette.text3) + Text(r.author).foregroundStyle(Palette.text).bold())
                        .font(Type_.caption)
                    Text("\u{201C}\(String(r.original.prefix(150)))...\u{201D}")
                        .font(Type_.caption.italic()).foregroundStyle(Palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Space.s)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    Text(r.reply).font(Type_.callout).foregroundStyle(Palette.text2)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// "Context Analysis": what the pipeline read from the course (modules, items, uploads, textbooks).
struct LWriterContextCard: View {
    let ctx: LWriterContext
    @State private var expanded: Int?

    private static let typeLabel: [String: String] = ["Page": "Page", "File": "File", "Assignment": "Assignment", "Quiz": "Quiz",
                                                      "Discussion": "Discussion", "ExternalUrl": "Link", "SubHeader": "Header"]
    private static func k(_ n: Int) -> String { n > 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionLabel(text: "Context Analysis").padding(.horizontal, Space.l).padding(.vertical, Space.m)
            Divider().overlay(Palette.line)
            stats
            if !ctx.files.isEmpty { Divider().overlay(Palette.line); files }
            if !ctx.books.isEmpty { Divider().overlay(Palette.line); books }
            if let v = ctx.verification { Divider().overlay(Palette.line); verification(v) }
            ForEach(ctx.modules.indices, id: \.self) { mi in
                Divider().overlay(Palette.line)
                module(mi)
            }
            if ctx.truncated {
                Divider().overlay(Palette.line)
                Text("Context was truncated due to size limit").font(Type_.caption).foregroundStyle(Palette.warn)
                    .frame(maxWidth: .infinity).padding(Space.s)
            }
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var stats: some View {
        let read = ctx.modules.reduce(0) { $0 + $1.itemsRead }
        let total = ctx.modules.reduce(0) { $0 + $1.totalItems }
        var cells: [(String, String)] = [("\(ctx.modules.count)", "Modules"), ("\(read)/\(total)", "Items Read"), (Self.k(ctx.totalChars), "Characters")]
        if ctx.peerPosts > 0 { cells.append(("\(ctx.peerPosts)", "Peer Posts")) }
        return HStack(spacing: 0) {
            ForEach(cells.indices, id: \.self) { i in
                VStack(spacing: 2) {
                    Text(cells[i].0).font(.system(size: 16, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text)
                    Text(cells[i].1).font(.system(size: 10)).foregroundStyle(Palette.text3)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                if i < cells.count - 1 { Rectangle().fill(Palette.line).frame(width: 1) }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Uploaded Files").font(Type_.micro).foregroundStyle(Palette.text3)
            ForEach(ctx.files.indices, id: \.self) { i in
                let f = ctx.files[i]
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.ok)
                    Text(f.filename).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: Space.s)
                    Text(fileMeta(f)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.text3)
                }
            }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
    }

    private func fileMeta(_ f: LWriterContext.File) -> String {
        var parts: [String] = []
        if f.pages > 0 { parts.append("\(f.pages)pg") }
        if f.chars > 0 { parts.append(String(format: "%.1fk chars", Double(f.chars) / 1000)) }
        return parts.joined(separator: " · ")
    }

    private var books: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Textbooks").font(Type_.micro).foregroundStyle(Palette.text3)
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    ForEach(ctx.books.indices, id: \.self) { i in
                        let b = ctx.books[i]
                        HStack(spacing: 6) {
                            if let c = b.cover, let u = URL(string: c) {
                                CachedAsyncImage(url: u) { img in img.resizable().scaledToFill() } placeholder: { Palette.surface3 }
                                    .frame(width: 20, height: 26)
                                    .clipShape(RoundedRectangle(cornerRadius: 2))
                            }
                            Text(b.title).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1).frame(maxWidth: 140, alignment: .leading)
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.s)
    }

    private func verification(_ v: LWriterContext.Verification) -> some View {
        let tint = v.verified ? Palette.ok : Palette.warn
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: v.verified ? "checkmark" : "exclamationmark.triangle").font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(v.message).font(Type_.caption.weight(.medium)).foregroundStyle(tint)
                if !v.missing.isEmpty {
                    Text("(\(v.missing.joined(separator: ", ")))").font(.system(size: 11)).foregroundStyle(Palette.text3)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Space.l).padding(.vertical, 6)
    }

    private func module(_ mi: Int) -> some View {
        let m = ctx.modules[mi]
        let isOpen = expanded == mi
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(Motion.standard) { expanded = isOpen ? nil : mi }
            } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.text3)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    Text(m.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer(minLength: Space.s)
                    Text("\(m.itemsRead)/\(m.totalItems)").font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(m.itemsRead == m.totalItems ? Palette.ok : Palette.text3)
                    if m.totalChars > 0 {
                        Text(Self.k(m.totalChars)).font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                }
                .padding(.horizontal, Space.l).frame(minHeight: 40)
                .background(isOpen ? Palette.surface2 : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    if m.items.isEmpty {
                        Text("No items in this module").font(Type_.caption.italic()).foregroundStyle(Palette.text3)
                            .padding(.leading, 36).padding(.vertical, Space.s)
                    }
                    ForEach(m.items.indices, id: \.self) { ii in itemRow(m.items[ii]) }
                }
                .background(Palette.bg.opacity(0.5))
                .transition(.opacity)
            }
        }
    }

    private func itemRow(_ it: LWriterContext.Item) -> some View {
        let symbol: String
        let tint: Color
        switch it.status {
        case "read": symbol = "checkmark"; tint = Palette.ok
        case "placeholder": symbol = "circle"; tint = Palette.text3
        case "failed": symbol = "xmark"; tint = Palette.bad
        default: symbol = "minus"; tint = Palette.text3
        }
        let right: String
        switch it.status {
        case "read": right = it.chars > 0 ? Self.k(it.chars) : ""
        case "placeholder": right = it.detail ?? "N/A"
        case "failed": right = it.detail ?? "Error"
        default: right = ""
        }
        return HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(tint).frame(width: 14)
            Text(it.title).font(Type_.caption).foregroundStyle(it.status == "read" ? Palette.text2 : Palette.text3).lineLimit(1)
            Text(Self.typeLabel[it.type] ?? it.type).font(.system(size: 10)).foregroundStyle(Palette.text3.opacity(0.7))
            Spacer(minLength: Space.s)
            Text(right).font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.text3).lineLimit(1)
            if it.truncated {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(Palette.warn)
                    .accessibilityLabel("Content was truncated due to size limit")
            }
        }
        .padding(.leading, 36).padding(.trailing, Space.l).padding(.vertical, 6)
    }
}

// MARK: - Demo

/// Invented data for the Writer and Humanizer endpoints (demo mode only). Assignment fixtures from LearnDemo:
/// 9106 discussion (ready, with replies), 9101 essay (ready), 9104 essay (no run yet: start screen),
/// 9108 (processing, CAPTCHA), 9107 (needs input), 9105 (error).
enum LearnDemoWriter {
    static func handle(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)? {
        let humanPrefix = "/api/humanizer/"
        if path.hasPrefix(humanPrefix) { return human(method, String(path.dropFirst(humanPrefix.count))) }
        let parts = path.split(separator: "/").map(String.init)      // ["api", "assignments", id, ...]
        guard parts.count >= 4, parts[0] == "api", parts[1] == "assignments", let aid = Int(parts[2]) else { return nil }
        if parts.count == 4, parts[3] == "ai-type", method == "GET" { return (200, aiType(aid)) }
        guard parts[3] == "ai-discuss", parts.count >= 5 else { return nil }
        let ok: [String: Any] = ["ok": true]
        switch (method, parts[4]) {
        case ("GET", "status"): return (200, status(aid))
        case ("GET", "logs"): return (200, ["logs": logs(), "automation_id": 41] as [String: Any])
        case ("GET", "requirements"): return (200, requirements(aid))
        case ("GET", "format-detect"): return (200, formatDetect(aid))
        case ("GET", "uploads"):
            let files: [Any] = aid == 9101 ? [upload()] : []
            return (200, ["files": files] as [String: Any])
        case ("DELETE", "uploads"): return (200, ok)
        case ("POST", "upload"):
            return (200, ["ok": true, "file_id": 8, "filename": "Field notes.pdf", "pages": 4, "chars": 9120, "title": "Field notes"] as [String: Any])
        case ("POST", "pdf"): return (200, pdf())
        case ("POST", "upload-pdf"): return (200, ["ok": true, "submission": ["id": 1] as [String: Any]] as [String: Any])
        case ("POST", "post"): return (200, ["ok": true, "entry": ["id": 1] as [String: Any]] as [String: Any])
        case ("POST", "citations"): return (200, ["ok": true, "citations_enabled": true] as [String: Any])
        case ("DELETE", "reset"): return (200, ["ok": true, "deleted": 1] as [String: Any])
        case ("POST", _): return (200, ok)      // start, input, edit, revise, regenerate, replies
        default: return (404, ["error": "not found"])
        }
    }

    private static func at(_ hours: Double) -> String {
        ISO8601DateFormatter().string(from: Demo.fixedNow.addingTimeInterval(hours * 3600))
    }

    private static func aiType(_ aid: Int) -> [String: Any] {
        switch aid {
        case 9106: return ["type": "discussion", "confidence": 100]
        case 9101, 9104: return ["type": "essay", "confidence": 85]
        default: return ["type": "other", "confidence": 100]
        }
    }

    private static func requirements(_ aid: Int) -> [String: Any] {
        let null = NSNull()
        if aid == 9104 {
            return ["suggestion": "2-3 paragraphs", "recommended_length": "medium", "word_count_min": null,
                    "word_count_max": null, "paragraph_count": 2, "page_count": null]
        }
        return ["suggestion": "250-300 words", "recommended_length": "medium", "word_count_min": 250,
                "word_count_max": 300, "paragraph_count": null, "page_count": null]
    }

    private static func formatDetect(_ aid: Int) -> [String: Any] {
        if aid == 9101 { return ["format": "mla", "confidence": "high", "reason": "Mentions MLA format"] }
        if aid == 9104 { return ["format": "apa", "confidence": "low", "reason": "Mentions references"] }
        return ["format": "none", "confidence": "high", "reason": "No format mentioned"]
    }

    private static func upload() -> [String: Any] {
        ["id": 7, "filename": "Coastal change reading.pdf", "pages": 12, "chars": 31_400, "title": "Coastal change reading", "created_at": at(-6)]
    }

    private static func logs() -> [[String: Any]] {
        let lines: [(Double, String, String)] = [
            (-0.30, "info", "Reading assignment and rubric"),
            (-0.29, "info", "Module context: 2 modules, 7 items, 18.4k characters"),
            (-0.27, "info", "Peer style: sampled 6 classmate posts"),
            (-0.24, "info", "Writing draft (casual, 2 paragraphs)"),
            (-0.20, "info", "StealthWriter: humanized 291 words"),
            (-0.15, "warn", "ZeroGPT: daily limit reached, skipped"),
            (-0.12, "info", "GPTZero 11% AI, Sapling 0% AI: passed"),
            (-0.10, "info", "Quality check: good, readability excellent"),
        ]
        return lines.map { ["time": at($0.0), "level": $0.1, "message": $0.2] as [String: Any] }
    }

    private static func detection() -> [String: Any] {
        let a: [String: Any] = ["detector": "StealthWriter", "status": "ok", "score": 4, "passed": true]
        let b: [String: Any] = ["detector": "GPTZero", "status": "ok", "score": 11, "passed": true]
        let c: [String: Any] = ["detector": "Sapling", "status": "ok", "score": 0, "passed": true]
        let d: [String: Any] = ["detector": "ZeroGPT", "status": "skipped", "score": NSNull(), "passed": false, "error": "Daily limit reached"]
        return ["results": [a, b, c, d], "passed": true]
    }

    private static func context(essay: Bool) -> [String: Any] {
        func item(_ t: String, _ type: String, _ chars: Int, _ st: String, _ detail: String? = nil) -> [String: Any] {
            var d: [String: Any] = ["title": t, "type": type, "chars": chars, "status": st]
            if let detail { d["detail"] = detail }
            return d
        }
        let w14: [[String: Any]] = [item("Before you start", "SubHeader", 0, "empty"), item("Reading: The Art of Noticing", "Page", 6_210, "read"),
                                    item("Lecture video: Showing Change", "ExternalUrl", 0, "placeholder", "video.example.edu"),
                                    item(essay ? "Essay 3: A Place You Know" : "Peer Review: Essay 3", essay ? "Assignment" : "Discussion", 1_480, "read")]
        let w13: [[String: Any]] = [item("Library guide", "Page", 4_920, "read"), item("MLA quick sheet", "File", 0, "placeholder", "Binary file (not extractable)"),
                                    item("Sources checklist", "Page", 0, "failed", "Download failed")]
        let m1: [String: Any] = ["name": "Week 14: Revising for Place", "items": w14, "total_items": 4, "items_read": 2, "total_chars": 7_690]
        let m2: [String: Any] = ["name": "Week 13: Sources", "items": w13, "total_items": 3, "items_read": 1, "total_chars": 4_920]
        let ver: [String: Any] = ["verified": true, "message": "All required readings found", "missing": [] as [Any]]
        let file: [String: Any] = ["filename": "Coastal change reading.pdf", "chars": 31_400, "pages": 12]
        let files: [[String: Any]] = essay ? [file] : []
        let peers: Int = essay ? 0 : 6
        return ["modules": [m1, m2], "total_chars": 18_420, "peer_posts": peers, "uploaded_files": files,
                "textbooks": [["title": "A Field Guide to Writing"] as [String: Any]], "verification": ver, "truncated": false]
    }

    private static let discussionText = """
    The place I keep coming back to is the old pier at the end of my street. In the morning it smells like salt and wet wood, and the gulls are louder than the traffic behind me. When I was a kid the boards were gray and loose, and you could see the water through the gaps if you looked down while you walked.

    Last year the city rebuilt it with smooth composite planks and steel rails. It is safer now, and more people come, but the sound is different. Your footsteps used to knock; now they just tap. Reading about noticing this week made me realize the change I care about is not how it looks but how it sounds.
    """

    private static let essayText = """
    Every town has a place that remembers more than the people who walk through it. For me that place is the bluff trail above the harbor, a strip of packed dirt and ice plant that has been slowly falling into the ocean for as long as anyone in my family can remember.

    The first thing you notice is the wind. It comes straight off the water and carries the smell of kelp and diesel from the boats below. The second thing is the fence, which has been moved inland three times since my grandmother walked here. Each move left a line of old posts behind, leaning toward the cliff like they are curious about the drop.

    The trail is not just eroding; it is being renegotiated. Every winter storm takes a few feet, and every spring the city decides again how close people are allowed to stand. The place I know is the same place, but its edges are a running argument between the land and the people who love it.
    """

    private static func ready(_ aid: Int, essay: Bool) -> [String: Any] {
        let words: Int = essay ? 214 : 118
        let quality: [String: Any] = ["overall_quality": "good", "readability": "excellent", "word_count": words, "questions_missed": [] as [Any]]
        let questions: [String] = essay
            ? ["Describe the place through at least three senses", "Explain how it has changed", "Use two outside sources"]
            : ["Describe a place you know well", "Explain one way it has changed"]
        let lo: Int = essay ? 900 : 100
        let hi: Int = essay ? 1200 : 150
        let req: [String: Any] = ["specific_questions": questions, "word_count_min": lo, "word_count_max": hi]
        let id: Int = essay ? 42 : 41
        let profile: String = essay ? "formal" : "casual"
        let type: String = essay ? "essay" : "discussion"
        let text: String = essay ? essayText : discussionText
        let peers: Int = essay ? 0 : 6
        let r1: [String: Any] = ["author": "Sam Ortiz", "original": "My place is the laundromat on 4th Street. It is always warm and smells like dryer sheets, and the owner has the same radio station on every day.",
                                 "reply": "The radio detail is great. It makes the place feel like it has a heartbeat. Has the station ever changed?"]
        let r2: [String: Any] = ["author": "Priya Shah", "original": "I wrote about my grandmother's kitchen, which was remodeled last summer. The new counters are nicer but it does not feel like hers anymore.",
                                 "reply": "I felt that too with the pier near me. Nicer is not always closer to how you remember it."]
        var d: [String: Any] = [
            "id": id, "assignment_id": aid, "course_id": 501, "status": "ready", "phase": "approval",
            "phase_detail": "Ready for review", "profile": profile, "assignment_type": type,
            "final_text": text, "citations_enabled": 0, "captcha_needed": 0,
            "detection_results_json": detection(), "quality_check_json": quality, "requirements_json": req,
            "context_analysis": context(essay: essay), "created_at": at(-0.3), "updated_at": at(-0.1),
        ]
        d["reply_texts_json"] = essay ? (NSNull() as Any) : ([r1, r2] as Any)
        d["peer_style_json"] = ["posts_sampled": peers] as [String: Any]
        d["pipeline_notes"] = ["GPTZero scored 11% after one rewrite cycle, under the 20% pass line.",
                               "ZeroGPT was skipped (daily limit), so it did not count toward the result."]
        return d
    }

    private static func status(_ aid: Int) -> [String: Any] {
        switch aid {
        case 9106: return ready(aid, essay: false)
        case 9101: return ready(aid, essay: true)
        case 9108:
            return ["id": 43, "assignment_id": aid, "course_id": 502, "status": "processing", "phase": "detecting",
                    "phase_detail": "GPTZero: waiting for CAPTCHA", "profile": "sttp", "assignment_type": "discussion",
                    "captcha_needed": 1, "captcha_detector": "GPTZero", "updated_at": at(-0.01)]
        case 9107:
            let qs: [[String: Any]] = [["question": "Which piece of music from the film stayed with you most, and why?"],
                                       ["question": "Describe a moment where the score changed how you felt about a scene."]]
            return ["id": 44, "assignment_id": aid, "course_id": 504, "status": "needs_input", "phase": "input",
                    "profile": "casual", "assignment_type": "discussion", "user_input_questions_json": qs, "updated_at": at(-0.02)]
        case 9105:
            return ["id": 45, "assignment_id": aid, "course_id": 502, "status": "error", "phase": "generating", "profile": "casual",
                    "error": "Pipeline timed out (no progress for 5+ minutes). Click Try Again.", "updated_at": at(-1)]
        default: return ["status": "none"]
        }
    }

    /// A one-page PDF so the share sheet has something real to show.
    private static func pdf() -> Data {
        let text = "BT /F1 18 Tf 72 720 Td (Essay 3: A Place You Know) Tj ET"
        let objs = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
            "<< /Length \(text.utf8.count) >>\nstream\n\(text)\nendstream",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Times-Roman >>",
        ]
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (i, o) in objs.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(i + 1) 0 obj\n\(o)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objs.count + 1)\n0000000000 65535 f \n"
        for o in offsets { out += String(format: "%010ld 00000 n \n", o) }
        out += "trailer\n<< /Size \(objs.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    // Humanizer
    private static let humanInput = """
    Urban heat islands form when cities replace natural land cover with dense concentrations of pavement, buildings, and other surfaces that absorb and retain heat. This effect increases energy costs, air pollution levels, and heat-related illness and mortality. Mitigation strategies include increasing tree canopy, installing green roofs, and using cool pavement materials.
    """

    private static let humanOutput = """
    Cities get hotter than the land around them because so much of the ground is covered with pavement, roofs, and other surfaces that soak up heat and hold on to it. That extra heat pushes up energy bills, makes the air dirtier, and leads to more people getting sick or dying when it is hot. Planting more trees, adding green roofs, and using cooler paving can all help bring the temperature down.
    """

    private static func human(_ method: String, _ tail: String) -> (Int, Any)? {
        switch (method, tail) {
        case ("GET", "status"):
            if Demo.screen == "learn.humanizer.new" { return (200, ["job": NSNull()]) }
            let a: [String: Any] = ["detector": "StealthWriter", "status": "ok", "score": 6, "passed": true]
            let b: [String: Any] = ["detector": "GPTZero", "status": "ok", "score": 9, "passed": true]
            let c: [String: Any] = ["detector": "Originality", "status": "info", "score": NSNull(), "passed": false, "note": "Shown for reference only"]
            let d: [String: Any] = ["detector": "ZeroGPT", "status": "skipped", "passed": false, "error": "Daily limit reached"]
            let job: [String: Any] = [
                "id": 12, "status": "ready", "phase": "done", "phase_detail": "Complete", "profile": "casual",
                "input_text": humanInput, "sw_humanized_text": humanOutput, "final_text": humanOutput, "detection_cycle": 1,
                "detection_results_json": ["results": [a, b, c, d], "passed": true] as [String: Any],
                "error": NSNull(), "created_at": at(-0.4), "updated_at": at(-0.35),
                "pipeline_notes": ["Passed on the first detection cycle; no targeted rewrite was needed."],
            ]
            return (200, ["job": job])
        case ("GET", "logs"): return (200, ["logs": logs(), "job_id": 12] as [String: Any])
        case ("POST", "start"), ("POST", "regenerate"): return (200, ["ok": true, "job_id": 13] as [String: Any])
        case ("POST", "edit"), ("DELETE", "reset"): return (200, ["ok": true])
        default: return (404, ["error": "not found"])
        }
    }
}
