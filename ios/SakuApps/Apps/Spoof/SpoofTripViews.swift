import Charts
import SwiftUI

// MARK: - Mode row

/// Stay / Drive / Bike / Walk.
struct SpoofModePicker: View {
    @Binding var mode: SpoofMode
    @Namespace private var ns
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: 4) {
            ForEach(SpoofMode.allCases, id: \.self) { m in
                let on = m == mode
                Button {
                    withAnimation(Motion.standard) { mode = m }
                } label: {
                    Text(m.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(on ? Palette.text : Palette.text2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Palette.lineStrong)
                                    .matchedGeometryEffect(id: "mode", in: ns)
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
        .sensoryFeedback(.selection, trigger: mode)
    }
}

// MARK: - Choosing the trip (inside the place card)

struct SpoofTripSetup: View {
    @ObservedObject var store: SpoofStore
    @ObservedObject var trip: SpoofTripModel
    let draft: SpoofDraft
    let pickStart: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            from
            summary
            if let p = trip.problem {
                Banner(tone: .bad, text: p).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }
            Button {
                Task { await trip.review(draft, store: store) }
            } label: {
                if trip.busy == .planning {
                    HStack(spacing: 8) {
                        ProgressView().tint(Palette.text3)
                        Text("Planning every light and stop")
                    }
                } else {
                    Text("Review the \(trip.mode.trip)")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(trip.route == nil || trip.busy != nil || store.action.busy)
        }
        .animation(Motion.standard, value: trip.problem)
        .animation(Motion.standard, value: trip.busy)
    }

    private var from: some View {
        Menu {
            Button(store.isActive ? "Simulated spot" : "Where your iPhone is") { trip.start = nil; refresh() }
            if !store.places.favourites.isEmpty {
                Section("Favourites") {
                    ForEach(store.places.favourites.prefix(6)) { f in Button(f.name) { set(f.lat, f.lon, f.name) } }
                }
            }
            if !store.places.recents.isEmpty {
                Section("Recent") {
                    ForEach(store.places.recents.prefix(5)) { r in Button(r.label) { set(r.lat, r.lon, r.label) } }
                }
            }
            Button("Search or tap the map", action: pickStart)
        } label: {
            HStack(spacing: Space.s) {
                Text("From").foregroundStyle(Palette.text3)
                Text(trip.start?.label ?? (trip.busy == .locating ? "Finding your iPhone" : "Choose a start"))
                    .fontWeight(.medium).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: Space.s)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text3)
            }
            .font(Type_.callout)
            .padding(.horizontal, Space.m)
            .frame(height: 44)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .accessibilityLabel("Start: \(trip.start?.label ?? "not chosen")")
    }

    private func set(_ lat: Double, _ lon: Double, _ label: String) {
        trip.start = SpoofTripStart(lat: lat, lon: lon, label: label, kind: .picked)
    }

    /// Back to the automatic start: the key may not change (same place, same mode), so look again here.
    private func refresh() { Task { await trip.findRoute(to: draft, store: store) } }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                if let r = trip.route {
                    Text(SpoofFormat.minutes(r.eta)).font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.text)
                    Text(SpoofFormat.miles(r.metres)).font(Type_.callout).foregroundStyle(Palette.text2)
                } else {
                    Text(trip.busy == .locating ? "Finding your iPhone" : trip.busy == .routing ? "Finding the route" : "No route yet")
                        .font(Type_.callout).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: 0)
                if trip.busy == .routing || trip.busy == .locating { ProgressView().controlSize(.small).tint(Palette.text3) }
            }
            .frame(height: 28)
            if trip.startsWithJump(store), let s = trip.start {
                Text("Your dot jumps to \(s.label) when the trip starts.")
                    .font(Type_.caption).foregroundStyle(Palette.warn).lineLimit(2)
            }
        }
        .monospacedDigit()
    }
}

// MARK: - Review

struct SpoofReviewCard: View {
    @ObservedObject var store: SpoofStore
    @ObservedObject var trip: SpoofTripModel
    let plan: SpoofTripPlan
    let draft: SpoofDraft
    let start: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("REVIEW THE \(trip.mode.trip.uppercased())").font(Type_.label).tracking(0.8).foregroundStyle(Palette.text3)
                    Text(draft.label.isEmpty ? draft.coordText : draft.label)
                        .font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    Text("From \(trip.start?.label ?? "here")").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                }
                Spacer(minLength: Space.s)
                Button { withAnimation(Motion.sheet) { trip.plan = nil; trip.problem = nil } } label: {
                    Text("Change").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text2)
                        .padding(.horizontal, 14).frame(height: 36).background(Palette.surface3, in: Capsule())
                }
                .buttonStyle(PressScale(amount: 0.95))
            }

            HStack(alignment: .top, spacing: 0) {
                stat(SpoofFormat.minutes(plan.duration_s), "Time")
                stat(SpoofFormat.miles(plan.distance_m), "Distance")
                stat(String(format: "%.0f mph", plan.avg_mph), "Average")
                stat(String(format: "%.0f mph", plan.max_mph), "Top")
            }

            VStack(alignment: .leading, spacing: 6) {
                SpoofSpeedChart(plan: plan).frame(height: 70)
                Text(plan.waitsText).font(Type_.caption).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Space.s) {
                Text("After arriving, stay for").font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text2)
                SpoofDurationPicker(minutes: $trip.hold)
            }

            if let p = trip.problem {
                Banner(tone: .bad, text: p).fixedSize(horizontal: false, vertical: true).transition(.opacity)
            }

            Button("Start the \(trip.mode.trip)", action: start)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(store.action.busy)

            Text(trip.startsWithJump(store)
                 ? "Your dot jumps to the start first. Keep the phone unlocked and charging, on Wi-Fi with Tailscale."
                 : "Keep the phone unlocked and on the charger, on Wi-Fi with Tailscale.")
                .font(Type_.caption).foregroundStyle(Palette.text3)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Space.l)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .animation(Motion.standard, value: trip.problem)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundStyle(Palette.text)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Speed over the trip. Dips to zero are the stops.
struct SpoofSpeedChart: View {
    let plan: SpoofTripPlan
    @Environment(\.appAccent) private var accent

    private struct Sample: Identifiable { let id: Int; let minute: Double; let mph: Double }
    private var samples: [Sample] {
        let v = plan.speed_mph_1hz
        let step = max(1, v.count / 220)
        return stride(from: 0, to: v.count, by: step).map { Sample(id: $0, minute: Double($0) / 60, mph: v[$0]) }
    }

    /// Round minutes, none so close to the end that its label would be cut.
    private var minuteMarks: [Double] {
        let total = plan.duration_s / 60
        let step = [1.0, 2, 5, 10, 15, 30, 60, 120].first { total / $0 <= 5 } ?? 120
        return Array(stride(from: 0, through: total * 0.88, by: step))
    }

    var body: some View {
        Chart(samples) { s in
            AreaMark(x: .value("Minute", s.minute), y: .value("mph", s.mph))
                .foregroundStyle(LinearGradient(colors: [accent.opacity(0.30), accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("Minute", s.minute), y: .value("mph", s.mph))
                .foregroundStyle(accent)
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
        }
        .chartXScale(domain: 0...max(plan.duration_s / 60, 0.5))
        .chartYScale(domain: 0...max(10, plan.max_mph * 1.08))
        .chartXAxis {
            AxisMarks(values: minuteMarks) { v in
                AxisValueLabel {
                    if let m = v.as(Double.self) { Text("\(Int(m)) min").font(.system(size: 10)).foregroundStyle(Palette.text3) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: [0, plan.max_mph]) { v in
                AxisGridLine().foregroundStyle(Palette.line)
                AxisValueLabel {
                    if let m = v.as(Double.self) { Text("\(Int(m.rounded()))").font(.system(size: 10)).foregroundStyle(Palette.text3) }
                }
            }
        }
        .accessibilityLabel("Speed during the trip, in miles per hour")
    }
}

// MARK: - Live (inside the status card)

struct SpoofTripStatusView: View {
    @ObservedObject var store: SpoofStore
    @Environment(\.appAccent) private var accent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let m = store.tripMoment(at: ctx.date), let t = store.status?.trip {
                content(m, t, now: ctx.date)
            }
        }
    }

    private func content(_ m: SpoofTripMoment, _ t: SpoofTripStatus, now: Date) -> some View {
        let mode = SpoofMode(rawValue: t.travel ?? "") ?? .drive
        let dest = t.dest_label ?? store.status?.label ?? "the destination"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: Space.l) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        SpoofPulse(color: accent, size: 8, reach: 2.8, period: 2.6)
                        Text("LOCATION IS SIMULATED").font(Type_.label).tracking(0.8).foregroundStyle(accent)
                    }
                    Text(m.arrived ? "Arrived at \(dest)" : "\(mode.verb) to \(dest)")
                        .font(.system(size: 21, weight: .semibold)).foregroundStyle(Palette.text)
                        .lineLimit(2).minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        Circle().fill(store.health.tone.color).frame(width: 7, height: 7)
                        Text(store.health.title).fontWeight(.semibold)
                            .foregroundStyle(store.health == .live ? Palette.text2 : store.health.tone.color)
                        if m.arrived, let d = store.deadline {
                            Text("until \(SpoofFormat.clock(d))").foregroundStyle(Palette.text3)
                        } else if !m.starting {
                            Text("arrives \(SpoofFormat.clock(now.addingTimeInterval(m.eta)))").foregroundStyle(Palette.text3)
                        }
                    }
                    .font(Type_.caption).lineLimit(1)
                }
                Spacer(minLength: 0)
                if m.arrived {
                    SpoofCountdownRing(started: store.tripArrival, deadline: store.deadline)
                } else {
                    VStack(spacing: -2) {
                        Text("\(Int(m.mph.rounded()))")
                            .font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit()
                            .foregroundStyle(Palette.text)
                            .contentTransition(.numericText(value: m.mph))
                            .animation(Motion.standard, value: Int(m.mph.rounded()))
                        Text("mph").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    .frame(minWidth: 62)
                    .accessibilityElement(children: .combine)
                }
            }

            if !m.arrived {
                VStack(spacing: 6) {
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.surface3)
                            Capsule().fill(accent).frame(width: max(5, g.size.width * m.progress))
                                .animation(.linear(duration: 1), value: m.progress)
                        }
                    }
                    .frame(height: 5)
                    HStack {
                        Text(m.stopText ?? (m.starting ? "Waiting for your iPhone to take the first point" : mode.moving))
                            .foregroundStyle(m.stopText == nil ? Palette.text2 : Palette.warn)
                            .contentTransition(.opacity)
                        Spacer(minLength: Space.s)
                        Text("\(SpoofFormat.minutes(m.eta)) left").foregroundStyle(Palette.text2)
                    }
                    .font(Type_.caption.weight(.medium)).monospacedDigit().lineLimit(1)
                }
            }

            if !store.health.holding, store.health != .starting {
                Text(m.arrived ? store.health.detail(acceptedAgo: nil)
                     : store.health == .paused
                     ? "An app is installing, so your dot may show the real location. It resumes where the trip should be by then."
                     : "Your iPhone isn't taking it (locked or off Wi-Fi), so your dot may show the real location. It resumes where the trip should be by then.")
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Real location, as prominent as ever, with Add time beside it (and the way back once a trip has arrived).
struct SpoofActiveButtons: View {
    @ObservedObject var store: SpoofStore
    let onClear: () -> Void

    var body: some View {
        VStack(spacing: Space.s) {
            Button(action: onClear) {
                HStack(spacing: 8) {
                    Image(systemName: "location.fill").font(.system(size: 15, weight: .semibold))
                    Text("Real location")
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .accessibilityHint("Ends the simulated location")

            HStack(spacing: Space.s) {
                Menu {
                    ForEach([15, 30, 60, 120], id: \.self) { m in
                        Button("Add \(SpoofDuration.label(m))") { Task { await store.extend(m) } }
                    }
                } label: {
                    second(store.extending ? "Adding time" : store.status?.trip == nil || store.tripArrived ? "Add time" : "Stay longer after")
                }
                .disabled(store.extending)
                if store.tripArrived, let mode = SpoofMode(rawValue: store.status?.trip?.travel ?? ""), store.track != nil {
                    Button { store.planWayBack() } label: { second("\(mode.title) back") }
                        .buttonStyle(PressScale(amount: 0.98))
                }
            }
        }
    }

    private func second(_ text: String) -> some View {
        Text(text).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }
}
