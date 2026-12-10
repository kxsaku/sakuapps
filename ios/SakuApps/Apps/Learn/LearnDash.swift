import SwiftUI

// SakuLearn dashboard area (port of pages/Dashboard.jsx + CompactAssignmentRow, AssignmentCard,
// GroupCourseFilter, ActivityItem, CourseCardCompact, ProgressRing, CourseLifecycle.FinishedSuggestion).
// Everything here is prefixed LDash. Shared helpers for the Course, Grades, Calendar and TestOut
// screens of this area live in this file too.

// MARK: - Formatting (ports of frontend/src/utils.js, always Pacific time)

enum LDashFmt {
    /// Numbers the way the web app prints them: 90.07, 94.6, 100.
    static func n(_ v: Double?) -> String {
        guard let v else { return "–" }
        if v.rounded() == v, abs(v) < 1e12 { return String(Int(v)) }
        var s = String(format: "%.2f", v)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s
    }
    static func pct(_ v: Double?) -> String { v.map { "\(n($0))%" } ?? "--" }

    private static func f(_ p: String) -> DateFormatter {
        let d = DateFormatter(); d.timeZone = LTime.zone; d.locale = Locale(identifier: "en_US"); d.dateFormat = p; return d
    }
    static let wdShort = f("EEE")
    static let monthDay = f("MMM d")
    static let monthOnly = f("MMM")
    static let monthDayYear = f("MMM d, yyyy")
    static let wdMonthDay = f("EEE, MMM d")
    static let longDay = f("EEEE, MMMM d")
    static let dateTime = f("MMM d h:mm a")

    /// utils.formatDue: "Tonight 11:59 PM", "Tomorrow 9:00 AM", "Fri 11:59 PM", "Yesterday", "3 days ago", "Dec 21".
    static func due(_ s: String?) -> String {
        guard let d = LTime.parse(s) else { return "No due date" }
        let cal = LTime.calendar
        let now = LTime.now
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
        let time = LTime.timeF.string(from: d)
        if days < 0 {
            let a = -days
            if a == 1 { return "Yesterday" }
            if a < 7 { return "\(a) days ago" }
            return monthDay.string(from: d)
        }
        if days == 0 { return (cal.component(.hour, from: d) >= 17 ? "Tonight " : "Today ") + time }
        if days == 1 { return "Tomorrow " + time }
        if days < 7 { return wdShort.string(from: d) + " " + time }
        return monthDay.string(from: d)
    }

    /// utils.dueDateColor
    static func dueColor(_ s: String?) -> Color {
        guard let d = LTime.parse(s) else { return Palette.text3 }
        let h = d.timeIntervalSince(LTime.now) / 3600
        if h < 0 { return Palette.bad }
        if h < 24 { return Palette.warn }
        if h < 72 { return Palette.info }
        return Palette.text2
    }

    static let gradeB = Color(hex: 0x9FD9A6)
    static let gradeD = Color(hex: 0xF0956A)

    /// utils.gradeColor
    static func gradeColor(_ score: Double?) -> Color {
        guard let s = score else { return Palette.text3 }
        if s >= 90 { return Palette.ok }
        if s >= 80 { return gradeB }
        if s >= 70 { return Palette.warn }
        if s >= 60 { return gradeD }
        return Palette.bad
    }

    static func letter(_ pct: Double?) -> String {
        guard let p = pct else { return "--" }
        if p >= 90 { return "A" }
        if p >= 80 { return "B" }
        if p >= 70 { return "C" }
        if p >= 60 { return "D" }
        return "F"
    }

    /// utils.timeAgo: "just now", "5m ago", "3h ago", "2d ago".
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

    static func date(_ s: String?) -> String { LTime.parse(s).map { monthDayYear.string(from: $0) } ?? "" }
    static func dateTimeText(_ s: String?) -> String { LTime.parse(s).map { dateTime.string(from: $0) } ?? "" }

    /// A course colour from the server ("#8b9cff") or the steady per-id colour when Canvas sends none.
    static func color(_ hex: String?, id: Int?) -> Color {
        if var h = hex?.trimmingCharacters(in: .whitespaces), !h.isEmpty {
            if h.hasPrefix("#") { h.removeFirst() }
            if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
            if h.count == 6, let v = UInt32(h, radix: 16) { return Color(hex: v) }
        }
        return LColor.of(id)
    }

    static func intensityColor(_ i: String?) -> Color {
        switch i {
        case "light": return Palette.ok.opacity(0.35)
        case "moderate": return Palette.warn.opacity(0.45)
        case "heavy": return gradeD.opacity(0.6)
        case "extreme": return Palette.bad.opacity(0.7)
        default: return Palette.surface3
        }
    }
    static func intensityLabel(_ i: String?) -> String {
        switch i {
        case "light": return "Light"
        case "moderate": return "Moderate"
        case "heavy": return "Heavy"
        case "extreme": return "Extreme"
        default: return "Free"
        }
    }
}

/// Small JSON-in-AppStorage helpers (the web app keeps the same state in localStorage).
enum LDashJSON {
    static func decode<T: Decodable>(_ s: String, as: T.Type = T.self) -> T? {
        guard let d = s.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }
    static func encode<T: Encodable>(_ v: T) -> String {
        guard let d = try? JSONEncoder().encode(v), let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }
}

/// Decodes a value the server may send as a string or a number.
struct LDashText: Decodable, Hashable {
    let text: String
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let s = try? c.decode(String.self) { text = s }
        else if let v = try? c.decode(Double.self) { text = LDashFmt.n(v) }
        else { text = "" }
    }
}

// MARK: - Models (only what this area needs beyond LearnModels.swift)

struct LDashCourseInfo: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let code: String?
    let status: String?
    let is_service: FlexBool?
    let excluded: FlexBool?
    let looks_finished: FlexBool?
    let color: String?
    let current_score: Double?
    let current_grade: String?
    let final_pct: Double?
    let final_letter: String?
    let term_name: String?

    var isService: Bool { is_service?.value ?? false }
    var isExcluded: Bool { excluded?.value ?? ((status ?? "active") != "active") }
    var looksFinished: Bool { looks_finished?.value ?? false }

    init(id: Int, name: String, code: String?, status: String?, is_service: FlexBool?, excluded: FlexBool?,
         looks_finished: FlexBool?, color: String?, current_score: Double?, current_grade: String?,
         final_pct: Double?, final_letter: String?, term_name: String?) {
        self.id = id; self.name = name; self.code = code; self.status = status; self.is_service = is_service
        self.excluded = excluded; self.looks_finished = looks_finished; self.color = color
        self.current_score = current_score; self.current_grade = current_grade
        self.final_pct = final_pct; self.final_letter = final_letter; self.term_name = term_name
    }

    /// Fallback from the already-loaded dashboard courses (no colour / final grade / looks_finished there).
    init(_ c: LCourse) {
        self.init(id: c.id, name: c.name, code: c.code, status: c.status, is_service: nil, excluded: nil,
                  looks_finished: nil, color: nil, current_score: c.current_score, current_grade: c.current_grade,
                  final_pct: nil, final_letter: nil, term_name: c.term_name)
    }
}

struct LDashCoursesOnly: Decodable { let courses: [LDashCourseInfo] }

struct LDashForecast: Decodable {
    struct Item: Decodable, Hashable, Identifiable {
        let id: Int
        let name: String
        let course_id: Int?
        let course_name: String?
        let course_color: String?
        let points: Double?
        let estimated_hours: Double?
    }
    struct Day: Decodable, Hashable {
        let date: String
        let day_name: String?
        let day_num: Int?
        let intensity: String?
        let total_hours: Double?
        let assignments: [Item]
    }
    struct Week: Decodable, Hashable {
        let week: Int?
        let start_date: String?
        let assignment_count: Int?
        let total_hours: Double?
        let intensity: String?
    }
    struct Peak: Decodable { let date: String?; let count: Int?; let hours: Double? }
    struct Summary: Decodable { let assignments: Int?; let hours: Double?; let intensity: String? }
    let days: [Day]
    let weeks: [Week]?
    let peak_day: Peak?
    let this_week_summary: Summary?
}

/// /api/auto-complete/status and /api/testout-queue/status/:id (same shape; {"status":"none"} when idle).
struct LDashRun: Decodable {
    struct Item: Decodable, Hashable {
        let assignment_id: Int
        let name: String
        let status: String
        let error: String?
        let score: Double?
    }
    let status: String?
    let queue_id: String?
    let automation_id: String?
    let total: Int?
    let completed: Int?
    let failed: Int?
    let skipped: Int?
    let cancelled: FlexBool?
    let done: FlexBool?
    let items: [Item]?

    var isNone: Bool { status == "none" }
    var isDone: Bool { done?.value ?? false }
    var isCancelled: Bool { cancelled?.value ?? false }
    var nTotal: Int { total ?? 0 }
    var nCompleted: Int { completed ?? 0 }
    var nFailed: Int { failed ?? 0 }
    var nSkipped: Int { skipped ?? 0 }
    var rows: [Item] { items ?? [] }
    var fraction: Double { nTotal > 0 ? Double(nCompleted + nFailed) / Double(nTotal) : 0 }
}

struct LDashEligible: Decodable {
    let groups: [String: [LAssignment]]?
    let total: Int?
}

struct LDashStartReply: Decodable {
    let ok: Bool?
    let error: String?
    let automation_id: String?
    let count: Int?
    let queue_id: String?
    let total: Int?
    let first_url: String?
    let first_name: String?
}

// MARK: - Store calls for this area

extension LearnStore {
    fileprivate func ldashDecode<T: Decodable>(_ method: String, _ path: String, json: Any? = nil,
                                               timeout: TimeInterval = 30) async throws -> T {
        try api.decodeJSON(try await api.raw(method, path, json: json, timeout: timeout).0)
    }

    // Dashboard
    func ldashCourseInfo() async throws -> [LDashCourseInfo] {
        let d: LDashCoursesOnly = try await fetchKept(LearnStore.dashboardPath, timeout: 45)
        return d.courses
    }
    func ldashForecast() async throws -> LDashForecast { try await fetchKept("api/forecast") }

    /// "Can't actually submit this": local override that moves the item to Locked (POST) or back (DELETE).
    func ldashSetLocked(_ id: Int, _ locked: Bool) async {
        do {
            try await api.raw(locked ? "POST" : "DELETE", "api/assignments/\(id)/lock")
            await refresh(force: true)
        } catch { report(error) }
    }

    /// FinishedSuggestion "Mark completed" (CourseLifecycle.useCourseStatus.setStatus).
    func ldashSetCourseStatus(_ id: Int, _ status: String) async -> Bool {
        do {
            try await api.raw("POST", "api/courses/\(id)/status", json: ["status": status])
            let msg: String
            switch status {
            case "active": msg = "Course is active again. Syncing it now."
            case "completed": msg = "Course marked completed. Taking a final grade refresh."
            default: msg = "Course hidden."
            }
            toaster.show(msg, tone: .ok)
            await refresh(force: true)
            return true
        } catch {
            toaster.show(error is CancellationError ? "Could not change the course status" : LFmt.clean(error), tone: .bad, seconds: 6)
            return false
        }
    }

    // Reading auto-complete (TestOut readings, headless browser on the server)
    func ldashReadingsEligible() async throws -> [String: [LAssignment]] {
        let e: LDashEligible = try await fetch("api/auto-complete/eligible")
        return e.groups ?? [:]
    }
    func ldashReadingsStart(_ ids: [Int]) async throws -> LDashStartReply {
        try await ldashDecode("POST", "api/auto-complete/start", json: ["assignment_ids": ids])
    }
    func ldashReadingsStatus() async throws -> LDashRun { try await fetch("api/auto-complete/status") }
    func ldashReadingsCancel() async { _ = try? await api.raw("POST", "api/auto-complete/cancel") }

    // TestOut quiz queue (the TestOot browser extension takes each quiz)
    func ldashQuizzesEligible() async throws -> [String: [LAssignment]] {
        let e: LDashEligible = try await fetch("api/testout-queue/eligible")
        return e.groups ?? [:]
    }
    func ldashQueueStart(_ ids: [Int]) async throws -> LDashStartReply {
        try await ldashDecode("POST", "api/testout-queue/start", json: ["assignment_ids": ids], timeout: 60)
    }
    func ldashQueueStatus(_ id: String) async throws -> LDashRun { try await fetch("api/testout-queue/status/\(id)") }
    func ldashQueueCancel(_ id: String) async throws { try await api.raw("DELETE", "api/testout-queue/cancel/\(id)") }

    // Course page
    func ldashCourse(_ id: Int) async throws -> LDashCourseDetail { try await fetchKept("api/courses/\(id)") }
    func ldashAckGradeChange(_ id: Int) async throws { try await api.raw("POST", "api/courses/\(id)/grade-change/ack") }

    // Grades page
    func ldashGrades() async throws -> LDashGrades { try await fetchKept("api/grades") }
    func ldashAnalytics() async throws -> LDashAnalytics { try await fetchKept("api/grades/analytics", timeout: 45) }
    func ldashProductivity() async throws -> LDashProductivity { try await fetchKept("api/analytics/productivity") }
    /// Pure computation on the server (database.calculate_target_grades); nothing is written.
    func ldashTarget(course: Int, pct: Double) async throws -> LDashTarget {
        try await ldashDecode("POST", "api/grades/target", json: ["course_id": course, "target_pct": pct])
    }
}

// MARK: - Shared pieces

/// Text tabs with a sliding underline, like the web app's `.tabs`.
struct LDashTabBar: View {
    let tabs: [String]
    @Binding var selection: String
    let badges: [String: Int]
    @Namespace private var ns
    @Environment(\.appAccent) private var accent

    init(tabs: [String], selection: Binding<String>, badges: [String: Int] = [:]) {
        self.tabs = tabs
        _selection = selection
        self.badges = badges
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xl) {
                    ForEach(tabs, id: \.self) { t in tabButton(t).id(t) }
                }
                .padding(.horizontal, 2)
            }
            .onChange(of: selection) { _, v in withAnimation(Motion.standard) { proxy.scrollTo(v, anchor: .center) } }
        }
        .background(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func tabButton(_ t: String) -> some View {
        let on = selection == t
        return Button { withAnimation(Motion.standard) { selection = t } } label: {
            VStack(spacing: 8) {
                HStack(spacing: 4) {
                    Text(t).font(Type_.callout.weight(on ? .semibold : .regular))
                    if let b = badges[t], b > 0 {
                        Text("\(b)").font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                }
                .foregroundStyle(on ? Palette.text : Palette.text3)
                ZStack {
                    if on {
                        Capsule().fill(accent).frame(height: 2).matchedGeometryEffect(id: "underline", in: ns)
                    } else {
                        Color.clear.frame(height: 2)
                    }
                }
            }
            .padding(.top, 6)
            .fixedSize()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// components/ProgressRing.jsx
struct LDashRing: View {
    let percent: Double
    let size: CGFloat
    let stroke: CGFloat
    let color: Color
    let label: String?
    let gradient: Bool
    let fontSize: CGFloat?
    @Environment(\.appAccent) private var accent
    @State private var shown = false

    init(percent: Double, size: CGFloat = 44, stroke: CGFloat = 4, color: Color = Palette.info,
         label: String? = nil, gradient: Bool = false, fontSize: CGFloat? = nil) {
        self.percent = percent; self.size = size; self.stroke = stroke; self.color = color
        self.label = label; self.gradient = gradient; self.fontSize = fontSize
    }

    var body: some View {
        let frac = min(max(percent, 0), 100) / 100
        ZStack {
            Circle().stroke(Palette.surface3, lineWidth: stroke)
            Circle().trim(from: 0, to: shown ? frac : 0)
                .stroke(gradient ? AnyShapeStyle(LinearGradient(colors: [accent, Palette.info], startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(color),
                        style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(label ?? "\(Int(percent.rounded()))%")
                .font(.system(size: fontSize ?? size * 0.26, weight: .bold).monospacedDigit())
                .foregroundStyle(Palette.text)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(stroke)
        }
        .frame(width: size, height: size)
        .onAppear { withAnimation(.easeOut(duration: Demo.isOn ? 0 : 0.6)) { shown = true } }
    }
}

/// The square tick used by the selection lists (full, partial or empty).
struct LDashCheck: View {
    enum State_ { case on, partial, off }
    let state: State_
    var tint: Color
    var size: CGFloat = 18
    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(state == .on ? tint : (state == .partial ? tint.opacity(0.35) : Palette.surface3))
            .overlay {
                if state == .off {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1)
                }
            }
            .overlay {
                if state != .off {
                    Image(systemName: state == .on ? "checkmark" : "minus")
                        .font(.system(size: size * 0.55, weight: .heavy))
                        .foregroundStyle(Palette.bg)
                }
            }
            .frame(width: size, height: size)
            .animation(Motion.quick, value: state)
    }
}

/// A rounded list container (web `.card` with padding 0).
struct LDashList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// The web app's `.empty-state`.
struct LDashEmpty: View {
    let text: String
    var body: some View {
        Text(text).font(Type_.callout).foregroundStyle(Palette.text3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.xl)
    }
}

struct LDashSectionTitle: View {
    let text: String
    var color: Color = Palette.text2
    var body: some View {
        Text(text).font(Type_.callout.weight(.semibold)).foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.s)
    }
}

/// components/CompactAssignmentRow.jsx
struct LDashCompactRow: View {
    let a: LAssignment
    var showCourse = true
    var onLock: ((LAssignment) -> Void)? = nil
    var onRestore: ((LAssignment) -> Void)? = nil
    let open: (Int) -> Void

    private var isLocked: Bool { (a.locked_for_user?.value ?? false) || (a.manually_locked?.value ?? false) }
    private var progressPct: Int? {
        guard a.sub_state == "graded", !isLocked, let s = a.score, let p = a.points_possible, p > 0 else { return nil }
        return Int((s / p * 100).rounded(.down))
    }
    private var edge: Color {
        if isLocked { return .clear }
        if a.isMissing { return Palette.bad }
        let c = LDashFmt.dueColor(a.due_at)
        return (c == Palette.text2 || c == Palette.text3) ? Palette.info.opacity(0.7) : c
    }

    var body: some View {
        Button { open(a.id) } label: { row }
            .buttonStyle(RowPressStyle())
            .contextMenu { menu }
    }

    private var row: some View {
        HStack(spacing: Space.s) {
            Circle().fill(LColor.of(a.course_id)).frame(width: 8, height: 8)
            if isLocked {
                Image(systemName: "lock.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.warn)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(a.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    if a.sub_state == "submitted" {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.info)
                    }
                }
                if showCourse, let code = a.course_code ?? a.course_name, !code.isEmpty {
                    Text(code).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                }
            }
            Spacer(minLength: Space.xs)
            if let p = progressPct {
                Text("\(p)%").font(Type_.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(p >= 80 ? Palette.info : Palette.warn)
            }
            Text(LDashFmt.due(a.due_at)).font(Type_.caption.monospacedDigit())
                .foregroundStyle(LDashFmt.dueColor(a.due_at)).lineLimit(1).fixedSize()
            if a.isMissing {
                Text("!").font(.system(size: 12, weight: .heavy)).foregroundStyle(Palette.bad)
            }
            trailingAction
        }
        .padding(.leading, Space.m).padding(.trailing, onLock != nil || restoreShown ? Space.xs : Space.m)
        .frame(minHeight: 48)
        .overlay(alignment: .leading) { Rectangle().fill(edge).frame(width: 3) }
        .opacity(isLocked ? 0.55 : 1)
        .contentShape(Rectangle())
    }

    private var restoreShown: Bool { onRestore != nil && (a.manually_locked?.value ?? false) }

    @ViewBuilder private var trailingAction: some View {
        if let onLock {
            Button { onLock(a) } label: {
                Image(systemName: "lock").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
                    .frame(width: 36, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Can't actually submit this. Move to Locked")
        } else if restoreShown, let onRestore {
            Button { onRestore(a) } label: {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.info)
                    .frame(width: 36, height: 40).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Restore. I can still submit this")
        }
    }

    @ViewBuilder private var menu: some View {
        Button { open(a.id) } label: { Label("Open", systemImage: "arrow.right") }
        if let onLock {
            Button { onLock(a) } label: { Label("Can't submit this: move to Locked", systemImage: "lock") }
        }
        if restoreShown, let onRestore {
            Button { onRestore(a) } label: { Label("Restore: I can still submit this", systemImage: "arrow.counterclockwise") }
        }
    }
}

/// components/AssignmentCard.jsx
struct LDashAssignmentCard: View {
    let a: LAssignment
    var showCourse = false
    let open: (Int) -> Void

    private var isLocked: Bool { a.locked_for_user?.value ?? false }
    private var pill: (String, Tone)? {
        if a.isMissing { return ("Missing", .bad) }
        if a.isLate { return ("Late", .warn) }
        if a.sub_state == "graded" { return ("Graded", .ok) }
        if a.sub_state == "submitted" { return ("Submitted", .info) }
        return nil
    }
    private var scoreText: String? {
        if a.sub_state == "graded", let s = a.score {
            return "\(LDashFmt.n(s))/\(a.points_possible.flatMap { $0 > 0 ? LDashFmt.n($0) : nil } ?? "?")"
        }
        if let p = a.points_possible, p > 0 { return "/\(LDashFmt.n(p))" }
        return nil
    }

    var body: some View {
        Button { open(a.id) } label: {
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        if isLocked { Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.warn) }
                        Text(a.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    if showCourse, let cn = a.course_name, !cn.isEmpty {
                        Text(cn).font(Type_.caption).foregroundStyle(LColor.of(a.course_id)).lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        Text(LDashFmt.due(a.due_at)).font(Type_.caption).foregroundStyle(LDashFmt.dueColor(a.due_at))
                        if a.quiz_id != nil { Pill(text: "Quiz", tone: .info) }
                        if a.submissionTypes.contains("external_tool") { Pill(text: "External") }
                    }
                }
                Spacer(minLength: Space.s)
                VStack(alignment: .trailing, spacing: 4) {
                    if let p = pill { Pill(text: p.0, tone: p.1) }
                    if let s = scoreText {
                        Text(s).font(Type_.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text2)
                    }
                }
            }
            .padding(Space.m + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .opacity(isLocked ? 0.6 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.985))
    }
}

/// components/GradeBar.jsx
struct LDashGradeBar: View {
    let label: String
    let earned: Double?
    let possible: Double?
    let percentage: Double?
    let weight: Double?

    var body: some View {
        let color = LDashFmt.gradeColor(percentage)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                Spacer()
                Text((percentage.map { "\(LDashFmt.n($0))%" } ?? "--") + ((weight ?? 0) != 0 ? " (\(LDashFmt.n(weight))%)" : ""))
                    .font(Type_.callout.monospacedDigit()).foregroundStyle(color)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface3)
                    Capsule().fill(color).frame(width: g.size.width * min(max(percentage ?? 0, 0), 100) / 100)
                }
            }
            .frame(height: 6)
            .animation(Motion.standard, value: percentage)
            if let p = possible, p > 0 {
                Text("\(LDashFmt.n(earned ?? 0))/\(LDashFmt.n(p)) pts").font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        .padding(.bottom, Space.s)
    }
}

/// components/GroupCourseFilter.jsx: funnel button + popover with one tick per course in the group.
struct LDashCourseFilter: View {
    let items: [LAssignment]
    let selected: [Int]
    let onChange: ([Int]) -> Void
    @State private var open = false

    init(items: [LAssignment], selected: [Int], onChange: @escaping ([Int]) -> Void) {
        self.items = items; self.selected = selected; self.onChange = onChange
    }

    private struct Entry: Identifiable { let id: Int; let code: String; let count: Int }
    private var courses: [Entry] {
        var order: [Int] = []
        var codes: [Int: String] = [:]
        var counts: [Int: Int] = [:]
        for a in items {
            guard let cid = a.course_id else { continue }
            if counts[cid] == nil {
                order.append(cid)
                codes[cid] = a.course_code ?? a.course_name ?? "Course \(cid)"
            }
            counts[cid, default: 0] += 1
        }
        return order.map { Entry(id: $0, code: codes[$0] ?? "", count: counts[$0] ?? 0) }
            .sorted { $0.code.localizedCompare($1.code) == .orderedAscending }
    }

    var body: some View {
        let list = courses
        if list.count >= 2 {
            let present = Set(list.map(\.id))
            let active = selected.filter { present.contains($0) }
            Button { open = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: active.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                    if !active.isEmpty { Text("\(active.count)").font(Type_.micro.monospacedDigit()) }
                }
                .foregroundStyle(active.isEmpty ? Palette.text3 : Palette.info)
                .padding(.horizontal, 9).frame(height: 28)
                .background(active.isEmpty ? Palette.surface2 : Palette.info.opacity(0.15), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(active.isEmpty ? Palette.line : Palette.info.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(active.isEmpty ? "Filter by course" : "Filtered: \(active.count) course\(active.count == 1 ? "" : "s")")
            .popover(isPresented: $open, arrowEdge: .top) {
                popover(list, active: active)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }

    private func popover(_ list: [Entry], active: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("FILTER BY COURSE").font(Type_.micro).tracking(0.5).foregroundStyle(Palette.text3)
                Spacer()
                if !active.isEmpty {
                    Button("CLEAR") { onChange([]) }.font(Type_.micro).foregroundStyle(Palette.info).buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Space.s).padding(.top, Space.s).padding(.bottom, 4)
            ForEach(list) { c in
                let on = active.contains(c.id)
                Button {
                    var next = active
                    if on { next.removeAll { $0 == c.id } } else { next.append(c.id) }
                    onChange(next)
                } label: {
                    HStack(spacing: Space.s) {
                        LDashCheck(state: on ? .on : .off, tint: Palette.info, size: 16)
                        Circle().fill(LColor.of(c.id)).frame(width: 6, height: 6)
                        Text(c.code).font(Type_.caption).foregroundStyle(Palette.text).lineLimit(1)
                        Spacer(minLength: Space.s)
                        Text("\(c.count)").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                    .padding(.horizontal, Space.s).frame(height: 36)
                    .background(on ? Palette.info.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .frame(minWidth: 240, maxWidth: 300)
        .sensoryFeedback(.selection, trigger: active)
    }
}

/// Count chip that opens an automation for one dashboard section.
private struct LDashLaunchChip: View {
    let symbol: String
    let count: Int
    let tint: Color
    let label: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 11, weight: .bold))
                Text("\(count)").font(Type_.micro.monospacedDigit())
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10).frame(height: 28)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(tint.opacity(0.22), lineWidth: 1))
        }
        .buttonStyle(PressScale(amount: 0.94))
        .accessibilityLabel(label)
    }
}

/// Which automation sheet to show, for which dashboard section.
struct LDashSheetRef: Identifiable, Equatable {
    let group: String?
    var resume = false
    var id: String { (group ?? "all") + (resume ? "-resume" : "") }
}

// MARK: - Dashboard ("Today")

struct LDashTodayScreen: View {
    @ObservedObject var store: LearnStore
    let openAssignment: (Int) -> Void
    let openCourse: ((Int) -> Void)?
    let openAnnouncement: ((Int, Int) -> Void)?
    let openGrades: (() -> Void)?

    static let tabs = ["Upcoming", "Courses", "Activity", "Forecast"]
    static let groupOrder = ["overdue", "in_progress", "awaiting_grade", "today", "tomorrow", "this_week", "next_week", "later", "no_date", "locked"]
    static let groupLabels: [String: String] = [
        "overdue": "Overdue", "in_progress": "Incomplete — can still earn points", "awaiting_grade": "Awaiting Grade",
        "today": "Today", "tomorrow": "Tomorrow", "this_week": "This Week", "next_week": "Next Week",
        "later": "Later", "no_date": "No Due Date", "locked": "Locked — Missed (can't submit)",
    ]

    @AppStorage("learn.dash.tab") private var tab = "Upcoming"
    @AppStorage("learn.dash.expanded") private var expandedRaw = "{\"later\":false}"
    @AppStorage("learn.dash.courseFilter") private var filterRaw = "{}"
    @State private var showAll: Set<String> = []
    @State private var readingCounts: [String: Int] = [:]
    @State private var quizCounts: [String: Int] = [:]
    @State private var countsTick = 0
    @State private var autoSheet: LDashSheetRef?
    @State private var queueSheet: LDashSheetRef?
    @State private var bg: LDashRun?
    @State private var bgPolling = false
    @State private var bgGen = 0
    @State private var forecast: LDashForecast?
    @State private var forecastLoading = false
    @State private var courseInfo: [LDashCourseInfo]?
    @State private var courseInfoFresh = false
    @State private var forecastFresh = false
    @State private var busyCourse: Int?

    init(store: LearnStore, openAssignment: @escaping (Int) -> Void, openCourse: ((Int) -> Void)? = nil,
         openAnnouncement: ((Int, Int) -> Void)? = nil, openGrades: (() -> Void)? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.openAssignment = openAssignment
        self.openCourse = openCourse
        self.openAnnouncement = openAnnouncement
        self.openGrades = openGrades
        // Last kept replies: the Courses and Forecast tabs draw at once and refresh in place.
        _courseInfo = State(initialValue: store.kept(LearnStore.dashboardPath, as: LDashCoursesOnly.self)?.courses)
        _forecast = State(initialValue: store.kept("api/forecast", as: LDashForecast.self))
        _readingCounts = State(initialValue: ScreenMemo.get("learn.dash.readingCounts", as: [String: Int].self) ?? [:])
        _quizCounts = State(initialValue: ScreenMemo.get("learn.dash.quizCounts", as: [String: Int].self) ?? [:])
    }

    private var tabBinding: Binding<String> {
        Binding(get: { Self.tabs.contains(tab) ? tab : "Upcoming" }, set: { tab = $0 })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if store.tokenExpired {
                    Banner(tone: .bad, text: "SakuLearn's Canvas sign-in has expired, so grades and due dates may be STALE. Update the token in Settings.")
                }
                if let e = store.dashboardError, store.dashboard == nil { Banner(tone: .bad, text: e) }
                if let d = store.dashboard {
                    stats(d)
                    LDashTabBar(tabs: Self.tabs, selection: tabBinding)
                    Group {
                        switch tabBinding.wrappedValue {
                        case "Courses": coursesTab(d)
                        case "Activity": activityTab(d)
                        case "Forecast": forecastTab
                        default: upcomingTab(d)
                        }
                    }
                    .transition(.opacity)
                } else if store.dashboardError == nil {
                    skeleton
                }
            }
            .padding(Space.l)
            .padding(.bottom, 80)
            .animation(Motion.standard, value: tab)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable {
            await store.refresh(force: true)
            countsTick += 1
            if tab == "Courses" { await loadCourseInfo() }
            if tab == "Forecast" { await loadForecast() }
        }
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottomTrailing) { bgIndicator }
        .task(id: countsKey) { await loadCounts() }
        .task { await checkBackground() }
        .onDisappear { bgPolling = false }
        .sheet(item: $autoSheet) { ref in
            LDashAutoCompleteSheet(store: store, group: ref.group, resume: ref.resume,
                                   onClose: { running in
                                       if running { Task { bg = try? await store.ldashReadingsStatus(); startBgPoll() } }
                                   },
                                   onDone: { Task { await store.refresh(force: true); readingCounts = [:]; bg = nil; countsTick += 1 } })
        }
        .sheet(item: $queueSheet) { ref in
            LDashTestOutQueueSheet(store: store, group: ref.group,
                                   onDone: { Task { await store.refresh(force: true); quizCounts = [:]; countsTick += 1 } })
        }
    }

    // MARK: stats row

    private var totalUpcoming: Int {
        Self.groupOrder.filter { $0 != "locked" }.reduce(0) { $0 + store.count($1) }
    }

    private func stats(_ d: LDashboard) -> some View {
        HStack(spacing: Space.s) {
            if let g = d.gpa?.gpa {
                Button { openGrades?() } label: {
                    VStack(spacing: 6) {
                        Text("GPA").font(Type_.caption).foregroundStyle(Palette.text3)
                        LDashRing(percent: min(g * 25, 100), size: 70, stroke: 6, label: String(format: "%.2f", g), gradient: true, fontSize: 19)
                    }
                    .frame(maxWidth: .infinity).padding(Space.m)
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                }
                .buttonStyle(PressScale(amount: 0.97))
                .accessibilityLabel(String(format: "GPA %.2f. Open grades", g))
            }
            statTile("Due", value: totalUpcoming, color: Palette.text, border: Palette.line)
            if !store.missingItems.isEmpty {
                statTile("Missing", value: store.missingItems.count, color: Palette.bad, border: Palette.bad.opacity(0.6))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func statTile(_ label: String, value: Int, color: Color, border: Color) -> some View {
        Button { withAnimation(Motion.standard) { tab = "Upcoming" } } label: {
            VStack(spacing: 6) {
                Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer(minLength: 0)
                Text("\(value)").font(.system(size: 34, weight: .bold).monospacedDigit()).foregroundStyle(color)
                    .contentTransition(.numericText())
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(Space.m)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(border, lineWidth: 1))
        }
        .buttonStyle(PressScale(amount: 0.97))
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.s) { LoadingBlock(height: 104); LoadingBlock(height: 104); LoadingBlock(height: 104) }
            HStack(spacing: Space.xl) { ForEach(0..<4, id: \.self) { _ in Placeholder(width: 64) } }.padding(.vertical, Space.s)
            LDashList {
                ForEach(0..<5, id: \.self) { i in
                    HStack(spacing: Space.m) {
                        Circle().fill(Palette.surface3).frame(width: 8, height: 8)
                        Placeholder(width: CGFloat(150 + i * 18))
                        Spacer()
                        Placeholder(width: 50, height: 12)
                    }
                    .padding(.horizontal, Space.m).frame(height: 48)
                }
            }
        }
    }

    // MARK: Upcoming

    private var expanded: [String: Bool] { LDashJSON.decode(expandedRaw) ?? [:] }
    private var filters: [String: [Int]] { LDashJSON.decode(filterRaw) ?? [:] }

    private func isExpanded(_ k: String) -> Bool {
        if let v = expanded[k] { return v }
        return k != "later" && k != "locked"
    }
    private func toggle(_ k: String) {
        var m = expanded
        m[k] = !isExpanded(k)
        withAnimation(Motion.standard) { expandedRaw = LDashJSON.encode(m) }
    }
    private func setFilter(_ k: String, _ ids: [Int]) {
        var m = filters
        if ids.isEmpty { m.removeValue(forKey: k) } else { m[k] = ids }
        withAnimation(Motion.standard) { filterRaw = LDashJSON.encode(m) }
    }
    private func applyFilter(_ k: String, _ items: [LAssignment]) -> [LAssignment] {
        let ids = Set(filters[k] ?? [])
        let present = Set(items.compactMap(\.course_id))
        let active = ids.intersection(present)
        if active.isEmpty { return items }
        return items.filter { active.contains($0.course_id ?? -1) }
    }

    @ViewBuilder private func upcomingTab(_ d: LDashboard) -> some View {
        let missing = store.missingItems
        VStack(alignment: .leading, spacing: Space.m) {
            if !missing.isEmpty { missingSection(missing) }
            ForEach(Self.groupOrder, id: \.self) { k in
                let items = d.grouped_upcoming[k] ?? []
                if !items.isEmpty { groupSection(k, items) }
            }
            if totalUpcoming == 0 && missing.isEmpty {
                LDashEmpty(text: "All caught up!")
            }
        }
    }

    private func missingSection(_ missing: [LAssignment]) -> some View {
        let filtered = applyFilter("missing", missing)
        let countText = filtered.count != missing.count ? "\(filtered.count)/\(missing.count)" : "\(missing.count)"
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text("Missing (\(countText))").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                    .frame(maxWidth: .infinity, alignment: .leading)
                LDashCourseFilter(items: missing, selected: filters["missing"] ?? [], onChange: { setFilter("missing", $0) })
                launchChips("missing")
            }
            rowsCard("missing", filtered, locked: false)
        }
    }

    private func groupSection(_ k: String, _ items: [LAssignment]) -> some View {
        let filtered = applyFilter(k, items)
        let countText = filtered.count != items.count ? "\(filtered.count)/\(items.count)" : "\(items.count)"
        let open = isExpanded(k)
        let color: Color = k == "overdue" ? Palette.bad : (k == "awaiting_grade" ? Palette.warn : Palette.text2)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Button { toggle(k) } label: {
                    HStack(spacing: 6) {
                        if k == "locked" { Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.warn) }
                        Text("\(Self.groupLabels[k] ?? k) (\(countText))").font(Type_.callout.weight(.semibold)).foregroundStyle(color)
                            .lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: Space.xs)
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                LDashCourseFilter(items: items, selected: filters[k] ?? [], onChange: { setFilter(k, $0) })
                if k != "locked" { launchChips(k) }
            }
            if open {
                rowsCard(k, filtered, locked: k == "locked")
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .sensoryFeedback(.selection, trigger: open)
    }

    @ViewBuilder private func launchChips(_ k: String) -> some View {
        if let n = readingCounts[k], n > 0 {
            LDashLaunchChip(symbol: "bolt.fill", count: n, tint: Color(hex: 0xA59BF0), label: "Auto-complete \(n) readings") {
                autoSheet = LDashSheetRef(group: k)
            }
        }
        if let n = quizCounts[k], n > 0 {
            LDashLaunchChip(symbol: "desktopcomputer", count: n, tint: Palette.warn, label: "TestOut queue, \(n) quizzes") {
                queueSheet = LDashSheetRef(group: k)
            }
        }
    }

    private func lockAction(_ locked: Bool) -> ((LAssignment) -> Void)? {
        if locked { return nil }
        return { x in Task { await store.ldashSetLocked(x.id, true); countsTick += 1 } }
    }
    private func restoreAction(_ locked: Bool) -> ((LAssignment) -> Void)? {
        if !locked { return nil }
        return { x in Task { await store.ldashSetLocked(x.id, false); countsTick += 1 } }
    }

    private func rowsCard(_ k: String, _ items: [LAssignment], locked: Bool) -> some View {
        let all = showAll.contains(k)
        let shown = all ? items : Array(items.prefix(5))
        return LDashList {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, a in
                if i > 0 { Divider().overlay(Palette.line) }
                LDashCompactRow(a: a, onLock: lockAction(locked), onRestore: restoreAction(locked), open: openAssignment)
            }
            if items.count > 5 {
                Divider().overlay(Palette.line)
                Button {
                    withAnimation(Motion.standard) { if all { showAll.remove(k) } else { showAll.insert(k) } }
                } label: {
                    Text(all ? "Show less" : "Show \(items.count - 5) more")
                        .font(Type_.caption.weight(.medium)).foregroundStyle(Palette.info)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
            }
            if items.isEmpty {
                Text("No items match the course filter.").font(Type_.caption).foregroundStyle(Palette.text3)
                    .frame(maxWidth: .infinity).padding(Space.m)
            }
        }
    }

    // MARK: Courses

    @ViewBuilder private func coursesTab(_ d: LDashboard) -> some View {
        let all = courseInfo ?? d.courses.map { LDashCourseInfo($0) }
        let classes = all.filter { !$0.isService && !$0.isExcluded }
        let completed = all.filter { !$0.isService && $0.status == "completed" }
        let hidden = all.filter { !$0.isService && $0.status == "hidden" }
        let services = all.filter { $0.isService }
        VStack(alignment: .leading, spacing: Space.m) {
            finishedSuggestion(classes)
            if classes.isEmpty { LDashEmpty(text: "No active courses") } else { courseGrid(classes, opacity: 1) }
            if !completed.isEmpty {
                Text("Completed (\(completed.count))").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text3).padding(.top, Space.s)
                courseGrid(completed, opacity: 0.75)
            }
            if !hidden.isEmpty {
                Text("Hidden (\(hidden.count))").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text3).padding(.top, Space.s)
                courseGrid(hidden, opacity: 0.4)
            }
            if !services.isEmpty {
                Text("Services (\(services.count))").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text3).padding(.top, Space.s)
                courseGrid(services, opacity: 0.6)
            }
        }
        .task { if courseInfo == nil || !courseInfoFresh { await loadCourseInfo() } }
    }

    private func loadCourseInfo() async {
        if let c = try? await store.ldashCourseInfo() {
            courseInfoFresh = true
            if c != courseInfo { withAnimation(Motion.standard) { courseInfo = c } }
        }
    }

    @ViewBuilder private func finishedSuggestion(_ classes: [LDashCourseInfo]) -> some View {
        let list = classes.filter(\.looksFinished)
        if !list.isEmpty {
            Card {
                VStack(alignment: .leading, spacing: 2) {
                    Text(list.count == 1 ? "A course looks finished" : "\(list.count) courses look finished")
                        .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Text("The term ended more than a week ago. Marking a course completed archives it with its final grade and takes it off the dashboard, calendar and automations.")
                        .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(list) { c in
                    HStack(spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                            Text(c.term_name ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        Spacer()
                        Button("Mark completed") {
                            Task {
                                busyCourse = c.id
                                if await store.ldashSetCourseStatus(c.id, "completed") { await loadCourseInfo() }
                                busyCourse = nil
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(busyCourse == c.id)
                    }
                }
            }
        }
    }

    private func courseGrid(_ list: [LDashCourseInfo], opacity: Double) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s)], spacing: Space.s) {
            ForEach(list) { c in
                Button { openCourse?(c.id) } label: { courseCard(c) }
                    .buttonStyle(PressScale(amount: 0.97))
            }
        }
        .opacity(opacity)
    }

    /// components/CourseCardCompact.jsx
    private func courseCard(_ c: LDashCourseInfo) -> some View {
        let done = c.status == "completed"
        let score = done ? c.final_pct : c.current_score
        let grade = done ? c.final_letter : c.current_grade
        let sub = done ? [c.term_name, "Final grade"].compactMap { $0 }.joined(separator: " · ") : (c.code ?? "")
        return VStack(alignment: .leading, spacing: 2) {
            Text(c.name).font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
            Text(sub).font(.system(size: 11)).foregroundStyle(Palette.text3).lineLimit(1)
            Spacer(minLength: 6)
            if let s = score {
                HStack {
                    Text(grade ?? "\(LDashFmt.n(s))%").font(Type_.callout.weight(.bold)).foregroundStyle(LDashFmt.gradeColor(s))
                    Spacer()
                    Text("\(LDashFmt.n(s))%").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.surface3)
                        Capsule().fill(LDashFmt.gradeColor(s)).frame(width: g.size.width * min(s, 100) / 100)
                    }
                }
                .frame(height: 3)
            } else {
                Text("No grade").font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        .padding(.leading, Space.m + 3).padding(.trailing, Space.m).padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(Palette.surface1)
        .overlay(alignment: .leading) { Rectangle().fill(LDashFmt.color(c.color, id: c.id)).frame(width: 3) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .contentShape(Rectangle())
    }

    // MARK: Activity (components/ActivityItem.jsx)

    @ViewBuilder private func activityTab(_ d: LDashboard) -> some View {
        let items = d.activity ?? []
        if items.isEmpty {
            LDashEmpty(text: "No recent activity")
        } else {
            LDashList {
                ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                    if i > 0 { Divider().overlay(Palette.line) }
                    activityRow(it)
                }
            }
        }
    }

    private func activityRow(_ it: LActivity) -> some View {
        let graded = it.type == "graded"
        let pct: Double? = (it.score != nil && (it.points_possible ?? 0) > 0) ? (it.score! / it.points_possible! * 100).rounded() : nil
        return Button {
            if graded { openAssignment(it.id) }
            else if let cid = it.course_id { openAnnouncement?(cid, it.id) }
        } label: {
            HStack(alignment: .top, spacing: Space.m) {
                Image(systemName: graded ? "checkmark" : "megaphone.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(graded ? Palette.ok : Palette.info)
                    .frame(width: 28, height: 28)
                    .background((graded ? Palette.ok : Palette.info).opacity(0.15), in: Circle())
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if graded {
                            Text(it.score != nil ? "\(LDashFmt.n(it.score))/\(LDashFmt.n(it.points_possible))" : "Graded")
                                .foregroundColor(LDashFmt.gradeColor(pct)) + Text(" " + it.title).foregroundColor(Palette.text)
                        } else {
                            Text(it.title).foregroundColor(Palette.text)
                        }
                    }
                    .font(Type_.callout.weight(.medium))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    (Text(it.course_name ?? "").foregroundColor(LColor.of(it.course_id))
                     + Text(it.timestamp != nil ? " · \(LDashFmt.ago(it.timestamp))" : "").foregroundColor(Palette.text3))
                        .font(Type_.caption).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.m).padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    // MARK: Forecast

    @ViewBuilder private var forecastTab: some View {
        Group {
            if forecastLoading && forecast == nil {
                ProgressView().tint(Palette.text3).frame(maxWidth: .infinity).padding(30)
            } else if let f = forecast {
                LDashForecastView(forecast: f, openAssignment: openAssignment)
            } else {
                LDashEmpty(text: "No forecast data")
            }
        }
        .task { if forecast == nil || !forecastFresh { await loadForecast() } }
    }

    private func loadForecast() async {
        guard !forecastLoading else { return }
        forecastLoading = true
        let f = try? await store.ldashForecast()
        if f != nil { forecastFresh = true }
        // Keep what's shown when the refresh fails (it may be the kept copy).
        withAnimation(Motion.standard) { if let f { forecast = f }; forecastLoading = false }
    }

    // MARK: automation counts + background run

    private var countsKey: String {
        "\(tab)-\(countsTick)-\(store.dashboard?.last_sync?.completed_at ?? "")-\(store.dashboard == nil)"
    }

    private func loadCounts() async {
        guard tab == "Upcoming", store.dashboard != nil else { return }
        async let r = try? await store.ldashReadingsEligible()
        async let q = try? await store.ldashQuizzesEligible()
        let (rr, qq) = await (r, q)
        if let rr { readingCounts = rr.filter { !$0.value.isEmpty }.mapValues(\.count); ScreenMemo.set("learn.dash.readingCounts", readingCounts) }
        if let qq { quizCounts = qq.filter { !$0.value.isEmpty }.mapValues(\.count); ScreenMemo.set("learn.dash.quizCounts", quizCounts) }
    }

    private func checkBackground() async {
        guard let s = try? await store.ldashReadingsStatus(), !s.isNone, !s.isDone else { return }
        bg = s
        startBgPoll()
    }

    private func startBgPoll() {
        guard !bgPolling else { return }
        bgPolling = true
        bgGen += 1
        let gen = bgGen
        Task {
            while bgPolling && gen == bgGen {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard bgPolling, gen == bgGen else { break }
                guard let s = try? await store.ldashReadingsStatus() else { continue }
                if s.isNone {
                    bgPolling = false
                    withAnimation(Motion.standard) { bg = nil }
                    await store.refresh(force: true); readingCounts = [:]; countsTick += 1
                    break
                }
                withAnimation(Motion.standard) { bg = s }
                if s.isDone {
                    bgPolling = false
                    await store.refresh(force: true); readingCounts = [:]; countsTick += 1
                    break
                }
            }
        }
    }

    @ViewBuilder private var bgIndicator: some View {
        if let s = bg, autoSheet == nil {
            Group {
                if !s.isDone {
                    Button {
                        bgPolling = false
                        autoSheet = LDashSheetRef(group: nil, resume: true)
                    } label: {
                        HStack(spacing: Space.s) {
                            ProgressView().controlSize(.small).tint(Palette.bg)
                            Text("\(s.nCompleted + s.nFailed)/\(s.nTotal) readings").font(Type_.caption.weight(.semibold).monospacedDigit())
                            Text("~\(Int((Double(s.nTotal - s.nCompleted - s.nFailed - s.nSkipped) * 35 / 60).rounded(.up)))m")
                                .font(.system(size: 11)).opacity(0.75)
                        }
                        .foregroundStyle(Palette.bg)
                        .padding(.horizontal, Space.l).frame(height: 44)
                        .background(LinearGradient(colors: [Color(hex: 0xA59BF0), Palette.info], startPoint: .leading, endPoint: .trailing), in: Capsule())
                    }
                    .accessibilityLabel("Readings running in the background. Open progress")
                } else {
                    Button { withAnimation(Motion.standard) { bg = nil } } label: {
                        HStack(spacing: Space.s) {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                            Text("\(s.nCompleted) reading\(s.nCompleted == 1 ? "" : "s") done").font(Type_.caption.weight(.semibold))
                            Text("tap to dismiss").font(.system(size: 11)).opacity(0.75)
                        }
                        .foregroundStyle(Palette.bg)
                        .padding(.horizontal, Space.l).frame(height: 44)
                        .background(Palette.ok, in: Capsule())
                    }
                }
            }
            .buttonStyle(PressScale(amount: 0.95))
            .padding(Space.l)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Forecast tab body

struct LDashForecastView: View {
    let forecast: LDashForecast
    let openAssignment: (Int) -> Void

    private func dayDate(_ s: String?) -> Date? { LTime.parse(s) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if let s = forecast.this_week_summary {
                Card {
                    Text("This Week").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    HStack(spacing: Space.xl) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(s.assignments ?? 0)").font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(Palette.info)
                            Text("assignments").font(.system(size: 11)).foregroundStyle(Palette.text3)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("~\(LDashFmt.n(s.hours ?? 0))h").font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(Color(hex: 0xA59BF0))
                            Text("estimated").font(.system(size: 11)).foregroundStyle(Palette.text3)
                        }
                    }
                }
            }
            if let p = forecast.peak_day, let ds = p.date, let d = dayDate(ds) {
                (Text("Peak day: ") + Text(LDashFmt.wdMonthDay.string(from: d)).bold()
                 + Text(" — \(p.count ?? 0) assignment\((p.count ?? 0) == 1 ? "" : "s"), ~\(LDashFmt.n(p.hours ?? 0))h"))
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                    .padding(Space.m).frame(maxWidth: .infinity, alignment: .leading)
                    .background(LDashFmt.gradeD.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
            LDashSectionTitle(text: "Daily Workload")
            dailyChart
            LDashSectionTitle(text: "Weekly Summary")
            ForEach(Array((forecast.weeks ?? []).enumerated()), id: \.offset) { _, w in weekRow(w) }
            LDashSectionTitle(text: "Detailed Schedule")
            let days = Array(forecast.days.filter { !$0.assignments.isEmpty }.prefix(14))
            ForEach(days, id: \.date) { d in
                VStack(alignment: .leading, spacing: 6) {
                    Text(dayDate(d.date).map { LDashFmt.wdMonthDay.string(from: $0) } ?? d.date)
                        .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2).padding(.top, 4)
                    ForEach(d.assignments) { a in scheduleRow(a) }
                }
            }
        }
    }

    private var dailyChart: some View {
        let days = Array(forecast.days.prefix(14))
        let maxH = max(days.map { $0.total_hours ?? 0 }.max() ?? 1, 1)
        let cal = LTime.calendar
        return Card(padding: Space.m) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    let h = d.total_hours ?? 0
                    let date = dayDate(d.date)
                    let wd = date.map { cal.component(.weekday, from: $0) } ?? 0
                    let isToday = i == 0
                    VStack(spacing: 2) {
                        if h > 0 {
                            Text("\(LDashFmt.n(h))h").font(.system(size: 9, weight: .medium).monospacedDigit()).foregroundStyle(Palette.text3)
                                .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous)
                            .fill(h > 0 ? LDashFmt.intensityColor(d.intensity) : Palette.surface2)
                            .overlay {
                                UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous)
                                    .stroke(h > 0 ? (isToday ? Palette.info : Color.clear) : Palette.line, lineWidth: 1)
                            }
                            .frame(maxWidth: 36)
                            .frame(height: h > 0 ? max(h / maxH * 100, 12) : 6)
                        VStack(spacing: 0) {
                            Text(String((d.day_name ?? "").prefix(3))).font(.system(size: 10, weight: isToday ? .bold : .regular))
                            Text("\(d.day_num ?? (date.map { cal.component(.day, from: $0) } ?? 0))").font(.system(size: 9)).opacity(0.8)
                        }
                        .foregroundStyle(isToday ? Palette.info : ((wd == 1 || wd == 7) ? Palette.text3 : Palette.text2))
                        .padding(.top, 2)
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .leading) {
                        if wd == 2 && i > 0 { Rectangle().fill(Palette.line).frame(width: 1).offset(x: -2) }
                    }
                }
            }
            .frame(height: 150, alignment: .bottom)
            HStack(spacing: Space.m) {
                ForEach(["light", "moderate", "heavy", "extreme"], id: \.self) { k in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(LDashFmt.intensityColor(k)).frame(width: 10, height: 10)
                        Text(LDashFmt.intensityLabel(k)).font(.system(size: 11)).foregroundStyle(Palette.text3)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func weekRow(_ w: LDashForecast.Week) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Week \(w.week ?? 0)").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                Text(dayDate(w.start_date).map { LDashFmt.monthDay.string(from: $0) } ?? "").font(.system(size: 11)).foregroundStyle(Palette.text3)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(w.assignment_count ?? 0) assignment\((w.assignment_count ?? 0) == 1 ? "" : "s")").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text("~\(LDashFmt.n(w.total_hours ?? 0))h").font(.system(size: 11)).foregroundStyle(Palette.text3)
            }
            Text(LDashFmt.intensityLabel(w.intensity)).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.text)
                .padding(.horizontal, 8).frame(height: 22)
                .background(LDashFmt.intensityColor(w.intensity), in: Capsule())
                .padding(.leading, Space.m)
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func scheduleRow(_ a: LDashForecast.Item) -> some View {
        Button { openAssignment(a.id) } label: {
            HStack(spacing: Space.s) {
                RoundedRectangle(cornerRadius: 2).fill(LDashFmt.color(a.course_color, id: a.course_id)).frame(width: 4, height: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    Text(a.course_name ?? "").font(.system(size: 11)).foregroundStyle(Palette.text3).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(LDashFmt.n(a.points ?? 0)) pts").font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text)
                    Text("~\(LDashFmt.n(a.estimated_hours ?? 0))h").font(.system(size: 10)).foregroundStyle(Palette.text3)
                }
            }
            .padding(.horizontal, Space.m).padding(.vertical, 10)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.985))
    }
}
