import CoreImage.CIFilterBuiltins
import SwiftUI

// MARK: - Root

enum TunnelTab: Hashable { case chats, search, devices, settings }

enum TunnelRoute: Hashable {
    case chat(Int, focus: Int?)
    case trash
    case device(Int)
}

struct TunnelRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.tunnel
    @Environment(\.scenePhase) private var phase
    @State private var pairing = false

    var body: some View {
        Group {
            if store.gate == .open {
                TunnelTabs(store: store, goHome: goHome)
                    .overlay {
                        if store.locked {
                            TunnelLockView(store: store).transition(.opacity)
                        }
                    }
                    .background(ActivityWatcher { store.bump() })
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .signIn:
                            PinEntry(appName: "SakuTunnel", creating: false, numeric: false) {
                                await store.signIn(password: $0)
                            }
                            .overlay(alignment: .bottom) {
                                Button("Sign in with a pairing link instead") { pairing = true }
                                    .font(Type_.callout).foregroundStyle(Palette.text2)
                                    .padding(.bottom, Space.xl)
                            }
                        case .unreachable(let msg):
                            UnreachableView(appName: "SakuTunnel", message: msg) { Task { await store.start() } }
                        default: ConnectingView()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
                    .navigationBarTitleDisplayMode(.inline)
                    .sheet(isPresented: $pairing) { PairClaimSheet(store: store) }
                }
            }
        }
        .animation(Motion.standard, value: store.locked)
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        .onChange(of: phase) { _, p in
            switch p {
            case .active:
                if store.gate.needsRetry { Task { await store.start() } }
                else if store.gate == .open { Task { await store.refresh() }; store.startPolling() }
            case .background: store.stopPolling()
            default: break
            }
        }
        .onDisappear { store.leave() }
    }
}

struct TunnelTabs: View {
    @ObservedObject var store: TunnelStore
    let goHome: () -> Void
    @State private var tab: TunnelTab
    @State private var chatsPath: [TunnelRoute]
    @State private var settingsPath: [TunnelRoute]
    @Environment(\.appAccent) private var accent
    @ObservedObject private var link = DeepLink.shared

    init(store: TunnelStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        _tab = State(initialValue: store.uiTab)              // back where you were
        // Drop a chat that went away meanwhile (deleted on another device).
        let live = Set((store.chats ?? []).map(\.id))
        _chatsPath = State(initialValue: store.uiChatsPath.filter { r in
            if case .chat(let id, _) = r, store.chats != nil { return live.contains(id) }
            return true
        })
        _settingsPath = State(initialValue: store.uiSettingsPath)
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $chatsPath) {
                ChatsList(store: store, goHome: goHome) { id in chatsPath = [.chat(id, focus: nil)] }
                    .navigationDestination(for: TunnelRoute.self) { destination($0) }
            }
            .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right") }
            .tag(TunnelTab.chats)

            NavigationStack {
                TunnelSearch(store: store, goHome: goHome, openChat: { id in
                    tab = .chats
                    chatsPath = [.chat(id, focus: nil)]
                }) { chat, item in
                    tab = .chats
                    chatsPath = [.chat(chat, focus: item)]
                }
            }
            .tabItem { Label("Search", systemImage: "magnifyingglass") }
            .tag(TunnelTab.search)

            NavigationStack {
                DevicesView(store: store, goHome: goHome)
                    .navigationDestination(for: TunnelRoute.self) { destination($0) }
            }
            .tabItem { Label("Devices", systemImage: "laptopcomputer.and.iphone") }
            .tag(TunnelTab.devices)

            NavigationStack(path: $settingsPath) {
                TunnelSettings(store: store, goHome: goHome)
                    .navigationDestination(for: TunnelRoute.self) { destination($0) }
            }
            .tabItem { Label("Settings", systemImage: "gearshape") }
            .tag(TunnelTab.settings)
        }
        .tint(accent)
        .onChange(of: tab) { _, t in store.uiTab = t }
        .onChange(of: chatsPath) { _, p in store.uiChatsPath = p }
        .onChange(of: settingsPath) { _, p in store.uiSettingsPath = p }
        .onReceive(link.$pending) { _ in followLink() }
        .onAppear {
            followLink()
            guard Demo.isOn, let s = Demo.screen else { return }
            switch s {
            case "tunnel.chat", "tunnel.actions", "tunnel.select": chatsPath = [.chat(2, focus: nil)]
            case "tunnel.search": tab = .search
            case "tunnel.devices": tab = .devices
            case "tunnel.settings", "tunnel.lock": tab = .settings
            case "tunnel.trash": tab = .settings; settingsPath = [.trash]
            default: break
            }
        }
    }

    /// sakuapps://tunnel/chat/<id> from a notification.
    private func followLink() {
        guard let p = link.take(.tunnel) else { return }
        if p.count >= 2, p[0] == "chat", let id = Int(p[1]) { tab = .chats; chatsPath = [.chat(id, focus: nil)] }
    }

    @ViewBuilder private func destination(_ r: TunnelRoute) -> some View {
        switch r {
        case .chat(let id, let focus): ChatView(store: store, chatId: id, focus: focus)
        case .trash: TrashView(store: store)
        case .device(let id): DeviceDetail(store: store, deviceId: id)
        }
    }
}

// MARK: - Chats list

struct ChatsList: View {
    @ObservedObject var store: TunnelStore
    let goHome: () -> Void
    let open: (Int) -> Void
    @State private var newOpen = false
    @State private var pairOpen = false
    @State private var renaming: TChat?
    @State private var newName = ""
    @State private var share: ShareTarget?
    @State private var working = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if let chats = store.chats {
                    ForEach(chats) { c in
                        NavigationLink(value: TunnelRoute.chat(c.id, focus: nil)) { ChatRow(chat: c) }
                            .buttonStyle(RowPressStyle())
                            .contextMenu { chatMenu(c) }
                        if c.id != chats.last?.id { Divider().overlay(Palette.line).padding(.leading, Space.xl) }
                    }
                } else {
                    ForEach(0..<5, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) { Placeholder(width: 140, height: 16); Placeholder(width: 220) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
                    }
                }
            }
            .padding(.bottom, 90)
        }
        .scrollIndicators(.hidden)
        .refreshable { await store.refresh() }
        .background(Palette.bg)
        .overlay(alignment: .bottomTrailing) {
            Button { newOpen = true } label: {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold))
                    .frame(width: 56, height: 56)
            }
            .buttonStyle(FabStyle())
            .padding(Space.xl)
            .accessibilityLabel("New chat")
        }
        .navigationTitle("SakuTunnel")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { pairOpen = true } label: { Image(systemName: "qrcode") }
                    .accessibilityLabel("Pair a device")
                Button { store.lockNow() } label: { Image(systemName: "lock") }
                    .accessibilityLabel("Lock")
            }
        }
        .sheet(isPresented: $newOpen) {
            NewChatSheet(store: store) { c in open(c.id) }
        }
        .sheet(isPresented: $pairOpen) { PairSheet(store: store) }
        .sheet(item: $share) { ShareSheet(urls: $0.urls).ignoresSafeArea() }
        .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let t = newName.trimmingCharacters(in: .whitespaces)
                if let c = renaming, !t.isEmpty, t != c.title {
                    Task { await store.patchChat(c.id, ["title": String(t.prefix(120))]) }
                }
            }
        }
        .overlay { if working { ProgressView().tint(Palette.text).padding(Space.xl).background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m)) } }
        .onAppear { if Demo.isOn, Demo.screen == "tunnel.pair" { pairOpen = true } }
    }

    /// The chat's own menu, as on the website (right-click a chat): rename, pin, mute, export, delete.
    @ViewBuilder private func chatMenu(_ c: TChat) -> some View {
        Button { newName = c.title; renaming = c } label: { Label("Rename", systemImage: "pencil") }
        Button { Task { await store.patchChat(c.id, ["pinned": !c.pinned]) } } label: {
            Label(c.pinned ? "Unpin chat" : "Pin chat to top", systemImage: c.pinned ? "pin.slash" : "pin")
        }
        Button { Task { await store.patchChat(c.id, ["muted": !c.muted]) } } label: {
            Label(c.muted ? "Unmute notifications" : "Mute notifications", systemImage: c.muted ? "bell" : "bell.slash")
        }
        Button {
            working = true
            Task {
                if let u = await store.export(c) { share = ShareTarget(urls: [u]) }
                working = false
            }
        } label: { Label("Export chat as ZIP", systemImage: "archivebox") }
        if !c.is_inbox {
            Divider()
            Button(role: .destructive) { Task { _ = await store.trashChat(c) } } label: {
                Label("Delete chat", systemImage: "trash")
            }
        }
    }
}

struct ChatRow: View {
    let chat: TChat
    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(chat.title).font(Type_.headline).foregroundStyle(Palette.text).lineLimit(1)
                    if chat.pinned && !chat.is_inbox {
                        Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(Palette.text3)
                    }
                    if chat.muted {
                        Image(systemName: "bell.slash.fill").font(.system(size: 11)).foregroundStyle(Palette.text3)
                    }
                }
                Text(chat.preview).font(Type_.callout).foregroundStyle(Palette.text2).lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: Space.s)
            if chat.last_kind != nil {
                Text(TTime.short(chat.updated_at)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
        }
        .padding(.horizontal, Space.xl).padding(.vertical, Space.l)
        .contentShape(Rectangle())
    }
}

struct FabStyle: ButtonStyle {
    @Environment(\.appAccent) private var accent
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Palette.bg)
            .background(accent, in: Circle())
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

// MARK: - Pair a device

struct PairSheet: View {
    @ObservedObject var store: TunnelStore
    @Environment(\.dismiss) private var dismiss
    @State private var alias = ""
    @State private var url: String?
    @State private var busy = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack {
                    Text("Pair a device").font(Type_.title).foregroundStyle(Palette.text)
                    Spacer()
                    Button("Close") { dismiss() }.buttonStyle(SecondaryButtonStyle(compact: true))
                }
                Text("Sign another computer or phone in to SakuTunnel without typing the password.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("", text: $alias, prompt: Text("Name for the new device (optional)").foregroundColor(Palette.text3))
                    .font(Type_.body).foregroundStyle(Palette.text)
                    .padding(.horizontal, Space.l).frame(height: 50)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                if let url, let img = Self.qr(url) {
                    VStack(spacing: Space.m) {
                        Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
                            .frame(width: 240, height: 240)
                            .padding(Space.l)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                        Text("Scan this with the new device. It works once and expires in 10 minutes.")
                            .font(Type_.callout).foregroundStyle(Palette.text2).multilineTextAlignment(.center)
                        Text(url).font(Type_.caption.monospaced()).foregroundStyle(Palette.text3)
                            .multilineTextAlignment(.center).textSelection(.enabled)
                        Button {
                            UIPasteboard.general.string = url
                            store.toaster.show("Link copied", tone: .ok, seconds: 2)
                        } label: { Label("Copy link", systemImage: "doc.on.doc") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                    .frame(maxWidth: .infinity)
                    .transition(.opacity)
                }
                Button(action: make) {
                    if busy { ProgressView().tint(Palette.bg) } else { Text(url == nil ? "Show pairing code" : "New code") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(busy)
            }
            .padding(Space.xl)
        }
        .background(Palette.bg)
        .presentationDragIndicator(.visible)
        .animation(Motion.standard, value: url)
        .onAppear { if Demo.isOn, Demo.screen == "tunnel.pair", url == nil { make() } }
    }

    private func make() {
        busy = true
        Task { url = await store.pairLink(alias: alias.trimmingCharacters(in: .whitespaces)); busy = false }
    }

    static func qr(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
