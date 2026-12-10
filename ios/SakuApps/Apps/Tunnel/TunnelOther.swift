import SwiftUI

// MARK: - Search

/// The Search tab as last shown, kept in memory by the long-lived TunnelStore (never on disk).
struct TunnelSearchMemo {
    var query = ""
    var kind: String?
    var pinned = false
    var tag: String?
    var chat: Int?
    var device: Int?
    var since: Date?
    var tags: [TTag] = []
    var results: [TItem]?
}

struct TunnelSearch: View {
    @ObservedObject var store: TunnelStore
    let goHome: () -> Void
    var openChat: ((Int) -> Void)? = nil
    let openItem: (_ chat: Int, _ item: Int) -> Void
    @State private var query = ""
    @State private var kind: String?
    @State private var pinned = false
    @State private var tag: String?
    @State private var chat: Int?
    @State private var device: Int?
    @State private var since: Date?
    @State private var sinceOpen = false
    @State private var tags: [TTag] = []
    @State private var results: [TItem]?
    @State private var error: String?

    init(store: TunnelStore, goHome: @escaping () -> Void, openChat: ((Int) -> Void)? = nil,
         openItem: @escaping (_ chat: Int, _ item: Int) -> Void) {
        self.store = store
        self.goHome = goHome
        self.openChat = openChat
        self.openItem = openItem
        if let m = store.searchMemo {                        // as it was: same filters, same results
            _query = State(initialValue: m.query)
            _kind = State(initialValue: m.kind)
            _pinned = State(initialValue: m.pinned)
            _tag = State(initialValue: m.tag)
            _chat = State(initialValue: m.chat)
            _device = State(initialValue: m.device)
            _since = State(initialValue: m.since)
            _tags = State(initialValue: m.tags)
            _results = State(initialValue: m.results)
        }
    }

    private func remember() {
        store.searchMemo = TunnelSearchMemo(query: query, kind: kind, pinned: pinned, tag: tag, chat: chat,
                                            device: device, since: since, tags: tags, results: results)
    }

    private struct KindChoice: Hashable { let value: String?; let label: String }
    private static let kinds: [KindChoice] = [.init(value: nil, label: "All"), .init(value: "text", label: "Text"),
                                              .init(value: "image", label: "Photos"), .init(value: "video", label: "Videos"),
                                              .init(value: "audio", label: "Audio"), .init(value: "file", label: "Files"),
                                              .init(value: "link", label: "Links")]
    private var filtered: Bool { !query.isEmpty || kind != nil || pinned || tag != nil || chat != nil || device != nil || since != nil }
    /// Chats whose name matches (the website's command palette lists them alongside the hits).
    private var chatHits: [TChat] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, openChat != nil else { return [] }
        return (store.chats ?? []).filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                filters.padding(.bottom, Space.s)
                if let error { Banner(tone: .bad, text: error).padding(.horizontal, Space.l) }
                if !chatHits.isEmpty {
                    SectionLabel(text: "Chats").padding(.horizontal, Space.l).padding(.top, Space.s)
                    ForEach(chatHits) { c in
                        Button { openChat?(c.id) } label: {
                            HStack(spacing: Space.m) {
                                Image(systemName: "bubble.left").font(.system(size: 17)).foregroundStyle(Palette.text2)
                                    .frame(width: 44, height: 44)
                                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                    Text("\(c.item_count) items").font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                    }
                    SectionLabel(text: "Messages and files").padding(.horizontal, Space.l).padding(.top, Space.s)
                }
                if let results {
                    if results.isEmpty {
                        EmptyNote(text: filtered ? "Nothing matches. Try fewer filters." : "Nothing stored yet.")
                            .padding(Space.xl)
                    }
                    ForEach(results) { it in
                        Button { openItem(it.chat_id, it.id) } label: { SearchRow(store: store, item: it, showSnippet: !query.isEmpty) }
                            .buttonStyle(RowPressStyle())
                    }
                } else {
                    LoadingBlock().padding(Space.l)
                }
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Messages and files")
        .navigationTitle("Search")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task(id: "\(query)|\(kind ?? "")|\(pinned)|\(tag ?? "")|\(chat ?? 0)|\(device ?? 0)|\(since?.timeIntervalSince1970 ?? 0)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            do {
                let r = try await store.search(query, kind: kind, pinned: pinned, tag: tag, chat: chat,
                                               device: device, since: since)
                withAnimation(Motion.quick) { results = r; error = nil }
                remember()
            } catch is CancellationError {
            } catch let e { error = e.localizedDescription }
        }
        .task { tags = await store.tags(); remember() }
        .sheet(isPresented: $sinceOpen) { sinceSheet }
    }

    private var sinceSheet: some View {
        NavigationStack {
            DatePicker("Since", selection: Binding(get: { since ?? Calendar.current.startOfDay(for: TTime.now) },
                                                   set: { since = Calendar.current.startOfDay(for: $0) }),
                       in: ...TTime.now, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .tint(Palette.info)
                .padding(Space.l)
                .background(Palette.bg)
                .navigationTitle("Since")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Any time") { since = nil; sinceOpen = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            if since == nil { since = Calendar.current.startOfDay(for: TTime.now) }
                            sinceOpen = false
                        }
                    }
                }
        }
        .presentationDetents([.medium, .large])
    }

    private static func sinceLabel(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MMM d, yyyy"
        return "Since " + f.string(from: d)
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Self.kinds, id: \.self) { k in
                        Chip(text: k.label, on: kind == k.value) { kind = k.value }
                    }
                    Chip(text: "Pinned", on: pinned) { pinned.toggle() }
                    Menu {
                        Button("Every chat") { chat = nil }
                        ForEach(store.chats ?? []) { c in Button(c.title) { chat = c.id } }
                    } label: {
                        ChipLabel(text: chat.flatMap { id in store.chats?.first { $0.id == id }?.title } ?? "Every chat",
                                  on: chat != nil, menu: true)
                    }
                    Menu {
                        Button("Any device") { device = nil }
                        ForEach(store.devices) { d in Button(d.name) { device = d.id } }
                    } label: {
                        ChipLabel(text: device.flatMap { id in store.devices.first { $0.id == id }?.name } ?? "Any device",
                                  on: device != nil, menu: true)
                    }
                    Button { sinceOpen = true } label: {
                        ChipLabel(text: since.map { Self.sinceLabel($0) } ?? "Since", on: since != nil, menu: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, Space.l)
            }
            .scrollIndicators(.hidden)
            if !tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(tags, id: \.tag) { t in
                            Chip(text: "#\(t.tag) \(t.count)", on: tag == t.tag) { tag = tag == t.tag ? nil : t.tag }
                        }
                    }
                    .padding(.horizontal, Space.l)
                }
                .scrollIndicators(.hidden)
            }
        }
        .padding(.top, Space.s)
    }
}

struct Chip: View {
    let text: String
    let on: Bool
    let tap: () -> Void
    var body: some View {
        Button { withAnimation(Motion.quick) { tap() } } label: { ChipLabel(text: text, on: on) }.buttonStyle(.plain)
    }
}

struct ChipLabel: View {
    let text: String
    let on: Bool
    var menu = false
    @Environment(\.appAccent) private var accent
    var body: some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            if menu { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
        }
        .font(Type_.callout.weight(.medium))
        .foregroundStyle(on ? Palette.bg : Palette.text2)
        .padding(.horizontal, 12).frame(height: 34)
        .background(on ? accent : Palette.surface2, in: Capsule())
    }
}

struct SearchRow: View {
    @ObservedObject var store: TunnelStore
    let item: TItem
    var showSnippet = true
    var body: some View {
        HStack(alignment: .top, spacing: Space.m) {
            Group {
                if item.hasPreview { MediaThumb(store: store, item: item, square: true).frame(width: 44, height: 44) }
                else {
                    Image(systemName: Self.symbol(item.kind)).font(.system(size: 17)).foregroundStyle(Palette.text2)
                        .frame(width: 44, height: 44).background(Palette.surface2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title.replacingOccurrences(of: "\n", with: " ")).font(Type_.callout.weight(.medium))
                    .foregroundStyle(Palette.text).lineLimit(1)
                if showSnippet, let s = item.snippet { Text(Self.highlight(s)).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(2) }
                Text(meta).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .contentShape(Rectangle())
    }
    private var meta: String {
        var parts: [String] = []
        if let c = store.chats?.first(where: { $0.id == item.chat_id }) { parts.append(c.title) }
        parts.append(TTime.short(item.created_at))
        if item.size > 0 { parts.append(Bytes.text(item.size)) }
        return parts.joined(separator: " · ")
    }
    static func symbol(_ k: ItemKind) -> String {
        switch k {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .image: return "photo"
        case .video: return "film"
        case .audio: return "waveform"
        case .file: return "doc"
        }
    }
    /// The server marks hits with \u{1} ... \u{2}.
    static func highlight(_ s: String) -> AttributedString {
        var out = AttributedString()
        var on = false
        var buf = ""
        func flush() {
            var a = AttributedString(buf)
            if on { a.foregroundColor = Palette.text; a.font = Type_.caption.weight(.bold) }
            out += a; buf = ""
        }
        for ch in s {
            if ch == "\u{1}" { flush(); on = true } else if ch == "\u{2}" { flush(); on = false } else { buf.append(ch) }
        }
        flush()
        return out
    }
}

// MARK: - Devices

struct DevicesView: View {
    @ObservedObject var store: TunnelStore
    let goHome: () -> Void
    @State private var renaming: TDevice?
    @State private var alias = ""

    var body: some View {
        ScrollView {
            VStack(spacing: Space.m) {
                ForEach(store.devices) { d in
                    NavigationLink(value: TunnelRoute.device(d.id)) {
                        Card {
                            HStack(spacing: Space.m) {
                                Image(systemName: Self.symbol(d.dtype)).font(.system(size: 20)).foregroundStyle(Palette.text2)
                                    .frame(width: 36)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(d.name).font(Type_.headline).foregroundStyle(Palette.text)
                                        if d.id == store.me { Pill(text: "This iPhone", tone: .info) }
                                    }
                                    Text(Self.subline(d))
                                        .font(Type_.caption).foregroundStyle(Palette.text3)
                                    Text("\(d.uploads ?? 0) sent · \(d.downloads ?? 0) received")
                                        .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button { alias = d.alias ?? ""; renaming = d } label: { Label("Rename", systemImage: "pencil") }
                    }
                }
                if store.devices.isEmpty { LoadingBlock() }
            }
            .padding(Space.l)
        }
        .refreshable { await store.loadDevices() }
        .background(Palette.bg)
        .navigationTitle("Devices")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task {
            while !Task.isCancelled {
                await store.loadDevices()
                try? await Task.sleep(nanoseconds: 15_000_000_000)
            }
        }
        .alert("Rename device", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $alias)
            Button("Cancel", role: .cancel) {}
            Button("Save") { if let d = renaming { Task { await store.renameDevice(d.id, alias.trimmingCharacters(in: .whitespaces)) } } }
        }
    }

    /// "Windows · last seen 4:02 PM": the type is only repeated when the device has its own name.
    static func subline(_ d: TDevice) -> String {
        var prefix = ""
        if let a = d.alias, !a.isEmpty, a != d.dtype { prefix = d.dtype + " · " }
        let seen: String
        if let t = d.last_seen { seen = TTime.stamp(t) } else { seen = "never" }
        return prefix + "last seen " + seen
    }

    static func symbol(_ t: String) -> String {
        switch t {
        case "iPhone": return "iphone"
        case "iPad": return "ipad"
        case "Android": return "candybarphone"
        case "Mac": return "laptopcomputer"
        case "Windows", "Linux": return "desktopcomputer"
        default: return "questionmark.square"
        }
    }
}

struct DeviceDetail: View {
    @ObservedObject var store: TunnelStore
    let deviceId: Int
    @State private var events: [TEvent]?
    @State private var renaming = false
    @State private var alias = ""

    init(store: TunnelStore, deviceId: Int) {
        self.store = store
        self.deviceId = deviceId
        _events = State(initialValue: ScreenMemo.get("tunnel.device.\(deviceId)"))   // memory only
    }

    private var device: TDevice? { store.devices.first { $0.id == deviceId } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let d = device {
                    Card {
                        SectionLabel(text: "Device")
                        row("Type", d.dtype)
                        if let ip = d.last_ip { row("Last address", ip) }
                        if let m = d.mac, !m.isEmpty { row("MAC", m) }
                        if let t = d.tailscale_node { row("Tailscale", t) }
                        row("Last seen", d.last_seen.map { TTime.stamp($0) } ?? "never")
                    }
                }
                if let events {
                    let sent = events.filter { ["upload", "send_text"].contains($0.action) }
                    let got = events.filter { ["download", "copy", "view"].contains($0.action) }
                    section("Sent from this device (\(sent.count))", sent)
                    section("Opened, saved or copied here (\(got.count))", got)
                    if events.isEmpty { EmptyNote(text: "No activity yet.").padding(.horizontal, Space.s) }
                } else { LoadingBlock() }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle(device?.name ?? "Device")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Rename") { alias = device?.alias ?? ""; renaming = true }
            }
        }
        .alert("Rename device", isPresented: $renaming) {
            TextField("Name", text: $alias)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await store.renameDevice(deviceId, alias.trimmingCharacters(in: .whitespaces)) } }
        }
        .task {
            if let e = try? await store.activity(deviceId) { events = e; ScreenMemo.set("tunnel.device.\(deviceId)", e) }
            else if events == nil { events = [] }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(Type_.callout).foregroundStyle(Palette.text2)
            Spacer()
            Text(v).font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text)
        }
    }

    private func section(_ title: String, _ list: [TEvent]) -> some View {
        Card {
            SectionLabel(text: title)
            if list.isEmpty { EmptyNote(text: "No activity yet.") }
            ForEach(list.prefix(100)) { e in
                HStack(alignment: .firstTextBaseline) {
                    Text(Self.verb(e.action) + (e.filename.map { ": \($0)" } ?? e.detail.map { ": \($0)" } ?? ""))
                        .font(Type_.callout).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    Text(TTime.stamp(e.created_at)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
            }
        }
    }

    static func verb(_ a: String) -> String {
        switch a {
        case "upload": return "Uploaded"
        case "send_text": return "Sent text"
        case "download": return "Downloaded"
        case "copy": return "Copied"
        case "view": return "Viewed"
        case "delete": return "Deleted"
        case "restore": return "Restored"
        default: return a
        }
    }
}

// MARK: - Settings

struct TunnelSettings: View {
    @ObservedObject var store: TunnelStore
    let goHome: () -> Void
    @State private var current = ""
    @State private var newPassword = ""
    @State private var pwMessage: (String, Tone)?
    @State private var confirmSignOut = false
    @State private var lockMin = ""
    @State private var pin = ""
    @State private var passkeys: [TPasskey]?
    @State private var removing: TPasskey?
    @State private var share: ShareTarget?
    @State private var exporting = false
    @FocusState private var lockFocused: Bool

    init(store: TunnelStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        _passkeys = State(initialValue: ScreenMemo.get("tunnel.passkeys"))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                storage
                security
                behaviour
                features
                data
                Button("Sign out of SakuTunnel on this iPhone") { confirmSignOut = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Palette.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { store.lockNow() } label: { Image(systemName: "lock") }.accessibilityLabel("Lock now")
            }
        }
        .task {
            await store.loadSettings()
            await loadPasskeys()
        }
        .refreshable { await store.loadSettings(); await loadPasskeys() }
        .onChange(of: lockFocused) { _, f in if !f { saveLock() } }
        .sheet(item: $share) { ShareSheet(urls: $0.urls).ignoresSafeArea() }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await store.signOut() } }
        } message: { Text("You'll need the SakuTunnel password to sign in again.") }
        .alert(removing.map { "Remove the passkey \u{201C}\($0.label)\u{201D}?" } ?? "",
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) {
                guard let p = removing else { return }
                Task { if await store.removePasskey(p) { await loadPasskeys() } }
            }
        } message: { Text("You can still unlock with your password or PIN.") }
    }

    // MARK: storage

    @ViewBuilder private var storage: some View {
        Card {
            SectionLabel(text: "Storage")
            if let s = store.settings {
                let st = s.storage
                let blobs = Double(st?.blobs ?? 0), prev = Double(st?.previews ?? 0), stg = Double(st?.staging ?? 0)
                let total = max(blobs + prev + stg, 1)
                GeometryReader { g in
                    HStack(spacing: 2) {
                        Rectangle().fill(Palette.info).frame(width: g.size.width * blobs / total)
                        Rectangle().fill(Palette.text3).frame(width: g.size.width * prev / total)
                        if stg > 0 { Rectangle().fill(Palette.warn).frame(width: g.size.width * stg / total) }
                    }
                }
                .frame(height: 8)
                .background(Palette.surface3)
                .clipShape(Capsule())
                .opacity(st == nil ? 0.3 : 1)
                HStack(spacing: Space.l) {
                    legend(Palette.info, "Files", st?.blobs)
                    legend(Palette.text3, "Previews", st?.previews)
                    if stg > 0 { legend(Palette.warn, "Waiting for NAS", st?.staging) }
                }
                HStack(spacing: 6) {
                    Circle().fill(s.nas_available == true ? Palette.ok : Palette.warn).frame(width: 7, height: 7)
                    Text(s.nas_available == true ? "NAS connected" : "NAS unreachable. New files are held on the server until it is back.")
                        .font(Type_.caption).foregroundStyle(Palette.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Placeholder(height: 8); Placeholder(width: 200)
            }
        }
    }

    private func legend(_ c: Color, _ name: String, _ bytes: Int?) -> some View {
        HStack(spacing: 5) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text("\(name) \(bytes.map { Bytes.text($0) } ?? "…")").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text2)
        }
    }

    // MARK: security

    private var security: some View {
        Card {
            SectionLabel(text: "Security")
            VStack(alignment: .leading, spacing: 4) {
                Text("Passkeys").font(Type_.body).foregroundStyle(Palette.text)
                Text(passkeySummary).font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let passkeys, !passkeys.isEmpty {
                VStack(spacing: 0) {
                    ForEach(passkeys) { p in
                        HStack(spacing: Space.m) {
                            Image(systemName: "person.badge.key").font(.system(size: 15)).foregroundStyle(Palette.text3)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.label).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                                Text("Added \(TTime.stamp(p.created_at)), " + (p.last_used_at.map { "last used \(TTime.stamp($0))" } ?? "never used"))
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer(minLength: Space.s)
                            Button { removing = p } label: {
                                Image(systemName: "trash").font(.system(size: 15)).foregroundStyle(Palette.bad)
                                    .frame(width: 36, height: 36)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove passkey \(p.label)")
                        }
                        .padding(.vertical, 6)
                    }
                }
            }
            Divider().overlay(Palette.line)
            HStack(alignment: .center, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-lock").font(Type_.body).foregroundStyle(Palette.text)
                    Text("Minutes of inactivity before locking. 0 turns it off.").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: Space.s)
                TextField("", text: $lockMin, prompt: Text("\(store.autolockMinutes)").foregroundColor(Palette.text3))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(Type_.body.monospacedDigit()).foregroundStyle(Palette.text)
                    .frame(width: 64, height: 40)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    .focused($lockFocused)
                    .accessibilityLabel("Auto-lock minutes")
            }
            Divider().overlay(Palette.line)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("PIN").font(Type_.body).foregroundStyle(Palette.text)
                Text(store.hasPin ? "A PIN is set. Enter a new one to change it." : "A short code for unlocking this app quickly.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                HStack(spacing: Space.s) {
                    field(SecureField("", text: $pin, prompt: Text("PIN").foregroundColor(Palette.text3)).keyboardType(.numberPad))
                    Button("Save PIN") {
                        let p = pin
                        Task { if await store.setPin(p) { pin = "" } }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                    .disabled(pin.isEmpty)
                }
                if store.hasPin {
                    Button("Remove PIN") { Task { _ = await store.setPin(nil) } }
                        .font(Type_.callout).foregroundStyle(Palette.bad)
                }
            }
            Divider().overlay(Palette.line)
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Password").font(Type_.body).foregroundStyle(Palette.text)
                field(SecureField("", text: $current, prompt: Text("Current").foregroundColor(Palette.text3)).textContentType(.password))
                field(SecureField("", text: $newPassword, prompt: Text("New").foregroundColor(Palette.text3)).textContentType(.newPassword))
                if let m = pwMessage { Text(m.0).font(Type_.caption).foregroundStyle(m.1.color) }
                Button("Change password") {
                    Task {
                        if let e = await store.changePassword(current: current, new: newPassword) { pwMessage = (e, .bad) }
                        else { pwMessage = ("Password changed", .ok); current = ""; newPassword = "" }
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(current.isEmpty || newPassword.isEmpty)
            }
        }
    }

    private func field<V: View>(_ v: V) -> some View {
        v.font(Type_.body).foregroundStyle(Palette.text)
            .padding(.horizontal, Space.l).frame(height: 46)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private var passkeySummary: String {
        let base = "Face ID, Touch ID or Windows Hello on the SakuTunnel website. Add one there; in this app Face ID unlocks SakuTunnel directly."
        guard let passkeys else { return "Loading" }
        return passkeys.isEmpty ? base : "\(passkeys.count) set up. " + base
    }

    private func loadPasskeys() async {
        if let p = try? await store.passkeys() {
            withAnimation(Motion.quick) { passkeys = p }
            ScreenMemo.set("tunnel.passkeys", p)
        }
        else if passkeys == nil { passkeys = [] }
    }

    private func saveLock() {
        guard !lockMin.isEmpty else { return }
        let v = max(0, Int(lockMin) ?? 0)
        lockMin = ""
        Task { await store.saveSettings(["autolock_min": v]) }
    }

    // MARK: appearance and behaviour

    private var behaviour: some View {
        Card {
            SectionLabel(text: "Appearance and behavior")
            let st = store.settings
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Website theme").font(Type_.body).foregroundStyle(Palette.text)
                    Text("How the SakuTunnel website looks. This app keeps the SakuApps look.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: Space.s)
                Picker("Website theme", selection: Binding(get: { st?.theme ?? "dark" },
                                                           set: { v in Task { await store.saveSettings(["theme": v]) } })) {
                    Text("Dark").tag("dark")
                    Text("Light").tag("light")
                }
                .pickerStyle(.segmented)
                .frame(width: 140)
                .disabled(st == nil)
            }
            Divider().overlay(Palette.line)
            toggle("Remove photo location data", "Strips location and camera details from photos you store.",
                   st?.exif_strip, fallback: false) { v in Task { await store.saveSettings(["exif_strip": v]) } }
            Divider().overlay(Palette.line)
            toggle("Flag duplicates", "Marks a file that is already stored.", st?.dedup_detect, fallback: false) { v in
                Task { await store.saveSettings(["dedup_detect": v]) }
            }
            Divider().overlay(Palette.line)
            VStack(alignment: .leading, spacing: 2) {
                Text("Notifications").font(Type_.body).foregroundStyle(Palette.text)
                Text("When a message arrives from another device, SakuTunnel notifies this phone through the SakuApps notification channel. Messages you send from this iPhone don't notify. A muted chat stays silent.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var features: some View {
        Card {
            SectionLabel(text: "Features")
            let f = store.settings?.features
            toggle("Link previews", nil, f?.unfurl, fallback: true) { saveFeature("unfurl", $0) }
            Divider().overlay(Palette.line)
            toggle("Clipboard sync between devices", nil, f?.clipboard_sync, fallback: true) { saveFeature("clipboard_sync", $0) }
            Divider().overlay(Palette.line)
            toggle("Camera button", nil, f?.camera, fallback: true) { saveFeature("camera", $0) }
            Divider().overlay(Palette.line)
            toggle("Voice notes", nil, f?.voice, fallback: true) { saveFeature("voice", $0) }
        }
    }

    private var data: some View {
        Card {
            SectionLabel(text: "Data")
            NavigationLink(value: TunnelRoute.trash) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Trash").font(Type_.body).foregroundStyle(Palette.text)
                        Text("Restore deleted items, or destroy them for good").font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Divider().overlay(Palette.line)
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Export everything").font(Type_.body).foregroundStyle(Palette.text)
                    Text("Download every chat and file as one ZIP.").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: Space.s)
                Button {
                    exporting = true
                    Task {
                        if let u = await store.export(nil) { share = ShareTarget(urls: [u]) }
                        exporting = false
                    }
                } label: {
                    if exporting { ProgressView().tint(Palette.text) } else { Text("Export") }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(exporting)
            }
        }
    }

    private func toggle(_ title: String, _ sub: String?, _ value: Bool?, fallback: Bool,
                        save: @escaping (Bool) -> Void) -> some View {
        Toggle(isOn: Binding(get: { value ?? fallback }, set: { save($0) })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Type_.body).foregroundStyle(Palette.text)
                if let sub { Text(sub).font(Type_.caption).foregroundStyle(Palette.text3) }
            }
        }
        .disabled(store.settings == nil)
    }

    /// `features` is replaced as a whole on the server, so all four are sent.
    private func saveFeature(_ key: String, _ v: Bool) {
        let f = store.settings?.features
        var feats: [String: Bool] = ["unfurl": f?.unfurl ?? true, "clipboard_sync": f?.clipboard_sync ?? true,
                                     "camera": f?.camera ?? true, "voice": f?.voice ?? true]
        feats[key] = v
        Task { await store.saveSettings(["features": feats]) }
    }
}

// MARK: - Trash

struct TrashView: View {
    @ObservedObject var store: TunnelStore
    @State private var trash: TTrash?
    @State private var forever: ForeverTarget?
    @State private var confirmEmpty = false

    init(store: TunnelStore) {
        self.store = store
        _trash = State(initialValue: ScreenMemo.get("tunnel.trash"))
    }

    enum ForeverTarget: Identifiable {
        case item(TItem), chat(TTrashChat)
        var id: String { switch self { case .item(let i): return "i\(i.id)"; case .chat(let c): return "c\(c.id)" } }
    }

    private var isEmpty: Bool { (trash?.items.isEmpty ?? true) && (trash?.chats.isEmpty ?? true) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Deleted items stay here for \(trash?.retention_days ?? 30) days, then are destroyed for good.")
                    .font(Type_.callout).foregroundStyle(Palette.text2)
                if let trash {
                    if isEmpty { EmptyNote(text: "Trash is empty.") }
                    if !trash.chats.isEmpty {
                        Card {
                            SectionLabel(text: "Chats")
                            ForEach(trash.chats) { c in
                                trashRow(title: c.title,
                                         sub: "Chat with \(c.item_count) item\(c.item_count == 1 ? "" : "s") · deleted \(TTime.stamp(c.deleted_at))",
                                         thumb: nil, symbol: "bubble.left.and.bubble.right",
                                         restore: { Task { if await store.restoreChatQuiet(c.id) { await reload() } } },
                                         destroy: { forever = .chat(c) })
                            }
                        }
                    }
                    if !trash.items.isEmpty {
                        Card {
                            SectionLabel(text: "Items")
                            ForEach(trash.items) { it in
                                trashRow(title: it.title.replacingOccurrences(of: "\n", with: " "),
                                         sub: [it.chat_title, it.size > 0 ? Bytes.text(it.size) : nil,
                                               it.deleted_at.map { "deleted " + TTime.stamp($0) }].compactMap { $0 }.joined(separator: " · "),
                                         thumb: it, symbol: SearchRow.symbol(it.kind),
                                         restore: { Task { if await store.restoreItem(it.id) { store.toaster.show("Restored", tone: .ok); await reload() } } },
                                         destroy: { forever = .item(it) })
                            }
                        }
                    }
                } else { LoadingBlock() }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Trash")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Empty Trash", role: .destructive) { confirmEmpty = true }.tint(Palette.bad)
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
        .onChange(of: store.trashTick) { _, _ in Task { await reload() } }
        .alert(foreverTitle, isPresented: Binding(get: { forever != nil }, set: { if !$0 { forever = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete forever", role: .destructive) {
                guard let f = forever else { return }
                Task {
                    switch f {
                    case .item(let it): await store.destroy([it.id])
                    case .chat(let c): if await store.destroyChat(c.id) { store.toaster.show("Deleted permanently", tone: .ok) }
                    }
                    await reload()
                }
            }
        } message: { Text(foreverBody) }
        .alert("Empty Trash?", isPresented: $confirmEmpty) {
            Button("Cancel", role: .cancel) {}
            Button("Empty Trash", role: .destructive) { Task { if await store.emptyTrash() { await reload() } } }
        } message: {
            Text("Everything in Trash is destroyed now: the content and its encryption keys are erased. It can't be undone or recovered.")
        }
    }

    private var foreverTitle: String {
        if case .chat(let c) = forever { return "Delete \u{201C}\(c.title)\u{201D} forever?" }
        return "Delete forever?"
    }
    private var foreverBody: String {
        let base = "The content and its encryption key are erased. It can't be undone or recovered."
        if case .chat(let c) = forever { return "The chat and its \(c.item_count) item\(c.item_count == 1 ? "" : "s") are destroyed. " + base }
        return "This destroys it permanently. " + base
    }

    private func reload() async {
        do {
            let t = try await store.trashList()
            withAnimation(Motion.standard) { trash = t }
            ScreenMemo.set("tunnel.trash", t)                       // memory only, refreshed on every visit
        }
        catch is CancellationError {}
        catch { store.toaster.show(error.localizedDescription, tone: .bad) }
    }

    private func trashRow(title: String, sub: String, thumb: TItem?, symbol: String, restore: @escaping () -> Void,
                          destroy: @escaping () -> Void) -> some View {
        HStack(spacing: Space.m) {
            if let t = thumb, t.hasPreview {
                MediaThumb(store: store, item: t, square: true).frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            } else {
                Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Palette.text2)
                    .frame(width: 40, height: 40)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text(sub).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            Menu {
                Button(action: restore) { Label("Restore", systemImage: "arrow.uturn.backward") }
                Button(role: .destructive, action: destroy) { Label("Delete forever", systemImage: "xmark.bin") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text2)
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel("Actions for \(title)")
        }
    }
}
