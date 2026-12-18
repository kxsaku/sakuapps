import SwiftUI
import WidgetKit

// Compiled into BOTH the app and the widget extension. The widget draws these; the app draws the same views in its
// demo-only gallery (screen id `wol.widgets`), so the CI screenshots show exactly what lands on the Home Screen.
// Nothing here may use app-only code. Read only: the widget never powers anything; a tap opens sakuapps://wol.

extension SWTheme {
    static let volt = Color(swHex: 0xF2D36B)          // SakuWoL accent
}

struct WolWidgetEntry: TimelineEntry {
    enum Problem: Equatable {
        case notLinked, rejected
        case offline(String)
        case server(Int)
    }
    let date: Date
    let hosts: [WolHost]
    let ups: WolUPS?
    let fetchedAt: Date?
    let problem: Problem?

    /// Invented machines for the gallery and placeholders (nothing real).
    static func sample(now: Date = Date(), onBattery: Bool = false, waking: Bool = false) -> WolWidgetEntry {
        let t = now.timeIntervalSince1970
        func h(_ id: String, _ name: String, _ kind: String, _ state: String, up: Double? = nil) -> WolHost {
            WolHost(id: id, name: name, kind: kind, role: "compute", state: state, since: WolStamp(Date(timeIntervalSince1970: t - 3600)),
                    ping_ms: state == "on" ? 1 : nil, uptime_s: up)
        }
        let hosts = [h("atlas", "Atlas", "server", "on", up: 790_000), h("vault", "Vault", "nas", "on", up: 2_100_000),
                     h("archive", "Archive", "nas", "off"), h("forge", "Forge", "server", "on", up: 86_000),
                     h("studio", "Studio", "desktop", waking ? "waking" : "off"), h("relay", "Relay", "pi", "on", up: 4_000_000),
                     h("notebook", "Notebook", "laptop", "unknown")]
        let ups = WolUPS(id: "rack", name: "Rack UPS", status: onBattery ? "on_battery" : "online", charge_pct: onBattery ? 82 : 100,
                         runtime_s: onBattery ? 1260 : 2460, load_pct: 38, watts: 214)
        return WolWidgetEntry(date: now, hosts: hosts, ups: ups, fetchedAt: now, problem: nil)
    }
}

struct WolWidgetFacts {
    let entry: WolWidgetEntry
    var on: Int { entry.hosts.filter(\.countsOn).count }
    var total: Int { entry.hosts.count }
    var moving: [WolHost] { entry.hosts.filter(\.isMoving) }

    var staleNote: String? {
        guard entry.problem != nil, !entry.hosts.isEmpty, let f = entry.fetchedAt else { return nil }
        let m = max(1, Int(entry.date.timeIntervalSince(f) / 60))
        return m < 60 ? "Offline · \(m) min old" : "Offline · \(m / 60) h old"
    }

    var problem: (title: String, detail: String, color: Color)? {
        guard entry.hosts.isEmpty else { return nil }
        switch entry.problem {
        case .notLinked?: return ("Not linked", "Open SakuWoL once to link this widget.", SWTheme.text)
        case .rejected?: return ("Link expired", "Open SakuWoL to link it again.", SWTheme.warn)
        case .offline(let why)?: return ("Offline", "\(why). Tailscale off?", SWTheme.bad)
        case .server(let code)?: return ("Server error", "SakuWoL answered \(code).", SWTheme.bad)
        case nil: return ("No machines", "", SWTheme.text2)
        }
    }

    /// One line under the count: what is happening, or the UPS.
    var line: String {
        if let s = staleNote { return s }
        if let m = moving.first { return moving.count == 1 ? "\(m.name) \(m.power.word.lowercased())" : "\(moving.count) changing state" }
        if let u = entry.ups {
            // Short enough for one line in the medium widget's left column.
            if let r = u.runtime_s, u.onBattery { return "Battery · \(WolFormat.duration(r) ?? "") left" }
            return u.statusWord
        }
        return on == total ? "Everything is on" : on == 0 ? "Everything is off" : "\(total - on) off"
    }
    var lineColor: Color {
        // Same order as `line`, so the colour always belongs to the words shown.
        if staleNote != nil { return SWTheme.warn }
        if !moving.isEmpty { return SWTheme.info }
        if entry.ups?.onBattery == true { return SWTheme.warn }
        return SWTheme.text3
    }
}

/// The widget's colour for a state (the shared palette, in widget form).
func wwColor(_ p: WolPower) -> Color {
    switch p {
    case .on: return SWTheme.ok
    case .waking: return SWTheme.info
    case .shutting_down, .restarting: return SWTheme.warn
    case .off, .unknown: return SWTheme.text3
    }
}

/// One dot per machine: filled when on (or changing), hollow when off.
struct WWDots: View {
    let hosts: [WolHost]
    var size: CGFloat = 8
    var spacing: CGFloat = 5
    var body: some View {
        HStack(spacing: spacing) {
            ForEach(hosts) { h in
                Group {
                    if h.power == .off || h.power == .unknown {
                        Circle().strokeBorder(wwColor(h.power).opacity(0.9), lineWidth: 1.25)
                    } else {
                        Circle().fill(wwColor(h.power)).widgetAccentable()
                    }
                }
                .frame(width: size, height: size)
            }
        }
    }
}

private struct WWOverline: View {
    let text: String
    let color: Color
    var dot: Color? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6).widgetAccentable() }
            Text(text.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.9).foregroundStyle(color).lineLimit(1)
        }
    }
}

struct WolWidgetFace: View {
    let entry: WolWidgetEntry
    let family: WidgetFamily

    var body: some View {
        let f = WolWidgetFacts(entry: entry)
        switch family {
        case .systemMedium: WWMedium(f: f)
        case .accessoryRectangular: WWRectangular(f: f)
        case .accessoryCircular: WWCircular(f: f)
        case .accessoryInline: Text(f.problem == nil ? "\(f.on) of \(f.total) machines on" : "SakuWoL: \(f.problem!.title)")
        default: WWSmall(f: f)
        }
    }
}

struct WolWidgetBackground: View {
    let entry: WolWidgetEntry
    var body: some View {
        let anyOn = entry.hosts.contains(where: \.countsOn)
        ZStack {
            SWTheme.bg
            RadialGradient(colors: [SWTheme.volt.opacity(0.20), SWTheme.volt.opacity(0.05), SWTheme.volt.opacity(0)],
                           center: .topTrailing, startRadius: 4, endRadius: 200)
                .opacity(anyOn ? 1 : 0)
        }
    }
}

private struct WWCount: View {
    let f: WolWidgetFacts
    var size: CGFloat = 40
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text("\(f.on)").font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(SWTheme.text)
                .contentTransition(.numericText())
            Text("of \(f.total) on").font(.system(size: size * 0.36, weight: .semibold)).foregroundStyle(SWTheme.text2)
        }
    }
}

private struct WWProblem: View {
    let p: (title: String, detail: String, color: Color)
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(p.title).font(.system(size: 19, weight: .semibold)).foregroundStyle(p.color)
            Text(p.detail).font(.system(size: 12)).foregroundStyle(SWTheme.text2).fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct WWSmall: View {
    let f: WolWidgetFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            WWOverline(text: "SakuWoL", color: SWTheme.text3, dot: f.on > 0 ? SWTheme.volt : nil)
            Spacer(minLength: 4)
            if let p = f.problem {
                WWProblem(p: p)
                Spacer(minLength: 0)
            } else {
                WWCount(f: f)
                WWDots(hosts: Array(f.entry.hosts.prefix(9))).padding(.top, 8)
                Spacer(minLength: 6)
                Text(f.line).font(.system(size: 12, weight: .medium)).foregroundStyle(f.lineColor).lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct WWMedium: View {
    let f: WolWidgetFacts
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                WWOverline(text: "SakuWoL", color: SWTheme.text3, dot: f.on > 0 ? SWTheme.volt : nil)
                Spacer(minLength: 4)
                if let p = f.problem { WWProblem(p: p) } else { WWCount(f: f, size: 38) }
                Spacer(minLength: 4)
                if f.problem == nil {
                    Text(f.line).font(.system(size: 12, weight: .medium)).foregroundStyle(f.lineColor).lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(width: 118, alignment: .leading)
            if f.problem == nil {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(f.entry.hosts.prefix(7))) { h in
                        HStack(spacing: 7) {
                            Group {
                                if h.power == .off || h.power == .unknown {
                                    Circle().strokeBorder(wwColor(h.power), lineWidth: 1.2)
                                } else {
                                    Circle().fill(wwColor(h.power)).widgetAccentable()
                                }
                            }
                            .frame(width: 7, height: 7)
                            Text(h.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(SWTheme.text).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(h.power.word).font(.system(size: 11.5)).foregroundStyle(h.isOn ? SWTheme.text2 : h.isMoving ? wwColor(h.power) : SWTheme.text3)
                                .lineLimit(1)
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct WWRectangular: View {
    let f: WolWidgetFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("SAKUWOL").font(.system(size: 11, weight: .semibold)).tracking(0.8).opacity(0.7)
            if let p = f.problem {
                Text(p.title).font(.system(size: 15, weight: .semibold))
            } else {
                Text("\(f.on) of \(f.total) on").font(.system(size: 16, weight: .semibold)).widgetAccentable()
                WWDots(hosts: Array(f.entry.hosts.prefix(9)), size: 7, spacing: 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct WWCircular: View {
    let f: WolWidgetFacts
    var body: some View {
        let frac = f.total == 0 ? 0 : Double(f.on) / Double(f.total)
        ZStack {
            Circle().stroke(Color.white.opacity(0.22), lineWidth: 4.5)
            Circle().trim(from: 0, to: max(0.002, frac))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            VStack(spacing: -2) {
                Text("\(f.on)").font(.system(size: 20, weight: .bold, design: .rounded))
                Text("of \(f.total)").font(.system(size: 9, weight: .semibold)).opacity(0.75)
            }
        }
        .padding(3)
    }
}
