import AuthenticationServices
import SwiftUI

// MARK: - Root

struct LaunchRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.launch
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            Group {
                switch store.gate {
                case .checking: ConnectingView()
                case .needsLink: LinkView(store: store)
                case .locked(let msg): LockedView(store: store, message: msg)
                case .unreachable(let msg):
                    UnreachableView(appName: "SakuLaunch", message: msg) { Task { await store.start() } }
                case .open: LaunchHome(store: store)
                }
            }
            .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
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
    @Environment(\.openURL) private var openURL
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
                if store.status?.needs_enrollment == true {
                    Banner(tone: .warn, text: "SakuLaunch has no passkey yet, and linking is approved with one. Enroll a passkey on the SakuLaunch website first, with the token from ~/.sakulaunch/ENROLL-TOKEN.txt on docker-host.") {
                        Button("Open") { if let u = URL(string: LaunchStore.origin + "/") { openURL(u) } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                Button(action: link) {
                    if busy { ProgressView().tint(Palette.bg) } else { Text("Link this iPhone") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
                if store.status?.has_pin == true {
                    PinUnlockCard(store: store)
                }
            }
            .padding(Space.xl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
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

// MARK: - Locked (Lock button, or Face ID cancelled)

struct LockedView: View {
    @ObservedObject var store: LaunchStore
    let message: String?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("SakuLaunch").font(Type_.display).foregroundStyle(Palette.text)
                Text(error ?? message ?? "Locked").font(Type_.body)
                    .foregroundStyle((error ?? message) == nil ? Palette.text2 : Palette.warn)
                    .fixedSize(horizontal: false, vertical: true)
                if store.linked {
                    Button(action: faceID) {
                        if busy { ProgressView().tint(Palette.bg) } else { Label("Unlock with Face ID", systemImage: "faceid") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                } else {
                    Button("Link this iPhone") { withAnimation(Motion.standard) { store.gate = .needsLink } }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if store.status?.has_pin == true {
                    PinUnlockCard(store: store)
                }
            }
            .padding(Space.xl)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
    }

    private func faceID() {
        busy = true; error = nil
        Task { error = await store.unlockWithFaceID(); busy = false }
    }
}

/// The website's "Unlock with PIN": opens the app to see and kill sessions, never to start one.
struct PinUnlockCard: View {
    @ObservedObject var store: LaunchStore
    var body: some View {
        Card {
            SectionLabel(text: "Or use your PIN")
            Text("A PIN opens SakuLaunch so you can see and kill sessions. It can never start a session.")
                .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            LaunchPinField(placeholder: "PIN", button: "Unlock") { await store.unlockWithPin($0) }
        }
    }
}

/// A PIN box with its button and inline error. `submit` returns an error to show, or nil on success.
struct LaunchPinField: View {
    let placeholder: String
    let button: String
    let submit: (String) async -> String?
    @State private var value = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                SecureField("", text: $value, prompt: Text(placeholder).foregroundColor(Palette.text3))
                    .keyboardType(.numberPad)
                    .font(.system(size: 18, weight: .medium).monospacedDigit())
                    .foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.m)
                    .frame(height: 46)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous)
                        .strokeBorder(focused ? accent : Palette.line, lineWidth: 1))
                    .focused($focused)
                    .submitLabel(.go)
                    .onSubmit(go)
                Button(action: go) {
                    if busy { ProgressView().tint(Palette.text) } else { Text(button) }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .frame(minHeight: 46)
                .disabled(busy || value.isEmpty)
            }
            if let error {
                Text(error).font(Type_.caption).foregroundStyle(Palette.bad).transition(.opacity)
            }
        }
        .animation(Motion.quick, value: error)
    }

    private func go() {
        guard !value.isEmpty, !busy else { return }
        busy = true; error = nil
        Task {
            let e = await submit(value)
            busy = false
            error = e
            if e == nil { value = ""; focused = false }
        }
    }
}

// MARK: - Home

struct LaunchHome: View {
    @ObservedObject var store: LaunchStore
    @State private var newOpen = false
    @State private var settingsOpen = false
    @State private var confirmKill: TmuxSession?
    @State private var opening: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scene

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let a = store.status?.claude_auth, a.shouldWarn { AuthWarning(auth: a).transition(.opacity) }
                if !store.linked {
                    Banner(tone: .info, text: "Unlocked with your PIN. You can see and kill sessions; starting one needs this iPhone linked.") {
                        Button("Link") { withAnimation(Motion.standard) { store.gate = .needsLink } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                DispatchCard(store: store) { r in openStarted(r) }
                if let r = store.lastStarted {
                    StartedCard(result: r, open: open, copy: copy)
                }
                sessionsCard
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xxl)
            .animation(Motion.standard, value: store.lastStarted)
            .animation(Motion.standard, value: store.status?.claude_auth)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg)
        .refreshable { await store.refresh() }
        .navigationTitle("SakuLaunch")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newOpen = true } label: { Label("New session with options", systemImage: "slider.horizontal.3") }
                        .disabled(!store.linked)
                    Button { settingsOpen = true } label: { Label("Settings", systemImage: "gearshape") }
                    Divider()
                    Button { Task { await store.lock() } } label: { Label("Lock", systemImage: "lock") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("More")
            }
        }
        .sheet(isPresented: $newOpen) { NewSessionSheet(store: store) { r in openStarted(r) } }
        .navigationDestination(isPresented: $settingsOpen) { LaunchSettings(store: store) }
        .confirmationDialog(confirmKill.map { "Kill \($0.label)?" } ?? "",
                            isPresented: Binding(get: { confirmKill != nil }, set: { if !$0 { confirmKill = nil } }),
                            titleVisibility: .visible) {
            if let s = confirmKill {
                Button("Kill session", role: .destructive) { Task { await store.kill(s) } }
            }
        } message: { Text("The session stops immediately and whatever it was doing is lost. This cannot be undone.") }
        // The website refreshes the list every 15 s while it is on screen.
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { break }
                await store.pollSessions()
            }
        }
        .onAppear(perform: demoOpen)
    }

    private var countText: String {
        guard let n = store.sessions?.filter(\.is_claude).count else { return " " }
        if n == 0 { return "No sessions running" }
        return n == 1 ? "1 session running" : "\(n) sessions running"
    }

    private var sessionsCard: some View {
        Card {
            HStack {
                SectionLabel(text: "Sessions")
                Spacer()
                HStack(spacing: 6) {
                    if (store.sessions?.contains(where: \.is_claude) ?? false) {
                        Circle().fill(Palette.ok).frame(width: 7, height: 7)
                    }
                    Text(countText).font(Type_.caption).foregroundStyle(Palette.text3).monospacedDigit()
                }
            }
            if let list = store.sessions {
                if list.isEmpty {
                    Text("No sessions running.\nStart one with Dispatch.")
                        .font(Type_.callout).foregroundStyle(Palette.text3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.vertical, Space.l)
                }
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                        VStack(spacing: 0) {
                            if i > 0 { Rectangle().fill(Palette.line).frame(height: 1) }
                            SessionRow(session: s, opening: opening == s.id,
                                       open: { openSession(s) },
                                       copy: { Task { if let u = await store.url(for: s) { copy(u) } } },
                                       kill: { confirmKill = s })
                        }
                        .transition(.asymmetric(insertion: .opacity, removal: .opacity.combined(with: .move(edge: .leading))))
                    }
                }
            } else {
                ForEach(0..<3, id: \.self) { _ in Placeholder(height: 18).padding(.vertical, 10) }
            }
        }
    }

    private func openSession(_ s: TmuxSession) {
        guard opening == nil else { return }
        opening = s.id
        Task {
            if let u = await store.url(for: s) { open(u) }
            opening = nil
        }
    }

    /// Like the website: a started session with a link opens straight away.
    private func openStarted(_ r: SpawnResult?) {
        guard let r, let u = r.url.flatMap({ URL(string: $0) }), !Demo.isOn else { return }
        open(u)
    }

    private func open(_ url: URL) { openURL(url) }
    private func copy(_ url: URL) {
        UIPasteboard.general.url = url
        store.toaster.show("Link copied", tone: .ok)
    }

    private func demoOpen() {
        guard Demo.isOn, let s = Demo.screen else { return }
        switch s {
        case "launch.new": newOpen = true
        case "launch.settings", "launch.notify", "launch.security": settingsOpen = true
        case "launch.kill":
            Task {
                try? await Task.sleep(nanoseconds: 800_000_000)
                confirmKill = store.sessions?.first
            }
        default: break
        }
    }
}

/// The website's login warning: amber while dispatch still works, red when it won't. `code` spans render
/// monospaced, like the website's <code>.
private struct AuthWarning: View {
    let auth: ClaudeAuth
    var body: some View {
        let soft = auth.canDispatch
        let tone: Tone = soft ? .warn : .bad
        HStack(alignment: .center, spacing: Space.m) {
            Rectangle().fill(tone.color).frame(width: 3).clipShape(Capsule())
            VStack(alignment: .leading, spacing: 4) {
                Text(soft ? "Login expiring soon" : "Dispatch will not work")
                    .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text(Self.rich(auth.message ?? "Claude Code is not logged in on docker-host."))
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Space.m)
        .background(tone.color.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .accessibilityElement(children: .combine)
    }
    static func rich(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }
}

private struct DispatchCard: View {
    @ObservedObject var store: LaunchStore
    let started: (SpawnResult?) -> Void
    @Environment(\.appAccent) private var accent
    @State private var startedAt = Date()

    var body: some View {
        let busy = store.phase != .idle
        let blocked = (store.status.map { !$0.claude_auth.canDispatch } ?? true) || !store.linked
        Button { Task { started(await store.dispatch()) } } label: {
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
                        .fixedSize(horizontal: false, vertical: true)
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
        .onChange(of: store.phase) { _, p in if p == .starting { startedAt = Date() } }
        .accessibilityLabel("Dispatch a Claude session")
    }

    private var title: String {
        switch store.phase {
        case .idle: return "Dispatch"
        case .verifying: return "Verify"
        case .starting: return "Starting"
        }
    }
    private func subtitle(now: Date) -> String {
        switch store.phase {
        case .idle:
            if !store.linked { return "Link this iPhone to start sessions" }
            guard let s = store.status else { return " " }
            return "Starts \(s.label(s.default_model)) in \(s.default_cwd.replacingOccurrences(of: "/home/saku", with: "~")) and opens it"
        case .verifying: return "Face ID on this iPhone"
        case .starting: return "About 10 seconds… \(Int(now.timeIntervalSince(startedAt))) s"
        }
    }
}

private struct StartedCard: View {
    let result: SpawnResult
    let open: (URL) -> Void
    let copy: (URL) -> Void
    var body: some View {
        Card {
            HStack {
                SectionLabel(text: "Started")
                Spacer()
                Pill(text: result.url == nil ? "No link yet" : "Ready", tone: result.url == nil ? .warn : .ok)
            }
            Text(result.session ?? "Session").font(Type_.headline.monospaced()).foregroundStyle(Palette.text)
            if let u = result.url.flatMap({ URL(string: $0) }) {
                Button("Open in Claude") { open(u) }.buttonStyle(PrimaryButtonStyle())
                Button("Copy link") { copy(u) }.buttonStyle(SecondaryButtonStyle())
            } else {
                Text("\(result.session ?? "The session") started, but its link is not ready yet. Open it from Sessions below in a moment.")
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

private struct SessionRow: View {
    let session: TmuxSession
    let opening: Bool
    let open: () -> Void
    let copy: () -> Void
    let kill: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: Space.m) {
            Circle().fill(session.is_claude ? Palette.ok : Palette.text3).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.label).font(session.label == session.name ? Type_.callout.weight(.semibold).monospaced() : Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        .lineLimit(1).truncationMode(.middle)
                    if !session.managed {
                        Text("external").font(Type_.micro).foregroundStyle(Palette.text3)
                            .padding(.horizontal, 6).frame(height: 18)
                            .background(Palette.surface3, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .accessibilityLabel("Started outside SakuLaunch")
                    }
                }
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(meta(ctx.date)).font(Type_.caption).foregroundStyle(Palette.text3).monospacedDigit()
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Space.s)
            if session.is_claude {
                Button(action: open) {
                    ZStack {
                        Text("Open").opacity(opening ? 0 : 1)
                        if opening { ProgressView().controlSize(.small).tint(accent) }
                    }
                    .font(Type_.callout.weight(.semibold)).foregroundStyle(accent)
                    .padding(.horizontal, Space.m).frame(height: 34)
                    .background(accent.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(opening)
            }
            Button(action: kill) {
                Text("Kill").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
                    .padding(.horizontal, Space.m).frame(height: 34)
                    .background(Palette.bad.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kill session \(session.label)")
        }
        .padding(.vertical, Space.s)
        .contextMenu {
            if session.is_claude {
                Button(action: open) { Label("Open in Claude", systemImage: "arrow.up.right") }
                Button(action: copy) { Label("Copy link", systemImage: "doc.on.doc") }
            }
            Button {
                UIPasteboard.general.string = session.name
            } label: { Label("Copy name", systemImage: "textformat") }
            Button(role: .destructive, action: kill) { Label("Kill session", systemImage: "xmark") }
        }
    }

    private func meta(_ now: Date) -> String {
        var parts = [session.meta(now: Demo.isOn ? Demo.fixedNow : now)]
        if session.attached { parts.append("attached") }
        if !session.managed { parts.append("socket \(session.socket)") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - New session with options

struct NewSessionSheet: View {
    @ObservedObject var store: LaunchStore
    let started: (SpawnResult?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var model = ""
    @State private var cwd = ""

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
                        field("Working directory", text: $cwd, placeholder: store.status?.default_cwd ?? "/home/saku")
                        Divider().overlay(Palette.line)
                        field("Name (optional)", text: $name, placeholder: "Named automatically if left blank")
                    }
                    Button(action: create) {
                        switch store.phase {
                        case .idle: Label("Create with Face ID", systemImage: "faceid")
                        case .verifying: Text("Waiting for Face ID")
                        case .starting:
                            HStack(spacing: Space.s) { ProgressView().tint(Palette.bg); Text("Starting") }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(store.phase != .idle || model.isEmpty || !store.linked)
                }
                .padding(Space.l)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.bg)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() }.foregroundStyle(Palette.text2) } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Palette.bg)
        .interactiveDismissDisabled(store.phase != .idle)
        .onAppear {
            if let s = store.status, model.isEmpty { model = s.default_model; cwd = s.default_cwd }
        }
    }

    private func create() {
        Task {
            let r = await store.create(name: name, model: model, cwd: cwd)
            guard let r else { return }
            name = ""
            dismiss()
            started(r)
        }
    }

    private func field(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(Type_.caption).foregroundStyle(Palette.text3)
            TextField("", text: text, prompt: Text(placeholder).foregroundColor(Palette.text3))
                .font(.system(size: 15, design: .monospaced)).foregroundStyle(Palette.text)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .frame(minHeight: 30)
        }
    }
}

// MARK: - Settings: dispatch model, notifications, PIN, passkeys, linked iPhones, activity

struct LaunchSettings: View {
    @ObservedObject var store: LaunchStore
    @State private var devices: [DeviceRow]?
    @State private var audit: [AuditRow]?
    @State private var passkeys: [Passkey]?
    @State private var confirmUnlink = false
    @State private var removeDevice: DeviceRow?
    @State private var removePasskey: Passkey?
    @State private var pendingModel: String?
    @State private var savingModel = false
    @Environment(\.openURL) private var openURL

    init(store: LaunchStore) {
        self.store = store
        // Seen before in this run: show the lists at once, the reload below replaces them in place.
        _devices = State(initialValue: ScreenMemo.get("launch.settings.devices"))
        _audit = State(initialValue: ScreenMemo.get("launch.settings.audit"))
        _passkeys = State(initialValue: ScreenMemo.get("launch.settings.passkeys"))
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    modelCard
                    NotifyCard(store: store)
                    WidgetCard(store: store)
                    pinCard.id("security")
                    passkeysCard
                    devicesCard
                    activityCard
                }
                .padding(Space.l)
            }
            .onAppear {
                guard Demo.isOn, Demo.screen == "launch.security" else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                    withAnimation(Motion.standard) { proxy.scrollTo("security", anchor: .top) }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Unlink this iPhone?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { Task { await store.unlinkThisPhone() } }
        } message: { Text("You'll need your SakuLaunch passkey to link it again.") }
        .confirmationDialog(removeDevice.map { "Remove \($0.label ?? "this iPhone")?" } ?? "",
                            isPresented: Binding(get: { removeDevice != nil }, set: { if !$0 { removeDevice = nil } }),
                            titleVisibility: .visible) {
            if let d = removeDevice {
                Button("Remove", role: .destructive) {
                    Task { if await store.removeDevice(d) { devices = await store.devices() } }
                }
            }
        } message: { Text("That iPhone will no longer be able to unlock or start sessions until it is linked again.") }
        .confirmationDialog(removePasskey.map { "Remove the passkey \"\($0.label)\"?" } ?? "",
                            isPresented: Binding(get: { removePasskey != nil }, set: { if !$0 { removePasskey = nil } }),
                            titleVisibility: .visible) {
            if let p = removePasskey {
                Button("Remove", role: .destructive) {
                    Task { if await store.removePasskey(p) { passkeys = await store.passkeys() } }
                }
            }
        } message: {
            Text((passkeys?.count ?? 0) <= 1
                 ? "This is your only passkey. Without one you cannot link an iPhone or start sessions on the website until you enroll again."
                 : "That device will no longer be able to unlock or start sessions.")
        }
        .task { await reload() }
        .refreshable { await reload() }
    }

    private func reload() async {
        async let d = store.devices()
        async let a = store.audit()
        async let p = store.passkeys()
        devices = await d
        audit = await a
        passkeys = await p
        if devices?.isEmpty == false { ScreenMemo.set("launch.settings.devices", devices) }   // [] can mean "failed"
        if audit?.isEmpty == false { ScreenMemo.set("launch.settings.audit", audit) }
        if passkeys != nil { ScreenMemo.set("launch.settings.passkeys", passkeys) }
    }

    private var modelCard: some View {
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
                Text("Folder: \(s.default_cwd)").font(Type_.caption.monospaced()).foregroundStyle(Palette.text3)
            } else { Placeholder(height: 120) }
        }
    }

    private var pinCard: some View {
        Card {
            HStack {
                SectionLabel(text: "PIN")
                Spacer()
                Text(store.status?.has_pin == true ? "Set" : "Not set").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Text("Unlocks the app when Face ID is unavailable. A PIN can never start a session.")
                .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            LaunchPinField(placeholder: "New PIN", button: "Save PIN") { await store.setPin($0) }
        }
    }

    private var passkeysCard: some View {
        Card {
            HStack {
                SectionLabel(text: "Passkeys")
                Spacer()
                if let passkeys {
                    Text(passkeys.isEmpty ? "None set up" : "\(passkeys.count) set up")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            Text("Face ID or Touch ID passkeys for the SakuLaunch website. One approves linking an iPhone like this one. New passkeys are added on the website in Safari.")
                .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            if let passkeys {
                ForEach(Array(passkeys.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Divider().overlay(Palette.line) }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.label).font(Type_.callout).foregroundStyle(Palette.text)
                            Text("Added \(WhenText.text(p.created_at)), " + (p.last_used_at.map { "last used " + WhenText.text($0) } ?? "never used"))
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                        Spacer()
                        Button { removePasskey = p } label: { Text("Remove").foregroundStyle(Palette.bad) }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            } else { Placeholder(height: 36) }
            Button {
                if let u = URL(string: LaunchStore.origin + "/") { openURL(u) }
            } label: { Label(passkeys?.isEmpty == false ? "Add another on the website" : "Add one on the website", systemImage: "safari") }
            .buttonStyle(SecondaryButtonStyle())
        }
    }

    private var devicesCard: some View {
        Card {
            SectionLabel(text: "Linked iPhones")
            if let devices {
                if devices.isEmpty { EmptyNote(text: "None.") }
                ForEach(Array(devices.enumerated()), id: \.element.id) { i, d in
                    if i > 0 { Divider().overlay(Palette.line) }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.label ?? "iPhone").font(Type_.callout).foregroundStyle(Palette.text)
                            Text("Code \(d.fingerprint) · added \(WhenText.text(d.created_at)) · " + (d.last_used_at.map { "used " + Ago.text(Date(timeIntervalSince1970: $0 / 1000)) } ?? "not used yet"))
                                .font(Type_.caption).foregroundStyle(Palette.text3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        if d.key_id == store.keyId {
                            Pill(text: "This iPhone", tone: .info)
                        } else {
                            Button { removeDevice = d } label: { Text("Remove").foregroundStyle(Palette.bad) }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    }
                }
            } else { Placeholder(height: 36) }
            if store.linked {
                Button("Unlink this iPhone") { confirmUnlink = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private var activityCard: some View {
        Card {
            SectionLabel(text: "Recent activity")
            if let audit {
                if audit.isEmpty { EmptyNote(text: "Nothing yet.") }
                ForEach(Array(audit.enumerated()), id: \.offset) { _, a in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Self.actionName(a.action)).font(Type_.callout)
                                .foregroundStyle(Self.isProblem(a.action) ? Palette.bad : Palette.text)
                            if let t = a.target, !t.isEmpty {
                                Text(Self.rich(t)).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                            }
                        }
                        Spacer()
                        Text(Ago.text(Date(timeIntervalSince1970: a.ts / 1000)))
                            .font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                }
            } else { Placeholder(height: 80) }
        }
    }

    static func actionName(_ a: String) -> String {
        switch a {
        case "device.link": return "iPhone linked"
        case "device.unlink", "device.remove": return "iPhone unlinked"
        case "device.verify.fail": return "Phone check refused"
        case "passkey.add": return "Passkey added"
        case "passkey.remove": return "Passkey removed"
        case "unlock.pin.fail": return "Wrong PIN tried"
        case "settings.model": return "Dispatch model changed"
        case "notify.setup": return "Notifications set up"
        case "widget.token": return "Home Screen widget linked"
        default: return a
        }
    }
    static func isProblem(_ a: String) -> Bool {
        a == "device.verify.fail" || a == "unlock.pin.fail" || a == "Dispatch failed"
    }
    static func rich(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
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


/// Settings > Home Screen widget: whether the SakuLaunch widget is linked, and how to add it.
/// The widget only ever holds the read-only widget token (counts, names, login state; it can't start or stop
/// anything). When this install has no shared App Group the token is copied and pasted into Edit Widget instead.
struct WidgetCard: View {
    @ObservedObject var store: LaunchStore
    @State private var busy = false

    var body: some View {
        Card {
            HStack {
                SectionLabel(text: "Home Screen widget")
                Spacer()
                switch store.widget {
                case .linked: Pill(text: "Linked", tone: .ok)
                case .needsPaste: Pill(text: "Needs token", tone: .warn)
                case .notLinked: Pill(text: "Not linked")
                }
            }
            Text(summary)
                .font(Type_.caption).foregroundStyle(Palette.text3).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text("\(i + 1)").font(Type_.caption.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Palette.text2).frame(width: 14, alignment: .leading)
                        Text(step).font(Type_.caption).foregroundStyle(Palette.text2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack(spacing: Space.s) {
                if store.widget == .needsPaste {
                    Button("Copy widget token") { store.copyWidgetToken() }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if store.linked {
                    Button(busy ? "Linking..." : (store.widget == .notLinked ? "Link widget" : "Link again")) {
                        busy = true
                        Task { await store.linkWidget(force: true); busy = false }
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(busy)
                }
            }
        }
        .onAppear { store.refreshWidgetState() }
    }

    private var summary: String {
        switch store.widget {
        case .linked:
            return "Shows running Claude sessions, the login state and the last start. It uses a read-only token: it can never start, stop or open a session."
        case .needsPaste:
            return "This install has no shared storage for the widget (it depends on how SakuApps was signed), so the widget needs its token pasted once."
        case .notLinked:
            return store.linked
                ? "Links by itself after a Face ID unlock. Tap Link widget if it hasn't."
                : "Link this iPhone first: the widget links after a Face ID unlock, never with the PIN."
        }
    }

    private var steps: [String] {
        var out = ["On the Home Screen, touch and hold, tap Edit, then Add Widget.",
                   "Search SakuApps and pick a size: small, medium, or a Lock Screen one."]
        if store.widget == .needsPaste {
            out.append("Touch and hold the widget, tap Edit Widget, and paste the token into Widget token.")
        }
        out.append("Tap the widget to open SakuLaunch. It refreshes about every 15 minutes and whenever SakuLaunch is open.")
        return out
    }
}
