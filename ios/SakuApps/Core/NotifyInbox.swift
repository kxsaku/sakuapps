import SwiftUI

// SakuApps notifications: the self-hosted ntfy server (topic "saku-apps") is the one place every Saku app
// sends phone notices. The ntfy app shows them on the lock screen; this inbox keeps the last week in SakuApps.
// The read-only login comes from SakuLaunch (Settings > Phone notifications), so nothing is typed by hand.

struct NMessage: Decodable, Identifiable, Hashable {
    let id: String
    let time: Double
    let event: String
    let title: String?
    let message: String?
    let tags: [String]?
    let priority: Int?
    let click: String?

    var date: Date { Date(timeIntervalSince1970: time) }
    /// The app a notice belongs to: its tag ("clips", "time", ...) or its click link (sakuapps://clips).
    var app: SakuApp? {
        for t in tags ?? [] { if let a = SakuApp(rawValue: t) { return a } }
        if let c = click, let u = URL(string: c), u.scheme == "sakuapps", let h = u.host { return SakuApp(rawValue: h) }
        return nil
    }
}

@MainActor
final class NotifyStore: ObservableObject {
    static let shared = NotifyStore()
    static let tokenKey = "notify.token"
    static let serverKey = "notify.server"
    static let demoServer = "https://ntfy.saku.local:9579"

    @Published var messages: [NMessage]?
    @Published var error: String?
    @Published var lastSeen: Double = UserDefaults.standard.double(forKey: "notify.lastSeen")

    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        if Demo.isOn { c.protocolClasses = [DemoURLProtocol.self] }
        return URLSession(configuration: c)
    }()

    /// The last inbox reply is kept (SnapshotCache) so the sheet opens on the list, then refreshes in place.
    private static let snapshotApp = "ntfy"
    private static let snapshotPath = "saku-apps/inbox"

    init() {
        if isSetUp, let e = SnapshotCache.shared.entry(app: Self.snapshotApp, path: Self.snapshotPath) {
            messages = Self.parse(e.data)
        }
    }

    private static func parse(_ data: Data) -> [NMessage] {
        // ntfy answers one JSON object per line
        let rows = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap {
            try? JSONDecoder().decode(NMessage.self, from: Data($0.utf8))
        }.filter { $0.event == "message" }
        // Several topics are read together; a message id appears once.
        var seen = Set<String>()
        let unique = rows.filter { seen.insert($0.id).inserted }
        return unique.sorted { $0.time > $1.time }
    }

    var isSetUp: Bool { Demo.isOn || Keychain.get(Self.tokenKey) != nil }
    var unread: Int { (messages ?? []).filter { $0.time > lastSeen }.count }

    func configure(server: String, token: String) {
        Keychain.set(server, for: Self.serverKey)
        Keychain.set(token, for: Self.tokenKey)
        Task { await load() }
    }

    func forget() {
        Keychain.set(nil, for: Self.serverKey)
        Keychain.set(nil, for: Self.tokenKey)
        SnapshotCache.shared.clear(app: Self.snapshotApp)
        messages = nil
    }

    func markSeen() {
        let newest = messages?.map(\.time).max() ?? lastSeen
        lastSeen = max(lastSeen, newest)
        UserDefaults.standard.set(lastSeen, forKey: "notify.lastSeen")
    }

    /// Topics the inbox reads. "saku-apps" is required (its errors show); the others are optional extras whose
    /// failures are ignored, so one topic can never empty the whole inbox. saku-texts = SakuTexts (tag "texts").
    static let topics = ["saku-apps", "saku-texts"]

    func load() async {
        let server = Demo.isOn ? Self.demoServer : (Keychain.get(Self.serverKey) ?? "")
        let token = Demo.isOn ? "demo" : (Keychain.get(Self.tokenKey) ?? "")
        guard !server.isEmpty, !token.isEmpty else { return }
        async let main = fetch(server, token, Self.topics[0])
        async let extra = fetch(server, token, Self.topics[1])
        let (m, x) = await (main, extra)
        if m.cancelled { return }
        if m.failed {
            error = "Can't reach the notifications server. Check Wi-Fi or Tailscale."
            return
        }
        guard m.code == 200, var data = m.data else {
            error = m.code == 401 || m.code == 403 ? "The notifications login was refused. Set it up again in SakuLaunch." : "Notifications server answered \(m.code)."
            return
        }
        if x.code == 200, let more = x.data, !more.isEmpty {
            data.append(0x0A)
            data.append(more)
        }
        let rows = Self.parse(data)
        SnapshotCache.shared.store(app: Self.snapshotApp, path: Self.snapshotPath, data: data)
        if rows != messages {
            withAnimation(Motion.standard) { messages = rows; error = nil }
        } else if error != nil {
            error = nil
        }
    }

    private struct TopicReply { var data: Data?; var code = 0; var failed = false; var cancelled = false }

    private func fetch(_ server: String, _ token: String, _ topic: String) async -> TopicReply {
        guard let url = URL(string: server + "/" + topic + "/json?poll=1&since=7d") else { return TopicReply(failed: true) }
        var req = URLRequest(url: url)
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        do {
            let (data, resp) = try await session.data(for: req)
            return TopicReply(data: data, code: (resp as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is CancellationError {
            return TopicReply(cancelled: true)
        } catch let e as URLError where e.code == .cancelled {
            return TopicReply(cancelled: true)
        } catch {
            return TopicReply(failed: true)
        }
    }
}

/// The bell on the home screen.
struct InboxBell: View {
    @ObservedObject var store = NotifyStore.shared
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: store.unread > 0 ? "bell.badge" : "bell")
                .font(.system(size: 16, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(store.unread > 0 ? Palette.bad : Palette.text2, Palette.text2)
                .frame(width: 40, height: 40)
                .background(Palette.surface2, in: Circle())
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(store.unread > 0 ? "Notifications, \(store.unread) new" : "Notifications")
        .task { await store.load() }
    }
}

struct InboxSheet: View {
    @ObservedObject var store = NotifyStore.shared
    let open: (SakuApp) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var filter: SakuApp?

    private var shown: [NMessage] { (store.messages ?? []).filter { filter == nil || $0.app == filter } }
    private var apps: [SakuApp] {
        var seen: [SakuApp] = []
        for m in store.messages ?? [] { if let a = m.app, !seen.contains(a) { seen.append(a) } }
        return seen
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if !store.isSetUp {
                        Card {
                            Text("Not set up yet").font(Type_.headline).foregroundStyle(Palette.text)
                            Text("Open SakuLaunch, then Settings › Phone notifications. It links this inbox and shows the login for the ntfy app, which puts these on your lock screen.")
                                .font(Type_.callout).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                            Button("Open SakuLaunch") { dismiss(); open(.launch) }.buttonStyle(SecondaryButtonStyle())
                        }
                    } else {
                        if let e = store.error { Banner(tone: .bad, text: e) }
                        if apps.count > 1 { filters }
                        if let _ = store.messages {
                            if shown.isEmpty { EmptyNote(text: "No notifications in the last 7 days.") }
                            ForEach(groups, id: \.0) { day, rows in
                                SectionLabel(text: day)
                                VStack(spacing: 0) {
                                    ForEach(rows) { m in row(m) }
                                }
                                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                            }
                        } else if store.error == nil {
                            LoadingBlock(height: 200)
                        }
                    }
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .refreshable { await store.load() }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .task { await store.load() }
        .onDisappear { store.markSeen() }
    }

    private var filters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                chip(nil, "All")
                ForEach(apps) { a in chip(a, a.name) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func chip(_ a: SakuApp?, _ label: String) -> some View {
        let on = filter == a
        return Button { withAnimation(Motion.quick) { filter = a } } label: {
            HStack(spacing: 6) {
                if let a { AppIcon(app: a, size: 18) }
                Text(label).font(Type_.callout.weight(.medium))
            }
            .foregroundStyle(on ? Palette.bg : Palette.text)
            .padding(.horizontal, Space.m).frame(height: 34)
            .background(on ? Palette.text : Palette.surface2, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var groups: [(String, [NMessage])] {
        let cal = Calendar.current
        let f = DateFormatter(); f.dateFormat = "EEEE, MMM d"
        var out: [(String, [NMessage])] = []
        for m in shown {
            let label = cal.isDateInToday(m.date) ? "Today" : (cal.isDateInYesterday(m.date) ? "Yesterday" : f.string(from: m.date))
            if let i = out.firstIndex(where: { $0.0 == label }) { out[i].1.append(m) } else { out.append((label, [m])) }
        }
        return out
    }

    private func row(_ m: NMessage) -> some View {
        Button {
            if let a = m.app, a.isReady {
                if let c = m.click, let u = URL(string: c), u.host == a.rawValue, !DeepLink.parts(u).isEmpty { DeepLink.shared.pending = u }
                dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { open(a) }
            }
        } label: {
            HStack(alignment: .top, spacing: Space.m) {
                if let a = m.app { AppIcon(app: a, size: 34) }
                else {
                    Image(systemName: "bell").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text2)
                        .frame(width: 34, height: 34).background(Palette.surface3, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(m.title ?? m.app?.name ?? "Notice").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: Space.s)
                        Text(Self.time(m.date)).font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    if let body = m.message, !body.isEmpty {
                        Text(body).font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if m.time > store.lastSeen { Circle().fill(Palette.info).frame(width: 7, height: 7).padding(.top, 6) }
            }
            .padding(Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    private static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f.string(from: d)
    }
}

enum NotifyDemo {
    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow.timeIntervalSince1970
        let rows: [[String: Any]] = [
            ["id": "a1", "time": now - 900, "event": "message", "title": "Breaking clip posted", "message": "Markets react to a surprise rate cut", "tags": ["clips"], "priority": 3],
            ["id": "a2", "time": now - 5400, "event": "message", "title": "Timesheet entered", "message": "Thursday: 8 hours on UKG and Deltek", "tags": ["time"], "priority": 3],
            ["id": "a3", "time": now - 9000, "event": "message", "title": "Download finished", "message": "Night Bus Home is in your library", "tags": ["music"], "priority": 3],
            ["id": "a4", "time": now - 90000, "event": "message", "title": "Instagram isn't connected", "message": "Clips are waiting to post there. Reconnect it in SakuClips settings.", "tags": ["clips"], "priority": 4],
            ["id": "a5", "time": now - 100000, "event": "message", "title": "Essay 3 due tomorrow", "message": "WRIT 110 · 11:59 PM", "tags": ["learn"], "priority": 3],
            ["id": "a6", "time": now - 240, "event": "message", "title": "Dana Whitfield", "message": "Also the card reader beeps twice now", "tags": ["texts"], "priority": 4, "click": "sakuapps://texts/thread/3"],
        ]
        let body = rows.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
            .map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
        Demo.register(host: "ntfy.saku.local") { _, _, _, _ in (200, Data(body.utf8)) }
    }
}
