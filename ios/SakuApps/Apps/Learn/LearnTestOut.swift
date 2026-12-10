import SwiftUI

// Ports of components/AutoCompleteModal.jsx (TestOut readings finished by a headless browser on the
// server) and components/TestOutQueueModal.jsx (TestOut quizzes taken by the TestOot browser
// extension, one launch URL at a time). Both write real grades to Canvas, exactly like the web app.

private let ldashSectionLabels: [String: String] = [
    "missing": "Missing", "overdue": "Overdue", "today": "Today", "tomorrow": "Tomorrow",
    "this_week": "This Week", "next_week": "Next Week", "later": "Later", "no_date": "No Due Date",
]
private let ldashEligibleOrder = ["missing", "overdue", "in_progress", "awaiting_grade", "today", "tomorrow", "this_week", "next_week", "later", "no_date", "locked"]

/// One section's items, or every section's (deduplicated, dashboard order) when no section is given.
private func ldashPick(_ groups: [String: [LAssignment]], _ group: String?) -> [LAssignment] {
    if let g = group { return groups[g] ?? [] }
    var seen = Set<Int>()
    var out: [LAssignment] = []
    let keys = ldashEligibleOrder + groups.keys.filter { !ldashEligibleOrder.contains($0) }.sorted()
    for k in keys {
        for a in groups[k] ?? [] where !seen.contains(a.id) { seen.insert(a.id); out.append(a) }
    }
    return out
}

private enum LDashStage { case loading, select, progress, summary }

// MARK: - Shared sheet chrome

private struct LDashSheetFrame<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    let close: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) { content }
                    .padding(Space.l)
                    .padding(.bottom, Space.xl)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Image(systemName: symbol).font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                        Text(title).font(Type_.headline).foregroundStyle(Palette.text).lineLimit(1)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: close) {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.text2)
                            .frame(width: 30, height: 30).background(Palette.surface2, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
            }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
    }
}

private struct LDashErrorBox: View {
    let text: String
    var body: some View {
        Text(text).font(Type_.callout).foregroundStyle(Palette.bad)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.m)
            .background(Palette.bad.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            .transition(.opacity)
    }
}

private struct LDashGradientButton: View {
    let title: String
    let colors: [Color]
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(Type_.headline).foregroundStyle(enabled ? Palette.bg : Palette.text3)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background {
                    if enabled {
                        RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    } else {
                        RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface3)
                    }
                }
        }
        .buttonStyle(PressScale(amount: 0.98))
        .disabled(!enabled)
    }
}

/// The select-all header + ticked rows used by both pickers.
private struct LDashPicker: View {
    let items: [LAssignment]
    @Binding var selected: Set<Int>
    let tint: Color
    var showCode = false

    var body: some View {
        let state: LDashCheck.State_ = selected.count == items.count ? .on : (selected.isEmpty ? .off : .partial)
        LDashList {
            Button {
                withAnimation(Motion.quick) {
                    if selected.count == items.count { selected = [] } else { selected = Set(items.map(\.id)) }
                }
            } label: {
                HStack(spacing: Space.m) {
                    LDashCheck(state: state, tint: tint)
                    Text(selected.count == items.count ? "Deselect all" : "Select all")
                        .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Spacer()
                    Text("\(selected.count) of \(items.count)").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
                .padding(.horizontal, Space.l).frame(height: 48).contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            Divider().overlay(Palette.line)
            ForEach(items) { a in row(a) }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func row(_ a: LAssignment) -> some View {
        let on = selected.contains(a.id)
        return Button {
            withAnimation(Motion.quick) { if on { selected.remove(a.id) } else { selected.insert(a.id) } }
        } label: {
            HStack(spacing: Space.m) {
                LDashCheck(state: on ? .on : .off, tint: tint, size: 16)
                Text(a.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Space.s)
                if showCode, let c = a.course_code, !c.isEmpty {
                    Text(c).font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .lineLimit(1)
                }
                if a.due_at != nil {
                    Text(LDashFmt.due(a.due_at)).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, Space.l).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }
}

/// Counter + bar at the top of the progress screen.
private struct LDashProgressHead: View {
    let status: LDashRun?
    let note: String?
    let colors: [Color]
    var body: some View {
        Card {
            HStack {
                Text(status.map { "\($0.nCompleted + $0.nFailed) / \($0.nTotal)" } ?? "0 / ?")
                    .font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text)
                    .contentTransition(.numericText())
                Spacer()
                if let note { Text(note).font(Type_.caption).foregroundStyle(Palette.text3) }
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface3)
                    Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                        .frame(width: g.size.width * (status?.fraction ?? 0))
                }
            }
            .frame(height: 6)
            .animation(.easeOut(duration: 0.5), value: status?.fraction ?? 0)
        }
    }
}

private struct LDashRunRow: View {
    let index: Int
    let item: LDashRun.Item
    let activeStates: [String]
    let activeTint: Color
    let note: String
    var body: some View {
        let active = activeStates.contains(item.status)
        HStack(spacing: Space.m) {
            ZStack {
                switch item.status {
                case "completed": Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.ok)
                case "failed": Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.bad)
                case "skipped": Text("-").font(Type_.caption).foregroundStyle(Palette.text3)
                case "pending": Text("\(index + 1)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.text3)
                default:
                    if active { ProgressView().controlSize(.small).tint(activeTint) }
                    else { Text("\(index + 1)").font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.text3) }
                }
            }
            .frame(width: 20)
            Text(item.name).font(Type_.callout).lineLimit(1)
                .foregroundStyle(item.status == "completed" ? Palette.text3 : Palette.text)
            Spacer(minLength: Space.s)
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(Palette.text3) }
        }
        .padding(.horizontal, Space.l).frame(minHeight: 40)
        .background(active ? activeTint.opacity(0.08) : Color.clear)
        .animation(Motion.standard, value: item.status)
    }
}

private struct LDashSummaryCard: View {
    let title: String
    let status: LDashRun
    var body: some View {
        Card {
            VStack(spacing: Space.m) {
                Text(title).font(Type_.headline).foregroundStyle(Palette.text)
                HStack(spacing: Space.xl) {
                    stat("\(status.nCompleted)", "Completed", Palette.ok)
                    if status.nFailed > 0 { stat("\(status.nFailed)", "Failed", Palette.bad) }
                    if status.nSkipped > 0 { stat("\(status.nSkipped)", "Skipped", Palette.text3) }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
    private func stat(_ v: String, _ l: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(c)
            Text(l).font(.system(size: 11)).foregroundStyle(Palette.text3)
        }
    }
}

private struct LDashFailedList: View {
    let items: [LDashRun.Item]
    var body: some View {
        let failed = items.filter { $0.status == "failed" }
        if !failed.isEmpty {
            LDashList {
                Text("Failed").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.l).padding(.vertical, Space.m)
                ForEach(failed, id: \.assignment_id) { it in
                    Divider().overlay(Palette.line)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(it.name).font(Type_.callout).foregroundStyle(Palette.text)
                        if let e = it.error, !e.isEmpty {
                            Text(e).font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.l).padding(.vertical, 10)
                }
            }
        }
    }
}

// MARK: - Auto-Complete (readings)

struct LDashAutoCompleteSheet: View {
    @ObservedObject var store: LearnStore
    let group: String?
    let resume: Bool
    let onClose: ((Bool) -> Void)?
    let onDone: (() -> Void)?

    @State private var stage: LDashStage
    @State private var items: [LAssignment] = []
    @State private var selected: Set<Int> = []
    @State private var status: LDashRun?
    @State private var error: String?
    @State private var starting = false
    @State private var finished = false
    @State private var ended = false               // the server lost the run (restart); nothing left to poll
    @Environment(\.dismiss) private var dismiss

    private let colors = [Color(hex: 0xA59BF0), Palette.info]

    init(store: LearnStore, group: String? = nil, resume: Bool = false,
         onClose: ((Bool) -> Void)? = nil, onDone: (() -> Void)? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.group = group
        self.resume = resume
        self.onClose = onClose
        self.onDone = onDone
        _stage = State(initialValue: resume ? .progress : .loading)
    }

    private var label: String {
        if let g = group { return ldashSectionLabels[g] ?? g }
        return resume ? "Readings" : "All"
    }

    var body: some View {
        LDashSheetFrame(title: "Auto-Complete · \(label)", symbol: "bolt.fill", tint: colors[0], close: { dismiss() }) {
            if stage == .loading {
                VStack(spacing: Space.m) {
                    ProgressView().tint(Palette.text3)
                    Text("Loading eligible readings...").font(Type_.callout).foregroundStyle(Palette.text3)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
            }
            if let error { LDashErrorBox(text: error) }
            switch stage {
            case .select: selectView
            case .progress: progressView
            case .summary: summaryView
            case .loading: EmptyView()
            }
        }
        .animation(Motion.standard, value: stage)
        .task { await loadEligible() }
        .task(id: stage) { if stage == .progress { await poll() } }
        .onDisappear(perform: finish)
        .interactiveDismissDisabled(starting)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        let running = stage == .progress && !(status?.isDone ?? false)
        onClose?(running)
        if !running { onDone?() }
    }

    private func loadEligible() async {
        guard !resume, stage == .loading else { return }
        do {
            let groups = try await store.ldashReadingsEligible()
            let list = ldashPick(groups, group)
            withAnimation(Motion.standard) {
                items = list
                selected = Set(list.map(\.id))
                stage = .select
            }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { self.error = LFmt.clean(error); stage = .select }
        }
    }

    private func poll() async {
        while !Task.isCancelled && stage == .progress {
            if let s = try? await store.ldashReadingsStatus() {
                if s.isNone {
                    // The server registers a run before /start answers, so "none" here means it forgot the run
                    // (runs live in memory; a restart drops them).
                    withAnimation(Motion.standard) {
                        error = "Run ended (the server restarted)."
                        ended = true
                        stage = .summary
                    }
                    return
                }
                withAnimation(Motion.standard) { status = s }
                if s.isDone { withAnimation(Motion.standard) { stage = .summary }; return }
            }
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    @ViewBuilder private var selectView: some View {
        if items.isEmpty {
            Card {
                VStack(spacing: 6) {
                    Text("No eligible readings in \(label)").font(Type_.callout).foregroundStyle(Palette.text3)
                    Text("All readings in this section are already completed").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, Space.s)
            }
        } else {
            Text("\(items.count) reading\(items.count == 1 ? "" : "s") found. Each takes ~30 seconds.")
                .font(Type_.caption).foregroundStyle(Palette.text3).padding(.horizontal, 4)
            LDashPicker(items: items, selected: $selected, tint: colors[0])
            LDashGradientButton(title: "Auto-Complete \(selected.count) Reading\(selected.count == 1 ? "" : "s")",
                                colors: colors, enabled: !selected.isEmpty && !starting) { Task { await start() } }
            if !selected.isEmpty {
                Text("~\(Int((Double(selected.count) * 35 / 60).rounded(.up))) min")
                    .font(.system(size: 11)).foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
            }
        }
    }

    private func start() async {
        guard !selected.isEmpty else { return }
        error = nil
        starting = true
        defer { starting = false }
        let ids = items.map(\.id).filter { selected.contains($0) }
        do {
            let r = try await store.ldashReadingsStart(ids)
            if r.ok == true {
                withAnimation(Motion.standard) { status = nil; stage = .progress }
            } else {
                withAnimation(Motion.standard) { error = r.error ?? "Failed to start" }
            }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { self.error = LFmt.clean(error) }
        }
    }

    @ViewBuilder private var progressView: some View {
        let left = status.map { s in Int((Double(s.nTotal - s.nCompleted - s.nFailed - s.nSkipped) * 35 / 60).rounded(.up)) }
        LDashProgressHead(status: status, note: (status != nil && !(status?.isDone ?? true)) ? "~\(left ?? 0) min left" : nil, colors: colors)
        if let s = status {
            LDashList {
                ForEach(Array(s.rows.enumerated()), id: \.element.assignment_id) { i, it in
                    if i > 0 { Divider().overlay(Palette.line) }
                    LDashRunRow(index: i, item: it, activeStates: ["launching", "waiting", "verifying"], activeTint: colors[0],
                                note: it.status == "waiting" ? "opening..." : (it.status == "verifying" ? "checking..." : ""))
                }
            }
        }
        if let s = status, !s.isDone {
            HStack(spacing: Space.s) {
                Button { dismiss() } label: {
                    Text("Run in Background").font(Type_.callout.weight(.semibold)).foregroundStyle(colors[0])
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(colors[0].opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
                .buttonStyle(PressScale(amount: 0.98))
                Button { Task { await store.ldashReadingsCancel() } } label: {
                    Text("Cancel").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                        .padding(.horizontal, Space.xl).frame(minHeight: 46)
                        .background(Palette.bad.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
                .buttonStyle(PressScale(amount: 0.98))
            }
        }
    }

    @ViewBuilder private var summaryView: some View {
        if let s = status {
            LDashSummaryCard(title: ended ? "Run ended" : (s.isCancelled ? "Cancelled" : "Complete"), status: s)
            LDashFailedList(items: s.rows)
            LDashGradientButton(title: "Done", colors: colors) { dismiss() }
        } else if ended {
            LDashGradientButton(title: "Done", colors: colors) { dismiss() }
        }
    }
}

// MARK: - TestOut quiz queue

struct LDashTestOutQueueSheet: View {
    @ObservedObject var store: LearnStore
    let group: String?
    let onClose: (() -> Void)?
    let onDone: (() -> Void)?

    @State private var stage: LDashStage = .loading
    @State private var items: [LAssignment] = []
    @State private var selected: Set<Int> = []
    @State private var status: LDashRun?
    @State private var error: String?
    @State private var queueId: String?
    @State private var starting = false
    @State private var cancelling = false
    @State private var finished = false
    @State private var ended = false               // the server lost the queue (restart); nothing left to poll
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private let colors = [Palette.warn, Color(hex: 0xEF8A8A)]

    init(store: LearnStore, group: String? = nil, onClose: (() -> Void)? = nil, onDone: (() -> Void)? = nil) {
        _store = ObservedObject(wrappedValue: store)
        self.group = group
        self.onClose = onClose
        self.onDone = onDone
    }

    private var label: String {
        if let g = group { return ldashSectionLabels[g] ?? g }
        return "All"
    }

    var body: some View {
        LDashSheetFrame(title: "TestOut Queue · \(label)", symbol: "desktopcomputer", tint: Palette.warn, close: { dismiss() }) {
            if stage == .loading {
                VStack(spacing: Space.m) {
                    ProgressView().tint(Palette.text3)
                    Text("Loading eligible quizzes...").font(Type_.callout).foregroundStyle(Palette.text3)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
            }
            if let error { LDashErrorBox(text: error) }
            switch stage {
            case .select: selectView
            case .progress: progressView
            case .summary: summaryView
            case .loading: EmptyView()
            }
        }
        .animation(Motion.standard, value: stage)
        .task { await loadEligible() }
        .task(id: stage) { if stage == .progress { await poll() } }
        .onDisappear(perform: finish)
        .interactiveDismissDisabled(starting)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onClose?()
        onDone?()
    }

    private func loadEligible() async {
        guard stage == .loading else { return }
        do {
            let groups = try await store.ldashQuizzesEligible()
            let list = ldashPick(groups, group)
            withAnimation(Motion.standard) {
                items = list
                selected = Set(list.map(\.id))
                stage = .select
            }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { self.error = LFmt.clean(error); stage = .select }
        }
    }

    private func poll() async {
        guard let id = queueId else { return }
        while !Task.isCancelled && stage == .progress {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, stage == .progress, !cancelling else { return }
            do {
                let s = try await store.ldashQueueStatus(id)
                withAnimation(Motion.standard) { status = s }
                if s.isDone { withAnimation(Motion.standard) { stage = .summary }; return }
            } catch APIError.server(404, _) {
                // Queues live in the server's memory; 404 = it restarted and the queue is gone.
                withAnimation(Motion.standard) {
                    error = "Run ended (the server restarted)."
                    ended = true
                    stage = .summary
                }
                return
            } catch {
                // a blip; try again on the next tick
            }
        }
    }

    @ViewBuilder private var selectView: some View {
        if items.isEmpty {
            Card {
                VStack(spacing: 6) {
                    Text("No eligible quizzes in \(label)").font(Type_.callout).foregroundStyle(Palette.text3)
                    Text("All quizzes in this section are already completed").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, Space.s)
            }
        } else {
            Text("\(items.count) quiz\(items.count == 1 ? "" : "zes") found. TestOot extension will auto-complete each one.")
                .font(Type_.caption).foregroundStyle(Palette.text3).padding(.horizontal, 4)
            LDashPicker(items: items, selected: $selected, tint: Palette.warn, showCode: true)
            LDashGradientButton(title: "Launch \(selected.count) Quiz\(selected.count == 1 ? "" : "zes")",
                                colors: colors, enabled: !selected.isEmpty && !starting) { Task { await start() } }
            Text("Opens in a new Safari tab. TestOot extension handles each quiz automatically.")
                .font(.system(size: 11)).foregroundStyle(Palette.text3).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
    }

    private func start() async {
        guard !selected.isEmpty else { return }
        error = nil
        starting = true
        defer { starting = false }
        let ids = items.map(\.id).filter { selected.contains($0) }
        do {
            let r = try await store.ldashQueueStart(ids)
            if r.ok == true, let first = r.first_url, let qid = r.queue_id {
                withAnimation(Motion.standard) { queueId = qid; status = nil; stage = .progress }
                if let u = URL(string: first) { openURL(u) }
            } else {
                withAnimation(Motion.standard) { error = r.error ?? "Failed to start queue" }
            }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { self.error = LFmt.clean(error) }
        }
    }

    private func cancel() async {
        guard let id = queueId, !cancelling else { return }
        cancelling = true
        do {
            try await store.ldashQueueCancel(id)
            if let final = try? await store.ldashQueueStatus(id) { status = final }
            withAnimation(Motion.standard) { stage = .summary }
        } catch {
            cancelling = false
        }
    }

    @ViewBuilder private var progressView: some View {
        LDashProgressHead(status: status, note: (status != nil && !(status?.isDone ?? true)) ? "TestOot is working..." : nil, colors: colors)
        if let s = status {
            LDashList {
                ForEach(Array(s.rows.enumerated()), id: \.element.assignment_id) { i, it in
                    if i > 0 { Divider().overlay(Palette.line) }
                    LDashRunRow(index: i, item: it, activeStates: ["active"], activeTint: Palette.warn,
                                note: it.status == "active" ? "in progress..." : (it.score.map { "\(LDashFmt.n($0))%" } ?? ""))
                }
            }
        }
        if let s = status, !s.isDone {
            Button { Task { await cancel() } } label: {
                Text(cancelling ? "Cancelling..." : "Cancel Queue").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(Palette.bad.opacity(0.15), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .opacity(cancelling ? 0.5 : 1)
            }
            .buttonStyle(PressScale(amount: 0.98))
            .disabled(cancelling)
        }
    }

    @ViewBuilder private var summaryView: some View {
        if let s = status {
            LDashSummaryCard(title: ended ? "Run ended" : (s.isCancelled ? "Cancelled" : "Queue Complete"), status: s)
            let done = s.rows.filter { $0.status == "completed" }
            if done.contains(where: { $0.score != nil }) {
                LDashList {
                    Text("Scores").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.warn)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.l).padding(.vertical, Space.m)
                    ForEach(done, id: \.assignment_id) { it in
                        Divider().overlay(Palette.line)
                        HStack {
                            Text(it.name).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                            Spacer(minLength: Space.s)
                            Text(it.score.map { "\(LDashFmt.n($0))%" } ?? "-").font(Type_.callout.weight(.semibold).monospacedDigit())
                                .foregroundStyle(scoreColor(it.score))
                        }
                        .padding(.horizontal, Space.l).frame(minHeight: 40)
                    }
                }
            }
            LDashFailedList(items: s.rows)
            LDashGradientButton(title: "Done", colors: colors) { dismiss() }
        } else if ended {
            LDashGradientButton(title: "Done", colors: colors) { dismiss() }
        }
    }

    private func scoreColor(_ v: Double?) -> Color {
        guard let v else { return Palette.bad }
        return v >= 80 ? Palette.ok : (v >= 60 ? Palette.warn : Palette.bad)
    }
}

// MARK: - Demo fixtures for this area (invented data only)

enum LearnDemoDash {
    private static let lock = NSLock()
    private static var readingRun: (start: Date, ids: [Int], cancelled: Bool)?
    private static var quizRun: (start: Date, ids: [Int], cancelled: Bool)?
    private static var manualLocked: Set<Int> = []

    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    private static func at(_ hours: Double) -> String { iso.string(from: Demo.fixedNow.addingTimeInterval(hours * 3600)) }
    private static func orNull(_ v: Any?) -> Any { v ?? NSNull() }
    private static let host = "https://canvas.example.edu"

    private static let courseNames: [Int: String] = [
        501: "WRIT 110 : Writing About Places", 502: "DATA 140 : Statistics in Practice",
        503: "GEOL 101 : Earth Systems", 504: "MUS 120 : Listening to Film",
        480: "HIST 100 : Cities Through Time", 590: "Student Success Center",
    ]
    private static func code(_ cid: Int) -> String {
        String((courseNames[cid] ?? "").split(separator: ":").first ?? "").trimmingCharacters(in: .whitespaces)
    }

    private static func item(_ id: Int, _ cid: Int, _ name: String, _ dueH: Double?, _ pts: Double, types: String) -> [String: Any] {
        var d: [String: Any] = [:]
        d["id"] = id; d["course_id"] = cid; d["name"] = name
        d["due_at"] = orNull(dueH.map { at($0) })
        d["points_possible"] = pts; d["sub_state"] = "unsubmitted"; d["score"] = NSNull()
        d["late"] = 0; d["missing"] = 0; d["excused"] = 0; d["locked_for_user"] = 0
        d["submission_types_json"] = types
        d["html_url"] = "\(host)/courses/\(cid)/assignments/\(id)"
        d["course_name"] = courseNames[cid] ?? ""; d["course_code"] = code(cid)
        return d
    }

    private static var readings: [[String: Any]] {
        [item(9140, 502, "Reading 9.1: Confidence Intervals", 9.0, 5, types: "[\"external_tool\"]"),
         item(9141, 502, "Reading 9.2: Margin of Error", 58.0, 5, types: "[\"external_tool\"]"),
         item(9142, 502, "Reading 9.3: Interval Width", 82.0, 5, types: "[\"external_tool\"]")]
    }
    private static var quizzes: [[String: Any]] {
        [item(9143, 502, "Practice Quiz 9.4: Intervals", 60.0, 10, types: "[\"external_tool\"]"),
         item(9144, 502, "Practice Quiz 9.5: Sample Size", 84.0, 10, types: "[\"external_tool\"]")]
    }

    static func handle(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)? {
        let parts = path.split(separator: "/").map(String.init)
        switch (method, path) {
        case ("GET", "/api/auto-complete/eligible"):
            let r = readings
            let groups: [String: Any] = ["today": [r[0]], "this_week": [r[1], r[2]]]
            return (200, ["groups": groups, "total": 3] as [String: Any])
        case ("GET", "/api/testout-queue/eligible"):
            let q = quizzes
            let groups: [String: Any] = ["this_week": [q[0], q[1]]]
            return (200, ["groups": groups, "total": 2] as [String: Any])
        case ("POST", "/api/auto-complete/start"):
            let ids = ((body as? [String: Any])?["assignment_ids"] as? [Int]) ?? []
            if ids.isEmpty { return (400, ["error": "No assignments selected"]) }
            lock.lock(); readingRun = (Date(), ids, false); lock.unlock()
            return (200, ["ok": true, "automation_id": "demo01", "count": ids.count] as [String: Any])
        case ("GET", "/api/auto-complete/status"):
            lock.lock(); let run = readingRun; lock.unlock()
            guard let run else { return (200, ["status": "none"]) }
            return (200, runStatus(run, pool: readings, activeWord: "waiting", idKey: "automation_id", idValue: "demo01", scores: false))
        case ("POST", "/api/auto-complete/cancel"):
            lock.lock(); if let r = readingRun { readingRun = (r.start, r.ids, true) }; lock.unlock()
            return (200, ["ok": true])
        case ("POST", "/api/testout-queue/start"):
            let ids = ((body as? [String: Any])?["assignment_ids"] as? [Int]) ?? []
            if ids.isEmpty { return (400, ["error": "No assignments selected"]) }
            lock.lock(); quizRun = (Date(), ids, false); lock.unlock()
            let first = quizzes.first { ($0["id"] as? Int) == ids[0] }
            return (200, ["ok": true, "queue_id": "demoq1", "total": ids.count,
                          "first_url": "\(host)/courses/502/assignments/\(ids[0])",
                          "first_name": (first?["name"] as? String) ?? ""] as [String: Any])
        case ("POST", "/api/grades/target"):
            let b = body as? [String: Any]
            let pct = (b?["target_pct"] as? Double) ?? Double((b?["target_pct"] as? Int) ?? 90)
            return (200, target(pct))
        case ("GET", "/api/grades"): return (200, grades())
        case ("GET", "/api/grades/analytics"): return (200, analytics())
        case ("GET", "/api/analytics/productivity"): return (200, productivity())
        case ("GET", "/api/forecast"): return (200, forecast())
        default: break
        }
        if parts.count == 4, parts[1] == "testout-queue", parts[2] == "status" {
            lock.lock(); let run = quizRun; lock.unlock()
            guard let run else { return (404, ["error": "Queue not found"]) }
            return (200, runStatus(run, pool: quizzes, activeWord: "active", idKey: "queue_id", idValue: parts[3], scores: true))
        }
        if parts.count == 4, parts[1] == "testout-queue", parts[2] == "cancel", method == "DELETE" {
            lock.lock(); if let r = quizRun { quizRun = (r.start, r.ids, true) }; lock.unlock()
            return (200, ["ok": true])
        }
        if parts.count == 4, parts[1] == "assignments", parts[3] == "lock", let id = Int(parts[2]) {
            lock.lock()
            if method == "POST" { manualLocked.insert(id) } else { manualLocked.remove(id) }
            lock.unlock()
            return (200, ["success": true, "locked": method == "POST"] as [String: Any])
        }
        if parts.count == 3, parts[1] == "courses", method == "GET", let cid = Int(parts[2]) {
            if let c = courseDetail(cid) { return (200, c) }
            return (404, ["error": "Course not found"])
        }
        if parts.count == 5, parts[1] == "courses", parts[3] == "grade-change", let cid = Int(parts[2]) {
            return (200, ["success": true, "course": orNull(courseDetail(cid))] as [String: Any])
        }
        return nil
    }

    /// Each item takes 4 s in demo mode; cancelling skips what is left.
    private static func runStatus(_ run: (start: Date, ids: [Int], cancelled: Bool), pool: [[String: Any]], activeWord: String,
                                  idKey: String, idValue: String, scores: Bool) -> [String: Any] {
        let elapsed = Date().timeIntervalSince(run.start)
        let doneCount = Int(elapsed / 4)
        var rows: [[String: Any]] = []
        var completed = 0, failed = 0, skipped = 0
        for (i, id) in run.ids.enumerated() {
            let src = pool.first { ($0["id"] as? Int) == id }
            var r: [String: Any] = ["assignment_id": id, "name": (src?["name"] as? String) ?? "Item \(id)",
                                    "course_id": 502, "error": NSNull(), "score": NSNull()]
            if i < doneCount {
                if i == 2 && !scores {
                    r["status"] = "failed"; r["error"] = "No grade came back from the activity after 90 seconds."; failed += 1
                } else {
                    r["status"] = "completed"; completed += 1
                    if scores { r["score"] = i == 0 ? 92.5 : 85.0 }
                }
            } else if run.cancelled {
                r["status"] = "skipped"; skipped += 1
            } else if i == doneCount {
                r["status"] = activeWord
            } else {
                r["status"] = "pending"
            }
            rows.append(r)
        }
        let done = completed + failed + skipped == run.ids.count
        return [idKey: idValue, "total": run.ids.count, "completed": completed, "failed": failed, "skipped": skipped,
                "cancelled": run.cancelled, "done": done, "started_at": run.start.timeIntervalSince1970,
                "finished_at": NSNull(), "items": rows]
    }

    private static func courseDetail(_ cid: Int) -> [String: Any]? {
        guard let name = courseNames[cid] else { return nil }
        let scores: [Int: Double] = [501: 93.4, 502: 86.2, 503: 78.9, 480: 91.0]
        let letters: [Int: String] = [501: "A", 502: "B", 503: "C", 480: "A"]
        let teacher = cid == 502 ? "Dr. Fenn" : "Prof. Alder"
        let completed = cid == 480
        var d: [String: Any] = [:]
        d["id"] = cid; d["name"] = name; d["code"] = cid == 590 ? "SSC" : code(cid)
        d["term_name"] = completed ? "Spring 2026" : (cid == 590 ? "Default Term" : "Fall 2026")
        d["term_start"] = at(-2400); d["term_end"] = at(600)
        d["color"] = NSNull(); d["workflow_state"] = "available"
        d["status"] = completed ? "completed" : "active"
        d["excluded"] = completed ? 1 : 0
        d["is_service"] = cid == 590
        d["looks_finished"] = false
        d["current_score"] = orNull(scores[cid]); d["current_grade"] = orNull(letters[cid])
        d["final_pct"] = completed ? 91.0 : NSNull(); d["final_letter"] = completed ? "A" : NSNull()
        d["final_letter_manual"] = false
        d["completed_at"] = completed ? at(-4000) : NSNull()
        d["grade_changed_at"] = NSNull(); d["grade_change_prev"] = NSNull()
        d["teachers_json"] = "[{\"id\": 1, \"display_name\": \"\(teacher)\"}]"
        d["syllabus_body"] = cid == 501
            ? "<h3>Course description</h3><p>We read and write about places: neighborhoods, landscapes and rooms. Three essays, weekly journals and a final portfolio.</p><h3>Grading</h3><ul><li>Essays 60%</li><li>Participation 40%</li></ul><p>Office hours Thursday 2 to 4 pm, room 214.</p>"
            : NSNull()
        return d
    }

    private static func grades() -> [String: Any] {
        let c1: [String: Any] = ["course_id": 501, "course_name": "WRIT 110 : Writing About Places", "code": "WRIT 110", "color": NSNull(), "score": 93.4, "grade": "A", "gpa": 4.0]
        let c2: [String: Any] = ["course_id": 502, "course_name": "DATA 140 : Statistics in Practice", "code": "DATA 140", "color": NSNull(), "score": 86.2, "grade": "B", "gpa": 3.0]
        let c3: [String: Any] = ["course_id": 503, "course_name": "GEOL 101 : Earth Systems", "code": "GEOL 101", "color": NSNull(), "score": 78.9, "grade": "C", "gpa": 2.0]
        let d1: [String: Any] = ["course_id": 480, "course_name": "HIST 100 : Cities Through Time", "code": "HIST 100", "color": NSNull(), "term_name": "Spring 2026",
                                 "score": 91.0, "grade": "A", "gpa": 4.0, "grade_changed_at": NSNull()]
        let d2: [String: Any] = ["course_id": 470, "course_name": "ART 101 : Seeing and Drawing", "code": "ART 101", "color": NSNull(), "term_name": "Fall 2025",
                                 "score": 84.0, "grade": "B", "gpa": 3.0, "grade_changed_at": at(-300)]
        return ["gpa": 3.0, "courses_counted": 3, "cumulative_gpa": 3.2, "cumulative_courses_counted": 5,
                "courses": [c1, c2, c3], "completed": [d1, d2]]
    }

    private static func upcoming(_ id: Int, _ name: String, _ dueH: Double, _ pts: Double, quiz: Int? = nil, missing: Bool = false) -> [String: Any] {
        ["id": id, "name": name, "due_at": at(dueH), "points": pts, "locked": false, "missing": missing, "quiz_id": orNull(quiz)]
    }
    private static func improvable(_ id: Int, _ name: String, _ type: String, _ pts: Double, _ impact: Double,
                                   score: Double? = nil, dueH: Double? = nil, attempts: String? = nil) -> [String: Any] {
        var d: [String: Any] = ["id": id, "name": name, "type": type, "points": pts, "impact": impact, "locked": false]
        d["current_score"] = orNull(score)
        d["current_pct"] = orNull(score.map { ($0 / pts * 1000).rounded() / 10 })
        d["due_at"] = orNull(dueH.map { at($0) })
        d["attempts_info"] = orNull(attempts)
        d["quiz_id"] = type == "retakeable_quiz" ? 70 : NSNull()
        return d
    }
    private static func timeline(_ scores: [Double]) -> [[String: Any]] {
        scores.enumerated().map { i, s in ["date": at(Double(i - scores.count) * 168), "score": s] as [String: Any] }
    }
    private static func analyticsCourse(_ id: Int, _ score: Double, _ potential: Double, earned: Double, possible: Double,
                                        graded: Int, total: Int, missing: Int, dist: [String: Int], tl: [Double],
                                        up: [[String: Any]], imp: [[String: Any]]) -> [String: Any] {
        var d: [String: Any] = [:]
        d["id"] = id; d["name"] = courseNames[id] ?? ""; d["color"] = NSNull()
        d["score"] = score; d["grade"] = LDashFmt.letter(score); d["potential_score"] = potential
        d["earned_points"] = earned; d["possible_points"] = possible
        d["graded_count"] = graded; d["total_count"] = total; d["missing_count"] = missing
        d["completion_pct"] = total > 0 ? graded * 100 / total : 0
        d["grade_distribution"] = dist; d["grade_timeline"] = timeline(tl)
        d["upcoming"] = up; d["improvable"] = imp
        return d
    }

    private static func analytics() -> [String: Any] {
        let a501 = analyticsCourse(501, 93.4, 96.1, earned: 140, possible: 150, graded: 9, total: 12, missing: 0,
                                   dist: ["A": 7, "B": 2, "C": 0, "D": 0, "F": 0], tl: [88, 91, 92.5, 93.4],
                                   up: [upcoming(9101, "Essay 3: A Place You Know", 12.6, 100), upcoming(9106, "Peer Review: Essay 3", 108.6, 15)],
                                   imp: [improvable(9101, "Essay 3: A Place You Know", "unsubmitted", 100, 2.7, dueH: 12.6)])
        let a502 = analyticsCourse(502, 86.2, 92.8, earned: 181, possible: 210, graded: 11, total: 16, missing: 1,
                                   dist: ["A": 5, "B": 4, "C": 1, "D": 0, "F": 1], tl: [79, 83, 85, 86.2],
                                   up: [upcoming(9102, "Quiz 9: Confidence Intervals", 10, 20, quiz: 77), upcoming(9105, "Problem Set 10", 84.6, 40),
                                        upcoming(9108, "Project Proposal", 204.6, 50)],
                                   imp: [improvable(9111, "Quiz 7: Sampling", "retakeable_quiz", 20, 1.9, score: 12, attempts: "1 of 3 attempts used"),
                                         improvable(9105, "Problem Set 10", "unsubmitted", 40, 1.6, dueH: 84.6)])
        let a503 = analyticsCourse(503, 78.9, 88.0, earned: 142, possible: 180, graded: 8, total: 13, missing: 1,
                                   dist: ["A": 2, "B": 3, "C": 2, "D": 1, "F": 0], tl: [74, 76, 80, 78.9],
                                   up: [upcoming(9103, "Lab 8: Plate Boundaries", 36.6, 25), upcoming(9107, "Midterm 2 Study Guide", 180.6, 10)],
                                   imp: [improvable(9110, "Lab 7: Rock Cycle", "missing", 25, 4.8),
                                         improvable(9103, "Lab 8: Plate Boundaries", "unsubmitted", 25, 3.1, dueH: 36.6)])
        let dist: [String: Int] = ["A": 14, "B": 9, "C": 3, "D": 1, "F": 1]
        return ["gpa": 3.0, "overall_distribution": dist, "total_graded": 28, "total_ungraded": 13, "total_missing": 2,
                "courses": [a501, a502, a503]]
    }

    private static func productivity() -> [String: Any] {
        let weeks: [[String: Any]] = [("Oct 19", 3), ("Oct 26", 5), ("Nov 02", 4), ("Nov 09", 6), ("Nov 16", 2), ("Nov 23", 4), ("Nov 30", 5), ("Dec 07", 3)]
            .map { ["label": $0.0, "week": $0.0, "count": $0.1] as [String: Any] }
        let breakdown: [[String: Any]] = [
            ["course_id": 502, "name": "DATA 140 : Statistics in Practice", "color": NSNull(), "count": 14] as [String: Any],
            ["course_id": 501, "name": "WRIT 110 : Writing About Places", "color": NSNull(), "count": 11] as [String: Any],
            ["course_id": 503, "name": "GEOL 101 : Earth Systems", "color": NSNull(), "count": 7] as [String: Any],
        ]
        let timing: [String: Any] = ["early": 21, "on_time": 17, "last_minute": 8, "late": 2]
        return ["total_submissions": 48, "avg_hours_before_due": 19.5, "current_streak": 4, "longest_streak": 11,
                "timing": timing, "day_of_week": [9, 7, 8, 6, 4, 3, 11],
                "hour_of_day": Array(repeating: 2, count: 24), "weekly_trend": weeks, "course_breakdown": breakdown]
    }

    private static func target(_ pct: Double) -> [String: Any] {
        let needed = max(0, min(130, (pct - 70) * 2.4 + 40))
        let feas = needed <= 60 ? "easy" : (needed <= 80 ? "moderate" : (needed <= 100 ? "difficult" : "impossible"))
        let r1 = (needed * 0.5 * 10).rounded() / 10
        let a1: [String: Any] = ["id": 9101, "name": "Essay 3: A Place You Know", "points_possible": 100, "needed_score": r1 * 2, "missing": false]
        let a2: [String: Any] = ["id": 9106, "name": "Peer Review: Essay 3", "points_possible": 15, "needed_score": (needed * 0.15 * 10).rounded() / 10, "missing": false]
        let g1: [String: Any] = ["id": 1, "name": "Essays", "weight": 60, "needed_pct": (needed * 10).rounded() / 10, "feasibility": feas, "assignments": [a1]]
        let g2: [String: Any] = ["id": 2, "name": "Participation", "weight": 40, "needed_pct": (needed * 10).rounded() / 10, "feasibility": feas, "assignments": [a2]]
        let r = (needed * 10).rounded() / 10
        return ["target_pct": pct, "current_pct": 93.4, "feasible": needed <= 100, "difficulty": feas, "avg_needed_pct": r,
                "groups": [g1, g2], "remaining_count": 2, "summary": "You need an average of \(LDashFmt.n(r))% on 2 remaining assignments"]
    }

    private static func forecast() -> [String: Any] {
        let dayF: DateFormatter = { let f = DateFormatter(); f.timeZone = LTime.zone; f.dateFormat = "yyyy-MM-dd"; return f }()
        let nameF: DateFormatter = { let f = DateFormatter(); f.timeZone = LTime.zone; f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE"; return f }()
        let numF: DateFormatter = { let f = DateFormatter(); f.timeZone = LTime.zone; f.dateFormat = "d"; return f }()
        let hours: [Double] = [3.5, 1.2, 2.4, 0.5, 4.0, 0, 0.8, 2.2, 1.0, 3.1, 0.4, 0, 1.6, 2.8]
        func fItem(_ id: Int, _ cid: Int, _ name: String, _ pts: Double, _ h: Double) -> [String: Any] {
            ["id": id, "name": name, "course_id": cid, "course_name": courseNames[cid] ?? "", "course_color": NSNull(), "points": pts, "estimated_hours": h]
        }
        var days: [[String: Any]] = []
        for (i, h) in hours.enumerated() {
            let d = Demo.fixedNow.addingTimeInterval(Double(i) * 86400)
            var list: [[String: Any]] = []
            if i == 0 { list = [fItem(9101, 501, "Essay 3: A Place You Know", 100, 3.0), fItem(9102, 502, "Quiz 9: Confidence Intervals", 20, 0.5)] }
            if i == 1 { list = [fItem(9103, 503, "Lab 8: Plate Boundaries", 25, 1.2)] }
            if i == 2 { list = [fItem(9104, 504, "Listening Journal 6", 10, 0.6), fItem(9141, 502, "Reading 9.2: Margin of Error", 5, 0.4)] }
            if i == 4 { list = [fItem(9105, 502, "Problem Set 10", 40, 2.5), fItem(9106, 501, "Peer Review: Essay 3", 15, 1.5)] }
            let intensity = h >= 3 ? "heavy" : (h >= 1.5 ? "moderate" : (h > 0 ? "light" : "none"))
            days.append(["date": dayF.string(from: d), "day_name": nameF.string(from: d), "day_num": Int(numF.string(from: d)) ?? 1,
                         "intensity": intensity, "total_hours": h, "assignments": list])
        }
        let w1: [String: Any] = ["week": 1, "start_date": dayF.string(from: Demo.fixedNow), "assignment_count": 8, "total_hours": 12.4, "intensity": "moderate"]
        let w2: [String: Any] = ["week": 2, "start_date": dayF.string(from: Demo.fixedNow.addingTimeInterval(7 * 86400)), "assignment_count": 6, "total_hours": 11.1, "intensity": "moderate"]
        let w3: [String: Any] = ["week": 3, "start_date": dayF.string(from: Demo.fixedNow.addingTimeInterval(14 * 86400)), "assignment_count": 3, "total_hours": 4.2, "intensity": "light"]
        let w4: [String: Any] = ["week": 4, "start_date": dayF.string(from: Demo.fixedNow.addingTimeInterval(21 * 86400)), "assignment_count": 5, "total_hours": 14.0, "intensity": "heavy"]
        let peak: [String: Any] = ["date": dayF.string(from: Demo.fixedNow.addingTimeInterval(4 * 86400)), "count": 2, "hours": 4.0]
        let summary: [String: Any] = ["assignments": 8, "hours": 12.4, "intensity": "moderate"]
        return ["days": days, "weeks": [w1, w2, w3, w4], "peak_day": peak, "this_week_summary": summary]
    }
}
