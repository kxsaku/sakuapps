import SwiftUI

// MARK: - Status (always on screen)

/// The one thing that must never be ambiguous: simulated (where, for how long, is it holding) or real.
struct SpoofStatusCard: View {
    @ObservedObject var store: SpoofStore
    /// One line while searching.
    let compact: Bool
    let onClear: () -> Void
    @Environment(\.appAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Face: Equatable { case loading, problem, setting, clearing, active, unconfirmed, real }
    private var face: Face {
        switch store.action {
        case .setting: return .setting
        case .clearing: return .clearing
        case .idle: break
        }
        if store.isActive { return .active }
        if store.status == nil { return store.statusError != nil ? .problem : .loading }
        if store.status?.unconfirmed == true { return .unconfirmed }
        return .real
    }

    var body: some View {
        let f = face
        VStack(alignment: .leading, spacing: 0) {
            if compact { compactRow(f) } else { full(f) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Palette.surface1)
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [accent.opacity(0.20), accent.opacity(0.03)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .opacity(f == .active || f == .setting ? 1 : 0)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(f == .active || f == .setting ? accent.opacity(0.38) : Palette.line, lineWidth: 1)
        }
        .animation(Motion.motion(Motion.standard, reduced: reduceMotion), value: f)
        .animation(Motion.motion(Motion.standard, reduced: reduceMotion), value: compact)
        .accessibilityElement(children: .contain)
    }

    // MARK: compact

    private func compactRow(_ f: Face) -> some View {
        HStack(spacing: Space.s) {
            Circle().fill(f == .active || f == .setting ? accent : f == .real ? Palette.ok : f == .unconfirmed ? Palette.warn : Palette.text3).frame(width: 8, height: 8)
            Text(compactText(f)).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
            Spacer(minLength: Space.s)
            if f == .active || f == .unconfirmed {
                Button(action: onClear) {
                    Text("Real location").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.bg)
                        .padding(.horizontal, 12).frame(height: 30).background(accent, in: Capsule())
                }
                .buttonStyle(PressScale(amount: 0.95))
            }
        }
        .padding(.horizontal, Space.l)
        .frame(height: 46)
        .transition(.opacity)
    }

    private func compactText(_ f: Face) -> String {
        switch f {
        case .active: return "Simulated: \(store.status?.label ?? "a place")"
        case .setting: return "Setting location"
        case .clearing: return "Returning to real location"
        case .real: return "Real location"
        case .unconfirmed: return "Real location not confirmed"
        case .problem: return "Can't reach SakuSpoof"
        case .loading: return "Checking"
        }
    }

    // MARK: full

    @ViewBuilder private func full(_ f: Face) -> some View {
        switch f {
        case .active: active.transition(.opacity)
        case .setting: setting.transition(.opacity)
        case .clearing: clearing.transition(.opacity)
        case .real: real.transition(.opacity)
        case .unconfirmed: unconfirmed.transition(.opacity)
        case .problem: problem.transition(.opacity)
        case .loading:
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small).tint(Palette.text3)
                Text("Checking where your iPhone says it is").font(Type_.callout).foregroundStyle(Palette.text2)
            }
            .padding(Space.l)
        }
    }

    private var active: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if store.status?.trip != nil {
                SpoofTripStatusView(store: store)
                offlineNote
            } else {
            HStack(alignment: .center, spacing: Space.l) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        SpoofPulse(color: accent, size: 8, reach: 2.8, period: 2.6)
                        Text("LOCATION IS SIMULATED").font(Type_.label).tracking(0.8).foregroundStyle(accent)
                    }
                    Text(store.status?.label ?? "Unnamed place")
                        .font(.system(size: 23, weight: .semibold)).foregroundStyle(Palette.text)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    healthLine
                }
                Spacer(minLength: 0)
                SpoofCountdownRing(started: store.started, deadline: store.deadline)
            }
            offlineNote
            if !store.health.holding {
                Text(store.health.detail(acceptedAgo: store.status?.seconds_since_accepted))
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            }
            SpoofActiveButtons(store: store, onClear: onClear)
        }
        .padding(Space.l)
    }

    private var healthLine: some View {
        let h = store.health
        return HStack(spacing: 6) {
            Circle().fill(h.tone.color).frame(width: 7, height: 7)
            Text(h.title).fontWeight(.semibold).foregroundStyle(h == .live ? Palette.text2 : h.tone.color)
            if let d = store.deadline {
                Text("until \(SpoofFormat.clock(d))").foregroundStyle(Palette.text3)
            }
        }
        .font(Type_.caption)
        .lineLimit(1)
    }

    private var setting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("SETTING LOCATION").font(Type_.label).tracking(0.8).foregroundStyle(accent)
            Text(settingLabel).font(.system(size: 23, weight: .semibold)).foregroundStyle(Palette.text)
                .lineLimit(2).minimumScaleFactor(0.85)
            HStack {
                Text("Talking to your iPhone. This can take up to 40 seconds.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.s)
                SpoofElapsed(since: actionSince)
            }
            .font(Type_.caption).foregroundStyle(Palette.text2)
            SpoofSweep(color: accent).padding(.top, 4)
        }
        .padding(Space.l)
    }

    private var clearing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("RETURNING TO REAL LOCATION").font(Type_.label).tracking(0.8).foregroundStyle(Palette.text3)
            Text("Real location").font(.system(size: 23, weight: .semibold)).foregroundStyle(Palette.text)
            HStack {
                Text("Telling your iPhone to use its own location again.")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.s)
                SpoofElapsed(since: actionSince)
            }
            .font(Type_.caption).foregroundStyle(Palette.text2)
            SpoofSweep(color: Palette.text2).padding(.top, 4)
        }
        .padding(Space.l)
    }

    private var settingLabel: String {
        if case .setting(let l, _) = store.action { return l }
        return ""
    }
    private var actionSince: Date {
        switch store.action {
        case .setting(_, let d): return d
        case .clearing(let d): return d
        case .idle: return Date()
        }
    }

    private var real: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Circle().fill(store.statusError == nil ? Palette.ok : Palette.warn).frame(width: 8, height: 8)
                    Text("LOCATION").font(Type_.label).tracking(0.8).foregroundStyle(Palette.text3)
                    Spacer(minLength: 0)
                    if !store.statusFresh { Text("Checking").font(Type_.micro).foregroundStyle(Palette.text3) }
                }
                Text("Real location").font(.system(size: 26, weight: .semibold)).foregroundStyle(Palette.text)
                Text(realDetail).font(Type_.callout).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            offlineNote
            if let n = store.clearedNote {
                Banner(tone: .info, text: n) {
                    Button("OK") { withAnimation(Motion.standard) { store.clearedNote = nil } }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            } else if store.status?.install_running == true {
                Banner(tone: .warn, text: "An app is installing on your iPhone. Starting now waits for it to finish.")
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(Space.l)
    }

    private var realDetail: String {
        guard let s = store.status, let p = s.place else {
            return store.draft == nil ? "Tap the map or search to choose a place to simulate." : "Your iPhone reports where it really is."
        }
        if let e = store.local(s.ended) {
            let why = s.ended_why == "time limit" ? "at its time limit" : "when you stopped it"
            return "\(p) ended \(SpoofFormat.ago(e)), \(why)."
        }
        return "Last simulated: \(p)."
    }

    private var unconfirmed: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: 8) {
                Circle().fill(Palette.warn).frame(width: 8, height: 8)
                Text("NOT CONFIRMED").font(Type_.label).tracking(0.8).foregroundStyle(Palette.warn)
            }
            Text("Your iPhone may still say \(store.status?.place ?? "the old spot")")
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("It did not answer when the simulated location ended. Unlock it on Wi-Fi with Tailscale on, then try again. Restarting it always clears the location.")
                .font(Type_.callout).foregroundStyle(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onClear) {
                HStack(spacing: 8) {
                    Image(systemName: "location.fill").font(.system(size: 15, weight: .semibold))
                    Text("Real location")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(Space.l)
    }

    /// The server is not answering: say that what is shown is the last known state, never pass it off as live.
    @ViewBuilder private var offlineNote: some View {
        if store.statusError != nil, let at = store.statusAt {
            Text("Can't check right now. This was the state \(SpoofFormat.ago(at)).")
                .font(Type_.caption).foregroundStyle(Palette.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var problem: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Can't reach SakuSpoof").font(Type_.headline).foregroundStyle(Palette.text)
            Text(store.statusError ?? "").font(Type_.callout).foregroundStyle(Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await store.refreshStatus() } }
                .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        .padding(Space.l)
    }
}

enum SpoofFormat {
    static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.dateStyle = .none; f.timeStyle = .short
        return f.string(from: d)
    }
    static func ago(_ d: Date) -> String {
        let s = max(0, Date().timeIntervalSince(d))
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if Calendar.current.isDateInToday(d) { return "at \(clock(d))" }
        let f = RelativeDateTimeFormatter(); f.unitsStyle = .full
        return f.localizedString(for: d, relativeTo: Date())
    }
    static func remaining(_ s: TimeInterval) -> String {
        let t = max(0, Int(s.rounded(.up)))
        let h = t / 3600, m = (t % 3600) / 60, sec = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

/// "11:24", ticking once a second.
struct SpoofCountdown: View {
    let deadline: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(SpoofFormat.remaining(deadline.timeIntervalSince(ctx.date)))
                .contentTransition(.numericText(countsDown: true))
                .animation(Motion.quick, value: Int(deadline.timeIntervalSince(ctx.date)))
        }
    }
}

/// The ring in the status card: time left as a drained arc, with the countdown inside.
struct SpoofCountdownRing: View {
    let started: Date?
    let deadline: Date?
    @Environment(\.appAccent) private var accent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let left = deadline.map { max(0, $0.timeIntervalSince(ctx.date)) } ?? 0
            let total = max(1, (deadline ?? ctx.date).timeIntervalSince(started ?? ctx.date))
            let fraction = deadline == nil ? 1 : min(1, left / total)
            ZStack {
                Circle().stroke(Palette.surface3, lineWidth: 5)
                Circle()
                    .trim(from: 0, to: max(0.004, fraction))
                    .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 1), value: fraction)
                if deadline != nil {
                    VStack(spacing: 0) {
                        Text(SpoofFormat.remaining(left))
                            .font(.system(size: left >= 3600 ? 14 : 17, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(Palette.text)
                            .contentTransition(.numericText(countsDown: true))
                            .animation(Motion.quick, value: Int(left))
                        Text("left").font(.system(size: 10, weight: .medium)).foregroundStyle(Palette.text3)
                    }
                }
            }
            .frame(width: 76, height: 76)
            .accessibilityElement()
            .accessibilityLabel("Time left")
            .accessibilityValue(SpoofFormat.remaining(left))
        }
    }
}

/// Seconds a long action has been running.
struct SpoofElapsed: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { ctx in
            Text("\(max(0, Int(ctx.date.timeIntervalSince(since)))) s").monospacedDigit().foregroundStyle(Palette.text3)
        }
    }
}

/// A thin light that travels along a track while the phone is being asked. Still under Reduce Motion.
struct SpoofSweep: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        GeometryReader { g in
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
                let e = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                let w = g.size.width * 0.34
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface3)
                    Capsule().fill(LinearGradient(colors: [color.opacity(0), color, color.opacity(0)], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w)
                        .offset(x: reduceMotion ? g.size.width / 2 - w / 2 : -w + (g.size.width + w) * e)
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

// MARK: - Search field

struct SpoofSearchField: View {
    @ObservedObject var search: SpoofSearch
    var focused: FocusState<Bool>.Binding
    let active: Bool
    var prompt = "Search for a place"
    let cancel: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: Space.m) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text3)
                TextField("", text: $search.query, prompt: Text(prompt).foregroundColor(Palette.text3))
                    .font(Type_.body)
                    .foregroundStyle(Palette.text)
                    .focused(focused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.words)
                if !search.query.isEmpty {
                    Button { search.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(Palette.text3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, Space.m)
            .frame(height: 46)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(focused.wrappedValue ? accent.opacity(0.7) : Palette.line, lineWidth: 1))
            if active {
                Button("Cancel", action: cancel)
                    .font(Type_.body).foregroundStyle(Palette.text2)
                    .buttonStyle(.plain)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
    }
}

// MARK: - The place being prepared

struct SpoofDraftCard: View {
    @ObservedObject var store: SpoofStore
    @ObservedObject var trip: SpoofTripModel
    let draft: SpoofDraft
    let pickStart: () -> Void
    let start: () -> Void
    let save: () -> Void
    let discard: () -> Void
    let info: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.isActive ? "NEXT PLACE" : "CHOSEN PLACE").font(Type_.label).tracking(0.8).foregroundStyle(Palette.text3)
                    Group {
                        if draft.resolving || draft.label.isEmpty {
                            Text("Naming this spot").foregroundStyle(Palette.text3)
                        } else {
                            Text(draft.label).foregroundStyle(Palette.text)
                        }
                    }
                    .font(.system(size: 20, weight: .semibold))
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .contentTransition(.opacity)
                    Group {
                        if !draft.subtitle.isEmpty, !draft.resolving {
                            Text(draft.subtitle).foregroundStyle(Palette.text2)
                        } else {
                            Text(draft.coordText).monospacedDigit().foregroundStyle(Palette.text3)
                        }
                    }
                    .font(Type_.caption).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                smallIcon("bookmark", "Save to favourites", action: save)
                smallIcon("xmark", "Discard this place", action: discard)
            }

            SpoofModePicker(mode: $trip.mode)

            if trip.mode != .stay {
                SpoofTripSetup(store: store, trip: trip, draft: draft, pickStart: pickStart)
                    .transition(.opacity)
            } else {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Stay here for").font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text2)
                SpoofDurationPicker(minutes: $store.minutes)
            }

            if let p = store.setProblem {
                Banner(tone: .bad, text: p).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }

            Button(action: start) {
                Text(store.isActive ? "Replace current location" : "Simulate location here")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(store.action.busy)

            Button(action: info) {
                HStack(spacing: 5) {
                    Text("Keep your iPhone unlocked, on Wi-Fi, with Tailscale on.")
                    Image(systemName: "info.circle").font(.system(size: 12))
                }
                .font(Type_.caption).foregroundStyle(Palette.text3)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .buttonStyle(.plain)
            }
        }
        .padding(Space.l)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .animation(Motion.standard, value: store.setProblem)
        .task(id: trip.key(draft)) { await trip.findRoute(to: draft, store: store) }
    }

    private func smallIcon(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.text2)
                .frame(width: 36, height: 36)
                .background(Palette.surface3, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScale(amount: 0.92))
        .accessibilityLabel(label)
    }
}

/// Time limit, as one row of equal choices with a highlight that glides.
struct SpoofDurationPicker: View {
    @Binding var minutes: Int
    @Namespace private var ns
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SpoofDuration.choices, id: \.self) { m in
                let on = m == minutes
                Button {
                    withAnimation(Motion.standard) { minutes = m }
                } label: {
                    Text(SpoofDuration.label(m))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(on ? Palette.bg : Palette.text2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(accent)
                                    .matchedGeometryEffect(id: "duration", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .sensoryFeedback(.selection, trigger: minutes)
    }
}

// MARK: - Sheet content: favourites, recents, or search results

struct SpoofSheetContent: View {
    @ObservedObject var store: SpoofStore
    @ObservedObject var search: SpoofSearch
    let searchMode: Bool
    let pick: (SpoofDraft, Int?) -> Void
    let manage: () -> Void
    let info: () -> Void
    @State private var resolving: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            if searchMode { results } else { places }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: search

    @ViewBuilder private var results: some View {
        if search.query.trimmingCharacters(in: .whitespaces).isEmpty {
            if store.places.recents.isEmpty {
                EmptyNote(text: "Type an address, a place or a city.")
            } else {
                section("Recent") {
                    VStack(spacing: 0) {
                        ForEach(store.places.recents.prefix(6)) { r in
                            row(r.label, r.subtitle ?? "") { pick(SpoofDraft(lat: r.lat, lon: r.lon, label: r.label, subtitle: r.subtitle ?? ""), nil) }
                        }
                    }
                }
            }
        } else if search.suggestions.isEmpty {
            if let f = search.failed { Banner(tone: .warn, text: f) }
            else if search.searching { EmptyNote(text: "Searching…") }
            else { EmptyNote(text: "Nothing found for “\(search.query)”.") }
        } else {
            VStack(spacing: 0) {
                ForEach(search.suggestions) { s in
                    row(s.title, s.subtitle, busy: resolving == s.id) {
                        guard resolving == nil else { return }
                        resolving = s.id
                        Task {
                            let d = await search.resolve(s)
                            resolving = nil
                            if let d { pick(d, nil) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ title: String, _ subtitle: String, busy: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Type_.body.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                    }
                }
                Spacer(minLength: Space.s)
                if busy { ProgressView().controlSize(.small).tint(Palette.text3) }
                else { Image(systemName: "arrow.up.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3) }
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1).opacity(0.6) }
    }

    // MARK: favourites + recents

    @ViewBuilder private var places: some View {
        if !store.places.recents.isEmpty {
            section("Recent") {
                ScrollView(.horizontal) {
                    HStack(spacing: Space.s) {
                        ForEach(store.places.recents) { r in
                            Button {
                                pick(SpoofDraft(lat: r.lat, lon: r.lon, label: r.label, subtitle: r.subtitle ?? ""), nil)
                            } label: {
                                Text(r.label)
                                    .font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                                    .lineLimit(1)
                                    .padding(.horizontal, 14)
                                    .frame(height: 38)
                                    .background(Palette.surface2, in: Capsule())
                                    .overlay(Capsule().strokeBorder(Palette.line, lineWidth: 1))
                            }
                            .buttonStyle(PressScale(amount: 0.96))
                        }
                    }
                    .padding(.horizontal, Space.l)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -Space.l)
            }
        }

        section("Favourites", trailing: store.places.favourites.isEmpty ? nil : ("Edit", manage)) {
            if store.places.favourites.isEmpty {
                EmptyNote(text: "Choose a place, then tap the bookmark to keep it here.")
            } else {
                VStack(spacing: Space.s) {
                    ForEach(store.places.favourites) { f in favourite(f) }
                }
            }
        }

        Button(action: info) {
            HStack {
                Text("How SakuSpoof works").font(Type_.callout).foregroundStyle(Palette.text2)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
            }
            .padding(.vertical, Space.s)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func favourite(_ f: SpoofFavourite) -> some View {
        Button {
            pick(SpoofDraft(lat: f.lat, lon: f.lon, label: f.name, subtitle: f.subtitle ?? ""), f.minutes)
        } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.name).font(Type_.body.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    if let s = f.subtitle, !s.isEmpty {
                        Text(s).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                    }
                }
                Spacer(minLength: Space.s)
                Text(SpoofDuration.label(SpoofDuration.nearest(f.minutes)))
                    .font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text2)
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, 12)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
        .buttonStyle(PressScale(amount: 0.98))
        .contextMenu {
            Button { manage() } label: { Label("Edit favourites", systemImage: "pencil") }
            Button(role: .destructive) { Task { await store.delete(f) } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func section<C: View>(_ title: String, trailing: (String, () -> Void)? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                SectionLabel(text: title)
                Spacer()
                if let t = trailing {
                    Button(t.0, action: t.1).font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text2).buttonStyle(.plain)
                }
            }
            content()
        }
    }
}
