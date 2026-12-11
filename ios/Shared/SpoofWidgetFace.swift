import SwiftUI
import WidgetKit

// Compiled into BOTH the app and the widget extension. The widget draws these; the app draws the same views in
// its demo-only widget gallery (screen id `spoof.widgets`), so the CI screenshots show exactly what the widget is.
// Nothing here may use app-only code.
//
// Motion in a widget comes only from the system: Text(timerInterval:) ticks by itself, and between timeline entries
// (one per minute while a location is simulated) WidgetKit animates the ring, the bar and numericText digits.

enum SWTheme {
    static let bg = Color(swHex: 0x0A0C11)
    static let surface1 = Color(swHex: 0x12151A)
    static let surface2 = Color(swHex: 0x1B1D23)
    static let surface3 = Color(swHex: 0x24272D)
    static let line = Color(swHex: 0x2B2E34)
    static let text = Color(swHex: 0xEFF0F3)
    static let text2 = Color(swHex: 0xAFB3BB)
    static let text3 = Color(swHex: 0x7C8089)
    static let ok = Color(swHex: 0x61CA8B)
    static let warn = Color(swHex: 0xEDB65C)
    static let bad = Color(swHex: 0xED6863)
    static let info = Color(swHex: 0x79B1E0)
    static let rose = Color(swHex: 0xF27A97)          // SakuSpoof accent
}

extension Color {
    init(swHex hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

// MARK: - Entry

struct SpoofWidgetEntry: TimelineEntry {
    enum Problem: Equatable {
        case notLinked, rejected
        case offline(String)
        case server(Int)
    }
    let date: Date
    let status: SpoofStatus?
    let fetchedAt: Date?
    let problem: Problem?
    /// The widget's own Real location button was tapped and the phone has not confirmed yet.
    var clearing = false

    func at(_ d: Date) -> SpoofWidgetEntry {
        SpoofWidgetEntry(date: d, status: status, fetchedAt: fetchedAt, problem: problem, clearing: clearing)
    }

    /// Invented sample for the widget gallery and placeholders. `minutesLeft` nil = real location.
    static func sample(minutesLeft: Double? = 18.4, total: Double = 30, place: String = "Piazza Navona",
                       health: String = "live", now: Date = Date()) -> SpoofWidgetEntry {
        let t = now.timeIntervalSince1970
        let s: SpoofStatus
        if let m = minutesLeft {
            s = SpoofStatus(running: true, state: "active", server_time: t, label: place, lat: 41.8992, lon: 12.4731,
                            started: t - (total - m) * 60, deadline: t + m * 60, seconds_left: m * 60, last_ok: t - 3,
                            seconds_since_accepted: 3, mode: "hold", health: health, install_running: false)
        } else {
            s = SpoofStatus(running: false, state: "off", server_time: t, ended: t - 47 * 60, ended_why: "time limit",
                            clear_ok: true, last_label: place, install_running: false)
        }
        return SpoofWidgetEntry(date: now, status: s, fetchedAt: now, problem: nil)
    }
}

// MARK: - Facts (text and tone decisions shared by every size)

struct SpoofWidgetFacts {
    let entry: SpoofWidgetEntry
    var now: Date { entry.date }
    var status: SpoofStatus? { entry.status }
    private var fetched: Date { entry.fetchedAt ?? entry.date }

    var started: Date? { status.flatMap { $0.local($0.started, fetchedAt: fetched) } }
    var deadline: Date? { status.flatMap { $0.local($0.deadline, fetchedAt: fetched) } }

    /// Simulated right now (the entry at the deadline flips to real by itself).
    var isActive: Bool {
        guard let s = status, s.running, !entry.clearing else { return false }
        guard let d = deadline else { return true }
        return d > now
    }

    /// The entry at the deadline: the server has not been asked again yet, but the time limit is up.
    var reachedLimit: Bool {
        guard let s = status, s.running, let d = deadline else { return false }
        return d <= now
    }

    var place: String { status?.place ?? "Unnamed place" }
    var health: SpoofHealth { SpoofHealth(status?.health) }

    // A trip counts down to its arrival first, then (arrived) to the end of the stay like any simulated place.
    var arrival: Date? { status?.trip?.eta_s.map { fetched.addingTimeInterval($0) } }
    var travelling: Bool {
        guard isActive, let t = status?.trip, t.phase != "arrived", let a = arrival else { return false }
        return a > now
    }
    /// What the countdown runs to.
    var target: Date? { travelling ? arrival : deadline }
    /// SIMULATED, or SIMULATED DRIVE / RIDE / WALK on the way.
    var simulatedTitle: String {
        guard travelling else { return "Simulated" }
        switch status?.trip?.travel { case "bike": return "Simulated ride"; case "walk": return "Simulated walk"; default: return "Simulated drive" }
    }
    var placeLine: String { travelling ? "To \(place)" : place }

    /// The ring and bar: time still left, or how far along a trip is.
    var fractionLeft: Double {
        if travelling, let t = status?.trip, let dur = t.duration_s, dur > 0, let a = arrival {
            return min(max(1 - a.timeIntervalSince(now) / dur, 0), 1)
        }
        if status?.trip != nil, let a = arrival, let d = deadline, a > now.addingTimeInterval(-4 * 3600), d > a, status?.trip?.phase != "arrived" {
            return min(max(d.timeIntervalSince(now) / d.timeIntervalSince(a), 0), 1)
        }
        guard let a = started, let d = deadline, d > a else { return 1 }
        return min(max(d.timeIntervalSince(now) / d.timeIntervalSince(a), 0), 1)
    }

    var minutesLeft: Int {
        guard let d = target else { return 0 }
        return max(0, Int((d.timeIntervalSince(now) / 60).rounded(.up)))
    }

    /// now...deadline for Text(timerInterval:), never an inverted range.
    var timerRange: ClosedRange<Date> {
        let d = target ?? now
        return now...max(d, now.addingTimeInterval(1))
    }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: d)
    }

    var untilText: String { travelling ? arrival.map { "Arrives \(Self.clock($0))" } ?? "" : deadline.map { "Until \(Self.clock($0))" } ?? "" }

    /// Nil while holding well; otherwise a short word and its colour.
    var healthNote: (short: String, long: String, color: Color)? {
        if let s = staleNote { return ("Offline", s, SWTheme.warn) }
        switch health {
        case .live: return nil
        case .starting: return ("Starting", "Waiting for the phone", SWTheme.info)
        case .stale, .reconnecting: return ("Not holding", "Phone locked or off Wi-Fi", SWTheme.warn)
        case .paused: return ("Paused", "App install running", SWTheme.warn)
        }
    }

    /// Stopped, but the phone has not confirmed it, or the status is unknown: never claim "real".
    var unconfirmed: Bool { !entry.clearing && status?.unconfirmed == true }
    var unknown: Bool { status == nil && entry.problem != nil }
    var realTitle: String { entry.clearing ? "Switching to real location" : unconfirmed ? "Not confirmed" : "Real location" }
    var realDot: Color { entry.clearing ? SWTheme.text3 : unconfirmed || entry.problem != nil ? SWTheme.warn : SWTheme.ok }

    /// Under "Real location": what ended last, if anything.
    var lastLine: String? {
        if entry.clearing { return nil }
        if reachedLimit { return "Time limit reached: \(place)" }
        guard let s = status, !s.running, let p = s.place else { return nil }
        if s.unconfirmed { return "May show \(p)" }
        if let e = s.local(s.ended, fetchedAt: fetched) {
            return "Last: \(p) · \(Self.clock(e))"
        }
        return "Last: \(p)"
    }

    /// Ended in the last half hour: apps left open may still show the old spot.
    var justEnded: Bool {
        guard let s = status, !s.running, let e = s.local(s.ended, fetchedAt: fetched) else { return false }
        return now.timeIntervalSince(e) < 1800
    }

    var staleNote: String? {
        guard entry.problem != nil, status != nil, let f = entry.fetchedAt else { return nil }
        let m = max(1, Int(now.timeIntervalSince(f) / 60))
        return m < 60 ? "Offline · \(m) min old" : "Offline · \(m / 60) h old"
    }

    /// Shown instead of the state when there is nothing to show at all.
    var problem: (title: String, detail: String, color: Color)? {
        guard status == nil else { return nil }
        switch entry.problem {
        case .notLinked?: return ("Not linked", "Open SakuSpoof once to link this widget.", SWTheme.text)
        case .rejected?: return ("Link expired", "Open SakuSpoof to link it again.", SWTheme.warn)
        case .offline(let why)?: return ("Offline", "\(why). Tailscale off?", SWTheme.bad)
        case .server(let code)?: return ("Server error", "SakuSpoof answered \(code).", SWTheme.bad)
        case nil: return ("Real location", "", SWTheme.text)
        }
    }
}

// MARK: - Pieces

/// Track + remaining time, as a ring. Stepped once a minute by timeline entries; WidgetKit animates the step.
struct SWRing: View {
    let fraction: Double
    var width: CGFloat = 5
    var tint: Color = SWTheme.rose
    var track: Color = SWTheme.surface3
    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: width)
            Circle()
                .trim(from: 0, to: max(0.002, fraction))
                .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
        }
        .padding(width / 2)
    }
}

struct SWBar: View {
    let fraction: Double
    var height: CGFloat = 4
    var tint: Color = SWTheme.rose
    var track: Color = SWTheme.surface3
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint)
                    .frame(width: max(height, g.size.width * fraction))
                    .widgetAccentable()
            }
        }
        .frame(height: height)
    }
}

private struct SWOverline: View {
    let text: String
    let color: Color
    var dot: Color? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6).widgetAccentable() }
            Text(text.uppercased())
                .font(.system(size: 11, weight: .semibold)).tracking(0.9)
                .foregroundStyle(color)
                .lineLimit(1)
        }
    }
}

/// The countdown that ticks by itself. Leading-aligned (timer text otherwise claims the full width, centred).
private struct SWTimer: View {
    let f: SpoofWidgetFacts
    var size: CGFloat
    var weight: Font.Weight = .bold
    var color: Color = SWTheme.text
    var alignment: TextAlignment = .leading
    var body: some View {
        Text(timerInterval: f.timerRange, countsDown: true, showsHours: true)
            .font(.system(size: size, weight: weight, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(color)
            .multilineTextAlignment(alignment)
            .lineLimit(1)
    }
}

/// The Real location control's look. The widget wraps it in Button(intent:); the gallery shows it as is.
struct SpoofClearLabel: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "location.fill").font(.system(size: 11, weight: .semibold))
            Text("Real location").font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(SWTheme.bg)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(SWTheme.text, in: Capsule())
        .widgetAccentable()
    }
}

// MARK: - Faces

/// One face per family. `clear` is the interactive Real location control (medium only), supplied by the widget.
struct SpoofWidgetFace: View {
    let entry: SpoofWidgetEntry
    let family: WidgetFamily
    var clear: AnyView? = nil

    var body: some View {
        let f = SpoofWidgetFacts(entry: entry)
        switch family {
        case .systemMedium: SWMedium(f: f, clear: clear)
        case .accessoryRectangular: SWRectangular(f: f)
        case .accessoryCircular: SWCircular(f: f)
        case .accessoryInline: SWInline(f: f)
        default: SWSmall(f: f)
        }
    }
}

/// Home-screen background: near-black, with a soft rose light in the corner only while simulated.
struct SpoofWidgetBackground: View {
    let entry: SpoofWidgetEntry
    var body: some View {
        let active = SpoofWidgetFacts(entry: entry).isActive
        ZStack {
            SWTheme.bg
            RadialGradient(colors: [SWTheme.rose.opacity(0.30), SWTheme.rose.opacity(0.08), SWTheme.rose.opacity(0)],
                           center: .topTrailing, startRadius: 4, endRadius: 190)
                .opacity(active ? 1 : 0)
        }
    }
}

private struct SWSmall: View {
    let f: SpoofWidgetFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let p = f.problem, f.status == nil, f.entry.problem != nil {
                SWOverline(text: "SakuSpoof", color: SWTheme.text3)
                Spacer(minLength: 6)
                Text(p.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(p.color)
                Text(p.detail).font(.system(size: 12)).foregroundStyle(SWTheme.text2)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                Spacer(minLength: 0)
            } else if f.isActive {
                SWOverline(text: f.simulatedTitle, color: SWTheme.rose, dot: SWTheme.rose)
                Text(f.placeLine)
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(SWTheme.text)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .padding(.top, 6)
                    .privacySensitive()
                Spacer(minLength: 4)
                SWTimer(f: f, size: 30)
                    .contentTransition(.numericText(countsDown: true))
                Group {
                    if let h = f.healthNote {
                        Text(h.short).foregroundStyle(h.color).fontWeight(.semibold)
                    } else {
                        Text(f.untilText).foregroundStyle(SWTheme.text3)
                    }
                }
                .font(.system(size: 11)).lineLimit(1)
                .padding(.top, 1)
                SWBar(fraction: f.fractionLeft, height: 4)
                    .padding(.top, 8)
            } else {
                SWOverline(text: "Location", color: SWTheme.text3, dot: f.realDot)
                Spacer(minLength: 4)
                Text(f.realTitle)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(SWTheme.text)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .contentTransition(.opacity)
                Text(f.entry.clearing ? "Talking to the phone." : f.unconfirmed ? "Open to try again." : "Not simulated.")
                    .font(.system(size: 12)).foregroundStyle(SWTheme.text2)
                    .padding(.top, 2)
                Spacer(minLength: 4)
                if let l = f.staleNote ?? f.lastLine {
                    Text(l).font(.system(size: 11)).foregroundStyle(f.staleNote != nil ? SWTheme.warn : SWTheme.text3)
                        .lineLimit(1).truncationMode(.tail)
                        .privacySensitive()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .invalidatableContent()
    }
}

private struct SWMedium: View {
    let f: SpoofWidgetFacts
    let clear: AnyView?
    var body: some View {
        Group {
            if let p = f.problem, f.status == nil, f.entry.problem != nil {
                VStack(alignment: .leading, spacing: 4) {
                    SWOverline(text: "SakuSpoof", color: SWTheme.text3)
                    Spacer(minLength: 4)
                    Text(p.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(p.color)
                    Text(p.detail).font(.system(size: 13)).foregroundStyle(SWTheme.text2)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else if f.isActive {
                active
            } else {
                real
            }
        }
        .invalidatableContent()
    }

    private var active: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                SWRing(fraction: f.fractionLeft, width: 6)
                VStack(spacing: 0) {
                    SWTimer(f: f, size: 16, weight: .semibold, alignment: .center)
                        .frame(width: 74)
                    Text(f.travelling ? "to go" : "left").font(.system(size: 10, weight: .medium)).foregroundStyle(SWTheme.text3)
                }
            }
            .frame(width: 96, height: 96)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    SWOverline(text: f.simulatedTitle, color: SWTheme.rose, dot: SWTheme.rose)
                    Spacer(minLength: 4)
                    if let h = f.healthNote {
                        Text(h.short).font(.system(size: 11, weight: .semibold)).foregroundStyle(h.color)
                            .lineLimit(1)
                    }
                }
                Text(f.placeLine)
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(SWTheme.text)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .padding(.top, 5)
                    .privacySensitive()
                Text(f.healthNote?.long ?? f.untilText)
                    .font(.system(size: 12)).foregroundStyle(SWTheme.text3).lineLimit(1)
                    .padding(.top, 2)
                Spacer(minLength: 6)
                if let clear { clear }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var real: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SWOverline(text: "Location", color: SWTheme.text3, dot: f.realDot)
                Spacer()
                if let s = f.staleNote {
                    Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(SWTheme.warn)
                }
            }
            Spacer(minLength: 4)
            Text(f.realTitle)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(SWTheme.text)
                .lineLimit(1).minimumScaleFactor(0.75)
                .contentTransition(.opacity)
            Text(f.entry.clearing ? "Talking to the phone. This takes up to a minute."
                                  : f.unconfirmed ? "The phone did not answer. Tap to try again."
                                  : f.justEnded ? "Reopen apps that still show the old spot."
                                  : "Your iPhone reports where it really is.")
                .font(.system(size: 13)).foregroundStyle(SWTheme.text2)
                .lineLimit(1).minimumScaleFactor(0.9)
                .padding(.top, 2)
            Spacer(minLength: 6)
            Rectangle().fill(SWTheme.line).frame(height: 1)
            HStack(spacing: 6) {
                Text(f.entry.clearing ? "SakuSpoof" : f.lastLine ?? "Tap to choose a place to simulate.")
                    .font(.system(size: 12)).foregroundStyle(SWTheme.text3)
                    .lineLimit(1).truncationMode(.tail)
                    .privacySensitive()
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(SWTheme.text3)
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// Lock Screen: the system tints these; hierarchy comes from weight and opacity, the accent via widgetAccentable.

private struct SWRectangular: View {
    let f: SpoofWidgetFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if f.isActive {
                HStack(spacing: 4) {
                    Image(systemName: "location.fill").font(.system(size: 11, weight: .semibold))
                        .widgetAccentable()
                    Text("Simulated").font(.system(size: 14, weight: .semibold)).lineLimit(1).fixedSize().widgetAccentable()
                    Spacer(minLength: 2)
                    SWTimer(f: f, size: 14, weight: .semibold, color: .primary, alignment: .trailing)
                        .frame(maxWidth: 62, alignment: .trailing)
                }
                Text(f.healthNote.map { "\($0.short) · \(f.place)" } ?? f.placeLine)
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    .privacySensitive()
                SWBar(fraction: f.fractionLeft, height: 3, tint: .primary, track: .primary.opacity(0.22))
                    .padding(.top, 3)
            } else if let p = f.problem, f.entry.problem != nil {
                Text("SakuSpoof").font(.system(size: 14, weight: .semibold)).widgetAccentable()
                Text(p.title).font(.system(size: 13, weight: .medium))
                Text(p.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "location").font(.system(size: 11, weight: .semibold))
                    Text(f.entry.clearing ? "Switching back" : f.realTitle)
                        .font(.system(size: 14, weight: .semibold))
                }
                .widgetAccentable()
                Text(f.staleNote ?? f.lastLine ?? (f.entry.clearing ? "Talking to the phone" : "Not simulated"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    .privacySensitive()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .invalidatableContent()
    }
}

private struct SWCircular: View {
    let f: SpoofWidgetFacts
    var body: some View {
        ZStack {
            if f.isActive {
                SWRing(fraction: f.fractionLeft, width: 4, tint: .primary, track: .primary.opacity(0.2))
                    .padding(3)
                VStack(spacing: -2) {
                    Text("\(f.minutesLeft)")
                        .font(.system(size: f.minutesLeft >= 100 ? 17 : 21, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(f.minutesLeft)))
                        .widgetAccentable()
                    Text("MIN").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 1) {
                    Image(systemName: f.unknown || f.unconfirmed ? "location.slash" : "location")
                        .font(.system(size: 18, weight: .semibold))
                        .widgetAccentable()
                    Text(f.unknown ? "NO DATA" : f.unconfirmed ? "CHECK" : "REAL").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SWInline: View {
    let f: SpoofWidgetFacts
    var body: some View {
        if f.isActive {
            Text("\(f.simulatedTitle) · \(f.minutesLeft) min left")
        } else {
            Text(f.unknown ? "SakuSpoof: no data" : f.realTitle)
        }
    }
}
