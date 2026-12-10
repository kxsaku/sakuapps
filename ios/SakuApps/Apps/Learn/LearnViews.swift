import SwiftUI
import SafariServices
import WebKit

// MARK: - Root

struct LearnRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.learn
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.gate == .open {
                LearnTabs(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .enterPin: PinEntry(appName: "SakuLearn", creating: false, numeric: false) { await store.submitPin($0, creating: false) }
                        case .createPin: PinEntry(appName: "SakuLearn", creating: true, numeric: false) { await store.submitPin($0, creating: true) }
                        case .unreachable(let m): UnreachableView(appName: "SakuLearn", message: m) { Task { await store.start() } }
                        default: ConnectingView()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            if store.gate.needsRetry { Task { await store.start() } }
            else if store.gate == .open { Task { await store.refresh() } }
        }
    }
}

enum LearnTab: Hashable { case today, courses, calendar, grades, inbox }

enum LearnRoute: Hashable {
    case assignment(Int)
    case course(Int)
    case courseAnnouncement(Int, Int)
    case conversation(Int, String)
    case quiz(Int, Int, Int?)
    case link(LWorkLink)
    case knowledge
    case humanizer
}

/// The AI writer opened full screen from an assignment.
struct LearnWriterTarget: Identifiable, Hashable {
    let id: Int
    let name: String?
    let type: String
}

struct LearnTabs: View {
    @ObservedObject var store: LearnStore
    let goHome: () -> Void
    @State private var tab: LearnTab
    @State private var paths: [LearnTab: [LearnRoute]]
    @State private var searchOpen = false
    @State private var settingsOpen = false
    @State private var settingsTab = "general"
    @State private var writer: LearnWriterTarget?
    @State private var lifecycle: LCourse?
    @State private var needsSetup = false
    @State private var safari: IdentifiedURL?
    @Environment(\.appAccent) private var accent
    @ObservedObject private var link = DeepLink.shared

    init(store: LearnStore, goHome: @escaping () -> Void) {
        _store = ObservedObject(wrappedValue: store)
        self.goHome = goHome
        // Back where the user left SakuLearn (same tab, same pages); demo screens and deep links override below.
        _tab = State(initialValue: Demo.isOn ? .today : store.savedTab)
        _paths = State(initialValue: Demo.isOn ? [:] : store.savedPaths)
    }

    var body: some View {
        TabView(selection: $tab) {
            stack(.today) {
                LDashTodayScreen(store: store, openAssignment: { push(.today, .assignment($0)) },
                                 openCourse: { push(.today, .course($0)) },
                                 openAnnouncement: { c, a in push(.today, .courseAnnouncement(c, a)) },
                                 openGrades: { tab = .grades })
                    .toolbar { rootToolbar(.today) }
            }
            .tabItem { Label("Today", systemImage: "sun.max") }.tag(LearnTab.today)
            stack(.courses) {
                LearnCourses(store: store, goHome: goHome)
            }
            .tabItem { Label("Courses", systemImage: "books.vertical") }.tag(LearnTab.courses)
            stack(.calendar) {
                LDashCalendarScreen(store: store, openAssignment: { push(.calendar, .assignment($0)) })
                    .toolbar { rootToolbar(.calendar) }
            }
            .tabItem { Label("Calendar", systemImage: "calendar") }.tag(LearnTab.calendar)
            stack(.grades) {
                LDashGradesScreen(store: store, openCourse: { push(.grades, .course($0)) },
                                  openAssignment: { push(.grades, .assignment($0)) })
                    .toolbar { rootToolbar(.grades) }
            }
            .tabItem { Label("Grades", systemImage: "chart.bar") }.tag(LearnTab.grades)
            stack(.inbox) {
                LMailInboxScreen(store: store)
                    .toolbar { rootToolbar(.inbox) }
            }
            .tabItem { Label("Inbox", systemImage: "tray") }.tag(LearnTab.inbox)
            .badge(store.unread)
        }
        .tint(accent)
        .overlay(alignment: .bottomTrailing) { LQuizJobsWidget(store: store).padding(.bottom, 56) }
        .sheet(isPresented: $searchOpen) { LearnSearch(store: store, open: { push(tab, $0) }) }
        .sheet(isPresented: $settingsOpen) { LSetSheet(store: store, tab: settingsTab) }
        .sheet(item: $lifecycle) { c in
            NavigationStack {
                LSetCourseLifecycle(store: store, course: c, onChanged: { Task { await store.refresh(force: true) } })
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { lifecycle = nil } } }
            }
            .presentationDragIndicator(.visible)
            .presentationBackground(Palette.bg)
        }
        .sheet(item: $safari) { SafariSheet(url: $0.url).ignoresSafeArea() }
        .fullScreenCover(item: $writer) { w in
            LWriterScreen(store: store, assignmentId: w.id, assignmentName: w.name, assignmentType: w.type,
                          onPosted: { Task { await store.refresh(force: true) } })
        }
        .fullScreenCover(isPresented: $needsSetup) {
            NavigationStack { LSetSetupScreen(store: store, onDone: { needsSetup = false; Task { await store.refresh(force: true) } }) }
        }
        .task {
            if !Demo.isOn, !store.setupChecked {
                let complete = await store.settingsSetupComplete()
                if complete == false { needsSetup = true } else if complete == true { store.setupChecked = true }
            }
        }
        .onAppear { followLink(); if Demo.isOn, let s = Demo.screen { openDemo(s) } }
        .onReceive(link.$pending) { _ in followLink() }
        .onChange(of: tab) { _, t in store.savedTab = t }
        .onChange(of: paths) { _, p in store.savedPaths = p }
    }

    /// sakuapps://learn/course/<c>/assignment/<a> or /course/<c> from a SakuLearn notification.
    private func followLink() {
        guard let p = link.take(.learn) else { return }
        if p.count >= 4, p[0] == "course", p[2] == "assignment", let a = Int(p[3]) { tab = .today; paths[.today] = [.assignment(a)] }
        else if p.count >= 2, p[0] == "course", let c = Int(p[1]) { tab = .courses; paths[.courses] = [.course(c)] }
    }

    @ToolbarContentBuilder
    private func rootToolbar(_ t: LearnTab) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { searchOpen = true } label: { Image(systemName: "magnifyingglass") }
                .accessibilityLabel("Search")
            Menu {
                Button { push(t, .knowledge) } label: { Label("Knowledge Base", systemImage: "brain") }
                Button { push(t, .humanizer) } label: { Label("Humanizer", systemImage: "wand.and.stars") }
                Divider()
                Button { settingsTab = "general"; settingsOpen = true } label: { Label("Settings", systemImage: "gearshape") }
            } label: { Image(systemName: "ellipsis.circle") }
            .accessibilityLabel("More")
        }
    }

    private func push(_ t: LearnTab, _ r: LearnRoute) {
        paths[t, default: []].append(r)
    }

    private func follow(_ t: LearnTab, _ l: LWorkLink) {
        switch l {
        case .external(let u): safari = IdentifiedURL(url: u)
        case .assignment(let id): push(t, .assignment(id))
        case .module(let c): push(t, .course(c))
        default: push(t, .link(l))
        }
    }

    private func moduleItem(_ t: LearnTab, course: Int, _ item: LModule.Item) {
        if let l = LWorkRouter.moduleItem(item, pageUrl: item.page_url, courseId: course, assignments: []) { follow(t, l) }
        else if let s = item.html_url, let u = URL(string: s) { safari = IdentifiedURL(url: u) }
    }

    private func takeQuiz(_ t: LearnTab) -> (Int, Int, Int) -> Void {
        { c, q, a in push(t, .quiz(c, q, a)) }
    }

    private func aiWrite(_ a: LWorkAssignment, _ kind: String) {
        writer = LearnWriterTarget(id: a.id, name: a.name, type: kind)
    }

    private func course(_ t: LearnTab, _ id: Int, highlight: Int? = nil) -> some View {
        LDashCourseScreen(store: store, courseId: id,
                          openAssignment: { push(t, .assignment($0)) },
                          openDiscussion: { c, d in push(t, .link(.discussion(courseId: c, topicId: d))) },
                          onModuleItem: { moduleItem(t, course: id, $0) },
                          onLifecycle: { lifecycle = $0 },
                          highlightAnnouncement: highlight)
    }

    private func stack<V: View>(_ t: LearnTab, @ViewBuilder _ v: () -> V) -> some View {
        NavigationStack(path: Binding(get: { paths[t] ?? [] }, set: { paths[t] = $0 })) {
            v().navigationDestination(for: LearnRoute.self) { r in destination(t, r) }
        }
    }

    @ViewBuilder
    private func destination(_ t: LearnTab, _ r: LearnRoute) -> some View {
        switch r {
        case .assignment(let id):
            LWorkAssignmentScreen(store: store, assignmentId: id, onTakeQuiz: takeQuiz(t),
                                  onAIWrite: { a, k in aiWrite(a, k) }, onCanvasLink: { follow(t, $0) })
        case .course(let id): course(t, id)
        case .courseAnnouncement(let c, let a): course(t, c, highlight: a)
        case .conversation(let id, let subject): LMailConversationScreen(store: store, id: id, title: subject)
        case .quiz(let c, let q, let a): LQuizScreen(store: store, courseId: c, quizId: q, assignmentId: a)
        case .link(let l):
            LWorkModuleItemDestination(store: store, link: l, onTakeQuiz: takeQuiz(t),
                                       onAIWrite: { a, k in aiWrite(a, k) }, onCanvasLink: { follow(t, $0) })
        case .knowledge: LKnowScreen(store: store)
        case .humanizer: LHumanizerScreen(store: store)
        }
    }

    /// CI screenshots: open the screen named by `-screen`.
    private func openDemo(_ s: String) {
        switch s {
        case "learn.assignment", "learn.work.assignment", "learn.work.study", "learn.work.summary":
            paths[.today] = [.assignment(9101)]
        case "learn.work.text": paths[.today] = [.assignment(9104)]
        case "learn.work.quiz", "learn.quiz.info": paths[.today] = [.assignment(9102)]
        case "learn.work.tool": paths[.today] = [.assignment(9140)]
        case "learn.work.graded-discussion": paths[.today] = [.assignment(9106)]
        case "learn.work.graded": paths[.today] = [.assignment(9120)]
        case "learn.work.thread": paths[.today] = [.link(.discussion(courseId: 501, topicId: 31))]
        case "learn.work.page", "learn.work.page-summary":
            paths[.today] = [.link(.page(courseId: 501, url: "reading-the-art-of-noticing"))]
        case "learn.work.file": paths[.today] = [.link(.file(courseId: 501, fileId: 7310))]
        case "learn.quiz", "learn.quiz.take", "learn.quiz.ai", "learn.quiz.ai.running":
            paths[.today] = [.quiz(502, 77, 9102)]
        case "learn.writer": writer = LearnWriterTarget(id: 9106, name: nil, type: "discussion")
        case "learn.writer.essay": writer = LearnWriterTarget(id: 9101, name: nil, type: "essay")
        case "learn.writer.start": writer = LearnWriterTarget(id: 9104, name: nil, type: "essay")
        case "learn.writer.processing": writer = LearnWriterTarget(id: 9108, name: nil, type: "discussion")
        case "learn.writer.input": writer = LearnWriterTarget(id: 9107, name: nil, type: "discussion")
        case "learn.writer.error": writer = LearnWriterTarget(id: 9105, name: nil, type: "discussion")
        case "learn.humanizer", "learn.humanizer.new": paths[.today] = [.humanizer]
        case "learn.know": paths[.today] = [.knowledge]
        case "learn.courses": tab = .courses
        case "learn.course", "learn.course2": tab = .courses; paths[.courses] = [.course(501)]
        case "learn.course.lifecycle": tab = .courses; paths[.courses] = [.course(480)]
        case "learn.calendar", "learn.calendar2": tab = .calendar
        case "learn.grades", "learn.grades2": tab = .grades
        case "learn.inbox", "learn.mail.inbox": tab = .inbox
        case "learn.mail.drafts": UserDefaults.standard.set("drafts", forKey: "learn.inbox.scope"); tab = .inbox
        case "learn.thread", "learn.mail.thread": tab = .inbox; paths[.inbox] = [.conversation(77, "Final project rubric")]
        case "learn.settings": settingsOpen = true
        case "learn.settings.data": settingsTab = "data"; settingsOpen = true
        case "learn.settings.about": settingsTab = "about"; settingsOpen = true
        case "learn.setup": needsSetup = true
        default: break
        }
    }
}

// MARK: - Today

struct LearnToday: View {
    @ObservedObject var store: LearnStore
    let goHome: () -> Void
    @State private var searchOpen = false
    @State private var settingsOpen = false
    @State private var showLocked = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if store.tokenExpired {
                    Banner(tone: .bad, text: "SakuLearn's Canvas sign-in has expired, so grades and due dates may be out of date. Update the token in SakuLearn on the web.")
                }
                if let e = store.dashboardError, store.dashboard == nil { Banner(tone: .bad, text: e) }
                if let d = store.dashboard {
                    summary(d)
                    if let f = store.forecast, !f.days.isEmpty { WorkloadStrip(forecast: f) }
                    if !store.missingItems.isEmpty {
                        section("Missing", tone: .bad, items: store.missingItems)
                    }
                    if store.buckets.isEmpty && store.missingItems.isEmpty {
                        Card {
                            Text("Nothing due").font(Type_.headline).foregroundStyle(Palette.text)
                            Text("No open assignments in your active courses.").font(Type_.callout).foregroundStyle(Palette.text3)
                        }
                    }
                    ForEach(store.buckets) { b in section(b.title, tone: b.tone, items: b.items) }
                    if !store.lockedItems.isEmpty { lockedCard }
                    activity(d)
                } else if store.dashboardError == nil {
                    LoadingBlock(height: 96)
                    LoadingBlock(height: 220)
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable { await store.refresh(force: true) }
        .navigationTitle("Today")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { searchOpen = true } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search")
                Button { settingsOpen = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
            }
        }
        .sheet(isPresented: $searchOpen) { LearnSearch(store: store) }
        .sheet(isPresented: $settingsOpen) { LearnSettings(store: store) }
    }

    private func summary(_ d: LDashboard) -> some View {
        HStack(spacing: Space.s) {
            StatBox(value: "\(store.count("today"))", label: "Due today", tone: store.count("today") > 0 ? .warn : .neutral)
            StatBox(value: "\(store.count("today") + store.count("tomorrow") + store.count("this_week"))", label: "This week", tone: .neutral)
            StatBox(value: "\(store.missingItems.count + store.count("overdue"))", label: "Missing", tone: store.missingItems.count + store.count("overdue") > 0 ? .bad : .neutral)
            StatBox(value: LFmt.gpa(d.gpa?.gpa), label: "Term GPA", tone: .neutral)
        }
    }

    private func section(_ title: String, tone: Tone, items: [LAssignment]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                if tone != .neutral { Circle().fill(tone.color).frame(width: 7, height: 7) }
                SectionLabel(text: title)
                Text("\(items.count)").font(Type_.label).foregroundStyle(Palette.text3)
            }
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, a in
                    if i > 0 { Divider().overlay(Palette.line).padding(.leading, Space.l + 10) }
                    NavigationLink(value: LearnRoute.assignment(a.id)) {
                        AssignmentRow(a: a, course: store.course(a.course_id))
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
    }

    private var lockedCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button {
                withAnimation(Motion.standard) { showLocked.toggle() }
            } label: {
                HStack {
                    SectionLabel(text: "Closed · can't be turned in")
                    Text("\(store.lockedItems.count)").font(Type_.label).foregroundStyle(Palette.text3)
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.text3).rotationEffect(.degrees(showLocked ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if showLocked {
                VStack(spacing: 0) {
                    ForEach(store.lockedItems) { a in
                        NavigationLink(value: LearnRoute.assignment(a.id)) { AssignmentRow(a: a, course: store.course(a.course_id)) }
                            .buttonStyle(RowPressStyle())
                    }
                }
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder private func activity(_ d: LDashboard) -> some View {
        let items = Array((d.activity ?? []).prefix(8))
        if !items.isEmpty {
            Card {
                SectionLabel(text: "Recent")
                ForEach(items, id: \.key) { a in
                    HStack(alignment: .top, spacing: Space.m) {
                        Image(systemName: a.type == "graded" ? "checkmark.seal" : "megaphone")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(a.type == "graded" ? Palette.ok : Palette.info)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.title).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                            Text([store.course(a.course_id)?.shortCode ?? a.course_name, LTime.ago(a.timestamp)]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        Spacer(minLength: Space.s)
                        if a.type == "graded", let s = a.score, let p = a.points_possible, p > 0 {
                            Text("\(LFmt.num(s))/\(LFmt.num(p))").font(Type_.callout.weight(.semibold).monospacedDigit())
                                .foregroundStyle(s / p >= 0.7 ? Palette.ok : Palette.warn)
                        }
                    }
                }
            }
        }
    }
}

struct StatBox: View {
    let value: String
    let label: String
    var tone: Tone = .neutral
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundStyle(tone == .neutral ? Palette.text : tone.color)
                .contentTransition(.numericText())
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// Next 14 days as bars; height = estimated hours, colour = load.
struct WorkloadStrip: View {
    let forecast: LForecast
    @State private var picked: String?

    private var days: [LForecast.Day] { Array(forecast.days.prefix(14)) }
    private var maxHours: Double { max(1, days.map { $0.total_hours ?? 0 }.max() ?? 1) }

    var body: some View {
        Card {
            HStack {
                SectionLabel(text: "Workload · next two weeks")
                Spacer()
                if let s = forecast.this_week_summary, let h = s.hours {
                    Text("~\(LFmt.num((h * 2).rounded() / 2)) h this week").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(days, id: \.date) { d in
                    let h = d.total_hours ?? 0
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(color(d.intensity).opacity(picked == nil || picked == d.date ? 1 : 0.35))
                            .frame(height: max(4, CGFloat(h / maxHours) * 58))
                        Text(String((d.day_name ?? " ").prefix(1)))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(LTime.key(LTime.now) == d.date ? Palette.text : Palette.text3)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(Motion.quick) { picked = picked == d.date ? nil : d.date } }
                }
            }
            .frame(height: 76, alignment: .bottom)
            if let p = picked, let d = days.first(where: { $0.date == p }) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(LTime.dayF.string(from: LTime.parse(d.date) ?? LTime.now) + (d.assignments.isEmpty ? " · nothing due" : ""))
                        .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                    ForEach(d.assignments, id: \.id) { a in
                        HStack {
                            Text(a.name).font(Type_.caption).foregroundStyle(Palette.text).lineLimit(1)
                            Spacer()
                            if let h = a.estimated_hours { Text("~\(LFmt.num(h)) h").font(Type_.caption).foregroundStyle(Palette.text3) }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .sensoryFeedback(.selection, trigger: picked)
    }

    private func color(_ i: String?) -> Color {
        switch i {
        case "heavy", "high", "extreme": return Palette.bad
        case "moderate", "medium": return Palette.warn
        case "light", "low": return Palette.ok
        default: return Palette.lineStrong
        }
    }
}

struct AssignmentRow: View {
    let a: LAssignment
    let course: LCourse?
    var showCourse = true
    var body: some View {
        HStack(spacing: Space.m) {
            RoundedRectangle(cornerRadius: 2).fill(LColor.of(a.course_id)).frame(width: 3, height: 36)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                    Text(a.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Text(subtitle).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            if let st = a.statusText { Pill(text: st.0, tone: st.1) }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch a.kind {
        case .quiz: return "checklist"
        case .discussion: return "bubble.left.and.bubble.right"
        case .tool: return "puzzlepiece.extension"
        case .submit: return "doc.text"
        case .other: return "circle.dashed"
        }
    }
    private var subtitle: String {
        var parts: [String] = []
        if showCourse { parts.append(course?.shortCode ?? a.course_code ?? a.course_name ?? "") }
        parts.append(LTime.due(a.due))
        if let p = a.points_possible, p > 0 { parts.append("\(LFmt.num(p)) pts") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Assignment

struct AssignmentPage: View {
    @ObservedObject var store: LearnStore
    let id: Int
    @State private var a: LAssignment?
    @State private var error: String?
    @State private var web: IdentifiedURL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let a {
                    header(a)
                    if a.isLocked, let why = a.lock_explanation, !why.isEmpty {
                        Banner(tone: .warn, text: LFmt.plain(why))
                    }
                    scoreCard(a)
                    if let url = a.html_url.flatMap({ URL(string: $0) }) {
                        Button { web = IdentifiedURL(url: url) } label: {
                            Label(openTitle(a), systemImage: "arrow.up.forward.square")
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        Text(openNote(a)).font(Type_.caption).foregroundStyle(Palette.text3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let html = a.description, !LFmt.plain(html).isEmpty {
                        Card {
                            SectionLabel(text: "Instructions")
                            CanvasHTML(html: html, open: { web = IdentifiedURL(url: $0) })
                        }
                    }
                    rubric(a)
                    comments(a)
                } else if let error {
                    Banner(tone: .bad, text: error)
                    Button("Try again") { Task { await load() } }.buttonStyle(SecondaryButtonStyle())
                } else {
                    LoadingBlock(height: 120); LoadingBlock(height: 240)
                }
            }
            .padding(Space.l)
            .padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle(a?.name ?? "Assignment")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }

    private func load() async {
        do { let x = try await store.assignment(id); withAnimation(Motion.standard) { a = x; error = nil } }
        catch is CancellationError {}
        catch { self.error = LFmt.clean(error) }
    }

    private func header(_ a: LAssignment) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 6) {
                Circle().fill(LColor.of(a.course_id)).frame(width: 8, height: 8)
                Text(store.course(a.course_id)?.shortName ?? a.course_name ?? "").font(Type_.caption.weight(.semibold))
                    .foregroundStyle(Palette.text2).lineLimit(1)
            }
            Text(a.name).font(Type_.title).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Space.s) {
                Pill(text: LTime.due(a.due), tone: dueTone(a))
                if let p = a.points_possible, p > 0 { Pill(text: "\(LFmt.num(p)) points") }
                if let st = a.statusText { Pill(text: st.0, tone: st.1) }
            }
        }
    }

    private func dueTone(_ a: LAssignment) -> Tone {
        guard let d = a.due else { return .neutral }
        if a.sub_state == "submitted" || a.sub_state == "graded" { return .neutral }
        let h = d.timeIntervalSince(LTime.now) / 3600
        if h < 0 { return .bad }
        if h < 24 { return .warn }
        return .neutral
    }

    @ViewBuilder private func scoreCard(_ a: LAssignment) -> some View {
        if let s = a.score, let p = a.points_possible, p > 0 {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(LFmt.num(s)).font(.system(size: 34, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text)
                    Text("/ \(LFmt.num(p))").font(Type_.headline).foregroundStyle(Palette.text3)
                    Spacer()
                    Text(String(format: "%.0f%%", s / p * 100)).font(Type_.headline.monospacedDigit())
                        .foregroundStyle(s / p >= 0.7 ? Palette.ok : Palette.warn)
                }
                ProgressView(value: min(1, s / p)).tint(s / p >= 0.7 ? Palette.ok : Palette.warn)
                if let g = a.graded_at { Text("Graded \(LTime.ago(g))").font(Type_.caption).foregroundStyle(Palette.text3) }
            }
        } else if let sub = a.submitted_at {
            Card {
                Label("Submitted \(LTime.due(LTime.parse(sub)).lowercased())", systemImage: "checkmark.circle")
                    .font(Type_.callout).foregroundStyle(Palette.text)
            }
        }
    }

    @ViewBuilder private func rubric(_ a: LAssignment) -> some View {
        let rows: [LRubric] = (a.rubric_json?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([LRubric].self, from: $0) } ?? []
        if !rows.isEmpty {
            Card {
                SectionLabel(text: "Rubric")
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.description ?? "").font(Type_.callout).foregroundStyle(Palette.text)
                            if let l = r.long_description, !LFmt.plain(l).isEmpty {
                                Text(LFmt.plain(l)).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(4)
                            }
                        }
                        Spacer()
                        if let p = r.points { Text("\(LFmt.num(p)) pts").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func comments(_ a: LAssignment) -> some View {
        let rows: [LComment] = (a.submission_comments_json?.data(using: .utf8)).flatMap { try? JSONDecoder().decode([LComment].self, from: $0) } ?? []
        if !rows.isEmpty {
            Card {
                SectionLabel(text: "Comments")
                ForEach(Array(rows.enumerated()), id: \.offset) { _, c in
                    VStack(alignment: .leading, spacing: 3) {
                        Text([c.author_name, LTime.ago(c.created_at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                        Text(c.comment ?? "").font(Type_.callout).foregroundStyle(Palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func openTitle(_ a: LAssignment) -> String {
        switch a.kind {
        case .quiz: return "Open the quiz on Canvas"
        case .discussion: return "Open the discussion on Canvas"
        case .tool: return "Open the activity on Canvas"
        case .submit: return a.sub_state == "graded" || a.sub_state == "submitted" ? "View on Canvas" : "Turn in on Canvas"
        case .other: return "View on Canvas"
        }
    }
    private func openNote(_ a: LAssignment) -> String {
        "Opens Canvas itself. Nothing is sent from SakuApps: anything you turn in, post or start happens on Canvas, where you see it first."
    }
}

// MARK: - Shared web pieces

struct IdentifiedURL: Identifiable { let url: URL; var id: String { url.absoluteString } }

struct SafariSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let c = SFSafariViewController.Configuration()
        c.barCollapsingEnabled = true
        let v = SFSafariViewController(url: url, configuration: c)
        v.preferredControlTintColor = UIColor(Palette.text)
        v.preferredBarTintColor = UIColor(Palette.bg)
        v.dismissButtonStyle = .close
        return v
    }
    func updateUIViewController(_ v: SFSafariViewController, context: Context) {}
}

/// Canvas HTML shown read-only: no JavaScript, no cookies kept, links open in Safari. Sizes itself to its content.
struct CanvasHTML: View {
    let html: String
    let open: (URL) -> Void
    @State private var height: CGFloat = 60

    var body: some View {
        HTMLBox(html: html, height: $height, open: open)
            .frame(height: height)
    }
}

private struct HTMLBox: UIViewRepresentable {
    let html: String
    @Binding var height: CGFloat
    let open: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        cfg.defaultWebpagePreferences.allowsContentJavaScript = false
        let v = WKWebView(frame: .zero, configuration: cfg)
        v.isOpaque = false
        v.backgroundColor = .clear
        v.scrollView.backgroundColor = .clear
        v.scrollView.isScrollEnabled = false
        v.navigationDelegate = context.coordinator
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        v.loadHTMLString(Self.page(html), baseURL: nil)
    }

    static func page(_ body: String) -> String {
        """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: dark; }
        body { margin:0; font: 16px/1.5 -apple-system, system-ui; color:#EFF0F3; background:transparent; word-wrap:break-word; }
        a { color:#9FC3FF; } img, video, iframe { max-width:100%; height:auto; border-radius:8px; }
        table { border-collapse:collapse; max-width:100%; display:block; overflow-x:auto; }
        td, th { border:1px solid #2B2E34; padding:6px; }
        p:first-child { margin-top:0 } p:last-child { margin-bottom:0 }
        html, body { color:#EFF0F3 !important; }
        body * { color: inherit !important; background-color: transparent !important; }
        a, a * { color:#9FC3FF !important; }
        </style></head><body>\(body)</body></html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: HTMLBox
        var loaded: String?
        init(_ p: HTMLBox) { parent = p }

        func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
            // JS is off for the page, but evaluateJavaScript from the app still works.
            w.evaluateJavaScript("document.body.scrollHeight") { [weak self] r, _ in
                if let n = r as? NSNumber { let h = CGFloat(truncating: n)
                    DispatchQueue.main.async { self?.parent.height = max(20, h + 4) }
                }
            }
        }

        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if a.navigationType == .linkActivated, let u = a.request.url, u.scheme == "https" || u.scheme == "http" {
                parent.open(u)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(a.navigationType == .other ? .allow : .cancel)
        }
    }
}
