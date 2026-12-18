import SwiftUI
import WidgetKit

/// Synthetic SakuWoL server for demo mode (CI screenshots). Every machine, address and name here is invented;
/// real ones only ever come from the server at runtime. Writes are accepted and answered, nothing leaves the phone,
/// and nothing is ever powered.
enum WolDemo {
    static let timerHost = "forge"
    static let wakingHost = "studio"
    static let coreHost = "atlas"

    private static var screen: String { Demo.screen ?? "" }
    private static let t0 = Date()
    private static func ago(_ s: Double) -> WolStamp { WolStamp(t0.addingTimeInterval(-s)) }
    private static func ahead(_ s: Double) -> WolStamp { WolStamp(t0.addingTimeInterval(s)) }
    /// The next time "HH:mm" (Pacific) falls on one of `days` (0 = Monday, like the server).
    private static func nextRun(_ time: String, _ days: [Int]) -> WolStamp? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        for d in 0..<8 {
            guard let day = cal.date(byAdding: .day, value: d, to: t0),
                  let at = cal.date(bySettingHour: p[0], minute: p[1], second: 0, of: day) else { continue }
            let wd = (cal.component(.weekday, from: at) + 5) % 7          // Sunday 1 -> 6, Monday 2 -> 0
            if days.contains(wd), at > t0 { return WolStamp(at) }
        }
        return nil
    }

    // MARK: machines

    private static let allCaps = WolCapabilities(wake: true, shutdown: true, restart: true, hibernate: false, cancel: true)
    private static let pcCaps = WolCapabilities(wake: true, shutdown: true, restart: true, hibernate: true, cancel: true)
    private static let noWake = WolCapabilities(wake: false, shutdown: true, restart: true, hibernate: false, cancel: true)

    static var hosts: [WolHost] {
        let waking = screen == "wol.waking"
        let atlas = WolHost(id: "atlas", name: "Atlas", kind: "server", role: "core", ip: "10.20.0.10",
                            os: "Windows Server, Hyper-V host", state: "on", since: ago(790_000), ping_ms: 0.6, uptime_s: 790_000,
                            boot_time: ago(790_000), capabilities: allCaps, wake_via: "pi-relay",
                            notes: ["Hosts seven virtual machines."],
                            warnings: ["Runs SakuWoL, DNS and every virtual machine. While it is off, only the backup wake path on the Pi can wake it."],
                            protected: true, last_action: WolLastAction(action: "wake", at: ago(790_100), ok: true))
        var vault = WolHost(id: "vault", name: "Vault", kind: "nas", role: "storage", ip: "10.20.0.20", os: "DSM 7",
                            state: "on", since: ago(2_100_000), ping_ms: 1.2, uptime_s: 2_100_000, boot_time: ago(2_100_000),
                            capabilities: allCaps, wake_via: "direct",
                            warnings: ["Media libraries live here. Players show them as unavailable while it is off."])
        // The home screenshot also shows the "answers ping, controls do not" line.
        if screen == "wol" { vault.control = WolControl(ok: false, at: ago(40), error: "DSM API timed out") }
        let archive = WolHost(id: "archive", name: "Archive", kind: "nas", role: "storage", ip: "10.20.0.21",
                              os: "Windows Storage Server", state: "off", since: ago(9_400), capabilities: allCaps, wake_via: "direct",
                              notes: ["Night backups are written here."],
                              last_action: WolLastAction(action: "shutdown", at: ago(9_500), ok: true))
        let forge = WolHost(id: "forge", name: "Forge", kind: "server", role: "compute", ip: "10.20.0.30",
                            os: "Windows, game servers", state: "on", since: ago(86_000), ping_ms: 0.9, uptime_s: 86_000,
                            boot_time: ago(86_000), capabilities: allCaps, wake_via: "direct",
                            notes: ["Game worlds save before it shuts down."],
                            pending: WolPending(action: "shutdown", at: ahead(1394), eta_s: 1394))
        let studio = WolHost(id: "studio", name: "Studio", kind: "desktop", role: "client", ip: "10.30.0.21", os: "Windows 11",
                             state: waking ? "waking" : "off", since: waking ? ago(34) : ago(31_000), capabilities: pcCaps,
                             wake_via: "direct", notes: ["Answers ping about a minute after waking."],
                             pending: waking ? WolPending(action: "wake", at: ago(34), eta_s: 46) : nil,
                             last_action: WolLastAction(action: "shutdown", at: ago(31_100), ok: true))
        let relay = WolHost(id: "relay", name: "Relay", kind: "pi", role: "core", ip: "10.20.0.5", os: "Raspberry Pi OS",
                            state: "on", since: ago(4_000_000), ping_ms: 1.8, uptime_s: 4_000_000, boot_time: ago(4_000_000),
                            capabilities: noWake, wake_via: "none",
                            warnings: ["Only pulling the power cable brings it back. It is the backup wake path, the VPN exit and remote access."],
                            protected: true)
        let notebook = WolHost(id: "notebook", name: "Notebook", kind: "laptop", role: "client", os: "Windows 11",
                               state: "unknown", since: ago(52_000), capabilities: noWake, wake_via: "none",
                               notes: ["On Wi-Fi, so it cannot be woken remotely. Often away from home."])
        return [atlas, vault, archive, forge, studio, relay, notebook]
    }

    static var ups: [WolUPS] {
        [WolUPS(id: "rack", name: "Rack UPS", status: "online", charge_pct: 100, runtime_s: 2_460, load_pct: 38, watts: 214),
         WolUPS(id: "desk", name: "Desk UPS", status: "online", charge_pct: 100, runtime_s: 1_380, load_pct: 21, watts: 96)]
    }

    static var vms: [WolVM] {
        [WolVM(name: "Core-Host", state: "running", uptime_s: 789_000, cpu_pct: 18, mem_mb: 8_192, protected: true,
               note: "SakuWoL runs here."),
         WolVM(name: "Directory", state: "running", uptime_s: 789_000, cpu_pct: 2, mem_mb: 3_072, protected: true,
               note: "Sign-in for the network."),
         WolVM(name: "Certificates", state: "running", uptime_s: 789_000, cpu_pct: 1, mem_mb: 2_048, protected: true),
         WolVM(name: "Monitor", state: "running", uptime_s: 410_000, cpu_pct: 9, mem_mb: 6_144),
         WolVM(name: "Workflows", state: "running", uptime_s: 410_000, cpu_pct: 3, mem_mb: 2_048),
         WolVM(name: "Photos", state: "off"),
         WolVM(name: "Sandbox", state: "saved", note: "Saved 3 days ago.")]
    }

    static var events: [WolEvent] {
        [WolEvent(t: ago(1_500), host: "forge", action: "shutdown", ok: true, msg: "Timer set for 25 min", source: "app"),
         WolEvent(t: ago(9_400), host: "archive", action: "shutdown", ok: true, msg: "Off after 38 s", source: "schedule"),
         WolEvent(t: ago(31_000), host: "studio", action: "shutdown", ok: true, msg: "Off after 12 s", source: "app"),
         WolEvent(t: ago(52_000), host: "notebook", action: "off", ok: nil, msg: "Stopped answering ping", source: "watcher"),
         WolEvent(t: ago(88_000), host: "forge", action: "wake", ok: true, msg: "On after 71 s", source: "app"),
         WolEvent(t: ago(90_000), host: "studio", action: "wake", ok: false, msg: "No ping after 3 min. Check its power and network cable.", source: "app"),
         WolEvent(t: ago(96_000), host: "archive", action: "wake", ok: true, msg: "On after 94 s", source: "schedule")]
    }

    static var schedules: [WolSchedule] {
        [WolSchedule(id: "s1", name: "Desk morning", hosts: ["studio"], action: "wake", time: "07:30", days: [0, 1, 2, 3, 4], enabled: true,
                     next_run: nextRun("07:30", [0, 1, 2, 3, 4])),
         WolSchedule(id: "s2", name: "Night off", hosts: ["forge", "studio"], action: "shutdown", time: "01:00", days: [0, 1, 2, 3, 4, 5, 6],
                      enabled: true, next_run: nextRun("01:00", [0, 1, 2, 3, 4, 5, 6])),
         WolSchedule(id: "s3", name: "Weekend archive", hosts: ["archive"], action: "wake", time: "09:00", days: [5], enabled: false)]
    }

    private struct Log: Encodable {
        let t: Double; let level: String; let kind: String; let msg: String
        var host: String? = nil; var request_id: String? = nil; var ok: Bool? = nil
    }

    private static var logs: [Log] {
        let base = t0.timeIntervalSince1970
        return [
            Log(t: base - 40, level: "info", kind: "watcher", msg: "tick: 7 hosts, 1 transition, sweep 31 ms"),
            Log(t: base - 1_500, level: "info", kind: "timer", msg: "shutdown timer armed, fires in 1500 s", host: "forge", request_id: "7f3c9a12-demo"),
            Log(t: base - 1_501, level: "info", kind: "request", msg: "POST /api/hosts/forge/power 200 (14 ms)", host: "forge", request_id: "7f3c9a12-demo", ok: true),
            Log(t: base - 9_400, level: "info", kind: "state", msg: "archive shutting_down -> off (ping stopped)", host: "archive"),
            Log(t: base - 9_438, level: "info", kind: "command", msg: "ssh archive: Stop-Computer -Force  exit 0  0.8 s", host: "archive", request_id: "c01d2b44-demo", ok: true),
            Log(t: base - 9_440, level: "info", kind: "scheduler", msg: "schedule s9 fired: shutdown [archive]", host: "archive"),
            Log(t: base - 52_000, level: "warn", kind: "state", msg: "notebook on -> unknown (2 missed pings)", host: "notebook"),
            Log(t: base - 90_000, level: "error", kind: "job", msg: "wake studio failed: no ping after 180 s", host: "studio", request_id: "91aa0e57-demo", ok: false),
            Log(t: base - 90_180, level: "info", kind: "command", msg: "wakeonlan x3 (unicast 9, 7; broadcast 9)  exit 0", host: "studio", request_id: "91aa0e57-demo", ok: true),
            Log(t: base - 90_181, level: "info", kind: "telemetry", msg: "phone: action_tap wake studio (reach direct)", host: "studio", request_id: "91aa0e57-demo"),
        ]
    }

    static func plan(_ action: String) -> WolPlan {
        typealias I = WolPlan.Item
        if action == "wake" {
            return WolPlan(action: "wake", hosts: [
                I(id: "archive", include: true, order: 1, reason: "Storage first"),
                I(id: "vault", include: false, order: 2, reason: "Already on"),
                I(id: "atlas", include: false, order: 3, reason: "Already on"),
                I(id: "forge", include: false, order: 4, reason: "Already on"),
                I(id: "studio", include: true, order: 5, reason: "Desktop last"),
                I(id: "relay", include: false, order: 6, reason: "Can't be woken remotely"),
                I(id: "notebook", include: false, order: 7, reason: "On Wi-Fi: can't be woken remotely")])
        }
        return WolPlan(action: "shutdown", hosts: [
            I(id: "studio", include: false, order: 1, reason: "Already off"),
            I(id: "notebook", include: false, order: 2, reason: "Not answering"),
            I(id: "forge", include: true, order: 3, reason: "Game worlds save first"),
            I(id: "archive", include: false, order: 4, reason: "Already off"),
            I(id: "vault", include: true, order: 5, reason: "Storage goes last"),
            I(id: "atlas", include: false, order: 6, reason: "Core: runs SakuWoL, DNS and the virtual machines. Left on unless you include it."),
            I(id: "relay", include: false, order: 7, reason: "Core: the backup wake path. Left on unless you include it.")])
    }

    static var wakeJob: WolJob {
        WolJob(id: "job-demo-wake", kind: "host", action: "wake", hosts: ["studio"], state: "waiting", steps: [
            WolJob.Step(t: ago(34), host: "studio", msg: "Magic packet sent three ways", ok: true),
            WolJob.Step(t: ago(33), host: "studio", msg: "Backup packet sent from the Pi", ok: true),
            WolJob.Step(t: ago(32), host: "studio", msg: "Waiting for Studio to answer ping", ok: nil)],
               started: ago(34))
    }

    // MARK: store state

    @MainActor static func prepare(_ store: WolStore) {
        guard Demo.isOn else { return }
        let relayConfig = WolRelayConfig(urls: ["https://relay.example:9573"], token: "demo", hosts: hosts.map { .init(id: $0.id, name: $0.name) })
        switch screen {
        case "wol.waking":
            store.demoSet(jobs: [wakeJob], tracked: [WolTracked(id: "job-demo-wake", requestId: "demo", label: "Wake Studio",
                                                                hosts: ["studio"], action: "wake", started: t0.addingTimeInterval(-34))])
        case "wol.offline":
            store.demoSet(reach: .noInternet, outbox: [
                WolIntent(id: "d1", kind: "host", target: "studio", hosts: ["studio"], action: "wake", delay_s: nil, confirm: nil,
                          label: "Wake Studio", requestedAt: t0.addingTimeInterval(-40), state: .waiting, attempts: 1,
                          lastError: "No connection")])
        case "wol.outbox":
            store.demoSet(reach: .serverDown("SakuWoL did not answer"), outbox: [
                WolIntent(id: "d2", kind: "host", target: "forge", hosts: ["forge"], action: "shutdown", delay_s: nil, confirm: nil,
                          label: "Shut down Forge", requestedAt: t0.addingTimeInterval(-25), state: .waiting, attempts: 2,
                          lastError: "Can't reach the server"),
                WolIntent(id: "d3", kind: "host", target: "vault", hosts: ["vault"], action: "restart", delay_s: nil, confirm: nil,
                          label: "Restart Vault", requestedAt: t0.addingTimeInterval(-300), state: .expired, attempts: 4,
                          lastError: "Not sent in time")])
        case "wol.relay":
            store.demoSet(reach: .relay, relay: relayConfig)
        default:
            break
        }
    }

    // MARK: server

    private static func json<T: Encodable>(_ v: T) -> Data { (try? JSONEncoder().encode(v)) ?? Data("{}".utf8) }

    static func install() {
        guard Demo.isOn else { return }
        var schedulesNow = schedules
        Demo.register(host: WolStore.host) { method, path, query, body in
            let b = body as? [String: Any] ?? [:]
            switch (method, path) {
            case ("GET", "/api/auth/status"):
                return (200, ["pin_set": screen != "wol.setup", "logged_in": screen != "wol.gate" && screen != "wol.setup"])
            case ("POST", "/api/auth/login"), ("POST", "/api/auth/set-pin"), ("POST", "/api/auth/logout"):
                return (200, ["ok": true])
            case ("GET", "/api/hosts"):
                return (200, json(WolHostsReply(hosts: hosts, updated_at: WolStamp(Date()))))
            case ("GET", "/api/ups"):
                return (200, json(WolUPSReply(ups: ups)))
            case ("GET", "/api/live"):
                return (304, Data())
            case ("GET", "/api/plan"):
                return (200, json(plan(query["action"] ?? "wake")))
            case ("GET", "/api/vms"):
                return (200, json(WolVMsReply(vms: vms)))
            case ("GET", "/api/events"):
                return (200, json(WolEventsReply(events: events)))
            case ("GET", "/api/schedules"):
                return (200, json(WolSchedulesReply(schedules: schedulesNow)))
            case ("POST", "/api/schedules"):
                let id = "s\(schedulesNow.count + 10)"
                var s = WolSchedule.blank()
                s.id = id
                s.name = b["name"] as? String ?? ""
                s.hosts = b["hosts"] as? [String] ?? []
                s.action = b["action"] as? String ?? "wake"
                s.time = b["time"] as? String ?? "07:00"
                s.days = b["days"] as? [Int] ?? []
                s.enabled = b["enabled"] as? Bool ?? true
                schedulesNow.append(s)
                return (200, json(s))
            case ("GET", "/api/logs"):
                struct R: Encodable { let logs: [Log] }
                return (200, json(R(logs: logs)))
            case ("GET", "/api/widget/token"):
                return (200, ["token": "demo-widget-token"])
            case ("GET", "/api/relay/config"):
                return (200, ["urls": ["https://relay.example:9573"], "token": "demo", "hosts": [] as [String]] as [String: Any])
            case ("GET", "/api/jobs"):
                struct R: Encodable { let jobs: [WolJob]; let missing: [String] }
                return (200, json(R(jobs: [wakeJob], missing: [])))
            case ("POST", "/api/telemetry"):
                return (200, ["ok": true])
            case ("POST", "/api/group/power"):
                return (200, json(WolPowerReply(ok: true, job_id: "job-demo-group", dry_run: false, commands: [])))
            default:
                if path.hasPrefix("/api/jobs/") {
                    return (200, json(wakeJob))
                }
                if path.hasSuffix("/power") {
                    return (200, json(WolPowerReply(ok: true, job_id: "job-demo-\(Int(Date().timeIntervalSince1970))", dry_run: false, commands: [])))
                }
                if path.hasPrefix("/api/schedules/") {
                    let id = String(path.split(separator: "/").last ?? "")
                    if method == "DELETE" { schedulesNow.removeAll { $0.id == id } }
                    if method == "PUT", let i = schedulesNow.firstIndex(where: { $0.id == id }) {
                        if let e = b["enabled"] as? Bool { schedulesNow[i].enabled = e }
                        if let n = b["name"] as? String { schedulesNow[i].name = n }
                    }
                    return (200, ["ok": true])
                }
                return (404, ["error": "not in demo"])
            }
        }
    }
}

// MARK: - Widget gallery (demo only; CI screens wol.widgets + wol.widgets.lock)

/// Draws the widget's own faces (Shared/WolWidgetFace.swift) at their real sizes, so CI screenshots show what lands
/// on the Home and Lock Screen. Screen ids `wol.widgets` and `wol.widgets.lock`.
struct WolWidgetGallery: View {
    let goHome: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if Demo.screen == "wol.widgets.lock" {
                        // Second screen: the problem faces and the Lock Screen (below the fold on the first).
                        SectionLabel(text: "Problems")
                        HStack(alignment: .top, spacing: Space.l) {
                            small(offline)
                            small(WolWidgetEntry(date: Date(), hosts: [], ups: nil, fetchedAt: nil, problem: .notLinked))
                        }
                        HStack(alignment: .top, spacing: Space.l) {
                            small(WolWidgetEntry(date: Date(), hosts: [], ups: nil, fetchedAt: nil, problem: .rejected))
                            small(WolWidgetEntry(date: Date(), hosts: [], ups: nil, fetchedAt: nil, problem: .offline("No connection")))
                        }
                        SectionLabel(text: "Lock Screen")
                        HStack(alignment: .center, spacing: Space.l) {
                            lock(.accessoryCircular, .sample())
                            lock(.accessoryRectangular, .sample())
                        }
                        HStack(alignment: .center, spacing: Space.l) {
                            lock(.accessoryCircular, .sample(waking: true))
                            lock(.accessoryRectangular, WolWidgetEntry(date: Date(), hosts: [], ups: nil, fetchedAt: nil, problem: .notLinked))
                        }
                        lock(.accessoryInline, .sample())
                    } else {
                        SectionLabel(text: "Home Screen")
                        HStack(alignment: .top, spacing: Space.l) {
                            small(.sample())
                            small(.sample(waking: true))
                        }
                        medium(.sample())
                        medium(.sample(onBattery: true))
                        HStack(alignment: .top, spacing: Space.l) {
                            small(.sample(onBattery: true))
                            small(offline)
                        }
                    }
                }
                .padding(Space.xl)
            }
            .background(Palette.bg)
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
            .navigationTitle("Widgets")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var offline: WolWidgetEntry {
        let s = WolWidgetEntry.sample()
        return WolWidgetEntry(date: Date(), hosts: s.hosts, ups: s.ups, fetchedAt: Date().addingTimeInterval(-23 * 60), problem: .offline("No connection"))
    }

    private func small(_ e: WolWidgetEntry) -> some View {
        WolWidgetFace(entry: e, family: .systemSmall)
            .padding(16)
            .frame(width: 170, height: 170)
            .background(WolWidgetBackground(entry: e))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    private func medium(_ e: WolWidgetEntry) -> some View {
        WolWidgetFace(entry: e, family: .systemMedium)
            .padding(16)
            .frame(width: 364, height: 170)
            .background(WolWidgetBackground(entry: e))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Palette.line.opacity(0.6), lineWidth: 0.5))
    }

    private func lock(_ family: WidgetFamily, _ e: WolWidgetEntry) -> some View {
        WolWidgetFace(entry: e, family: family)
            .padding(family == .accessoryCircular ? 0 : 8)
            .frame(width: family == .accessoryCircular ? 76 : (family == .accessoryInline ? 260 : 172), height: family == .accessoryInline ? 30 : 76)
            .background {
                if family == .accessoryCircular { Circle().fill(Color.white.opacity(0.14)) }
            }
            .foregroundStyle(.white)
            .padding(6)
            .background(LinearGradient(colors: [Color(hex: 0x2A3550), Color(hex: 0x3B2A44)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
