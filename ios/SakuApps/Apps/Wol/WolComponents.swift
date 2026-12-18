import SwiftUI
import UIKit

// SakuWoL's own controls. Colour jobs: accent (volt yellow) = "wake / you can act here", state colours from the
// shared palette (ok = on, info = waking, warn = going down), bad = destructive (only ever while a hold fills).

// MARK: - State dot

/// The live power state as a dot: a slow glow pulse while on, breathing while waking, fading while going down,
/// a hollow ring when off. Under Reduce Motion it is still.
struct WolStateDot: View {
    let power: WolPower
    var size: CGFloat = 9

    var body: some View {
        WolDotFace(power: power, size: size)
            .id(power)                                  // a new state starts its own animation from rest
            .frame(width: size * 2.6, height: size * 2.6)
            .accessibilityHidden(true)
    }
}

private struct WolDotFace: View {
    let power: WolPower
    let size: CGFloat
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let c = power.color
        ZStack {
            if power == .on {
                Circle().fill(c.opacity(0.45))
                    .frame(width: size * 2.6, height: size * 2.6)
                    .scaleEffect(phase ? 1 : 0.4)
                    .opacity(phase ? 0 : 0.8)
            }
            if power == .waking {
                Circle().fill(c.opacity(0.22))
                    .frame(width: size * 2.2, height: size * 2.2)
                    .scaleEffect(phase ? 1 : 0.6)
            }
            if power == .off || power == .unknown {
                Circle().strokeBorder(c, lineWidth: 1.5).frame(width: size, height: size)
            } else {
                Circle().fill(c)
                    .frame(width: size, height: size)
                    .scaleEffect(power == .waking ? (phase ? 1.12 : 0.86) : 1)
                    .opacity(power == .shutting_down || power == .restarting ? (phase ? 0.28 : 1) : 1)
            }
        }
        .onAppear {
            guard !reduceMotion, power != .off, power != .unknown else { return }
            let a: Animation
            switch power {
            case .on: a = .easeOut(duration: 2.6).repeatForever(autoreverses: false)
            case .waking: a = .easeInOut(duration: 1.1).repeatForever(autoreverses: true)
            default: a = .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
            }
            withAnimation(a) { phase = true }
        }
    }
}

// MARK: - Hold to confirm

/// Press and hold for `duration`: the ring fills, a light tick at the start, a firm one when it fires. Letting go
/// early springs the ring back and does nothing. VoiceOver gets a plain action.
struct WolHold: ViewModifier {
    var duration: Double = 1.0
    var enabled = true
    @Binding var progress: CGFloat
    let label: String
    let action: () -> Void
    @State private var fired = false

    func body(content: Content) -> some View {
        content
            .onLongPressGesture(minimumDuration: duration, maximumDistance: 28, perform: {
                guard enabled else { return }
                fired = true
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                action()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(Motion.standard) { progress = 0 }
                }
            }, onPressingChanged: { pressing in
                guard enabled else { return }
                if pressing {
                    fired = false
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.linear(duration: duration)) { progress = 1 }
                } else if !fired {
                    withAnimation(Motion.pressUp) { progress = 0 }
                }
            })
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityHint(enabled ? "Hold to confirm" : "")
            .accessibilityAction { if enabled { action() } }
    }
}

/// Round power button for a machine card. Tap (wake) or hold (anything destructive).
struct WolPowerButton: View {
    enum Mode: Equatable { case wake, off, busy, timer, unavailable }
    let mode: Mode
    var size: CGFloat = 50
    let label: String
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @Environment(\.appAccent) private var accent

    var body: some View {
        switch mode {
        case .wake:
            Button(action: { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); action() }) { face }
                .buttonStyle(PressScale(amount: 0.9))
                .accessibilityLabel(label)
        case .off:
            face.contentShape(Circle())
                .scaleEffect(progress > 0 ? 0.94 + 0.06 * (1 - progress) : 1)
                .modifier(WolHold(progress: $progress, label: label, action: action))
        case .busy, .timer, .unavailable:
            Button(action: action) { face }
                .buttonStyle(PressScale(amount: 0.96))
                .accessibilityLabel(label)
        }
    }

    private var face: some View {
        ZStack {
            Circle().fill(mode == .wake ? accent.opacity(0.12) : Palette.surface2)
            Circle().strokeBorder(ring, lineWidth: 1.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Palette.bad, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(1.5)
            if mode == .busy {
                ProgressView().tint(Palette.text2).scaleEffect(0.8)
            } else if mode == .timer {
                Image(systemName: "timer").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(Palette.warn)
            } else {
                Image(systemName: "power")
                    .font(.system(size: size * 0.36, weight: .semibold))
                    .foregroundStyle(glyph)
            }
        }
        .frame(width: size, height: size)
    }

    private var ring: Color {
        switch mode {
        case .wake: return accent.opacity(0.55)
        case .off: return Palette.lineStrong
        case .timer: return Palette.warn.opacity(0.5)
        default: return Palette.line
        }
    }
    private var glyph: Color {
        switch mode {
        case .wake: return accent
        case .off: return progress > 0 ? Palette.bad : Palette.text
        default: return Palette.text3.opacity(0.6)
        }
    }
}

/// A wide action: tap (Wake) or hold (Shut down). The hold fills left to right.
struct WolActionBar: View {
    let title: String
    var symbol: String = "power"
    var hold = false
    var tint: Color? = nil
    var enabled = true
    var busy = false
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @Environment(\.appAccent) private var accent

    var body: some View {
        if hold {
            face.modifier(WolHold(enabled: enabled && !busy, progress: $progress, label: title, action: action))
        } else {
            Button(action: { UIImpactFeedbackGenerator(style: .medium).impactOccurred(); action() }) { face }
                .buttonStyle(PressScale(amount: 0.98))
                .disabled(!enabled || busy)
        }
    }

    private var fill: Color { tint ?? (hold ? Palette.bad : accent) }
    /// Working on it (busy, not tappable): a calm neutral bar with a visible spinner, not a dimmed dead one.
    private var working: Bool { busy && !enabled }
    private var dimmed: Bool { !enabled && !busy }

    private var face: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                .fill(hold || working ? Palette.surface2 : (enabled ? fill : Palette.surface3))
            if working {
                RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1)
            }
            if hold {
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                        .fill(fill.opacity(0.32))
                        .frame(width: max(0, g.size.width * progress))
                }
                RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                    .strokeBorder(progress > 0 ? fill.opacity(0.7) : Palette.line, lineWidth: 1)
            }
            HStack(spacing: Space.s) {
                if busy {
                    ProgressView().tint(hold || working ? Palette.text2 : Palette.bg)
                } else {
                    Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                }
                Text(title).font(Type_.headline)
                Spacer(minLength: 0)
                if hold && enabled && !busy {
                    Text("Hold").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            .foregroundStyle(working ? Palette.text2
                             : hold ? (enabled ? Palette.text : Palette.text3) : (enabled ? Palette.bg : Palette.text3))
            .padding(.horizontal, Space.l)
        }
        .frame(height: 54)
        .contentShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .opacity(dimmed ? 0.6 : 1)
        .animation(Motion.standard, value: enabled)
        .animation(Motion.standard, value: busy)
    }
}

/// A small square action under the main one (Restart, Hibernate, Shut down in...). Hold fills from the bottom.
struct WolActionTile: View {
    let title: String
    let symbol: String
    var hold = true
    var enabled = true
    let action: () -> Void
    @State private var progress: CGFloat = 0

    var body: some View {
        if hold {
            face.modifier(WolHold(enabled: enabled, progress: $progress, label: title, action: action))
        } else {
            Button(action: action) { face }.buttonStyle(PressScale(amount: 0.96)).disabled(!enabled)
        }
    }

    private var face: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium))
            Text(title).font(Type_.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(enabled ? Palette.text : Palette.text3)
        .frame(maxWidth: .infinity)
        .frame(height: 72)
        .background {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface2)
                GeometryReader { g in
                    Rectangle().fill(Palette.bad.opacity(0.3))
                        .frame(height: g.size.height * progress)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
            .strokeBorder(progress > 0 ? Palette.bad.opacity(0.6) : Palette.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .opacity(enabled ? 1 : 0.55)
    }
}

// MARK: - Power ring (detail sheet)

/// The machine's state as one ring. On: a full ring. Waking: a sweep that fills toward the expected boot time.
/// Shutting down: the ring drains. Off: only the track. The middle says the state and how long it has been.
struct WolPowerRing: View {
    let host: WolHost
    var job: WolJob?
    var size: CGFloat = 208

    var body: some View {
        if host.isMoving {
            TimelineView(.periodic(from: .now, by: 1)) { t in face(now: t.date) }
        } else {
            face(now: Date())
        }
    }

    private var since: Date? { host.since?.date ?? host.pending?.at?.date ?? job?.started?.date }
    private var eta: Double {
        if let e = host.pending?.eta_s, e > 5 { return e + (since.map { Date().timeIntervalSince($0) } ?? 0) }
        switch host.power {
        case .waking: return 90
        case .restarting: return 150
        default: return 60
        }
    }

    private func fraction(_ now: Date) -> Double {
        let elapsed = since.map { now.timeIntervalSince($0) } ?? 0
        switch host.power {
        case .on: return 1
        case .waking, .restarting: return min(0.97, max(0.03, elapsed / max(eta, 1)))
        case .shutting_down: return max(0.03, 1 - elapsed / max(eta, 1))
        default: return 0
        }
    }

    private func face(now: Date) -> some View {
        let f = fraction(now)
        let c = host.power.color
        return ZStack {
            Circle().stroke(Palette.surface3, style: StrokeStyle(lineWidth: 10, dash: host.power == .unknown ? [2, 7] : []))
            if host.power == .on {
                Circle().stroke(c.opacity(0.12), lineWidth: 26)
            }
            Circle()
                .trim(from: 0, to: f)
                .stroke(c, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: f)
                .animation(Motion.sheet, value: host.state)
            center(now: now)
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .combine)
    }

    private func center(now: Date) -> some View {
        VStack(spacing: 4) {
            Text(host.power.word)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(host.power == .off || host.power == .unknown ? Palette.text2 : Palette.text)
                .contentTransition(.opacity)
            Text(subline(now))
                .font(.system(size: 15, weight: .medium).monospacedDigit())
                .foregroundStyle(Palette.text3)
                .contentTransition(.numericText())
        }
    }

    private func subline(_ now: Date) -> String {
        switch host.power {
        case .on:
            if let u = WolFormat.duration(host.uptimeNow) { return "for \(u)" }
            return host.since.map { "since \(WolFormat.time($0.date))" } ?? ""
        case .waking, .shutting_down, .restarting:
            return since.map { WolFormat.clock(now.timeIntervalSince($0)) } ?? ""
        case .off:
            return host.since.map { "since \(WolFormat.time($0.date))" } ?? ""
        case .unknown:
            return "No reply to ping"
        }
    }
}

// MARK: - Small pieces

/// A labelled value: PING / 2 ms.
struct WolStat: View {
    let label: String
    let value: String
    var tone: Tone = .neutral
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased()).font(Type_.micro).tracking(0.7).foregroundStyle(Palette.text3)
            Text(value).font(.system(size: 16, weight: .semibold).monospacedDigit())
                .foregroundStyle(tone == .neutral ? Palette.text : tone.color)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Hairline progress under a card while a machine is on its way up or down.
struct WolHairline: View {
    let host: WolHost
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let since = host.since?.date ?? t.date
            let eta = max(host.pending?.eta_s ?? 0, host.power == .waking ? 90 : 60)
            let f = min(0.97, max(0.04, t.date.timeIntervalSince(since) / eta))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.surface3)
                    Capsule().fill(host.power.color)
                        .frame(width: g.size.width * (host.power == .shutting_down ? 1 - f : f))
                        .animation(.linear(duration: 1), value: f)
                }
            }
            .frame(height: 2)
        }
    }
}

/// "Live" with a calm dot (or why it is not).
struct WolReachChip: View {
    let reach: WolStore.Reach
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(reach.tone.color).frame(width: 6, height: 6)
            Text(reach.word).font(Type_.caption.weight(.medium)).foregroundStyle(reach == .direct ? Palette.text2 : reach.tone.color)
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(minHeight: 24)
        .background(Palette.surface2, in: Capsule())
        .fixedSize()
        .animation(Motion.standard, value: reach)
    }
}

/// Face ID / typed-confirm helper shared by cards, the detail sheet and the VM list.
enum WolGuard {
    /// What a destructive request needs before it goes: protected machines need the typed confirm sheet first.
    static func needsTypedConfirm(_ h: WolHost, _ a: WolAction) -> Bool { h.protected && (a.destructive) }
}
