import AuthenticationServices
import SwiftUI

// MARK: - Root

struct LaunchRoot: View {
    let goHome: () -> Void
    @StateObject private var store = LaunchStore()
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Group {
                switch store.gate {
                case .checking: ConnectingView()
                case .needsLink: LinkView(store: store)
                case .unreachable(let msg):
                    UnreachableView(appName: "SakuLaunch", message: msg) { Task { await store.start() } }
                case .open: LaunchHome(store: store)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.start() }
        .onChange(of: phase) { _, p in
            guard p == .active else { return }
            if store.gate.needsRetry { Task { await store.start() } }
            else if store.gate == .open { Task { await store.refresh() } }
        }
    }
}

// MARK: - Link (once per phone)

struct LinkView: View {
    @ObservedObject var store: LaunchStore
    @Environment(\.webAuthenticationSession) private var webAuth
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("SakuLaunch").font(Type_.display).foregroundStyle(Palette.text)
                Text("Link this iPhone once. After that, every session you start needs Face ID on this phone, nothing else.")
                    .font(Type_.body).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                Card {
                    SectionLabel(text: "How it works")
                    step(1, "SakuApps makes a Face ID key that never leaves this phone.")
                    step(2, "A SakuLaunch page opens. Check its code matches the one below, then approve with your SakuLaunch passkey.")
                    step(3, "You're back here, linked.")
                }
                if let fp = store.pendingFingerprint {
                    Card {
                        SectionLabel(text: "Code to match")
                        Text(fp).font(.system(size: 28, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.text)
                    }
                    .transition(.opacity)
                }
                Button(action: link) {
                    if busy { ProgressView().tint(Palette.bg) } else { Text("Link this iPhone") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
            }
            .padding(Space.xl)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .animation(Motion.standard, value: store.pendingFingerprint)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Text("\(n)").font(Type_.callout.weight(.semibold).monospacedDigit()).foregroundStyle(Palette.text3)
            Text(text).font(Type_.callout).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func link() {
        busy = true
        Task {
            defer { busy = false }
            guard let url = await store.beginLink() else { return }
            let callback = try? await webAuth.authenticate(using: url, callbackURLScheme: "sakuapps",
                                                           preferredBrowserSession: .shared)
            await store.finishLink(callback)
        }
    }
}

// MARK: - Home

struct LaunchHome: View {
    @ObservedObject var store: LaunchStore
    @State private var newOpen = false
    @State private var settingsOpen = false
    @State private var confirmKill: TmuxSession?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let a = store.status?.claude_auth, a.state != "ok" {
                    Banner(tone: a.canDispatch ? .warn : .bad, text: a.message ?? "Claude Code is not logged in on docker-host.")
                }
                DispatchCard(store: store)
                if let r = store.lastStarted { StartedCard(result: r, open: open) }
                sessionsCard
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xxl)
            .animation(Motion.standard, value: store.lastStarted)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable { await store.refresh() }
        .navigationTitle("SakuLaunch")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newOpen = true } label: { Label("New session with options", systemImage: "slider.horizontal.3") }
                    Button { settingsOpen = true } label: { Label("Settings", systemImage: "gearshape") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("More")
            }
        }
        .sheet(isPresented: $newOpen) { NewSessionSheet(store: store) }
        .navigationDestination(isPresented: $settingsOpen) { LaunchSettings(store: store) }
        .confirmationDialog(confirmKill.map { "End \($0.name)?" } ?? "",
                            isPresented: Binding(get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } }),
                            titleVisibility: .visible) {
            if let s = confirmKill {
                Button("End session", role: .destructive) { Task { await store.kill(s) } }
            }
        } message: { Text("The Claude session and anything running in it stop immediately.") }
        .onAppear {
            if Demo.screen == "launch.new" { newOpen = true }
            if Demo.screen == "launch.settings" || Demo.screen == "launch.notify" { settingsOpen = true }
        }
    }

    private var sessionsCard: some View {
        Card {
            HStack {
                SectionLabel(text: "Sessions")
                Spacer()
                if let n = store.sessions?.filter(\.is_claude).count {
                    Text("\(n) running Claude").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            if let list = store.sessions {
                if list.isEmpty { EmptyNote(text: "No tmux sessions on docker-host.") }
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Rectangle().fill(Palette.line).frame(height: 1) }
                        SessionRow(session: s,
                                   open: { Task { if let u = await store.url(for: s) { open(u) } } },
                                   copy: { Task { if let u = await store.url(for: s) { copy(u) } } },
                                   kill: { confirmKill = s })
                    }
                }
            } else {
                ForEach(0..<3, id: \.self) { _ in Placeholder(height: 18).padding(.vertical, 10) }
            }
        }
    }

    private func open(_ url: URL) { openURL(url) }
    private func copy(_ url: URL) {
        UIPasteboard.general.url = url
        store.toaster.show("Link copied", tone: .ok)
    }
}

private struct DispatchCard: View {
    @ObservedObject var store: LaunchStore
    @Environment(\.appAccent) private var accent
    @State private var started = Date()

    var body: some View {
        let busy = store.phase != .idle
        let blocked = store.status.map { !$0.claude_auth.canDispatch } ?? true
        Button { Task { await store.dispatch() } } label: {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text(title).font(.system(size: 26, weight: .bold)).foregroundStyle(busy || blocked ? Palette.text : Palette.bg)
                        .contentTransition(.opacity)
                    Spacer()
                    if busy { ProgressView().tint(Palette.text) }
                    else { Image(systemName: "faceid").font(.system(size: 24, weight: .medium))
                            .foregroundStyle(blocked ? Palette.text3 : Palette.bg) }
                }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(subtitle(now: ctx.date)).font(Type_.callout)
                        .foregroundStyle(busy || blocked ? Palette.text2 : Palette.bg.opacity(0.75))
                        .monospacedDigit()
                }
            }
            .padding(Space.xl)
            .frame(maxWidth: .infinity, minHeight: 132, alignment: .leading)
            .background(busy || blocked ? Palette.surface2 : accent,
                        in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous)
                .strokeBorder(busy ? accent : .clear, lineWidth: 1.5))
        }
        .buttonStyle(PressScale(amount: 0.98))
        .disabled(busy || blocked)
        .animation(Motion.standard, value: store.phase)
        .onChange(of: store.phase) { _, p in if p == .starting { started = Date() } }
        .accessibilityLabel("Dispatch a Claude session")
    }

    private var title: String {
        switch store.phase {
        case .idle: return "Dispatch"
        case .verifying: return "Face ID"
        case .starting: return "Starting"
        }
    }
    private func subtitle(now: Date) -> String {
        switch store.phase {
        case .idle:
            guard let s = store.status else { return " " }
            return "\(s.label(s.default_model)) in \(s.default_cwd.replacingOccurrences(of: "/home/saku", with: "~"))"
        case .verifying: return "Confirm on this iPhone"
        case .starting: return "Claude is starting on docker-host… \(Int(now.timeIntervalSince(started))) s"
        }
    }
}

private struct StartedCard: View {
    let result: SpawnResult
    let open: (URL) -> Void
    var body: some View {
        Card {
            HStack {
                SectionLabel(text: "Started")
                Spacer()
                Pill(text: result.url == nil ? "No link yet" : "Ready", tone: result.url == nil ? .warn : .ok)
            }
            Text(result.session ?? "Session").font(Type_.headline.monospaced()).foregroundStyle(Palette.text)
            if let u = result.url.flatMap(URL.init(string:)) {
                Button("Open in Claude") { open(u) }.buttonStyle(PrimaryButtonStyle())
                Button("Copy link") {
                    UIPasteboard.general.url = u
                }
                .buttonStyle(SecondaryButtonStyle())
            } else {
                Text("The session is running but hasn't shown its remote-control link. Open it from Sessions in a moment.")
                    .font(Type_.caption).foregroundStyle(Palette.text2)
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

private struct SessionRow: View {
    let session: TmuxSession
    let open: () -> Void
    let copy: () -> Void
    let kill: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(session.name).font(Type_.callout.weight(.semibold).monospaced()).foregroundStyle(Palette.text)
                    .lineLimit(1)
                HStack(spacing: Space.s) {
                    Text(session.is_claude ? "Claude" : "Shell")
                    Text("·")
                    Text(Ago.text(session.created))
                    if session.attached { Text("·"); Text("attached") }
                    if !session.managed { Text("·"); Text(session.socket) }
                }
                .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer(minLength: Space.s)
            if session.is_claude {
                Button(action: open) {
                    Text("Open").font(Type_.callout.weight(.semibold)).foregroundStyle(accent)
                        .padding(.horizontal, Space.m).frame(height: 34)
                        .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Menu {
                if session.is_claude {
                    Button(action: open) { Label("Open in Claude", systemImage: "arrow.up.right") }
                    Button(action: copy) { Label("Copy link", systemImage: "doc.on.doc") }
                }
                Button(role: .destructive, action: kill) { Label("End session", systemImage: "xmark") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.text2).frame(width: 36, height: 44)
            }
            .accessibilityLabel("Actions for \(session.name)")
        }
        .padding(.vertical, Space.s)
    }
}

// MARK: - New session with options

struct NewSessionSheet: View {
    @ObservedObject var store: LaunchStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent
    @State private var name = ""
    @State private var model = "claude-opus-5-5"
    @State private var cwd = "/home/saku"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("New session").font(Type_.display).foregroundStyle(Palette.text)
                    Card {
                        SectionLabel(text: "Model")
                        ModelGrid(options: store.status?.choices ?? [], selection: $model)
                    }
                    Card {
                        field("Folder", text: $cwd, placeholder: "/home/saku")
                        Divider().overlay(Palette.line)
                        field("Name", text: $name, placeholder: "Automatic")
                    }
                    Button {
                        Task { if await store.create(name: name, model: model, cwd: cwd) { dismiss() } }
                    } label: {
                        if store.phase == .idle { Label("Start with Face ID", systemImage: "faceid") }
                        else { ProgressView().tint(Palette.bg) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(store.phase != .idle || cwd.isEmpty)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .background(Palette.bg)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.foregroundStyle(Palette.text2) } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .onAppear {
            if let s = store.status { model = s.default_model; cwd = s.default_cwd }
        }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack {
            Text(label).font(Type_.callout).foregroundStyle(Palette.text2).frame(width: 64, alignment: .leading)
            TextField("", text: text, prompt: Text(placeholder).foregroundColor(Palette.text3))
                .font(.system(size: 15, design: .monospaced)).foregroundStyle(Palette.text)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        .frame(minHeight: 36)
    }
}

// MARK: - Devices and activity

struct LaunchSettings: View {
    @ObservedObject var store: LaunchStore
    @State private var devices: [DeviceRow]?
    @State private var audit: [AuditRow]?
    @State private var confirmUnlink = false
    @State private var pendingModel: String?
    @State private var savingModel = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Card {
                    SectionLabel(text: "Dispatch model")
                    Text("The model the big Dispatch button starts. New session can still pick any model.")
                        .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                    if let s = store.status {
                        ModelGrid(options: s.choices, selection: Binding(
                            get: { pendingModel ?? s.default_model },
                            set: { m in
                                guard m != s.default_model, !savingModel else { return }
                                pendingModel = m; savingModel = true
                                Task {
                                    _ = await store.setDefaultModel(m)
                                    pendingModel = nil; savingModel = false
                                }
                            }))
                        .opacity(savingModel ? 0.6 : 1)
                    } else { Placeholder(height: 120) }
                }
                NotifyCard(store: store)
                Card {
                    SectionLabel(text: "Linked iPhones")
                    if let devices {
                        if devices.isEmpty { EmptyNote(text: "None.") }
                        ForEach(devices) { d in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(d.label ?? "iPhone").font(Type_.callout).foregroundStyle(Palette.text)
                                    Text("Code \(d.fingerprint) · " + (d.last_used_at.map { "used " + Ago.text(Date(timeIntervalSince1970: $0 / 1000)) } ?? "not used yet"))
                                        .font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                                Spacer()
                                if d.key_id == store.keyId { Pill(text: "This iPhone", tone: .info) }
                            }
                        }
                    } else { Placeholder(height: 36) }
                    Button("Unlink this iPhone") { confirmUnlink = true }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Card {
                    SectionLabel(text: "Recent activity")
                    if let audit {
                        if audit.isEmpty { EmptyNote(text: "Nothing yet.") }
                        ForEach(audit.prefix(25)) { a in
                            HStack(alignment: .firstTextBaseline) {
                                Text(Self.actionName(a.action)).font(Type_.callout).foregroundStyle(Palette.text)
                                Text(a.target ?? "").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                                Spacer()
                                Text(Ago.text(Date(timeIntervalSince1970: a.ts / 1000)))
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                        }
                    } else { Placeholder(height: 80) }
                }
            }
            .padding(Space.l)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Unlink this iPhone?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { Task { await store.unlinkThisPhone() } }
        } message: { Text("You'll need your SakuLaunch passkey to link it again.") }
        .task {
            async let d = store.devices()
            async let a = store.audit()
            devices = await d
            audit = await a
        }
    }

    static func actionName(_ a: String) -> String {
        switch a {
        case "device.link": return "iPhone linked"
        case "device.unlink", "device.remove": return "iPhone unlinked"
        case "device.verify.fail": return "Phone check refused"
        case "passkey.add": return "Passkey added"
        case "passkey.remove": return "Passkey removed"
        default: return a
        }
    }
}


// MARK: - Model picker

/// Every Claude model the server offers, two to a row, grouped visually by family colour.
struct ModelGrid: View {
    let options: [ModelOption]
    @Binding var selection: String
    @Environment(\.appAccent) private var accent

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s)], spacing: Space.s) {
            ForEach(options) { o in
                let on = selection == o.id
                Button { withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { selection = o.id } } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle().fill(Self.tint(o.family)).frame(width: 7, height: 7)
                            Text(o.label).font(Type_.callout.weight(.semibold))
                                .foregroundStyle(on ? Palette.bg : Palette.text)
                            Spacer(minLength: 0)
                            if on {
                                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(Palette.bg).transition(.scale.combined(with: .opacity))
                            }
                        }
                        Text(o.note ?? o.family).font(Type_.caption)
                            .foregroundStyle(on ? Palette.bg.opacity(0.75) : Palette.text3)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, Space.m).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? accent : Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                .buttonStyle(PressScale(amount: 0.97))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    static func tint(_ family: String) -> Color {
        switch family.lowercased() {
        case "opus": return Color(hex: 0xE8A87C)
        case "fable": return Color(hex: 0xC59BF2)
        case "sonnet": return Color(hex: 0x7CB8E8)
        case "haiku": return Color(hex: 0x8ED6A0)
        default: return Palette.text3
        }
    }
}


/// Settings > Phone notifications: links the SakuApps inbox and shows the login for the free ntfy app
/// (which is what puts SakuApps notices on the lock screen).
struct NotifyCard: View {
    @ObservedObject var store: LaunchStore
    @ObservedObject private var inbox = NotifyStore.shared
    @State private var setup: NotifySetup?
    @State private var busy = false
    @State private var reveal = false

    var body: some View {
        Card {
            SectionLabel(text: "Phone notifications")
            if let setup {
                HStack(spacing: Space.s) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.ok)
                    Text("The SakuApps inbox is linked.").font(Type_.callout).foregroundStyle(Palette.text)
                }
                Text("For lock-screen alerts, install the free ntfy app, tap + , turn on \"Use another server\", and enter:")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                field("Topic", setup.topic)
                field("Server", setup.server)
                field("Username", setup.username)
                field("Password", reveal ? setup.password : String(repeating: "•", count: 12), copy: setup.password)
                if !reveal {
                    Button("Show password") { withAnimation(Motion.quick) { reveal = true } }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
                Text("ntfy asks for the login the first time it connects. Your phone must trust SAKU-CA (it already does for the other Saku apps).")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(inbox.isSetUp && !Demo.isOn
                     ? "The SakuApps inbox is linked. Show the login to set up lock-screen alerts in the ntfy app."
                     : "One tap links the SakuApps notification inbox and shows the login for the ntfy app.")
                    .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
                Button(busy ? "Linking..." : (inbox.isSetUp && !Demo.isOn ? "Show the ntfy login" : "Set up notifications")) {
                    busy = true
                    Task {
                        if let s = await store.notifySetup() {
                            inbox.configure(server: s.server, token: s.token)
                            withAnimation(Motion.standard) { setup = s }
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                        }
                        busy = false
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(busy)
            }
        }
        .task { if Demo.isOn, Demo.screen == "launch.notify", setup == nil { setup = await store.notifySetup() } }
    }

    private func field(_ label: String, _ value: String, copy: String? = nil) -> some View {
        HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
                Text(value).font(.system(.callout, design: .monospaced)).foregroundStyle(Palette.text)
                    .lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = copy ?? value
                store.toaster.show("\(label) copied", tone: .ok)
            } label: {
                Image(systemName: "doc.on.doc").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text2)
                    .frame(width: 36, height: 36).background(Palette.surface3, in: Circle())
            }
            .buttonStyle(PressScale())
            .accessibilityLabel("Copy \(label)")
        }
    }
}
