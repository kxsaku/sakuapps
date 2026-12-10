import SwiftUI

// MARK: - Root

struct TimeRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.time
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Group {
                switch store.gate {
                case .checking:
                    ConnectingView()
                case .enterPin, .createPin:
                    PinEntry(appName: "SakuTime", creating: store.gate == .createPin) { pin in
                        await store.submitPin(pin, creating: store.gate == .createPin)
                    }
                case .unreachable(let msg):
                    UnreachableView(appName: "SakuTime", message: msg) {
                        store.gate = .checking; Task { await store.start() }
                    }
                case .open:
                    TimeHome(store: store)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        .onChange(of: phase) { _, p in
            // Back from the background with no connection yet: try again instead of waiting forever.
            if p == .active, store.gate.needsRetry {
                Task { await store.start() }
            }
        }
        .onDisappear { store.leave() }
    }
}

// MARK: - Home

struct TimeHome: View {
    @ObservedObject var store: TimeStore
    @State private var openDay: Day?
    @State private var bulkOpen = false
    @State private var showCodes = false
    @State private var confirmRun = false
    @State private var confirmPause = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                MonthHeader(store: store)
                notices
                CalendarCard(store: store) { day in
                    if store.selecting { store.toggle(day.date) } else { openDay = day }
                }
                ReconCard(month: store.month)
                RunsCard(runs: store.runs)
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.s)
            .padding(.bottom, store.selecting ? 120 : Space.xxl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable { await store.refreshAll() }
        .navigationTitle("SakuTime")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if store.selecting {
                    Button("Done") { store.endSelecting() }.font(Type_.body.weight(.semibold))
                } else {
                    Menu {
                        Button { store.beginSelecting() } label: { Label("Select days", systemImage: "checklist") }
                        Button { showCodes = true } label: { Label("Charge codes", systemImage: "number") }
                        if let m = store.month {
                            if m.paused {
                                Button { Task { await store.setPaused(false) } } label: { Label("Resume runs", systemImage: "play") }
                                    .disabled(m.pause_flag)
                            } else {
                                Button { confirmPause = true } label: { Label("Pause all runs", systemImage: "pause") }
                            }
                        }
                        Divider()
                        Button(role: .destructive) { Task { await store.signOut() } } label: {
                            Label("Sign out of SakuTime", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .overlay(alignment: .bottom) { if store.selecting { selectionBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .sheet(item: $openDay) { d in DaySheet(store: store, day: d) }
        .sheet(isPresented: $bulkOpen) { DaySheet(store: store, day: nil) }
        .navigationDestination(isPresented: $showCodes) { CodesView(store: store) }
        .confirmationDialog("Pause all timesheet runs?", isPresented: $confirmPause, titleVisibility: .visible) {
            Button("Pause runs") { Task { await store.setPaused(true) } }
        } message: { Text("Nothing is entered on UKG or Deltek until you resume, including the 4:00 PM run.") }
        .confirmationDialog(runTitle, isPresented: $confirmRun, titleVisibility: .visible) {
            Button("Submit \(store.selected.count) day\(store.selected.count == 1 ? "" : "s")") { Task { await store.runSelected() } }
        } message: {
            Text("Each day is entered the same way the 4:00 PM run does it, oldest first. Days that can't run yet are skipped with a reason.")
        }
        .onChange(of: phase) { _, p in if p == .active { Task { await store.refreshAll(quiet: true) } } else { store.stopPolling() } }
        .onAppear(perform: demoOpen)
    }

    private var runTitle: String { "Submit \(store.selected.count) day\(store.selected.count == 1 ? "" : "s") to UKG and Deltek?" }

    @ViewBuilder private var notices: some View {
        if let m = store.month {
            VStack(spacing: Space.s) {
                if m.paused {
                    Banner(tone: .warn, text: m.pause_flag
                           ? "Paused by the PAUSED file on docker-host. Nothing runs until it's removed."
                           : "Paused. No timesheet runs until you resume.") {
                        if !m.pause_flag {
                            Button("Resume") { Task { await store.setPaused(false) } }
                                .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    }
                }
                ForEach(m.login_blocked, id: \.self) { site in
                    Banner(tone: .bad, text: "\(SiteName.label(site)) sign-in failed earlier, so the bot stopped trying to keep your account from locking. Check you can sign in to \(SiteName.label(site)) yourself, then allow runs again.") {
                        Button("Allow") { Task { await store.allowRuns(site: site) } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                ForEach(m.reminders, id: \.self) { r in Banner(tone: .info, text: r.text) }
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(store.selected.isEmpty ? "No days selected" : "\(store.selected.count) day\(store.selected.count == 1 ? "" : "s") selected")
                    .font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                    .monospacedDigit()
                Text("Tap days to select them (you can switch months).")
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Set days") { bulkOpen = true }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(store.selected.isEmpty)
            Button("Run") { confirmRun = true }
                .buttonStyle(CompactPrimary())
                .disabled(store.selected.isEmpty)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.s)
        .frame(minHeight: 64)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
        .padding(.horizontal, Space.l)
        .padding(.bottom, Space.s)
    }

    // Screenshot job: open a specific state directly.
    private func demoOpen() {
        guard Demo.isOn, let s = Demo.screen else { return }
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            switch s {
            case "time.day": openDay = store.day(TimeDemo.pastDay)
            case "time.today": openDay = store.day(TimeDemo.today)
            case "time.failed": openDay = store.day(TimeDemo.failedDay)
            case "time.holiday":
                store.ym = "2026-12"
                openDay = store.day(TimeDemo.holiday)
            case "time.select":
                store.beginSelecting()
                TimeDemo.selection.forEach { store.selected.insert($0) }
            case "time.codes": showCodes = true
            default: break
            }
        }
    }
}

struct CompactPrimary: ButtonStyle {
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
    }
}

// MARK: - Month header

private struct MonthHeader: View {
    @ObservedObject var store: TimeStore
    var body: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Type_.title).foregroundStyle(Palette.text)
                    .contentTransition(.opacity)
                Text(subtitle).font(Type_.caption).foregroundStyle(store.month?.paused == true ? Palette.warn : Palette.text3)
            }
            Spacer()
            IconButton(symbol: "chevron.left", label: "Previous month") { store.shiftMonth(-1) }
            IconButton(symbol: "chevron.right", label: "Next month") { store.shiftMonth(1) }
        }
        .animation(Motion.quick, value: store.ym)
    }
    private var title: String {
        guard let ym = store.ym ?? store.month?.ym else { return " " }
        return Dates.format(ym + "-01", "MMMM yyyy")
    }
    private var subtitle: String {
        guard let m = store.month else { return " " }
        let stage = "Stage \(m.stage)"
        if m.paused { return stage + " · Paused" }
        if !m.active.isEmpty { return stage + " · Entering \(m.active.count) day\(m.active.count == 1 ? "" : "s") now" }
        return stage + (m.stage < 3 ? " · Rehearsal only, nothing is submitted" : " · Runs weekdays at 4:00 PM")
    }
}

// MARK: - Calendar

private struct CalendarCard: View {
    @ObservedObject var store: TimeStore
    let tap: (Day) -> Void
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 5), count: 7)

    var body: some View {
        Card(padding: Space.m) {
            LazyVGrid(columns: cols, spacing: 5) {
                ForEach(["M", "T", "W", "T", "F", "S", "S"].indices, id: \.self) { i in
                    Text(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][i]).font(Type_.micro)
                        .foregroundStyle(Palette.text3).frame(maxWidth: .infinity)
                }
                if let m = store.month {
                    ForEach(0..<lead(m), id: \.self) { _ in Color.clear.frame(height: 62) }
                    ForEach(m.days) { d in
                        DayCell(day: d, today: m.today, active: m.active[d.date],
                                selected: store.selected.contains(d.date), selecting: store.selecting)
                            .onTapGesture { tap(d) }
                    }
                } else {
                    ForEach(0..<35, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: Radius.s, style: .continuous).fill(Palette.surface2).frame(height: 62)
                    }
                }
            }
            .opacity(store.loadingMonth && store.month != nil ? 0.55 : 1)
            .animation(Motion.quick, value: store.loadingMonth)
            Legend()
        }
    }
    private func lead(_ m: Month) -> Int {
        let d = Dates.date(m.ym + "-01")
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return (cal.component(.weekday, from: d) + 5) % 7          // Monday first
    }
}

private struct DayCell: View {
    let day: Day
    let today: String
    let active: String?
    let selected: Bool
    let selecting: Bool
    @Environment(\.appAccent) private var accent

    var body: some View {
        let quiet = !day.status.hasHours && day.deltek == nil && day.ukg == nil
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 3) {
                Text("\(day.dayNumber)").font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(day.date == today ? accent : (quiet ? Palette.text3 : Palette.text))
                Spacer(minLength: 0)
                if day.isOverride { Circle().fill(accent).frame(width: 5, height: 5).accessibilityLabel("Changed by you") }
            }
            Spacer(minLength: 0)
            Text(shortLabel).font(.system(size: 11, weight: .medium))
                .foregroundStyle(quiet ? Palette.text3 : Palette.text2)
                .lineLimit(1).minimumScaleFactor(0.75)
            if day.status.hasHours || day.deltek != nil || day.ukg != nil {
                HStack(spacing: 3) {
                    SiteMark(letter: "U", run: day.ukg, running: active != nil)
                    SiteMark(letter: "D", run: day.deltek, running: active != nil)
                }
            } else {
                Color.clear.frame(height: 14)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62, alignment: .topLeading)
        .background(background, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous)
            .strokeBorder(border, lineWidth: selected || day.date == today || active != nil ? 1.5 : 0))
        .contentShape(Rectangle())
        .animation(Motion.quick, value: selected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Dates.format(day.date, "EEEE, MMMM d")), \(day.status.label)")
    }

    private var background: Color {
        if selected { return accent.opacity(0.20) }
        return day.status.hasHours ? Palette.surface2 : Palette.surface1
    }
    private var border: Color {
        if selected { return accent }
        if active != nil { return Palette.info }          // a run is entering this day now
        return day.date == today ? accent.opacity(0.7) : .clear
    }
    private var shortLabel: String {
        switch day.status {
        case .work: return "\(day.hours?.hoursText ?? "8") h"
        case .holac: return "HOL \(day.hours?.hoursText ?? "8")"
        case .holiday: return "Holiday"
        case .sick: return "Sick"
        case .pto: return "PTO"
        case .off: return "Off"
        }
    }
}

private struct SiteMark: View {
    let letter: String
    let run: SiteRun?
    let running: Bool
    var body: some View {
        let tone: Color = running ? Palette.info : (run.map { $0.result.chipTone.color } ?? Palette.text3)
        Text(letter)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(run == nil && !running ? Palette.text3 : tone)
            .frame(width: 15, height: 14)
            .background(run == nil && !running ? Color.clear : tone.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                .strokeBorder(run == nil && !running ? Palette.lineStrong : .clear, lineWidth: 1))
    }
}

private struct Legend: View {
    var body: some View {
        // Same six states as the website's legend.
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading),
                            GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: Space.xs) {
            item(Palette.ok, "Verified")
            item(Palette.info, "Entered")
            item(Palette.warn, "Mismatch")
            item(Palette.bad, "Failed")
            item(Palette.text3, "Skipped")
            item(Palette.lineStrong, "Planned")
        }
        .padding(.top, Space.xs)
    }
    private func item(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 8, height: 8)
            Text(t).font(Type_.caption).foregroundStyle(Palette.text3)
        }
    }
}

// MARK: - Reconciliation

private struct ReconCard: View {
    let month: Month?
    var body: some View {
        Card {
            SectionLabel(text: "Reconciliation")
            if let r = month?.reconcile {
                Grid(alignment: .leading, horizontalSpacing: Space.m, verticalSpacing: Space.s) {
                    GridRow {
                        Text("").gridColumnAlignment(.leading)
                        Text("UKG").font(Type_.caption).foregroundStyle(Palette.text3).gridColumnAlignment(.trailing)
                        Text("Deltek").font(Type_.caption).foregroundStyle(Palette.text3).gridColumnAlignment(.trailing)
                    }
                    row("This month", r.month.ukg, r.month.deltek, r.month.mismatch)
                    ForEach(r.periods, id: \.end) { p in
                        row("Pay period to \(Dates.format(p.end, "MMM d"))", p.ukg, p.deltek, p.mismatch)
                    }
                    ForEach(r.days.filter(\.mismatch), id: \.date) { d in
                        row(Dates.format(d.date, "EEE MMM d"), d.ukg, d.deltek, true)
                    }
                }
                if !r.ukg_anchor_known {
                    EmptyNote(text: "UKG pay periods appear once a real period end date has been recorded.")
                } else if r.days.isEmpty {
                    EmptyNote(text: "No entries recorded this month yet.")
                }
            } else {
                Placeholder(height: 64)
            }
        }
    }
    @ViewBuilder private func row(_ label: String, _ u: Double?, _ k: Double?, _ mm: Bool) -> some View {
        GridRow {
            HStack(spacing: Space.s) {
                Text(label).font(Type_.callout).foregroundStyle(Palette.text)
                if mm { Pill(text: "Mismatch", tone: .warn) }
            }
            Text(u.map { $0.hoursText } ?? "–").font(Type_.callout.monospacedDigit())
                .foregroundStyle(mm ? Palette.warn : Palette.text2)
            Text(k.map { $0.hoursText } ?? "–").font(Type_.callout.monospacedDigit())
                .foregroundStyle(mm ? Palette.warn : Palette.text2)
        }
    }
}

// MARK: - Recent runs

private struct RunsCard: View {
    let runs: [RunRow]?
    @State private var expanded: Int?
    var body: some View {
        Card {
            SectionLabel(text: "Recent runs")
            if let runs {
                if runs.isEmpty { EmptyNote(text: "No runs yet.") }
                VStack(spacing: 0) {
                    ForEach(Array(runs.enumerated()), id: \.element.id) { i, r in
                        if i > 0 { Rectangle().fill(Palette.line).frame(height: 1) }
                        Button { withAnimation(Motion.standard) { expanded = expanded == r.id ? nil : r.id } } label: {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                HStack {
                                    Text(r.date.map { Dates.format($0, "EEE, MMM d") } ?? "")
                                        .font(Type_.callout).foregroundStyle(Palette.text)
                                    Text(SiteName.label(r.site)).font(Type_.callout).foregroundStyle(Palette.text3)
                                    Spacer()
                                    Pill(text: word(r), tone: r.res?.tone ?? .neutral)
                                }
                                if expanded == r.id, let msg = r.message {
                                    Text(msg).font(Type_.caption).foregroundStyle(Palette.text2)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .transition(.opacity)
                                }
                            }
                            .padding(.vertical, Space.m)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                ForEach(0..<3, id: \.self) { _ in Placeholder(height: 18).padding(.vertical, 8) }
            }
            Text("To enter days yourself, choose Select days in the menu, tap the days, then Run.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private func word(_ r: RunRow) -> String {
        switch r.res {
        case .verified, .entered: return "Done"
        case .mismatch, .failed: return "Needs you"
        case .skipped: return "Skipped"
        case .planned: return "Rehearsal"
        case nil: return r.result.capitalized
        }
    }
}
