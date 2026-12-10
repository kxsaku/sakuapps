import SwiftUI

// MARK: - Courses

struct LearnCourses: View {
    @ObservedObject var store: LearnStore
    let goHome: () -> Void
    @State private var showPast = false

    private var current: [LCourse] { store.courses.filter { $0.isActive && !$0.isService } }
    private var other: [LCourse] { store.courses.filter { $0.isActive && $0.isService } }
    private var past: [LCourse] { store.courses.filter { !$0.isActive && $0.status != "hidden" } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if store.dashboard == nil { LoadingBlock(height: 200) }
                if !current.isEmpty {
                    SectionLabel(text: "This term")
                    ForEach(current) { c in
                        NavigationLink(value: LearnRoute.course(c.id)) { CourseCard(course: c, open: openCount(c)) }
                            .buttonStyle(PressScale(amount: 0.98))
                    }
                }
                if !other.isEmpty {
                    SectionLabel(text: "Other").padding(.top, Space.s)
                    VStack(spacing: 0) {
                        ForEach(other) { c in
                            NavigationLink(value: LearnRoute.course(c.id)) { simpleRow(c) }.buttonStyle(RowPressStyle())
                        }
                    }
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                }
                if !past.isEmpty {
                    Button { withAnimation(Motion.standard) { showPast.toggle() } } label: {
                        HStack {
                            SectionLabel(text: "Completed courses")
                            Text("\(past.count)").font(Type_.label).foregroundStyle(Palette.text3)
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.text3).rotationEffect(.degrees(showPast ? 180 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, Space.s)
                    if showPast {
                        VStack(spacing: 0) {
                            ForEach(past) { c in
                                NavigationLink(value: LearnRoute.course(c.id)) { simpleRow(c) }.buttonStyle(RowPressStyle())
                            }
                        }
                        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                        .transition(.opacity)
                    }
                }
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable { await store.refresh(force: true) }
        .navigationTitle("Courses")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
    }

    private func openCount(_ c: LCourse) -> Int {
        guard let d = store.dashboard else { return 0 }
        return ["overdue", "today", "tomorrow", "this_week"].reduce(0) { n, k in
            n + (d.grouped_upcoming[k] ?? []).filter { $0.course_id == c.id }.count
        }
    }

    private func simpleRow(_ c: LCourse) -> some View {
        HStack(spacing: Space.m) {
            Circle().fill(LColor.of(c.id)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.shortName).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                Text([c.shortCode, c.term_name].compactMap { $0 }.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer()
            if let s = c.current_score {
                Text(c.current_grade ?? LFmt.letter(s) ?? "").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text2)
            }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .contentShape(Rectangle())
    }
}

struct CourseCard: View {
    let course: LCourse
    let open: Int
    var body: some View {
        let tint = LColor.of(course.id)
        HStack(spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(course.shortCode).font(Type_.caption.weight(.semibold)).foregroundStyle(tint)
                Text(course.shortName).font(Type_.headline).foregroundStyle(Palette.text).lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(open == 0 ? "Nothing due this week" : "\(open) due this week")
                    .font(Type_.caption).foregroundStyle(open == 0 ? Palette.text3 : Palette.warn)
            }
            Spacer(minLength: Space.s)
            GradeRing(score: course.current_score, letter: course.current_grade, tint: tint)
        }
        .padding(Space.l)
        .background {
            ZStack(alignment: .leading) {
                Palette.surface1
                LinearGradient(colors: [tint.opacity(0.16), .clear], startPoint: .leading, endPoint: .trailing)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

struct GradeRing: View {
    let score: Double?
    let letter: String?
    var tint: Color = Palette.info
    var size: CGFloat = 62
    @State private var shown = false
    var body: some View {
        ZStack {
            Circle().stroke(Palette.surface3, lineWidth: 6)
            Circle().trim(from: 0, to: shown ? min(1, (score ?? 0) / 100) : 0)
                .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(score == nil ? "–" : (letter ?? LFmt.letter(score) ?? "")).font(.system(size: 17, weight: .bold)).foregroundStyle(Palette.text)
                if let s = score { Text(String(format: "%.1f", s)).font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(Palette.text3) }
            }
        }
        .frame(width: size, height: size)
        .onAppear { withAnimation(.easeOut(duration: Demo.isOn ? 0 : 0.8)) { shown = true } }
        .accessibilityLabel(score.map { String(format: "Grade %.1f percent", $0) } ?? "No grades yet")
    }
}

// MARK: - Course

struct CoursePage: View {
    @ObservedObject var store: LearnStore
    let id: Int
    enum Section: String, CaseIterable { case work = "Work", grades = "Grades", modules = "Modules", news = "News", talk = "Discussions" }
    @State private var section: Section = .work
    @State private var assignments: [LAssignment]?
    @State private var grades: LCourseGrades?
    @State private var modules: [LModule]?
    @State private var news: [LAnnouncement]?
    @State private var talk: [LDiscussion]?
    @State private var error: String?
    @State private var web: IdentifiedURL?
    @State private var reading: LAnnouncement?

    private var course: LCourse? { store.course(id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let c = course {
                    HStack(spacing: Space.l) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.shortCode).font(Type_.caption.weight(.semibold)).foregroundStyle(LColor.of(c.id))
                            Text(c.shortName).font(Type_.title).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                            if let t = c.term_name { Text(t).font(Type_.caption).foregroundStyle(Palette.text3) }
                        }
                        Spacer()
                        GradeRing(score: c.current_score, letter: c.current_grade, tint: LColor.of(c.id), size: 70)
                    }
                }
                Picker("", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let error { Banner(tone: .bad, text: error) }
                content
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle(course?.shortCode ?? "Course")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: section) { await load() }
        .refreshable { await load(force: true) }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
        .sheet(item: $reading) { a in AnnouncementSheet(a: a, open: { web = IdentifiedURL(url: $0) }) }
        .sensoryFeedback(.selection, trigger: section)
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .work: work
        case .grades: gradesView
        case .modules: modulesView
        case .news: newsView
        case .talk: talkView
        }
    }

    private func load(force: Bool = false) async {
        do {
            switch section {
            case .work: if force || assignments == nil { assignments = try await store.courseAssignments(id) }
            case .grades: if force || grades == nil { grades = try await store.courseGrades(id) }
            case .modules: if force || modules == nil { modules = try await store.modules(id) }
            case .news: if force || news == nil { news = try await store.announcements(id) }
            case .talk: if force || talk == nil { talk = try await store.discussions(id) }
            }
            error = nil
        } catch is CancellationError {
        } catch { self.error = LFmt.clean(error) }
    }

    // Work: upcoming first (soonest), then past (newest), then undated.
    @ViewBuilder private var work: some View {
        if let list = assignments {
            let now = LTime.now
            let upcoming = list.filter { ($0.due ?? .distantPast) >= now }.sorted { ($0.due ?? now) < ($1.due ?? now) }
            let pastItems = list.filter { $0.due != nil && $0.due! < now }.sorted { $0.due! > $1.due! }
            let undated = list.filter { $0.due == nil }
            if list.isEmpty { EmptyNote(text: "No assignments in this course.") }
            group("Coming up", upcoming)
            group("Past", pastItems)
            group("No due date", undated)
        } else { LoadingBlock(height: 240) }
    }

    @ViewBuilder private func group(_ title: String, _ items: [LAssignment]) -> some View {
        if !items.isEmpty {
            SectionLabel(text: "\(title) · \(items.count)")
            VStack(spacing: 0) {
                ForEach(items) { a in
                    NavigationLink(value: LearnRoute.assignment(a.id)) { AssignmentRow(a: a, course: course, showCourse: false) }
                        .buttonStyle(RowPressStyle())
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
    }

    @ViewBuilder private var gradesView: some View {
        if let g = grades {
            Card {
                HStack(alignment: .firstTextBaseline) {
                    Text(LFmt.pct(g.weighted_percentage ?? g.canvas_score)).font(.system(size: 30, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text)
                    Text(g.weighted_grade ?? g.canvas_grade ?? LFmt.letter(g.weighted_percentage ?? g.canvas_score) ?? "")
                        .font(Type_.title).foregroundStyle(Palette.text2)
                    Spacer()
                    Pill(text: g.grade_source == "estimate" ? "Estimate" : "From Canvas", tone: g.grade_source == "estimate" ? .warn : .neutral)
                }
                Text("Counts graded work only, the way Canvas does.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            ForEach(g.groups) { grp in
                Card {
                    HStack {
                        Text(grp.name).font(Type_.headline).foregroundStyle(Palette.text)
                        Spacer()
                        if let w = grp.weight, w > 0 { Text("\(LFmt.num(w))% of grade").font(Type_.caption).foregroundStyle(Palette.text3) }
                    }
                    if let p = grp.percentage {
                        HStack {
                            ProgressView(value: min(1, p / 100)).tint(p >= 70 ? Palette.ok : Palette.warn)
                            Text(LFmt.pct(p)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
                        }
                    }
                    ForEach(grp.assignments) { a in
                        NavigationLink(value: LearnRoute.assignment(a.id)) {
                            HStack {
                                Text(a.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                                Spacer()
                                if let s = a.score, let pp = a.points_possible {
                                    Text("\(LFmt.num(s)) / \(LFmt.num(pp))").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text2)
                                } else if let pp = a.points_possible, pp > 0 {
                                    Text("– / \(LFmt.num(pp))").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text3)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        } else { LoadingBlock(height: 240) }
    }

    @ViewBuilder private var modulesView: some View {
        if let mods = modules {
            if mods.isEmpty { EmptyNote(text: "No modules.") }
            ForEach(mods) { m in ModuleCard(module: m, store: store, open: { web = IdentifiedURL(url: $0) }) }
        } else { LoadingBlock(height: 240) }
    }

    @ViewBuilder private var newsView: some View {
        if let list = news {
            if list.isEmpty { EmptyNote(text: "No announcements.") }
            VStack(spacing: 0) {
                ForEach(list) { a in
                    Button { reading = a } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(a.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                            Text(LFmt.plain(a.message)).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2).multilineTextAlignment(.leading)
                            Text([a.author_name, LTime.ago(a.posted_at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        } else { LoadingBlock(height: 240) }
    }

    @ViewBuilder private var talkView: some View {
        if let list = talk {
            if list.isEmpty { EmptyNote(text: "No discussions.") }
            VStack(spacing: 0) {
                ForEach(list) { t in
                    Button {
                        if let u = store.canvas("courses/\(id)/discussion_topics/\(t.id)") { web = IdentifiedURL(url: u) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                                Text("\(t.discussion_subentry_count ?? 0) replies · \(LTime.ago(t.last_reply_at ?? t.posted_at))")
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer()
                            if let u = t.unread_count, u > 0 { Pill(text: "\(u) new", tone: .info) }
                            Image(systemName: "arrow.up.forward").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                        }
                        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            Text("Discussions open on Canvas, where you read and reply.").font(Type_.caption).foregroundStyle(Palette.text3)
        } else { LoadingBlock(height: 240) }
    }
}

struct ModuleCard: View {
    let module: LModule
    let store: LearnStore
    let open: (URL) -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.standard) { expanded.toggle() } } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(module.name).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                        if let n = module.items_count, n > 0 {
                            Text("\(module.items_completed_count ?? 0) of \(n) done").font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(Space.l)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(module.items) { it in item(it) }
                    .transition(.opacity)
            }
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    @ViewBuilder private func item(_ it: LModule.Item) -> some View {
        if it.type == "SubHeader" {
            Text(it.title.uppercased()).font(Type_.label).tracking(0.6).foregroundStyle(Palette.text3)
                .padding(.horizontal, Space.l).padding(.top, Space.s).padding(.bottom, 4)
        } else if it.type == "Assignment", let aid = it.content_id {
            NavigationLink(value: LearnRoute.assignment(aid)) { row(it) }.buttonStyle(RowPressStyle())
        } else {
            Button {
                if let s = it.external_url ?? it.html_url, let u = URL(string: s) { open(u) }
            } label: { row(it) }
            .buttonStyle(RowPressStyle())
        }
    }

    private func row(_ it: LModule.Item) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: icon(it.type)).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text3).frame(width: 18)
            Text(it.title).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.leading)
            Spacer()
            if it.completed?.value == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.ok) }
        }
        .padding(.horizontal, Space.l).padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func icon(_ t: String) -> String {
        switch t {
        case "Assignment": return "doc.text"
        case "Quiz": return "checklist"
        case "Page": return "doc.richtext"
        case "Discussion": return "bubble.left.and.bubble.right"
        case "File": return "paperclip"
        case "ExternalUrl": return "link"
        case "ExternalTool": return "puzzlepiece.extension"
        default: return "circle"
        }
    }
}

struct AnnouncementSheet: View {
    let a: LAnnouncement
    let open: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text(a.title).font(Type_.title).foregroundStyle(Palette.text)
                    Text([a.author_name, a.course_name, LTime.ago(a.posted_at)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    CanvasHTML(html: a.message ?? "", open: { u in dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { open(u) } })
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
    }
}

// MARK: - Calendar

struct LearnCalendar: View {
    @ObservedObject var store: LearnStore
    let goHome: () -> Void
    @State private var month: Date = LTime.calendar.date(from: LTime.calendar.dateComponents([.year, .month], from: LTime.now))!
    @State private var selected: String = LTime.key(LTime.now)
    @State private var data: LCalendar?
    @State private var error: String?

    private var cal: Calendar { LTime.calendar }

    /// Day key -> assignments due that Pacific day.
    private var byDay: [String: [LAssignment]] {
        var m: [String: [LAssignment]] = [:]
        for a in data?.assignments ?? [] { if let d = a.due { m[LTime.key(d), default: []].append(a) } }
        return m
    }
    private var eventsByDay: [String: [LCalendar.Event]] {
        var m: [String: [LCalendar.Event]] = [:]
        for e in data?.events ?? [] { if let d = LTime.parse(e.start_at) { m[LTime.key(d), default: []].append(e) } }
        return m
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                monthHeader
                grid
                if let error { Banner(tone: .bad, text: error) }
                dayList
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Today") {
                    withAnimation(Motion.standard) {
                        month = cal.date(from: cal.dateComponents([.year, .month], from: LTime.now))!
                        selected = LTime.key(LTime.now)
                    }
                }
            }
        }
        .task(id: month) { await load() }
        .refreshable { await load() }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func load() async {
        let end = cal.date(byAdding: .month, value: 1, to: month)!
        do { let d = try await store.calendar(start: month, end: end); withAnimation(Motion.standard) { data = d; error = nil } }
        catch is CancellationError {}
        catch { self.error = LFmt.clean(error) }
    }

    private var monthHeader: some View {
        HStack {
            Text(LTime.monthF.string(from: month)).font(Type_.title).foregroundStyle(Palette.text)
                .contentTransition(.numericText())
            Spacer()
            HStack(spacing: Space.s) {
                IconButton(symbol: "chevron.left", label: "Previous month") { shift(-1) }
                IconButton(symbol: "chevron.right", label: "Next month") { shift(1) }
            }
        }
    }

    private func shift(_ n: Int) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.86)) { month = cal.date(byAdding: .month, value: n, to: month)! }
    }

    private var grid: some View {
        let first = month
        let days = cal.range(of: .day, in: .month, for: first)!.count
        let lead = (cal.component(.weekday, from: first) - cal.firstWeekday + 7) % 7
        let cells: [Date?] = Array(repeating: nil, count: lead) + (0..<days).map { cal.date(byAdding: .day, value: $0, to: first) }
        let today = LTime.key(LTime.now)
        let symbols = ["S", "M", "T", "W", "T", "F", "S"]
        return VStack(spacing: Space.s) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[i]).font(Type_.micro).foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, d in
                    if let d {
                        let k = LTime.key(d)
                        let due = byDay[k] ?? []
                        let on = k == selected
                        Button { withAnimation(Motion.quick) { selected = k } } label: {
                            VStack(spacing: 4) {
                                Text("\(cal.component(.day, from: d))")
                                    .font(.system(size: 15, weight: k == today ? .bold : .regular).monospacedDigit())
                                    .foregroundStyle(on ? Palette.bg : (k == today ? Palette.text : Palette.text2))
                                HStack(spacing: 2) {
                                    ForEach(Array(due.prefix(3).enumerated()), id: \.offset) { _, a in
                                        Circle().fill(on ? Palette.bg : LColor.of(a.course_id)).frame(width: 4, height: 4)
                                    }
                                    if due.isEmpty && !(eventsByDay[k] ?? []).isEmpty {
                                        Circle().stroke(on ? Palette.bg : Palette.text3, lineWidth: 1).frame(width: 4, height: 4)
                                    }
                                }
                                .frame(height: 4)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background {
                                if on { RoundedRectangle(cornerRadius: Radius.s, style: .continuous).fill(Palette.text) }
                                else if k == today { RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1) }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        Color.clear.frame(height: 44)
                    }
                }
            }
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .id(month)
        .transition(.opacity)
    }

    @ViewBuilder private var dayList: some View {
        let items = (byDay[selected] ?? []).sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        let events = eventsByDay[selected] ?? []
        let date = LTime.parse(selected) ?? LTime.now
        SectionLabel(text: LTime.dayF.string(from: date))
        if data == nil && error == nil {
            LoadingBlock(height: 100)
        } else if items.isEmpty && events.isEmpty {
            EmptyNote(text: "Nothing due.")
        } else {
            VStack(spacing: 0) {
                ForEach(items) { a in
                    NavigationLink(value: LearnRoute.assignment(a.id)) { AssignmentRow(a: a, course: store.course(a.course_id)) }
                        .buttonStyle(RowPressStyle())
                }
                ForEach(events) { e in
                    HStack(spacing: Space.m) {
                        Image(systemName: "calendar").font(.system(size: 12)).foregroundStyle(Palette.text3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.title).font(Type_.callout).foregroundStyle(Palette.text)
                            if let s = LTime.parse(e.start_at) { Text(LTime.timeF.string(from: s)).font(Type_.caption).foregroundStyle(Palette.text3) }
                        }
                        Spacer()
                    }
                    .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
    }
}

// MARK: - Grades

struct LearnGrades: View {
    @ObservedObject var store: LearnStore
    let goHome: () -> Void
    @State private var g: LGPA?
    @State private var prod: LProductivity?
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let error { Banner(tone: .bad, text: error) }
                if let g {
                    HStack(spacing: Space.s) {
                        gpaTile("Term GPA", g.gpa, "\(g.courses_counted ?? 0) courses")
                        gpaTile("Overall GPA", g.cumulative_gpa, "\(g.cumulative_courses_counted ?? 0) courses")
                    }
                    if let cs = g.courses, !cs.isEmpty {
                        SectionLabel(text: "This term")
                        Card {
                            ForEach(cs, id: \.course_id) { c in
                                NavigationLink(value: LearnRoute.course(c.course_id)) {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(store.course(c.course_id)?.shortName ?? c.course_name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                            Spacer()
                                            Text(c.grade ?? LFmt.letter(c.score) ?? "–").font(Type_.headline).foregroundStyle(Palette.text)
                                        }
                                        HStack(spacing: Space.s) {
                                            ProgressView(value: min(1, (c.score ?? 0) / 100)).tint(LColor.of(c.course_id))
                                            Text(LFmt.pct(c.score)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                                                .frame(width: 52, alignment: .trailing)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if let p = prod { habits(p) }
                    if let done = g.completed, !done.isEmpty {
                        SectionLabel(text: "Completed")
                        VStack(spacing: 0) {
                            ForEach(done, id: \.course_id) { c in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(c.course_name.components(separatedBy: " : ").last ?? c.course_name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                                        Text([c.code, c.term_name].compactMap { $0 }.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                                    }
                                    Spacer()
                                    Text(c.grade ?? "–").font(Type_.headline).foregroundStyle(Palette.text2)
                                }
                                .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                            }
                        }
                        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                    }
                } else if error == nil {
                    LoadingBlock(height: 100); LoadingBlock(height: 220)
                }
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Grades")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            async let a = store.grades()
            async let b: LProductivity? = try? await store.productivity()
            let (x, y) = try await (a, b)
            withAnimation(Motion.standard) { g = x; prod = y; error = nil }
        } catch is CancellationError {
        } catch { self.error = LFmt.clean(error) }
    }

    private func gpaTile(_ label: String, _ v: Double?, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            Text(LFmt.gpa(v)).font(.system(size: 34, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text)
            Text(sub).font(Type_.caption).foregroundStyle(Palette.text3)
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func habits(_ p: LProductivity) -> some View {
        let t = p.timing
        let parts: [(String, Int, Color)] = [
            ("Early", t?.early ?? 0, Palette.ok), ("On time", t?.on_time ?? 0, Palette.info),
            ("Last minute", t?.last_minute ?? 0, Palette.warn), ("Late", t?.late ?? 0, Palette.bad),
        ]
        let total = max(1, parts.reduce(0) { $0 + $1.1 })
        return Card {
            SectionLabel(text: "How you turn things in")
            HStack(spacing: Space.l) {
                stat("\(p.current_streak ?? 0)", "day streak")
                stat("\(p.longest_streak ?? 0)", "best streak")
                stat(p.avg_hours_before_due.map { "\(Int($0)) h" } ?? "–", "early on average")
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(parts.indices, id: \.self) { i in
                        let part = parts[i]
                        if part.1 > 0 {
                            Rectangle().fill(part.2).frame(width: max(4, geo.size.width * CGFloat(part.1) / CGFloat(total) - 2))
                        }
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            HStack(spacing: Space.m) {
                ForEach(parts.indices, id: \.self) { i in
                    let part = parts[i]
                    HStack(spacing: 4) {
                        Circle().fill(part.2).frame(width: 6, height: 6)
                        Text("\(part.0) \(part.1)").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
            }
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.system(size: 20, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text)
            Text(l).font(Type_.caption).foregroundStyle(Palette.text3)
        }
    }
}

// MARK: - Inbox (read only)

struct LearnInbox: View {
    @ObservedObject var store: LearnStore
    let goHome: () -> Void
    @State private var scope = "inbox"
    @State private var list: [LConversation]?
    @State private var error: String?
    @State private var web: IdentifiedURL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Picker("", selection: $scope) {
                    Text("Inbox").tag("inbox"); Text("Unread").tag("unread"); Text("Sent").tag("sent"); Text("Archived").tag("archived")
                }
                .pickerStyle(.segmented)
                if let error { Banner(tone: .bad, text: error) }
                if let list {
                    if list.isEmpty { EmptyNote(text: scope == "unread" ? "No unread messages." : "No messages.") }
                    VStack(spacing: 0) {
                        ForEach(list) { c in
                            NavigationLink(value: LearnRoute.conversation(c.id, c.subject ?? "Message")) { row(c) }
                                .buttonStyle(RowPressStyle())
                        }
                    }
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                    Text("Opening a message marks it read on Canvas. To write or reply, use New message on Canvas.")
                        .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                } else if error == nil {
                    LoadingBlock(height: 280)
                }
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Inbox")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItem(placement: .topBarTrailing) {
                if let u = store.canvas("conversations") {
                    Button { web = IdentifiedURL(url: u) } label: { Image(systemName: "square.and.pencil") }
                        .accessibilityLabel("New message on Canvas")
                }
            }
        }
        .task(id: scope) { await load() }
        .refreshable { await load() }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }

    private func load() async {
        do { let l = try await store.inbox(scope); withAnimation(Motion.standard) { list = l; error = nil } }
        catch is CancellationError {}
        catch { self.error = LFmt.clean(error) }
    }

    private func row(_ c: LConversation) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Circle().fill(c.unread ? Palette.info : Color.clear).frame(width: 8, height: 8).padding(.top, 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(names(c)).font(Type_.callout.weight(c.unread ? .semibold : .regular)).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    Text(LTime.ago(c.last_message_at)).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Text(c.subject ?? "(no subject)").font(Type_.callout).foregroundStyle(c.unread ? Palette.text : Palette.text2).lineLimit(1)
                Text(c.last_message ?? "").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                if let ctx = c.context_name { Text(ctx).font(Type_.micro).foregroundStyle(Palette.text3).lineLimit(1) }
            }
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .contentShape(Rectangle())
    }

    private func names(_ c: LConversation) -> String {
        let n = (c.participants ?? []).compactMap { $0.name }
        if n.count <= 2 { return n.joined(separator: ", ") }
        return "\(n[0]) and \(n.count - 1) others"
    }
}

struct ConversationPage: View {
    @ObservedObject var store: LearnStore
    let id: Int
    let subject: String
    @State private var c: LConversationDetail?
    @State private var error: String?
    @State private var web: IdentifiedURL?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(subject).font(Type_.title).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                if let error { Banner(tone: .bad, text: error) }
                if let c {
                    let people = Dictionary((c.participants ?? []).compactMap { p in p.id.map { ($0, p.name ?? "") } }, uniquingKeysWith: { a, _ in a })
                    ForEach((c.messages ?? []).sorted { ($0.created_at ?? "") < ($1.created_at ?? "") }) { m in
                        VStack(alignment: .leading, spacing: Space.s) {
                            HStack {
                                Text(m.author_id.flatMap { people[$0] } ?? "").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                                Spacer()
                                Text(LTime.due(LTime.parse(m.created_at))).font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Text(m.body ?? "").font(Type_.body).foregroundStyle(Palette.text)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(m.attachments ?? [], id: \.self) { att in
                                if let s = att.url, let u = URL(string: s) {
                                    Button { web = IdentifiedURL(url: u) } label: {
                                        Label(att.display_name ?? "Attachment", systemImage: "paperclip").font(Type_.callout)
                                    }
                                }
                            }
                        }
                        .padding(Space.l)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    }
                    if let u = store.canvas("conversations") {
                        Button { web = IdentifiedURL(url: u) } label: { Label("Reply on Canvas", systemImage: "arrowshape.turn.up.left") }
                            .buttonStyle(SecondaryButtonStyle())
                            .padding(.top, Space.s)
                    }
                } else if error == nil {
                    LoadingBlock(height: 160)
                }
            }
            .padding(Space.l).padding(.bottom, Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { let x = try await store.conversation(id); withAnimation(Motion.standard) { c = x } }
            catch is CancellationError {}
            catch { self.error = LFmt.clean(error) }
        }
        .sheet(item: $web) { SafariSheet(url: $0.url).ignoresSafeArea() }
    }
}

// MARK: - Search

struct LearnSearch: View {
    @ObservedObject var store: LearnStore
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var result: LSearch?
    @State private var busy = false
    @State private var error: String?
    @State private var path: [LearnRoute] = []
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    HStack(spacing: Space.s) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Palette.text3)
                        TextField("", text: $q, prompt: Text("Assignments, announcements, modules").foregroundColor(Palette.text3))
                            .focused($focused).submitLabel(.search).autocorrectionDisabled()
                            .foregroundStyle(Palette.text)
                            .onSubmit { Task { await run() } }
                        if busy { ProgressView().controlSize(.small) }
                    }
                    .padding(.horizontal, Space.m).frame(height: 44)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    if let error { Banner(tone: .bad, text: error) }
                    if let r = result {
                        let hits = (r.assignments ?? []).count + (r.announcements ?? []).count + (r.modules ?? []).count
                        if hits == 0 { EmptyNote(text: "Nothing found for “\(q)”.") }
                        if let a = r.assignments, !a.isEmpty {
                            SectionLabel(text: "Assignments")
                            ForEach(a) { h in
                                NavigationLink(value: LearnRoute.assignment(h.id)) { hit(h, sub: LTime.due(LTime.parse(h.due_at))) }.buttonStyle(.plain)
                            }
                        }
                        if let a = r.announcements, !a.isEmpty {
                            SectionLabel(text: "Announcements")
                            ForEach(a) { h in
                                NavigationLink(value: LearnRoute.course(h.course_id ?? 0)) { hit(h, sub: LTime.ago(h.posted_at)) }.buttonStyle(.plain)
                            }
                        }
                        if let a = r.modules, !a.isEmpty {
                            SectionLabel(text: "Modules")
                            ForEach(a) { h in
                                NavigationLink(value: LearnRoute.course(h.course_id ?? 0)) { hit(h, sub: "Module") }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: LearnRoute.self) { r in
                switch r {
                case .assignment(let id): AssignmentPage(store: store, id: id)
                case .course(let id): CoursePage(store: store, id: id)
                case .conversation(let id, let s): ConversationPage(store: store, id: id, subject: s)
                }
            }
        }
        .presentationBackground(Palette.bg)
        .onAppear {
            if Demo.isOn, Demo.screen == "learn.search" { q = "essay"; Task { await run() } } else { focused = true }
        }
    }

    private func run() async {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { error = "Type at least two letters."; return }
        busy = true; defer { busy = false }
        do { let r = try await store.search(t); withAnimation(Motion.standard) { result = r; error = nil } }
        catch { self.error = LFmt.clean(error) }
    }

    private func hit(_ h: LSearch.Hit, sub: String) -> some View {
        HStack(spacing: Space.m) {
            Circle().fill(LColor.of(h.course_id)).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(h.label).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.leading)
                Text([store.course(h.course_id)?.shortCode ?? h.course_name, sub].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .contentShape(Rectangle())
    }
}

// MARK: - Settings

struct LearnSettings: View {
    @ObservedObject var store: LearnStore
    @Environment(\.dismiss) private var dismiss
    @State private var history: [LSyncLog] = []
    @State private var syncing = false
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Card {
                        SectionLabel(text: "Canvas sync")
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.tokenExpired ? "Canvas sign-in expired" : "Connected")
                                    .font(Type_.headline).foregroundStyle(store.tokenExpired ? Palette.bad : Palette.text)
                                Text("Last synced \(LTime.ago(store.sync?.last_sync?.completed_at ?? store.dashboard?.last_sync?.completed_at))")
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer()
                            Circle().fill(store.tokenExpired ? Palette.bad : Palette.ok).frame(width: 10, height: 10)
                        }
                        Text("SakuLearn reads Canvas by itself every two minutes. Sync now only reads; it never changes anything on Canvas.")
                            .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                        Button {
                            syncing = true
                            Task { await store.syncNow(); history = await store.syncHistory(); syncing = false }
                        } label: {
                            if syncing { ProgressView() } else { Text("Sync now") }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(syncing)
                    }
                    if !history.isEmpty {
                        Card {
                            SectionLabel(text: "Recent syncs")
                            ForEach(Array(history.prefix(8).enumerated()), id: \.offset) { _, h in
                                HStack {
                                    Circle().fill(h.status == "completed" ? Palette.ok : (h.status == "failed" || h.status == "error" ? Palette.bad : Palette.text3)).frame(width: 6, height: 6)
                                    Text(LTime.due(LTime.parse(h.started_at))).font(Type_.caption).foregroundStyle(Palette.text2)
                                    Spacer()
                                    Text("\(h.items_synced ?? 0) items").font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                            }
                        }
                    }
                    Card {
                        SectionLabel(text: "On the web only")
                        Text("Turning work in, quizzes, discussion posts, messages, the AI tools and TestOut automation stay in SakuLearn on the web and in Canvas. SakuApps only reads, so nothing can be sent by accident.")
                            .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                    }
                    Button("Sign out of SakuLearn") { confirmSignOut = true }
                        .foregroundStyle(Palette.bad).font(Type_.callout.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationTitle("SakuLearn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Sign out of SakuLearn?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) { Task { dismiss(); await store.signOut() } }
            } message: { Text("You'll need your SakuLearn PIN to open it again.") }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .task { history = await store.syncHistory() }
    }
}
