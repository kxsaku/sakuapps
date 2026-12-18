import SwiftUI
import UIKit

// MARK: - Machine detail

struct WolDetailSheet: View {
    @ObservedObject var store: WolStore
    let hostID: String
    @State private var confirm: WolSheet?
    @State private var customDelay = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let h = store.host(hostID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.l) {
                        header(h)
                        WolPowerRing(host: store.reach == .relay ? stale(h) : h, job: store.latestJob(for: h.id))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Space.s)
                        WolDetailStats(host: h, relay: store.reach == .relay)
                        if h.controlDown, store.reach == .direct {
                            Banner(tone: .warn, text: "It answers ping, but SakuWoL cannot reach its controls"
                                   + (h.control?.error.map { " (\($0))" } ?? "")
                                   + ". Shut down and restart will fail until that works again.")
                        }
                        if let t = h.timer, store.reach == .direct { WolTimerCard(store: store, host: h, timer: t) }
                        if let j = store.latestJob(for: h.id) { WolStepsCard(job: j, hostID: h.id) }
                        WolDetailActions(store: store, host: h, perform: { a, d in perform(h, a, delay: d) },
                                         custom: { customDelay = true })
                        notices(h)
                    }
                    .padding(Space.xl)
                }
                .scrollIndicators(.hidden)
                .sheet(item: $confirm) { s in
                    if case .confirm(let id, let a, let d) = s { WolConfirmSheet(store: store, hostID: id, action: a, delay: d) }
                }
                .sheet(isPresented: $customDelay) {
                    WolDelayPicker { secs in perform(h, .shutdown, delay: secs) }
                }
            } else {
                EmptyNote(text: "This machine is no longer listed.").padding(Space.xl)
            }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
    }

    /// In backup-path mode the state is the last one known, shown hollow.
    private func stale(_ h: WolHost) -> WolHost { var c = h; c.state = "unknown"; return c }

    private func header(_ h: WolHost) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(h.name).font(Type_.display).foregroundStyle(Palette.text)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    if h.protected {
                        Pill(text: "Protected", tone: .warn)
                    }
                }
                Text([h.kindLine, h.os].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.callout).foregroundStyle(Palette.text3)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text2)
                    .frame(width: 34, height: 34).background(Palette.surface2, in: Circle())
            }
            .accessibilityLabel("Close")
        }
    }

    @ViewBuilder private func notices(_ h: WolHost) -> some View {
        if !h.warnings.isEmpty {
            VStack(spacing: Space.s) {
                ForEach(h.warnings, id: \.self) { w in Banner(tone: .warn, text: w) }
            }
        }
        let notes = ([h.wakeWord].compactMap { $0 } + h.notes)
        if !notes.isEmpty || h.last_action != nil {
            Card(padding: Space.l) {
                SectionLabel(text: "Notes")
                ForEach(notes, id: \.self) { n in
                    Text(n).font(Type_.callout).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
                if let l = h.last_action {
                    HStack(spacing: 6) {
                        Circle().fill(l.ok == false ? Palette.bad : Palette.ok).frame(width: 6, height: 6)
                        Text("Last: \(WolAction.word(l.action))\(l.at.map { " · " + WolFormat.time($0.date) } ?? "")\(l.ok == false ? " · failed" : "")")
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
            }
        }
    }

    /// Wake and Cancel go straight out. Everything else: typed confirm (protected) or Face ID first.
    private func perform(_ h: WolHost, _ a: WolAction, delay: Int?) {
        if a.destructive {
            if WolGuard.needsTypedConfirm(h, a) { confirm = .confirm(host: h.id, action: a, delay: delay); return }
            Task {
                let what = delay.map { "\(a.title) \(h.name) in \(WolFormat.duration(Double($0)) ?? "")" } ?? "\(a.title) \(h.name)"
                guard await store.confirmWithFaceID(what) else { return }
                await store.power(h, a, delay: delay)
            }
        } else {
            Task { await store.power(h, a) }
        }
    }
}

private struct WolDetailStats: View {
    let host: WolHost
    let relay: Bool

    var body: some View {
        VStack(spacing: Space.l) {
            HStack(spacing: Space.l) {
                WolStat(label: "Ping", value: relay ? "—" : (WolFormat.ping(host.ping_ms) ?? "—"))
                WolStat(label: "Up for", value: relay ? "—" : (host.isOn ? WolFormat.duration(host.uptimeNow) ?? "—" : "—"))
            }
            HStack(spacing: Space.l) {
                WolStat(label: "Last boot", value: host.boot_time.map { WolFormat.time($0.date) } ?? "—")
                WolStat(label: "Address", value: host.ip ?? "—")
            }
        }
        .padding(Space.l)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// A shutdown (or restart / hibernate) set to fire later: live countdown and Cancel.
private struct WolTimerCard: View {
    @ObservedObject var store: WolStore
    let host: WolHost
    let timer: WolPending

    var body: some View {
        let fire = (timer.eta_s.map { (store.updatedAt ?? Date()).addingTimeInterval($0) }) ?? timer.at?.date ?? Date()
        HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(WolAction.word(timer.action)) in").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.warn)
                Text(timerInterval: Date()...max(fire, Date().addingTimeInterval(1)), countsDown: true)
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Palette.text)
                Text("at \(WolFormat.time(fire))").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer()
            Button("Cancel") { Task { await store.power(host, .cancel) } }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(store.sending.contains(host.id))
        }
        .padding(Space.l)
        .background(Palette.warn.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.warn.opacity(0.35), lineWidth: 1))
    }
}

/// The steps of the newest job on this machine, as the server reports them.
struct WolStepsCard: View {
    let job: WolJob
    let hostID: String?

    var body: some View {
        let steps = hostID.map { job.steps(for: $0) } ?? job.steps
        Card(padding: Space.l) {
            HStack {
                SectionLabel(text: job.dry_run ? "Practice run" : "Progress")
                Spacer()
                Text(stateWord).font(Type_.micro).foregroundStyle(stateTone.color)
            }
            if steps.isEmpty {
                HStack(spacing: Space.s) {
                    ProgressView().tint(Palette.text3).scaleEffect(0.8)
                    Text("Waiting for the server").font(Type_.callout).foregroundStyle(Palette.text3)
                }
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { n, s in
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    mark(s, last: n == steps.count - 1)
                        .frame(width: 16)
                    Text(s.msg).font(Type_.callout).foregroundStyle(s.ok == false ? Palette.bad : Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if let t = s.t {
                        Text(WolFormat.time(t.date)).font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.standard, value: steps.count)
    }

    @ViewBuilder private func mark(_ s: WolJob.Step, last: Bool) -> some View {
        if s.ok == false {
            Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.bad)
        } else if s.ok == true || !last || job.isOver {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.ok)
        } else {
            Circle().fill(Palette.info).frame(width: 6, height: 6)
        }
    }

    private var stateWord: String {
        switch job.state {
        case "queued": return "Queued"
        case "running": return "Running"
        case "waiting": return "Waiting"
        case "done": return "Done"
        case "failed": return "Failed"
        case "cancelled": return "Cancelled"
        default: return job.state.capitalized
        }
    }
    private var stateTone: Tone {
        switch job.state {
        case "done": return .ok
        case "failed": return .bad
        case "cancelled": return .neutral
        default: return .info
        }
    }
}

private struct WolDetailActions: View {
    @ObservedObject var store: WolStore
    let host: WolHost
    let perform: (WolAction, Int?) -> Void
    let custom: () -> Void

    var body: some View {
        let busy = store.isBusy(host.id)
        VStack(spacing: Space.m) {
            if store.reach == .relay {
                if store.relayCanWake(host) {
                    WolActionBar(title: "Wake through the Pi", busy: store.sending.contains(host.id)) {
                        Task { await store.power(host, .wake) }
                    }
                } else {
                    Banner(tone: .neutral, text: "Only Wake works on the backup path, and not for this machine.")
                }
            } else if host.isMoving || busy {
                WolActionBar(title: movingTitle, enabled: false, busy: true) {}
            } else if host.canWakeNow {
                WolActionBar(title: "Wake") { perform(.wake, nil) }
            } else if host.canShutNow && host.timer == nil {
                WolActionBar(title: "Shut down", hold: true) { perform(.shutdown, nil) }
            } else if host.power == .off && !host.capabilities.wake {
                Banner(tone: .neutral, text: "\(host.name) can't be woken remotely. Use its power button.")
            }
            if store.reach != .relay && host.isOn && !busy && host.timer == nil { tiles }
        }
    }

    private var movingTitle: String {
        if let q = store.queued(for: host.id), q.state != .expired { return "\(WolAction.word(q.action)) waiting to send" }
        switch host.power {
        case .waking: return "Waking"
        case .shutting_down: return "Shutting down"
        case .restarting: return "Restarting"
        default: return "Working"
        }
    }

    private var tiles: some View {
        HStack(spacing: Space.s) {
            if host.capabilities.restart {
                WolActionTile(title: "Restart", symbol: "arrow.clockwise") { perform(.restart, nil) }
            }
            if host.capabilities.hibernate {
                WolActionTile(title: "Hibernate", symbol: "moon") { perform(.hibernate, nil) }
            }
            if host.capabilities.shutdown && host.timer == nil {
                Menu {
                    Button("In 15 minutes") { perform(.shutdown, 900) }
                    Button("In 30 minutes") { perform(.shutdown, 1800) }
                    Button("In 1 hour") { perform(.shutdown, 3600) }
                    Button("In 2 hours") { perform(.shutdown, 7200) }
                    Button("Custom...") { custom() }
                } label: {
                    WolActionTile(title: "Shut down in", symbol: "timer", hold: false) {}
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// Hours and minutes for a delayed shutdown (server timer, up to 4 hours).
struct WolDelayPicker: View {
    let done: (Int) -> Void
    @State private var hours = 0
    @State private var minutes = 45
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Shut down in").font(Type_.title).foregroundStyle(Palette.text)
            HStack(spacing: 0) {
                Picker("Hours", selection: $hours) { ForEach(0...4, id: \.self) { Text("\($0) h").tag($0) } }
                    .pickerStyle(.wheel)
                Picker("Minutes", selection: $minutes) { ForEach(Array(stride(from: 0, through: 55, by: 5)), id: \.self) { Text("\($0) min").tag($0) } }
                    .pickerStyle(.wheel)
            }
            .frame(height: 160)
            Button("Set timer") {
                let s = min(14_400, hours * 3600 + minutes * 60)
                dismiss()
                if s > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { done(s) } }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(hours * 3600 + minutes * 60 == 0)
        }
        .padding(Space.xl)
        .presentationDetents([.height(340)])
        .presentationBackground(Palette.bg)
    }
}

// MARK: - Typed confirm (protected machines and VMs)

/// Shows what goes down with it, asks for the name typed, a hold, then Face ID.
struct WolTypedConfirm: View {
    let title: String
    let warnings: [String]
    let word: String
    let actionTitle: String
    let onConfirm: () async -> Void
    @State private var typed = ""
    @State private var busy = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    private var matches: Bool { typed.trimmingCharacters(in: .whitespaces).lowercased() == word.lowercased() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(alignment: .top) {
                    Text(title).font(Type_.title).foregroundStyle(Palette.text)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text2)
                            .frame(width: 34, height: 34).background(Palette.surface2, in: Circle())
                    }
                    .accessibilityLabel("Close")
                }
                ForEach(warnings, id: \.self) { w in Banner(tone: .warn, text: w) }
                VStack(alignment: .leading, spacing: Space.s) {
                    (Text("Type ").foregroundColor(Palette.text2) + Text(word).foregroundColor(Palette.text).bold()
                     + Text(" to confirm").foregroundColor(Palette.text2))
                        .font(Type_.callout)
                    TextField("", text: $typed, prompt: Text(word).foregroundColor(Palette.text3.opacity(0.5)))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 20, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, Space.l)
                        .frame(height: 54)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                            .strokeBorder(matches ? Palette.ok.opacity(0.7) : (focused ? Palette.lineStrong : Palette.line), lineWidth: 1))
                        .animation(Motion.quick, value: matches)
                        .focused($focused)
                }
                WolActionBar(title: actionTitle, hold: true, enabled: matches, busy: busy) {
                    busy = true
                    Task {
                        await onConfirm()
                        busy = false
                    }
                }
                Text("Face ID follows the hold.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .padding(Space.xl)
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .onAppear { if Demo.isOn { typed = word } else { focused = true } }
    }
}

struct WolConfirmSheet: View {
    @ObservedObject var store: WolStore
    let hostID: String
    let action: WolAction
    let delay: Int?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let h = store.host(hostID)
        let name = h?.name ?? hostID
        let title = delay.map { "\(action.title) \(name) in \(WolFormat.duration(Double($0)) ?? "")?" } ?? "\(action.title) \(name)?"
        WolTypedConfirm(title: title, warnings: h?.warnings ?? [], word: hostID, actionTitle: "Hold to \(action.title.lowercased())") {
            guard let h, await store.confirmWithFaceID("\(action.title) \(name)") else { return }
            dismiss()
            await store.power(h, action, delay: delay, confirm: h.id)
        }
    }
}

// MARK: - All on / All off plan

struct WolPlanSheet: View {
    @ObservedObject var store: WolStore
    let action: String                 // wake | shutdown
    @State private var plan: WolPlan?
    @State private var include: [String: Bool] = [:]
    @State private var error: String?
    @State private var typed = ""
    @State private var sending = false
    @State private var jobID: String?
    @State private var sentHosts: [String] = []
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    private var waking: Bool { action == "wake" }
    private var chosen: [WolPlan.Item] { (plan?.hosts ?? []).filter { include[$0.id] ?? false }.sorted { $0.order < $1.order } }
    private var protectedChosen: Bool { chosen.contains { store.host($0.id)?.protected == true } }
    private var ready: Bool { !chosen.isEmpty && (!protectedChosen || typed.trimmingCharacters(in: .whitespaces) == "ALL") }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                head
                if let jobID { progress(jobID) }
                else if let error { Banner(tone: .bad, text: error) }
                else if let plan { list(plan) }
                else { ForEach(0..<5, id: \.self) { _ in LoadingBlock(height: 52) } }
            }
            .padding(Space.xl)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) { if jobID == nil && plan != nil { footer } }
        .modifier(ToastHost(toaster: store.toaster))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .task { await load() }
    }

    private var head: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(waking ? "All on" : "All off").font(Type_.display).foregroundStyle(Palette.text)
                Text(waking ? "Storage first, then servers, then the desktop." : "Desktop and game server first, storage last.")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text2)
                    .frame(width: 34, height: 34).background(Palette.surface2, in: Circle())
            }
            .accessibilityLabel("Close")
        }
    }

    private func list(_ p: WolPlan) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "In this order")
            VStack(spacing: 0) {
                ForEach(Array(p.hosts.sorted { $0.order < $1.order }.enumerated()), id: \.element.id) { n, item in
                    if n > 0 { Divider().overlay(Palette.line).padding(.leading, 52) }
                    row(item, n + 1)
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            if protectedChosen { allConfirm }
        }
    }

    private func row(_ item: WolPlan.Item, _ n: Int) -> some View {
        let h = store.host(item.id)
        let on = include[item.id] ?? false
        return HStack(alignment: .center, spacing: Space.m) {
            Text("\(n)").font(Type_.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(on ? accent : Palette.text3)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(h?.name ?? item.id).font(Type_.body.weight(.medium)).foregroundStyle(on ? Palette.text : Palette.text2)
                    if h?.protected == true {
                        Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.text3)
                    }
                }
                // The live state next to the plan's reason: the sheet can sit open while machines change.
                Text(rowLine(item, h))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: Space.s)
            Toggle("", isOn: Binding(get: { include[item.id] ?? false },
                                     set: { v in withAnimation(Motion.standard) { include[item.id] = v } }))
                .labelsHidden()
                .tint(waking ? accent : Palette.bad)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
    }

    /// The plan's reason, then the live state, unless the reason already says it ("Already on · On").
    private func rowLine(_ item: WolPlan.Item, _ h: WolHost?) -> String {
        let reason = item.reason.map(\.wolSentence) ?? h?.kindWord
        guard let h else { return reason ?? "" }
        let r = (reason ?? "").lowercased()
        let saysState = r.hasPrefix("already") || r.hasPrefix("not answering") || r.hasPrefix("no answer")
        return [reason, saysState ? nil : h.power.word].compactMap { $0 }.joined(separator: " · ")
    }

    private var allConfirm: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Banner(tone: .warn, text: "A core machine is included. SakuWoL, DNS or the wake relay may go down with it.")
            WolAllField(typed: $typed)
        }
    }

    private var footer: some View {
        VStack(spacing: Space.s) {
            if waking {
                WolActionBar(title: chosen.isEmpty ? "Nothing selected" : "Wake \(chosen.count) machine\(chosen.count == 1 ? "" : "s")",
                             enabled: ready, busy: sending) { go() }
            } else {
                WolActionBar(title: chosen.isEmpty ? "Nothing selected" : "Shut down \(chosen.count) machine\(chosen.count == 1 ? "" : "s")",
                             hold: true, enabled: ready, busy: sending) { go() }
            }
        }
        .padding(.horizontal, Space.xl)
        .padding(.top, Space.m)
        .padding(.bottom, Space.s)
        .background(Palette.bg)
    }

    private func load() async {
        do {
            let p = try await store.plan(action)
            var inc: [String: Bool] = [:]
            for i in p.hosts { inc[i.id] = i.include }
            withAnimation(Motion.standard) { include = inc; plan = p }
        } catch is CancellationError {
        } catch {
            withAnimation(Motion.standard) { self.error = error.localizedDescription }
        }
    }

    private func go() {
        let ids = chosen.map(\.id)
        sending = true
        Task {
            defer { sending = false }
            if !waking {
                guard await store.confirmWithFaceID("Shut down \(ids.count) machines") else { return }
            }
            let job = await store.group(action, hosts: ids, confirm: protectedChosen ? "ALL" : nil)
            sentHosts = ids
            if let job { withAnimation(Motion.sheet) { jobID = job } }
            else if !store.outbox.isEmpty || store.reach != .direct { dismiss() }
        }
    }

    /// Live group progress: each machine's state, and the job's steps.
    private func progress(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(spacing: 0) {
                ForEach(Array(sentHosts.enumerated()), id: \.element) { n, hid in
                    if n > 0 { Divider().overlay(Palette.line).padding(.leading, 48) }
                    if let h = store.host(hid) {
                        HStack(spacing: Space.m) {
                            WolStateDot(power: h.power)
                            Text(h.name).font(Type_.body.weight(.medium)).foregroundStyle(Palette.text)
                            Spacer()
                            Text(h.power.word).font(Type_.callout).foregroundStyle(h.power == .off ? Palette.text2 : h.power.color)
                        }
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, Space.m)
                    }
                }
            }
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            if let j = store.jobs[id] { WolStepsCard(job: j, hostID: nil) }
            Button("Done") { dismiss() }.buttonStyle(SecondaryButtonStyle())
        }
        .transition(.opacity)
    }
}

/// "Type ALL to confirm" for a shutdown that includes a core machine. Same look as the typed name confirm: the
/// border turns green once it matches.
struct WolAllField: View {
    @Binding var typed: String
    @FocusState private var focused: Bool
    private var matches: Bool { typed.trimmingCharacters(in: .whitespaces) == "ALL" }

    var body: some View {
        TextField("", text: $typed, prompt: Text("Type ALL to confirm").foregroundColor(Palette.text3))
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .font(.system(size: 18, weight: .medium, design: .monospaced))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, Space.l)
            .frame(height: 50)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                .strokeBorder(matches ? Palette.ok.opacity(0.7) : (focused ? Palette.lineStrong : Palette.line), lineWidth: 1))
            .animation(Motion.quick, value: matches)
            .focused($focused)
    }
}
