import SwiftUI

// Ports of pages/Course.jsx (+ ModuleList, GradeBar, WhatIfGrades, DiscussionTopicCard,
// CourseLifecycle.finalGradeText) and pages/Calendar.jsx.

// MARK: - Model

/// GET /api/courses/:id (database.get_course + _decorate_course).
struct LDashCourseDetail: Decodable {
    let id: Int
    let name: String
    let code: String?
    let color: String?
    let status: String?
    let workflow_state: String?
    let is_service: FlexBool?
    let looks_finished: FlexBool?
    let term_name: String?
    let current_score: Double?
    let current_grade: String?
    let final_pct: Double?
    let final_letter: String?
    let final_letter_manual: FlexBool?
    let completed_at: String?
    let grade_changed_at: String?
    let grade_change_prev: LDashText?
    let teachers_json: String?
    let syllabus_body: String?

    var isService: Bool { is_service?.value ?? false }
    var teachers: [String] {
        struct T: Decodable { let display_name: String? }
        guard let s = teachers_json, let d = s.data(using: .utf8),
              let list = try? JSONDecoder().decode([T].self, from: d) else { return [] }
        return list.compactMap(\.display_name).filter { !$0.isEmpty }
    }
    /// CourseLifecycle.finalGradeText: "A (93.5%)"
    var finalGradeText: String {
        if let l = final_letter, let p = final_pct { return "\(l) (\(LDashFmt.n(p))%)" }
        if let l = final_letter { return l }
        if let p = final_pct { return "\(LDashFmt.n(p))%" }
        return "No final grade"
    }
    var asCourse: LCourse {
        LCourse(id: id, name: name, code: code, status: status, is_service: is_service?.value,
                current_score: current_score, current_grade: current_grade, term_name: term_name, workflow_state: workflow_state)
    }
}

extension LearnStore {
    /// The course page's header fields before its own reply lands: the kept course reply, else the course's
    /// entry in the kept dashboard. Nil in demo mode.
    func keptCourseDetail(_ id: Int) -> LDashCourseDetail? {
        if let c: LDashCourseDetail = kept("api/courses/\(id)") { return c }
        guard !Demo.isOn, let data = api.peekData(LearnStore.dashboardPath),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["courses"] as? [[String: Any]] else { return nil }
        for c in list {
            let cid = (c["id"] as? NSNumber)?.intValue
            if cid == id, let d = try? JSONSerialization.data(withJSONObject: c) {
                return try? JSONDecoder().decode(LDashCourseDetail.self, from: d)
            }
        }
        return nil
    }
}

// MARK: - Course

struct LDashCourseScreen: View {
    @ObservedObject var store: LearnStore
    let courseId: Int
    let openAssignment: (Int) -> Void
    let openDiscussion: (Int, Int) -> Void
    let onModuleItem: (LModule.Item) -> Void
    let onLifecycle: (LCourse) -> Void
    let highlightAnnouncement: Int?

    static let tabs = ["Overview", "Assignments", "Modules", "Grades", "Discussions", "Syllabus", "Announcements"]

    @AppStorage private var tab: String
    @AppStorage private var whatIf: Bool
    @AppStorage private var expandedRaw: String
    @State private var course: LDashCourseDetail?
    @State private var courseError: String?
    @State private var assignments: [LAssignment]?
    @State private var modules: [LModule]?
    @State private var grades: LCourseGrades?
    @State private var announcements: [LAnnouncement]?
    @State private var discussions: [LDiscussion]?
    @State private var flash: Int?
    @State private var web: IdentifiedURL?
    @State private var acking = false

    init(store: LearnStore, courseId: Int, openAssignment: @escaping (Int) -> Void,
         openDiscussion: @escaping (Int, Int) -> Void, onModuleItem: @escaping (LModule.Item) -> Void,
         onLifecycle: @escaping (LCourse) -> Void, highlightAnnouncement: Int? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.courseId = courseId
        self.openAssignment = openAssignment
        self.openDiscussion = openDiscussion
        self.onModuleItem = onModuleItem
        self.onLifecycle = onLifecycle
        self.highlightAnnouncement = highlightAnnouncement
        _tab = AppStorage(wrappedValue: highlightAnnouncement != nil ? "Announcements" : "Overview", "learn.course.\(courseId).tab")
        _whatIf = AppStorage(wrappedValue: false, "learn.course.\(courseId).whatIf")
        _expandedRaw = AppStorage(wrappedValue: "[]", "learn.modules.\(courseId)")
        // Last kept replies (or the dashboard's copy of the course): the page draws at once, then refreshes in place.
        _course = State(initialValue: store.keptCourseDetail(courseId))
        _assignments = State(initialValue: store.kept("api/courses/\(courseId)/assignments", as: [LAssignment].self))
        _modules = State(initialValue: store.kept("api/courses/\(courseId)/modules", as: [LModule].self))
        _grades = State(initialValue: store.kept("api/courses/\(courseId)/grades", as: LCourseGrades.self))
        _announcements = State(initialValue: store.kept("api/announcements?course_id=\(courseId)", as: [LAnnouncement].self))
        _discussions = State(initialValue: store.kept("api/courses/\(courseId)/discussions", as: [LDiscussion].self))
    }

    private var tabBinding: Binding<String> {
        Binding(get: { Self.tabs.contains(tab) ? tab : "Overview" }, set: { tab = $0 })
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let c = course {
                        header(c)
                        LDashTabBar(tabs: Self.tabs, selection: tabBinding, badges: ["Discussions": discussions?.count ?? 0])
                        content(c).transition(.opacity)
                    } else if let e = courseError {
                        Banner(tone: .bad, text: e)
                        Button("Try again") { Task { await loadAll() } }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        skeleton
                    }
                }
                .padding(Space.l)
                .padding(.bottom, Space.xl)
                .animation(Motion.standard, value: tab)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: announcements?.count ?? -1) { _, _ in scrollToHighlight(proxy) }
            .onAppear { scrollToHighlight(proxy) }
        }
        .background(Palette.bg)
        .navigationTitle(course?.code ?? store.course(courseId)?.shortCode ?? "Course")
        .navigationBarTitleDisplayMode(.inline)
        .task { if highlightAnnouncement != nil { tab = "Announcements" }; await loadAll() }
        .refreshable { await loadAll() }
        .onChange(of: store.course(courseId)?.status) { _, _ in Task { await lifecycleChanged() } }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }

    // MARK: loading

    private func loadAll() async {
        async let a: [LAssignment]? = try? await store.courseAssignments(courseId)
        async let m: [LModule]? = try? await store.modules(courseId)
        async let g: LCourseGrades? = try? await store.courseGrades(courseId)
        async let n: [LAnnouncement]? = try? await store.announcements(courseId)
        async let d: [LDiscussion]? = try? await store.discussions(courseId)
        await loadCourse()
        let (aa, mm, gg, nn, dd) = await (a, m, g, n, d)
        withAnimation(Motion.standard) {
            if let aa { assignments = aa }
            if let mm { modules = mm }
            if let gg { grades = gg }
            if let nn { announcements = nn }
            if let dd { discussions = dd }
        }
    }

    private func loadCourse() async {
        do {
            let c = try await store.ldashCourse(courseId)
            withAnimation(Motion.standard) { course = c; courseError = nil }
        } catch is CancellationError {
        } catch {
            if course == nil { courseError = LFmt.clean(error) }
        }
    }

    /// After a status change the server refreshes the course from Canvas in the background:
    /// reload now and once more a few seconds later so the final grade and work catch up.
    private func lifecycleChanged() async {
        await loadCourse()
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        await loadCourse()
        if let a = try? await store.courseAssignments(courseId) { assignments = a }
        if let g = try? await store.courseGrades(courseId) { grades = g }
    }

    private func scrollToHighlight(_ proxy: ScrollViewProxy) {
        guard let h = highlightAnnouncement, flash == nil, announcements?.contains(where: { $0.id == h }) == true else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            withAnimation(Motion.sheet) { proxy.scrollTo("ann-\(h)", anchor: .center) }
            withAnimation(Motion.standard) { flash = h }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation(.easeOut(duration: 0.5)) { flash = -1 } }
        }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Card {
                Placeholder(width: 220, height: 17)
                Placeholder(width: 110, height: 12)
                Placeholder(width: 60, height: 18)
            }
            HStack(spacing: Space.xl) { ForEach(0..<4, id: \.self) { _ in Placeholder(width: 60) } }.padding(.vertical, Space.s)
            ForEach(0..<4, id: \.self) { _ in LoadingBlock(height: 74) }
        }
    }

    // MARK: header + lifecycle

    private func header(_ c: LDashCourseDetail) -> some View {
        let completed = c.status == "completed"
        let hidden = c.status == "hidden"
        let score = completed ? c.final_pct : c.current_score
        let grade = completed ? c.final_letter : c.current_grade
        let teachers = c.teachers
        return VStack(alignment: .leading, spacing: 4) {
            Text(c.name).font(Type_.headline).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            if let code = c.code { Text(code).font(Type_.callout).foregroundStyle(Palette.text2) }
            if !teachers.isEmpty { Text(teachers.joined(separator: ", ")).font(Type_.caption).foregroundStyle(Palette.text3) }
            if grade != nil || score != nil {
                Text([grade ?? LDashFmt.letter(score), score.map { "(\(LDashFmt.n($0))%)" }].compactMap { $0 }.joined(separator: " "))
                    .font(.system(size: 18, weight: .bold).monospacedDigit()).foregroundStyle(LDashFmt.gradeColor(score))
                    .padding(.top, Space.s)
            }
            if completed { completedBlock(c) }
            else if hidden { hiddenBlock(c) }
            else if !c.isService { activeBlock(c) }
        }
        .padding(Space.l).padding(.leading, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1)
        .overlay(alignment: .leading) { Rectangle().fill(LDashFmt.color(c.color, id: c.id)).frame(width: 4) }
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func lifecycle(_ c: LDashCourseDetail) {
        onLifecycle(store.course(c.id) ?? c.asCourse)
    }

    private func completedBlock(_ c: LDashCourseDetail) -> some View {
        var line = "Completed\(c.completed_at != nil ? " \(LDashFmt.date(c.completed_at))" : ""). Final grade \(c.finalGradeText)"
        if c.final_letter_manual?.value == true { line += ", letter entered by you" }
        line += "."
        if let cur = c.current_score, let fin = c.final_pct, cur != fin { line += " Graded work only: \(LDashFmt.n(cur))%." }
        return VStack(alignment: .leading, spacing: Space.s) {
            Text(line).font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
            Text("Off the dashboard, calendar, automations and notifications. Counts toward your cumulative GPA.")
                .font(.system(size: 11)).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            if c.grade_changed_at != nil {
                HStack(spacing: Space.m) {
                    Text(changeText(c)).font(Type_.caption).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Dismiss") { Task { await ack(c.id) } }
                        .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(acking)
                }
                .padding(Space.m)
                .background(Palette.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.warn.opacity(0.3), lineWidth: 1))
            }
            Button("Reopen course") { lifecycle(c) }.buttonStyle(SecondaryButtonStyle(compact: true))
        }
        .padding(.top, Space.s)
    }

    private func changeText(_ c: LDashCourseDetail) -> String {
        var s = "The final grade changed after completion"
        if let prev = c.grade_change_prev?.text, !prev.isEmpty, let fin = c.final_pct { s += ": \(prev)% to \(LDashFmt.n(fin))%" }
        s += " (\(LDashFmt.date(c.grade_changed_at)))."
        return s
    }

    private func ack(_ id: Int) async {
        acking = true
        defer { acking = false }
        do { try await store.ldashAckGradeChange(id); await loadCourse() }
        catch {
            if !(error is CancellationError) { store.toaster.show(LFmt.clean(error), tone: .bad, seconds: 6) }
        }
    }

    private func hiddenBlock(_ c: LDashCourseDetail) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Hidden. Not on the dashboard or calendar, and not in any GPA.").font(Type_.caption).foregroundStyle(Palette.text2)
            HStack(spacing: Space.s) {
                Button("Show again") { lifecycle(c) }.buttonStyle(SecondaryButtonStyle(compact: true))
                if !c.isService { Button("Mark completed") { lifecycle(c) }.buttonStyle(SecondaryButtonStyle(compact: true)) }
            }
        }
        .padding(.top, Space.s)
    }

    private func activeBlock(_ c: LDashCourseDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if c.looks_finished?.value == true {
                Text("This term ended more than a week ago.").font(Type_.caption).foregroundStyle(Palette.text2)
            }
            Button("Mark completed") { lifecycle(c) }.buttonStyle(SecondaryButtonStyle(compact: true))
        }
        .padding(.top, Space.s)
    }

    // MARK: tabs

    @ViewBuilder private func content(_ c: LDashCourseDetail) -> some View {
        switch tabBinding.wrappedValue {
        case "Assignments": assignmentsTab
        case "Modules": modulesTab
        case "Grades": gradesTab
        case "Discussions": discussionsTab
        case "Syllabus": syllabusTab(c)
        case "Announcements": announcementsTab
        default: overviewTab(c)
        }
    }

    @ViewBuilder private func overviewTab(_ c: LDashCourseDetail) -> some View {
        if let list = assignments {
            let now = LTime.now
            let future = list.filter { ($0.due ?? .distantPast) > now }
            LDashSectionTitle(text: "Upcoming")
            ForEach(Array(future.filter { $0.sub_state != "graded" }.prefix(5))) { a in
                LDashAssignmentCard(a: a, open: openAssignment)
            }
            if future.isEmpty { LDashEmpty(text: "No upcoming assignments") }
        } else {
            LoadingBlock(height: 160)
        }
        if let t = c.term_name {
            Text("Term: \(t)").font(Type_.callout).foregroundStyle(Palette.text3).padding(.top, Space.l)
        }
    }

    @ViewBuilder private var assignmentsTab: some View {
        if let list = assignments {
            if list.isEmpty { LDashEmpty(text: "No assignments") }
            LazyVStack(spacing: Space.s) {
                ForEach(list) { a in LDashAssignmentCard(a: a, open: openAssignment) }
            }
        } else { LoadingBlock(height: 240) }
    }

    // ModuleList.jsx
    private var expandedModules: Set<Int> { Set(LDashJSON.decode(expandedRaw, as: [Int].self) ?? []) }

    @ViewBuilder private var modulesTab: some View {
        if let mods = modules {
            if mods.isEmpty { LDashEmpty(text: "No modules") }
            ForEach(mods) { m in moduleCard(m) }
        } else { LoadingBlock(height: 240) }
    }

    private func moduleCard(_ m: LModule) -> some View {
        let open = expandedModules.contains(m.id)
        return LDashList {
            Button {
                var s = expandedModules
                if open { s.remove(m.id) } else { s.insert(m.id) }
                withAnimation(Motion.standard) { expandedRaw = LDashJSON.encode(Array(s).sorted()) }
            } label: {
                HStack(spacing: Space.s) {
                    Text(m.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(m.items_completed_count ?? 0)/\(m.items_count ?? 0)").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            if open {
                VStack(spacing: 0) {
                    ForEach(m.items) { it in
                        Divider().overlay(Palette.line)
                        moduleItem(it)
                    }
                }
                .transition(.opacity)
            }
        }
        .sensoryFeedback(.selection, trigger: open)
    }

    @ViewBuilder private func moduleItem(_ it: LModule.Item) -> some View {
        if it.type == "SubHeader" {
            Text(it.title.uppercased()).font(Type_.label).tracking(0.5).foregroundStyle(Palette.text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.l).padding(.vertical, 10)
        } else {
            let done = it.completed?.value ?? false
            Button { tapModuleItem(it) } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(done ? Palette.ok : Palette.text3)
                    Image(systemName: moduleIcon(it.type)).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.text3)
                        .frame(width: 18)
                    Text(it.title).font(Type_.callout).foregroundStyle(done ? Palette.text2 : Palette.text)
                        .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.text3)
                }
                .padding(.leading, Space.l + 4).padding(.trailing, Space.l).padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
        }
    }

    /// ModuleList.handleItemClick: assignments and quizzes open natively here; everything else goes to the router.
    private func tapModuleItem(_ it: LModule.Item) {
        switch it.type {
        case "Assignment":
            if let id = it.content_id { openAssignment(id) }
        case "Quiz":
            if let q = it.content_id {
                if let a = assignments?.first(where: { $0.quiz_id == q }) { openAssignment(a.id) } else { openAssignment(q) }
            }
        default:
            onModuleItem(it)
        }
    }

    private func moduleIcon(_ t: String) -> String {
        switch t {
        case "Assignment": return "doc.text"
        case "Quiz": return "questionmark.circle"
        case "Discussion": return "bubble.left.and.bubble.right"
        case "Page": return "doc.richtext"
        case "File": return "paperclip"
        case "ExternalUrl": return "link"
        case "ExternalTool": return "wrench.and.screwdriver"
        default: return "doc"
        }
    }

    @ViewBuilder private var gradesTab: some View {
        if let g = grades {
            HStack {
                Spacer()
                Button { withAnimation(Motion.standard) { whatIf.toggle() } } label: {
                    Text(whatIf ? "What-If: ON" : "What-If Mode").font(Type_.callout.weight(.medium))
                        .foregroundStyle(whatIf ? Color(hex: 0xA59BF0) : Palette.text2)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(whatIf ? Color(hex: 0xA59BF0).opacity(0.15) : Palette.surface2,
                                    in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                .buttonStyle(PressScale(amount: 0.96))
                .sensoryFeedback(.selection, trigger: whatIf)
            }
            if whatIf {
                LDashWhatIf(grades: g)
            } else {
                if let p = g.weighted_percentage {
                    Card {
                        VStack(spacing: 4) {
                            Text("Overall").font(Type_.callout).foregroundStyle(Palette.text2)
                            Text("\(LDashFmt.n(p))%").font(.system(size: 28, weight: .bold).monospacedDigit()).foregroundStyle(LDashFmt.gradeColor(p))
                            if let wg = g.weighted_grade { Text(wg).font(Type_.callout).foregroundStyle(LDashFmt.gradeColor(p)) }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                ForEach(g.groups) { grp in
                    LDashGradeBar(label: grp.name, earned: grp.earned, possible: grp.possible, percentage: grp.percentage, weight: grp.weight)
                }
            }
        } else { LoadingBlock(height: 240) }
    }

    @ViewBuilder private var discussionsTab: some View {
        if let list = discussions {
            if list.isEmpty { LDashEmpty(text: "No discussions") }
            ForEach(list) { t in topicCard(t) }
        } else { LoadingBlock(height: 200) }
    }

    /// DiscussionTopicCard.jsx
    private func topicCard(_ t: LDiscussion) -> some View {
        Button { openDiscussion(courseId, t.id) } label: {
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Text([t.author_name, LDashFmt.ago(t.last_reply_at ?? t.posted_at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: Space.s)
                HStack(spacing: Space.s) {
                    if let n = t.discussion_subentry_count, n > 0 {
                        Text("\(n) \(n == 1 ? "reply" : "replies")").font(Type_.caption).foregroundStyle(Palette.text2)
                    }
                    if let u = t.unread_count, u > 0 {
                        Text("\(u)").font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.bg)
                            .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18)
                            .background(Palette.info, in: Capsule())
                    }
                }
            }
            .padding(Space.m + 2)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.985))
    }

    @ViewBuilder private func syllabusTab(_ c: LDashCourseDetail) -> some View {
        if let html = c.syllabus_body, !html.isEmpty {
            Card { CanvasHTML(html: html, open: { web = IdentifiedURL(url: $0) }) }
        } else {
            LDashEmpty(text: "No syllabus available")
        }
    }

    @ViewBuilder private var announcementsTab: some View {
        if let list = announcements {
            if list.isEmpty { LDashEmpty(text: "No announcements") }
            ForEach(list) { a in
                let lit = flash == a.id
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    Text([a.author_name, LTime.parse(a.posted_at).map { LDashFmt.monthDayYear.string(from: $0) }].compactMap { $0 }.joined(separator: " · "))
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    CanvasHTML(html: a.message ?? "", open: { web = IdentifiedURL(url: $0) }).padding(.top, 4)
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
                    .strokeBorder(lit ? Color(hex: 0xA59BF0).opacity(0.7) : Palette.line, lineWidth: lit ? 3 : 1))
                .id("ann-\(a.id)")
            }
        } else { LoadingBlock(height: 200) }
    }
}

// MARK: - What-If (components/WhatIfGrades.jsx)

struct LDashWhatIf: View {
    let grades: LCourseGrades
    @State private var texts: [Int: String] = [:]
    @FocusState private var focused: Int?
    private let purple = Color(hex: 0xA59BF0)

    private struct Calc { let id: Int; let name: String; let weight: Double?; let earned: Double; let possible: Double; let pct: Double? }

    private func hyp(_ id: Int) -> Double? {
        guard let t = texts[id]?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return Double(t.replacingOccurrences(of: ",", with: "."))
    }

    private var calc: [Calc] {
        grades.groups.map { g in
            var earned = 0.0, possible = 0.0
            for a in g.assignments where !a.isExcused {
                let pts = a.points_possible ?? 0
                let graded = a.sub_state == "graded" && a.score != nil
                if let h = hyp(a.id), pts > 0 { earned += h; possible += pts }
                else if graded, pts > 0, let s = a.score { earned += s; possible += pts }
            }
            let pct: Double? = possible > 0 ? (earned / possible * 100 * 100).rounded() / 100 : nil
            return Calc(id: g.id, name: g.name, weight: g.weight, earned: earned, possible: possible, pct: pct)
        }
    }

    private func overall(_ c: [Calc]) -> Double? {
        var sum = 0.0, wsum = 0.0
        for g in c { if let p = g.pct, let w = g.weight, w != 0 { sum += p * w; wsum += w } }
        return wsum > 0 ? (sum / wsum * 100).rounded() / 100 : nil
    }

    var body: some View {
        let c = calc
        let hasChanges = texts.values.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        VStack(alignment: .leading, spacing: Space.m) {
            if let o = overall(c) {
                VStack(spacing: 4) {
                    Text("What-If Grade").font(Type_.callout).foregroundStyle(Palette.text2)
                    Text("\(LDashFmt.n(o))%").font(.system(size: 28, weight: .bold).monospacedDigit()).foregroundStyle(LDashFmt.gradeColor(o))
                        .contentTransition(.numericText())
                    if hasChanges {
                        Button("Reset all") { withAnimation(Motion.standard) { texts = [:] }; focused = nil }
                            .font(Type_.caption).foregroundStyle(Palette.info).padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity).padding(Space.l)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
                    .strokeBorder(hasChanges ? purple : Palette.line, style: StrokeStyle(lineWidth: 1, dash: hasChanges ? [5, 4] : [])))
                .animation(Motion.standard, value: o)
            }
            ForEach(c, id: \.id) { g in
                LDashGradeBar(label: g.name, earned: g.earned, possible: g.possible, percentage: g.pct, weight: g.weight)
            }
            ForEach(grades.groups) { g in
                LDashSectionTitle(text: g.name).padding(.top, Space.s)
                VStack(spacing: 0) {
                    ForEach(g.assignments.filter { !$0.isExcused }) { a in
                        row(a)
                        Divider().overlay(Palette.line)
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
            }
        }
    }

    private func row(_ a: LAssignment) -> some View {
        let graded = a.sub_state == "graded" && a.score != nil
        let has = hyp(a.id) != nil || !(texts[a.id] ?? "").isEmpty
        return HStack(spacing: Space.s) {
            Text(a.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if graded && !has {
                Text(LDashFmt.n(a.score)).font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text2)
                    .frame(width: 56, alignment: .trailing)
            } else {
                TextField(graded ? LDashFmt.n(a.score) : "--", text: Binding(get: { texts[a.id] ?? "" }, set: { texts[a.id] = $0 }))
                    .keyboardType(.decimalPad)
                    .focused($focused, equals: a.id)
                    .multilineTextAlignment(.trailing)
                    .font(Type_.callout.monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, 6)
                    .frame(width: 56, height: 32)
                    .background(has ? purple.opacity(0.1) : Palette.surface2, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(has ? purple : Palette.line, style: StrokeStyle(lineWidth: 1, dash: has ? [4, 3] : [])))
            }
            Text("/ \(a.points_possible.flatMap { $0 > 0 ? LDashFmt.n($0) : nil } ?? "?")")
                .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 44, alignment: .leading)
        }
        .padding(.vertical, 6)
        .opacity((a.points_possible ?? 0) > 0 ? 1 : 0.5)
    }
}

// MARK: - Calendar (pages/Calendar.jsx)

struct LDashCalendarScreen: View {
    @ObservedObject var store: LearnStore
    let openAssignment: (Int) -> Void

    @State private var month: Date
    @AppStorage("learn.cal.selectedDate") private var selected = ""
    @State private var data: LCalendar?
    @State private var loading = false
    @State private var error: String?

    private static let dayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
    private let purple = Color(hex: 0xA59BF0)
    @Environment(\.appAccent) private var accent

    init(store: LearnStore, openAssignment: @escaping (Int) -> Void) {
        _store = ObservedObject(wrappedValue: store)
        self.openAssignment = openAssignment
        let m = Self.currentMonth
        _month = State(initialValue: m)
        _data = State(initialValue: store.kept(Self.path(for: m), as: LCalendar.self))   // last kept: draw at once
    }

    private var cal: Calendar { LTime.calendar }

    /// The first day of this month (the month the screen opens on).
    static var currentMonth: Date {
        let cal = LTime.calendar
        return cal.date(from: cal.dateComponents([.year, .month], from: LTime.now)) ?? LTime.now
    }

    /// The window loaded for a month: the month before through the month after.
    static func window(for month: Date) -> (Date, Date) {
        let cal = LTime.calendar
        let start = cal.date(byAdding: .month, value: -1, to: month) ?? month
        let end = (cal.date(byAdding: .month, value: 2, to: month) ?? month).addingTimeInterval(-1)
        return (start, end)
    }
    static func path(for month: Date) -> String {
        let w = window(for: month)
        return LearnStore.calendarPath(start: w.0, end: w.1)
    }

    private enum Entry: Identifiable {
        case assignment(LAssignment), event(LCalendar.Event)
        var id: String {
            switch self {
            case .assignment(let a): return "a\(a.id)"
            case .event(let e): return "e\(e.id)"
            }
        }
    }

    private var byDay: [String: [Entry]] {
        var m: [String: [Entry]] = [:]
        for a in data?.assignments ?? [] { if let d = a.due { m[LTime.key(d), default: []].append(.assignment(a)) } }
        for e in data?.events ?? [] { if let d = LTime.parse(e.start_at) { m[LTime.key(d), default: []].append(.event(e)) } }
        return m
    }

    var body: some View {
        let map = byDay
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                monthNav
                grid(map)
                if let error { Banner(tone: .bad, text: error) }
                dayList(map)
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: month) { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func load() async {
        let w = Self.window(for: month)
        let start = w.0, end = w.1
        if let k = store.kept(Self.path(for: month), as: LCalendar.self) { data = k }   // switched month: kept copy first
        loading = true
        defer { loading = false }
        do {
            let d = try await store.calendar(start: start, end: end)
            withAnimation(Motion.standard) { data = d; error = nil }
        } catch is CancellationError {
        } catch { self.error = LFmt.clean(error) }
    }

    private func shift(_ n: Int) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { month = cal.date(byAdding: .month, value: n, to: month) ?? month }
    }

    private var monthNav: some View {
        HStack {
            IconButton(symbol: "chevron.left", label: "Previous month") { shift(-1) }
            Spacer()
            HStack(spacing: Space.s) {
                Text(LTime.monthF.string(from: month)).font(Type_.title).foregroundStyle(Palette.text)
                    .contentTransition(.numericText())
                if loading { ProgressView().controlSize(.small).tint(Palette.text3) }
            }
            Spacer()
            IconButton(symbol: "chevron.right", label: "Next month") { shift(1) }
        }
    }

    private func heat(_ n: Int) -> Color {
        if n >= 6 { return Palette.bad.opacity(0.25) }
        if n >= 4 { return LDashFmt.gradeD.opacity(0.22) }
        if n >= 2 { return Palette.warn.opacity(0.16) }
        if n >= 1 { return Palette.info.opacity(0.12) }
        return .clear
    }

    private func grid(_ map: [String: [Entry]]) -> some View {
        let days = cal.range(of: .day, in: .month, for: month)?.count ?? 30
        let lead = (cal.component(.weekday, from: month) - 1 + 7) % 7
        let cells: [Date?] = Array(repeating: nil, count: lead) + (0..<days).map { cal.date(byAdding: .day, value: $0, to: month) }
        let today = LTime.key(LTime.now)
        return VStack(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(Self.dayNames, id: \.self) { d in
                    Text(d).font(.system(size: 11)).foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 2) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                    if let d { dayCell(d, items: map[LTime.key(d)] ?? [], today: today) }
                    else { Color.clear.frame(height: 46) }
                }
            }
        }
        .padding(Space.s)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .id(month)
        .transition(.opacity)
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { v in
            if abs(v.translation.width) > abs(v.translation.height), abs(v.translation.width) > 60 { shift(v.translation.width < 0 ? 1 : -1) }
        })
    }

    private func dayCell(_ d: Date, items: [Entry], today: String) -> some View {
        let k = LTime.key(d)
        let isToday = k == today
        let on = k == selected
        return Button { withAnimation(Motion.quick) { selected = k } } label: {
            VStack(spacing: 3) {
                Text("\(cal.component(.day, from: d))")
                    .font(.system(size: 15, weight: isToday ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(on ? Palette.bg : Palette.text)
                HStack(spacing: 2) {
                    ForEach(Array(items.prefix(3).enumerated()), id: \.offset) { _, it in
                        Circle().fill(dotColor(it, on: on)).frame(width: 4, height: 4)
                    }
                }
                .frame(height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                .fill(on ? accent : (isToday ? Palette.surface3 : heat(items.count))))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LDashFmt.longDay.string(from: d) + (items.isEmpty ? "" : ", \(items.count) item\(items.count == 1 ? "" : "s")"))
    }

    private func dotColor(_ e: Entry, on: Bool) -> Color {
        if on { return Palette.bg }
        if case .assignment = e { return Palette.info }
        return purple
    }

    @ViewBuilder private func dayList(_ map: [String: [Entry]]) -> some View {
        if !selected.isEmpty, let date = LTime.parse(selected) {
            let items = map[selected] ?? []
            LDashSectionTitle(text: LDashFmt.longDay.string(from: date))
            if items.isEmpty {
                LDashEmpty(text: data == nil && error == nil ? "Loading..." : "Nothing scheduled")
            } else {
                ForEach(items) { it in
                    switch it {
                    case .assignment(let a): LDashAssignmentCard(a: a, showCourse: true, open: openAssignment)
                    case .event(let e): eventCard(e)
                    }
                }
            }
        } else {
            VStack(spacing: Space.s) {
                Image(systemName: "calendar").font(.system(size: 30, weight: .light)).foregroundStyle(Palette.text3.opacity(0.6))
                Text("Select a date to see events").font(Type_.callout).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity).padding(.vertical, Space.xl)
        }
    }

    private func eventCard(_ e: LCalendar.Event) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(e.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
            Text(LDashFmt.dateTimeText(e.start_at) + (e.end_at != nil ? " - \(LDashFmt.dateTimeText(e.end_at))" : ""))
                .font(Type_.caption).foregroundStyle(Palette.text2)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(alignment: .leading) { Rectangle().fill(purple).frame(width: 3).padding(.vertical, Space.s) }
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}
