import SwiftUI
import UIKit

// MARK: - Root

enum WolRoute: Hashable { case vms, schedules, ups, history, log }

/// What a sheet over the home screen shows.
enum WolSheet: Identifiable, Equatable {
    case host(String)
    case plan(String)                 // wake | shutdown
    case confirm(host: String, action: WolAction, delay: Int?)

    var id: String {
        switch self {
        case .host(let h): return "host.\(h)"
        case .plan(let a): return "plan.\(a)"
        case .confirm(let h, let a, let d): return "confirm.\(h).\(a.rawValue).\(d ?? 0)"
        }
    }
}

struct WolRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.wol
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if Demo.isOn, Demo.screen?.hasPrefix("wol.widgets") == true {
                WolWidgetGallery(goHome: goHome)
            } else if store.gate == .open {
                WolHome(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .enterPin: PinEntry(appName: "SakuWoL", creating: false) { await store.submitPin($0, creating: false) }
                        case .createPin: PinEntry(appName: "SakuWoL", creating: true) { await store.submitPin($0, creating: true) }
                        case .setupCode:
                            PinEntry(appName: "SakuWoL", creating: false,
                                     message: "To prove it's you, SakuWoL sent a 6-digit setup code to this phone (SakuApps notification). Enter it to finish setting your PIN.",
                                     placeholder: "Setup code", buttonTitle: "Finish") { await store.submitSetupCode($0) }
                        case .unreachable(let m): UnreachableView(appName: "SakuWoL", message: m) { Task { await store.start() } }
                        default: ConnectingView()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        // The one live connection: open while SakuWoL is on screen and the app is active, closed otherwise.
        .task(id: phase == .active && store.gate == .open) {
            guard phase == .active, store.gate == .open else { return }
            await store.watch()
        }
        .onChange(of: phase) { _, p in
            if p == .active, store.gate.needsRetry { Task { await store.start() } }
            if p == .active, store.gate == .open { Task { await store.refreshOpen() } }
        }
        .onAppear {
            if let parts = DeepLink.shared.take(.wol), let id = parts.first { store.openHost = id }
        }
        .onReceive(DeepLink.shared.$pending) { _ in
            if let parts = DeepLink.shared.take(.wol), let id = parts.first { store.openHost = id }
        }
    }
}

// MARK: - Home

struct WolHome: View {
    @ObservedObject var store: WolStore
    let goHome: () -> Void
    @State private var path: [WolRoute] = []
    @State private var sheet: WolSheet?
    @State private var shown = false
    @Environment(\.appAccent) private var accent

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    WolHeader(store: store)
                    WolConnectionBanner(store: store)
                    if !store.outbox.isEmpty { WolOutboxCard(store: store) }
                    if store.reach != .relay { WolHeroRow(store: store, sheet: $sheet) }
                    if !store.ups.isEmpty { WolUPSStrip(store: store) { path.append(.ups) } }
                    machines
                    WolMoreLinks(store: store, path: $path)
                }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
                .padding(.bottom, Space.xxl)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .refreshable { await store.refreshOpen() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
                ToolbarItem(placement: .topBarTrailing) { WolMenu(store: store) }
            }
            .navigationDestination(for: WolRoute.self) { r in
                switch r {
                case .vms: WolVMsView(store: store)
                case .schedules: WolSchedulesView(store: store)
                case .ups: WolUPSView(store: store)
                case .history: WolHistoryView(store: store)
                case .log: WolLogView(store: store)
                }
            }
        }
        .sheet(item: $sheet) { s in sheetView(s) }
        .onChange(of: store.openHost) { _, id in
            guard let id else { return }
            store.openHost = nil
            if store.host(id) != nil { sheet = .host(id) }
        }
        .onAppear(perform: demoSetup)
    }

    @ViewBuilder private func sheetView(_ s: WolSheet) -> some View {
        switch s {
        case .host(let id): WolDetailSheet(store: store, hostID: id)
        case .plan(let a): WolPlanSheet(store: store, action: a)
        case .confirm(let id, let a, let d): WolConfirmSheet(store: store, hostID: id, action: a, delay: d)
        }
    }

    private var machines: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Machines").padding(.top, Space.s)
            if store.hosts.isEmpty {
                ForEach(0..<4, id: \.self) { _ in LoadingBlock(height: 92) }
            } else {
                ForEach(store.hosts) { h in
                    WolMachineCard(store: store, host: h, open: { sheet = .host(h.id) }, act: { a in act(h, a) })
                }
            }
        }
    }

    /// A card's power button. Wake: a tap. Anything else: the hold already happened, now Face ID (or, for a
    /// protected machine, the typed confirm sheet, which does its own Face ID).
    private func act(_ h: WolHost, _ a: WolAction) {
        if a.destructive {
            if WolGuard.needsTypedConfirm(h, a) { sheet = .confirm(host: h.id, action: a, delay: nil); return }
            Task {
                guard await store.confirmWithFaceID("\(a.title) \(h.name)") else { return }
                await store.power(h, a)
            }
        } else {
            Task { await store.power(h, a) }
        }
    }

    private func demoSetup() {
        guard Demo.isOn, !shown, let s = Demo.screen else { return }
        shown = true
        switch s {
        case "wol.host": sheet = .host(WolDemo.timerHost)
        case "wol.waking": sheet = .host(WolDemo.wakingHost)
        case "wol.allon": sheet = .plan("wake")
        case "wol.alloff": sheet = .plan("shutdown")
        case "wol.confirm": sheet = .confirm(host: WolDemo.coreHost, action: .shutdown, delay: nil)
        case "wol.vms": path = [.vms]
        case "wol.schedules": path = [.schedules]
        case "wol.ups": path = [.ups]
        case "wol.history": path = [.history]
        case "wol.log": path = [.log]
        default: break
        }
    }
}

// MARK: - Header

private struct WolHeader: View {
    @ObservedObject var store: WolStore

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Before the first list arrives there is no count to show: a quiet placeholder, not a false "0".
                Text(store.hosts.isEmpty ? "—" : "\(store.onCount)")
                    .font(.system(size: 40, weight: .bold).monospacedDigit())
                    .foregroundStyle(store.hosts.isEmpty ? Palette.text3 : Palette.text)
                    .contentTransition(.numericText())
                Text(store.hosts.isEmpty ? "machines" : "of \(store.hosts.count) on")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Palette.text2)
                    .lineLimit(1)
                Spacer(minLength: Space.s)
                WolReachChip(reach: store.reach)
            }
            .animation(Motion.standard, value: store.onCount)
            Text(subline)
                .font(Type_.caption)
                .foregroundStyle(Palette.text3)
                .contentTransition(.opacity)
        }
        .padding(.bottom, Space.xs)
    }

    private var subline: String {
        if store.dryRun { return "Practice mode: actions show their commands and run nothing" }
        if store.hosts.isEmpty { return store.reach == .direct || store.reach == .unknown ? "Loading machines..." : "No machines known yet" }
        let moving = store.hosts.filter(\.isMoving)
        if let m = moving.first {
            return moving.count == 1 ? "\(m.name) is \(m.power.word.lowercased())" : "\(moving.count) machines changing state"
        }
        if store.reach == .relay { return "Showing the last known state" }
        if let t = store.updatedAt, store.reach != .direct { return "Last known state from \(WolFormat.time(t))" }
        // Nothing moving: the next thing that will happen by itself, if any.
        let timed: [(WolHost, Date)] = store.hosts.compactMap { h -> (WolHost, Date)? in
            guard let at = h.timer?.at else { return nil }
            return (h, at.date)
        }
        if let next = timed.min(by: { $0.1 < $1.1 }), let p = next.0.timer,
           let left = WolFormat.duration(next.1.timeIntervalSinceNow) {
            let h = next.0
            return "\(h.name): \(WolAction.word(p.action).lowercased()) in \(left)"
        }
        let off = store.hosts.count - store.hosts.filter(\.isOn).count
        return off == 0 ? "Everything is on" : "\(off) off · updates live"
    }
}

// MARK: - Connection banner

/// Says why actions might not go straight out, and what happens to them. Silent while SakuWoL answers.
struct WolConnectionBanner: View {
    @ObservedObject var store: WolStore

    var body: some View {
        Group {
            switch store.reach {
            case .noInternet:
                Banner(tone: .bad, text: "No connection. Actions you take wait here and send by themselves when the phone is back online.")
            case .serverDown:
                Banner(tone: .bad, text: store.relay == nil
                       ? "SakuWoL is not answering. Away from home? Turn on Tailscale. Actions wait here and send when it answers."
                       : "SakuWoL and the backup path are not answering. Away from home? Turn on Tailscale. Actions wait here.") {
                    Button("Retry") { store.probeSoon(force: true) }
                        .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                }
            case .relay:
                Banner(tone: .warn, text: "Using backup wake path (Pi). SakuWoL is not answering, so only Wake works and states are not live.")
            default:
                EmptyView()
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}

// MARK: - Outbox

struct WolOutboxCard: View {
    @ObservedObject var store: WolStore

    var body: some View {
        Card(padding: Space.m) {
            HStack {
                SectionLabel(text: "Waiting to send")
                Spacer()
                Text("\(store.outbox.count)").font(Type_.micro).foregroundStyle(Palette.text3)
            }
            TimelineView(.periodic(from: .now, by: 1)) { t in
                VStack(spacing: 0) {
                    ForEach(Array(store.outbox.enumerated()), id: \.element.id) { n, i in
                        if n > 0 { Divider().overlay(Palette.line) }
                        row(i, now: t.date)
                    }
                }
            }
        }
    }

    private func row(_ i: WolIntent, now: Date) -> some View {
        let gone = i.state == .expired || i.state == .failed
        return HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(i.label).font(Type_.callout.weight(.semibold)).foregroundStyle(gone ? Palette.text2 : Palette.text)
                Text(detail(i, now: now))
                    .font(Type_.caption.monospacedDigit())
                    .foregroundStyle(gone ? Palette.warn : Palette.text3)
            }
            Spacer(minLength: Space.s)
            if gone {
                Button("Retry") { Task { await store.retry(i) } }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                Button { store.cancel(i) } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Remove")
            } else {
                Button("Cancel") { store.cancel(i) }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
            }
        }
        .padding(.vertical, Space.s)
    }

    private func detail(_ i: WolIntent, now: Date) -> String {
        switch i.state {
        case .expired:
            let again = "tap Retry\(i.destructive ? " (Face ID again)" : "")"
            if let e = i.lastError, e.hasPrefix("Unknown") || e.hasPrefix("Never") { return "\(e) · \(again)" }
            return "Not sent - \(again)"
        case .failed: return i.lastError ?? "Not sent"
        case .sending: return "Sending..."
        case .waiting:
            // Its reply was lost and its time is up: the next connection only asks SakuWoL whether it arrived.
            if i.isExpired(now), i.mayHaveArrived { return "Reply lost · checking whether it arrived" }
            let left = max(0, i.expires.timeIntervalSince(now))
            let why = i.lastError == "Waiting for sign-in" ? "Waiting for sign-in" : "Waiting for connection"
            return "\(why) · gives up in \(WolFormat.clock(left))"
        }
    }
}

// MARK: - All on / All off

private struct WolHeroRow: View {
    @ObservedObject var store: WolStore
    @Binding var sheet: WolSheet?

    var body: some View {
        let toWake = store.hosts.filter { $0.canWakeNow }.count
        let toStop = store.hosts.filter { $0.canShutNow && $0.role != "core" }.count
        HStack(spacing: Space.m) {
            WolHeroTile(title: "All on", detail: toWake == 0 ? "Everything is up" : "Wake \(toWake)",
                        destructive: false, enabled: toWake > 0) { sheet = .plan("wake") }
            WolHeroTile(title: "All off", detail: toStop == 0 ? "Nothing to stop" : "Shut down \(toStop)",
                        destructive: true, enabled: toStop > 0) { sheet = .plan("shutdown") }
        }
    }
}

/// Hold for a second: the ring fills, then the plan opens for a last look.
private struct WolHeroTile: View {
    let title: String
    let detail: String
    let destructive: Bool
    let enabled: Bool
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @Environment(\.appAccent) private var accent

    var body: some View {
        let tint = destructive ? Palette.bad : accent
        VStack(alignment: .leading, spacing: Space.m) {
            ZStack {
                Circle().fill(destructive ? Palette.surface2 : accent.opacity(0.12))
                Circle().strokeBorder(destructive ? Palette.lineStrong : accent.opacity(0.5), lineWidth: 1.5)
                Circle().trim(from: 0, to: progress)
                    .stroke(tint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(1.75)
                Image(systemName: "power")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(destructive ? (progress > 0 ? Palette.bad : Palette.text) : accent)
            }
            .frame(width: 54, height: 54)
            .scaleEffect(1 - 0.06 * progress)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Type_.headline).foregroundStyle(Palette.text)
                Text(detail).font(Type_.caption).foregroundStyle(Palette.text3).contentTransition(.opacity)
            }
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
            .strokeBorder(progress > 0 ? tint.opacity(0.5) : Palette.line, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .opacity(enabled ? 1 : 0.55)
        .modifier(WolHold(enabled: enabled, progress: $progress, label: title, action: action))
    }
}

// MARK: - UPS strip

struct WolUPSStrip: View {
    @ObservedObject var store: WolStore
    let open: () -> Void

    var body: some View {
        if let u = store.mainUPS {
            Button(action: open) {
                HStack(spacing: Space.m) {
                    Image(systemName: u.onBattery ? "battery.25" : "powerplug")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(u.onBattery ? Palette.warn : Palette.text2)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(u.statusWord).font(Type_.callout.weight(.semibold))
                            .foregroundStyle(u.onBattery ? Palette.warn : Palette.text)
                        Text(u.name).font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer(minLength: Space.s)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(runtime(u)).font(Type_.callout.weight(.medium).monospacedDigit()).foregroundStyle(Palette.text)
                        loadBar(u)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
                }
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.m)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
                    .strokeBorder(u.onBattery ? Palette.warn.opacity(0.5) : Palette.line, lineWidth: 1))
            }
            .buttonStyle(PressScale(amount: 0.985))
        }
    }

    private func runtime(_ u: WolUPS) -> String {
        guard let r = u.runtime_s else { return "—" }
        return "\(WolFormat.duration(r) ?? "") left"
    }

    private func loadBar(_ u: WolUPS) -> some View {
        let f = min(max((u.load_pct ?? 0) / 100, 0), 1)
        return HStack(spacing: 6) {
            Text("Load \(Int((u.load_pct ?? 0).rounded()))%").font(Type_.micro).foregroundStyle(Palette.text3)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surface3)
                Capsule().fill(f > 0.8 ? Palette.warn : Palette.text2).frame(width: 54 * f)
            }
            .frame(width: 54, height: 3)
        }
    }
}

// MARK: - Machine card

struct WolMachineCard: View {
    @ObservedObject var store: WolStore
    let host: WolHost
    let open: () -> Void
    let act: (WolAction) -> Void

    var body: some View {
        let busy = store.isBusy(host.id)
        HStack(alignment: .center, spacing: Space.m) {
            // The long-press menu lives on the info/name area only. It used to sit on the whole card,
            // which made iOS's context-menu long-press swallow the power button's own hold-to-shut-down
            // gesture (Brandon, Dec 19: holding power popped the menu instead of turning the machine off).
            Button(action: open) { info }
                .buttonStyle(PressScale(amount: 0.985))
                .contextMenu { menu }
            WolPowerButton(mode: mode(busy: busy), label: buttonLabel, action: tapPower)
        }
        .padding(.leading, Space.m)
        .padding(.trailing, Space.l)
        .padding(.vertical, Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(alignment: .bottom) {
            if host.isMoving { WolHairline(host: host).padding(.horizontal, Space.l).padding(.bottom, 1) }
        }
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var info: some View {
        HStack(alignment: .center, spacing: Space.s) {
            WolStateDot(power: shownPower)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(host.name).font(Type_.headline).foregroundStyle(Palette.text).lineLimit(1)
                    if host.protected {
                        Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.text3)
                            .accessibilityLabel("Protected")
                    }
                }
                Text(host.kindLine).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                statusLine
                // Its own line: tacked onto the facts it was the first thing cut off on a narrow phone.
                if host.controlDown, host.power == .on, store.reach == .direct {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .semibold))
                        Text("Controls not answering").lineLimit(1)
                    }
                    .font(Type_.caption.weight(.medium))
                    .foregroundStyle(Palette.warn)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    /// In backup-path mode nothing is live: the dot goes hollow ("not known now").
    private var shownPower: WolPower { store.reach == .relay ? .unknown : host.power }

    @ViewBuilder private var statusLine: some View {
        if store.reach == .relay {
            Text("Last seen \(host.power.word.lowercased())").font(Type_.caption).foregroundStyle(Palette.text3)
        } else if let q = store.queued(for: host.id), q.state != .expired {
            Text("\(WolAction.word(q.action)) waiting to send").font(Type_.caption.weight(.medium)).foregroundStyle(Palette.warn)
        } else if let t = host.timer, let at = timerFire(t) {
            HStack(spacing: 4) {
                Text("\(WolAction.word(t.action)) in").foregroundStyle(Palette.warn)
                Text(timerInterval: Date()...max(at, Date().addingTimeInterval(1)), countsDown: true)
                    .foregroundStyle(Palette.warn).monospacedDigit()
            }
            .font(Type_.caption.weight(.medium))
        } else {
            HStack(spacing: 0) {
                Text(host.power.word).foregroundStyle(host.power == .off || host.power == .unknown ? Palette.text2 : host.power.color)
                Text(facts).foregroundStyle(Palette.text2)
            }
            .font(Type_.caption.weight(.medium).monospacedDigit())
            .lineLimit(1)
        }
    }

    private func timerFire(_ t: WolPending) -> Date? {
        if let e = t.eta_s { return (store.updatedAt ?? Date()).addingTimeInterval(e) }
        return t.at?.date
    }

    private var facts: String {
        var out: [String] = []
        if host.power == .on {
            if let u = WolFormat.duration(host.uptimeNow) { out.append(u) }
            if let p = WolFormat.ping(host.ping_ms) { out.append(p) }
        } else if host.power == .off, let s = host.since {
            out.append("since \(WolFormat.time(s.date))")
        }
        return out.isEmpty ? "" : " · " + out.joined(separator: " · ")
    }

    private func mode(busy: Bool) -> WolPowerButton.Mode {
        if store.reach == .relay { return store.relayCanWake(host) ? .wake : .unavailable }
        if busy || host.isMoving { return .busy }
        if host.timer != nil { return .timer }
        if host.canWakeNow { return .wake }
        if host.canShutNow { return .off }
        return .unavailable
    }

    private var buttonLabel: String {
        switch mode(busy: false) {
        case .wake: return "Wake \(host.name)"
        case .off: return "Shut down \(host.name)"
        default: return "\(host.name) power"
        }
    }

    private func tapPower() {
        switch mode(busy: store.isBusy(host.id)) {
        case .wake: act(.wake)
        case .off: act(.shutdown)
        case .busy, .timer: open()
        case .unavailable:
            if store.reach == .relay { store.toaster.show("The backup path can only wake machines it knows") }
            else if host.power == .off && !host.capabilities.wake { store.toaster.show("\(host.name) can't be woken remotely") }
            else { open() }
        }
    }

    @ViewBuilder private var menu: some View {
        Button { open() } label: { Label("Details", systemImage: "info.circle") }
        if store.reach != .relay {
            if host.canWakeNow { Button { act(.wake) } label: { Label("Wake", systemImage: "power") } }
            if host.canShutNow {
                Button(role: .destructive) { act(.shutdown) } label: { Label("Shut down", systemImage: "power") }
                if host.capabilities.restart { Button(role: .destructive) { act(.restart) } label: { Label("Restart", systemImage: "arrow.clockwise") } }
            }
        }
    }
}

// MARK: - More

private struct WolMoreLinks: View {
    @ObservedObject var store: WolStore
    @Binding var path: [WolRoute]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "More").padding(.top, Space.m)
            VStack(spacing: 0) {
                row("Virtual machines", "square.stack.3d.up", .vms, enabled: live)
                divider
                row("Schedules", "calendar.badge.clock", .schedules, enabled: live)
                divider
                row("Power", "bolt", .ups, enabled: true)
                divider
                row("History", "clock.arrow.circlepath", .history, enabled: live)
                divider
                row("Activity log", "list.bullet.rectangle", .log, enabled: true)
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        }
    }

    /// These screens read from SakuWoL itself (still connecting counts: they load once it answers).
    private var live: Bool { store.reach == .direct || store.reach == .unknown }

    private var divider: some View { Divider().overlay(Palette.line).padding(.leading, 52) }

    private func row(_ title: String, _ symbol: String, _ r: WolRoute, enabled: Bool) -> some View {
        Button { path.append(r) } label: {
            HStack(spacing: Space.m) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(enabled ? Palette.text2 : Palette.text3.opacity(0.6)).frame(width: 24)
                Text(title).font(Type_.body).foregroundStyle(enabled ? Palette.text : Palette.text3)
                Spacer()
                if enabled {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
                } else {
                    Text("Offline").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            .padding(.horizontal, Space.l)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        // Greyed rows read from SakuWoL itself: no dead screen of loading blocks while it is not answering.
        .disabled(!enabled)
        .animation(Motion.standard, value: enabled)
    }
}

private struct WolMenu: View {
    @ObservedObject var store: WolStore
    @State private var confirmSignOut = false

    var body: some View {
        Menu {
            Toggle(isOn: $store.dryRun) { Label("Practice mode", systemImage: "testtube.2") }
            Button { Task { await store.refreshOpen() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            Divider()
            Button(role: .destructive) { confirmSignOut = true } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text2)
                .frame(width: 36, height: 36)
        }
        .accessibilityLabel("Options")
        .confirmationDialog("Sign out of SakuWoL?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await store.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You will need the SakuWoL PIN again on this phone.")
        }
    }
}
