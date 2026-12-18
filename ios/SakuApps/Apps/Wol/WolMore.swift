import SwiftUI
import UIKit

// MARK: - Virtual machines

struct WolVMsView: View {
    @ObservedObject var store: WolStore
    @State private var confirm: WolVMConfirm?

    struct WolVMConfirm: Identifiable { let vm: WolVM; let action: String; var id: String { vm.name + action } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Hyper-V guests on the main server. Read only while this screen is open.")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                if let e = store.vmsError { Banner(tone: .bad, text: e) }
                if !store.vmsLoaded && store.vms.isEmpty {
                    ForEach(0..<5, id: \.self) { _ in LoadingBlock(height: 76) }
                }
                ForEach(store.vms) { vm in
                    WolVMRow(store: store, vm: vm) { action in act(vm, action) }
                }
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Virtual machines")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.loadVMs(force: true) }
        .task {
            // The server asks Hyper-V only while someone looks (cached 30 s there too).
            while !Task.isCancelled {
                await store.loadVMs(force: true)
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .sheet(item: $confirm) { c in
            WolTypedConfirm(title: "\(c.action == "save" ? "Save" : "Shut down") \(c.vm.name)?",
                            warnings: [c.vm.note].compactMap { $0 }, word: c.vm.name,
                            actionTitle: c.action == "save" ? "Hold to save" : "Hold to shut down") {
                guard await store.confirmWithFaceID("\(c.action == "save" ? "Save" : "Shut down") \(c.vm.name)") else { return }
                confirm = nil
                await store.vmPower(c.vm, c.action, confirm: c.vm.name)
            }
        }
    }

    private func act(_ vm: WolVM, _ action: String) {
        if action == "start" { Task { await store.vmPower(vm, "start", confirm: nil) }; return }
        if vm.protected { confirm = WolVMConfirm(vm: vm, action: action); return }
        Task {
            guard await store.confirmWithFaceID("\(action == "save" ? "Save" : "Shut down") \(vm.name)") else { return }
            await store.vmPower(vm, action, confirm: nil)
        }
    }
}

private struct WolVMRow: View {
    @ObservedObject var store: WolStore
    let vm: WolVM
    let act: (String) -> Void

    var body: some View {
        HStack(spacing: Space.m) {
            WolStateDot(power: power)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(vm.name).font(Type_.headline).foregroundStyle(Palette.text).lineLimit(1)
                    if vm.protected {
                        Image(systemName: "lock.fill").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.text3)
                    }
                }
                Text(line).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).lineLimit(1)
                if let n = vm.note, !n.isEmpty {
                    Text(n).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            WolPowerButton(mode: mode, size: 44, label: vm.running ? "Shut down \(vm.name)" : "Start \(vm.name)") {
                switch mode {
                case .wake: act("start")
                case .off: act("shutdown")
                default: break
                }
            }
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .contextMenu {
            if vm.running {
                Button(role: .destructive) { act("shutdown") } label: { Label("Shut down", systemImage: "power") }
                Button(role: .destructive) { act("save") } label: { Label("Save state", systemImage: "square.and.arrow.down") }
            } else if vm.state == "off" || vm.state == "saved" {
                Button { act("start") } label: { Label("Start", systemImage: "play") }
            }
        }
    }

    private var power: WolPower {
        switch vm.state {
        case "running": return .on
        case "starting": return .waking
        case "stopping": return .shutting_down
        case "off": return .off
        default: return .unknown
        }
    }

    private var mode: WolPowerButton.Mode {
        if store.sending.contains(vm.name) || vm.state == "starting" || vm.state == "stopping" { return .busy }
        if vm.running { return .off }
        if vm.state == "off" || vm.state == "saved" { return .wake }
        return .unavailable
    }

    private var line: String {
        var out = [vm.word]
        if vm.running {
            if let u = WolFormat.duration(vm.uptime_s) { out.append(u) }
            if let c = vm.cpu_pct { out.append("CPU \(Int(c.rounded()))%") }
            if let m = vm.mem_mb { out.append(m >= 1024 ? String(format: "%.1f GB", m / 1024) : "\(Int(m)) MB") }
        }
        return out.joined(separator: " · ")
    }
}

// MARK: - Schedules

struct WolSchedulesView: View {
    @ObservedObject var store: WolStore
    @State private var editing: WolSchedule?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Times are Pacific. A missed time (server off) is skipped, never run late.")
                    .font(Type_.callout).foregroundStyle(Palette.text3)
                if !store.schedulesLoaded && store.schedules.isEmpty {
                    ForEach(0..<3, id: \.self) { _ in LoadingBlock(height: 88) }
                } else if store.schedules.isEmpty {
                    EmptyNote(text: "No schedules yet.").padding(.vertical, Space.l)
                }
                ForEach(store.schedules) { s in
                    Button { editing = s } label: { WolScheduleRow(store: store, schedule: s) }
                        .buttonStyle(PressScale(amount: 0.985))
                }
                Button { editing = .blank() } label: {
                    Label("New schedule", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(SecondaryButtonStyle())
                .padding(.top, Space.s)
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Schedules")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadSchedules() }
        .refreshable { await store.loadSchedules() }
        .sheet(item: $editing) { s in WolScheduleEditor(store: store, schedule: s) }
    }
}

private struct WolScheduleRow: View {
    @ObservedObject var store: WolStore
    let schedule: WolSchedule

    var body: some View {
        HStack(alignment: .center, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(schedule.timeText).font(.system(size: 26, weight: .semibold).monospacedDigit())
                        .foregroundStyle(schedule.enabled ? Palette.text : Palette.text3)
                    Text(schedule.action == "wake" ? "Wake" : "Shut down")
                        .font(Type_.callout.weight(.semibold))
                        .foregroundStyle(schedule.action == "wake" ? AnyShapeStyle(SakuApp.wol.accent) : AnyShapeStyle(Palette.text2))
                }
                Text(schedule.name.isEmpty ? names : schedule.name).font(Type_.callout).foregroundStyle(Palette.text2).lineLimit(1)
                Text(sub).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { schedule.enabled }, set: { v in Task { await store.setEnabled(schedule, v) } }))
                .labelsHidden()
                .tint(SakuApp.wol.accent)
        }
        .padding(Space.l)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var names: String {
        schedule.hosts.map { id in store.host(id)?.name ?? id }.joined(separator: ", ")
    }
    private var sub: String {
        var s = schedule.daysText
        if !schedule.name.isEmpty { s += " · " + names }
        if schedule.enabled, let n = schedule.next_run { s += " · next: \(WolFormat.day(n.date))" }
        return s
    }
}

struct WolScheduleEditor: View {
    @ObservedObject var store: WolStore
    @State var schedule: WolSchedule
    @State private var time = Date()
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var typedAll = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    /// A shutdown schedule with saku-server or the Pi in it needs "ALL" typed, like All off.
    private var needsAll: Bool { schedule.action == "shutdown" && schedule.hosts.contains(where: { store.host($0)?.protected == true }) }
    private var allOK: Bool { !needsAll || typedAll.trimmingCharacters(in: .whitespaces) == "ALL" }

    private static let zone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    private var isNew: Bool { schedule.id.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    field("Name") {
                        TextField("", text: $schedule.name, prompt: Text("Optional").foregroundColor(Palette.text3))
                            .font(Type_.body).foregroundStyle(Palette.text)
                            .padding(.horizontal, Space.l).frame(height: 48)
                            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    }
                    field("Action") {
                        Picker("Action", selection: $schedule.action) {
                            Text("Wake").tag("wake")
                            Text("Shut down").tag("shutdown")
                        }
                        .pickerStyle(.segmented)
                    }
                    field("Time (Pacific)") {
                        DatePicker("", selection: $time, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .environment(\.timeZone, Self.zone)
                            .frame(maxWidth: .infinity)
                            .frame(height: 150)
                            .clipped()
                    }
                    field("Days") { days }
                    field("Machines") { machines }
                    if needsAll {
                        Banner(tone: .warn, text: "A core machine is in this shutdown. SakuWoL, DNS or the wake relay may go down with it when it runs.")
                        TextField("", text: $typedAll, prompt: Text("Type ALL to confirm").foregroundColor(Palette.text3))
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.system(size: 18, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, Space.l)
                            .frame(height: 50)
                            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    }
                    Toggle(isOn: $schedule.enabled) { Text("On").font(Type_.body).foregroundStyle(Palette.text) }
                        .tint(accent)
                    if !isNew {
                        Button("Delete schedule", role: .destructive) { confirmDelete = true }
                            .font(Type_.body).foregroundStyle(Palette.bad)
                    }
                }
                .padding(Space.xl)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .navigationTitle(isNew ? "New schedule" : "Edit schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() }.foregroundStyle(Palette.text2) }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(saving ? "Saving" : "Save") { save() }
                        .font(Type_.body.weight(.semibold))
                        .disabled(saving || schedule.hosts.isEmpty || schedule.days.isEmpty || !allOK)
                }
            }
            .confirmationDialog("Delete this schedule?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { Task { await store.deleteSchedule(schedule); dismiss() } }
                Button("Cancel", role: .cancel) {}
            }
        }
        .presentationBackground(Palette.bg)
        .onAppear { time = Self.date(schedule.time) }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: label)
            content()
        }
    }

    private var days: some View {
        HStack(spacing: 6) {
            ForEach(0..<7, id: \.self) { d in
                let on = schedule.days.contains(d)
                Button {
                    withAnimation(Motion.quick) {
                        if on { schedule.days.removeAll { $0 == d } } else { schedule.days.append(d) }
                    }
                } label: {
                    Text(["M", "T", "W", "T", "F", "S", "S"][d])
                        .font(Type_.callout.weight(.semibold))
                        .foregroundStyle(on ? Palette.bg : Palette.text2)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(on ? accent : Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                .buttonStyle(PressScale(amount: 0.94))
                .accessibilityLabel(["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][d])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private var machines: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.hosts.enumerated()), id: \.element.id) { n, h in
                if n > 0 { Divider().overlay(Palette.line) }
                let on = schedule.hosts.contains(h.id)
                let able = schedule.action == "wake" ? h.capabilities.wake : h.capabilities.shutdown
                Button {
                    withAnimation(Motion.quick) {
                        if on { schedule.hosts.removeAll { $0 == h.id } } else { schedule.hosts.append(h.id) }
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(h.name).font(Type_.body).foregroundStyle(able ? Palette.text : Palette.text3)
                            if !able { Text(schedule.action == "wake" ? "Can't be woken remotely" : "Can't be shut down from here").font(Type_.caption).foregroundStyle(Palette.text3) }
                        }
                        Spacer()
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 20)).foregroundStyle(on ? accent : Palette.lineStrong)
                    }
                    .padding(.horizontal, Space.l).frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .disabled(!able && !on)
            }
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
    }

    private static func date(_ hhmm: String) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let p = hhmm.split(separator: ":").compactMap { Int($0) }
        var c = cal.dateComponents([.year, .month, .day], from: Date())
        c.hour = p.first ?? 7
        c.minute = p.count > 1 ? p[1] : 0
        return cal.date(from: c) ?? Date()
    }

    private static func hhmm(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let c = cal.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func save() {
        schedule.time = Self.hhmm(time)
        saving = true
        Task {
            defer { saving = false }
            if schedule.action == "shutdown", schedule.enabled {
                guard await store.confirmWithFaceID("Save a shutdown schedule") else { return }
            }
            if await store.saveSchedule(schedule, confirmAll: needsAll && allOK) { dismiss() }
        }
    }
}

// MARK: - Power (UPS)

struct WolUPSView: View {
    @ObservedObject var store: WolStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if !store.upsLoaded { LoadingBlock(height: 220) }
                else if store.ups.isEmpty { EmptyNote(text: "No UPS reported.") }
                ForEach(store.ups) { u in WolUPSCard(ups: u) }
                Text("Read from the UPS every 30 seconds.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Power")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.refreshUPS() }
        .refreshable { await store.refreshUPS() }
    }
}

private struct WolUPSCard: View {
    let ups: WolUPS

    var body: some View {
        let charge = min(max((ups.charge_pct ?? 0) / 100, 0), 1)
        let tone: Color = ups.onBattery ? Palette.warn : Palette.ok
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(alignment: .center, spacing: Space.xl) {
                ZStack {
                    Circle().stroke(Palette.surface3, lineWidth: 9)
                    Circle().trim(from: 0, to: charge)
                        .stroke(tone, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: 0) {
                        Text("\(Int((ups.charge_pct ?? 0).rounded()))").font(.system(size: 30, weight: .bold).monospacedDigit())
                            .foregroundStyle(Palette.text)
                        Text("% charge").font(Type_.micro).foregroundStyle(Palette.text3)
                    }
                }
                .frame(width: 118, height: 118)
                VStack(alignment: .leading, spacing: 6) {
                    Text(ups.name).font(Type_.callout).foregroundStyle(Palette.text3)
                    Text(ups.statusWord).font(Type_.title).foregroundStyle(ups.onBattery ? Palette.warn : Palette.text)
                    if let r = ups.runtime_s {
                        Text("\(WolFormat.duration(r) ?? "") of battery").font(Type_.callout).foregroundStyle(Palette.text2)
                    }
                }
            }
            HStack(spacing: Space.l) {
                WolStat(label: "Load", value: ups.load_pct.map { "\(Int($0.rounded()))%" } ?? "—",
                        tone: (ups.load_pct ?? 0) > 80 ? .warn : .neutral)
                WolStat(label: "Draw", value: ups.watts.map { "\(Int($0.rounded())) W" } ?? "—")
                WolStat(label: "Runtime", value: WolFormat.duration(ups.runtime_s) ?? "—")
            }
        }
        .padding(Space.l)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
            .strokeBorder(ups.onBattery ? Palette.warn.opacity(0.5) : Palette.line, lineWidth: 1))
    }
}

// MARK: - History

struct WolHistoryView: View {
    @ObservedObject var store: WolStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.s) {
                if !store.eventsLoaded && store.events.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in LoadingBlock(height: 58) }
                } else if store.events.isEmpty {
                    EmptyNote(text: "Nothing has happened yet.")
                }
                ForEach(groups, id: \.0) { g in
                    SectionLabel(text: g.0).padding(.top, Space.m)
                    VStack(spacing: 0) {
                        ForEach(Array(g.1.enumerated()), id: \.element.id) { n, e in
                            if n > 0 { Divider().overlay(Palette.line).padding(.leading, 34) }
                            row(e)
                        }
                    }
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                }
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadEvents() }
        .refreshable { await store.loadEvents() }
    }

    private var groups: [(String, [WolEvent])] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE, MMM d"
        var out: [(String, [WolEvent])] = []
        for e in store.events {
            let d = e.t?.date ?? Date()
            let key = Calendar.current.isDateInToday(d) ? "Today" : Calendar.current.isDateInYesterday(d) ? "Yesterday" : f.string(from: d)
            if out.last?.0 == key { out[out.count - 1].1.append(e) } else { out.append((key, [e])) }
        }
        return out
    }

    private func row(_ e: WolEvent) -> some View {
        HStack(alignment: .top, spacing: Space.m) {
            Circle().fill(e.ok == false ? Palette.bad : e.ok == true ? Palette.ok : Palette.text3)
                .frame(width: 7, height: 7).padding(.top, 7)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(WolAction.word(e.action)).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    if let h = e.host { Text(store.host(h)?.name ?? h).font(Type_.callout).foregroundStyle(Palette.text2) }
                    Spacer(minLength: 0)
                    // The day is already the section heading.
                    if let t = e.t { Text(WolFormat.clockTime(t.date)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3) }
                }
                if let m = e.msg, !m.isEmpty {
                    Text(m).font(Type_.caption).foregroundStyle(e.ok == false ? Palette.bad : Palette.text3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let s = e.source, s != "app" {
                    Text(sourceWord(s)).font(Type_.micro).foregroundStyle(Palette.text3)
                }
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.m)
    }

    private func sourceWord(_ s: String) -> String {
        switch s {
        case "schedule": return "SCHEDULE"
        case "watcher": return "NOTICED BY SAKUWOL"
        case "widget": return "WIDGET"
        default: return s.uppercased()
        }
    }
}

// MARK: - Activity log

struct WolLogView: View {
    @ObservedObject var store: WolStore
    @State private var side = 0              // 0 server, 1 this phone
    @State private var errorsOnly = false
    @State private var hostFilter: String?
    @State private var copied: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Picker("Source", selection: $side) {
                    Text("Server").tag(0)
                    Text("This phone").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.bottom, Space.m)
                if side == 0 { server } else { phone }
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Activity log")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(errorsOnly)|\(hostFilter ?? "")") { await store.loadLogs(host: hostFilter, errorsOnly: errorsOnly) }
        .refreshable { await store.loadLogs(host: hostFilter, errorsOnly: errorsOnly) }
        .modifier(ToastHost(toaster: store.toaster))
    }

    @ViewBuilder private var server: some View {
        HStack(spacing: Space.s) {
            chip(errorsOnly ? "Errors only" : "All", on: errorsOnly) { errorsOnly.toggle() }
            Menu {
                Button("All machines") { hostFilter = nil }
                ForEach(store.hosts) { h in Button(h.name) { hostFilter = h.id } }
            } label: {
                chipFace(hostFilter.flatMap { store.host($0)?.name } ?? "All machines", on: hostFilter != nil)
            }
            Spacer()
        }
        .padding(.bottom, Space.m)
        if let e = store.logsError, store.logs.isEmpty {
            Banner(tone: .bad, text: e)
        } else if !store.logsLoaded {
            ForEach(0..<8, id: \.self) { _ in LoadingBlock(height: 46).padding(.bottom, 6) }
        } else if store.logs.isEmpty {
            EmptyNote(text: "Nothing logged for this filter.")
        }
        ForEach(store.logs) { l in
            logRow(time: l.t?.date, tone: l.tone, kind: l.src == "phone" ? "phone · " + l.kind : l.kind, text: l.msg,
                   host: l.host.flatMap { store.host($0)?.name ?? $0 }, rid: l.request_id)
            Divider().overlay(Palette.line)
        }
        Text("Full log on the server: wollog").font(Type_.caption).foregroundStyle(Palette.text3).padding(.top, Space.m)
    }

    @ViewBuilder private var phone: some View {
        let t = WolTelemetry.shared
        Text(t.queued == 0 ? "Everything here has reached the server." : "\(t.queued) waiting to upload; they go when SakuWoL answers.")
            .font(Type_.caption).foregroundStyle(Palette.text3)
            .padding(.bottom, Space.m)
        if t.recent.isEmpty { EmptyNote(text: "Nothing yet this session.") }
        ForEach(t.recent) { l in
            logRow(time: l.at, tone: l.tone, kind: l.ev, text: l.text, host: nil, rid: nil)
            Divider().overlay(Palette.line)
        }
    }

    private func chip(_ text: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { chipFace(text, on: on) }.buttonStyle(PressScale(amount: 0.95))
    }

    private func chipFace(_ text: String, on: Bool) -> some View {
        Text(text).font(Type_.caption.weight(.semibold))
            .foregroundStyle(on ? Palette.bg : Palette.text2)
            .padding(.horizontal, 12).frame(height: 30)
            .background(on ? SakuApp.wol.accent : Palette.surface2, in: Capsule())
    }

    private func logRow(time: Date?, tone: Tone, kind: String, text: String, host: String?, rid: String?) -> some View {
        HStack(alignment: .top, spacing: Space.s) {
            Rectangle().fill(tone == .neutral ? Palette.line : tone.color).frame(width: 2).clipShape(Capsule())
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let time { Text(Self.clock(time)).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(Palette.text3) }
                    if !kind.isEmpty { Text(kind.uppercased()).font(Type_.micro).tracking(0.5).foregroundStyle(tone == .neutral ? Palette.text3 : tone.color) }
                    if let host { Text(host).font(Type_.micro).foregroundStyle(Palette.text2) }
                    Spacer(minLength: 0)
                    if let rid {
                        Button {
                            UIPasteboard.general.string = rid
                            store.toaster.show("Request ID copied")
                        } label: {
                            Text(String(rid.prefix(8))).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text3)
                        }
                        .accessibilityLabel("Copy request ID")
                    }
                }
                Text(text).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, Space.s)
    }

    private static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm:ss" : "MMM d HH:mm"
        return f.string(from: d)
    }
}
