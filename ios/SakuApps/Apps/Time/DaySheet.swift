import SwiftUI

/// Edit one day (day != nil) or the selected days (day == nil). Saving a past work day can start a real
/// catch-up entry on the server; the sheet says so before the Save button.
struct DaySheet: View {
    @ObservedObject var store: TimeStore
    let day: Day?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    @State private var status: DayStatus = .work
    @State private var hours: Double = 8
    @State private var startMin: Int = 8 * 60          // minutes after midnight, always on a quarter hour
    @State private var note = ""
    @State private var busy = false
    @State private var confirmReset = false
    @State private var shot: ShotRef?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    header
                    if let d = live { sitesCard(d) }
                    Card {
                        SectionLabel(text: "Plan")
                        statusPicker
                        if status.hasHours {
                            Divider().overlay(Palette.line)
                            hoursRow
                            Divider().overlay(Palette.line)
                            HStack {
                                Text("Start").font(Type_.body).foregroundStyle(Palette.text)
                                Spacer()
                                // Quarter-hour steps only: the server refuses any other start, so what is shown is what is saved.
                                Picker("Start", selection: $startMin) {
                                    ForEach(Self.quarterHours, id: \.self) { m in
                                        Text(Self.hm(m)).tag(m)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .tint(Palette.text)
                            }
                            Text(valid ? "Ends \(endText) on UKG" : "Start plus hours runs past midnight")
                                .font(Type_.caption).foregroundStyle(valid ? Palette.text3 : Palette.bad)
                        }
                        Divider().overlay(Palette.line)
                        TextField("", text: $note, prompt: Text("Note (optional, used as the UKG late comment)").foregroundColor(Palette.text3),
                                  axis: .vertical)
                            .font(Type_.body).foregroundStyle(Palette.text).lineLimit(1...4)
                            .onChange(of: note) { _, v in if v.count > 300 { note = String(v.prefix(300)) } }
                        if note.count > 240 {
                            Text("\(300 - note.count) characters left").font(Type_.caption).foregroundStyle(Palette.text3)
                                .monospacedDigit()
                        }
                    }
                    if let warn = catchupWarning { Banner(tone: .info, text: warn) }
                    Button(action: save) {
                        if busy { ProgressView().tint(Palette.bg) } else { Text(day == nil ? "Save \(store.selected.count) day\(store.selected.count == 1 ? "" : "s")" : "Save") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy || !valid)
                    if let day, day.isOverride {
                        Button("Back to the default plan") { confirmReset = true }
                            .buttonStyle(SecondaryButtonStyle())
                            .disabled(busy)
                    }
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.foregroundStyle(Palette.text2) }
            }
            .confirmationDialog("Remove your change to this day?", isPresented: $confirmReset, titleVisibility: .visible) {
                Button("Use the default plan", role: .destructive) { reset() }
            }
            .sheet(item: $shot) { s in ShotViewer(store: store, name: s.name, title: s.title) }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .onAppear(perform: load)
    }

    // MARK: parts

    private var header: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(day.map { Dates.format($0.date, "EEEE") } ?? "Set days")
                .font(Type_.callout).foregroundStyle(Palette.text3)
            Text(day.map { Dates.format($0.date, "MMMM d") } ?? "\(store.selected.count) selected")
                .font(Type_.display).foregroundStyle(Palette.text)
            if let day = live {
                HStack(spacing: Space.s) {
                    if day.isOverride { Pill(text: "Changed by you", tone: .info) }
                    if day.source == "holiday" { Pill(text: "Federal holiday") }
                    if let a = store.month?.active[day.date] { Pill(text: a == "running" ? "Entering now" : "Queued", tone: .info) }
                }
                .animation(Motion.quick, value: store.month?.active[day.date])
            } else {
                Text(store.selected.sorted().map { Dates.format($0, "MMM d") }.joined(separator: ", "))
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Saving doesn't enter anything. Tap Run afterwards to submit these days together.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The website's per-site panel: what will happen on UKG and Deltek, or what did happen, with every screenshot.
    /// Re-reads the day from the store so it stays live while a run is going (the month refreshes every 8 s).
    private func sitesCard(_ d: Day) -> some View {
        let act = store.month?.active[d.date]
        return Card {
            SectionLabel(text: "UKG and Deltek")
            if let act {
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small).tint(Palette.info)
                    Text(act == "running" ? "Entering this day on the sites right now…" : "Queued to run shortly…")
                        .font(Type_.callout.weight(.medium)).foregroundStyle(Palette.info)
                }
                .transition(.opacity)
            }
            siteRow("ukg", d)
            Divider().overlay(Palette.line)
            siteRow("deltek", d)
            if d.status == .holiday {
                Divider().overlay(Palette.line)
                Text((d.source == "holiday" ? "\(d.note ?? "Holiday"): federal holiday. " : "")
                     + "The bot leaves this day blank on both sites; you enter it yourself.")
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(Motion.standard, value: act)
    }

    private func siteRow(_ site: String, _ d: Day) -> some View {
        let r: SiteRun? = site == "ukg" ? d.ukg : d.deltek
        let name = SiteName.label(site)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(name).font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                if let r {
                    if let h = r.hours {
                        Text("\(h.hoursText) h").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text2)
                    }
                    Pill(text: r.result.word, tone: r.result.chipTone)
                } else {
                    Pill(text: "Planned")
                }
            }
            if let r {
                if let m = r.message, !m.isEmpty {
                    Text(m).font(Type_.caption).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !r.screenshots.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: Space.s) {
                            ForEach(Array(r.screenshots.enumerated()), id: \.offset) { i, f in
                                Button { shot = ShotRef(name: f, title: "\(name) shot \(i + 1)") } label: {
                                    Label("Shot \(i + 1)", systemImage: "photo")
                                        .font(Type_.caption.weight(.medium)).foregroundStyle(accent)
                                        .padding(.horizontal, Space.m).frame(height: 30)
                                        .background(accent.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            } else {
                Text(planText(site, d)).font(Type_.caption).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Port of the website's "will enter ..." lines, using what is chosen in this sheet right now.
    private func planText(_ site: String, _ d: Day) -> String {
        let today = store.month?.today ?? d.date
        let when = d.date < today ? "as soon as you save" : "at 4:00 PM"
        switch status {
        case .work: return "Will enter \(hours.hoursText) h \(when)."
        case .holac:
            return site == "ukg" ? "Will enter \(hours.hoursText) h as HOLAC (holiday hours) \(when)."
                                 : "Nothing (holiday hours are 0 on Deltek)."
        default: return "Nothing will be entered."
        }
    }

    private var statusPicker: some View {
        let cols = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        return LazyVGrid(columns: cols, spacing: Space.s) {
            ForEach(DayStatus.allCases) { s in
                Button { withAnimation(Motion.quick) { status = s } } label: {
                    Text(s == .holac ? "Holiday hrs" : s.label)
                        .font(Type_.callout.weight(.medium))
                        .foregroundStyle(status == s ? Palette.bg : Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(status == s ? accent : Palette.surface2,
                                    in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var hoursRow: some View {
        HStack {
            Text("Hours").font(Type_.body).foregroundStyle(Palette.text)
            Spacer()
            Button { step(-0.25) } label: { Image(systemName: "minus") }
                .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(hours <= 0.25)
            Text(hours.hoursText).font(.system(size: 20, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.text).frame(minWidth: 56)
                .contentTransition(.numericText())
            Button { step(0.25) } label: { Image(systemName: "plus") }
                .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(hours >= 24)
        }
    }

    // MARK: logic

    /// The day as the store has it now (live during runs), else the snapshot the sheet opened with.
    private var live: Day? { day.map { store.day($0.date) ?? $0 } }

    static let quarterHours: [Int] = Array(stride(from: 0, to: 24 * 60, by: 15))
    static func hm(_ m: Int) -> String { String(format: "%02d:%02d", m / 60, m % 60) }

    private var startHM: String { Self.hm(startMin) }
    private var endMinutes: Int { startMin + Int(hours * 60) }
    private var endText: String { String(format: "%02d:%02d", endMinutes / 60, endMinutes % 60) }
    private var valid: Bool { !status.hasHours || endMinutes <= 24 * 60 }

    /// Mirrors the server: saving a past day as work/holac starts a catch-up entry about a minute later.
    private var catchupWarning: String? {
        guard status.hasHours, let m = store.month else { return nil }
        let dates = day.map { [$0.date] } ?? store.selected.sorted()
        guard day != nil, let d = dates.first, d < m.today else { return nil }
        // Mirrors backend/catchup.py maybe_start: > 31 days back is refused; Holiday hours go to UKG only.
        if let back = Self.daysBetween(d, m.today), back > 31 {
            return "This day is more than 31 days back, so saving won't enter it on the sites. Enter it on UKG and Deltek yourself."
        }
        if m.paused { return "Runs are paused, so saving won't enter anything until you resume." }
        if status == .holac {
            return "This day is in the past. Saving enters it on UKG (Holiday hours; Deltek stays 0) about a minute later."
        }
        return "This day is in the past. Saving enters it on UKG and Deltek about a minute later."
    }

    private static func daysBetween(_ from: String, _ to: String) -> Int? {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        guard let a = f.date(from: String(from.prefix(10))), let b = f.date(from: String(to.prefix(10))) else { return nil }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    private func step(_ d: Double) {
        hours = min(24, max(0.25, hours + d))
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private func load() {
        let src = day ?? store.selected.sorted().first.flatMap { store.day($0) }
        guard let src else { status = .holac; return }
        if day == nil {
            // Several days: like the website, start from the first day's Work / Holiday hours (else Holiday
            // hours) and an empty note, so one day's note is not copied onto all of them.
            status = src.status.hasHours ? src.status : .holac
            note = ""
        } else {
            status = src.status
            note = src.source == "holiday" ? "" : (src.note ?? "")     // the holiday name is not a note
        }
        hours = src.hours ?? 8
        let hm = (src.start ?? store.month?.default_start ?? "08:00").split(separator: ":").compactMap { Int($0) }
        if hm.count == 2, (0..<24).contains(hm[0]), (0..<60).contains(hm[1]) {
            startMin = hm[0] * 60 + (hm[1] / 15) * 15     // snap to a quarter hour so it matches a picker row
        }
    }

    private func save() {
        busy = true
        Task {
            let ok: Bool
            if let day { ok = await store.saveDay(day.date, status: status, hours: hours, start: startHM, note: note) }
            else { ok = await store.saveBulk(status: status, hours: hours, start: startHM, note: note) }
            busy = false
            if ok { UINotificationFeedbackGenerator().notificationOccurred(.success); dismiss() }
        }
    }

    private func reset() {
        guard let day else { return }
        busy = true
        Task { let ok = await store.resetDay(day.date); busy = false; if ok { dismiss() } }
    }
}

struct ShotRef: Identifiable { let name: String; var title: String? = nil; var id: String { name } }

struct ShotViewer: View {
    @ObservedObject var store: TimeStore
    let name: String
    var title: String? = nil
    @State private var image: UIImage?
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(store: TimeStore, name: String, title: String? = nil) {
        self.store = store
        self.name = name
        self.title = title
        _image = State(initialValue: ImagePipeline.shared.cached(TimeStore.shotKey(name)))   // seen before: no spinner
    }

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                if let image { Image(uiImage: image).resizable().scaledToFit().frame(width: 1100) }
                else if failed { EmptyNote(text: "Screenshot not available.").padding() }
                else { ProgressView().tint(Palette.text3).padding(60) }
            }
            .background(Palette.bg)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let image {
                        let pic = Image(uiImage: image)
                        ShareLink(item: pic, preview: SharePreview(title ?? name, image: pic)) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share screenshot")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } }
            }
            .navigationTitle(title ?? name).navigationBarTitleDisplayMode(.inline)
        }
        .task {
            if image != nil { return }
            image = await store.screenshot(name); failed = image == nil
        }
    }
}
