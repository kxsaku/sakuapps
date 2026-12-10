import SwiftUI

// MARK: - Search

struct TunnelSearch: View {
    @ObservedObject var store: TunnelStore
    let goHome: () -> Void
    let openItem: (_ chat: Int, _ item: Int) -> Void
    @State private var query = ""
    @State private var kind: String?
    @State private var pinned = false
    @State private var tag: String?
    @State private var chat: Int?
    @State private var tags: [TTag] = []
    @State private var results: [TItem]?
    @State private var error: String?

    private struct KindChoice: Hashable { let value: String?; let label: String }
    private static let kinds: [KindChoice] = [.init(value: nil, label: "All"), .init(value: "text", label: "Text"),
                                              .init(value: "image", label: "Photos"), .init(value: "video", label: "Videos"),
                                              .init(value: "audio", label: "Audio"), .init(value: "file", label: "Files"),
                                              .init(value: "link", label: "Links")]
    private var filtered: Bool { !query.isEmpty || kind != nil || pinned || tag != nil || chat != nil }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                filters.padding(.bottom, Space.s)
                if let error { Banner(tone: .bad, text: error).padding(.horizontal, Space.l) }
                if let results {
                    if results.isEmpty {
                        EmptyNote(text: filtered ? "Nothing matches. Try fewer filters." : "Nothing stored yet.")
                            .padding(Space.xl)
                    }
                    ForEach(results) { it in
                        Button { openItem(it.chat_id, it.id) } label: { SearchRow(store: store, item: it) }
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
        .task(id: "\(query)|\(kind ?? "")|\(pinned)|\(tag ?? "")|\(chat ?? 0)") {
            if !query.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            do {
                let r = try await store.search(query, kind: kind, pinned: pinned, tag: tag, chat: chat)
                withAnimation(Motion.quick) { results = r; error = nil }
            } catch is CancellationError {
            } catch let e { error = e.localizedDescription }
        }
        .task { tags = await store.tags() }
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
                if let s = item.snippet { Text(Self.highlight(s)).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(2) }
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
                                    Text("\(d.dtype) · last seen \(d.last_seen.map { TTime.short($0) } ?? "never")")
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

    private var device: TDevice? { store.devices.first { $0.id == deviceId } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let d = device {
                    Card {
                        SectionLabel(text: "Device")
                        row("Type", d.dtype)
                        if let ip = d.last_ip { row("Last address", ip) }
                        if let t = d.tailscale_node { row("Tailscale", t) }
                        row("Last seen", d.last_seen.map { TTime.short($0) } ?? "never")
                    }
                }
                if let events {
                    let sent = events.filter { ["upload", "send_text"].contains($0.action) }
                    let got = events.filter { ["download", "copy", "view"].contains($0.action) }
                    section("Sent from this device (\(sent.count))", sent)
                    section("Opened, saved or copied here (\(got.count))", got)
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
        .task { events = (try? await store.activity(deviceId)) ?? [] }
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
                    Text("\(Self.verb(e.action)) \(e.filename ?? e.detail ?? "")").font(Type_.callout)
                        .foregroundStyle(Palette.text).lineLimit(1)
                    Spacer()
                    Text(TTime.short(e.created_at)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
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
        default: return a.capitalized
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

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                storage
                Card {
                    SectionLabel(text: "Behaviour")
                    let st = store.settings
                    toggle("Link previews", "Show a card for links you send.", st?.features?.unfurl, fallback: true) { saveFeature("unfurl", $0) }
                    Divider().overlay(Palette.line)
                    toggle("Remove photo location data", "Strips EXIF from photos up to 8 MB.", st?.exif_strip, fallback: false) { v in
                        Task { await store.saveSettings(["exif_strip": v]) }
                    }
                    Divider().overlay(Palette.line)
                    toggle("Flag duplicates", "Marks a file you already sent before.", st?.dedup_detect, fallback: true) { v in
                        Task { await store.saveSettings(["dedup_detect": v]) }
                    }
                    Divider().overlay(Palette.line)
                    toggle("Camera button", nil, st?.features?.camera, fallback: true) { saveFeature("camera", $0) }
                    Divider().overlay(Palette.line)
                    toggle("Voice notes", nil, st?.features?.voice, fallback: true) { saveFeature("voice", $0) }
                }
                NavigationLink(value: TunnelRoute.trash) {
                    Card {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Trash").font(Type_.headline).foregroundStyle(Palette.text)
                                Text("Restore deleted items, or destroy them for good.").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
                        }
                    }
                }
                .buttonStyle(.plain)
                password
                Button("Sign out of SakuTunnel on this iPhone") { confirmSignOut = true }
                    .buttonStyle(SecondaryButtonStyle())
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task { await store.loadSettings() }
        .refreshable { await store.loadSettings() }
        .confirmationDialog("Sign out?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await store.signOut() } }
        } message: { Text("You'll need the SakuTunnel password to sign in again.") }
    }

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
                .frame(height: 8).clipShape(Capsule())
                .opacity(st == nil ? 0.3 : 1)
                HStack(spacing: Space.l) {
                    legend(Palette.info, "Files", st?.blobs)
                    legend(Palette.text3, "Previews", st?.previews)
                    if stg > 0 { legend(Palette.warn, "Waiting for NAS", st?.staging) }
                }
                HStack(spacing: 6) {
                    Circle().fill(s.nas_available == false ? Palette.bad : Palette.ok).frame(width: 7, height: 7)
                    Text(s.nas_available == false ? "NAS unreachable. New files are held on the server until it's back." : "NAS connected")
                        .font(Type_.caption).foregroundStyle(Palette.text2)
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

    private var password: some View {
        Card {
            SectionLabel(text: "Password")
            SecureField("", text: $current, prompt: Text("Current password").foregroundColor(Palette.text3))
                .textContentType(.password).font(Type_.body).foregroundStyle(Palette.text)
                .padding(.horizontal, Space.l).frame(height: 46)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            SecureField("", text: $newPassword, prompt: Text("New password").foregroundColor(Palette.text3))
                .textContentType(.newPassword).font(Type_.body).foregroundStyle(Palette.text)
                .padding(.horizontal, Space.l).frame(height: 46)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            if let m = pwMessage { Text(m.0).font(Type_.caption).foregroundStyle(m.1.color) }
            Button("Change password") {
                Task {
                    if let e = await store.changePassword(current: current, new: newPassword) { pwMessage = (e, .bad) }
                    else { pwMessage = ("Password changed. Other devices stay signed in.", .ok); current = ""; newPassword = "" }
                }
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(current.isEmpty || newPassword.count < 4)
        }
    }
}

// MARK: - Trash

struct TrashView: View {
    @ObservedObject var store: TunnelStore
    @State private var trash: TTrash?
    @State private var forever: ForeverTarget?
    @State private var confirmEmpty = false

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
                                trashRow(title: c.title, sub: "Chat with \(c.item_count) items · deleted \(TTime.short(c.deleted_at))",
                                         thumb: nil,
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
                                               it.deleted_at.map { "deleted " + TTime.short($0) }].compactMap { $0 }.joined(separator: " · "),
                                         thumb: it,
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
                    Button("Empty", role: .destructive) { confirmEmpty = true }.tint(Palette.bad)
                }
            }
        }
        .task { await reload() }
        .refreshable { await reload() }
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
        if case .chat(let c) = forever { return "The chat and its \(c.item_count) items are destroyed. " + base }
        return "This destroys it permanently. " + base
    }

    private func reload() async {
        do { let t = try await store.trashList(); withAnimation(Motion.standard) { trash = t } }
        catch is CancellationError {}
        catch { store.toaster.show(error.localizedDescription, tone: .bad) }
    }

    private func trashRow(title: String, sub: String, thumb: TItem?, restore: @escaping () -> Void,
                          destroy: @escaping () -> Void) -> some View {
        HStack(spacing: Space.m) {
            if let t = thumb, t.hasPreview {
                MediaThumb(store: store, item: t, square: true).frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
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
