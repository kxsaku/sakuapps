import SwiftUI
import Charts

// Port of pages/Grades.jsx (tabs Overview, Projections, Target, Courses, Plan, Streaks) with
// components/PieChart, LineChart, ColumnLineChart, ProgressRing and StreakCounter redrawn in Swift Charts.

// MARK: - Models

/// GET /api/grades
struct LDashGrades: Decodable {
    struct Course: Decodable, Hashable {
        let course_id: Int
        let course_name: String
        let code: String?
        let color: String?
        let score: Double?
        let grade: String?
        let gpa: Double?
    }
    struct Done: Decodable, Hashable {
        let course_id: Int
        let course_name: String
        let code: String?
        let color: String?
        let term_name: String?
        let score: Double?
        let grade: String?
        let grade_changed_at: String?
    }
    let gpa: Double?
    let courses_counted: Int?
    let courses: [Course]?
    let cumulative_gpa: Double?
    let cumulative_courses_counted: Int?
    let completed: [Done]?
}

/// GET /api/grades/analytics
struct LDashAnalytics: Decodable {
    struct Upcoming: Decodable, Hashable, Identifiable {
        let id: Int
        let name: String
        let due_at: String?
        let points: Double?
        let locked: FlexBool?
        let missing: FlexBool?
        let quiz_id: Int?
        var isLocked: Bool { locked?.value ?? false }
    }
    struct Improvable: Decodable, Hashable, Identifiable {
        let id: Int
        let name: String
        let type: String
        let points: Double?
        let impact: Double?
        let current_score: Double?
        let current_pct: Double?
        let attempts_info: String?
        let due_at: String?
        let quiz_id: Int?
    }
    struct Point: Decodable, Hashable { let date: String?; let score: Double? }
    struct Course: Decodable, Hashable, Identifiable {
        let id: Int
        let name: String
        let color: String?
        let score: Double?
        let grade: String?
        let earned_points: Double?
        let possible_points: Double?
        let potential_score: Double?
        let graded_count: Int?
        let total_count: Int?
        let missing_count: Int?
        let grade_timeline: [Point]?
        let improvable: [Improvable]?
        let upcoming: [Upcoming]?
    }
    let gpa: Double?
    let overall_distribution: [String: Int]?
    let total_graded: Int?
    let total_ungraded: Int?
    let total_missing: Int?
    let courses: [Course]?
}

/// GET /api/analytics/productivity
struct LDashProductivity: Decodable {
    struct Week: Decodable, Hashable { let week: String?; let label: String?; let count: Int }
    struct CourseCount: Decodable, Hashable { let course_id: Int?; let name: String; let color: String?; let count: Int }
    let total_submissions: Int?
    let avg_hours_before_due: Double?
    let current_streak: Int?
    let longest_streak: Int?
    let timing: LProductivity.Timing?
    let day_of_week: [Int]?
    let weekly_trend: [Week]?
    let course_breakdown: [CourseCount]?
}

/// POST /api/grades/target (database.calculate_target_grades)
struct LDashTarget: Decodable {
    struct Item: Decodable, Hashable, Identifiable {
        let id: Int
        let name: String
        let points_possible: Double?
        let needed_score: Double?
        let missing: FlexBool?
    }
    struct Group: Decodable, Identifiable {
        let id: Int
        @LLenient<LUntitled> var name: String
        let needed_pct: Double?
        let feasibility: String?
        let assignments: [Item]
    }
    let target_pct: Double?
    let current_pct: Double?
    let difficulty: String?
    let avg_needed_pct: Double?
    let groups: [Group]?
    let summary: String?
}

// MARK: - Charts

private let ldashPurple = Color(hex: 0xA59BF0)

/// components/PieChart.jsx (donut + legend)
struct LDashDonut: View {
    struct Seg: Identifiable { let label: String; let value: Double; let color: Color; var id: String { label } }
    let segments: [Seg]
    var size: CGFloat = 120
    var center: String? = nil
    var centerSub: String? = nil
    @State private var shown = false

    var body: some View {
        let total = segments.reduce(0) { $0 + $1.value }
        if total > 0 {
            let live = segments.filter { $0.value > 0 }
            VStack(alignment: .leading, spacing: Space.m) {
                ZStack {
                    Chart(live) { s in
                        SectorMark(angle: .value("Count", shown ? s.value : 0.0001), innerRadius: .ratio(0.62),
                                   angularInset: live.count > 1 ? 1.5 : 0)
                            .foregroundStyle(s.color)
                    }
                    .chartLegend(.hidden)
                    VStack(spacing: 2) {
                        if let center { Text(center).font(.system(size: size * 0.15, weight: .bold).monospacedDigit()).foregroundStyle(Palette.text) }
                        if let centerSub { Text(centerSub).font(.system(size: max(10, size * 0.08))).foregroundStyle(Palette.text3) }
                    }
                }
                .frame(width: size, height: size)
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(live) { s in
                        HStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 3).fill(s.color).frame(width: 10, height: 10)
                            Text(LDashFmt.n(s.value)).font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text)
                            Text("\(s.label) (\(Int((s.value / total * 100).rounded()))%)").font(.system(size: 12)).foregroundStyle(Palette.text3)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            .onAppear { withAnimation(.easeOut(duration: Demo.isOn ? 0 : 0.8)) { shown = true } }
        }
    }
}

/// components/LineChart.jsx
struct LDashLineChart: View {
    struct Line: Identifiable { let label: String; let data: [Double]; let color: Color; let dashed: Bool; var id: String { label } }
    struct Pt: Identifiable { let i: Int; let v: Double; var id: Int { i } }
    let lines: [Line]
    let labels: [String]
    var height: CGFloat = 200

    private var ticks: [Int] {
        let n = labels.count
        guard n > 0 else { return [] }
        let step = max(1, Int((Double(n) / 6).rounded(.up)))
        var out = Array(stride(from: 0, to: n, by: step))
        if let last = out.last, last != n - 1 { out.append(n - 1) }
        return out
    }
    private func label(_ i: Int?) -> String {
        guard let i, i >= 0, i < labels.count else { return "" }
        return labels[i]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if lines.count > 1 {
                HStack(spacing: Space.l) {
                    ForEach(lines) { l in
                        HStack(spacing: 5) {
                            Capsule().fill(l.color).frame(width: 16, height: 2).opacity(l.dashed ? 0.8 : 1)
                            Text(l.label).font(.system(size: 11)).foregroundStyle(Palette.text2)
                        }
                    }
                }
            }
            Chart {
                ForEach(lines) { l in
                    ForEach(l.data.indices.map { Pt(i: $0, v: l.data[$0]) }) { p in
                        LineMark(x: .value("Step", p.i), y: .value("Grade", p.v), series: .value("Line", l.label))
                            .foregroundStyle(l.color)
                            .lineStyle(StrokeStyle(lineWidth: l.dashed ? 2 : 2.5, lineCap: .round, lineJoin: .round, dash: l.dashed ? [6, 4] : []))
                        PointMark(x: .value("Step", p.i), y: .value("Grade", p.v))
                            .foregroundStyle(l.color)
                            .symbolSize(22)
                    }
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: 0...100)
            .chartXScale(domain: 0...max(1, labels.count - 1))
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Palette.line)
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.system(size: 10)).foregroundStyle(Palette.text3) }
                }
            }
            .chartXAxis {
                AxisMarks(values: ticks) { v in
                    AxisValueLabel { Text(label(v.as(Int.self))).font(.system(size: 10)).foregroundStyle(Palette.text3) }
                }
            }
            .frame(height: height)
        }
    }
}

/// components/ColumnLineChart.jsx: current grade bars + dashed "potential" line.
struct LDashColumnChart: View {
    struct Item: Identifiable { let id: Int; let label: String; let current: Double; let potential: Double; let color: Color }
    let items: [Item]
    var height: CGFloat = 220
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.l) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(ldashPurple.opacity(0.7)).frame(width: 12, height: 10)
                    Text("Current").font(.system(size: 11)).foregroundStyle(Palette.text2)
                }
                HStack(spacing: 5) {
                    Capsule().fill(Palette.ok).frame(width: 16, height: 2)
                    Circle().fill(Palette.ok).frame(width: 6, height: 6).padding(.leading, -11)
                    Text("Potential").font(.system(size: 11)).foregroundStyle(Palette.text2)
                }
            }
            Chart {
                ForEach(items) { it in
                    BarMark(x: .value("Course", it.label), y: .value("Current", shown ? it.current : 0), width: .fixed(28))
                        .foregroundStyle(LinearGradient(colors: [it.color.opacity(0.95), it.color.opacity(0.5)], startPoint: .top, endPoint: .bottom))
                        .cornerRadius(4)
                        .annotation(position: .overlay, alignment: .top, spacing: 4) {
                            Text("\(Int(it.current.rounded()))").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.bg)
                                .opacity(shown && it.current > 15 ? 1 : 0)
                        }
                }
                ForEach(items) { it in
                    LineMark(x: .value("Course", it.label), y: .value("Potential", it.potential), series: .value("Line", "Potential"))
                        .foregroundStyle(Palette.ok)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4]))
                    PointMark(x: .value("Course", it.label), y: .value("Potential", it.potential))
                        .foregroundStyle(Palette.ok)
                        .symbolSize(36)
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(Palette.line)
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.system(size: 10)).foregroundStyle(Palette.text3) }
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().font(.system(size: 9)).foregroundStyle(Palette.text3)
                }
            }
            .frame(height: height)
        }
        .onAppear { withAnimation(.easeOut(duration: Demo.isOn ? 0 : 0.6)) { shown = true } }
    }
}

/// components/StreakCounter.jsx
struct LDashStreakCounter: View {
    let current: Int
    let best: Int
    @State private var scale: CGFloat = 0.3

    var body: some View {
        HStack(spacing: Space.xxl) {
            badge(symbol: "flame.fill", tint: current > 0 ? ldashPurple : Palette.surface3, value: current, badgeColor: ldashPurple,
                  title: "Current", sub: "\(current) day\(current == 1 ? "" : "s")", dim: current == 0)
            badge(symbol: "trophy.fill", tint: Palette.ok, value: best, badgeColor: Palette.ok,
                  title: "Best", sub: "\(best) day\(best == 1 ? "" : "s")", dim: false)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Space.l)
        .scaleEffect(scale)
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { scale = 1 } }
    }

    private func badge(symbol: String, tint: Color, value: Int, badgeColor: Color, title: String, sub: String, dim: Bool) -> some View {
        VStack(spacing: 2) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: symbol).font(.system(size: 38, weight: .semibold)).foregroundStyle(tint).opacity(dim ? 0.4 : 1)
                    .frame(width: 52, height: 52)
                Text("\(value)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(Palette.bg)
                    .frame(minWidth: 22, minHeight: 22).padding(.horizontal, value > 99 ? 3 : 0)
                    .background(badgeColor, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.surface1, lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
            Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).padding(.top, Space.s)
            Text(sub).font(.system(size: 11)).foregroundStyle(Palette.text3)
        }
    }
}

// MARK: - Grades screen

struct LDashGradesScreen: View {
    @ObservedObject var store: LearnStore
    let openCourse: ((Int) -> Void)?
    let openAssignment: ((Int) -> Void)?

    static let tabs = ["Overview", "Projections", "Target", "Courses", "Plan", "Streaks"]
    static let targets: [(Double, String)] = [(90, "A (90%)"), (80, "B (80%)"), (70, "C (70%)"), (60, "D (60%)")]

    @AppStorage("learn.grades.tab") private var tab = "Overview"
    @AppStorage("learn.grades.projCourse") private var projCourse = ""
    @AppStorage("learn.grades.projScores") private var projScoresRaw = "{}"
    @AppStorage("learn.grades.projPeriod") private var projPeriod = "eos"
    @AppStorage("learn.grades.expandedPlan") private var expandedPlanRaw = "[]"
    @AppStorage("learn.grades.targetCourse") private var targetCourse = ""
    @AppStorage("learn.grades.targetPct") private var targetPct = 90.0

    @State private var grades: LDashGrades?
    @State private var analytics: LDashAnalytics?
    @State private var loading = true
    @State private var error: String?
    @State private var target: LDashTarget?
    @State private var targetLoading = false
    @State private var streak: LDashProductivity?
    @State private var streakLoading = false
    @State private var streakFresh = false
    @FocusState private var focused: Int?

    init(store: LearnStore, openCourse: ((Int) -> Void)? = nil, openAssignment: ((Int) -> Void)? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.openCourse = openCourse
        self.openAssignment = openAssignment
        // Last kept replies: draw at once, refresh in place.
        let g = store.kept("api/grades", as: LDashGrades.self)
        _grades = State(initialValue: g)
        _analytics = State(initialValue: store.kept("api/grades/analytics", as: LDashAnalytics.self))
        _streak = State(initialValue: store.kept("api/analytics/productivity", as: LDashProductivity.self))
        _loading = State(initialValue: g == nil)
    }

    private var tabBinding: Binding<String> {
        Binding(get: { Self.tabs.contains(tab) ? tab : "Overview" }, set: { tab = $0 })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                if let error, grades == nil { Banner(tone: .bad, text: error) }
                if let g = grades, !loading {
                    LDashTabBar(tabs: Self.tabs, selection: tabBinding)
                    Group {
                        switch tabBinding.wrappedValue {
                        case "Projections": projectionsTab
                        case "Target": targetTab
                        case "Courses": coursesTab(g)
                        case "Plan": planTab
                        case "Streaks": streaksTab
                        default: overviewTab(g)
                        }
                    }
                    .transition(.opacity)
                } else if loading {
                    skeleton
                }
            }
            .padding(Space.l).padding(.bottom, Space.xl)
            .animation(Motion.standard, value: tab)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle("Grades")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = nil }
            }
        }
    }

    private func load() async {
        async let g: LDashGrades? = try? await store.ldashGrades()
        async let a: LDashAnalytics? = try? await store.ldashAnalytics()
        let (gg, aa) = await (g, a)
        withAnimation(Motion.standard) {
            if let gg { grades = gg; error = nil } else if grades == nil { error = "Couldn't load grades. Pull to try again." }
            if let aa { analytics = aa }
            loading = false
        }
        if tab == "Streaks" { await loadStreak() }
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.xl) { ForEach(0..<4, id: \.self) { _ in Placeholder(width: 64) } }.padding(.vertical, Space.s)
            LoadingBlock(height: 120)
            HStack(spacing: Space.s) { LoadingBlock(height: 160); LoadingBlock(height: 160) }
            ForEach(0..<3, id: \.self) { _ in LoadingBlock(height: 64) }
        }
    }

    // MARK: Overview

    @ViewBuilder private func overviewTab(_ g: LDashGrades) -> some View {
        if let a = analytics {
            let completed = g.completed ?? []
            let showCum = g.cumulative_gpa != nil && !completed.isEmpty
            if g.gpa != nil || g.cumulative_gpa != nil { hero(g, showCum: showCum) }
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: Space.s) {
                    LDashSectionTitle(text: "Grade Distribution")
                    Card(padding: Space.m) {
                        LDashDonut(segments: distSegments(a), size: 116, center: "\(g.courses_counted ?? 0)", centerSub: "courses")
                    }
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    LDashSectionTitle(text: "Completion")
                    Card(padding: Space.m) {
                        LDashDonut(segments: completionSegments(a), size: 116, center: completionText(a), centerSub: "done")
                    }
                }
            }
            let items = columnItems(a)
            if !items.isEmpty {
                LDashSectionTitle(text: "Course Performance")
                Card(padding: Space.m) { LDashColumnChart(items: items) }
            }
            if !completed.isEmpty {
                LDashSectionTitle(text: "Completed Courses (\(completed.count))")
                LDashList {
                    ForEach(completed.indices, id: \.self) { i in
                        if i > 0 { Divider().overlay(Palette.line) }
                        completedRow(completed[i])
                    }
                }
                Text("Final grades are exactly what Canvas shows for each course, kept up to date automatically. The cumulative GPA weighs every course equally, because Canvas does not report units. P, NP, W and I are listed but not counted.")
                    .font(.system(size: 11)).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            LDashEmpty(text: "No analytics data")
        }
    }

    private func hero(_ g: LDashGrades, showCum: Bool) -> some View {
        HStack(spacing: 0) {
            if let gpa = g.gpa {
                VStack(spacing: 4) {
                    Text("Current GPA").font(Type_.callout).foregroundStyle(Palette.text2)
                    Text(String(format: "%.2f", gpa)).font(.system(size: 36, weight: .bold).monospacedDigit()).foregroundStyle(LDashFmt.gradeColor(gpa * 25))
                    Text("\(g.courses_counted ?? 0) active course\((g.courses_counted ?? 0) == 1 ? "" : "s")").font(Type_.callout).foregroundStyle(Palette.text3)
                }
                .frame(maxWidth: .infinity)
            }
            if showCum, let cum = g.cumulative_gpa {
                if g.gpa != nil { Rectangle().fill(Palette.line).frame(width: 1).padding(.vertical, 4) }
                VStack(spacing: 4) {
                    Text("Cumulative GPA").font(Type_.callout).foregroundStyle(Palette.text2)
                    Text(String(format: "%.2f", cum)).font(.system(size: 36, weight: .bold).monospacedDigit()).foregroundStyle(LDashFmt.gradeColor(cum * 25))
                    Text("\(g.cumulative_courses_counted ?? 0) course\((g.cumulative_courses_counted ?? 0) == 1 ? "" : "s"), completed included")
                        .font(Type_.caption).foregroundStyle(Palette.text3).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, Space.l).padding(.horizontal, Space.s)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private func distSegments(_ a: LDashAnalytics) -> [LDashDonut.Seg] {
        let d = a.overall_distribution ?? [:]
        let colors: [(String, Color)] = [("A", Palette.ok), ("B", LDashFmt.gradeB), ("C", Palette.warn), ("D", LDashFmt.gradeD), ("F", Palette.bad)]
        return colors.map { LDashDonut.Seg(label: $0.0, value: Double(d[$0.0] ?? 0), color: $0.1) }
    }

    private func completionSegments(_ a: LDashAnalytics) -> [LDashDonut.Seg] {
        [LDashDonut.Seg(label: "Graded", value: Double(a.total_graded ?? 0), color: Palette.ok),
         LDashDonut.Seg(label: "Ungraded", value: Double((a.total_ungraded ?? 0) - (a.total_missing ?? 0)), color: Palette.info),
         LDashDonut.Seg(label: "Missing", value: Double(a.total_missing ?? 0), color: Palette.bad)]
    }

    private func completionText(_ a: LDashAnalytics) -> String {
        let g = Double(a.total_graded ?? 0), u = Double(a.total_ungraded ?? 0)
        return "\(Int((g / max(g + u, 1) * 100).rounded()))%"
    }

    private func columnItems(_ a: LDashAnalytics) -> [LDashColumnChart.Item] {
        var seen: [String: Int] = [:]
        return (a.courses ?? []).filter { $0.score != nil && ($0.graded_count ?? 0) > 0 }.map { c -> LDashColumnChart.Item in
            let parts = c.name.components(separatedBy: " : ")
            var short = parts.count > 1 ? parts[0] : String(c.name.prefix(10))
            seen[short, default: 0] += 1
            if let n = seen[short], n > 1 { short += " (\(n))" }
            return LDashColumnChart.Item(id: c.id, label: short, current: c.score ?? 0, potential: c.potential_score ?? 0,
                                         color: LDashFmt.color(c.color, id: c.id))
        }
    }

    /// CourseLifecycle.CompletedCourseRow
    private func completedRow(_ c: LDashGrades.Done) -> some View {
        Button { openCourse?(c.course_id) } label: {
            HStack(spacing: Space.m) {
                RoundedRectangle(cornerRadius: 2).fill(LDashFmt.color(c.color, id: c.course_id)).frame(width: 3).frame(maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 1) {
                    Text(c.course_name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    Text(([c.term_name, c.grade_changed_at != nil ? "Final grade changed" : nil] as [String?]).compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: Space.s)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(c.grade ?? (c.score.map { "\(LDashFmt.n($0))%" } ?? "—")).font(Type_.callout.weight(.bold))
                        .foregroundStyle(c.score != nil ? LDashFmt.gradeColor(c.score) : Palette.text3)
                    if c.grade != nil, let s = c.score { Text("\(LDashFmt.n(s))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.text3) }
                }
            }
            .padding(.horizontal, Space.m).padding(.vertical, 10)
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    // MARK: course picker (AnimatedSelect)

    private func coursePicker(_ value: String, onPick: @escaping (String) -> Void) -> some View {
        let options = (analytics?.courses ?? []).filter { $0.score != nil }
        let current = options.first { String($0.id) == value }
        return Card(padding: Space.m) {
            Text("Select Course").font(Type_.caption).foregroundStyle(Palette.text3)
            Menu {
                ForEach(options) { c in
                    Button { onPick(String(c.id)) } label: {
                        if String(c.id) == value { Label("\(c.name) (\(LDashFmt.n(c.score))%)", systemImage: "checkmark") }
                        else { Text("\(c.name) (\(LDashFmt.n(c.score))%)") }
                    }
                }
            } label: {
                HStack {
                    Text(current.map { "\($0.name) (\(LDashFmt.n($0.score))%)" } ?? "Choose a course...")
                        .font(Type_.callout).foregroundStyle(current == nil ? Palette.text3 : Palette.text).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
                }
                .padding(.horizontal, Space.m).frame(height: 44)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            }
        }
    }

    // MARK: Projections

    private var projScores: [String: String] { LDashJSON.decode(projScoresRaw) ?? [:] }
    private func setProj(_ m: [String: String]) { projScoresRaw = LDashJSON.encode(m) }
    private func entered(_ id: Int) -> Double? {
        guard let s = projScores[String(id)]?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        return Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    @ViewBuilder private var projectionsTab: some View {
        if let a = analytics {
            coursePicker(projCourse) { v in projCourse = v; setProj([:]) }
            if let sel = (a.courses ?? []).first(where: { String($0.id) == projCourse }) {
                projectionBody(sel)
            }
        }
    }

    @ViewBuilder private func projectionBody(_ sel: LDashAnalytics.Course) -> some View {
        let open = (sel.upcoming ?? []).filter { !$0.isLocked }
        periodTabs
        let chart = projectionChart(sel)
        if chart.labels.count > 1 {
            Card(padding: Space.m) { LDashLineChart(lines: chart.lines, labels: chart.labels) }
        }
        HStack(spacing: Space.s) {
            Button { fill(sel, 100) } label: { Text("Best Case (100%)").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryButtonStyle(compact: true))
            Button { fill(sel, sel.score ?? 80) } label: { Text("My Average (\(LDashFmt.n(sel.score ?? 80))%)").frame(maxWidth: .infinity) }
                .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        if open.isEmpty {
            LDashEmpty(text: "No upcoming ungraded assignments")
        } else {
            LDashSectionTitle(text: "Score Upcoming Assignments")
            ForEach(open) { u in projRow(u) }
        }
        projectedResult(sel)
    }

    private var periodTabs: some View {
        let periods: [(String, String)] = [("daily", "Daily"), ("weekly", "Weekly"), ("monthly", "Monthly"), ("eos", "EOS")]
        return HStack(spacing: 0) {
            ForEach(periods.indices, id: \.self) { i in
                let p = periods[i]
                let on = projPeriod == p.0
                Button { withAnimation(Motion.standard) { projPeriod = p.0 } } label: {
                    Text(p.1).font(Type_.caption.weight(.semibold)).foregroundStyle(on ? Palette.bg : Palette.text3)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? ldashPurple : Palette.surface2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: projPeriod)
    }

    private func fill(_ sel: LDashAnalytics.Course, _ pct: Double) {
        var m = projScores
        for u in sel.upcoming ?? [] where !u.isLocked {
            m[String(u.id)] = LDashFmt.n(((u.points ?? 0) * pct / 100).rounded())
        }
        withAnimation(Motion.standard) { setProj(m) }
    }

    private func projRow(_ u: LDashAnalytics.Upcoming) -> some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if u.quiz_id != nil { Pill(text: "Quiz", tone: .info) }
                    Text(u.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text("\(LDashFmt.n(u.points ?? 0)) pts" + (LTime.parse(u.due_at).map { " · \(LDashFmt.monthDay.string(from: $0))" } ?? ""))
                        .font(.system(size: 11)).foregroundStyle(Palette.text3)
                    if u.missing?.value == true { Text("Missing").font(.system(size: 11)).foregroundStyle(Palette.bad) }
                }
            }
            Spacer(minLength: Space.s)
            TextField("?", text: Binding(get: { projScores[String(u.id)] ?? "" },
                                         set: { var m = projScores; m[String(u.id)] = $0; setProj(m) }))
                .keyboardType(.decimalPad)
                .focused($focused, equals: u.id)
                .multilineTextAlignment(.center)
                .font(Type_.callout.monospacedDigit())
                .foregroundStyle(Palette.text)
                .frame(width: 64, height: 36)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
        .padding(.horizontal, Space.m + 2).padding(.vertical, 10)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private struct ProjChart { let lines: [LDashLineChart.Line]; let labels: [String] }
    private struct PeriodGroup { let date: Date; var items: [LDashAnalytics.Upcoming]; var totalPts: Double }

    /// Grades.jsx projectionsTab: history (last 5 timeline points), "Now", then one step per assignment
    /// (Daily / EOS) or per week / month, with Current, Best case and (when scores are entered) Your projection.
    private func projectionChart(_ sel: LDashAnalytics.Course) -> ProjChart {
        let earned = sel.earned_points ?? 0
        let possible = sel.possible_points ?? 0
        let currentPct = possible > 0 ? (earned / possible * 1000).rounded() / 10 : 0
        let period = projPeriod
        func fmt(_ d: Date?) -> String {
            guard let d else { return "?" }
            return period == "monthly" ? LDashFmt.monthOnly.string(from: d) : LDashFmt.monthDay.string(from: d)
        }
        var labels: [String] = []
        var hist: [Double] = []
        for p in (sel.grade_timeline ?? []).suffix(5) {
            labels.append(fmt(LTime.parse(p.date)))
            hist.append(p.score ?? 0)
        }
        labels.append("Now")
        var cur = hist + [currentPct], best = hist + [currentPct], proj = hist + [currentPct]
        var eB = earned, pB = possible, eP = earned, pP = possible
        let future = (sel.upcoming ?? []).filter { !$0.isLocked }

        if period == "eos" || period == "daily" {
            for u in future.prefix(15) {
                let pts = u.points ?? 0
                labels.append(fmt(LTime.parse(u.due_at)))
                cur.append(currentPct)
                eB += pts; pB += pts
                best.append(pB > 0 ? (eB / pB * 1000).rounded() / 10 : 0)
                if let e = entered(u.id) { eP += e }
                pP += pts
                proj.append(pP > 0 ? (eP / pP * 1000).rounded() / 10 : 0)
            }
        } else {
            let cal = LTime.calendar
            var groups: [String: PeriodGroup] = [:]
            for u in future {
                guard let dt = LTime.parse(u.due_at) else { continue }
                let key: String
                if period == "weekly" {
                    let wd = cal.component(.weekday, from: dt)
                    key = LTime.key(cal.date(byAdding: .day, value: -(wd - 1), to: dt) ?? dt)
                } else {
                    let c = cal.dateComponents([.year, .month], from: dt)
                    key = String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
                }
                var g = groups[key] ?? PeriodGroup(date: dt, items: [], totalPts: 0)
                g.items.append(u); g.totalPts += u.points ?? 0
                groups[key] = g
            }
            for g in groups.values.sorted(by: { $0.date < $1.date }).prefix(12) {
                labels.append(fmt(g.date))
                cur.append(currentPct)
                eB += g.totalPts; pB += g.totalPts
                best.append(pB > 0 ? (eB / pB * 1000).rounded() / 10 : 0)
                for gi in g.items { if let e = entered(gi.id) { eP += e } }
                pP += g.totalPts
                proj.append(pP > 0 ? (eP / pP * 1000).rounded() / 10 : 0)
            }
        }
        var lines = [LDashLineChart.Line(label: "Current", data: cur, color: Palette.info, dashed: false),
                     LDashLineChart.Line(label: "Best case", data: best, color: Palette.ok, dashed: true)]
        if projScores.values.contains(where: { !$0.isEmpty }) {
            lines.append(LDashLineChart.Line(label: "Your projection", data: proj, color: ldashPurple, dashed: false))
        }
        return ProjChart(lines: lines, labels: labels)
    }

    private func projectedResult(_ sel: LDashAnalytics.Course) -> some View {
        var e = sel.earned_points ?? 0, p = sel.possible_points ?? 0
        for u in sel.upcoming ?? [] { if let x = entered(u.id) { e += x; p += u.points ?? 0 } }
        let projected: Double? = p > 0 ? (e / p * 1000).rounded() / 10 : nil
        return Card {
            Text("Projected Grade").font(Type_.caption).foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
            HStack(spacing: Space.m) {
                resultCol("Current", sel.score)
                Image(systemName: "arrow.right").font(.system(size: 13)).foregroundStyle(Palette.text3)
                resultCol("Projected", projected)
                Image(systemName: "arrow.right").font(.system(size: 13)).foregroundStyle(Palette.text3)
                resultCol("Best Case", sel.potential_score)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func resultCol(_ title: String, _ v: Double?) -> some View {
        VStack(spacing: 2) {
            Text(title).font(Type_.caption).foregroundStyle(Palette.text3)
            Text(v.map { "\(LDashFmt.n($0))%" } ?? "--").font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundStyle(LDashFmt.gradeColor(v)).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
            Text(LDashFmt.letter(v)).font(.system(size: 11)).foregroundStyle(Palette.text3)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Target

    private func feasColor(_ f: String?) -> Color {
        switch f {
        case "easy": return Palette.ok
        case "moderate": return LDashFmt.gradeB
        case "difficult": return LDashFmt.gradeD
        case "impossible": return Palette.bad
        default: return Palette.text3
        }
    }

    private func fetchTarget(_ cid: String, _ pct: Double) {
        guard let id = Int(cid) else { return }
        targetLoading = true
        Task {
            let r = try? await store.ldashTarget(course: id, pct: pct)
            withAnimation(Motion.standard) { target = r; targetLoading = false }
        }
    }

    @ViewBuilder private var targetTab: some View {
        if analytics != nil {
            coursePicker(targetCourse) { v in
                targetCourse = v; target = nil
                if !v.isEmpty { fetchTarget(v, targetPct) }
            }
            if !targetCourse.isEmpty {
                LDashSectionTitle(text: "Target Grade")
                HStack(spacing: 6) {
                    ForEach(Self.targets.indices, id: \.self) { i in
                        let t = Self.targets[i]
                        let on = targetPct == t.0
                        Button { targetPct = t.0; fetchTarget(targetCourse, t.0) } label: {
                            Text(t.1).font(Type_.caption.weight(.semibold)).foregroundStyle(on ? Palette.bg : Palette.text2)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(on ? ldashPurple : Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                        }
                        .buttonStyle(PressScale(amount: 0.96))
                    }
                }
                .sensoryFeedback(.selection, trigger: targetPct)
                if targetLoading {
                    ProgressView().tint(Palette.text3).frame(maxWidth: .infinity).padding(Space.l)
                } else if let r = target {
                    targetResult(r)
                }
            }
        } else {
            LDashEmpty(text: "No analytics data")
        }
    }

    @ViewBuilder private func targetResult(_ r: LDashTarget) -> some View {
        let fc = feasColor(r.difficulty)
        Card {
            VStack(spacing: Space.s) {
                Text(r.summary ?? "").font(Type_.caption).foregroundStyle(Palette.text3).multilineTextAlignment(.center)
                HStack(spacing: Space.l) {
                    VStack(spacing: 2) {
                        Text("Current").font(Type_.caption).foregroundStyle(Palette.text3)
                        Text(r.current_pct.map { "\(LDashFmt.n($0))%" } ?? "--").font(.system(size: 22, weight: .bold).monospacedDigit())
                            .foregroundStyle(LDashFmt.gradeColor(r.current_pct))
                    }
                    Image(systemName: "arrow.right").font(.system(size: 13)).foregroundStyle(Palette.text3)
                    VStack(spacing: 2) {
                        Text("Target").font(Type_.caption).foregroundStyle(Palette.text3)
                        Text("\(LDashFmt.n(r.target_pct ?? targetPct))%").font(.system(size: 22, weight: .bold).monospacedDigit())
                            .foregroundStyle(LDashFmt.gradeColor(r.target_pct ?? targetPct))
                    }
                }
                Text(difficultyText(r.difficulty)).font(Type_.caption.weight(.bold)).foregroundStyle(fc)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(fc.opacity(0.13), in: Capsule())
                    .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
        }
        Card(padding: Space.m) {
            Text("Average needed on remaining assignments").font(Type_.caption).foregroundStyle(Palette.text3)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.surface3)
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(fc)
                        .frame(width: geo.size.width * min(max(r.avg_needed_pct ?? 0, 0), 100) / 100)
                    Text("\(LDashFmt.n(r.avg_needed_pct ?? 0))%").font(Type_.caption.weight(.bold).monospacedDigit()).foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 24)
        }
        ForEach((r.groups ?? []).filter { !$0.assignments.isEmpty }) { g in
            Card(padding: Space.m) {
                HStack {
                    Text(g.name).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Spacer()
                    Text(g.needed_pct.map { "Need \(LDashFmt.n($0))%" } ?? "N/A").font(Type_.caption.weight(.semibold)).foregroundStyle(feasColor(g.feasibility))
                }
                VStack(spacing: 0) {
                    ForEach(g.assignments) { a in
                        Divider().overlay(Palette.line)
                        HStack(spacing: Space.s) {
                            (Text(a.missing?.value == true ? "Missing " : "").foregroundColor(Palette.bad) + Text(a.name).foregroundColor(Palette.text2))
                                .font(Type_.caption).lineLimit(1)
                            Spacer(minLength: Space.s)
                            Text("\(LDashFmt.n(a.needed_score ?? 0))/\(LDashFmt.n(a.points_possible ?? 0))").font(Type_.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Palette.text)
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    private func difficultyText(_ d: String?) -> String {
        switch d {
        case "easy": return "Easily Achievable"
        case "moderate": return "Achievable with Effort"
        case "difficult": return "Challenging but Possible"
        default: return "Not Possible"
        }
    }

    // MARK: Courses

    @ViewBuilder private func coursesTab(_ g: LDashGrades) -> some View {
        let list = g.courses ?? []
        if list.isEmpty {
            LDashEmpty(text: "No grade data yet. Sync your courses first.")
        } else {
            ForEach(list, id: \.course_id) { c in
                Button { openCourse?(c.course_id) } label: {
                    HStack(spacing: Space.m) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.course_name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                                .multilineTextAlignment(.leading)
                            Text("\(c.grade ?? "--")\(c.score.map { " (\(LDashFmt.n($0))%)" } ?? "")")
                                .font(Type_.callout.weight(.semibold)).foregroundStyle(LDashFmt.gradeColor(c.score))
                        }
                        Spacer(minLength: Space.s)
                        LDashRing(percent: c.score ?? 0, size: 44, stroke: 3.5, color: LDashFmt.gradeColor(c.score))
                    }
                    .padding(Space.m + 2)
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScale(amount: 0.985))
            }
        }
    }

    // MARK: Plan

    private var expandedPlan: Set<Int> { Set(LDashJSON.decode(expandedPlanRaw, as: [Int].self) ?? []) }

    @ViewBuilder private var planTab: some View {
        if let a = analytics {
            let list = (a.courses ?? []).filter { !($0.improvable ?? []).isEmpty && $0.score != nil }
            if list.isEmpty {
                LDashEmpty(text: "No improvements available. You're on track!")
            } else {
                Card(padding: Space.m) {
                    Text("Your personalized grade improvement plan. Actions are ranked by impact — focus on the top items first.")
                        .font(Type_.callout).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(list) { c in planCourse(c) }
            }
        } else {
            LDashEmpty(text: "No analytics data")
        }
    }

    private func planCourse(_ c: LDashAnalytics.Course) -> some View {
        let open = expandedPlan.contains(c.id)
        let imp = c.improvable ?? []
        let total = imp.reduce(0) { $0 + ($1.impact ?? 0) }
        let cur = c.score ?? 0
        return LDashList {
            Button {
                var s = expandedPlan
                if open { s.remove(c.id) } else { s.insert(c.id) }
                withAnimation(Motion.standard) { expandedPlanRaw = LDashJSON.encode(Array(s).sorted()) }
            } label: {
                HStack(spacing: Space.m) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Palette.text3)
                        .rotationEffect(.degrees(open ? 90 : 0))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.name).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                        (Text("\(LDashFmt.n(cur))% (\(LDashFmt.letter(cur)))").foregroundColor(LDashFmt.gradeColor(cur)).fontWeight(.semibold)
                         + Text(" → ").foregroundColor(Palette.text3)
                         + Text("\(LDashFmt.n(c.potential_score))% (\(LDashFmt.letter(c.potential_score)))").foregroundColor(LDashFmt.gradeColor(c.potential_score)).fontWeight(.semibold)
                         + Text("  \(imp.count) action\(imp.count == 1 ? "" : "s")").foregroundColor(Palette.text3))
                            .font(Type_.caption).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    Spacer(minLength: Space.s)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("+\(String(format: "%.1f", total))%").font(Type_.callout.weight(.bold).monospacedDigit()).foregroundStyle(Palette.ok)
                        Text("potential").font(.system(size: 10)).foregroundStyle(Palette.text3)
                    }
                }
                .padding(Space.m + 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            if open {
                VStack(alignment: .leading, spacing: Space.m) {
                    planSection("Missing — Submit These", Palette.bad, imp.filter { $0.type == "missing" })
                    planSection("Retake Quizzes — Improve Your Score", Palette.info, imp.filter { $0.type == "retakeable_quiz" })
                    planSection("Upcoming — Don't Miss These", ldashPurple, imp.filter { $0.type == "unsubmitted" })
                }
                .padding(.horizontal, Space.m + 2).padding(.bottom, Space.m + 2).padding(.top, Space.s)
                .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
                .transition(.opacity)
            }
        }
        .sensoryFeedback(.selection, trigger: open)
    }

    @ViewBuilder private func planSection(_ title: String, _ color: Color, _ items: [LDashAnalytics.Improvable]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(title.uppercased()).font(Type_.micro).tracking(0.5).foregroundStyle(color)
                ForEach(items) { planItem($0) }
            }
            .padding(.top, 4)
        }
    }

    private func planItem(_ it: LDashAnalytics.Improvable) -> some View {
        let quiz = it.type == "retakeable_quiz"
        return Button { openAssignment?(it.id) } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        if quiz { Pill(text: "Quiz", tone: .info) }
                        Text(it.name).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    }
                    planDetail(it).font(Type_.caption).foregroundColor(Palette.text3).lineLimit(2)
                }
                Spacer(minLength: Space.s)
                VStack(alignment: .trailing, spacing: 0) {
                    Text("+\(LDashFmt.n(it.impact ?? 0))%").font(Type_.callout.weight(.bold).monospacedDigit()).foregroundStyle(Palette.ok)
                    Text("impact").font(.system(size: 10)).foregroundStyle(Palette.text3)
                }
            }
            .padding(Space.m)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale(amount: 0.985))
    }

    private func planDetail(_ it: LDashAnalytics.Improvable) -> Text {
        let pts = LDashFmt.n(it.points ?? 0)
        switch it.type {
        case "missing":
            return Text("Submit for up to ") + Text("\(pts) pts").foregroundColor(Palette.text).bold()
        case "retakeable_quiz":
            return Text("Currently ") + Text("\(LDashFmt.n(it.current_score ?? 0))/\(pts)").foregroundColor(LDashFmt.gradeColor(it.current_pct)).bold()
                + Text(" (\(LDashFmt.n(it.current_pct ?? 0))%) · \(it.attempts_info ?? "")")
        default:
            let due = LTime.parse(it.due_at).map { " · Due \(LDashFmt.monthDay.string(from: $0))" } ?? ""
            return Text("Worth ") + Text("\(pts) pts").foregroundColor(Palette.text).bold() + Text(due)
        }
    }

    // MARK: Streaks

    private func loadStreak() async {
        guard !streakLoading else { return }
        streakLoading = true
        let s = try? await store.ldashProductivity()
        if s != nil { streakFresh = true }
        withAnimation(Motion.standard) { if let s { streak = s }; streakLoading = false }
    }

    @ViewBuilder private var streaksTab: some View {
        Group {
            if streakLoading && streak == nil {
                ProgressView().tint(Palette.text3).frame(maxWidth: .infinity).padding(Space.l)
            } else if let s = streak {
                streakBody(s)
            } else {
                LDashEmpty(text: "No submission data")
            }
        }
        .task { if streak == nil || !streakFresh { await loadStreak() } }
    }

    @ViewBuilder private func streakBody(_ s: LDashProductivity) -> some View {
        let t = s.timing
        let segs: [(String, Int, Color)] = [("Early", t?.early ?? 0, Palette.ok), ("On Time", t?.on_time ?? 0, Palette.info),
                                            ("Last Minute", t?.last_minute ?? 0, LDashFmt.gradeD), ("Late", t?.late ?? 0, Palette.bad)]
        let total = segs.reduce(0) { $0 + $1.1 }
        Card {
            LDashStreakCounter(current: s.current_streak ?? 0, best: s.longest_streak ?? 0)
            Text("\(s.total_submissions ?? 0) total submissions").font(Type_.caption).foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
        }
        LDashSectionTitle(text: "Submission Timing")
        Card(padding: Space.m) {
            if total > 0 {
                GeometryReader { geo in
                    HStack(spacing: 0) {
                        ForEach(segs.indices, id: \.self) { i in
                            if segs[i].1 > 0 {
                                Rectangle().fill(segs[i].2).frame(width: geo.size.width * CGFloat(segs[i].1) / CGFloat(total))
                            }
                        }
                    }
                }
                .frame(height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            LDashFlowRow(spacing: Space.m) {
                ForEach(segs.indices, id: \.self) { i in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(segs[i].2).frame(width: 8, height: 8)
                        (Text("\(segs[i].0): ") + Text("\(segs[i].1)").bold()).font(Type_.caption).foregroundStyle(Palette.text2)
                    }
                }
            }
            if let avg = s.avg_hours_before_due, avg > 0 {
                Text("Average: \(Int(avg.rounded()))h before deadline").font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        dayOfWeek(s)
        weeklyTrend(s)
        byCourse(s)
    }

    @ViewBuilder private func dayOfWeek(_ s: LDashProductivity) -> some View {
        let labels = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        let counts = s.day_of_week ?? []
        let maxDay = max(counts.max() ?? 1, 1)
        LDashSectionTitle(text: "Day of Week")
        Card(padding: Space.m) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    let n = i < counts.count ? counts[i] : 0
                    let k = Double(n) / Double(maxDay)
                    VStack(spacing: 2) {
                        RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
                            .fill(k > 0 ? ldashPurple.opacity(0.15 + k * 0.7) : Palette.surface2)
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                Text("\(n)").font(Type_.callout.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(k > 0.5 ? Palette.bg : Palette.text)
                            }
                        Text(labels[i]).font(.system(size: 10)).foregroundStyle(Palette.text3)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    @ViewBuilder private func weeklyTrend(_ s: LDashProductivity) -> some View {
        let weeks = s.weekly_trend ?? []
        if !weeks.isEmpty {
            let maxW = max(weeks.map(\.count).max() ?? 1, 1)
            LDashSectionTitle(text: "Weekly Trend")
            Card(padding: Space.m) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(weeks.indices, id: \.self) { i in
                        let w = weeks[i]
                        VStack(spacing: 2) {
                            Text("\(w.count)").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(Palette.text2)
                            UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3, style: .continuous)
                                .fill(ldashPurple.opacity(0.6 + Double(w.count) / Double(maxW) * 0.4))
                                .frame(height: max(CGFloat(w.count) / CGFloat(maxW) * 80, 4))
                            Text(w.label ?? "").font(.system(size: 8)).foregroundStyle(Palette.text3).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 110, alignment: .bottom)
            }
        }
    }

    @ViewBuilder private func byCourse(_ s: LDashProductivity) -> some View {
        let list = s.course_breakdown ?? []
        if !list.isEmpty {
            let maxC = max(list.first?.count ?? 1, 1)
            LDashSectionTitle(text: "By Course")
            Card(padding: Space.m) {
                ForEach(list.indices, id: \.self) { i in
                    let c = list[i]
                    let color = LDashFmt.color(c.color, id: c.course_id)
                    HStack(spacing: Space.m) {
                        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                        Text(c.name).font(Type_.caption).foregroundStyle(Palette.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Palette.surface3)
                                Capsule().fill(color).frame(width: g.size.width * CGFloat(c.count) / CGFloat(maxC))
                            }
                        }
                        .frame(width: 80, height: 6)
                        Text("\(c.count)").font(Type_.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text2)
                            .frame(width: 28, alignment: .trailing)
                    }
                }
            }
        }
    }
}

/// Wrapping row for small legend items (flex-wrap).
private struct LDashFlowRow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { y += rowH + spacing / 2; x = 0; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { y += rowH + spacing / 2; x = bounds.minX; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
