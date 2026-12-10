import AVFoundation
import AVKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Thread rows (day dividers and albums are client-side, like the website)

enum ThreadRow: Identifiable {
    case day(Date)
    case single(TItem)
    case album([TItem])
    var id: String {
        switch self {
        case .day(let d): return "d\(Int(d.timeIntervalSince1970))"
        case .single(let i): return "i\(i.id)"
        case .album(let a): return "a\(a[0].id)"
        }
    }
    var items: [TItem] {
        switch self { case .day: return []; case .single(let i): return [i]; case .album(let a): return a }
    }

    static func build(_ items: [TItem]) -> [ThreadRow] {
        var rows: [ThreadRow] = []
        var lastDay: Date?
        var i = 0
        let cal = Calendar.current
        while i < items.count {
            let it = items[i]
            let day = cal.startOfDay(for: it.created)
            if day != lastDay { rows.append(.day(day)); lastDay = day }
            if let g = it.group_id {
                var j = i + 1
                while j < items.count, items[j].group_id == g { j += 1 }
                if j - i > 1 { rows.append(.album(Array(items[i..<j]))); i = j; continue }
            }
            rows.append(.single(it)); i += 1
        }
        return rows
    }
}

struct ShareTarget: Identifiable { let id = UUID(); let urls: [URL] }
struct ViewerTarget: Identifiable { let id = UUID(); let items: [TItem]; let start: Int }

// MARK: - Chat screen

struct ChatView: View {
    @ObservedObject var store: TunnelStore
    let chatId: Int
    let focus: Int?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var accent

    @State private var selecting = false
    @State private var selected: Set<Int> = []
    @State private var atBottom = true
    @State private var flash: Int?
    @State private var share: ShareTarget?
    @State private var viewer: ViewerTarget?
    @State private var quickLook: URL?
    @State private var confirmForever: [Int]?
    @State private var tagging: TItem?
    @State private var bulkTagging = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var pinnedOpen = false
    @State private var pinnedPick: Int?
    @State private var working = false

    private var chat: TChat? { store.chats?.first(where: { $0.id == chatId }) }
    private var items: [TItem]? { store.items[chatId] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: Space.s) {
                    if let items {
                        if items.isEmpty && (store.uploads[chatId] ?? []).isEmpty {
                            VStack(spacing: Space.s) {
                                Text("Nothing here yet").font(Type_.headline).foregroundStyle(Palette.text2)
                                Text("Send a message, a photo or a file.").font(Type_.callout).foregroundStyle(Palette.text3)
                            }
                            .frame(maxWidth: .infinity).padding(.top, 120)
                        }
                        ForEach(ThreadRow.build(items)) { row in
                            rowView(row).id(row.id)
                        }
                    } else {
                        ProgressView().tint(Palette.text3).padding(.top, 120)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .background(Palette.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if selecting { selectBar } else { Composer(store: store, chatId: chatId) }
            }
            .onChange(of: items?.last?.id) { _, _ in
                guard let last = items?.last else { return }
                if atBottom || last.device_id == store.me {
                    withAnimation(Motion.standard) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            .onChange(of: items == nil) { _, _ in jump(proxy) }
            .onAppear { jump(proxy) }
            .onChange(of: pinnedPick) { _, id in
                guard let id else { return }
                pinnedPick = nil
                jump(proxy, to: id)
            }
        }
        .navigationTitle(chat?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(selecting)
        .toolbar { toolbar }
        .toolbar(.hidden, for: .tabBar)
        .task {
            store.openChat = chatId
            await store.loadItems(chatId)
            if Demo.isOn, Demo.screen == "tunnel.select" { selecting = true; selected = Set(items?.prefix(2).map(\.id) ?? []) }
        }
        .onDisappear { if store.openChat == chatId { store.openChat = nil } }
        .onChange(of: store.goneChat) { _, gone in
            if gone == chatId { store.goneChat = nil; dismiss() }
        }
        .onDrop(of: [UTType.item], isTargeted: nil) { providers in
            receiveDrop(providers)
            return true
        }
        .sheet(item: $share) { ShareSheet(urls: $0.urls).ignoresSafeArea() }
        .fullScreenCover(item: $viewer) { TunnelViewer(store: store, items: $0.items, start: $0.start) }
        .quickLookPreview($quickLook)
        .sheet(item: $tagging) { item in
            TagEditor(store: store, initial: item.tags ?? [], title: "Tags") { tags in
                Task { await store.setTags(item, tags) }
            }
        }
        .sheet(isPresented: $bulkTagging) {
            TagEditor(store: store, initial: [], title: "Add tags to \(selected.count)") { tags in
                let ids = Array(selected)
                Task { await store.bulk(ids, "tag", extra: ["tags": tags], note: "Tagged"); endSelect() }
            }
        }
        .sheet(isPresented: $pinnedOpen) {
            PinnedSheet(store: store, chatId: chatId) { it in pinnedOpen = false; pinnedPick = it.id }
        }
        .alert("Delete forever?", isPresented: Binding(get: { confirmForever != nil }, set: { if !$0 { confirmForever = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Delete forever", role: .destructive) {
                let ids = confirmForever ?? []
                Task { await store.destroy(ids); endSelect() }
            }
        } message: {
            Text("This destroys it permanently: the content and its encryption key are erased. It can't be undone or recovered.")
        }
        .alert("Rename chat", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let t = newName.trimmingCharacters(in: .whitespaces)
                guard !t.isEmpty else { return }
                Task { await store.patchChat(chatId, ["title": String(t.prefix(120))]) }
            }
        }
        .overlay { if working { ProgressView().tint(Palette.text).padding(Space.xl).background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m)) } }
    }

    // MARK: rows

    @ViewBuilder private func rowView(_ row: ThreadRow) -> some View {
        switch row {
        case .day(let d):
            Text(TTime.day(d)).font(Type_.label).foregroundStyle(Palette.text3)
                .frame(maxWidth: .infinity).padding(.top, Space.l).padding(.bottom, Space.xs)
        case .single(let it):
            messageLine(it) {
                MessageBubble(store: store, item: it, mine: it.device_id != nil && it.device_id == store.me,
                              open: { open(it) }, editTags: { tagging = it })
            }
        case .album(let a):
            messageLine(a[0], album: a) {
                AlbumBubble(store: store, items: a, mine: a[0].device_id != nil && a[0].device_id == store.me,
                            saveAll: { save(a) }) { i in
                    if selecting { toggle(a[i].id) } else { open(a[i], in: a) }
                }
            }
        }
    }

    private func messageLine<C: View>(_ it: TItem, album: [TItem]? = nil, @ViewBuilder content: () -> C) -> some View {
        let mine = it.device_id != nil && it.device_id == store.me
        let ids = (album ?? [it]).map(\.id)
        let isSel = ids.allSatisfy { selected.contains($0) }
        return HStack(alignment: .center, spacing: Space.s) {
            if selecting {
                Image(systemName: isSel ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(isSel ? accent : Palette.text3)
            }
            if mine { Spacer(minLength: 48) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                content()
                    .allowsHitTesting(!selecting)
                metaLine(it, album: album, mine: mine)
            }
            if !mine { Spacer(minLength: 48) }
        }
        .contentShape(Rectangle())
        .onTapGesture { if selecting { ids.forEach { toggleOn($0, !isSel) } } }
        .contextMenu { if !selecting { menu(album ?? [it]) } }
        .background(flash == it.id ? accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: Radius.m))
        .animation(Motion.standard, value: flash)
    }

    private func metaLine(_ it: TItem, album: [TItem]?, mine: Bool) -> some View {
        HStack(spacing: 6) {
            if !mine, let n = store.deviceName(it.device_id) { Text(n) }
            Text(TTime.clock(it.created_at)).monospacedDigit()
            if (album ?? [it]).contains(where: \.pinned) { Image(systemName: "pin.fill").font(.system(size: 9)) }
            if it.meta?.exif_stripped == true { Text("Cleaned") }
            if it.meta?.duplicate_of != nil { Text("Duplicate") }
        }
        .font(Type_.caption).foregroundStyle(Palette.text3)
        .padding(.horizontal, 4)
    }

    /// As the website: any non-photo/video in the set makes it "files".
    static func albumNoun(_ a: [TItem]) -> String {
        if a.contains(where: { !$0.isMedia }) { return "files" }
        if a.allSatisfy({ $0.kind == .image }) { return "photos" }
        if a.allSatisfy({ $0.kind == .video }) { return "videos" }
        return "items"
    }

    // MARK: item actions

    @ViewBuilder private func menu(_ group: [TItem]) -> some View {
        let it = group[0]
        let ids = group.map(\.id)
        if group.count == 1 {
            if let t = it.text, !t.isEmpty {
                Button { UIPasteboard.general.string = t; store.copied(it) } label: {
                    Label(it.kind == .text || it.kind == .link ? "Copy text" : "Copy caption", systemImage: "doc.on.doc")
                }
            }
            if it.kind == .link, let t = it.text, let u = URL(string: t.trimmingCharacters(in: .whitespacesAndNewlines)) {
                Link(destination: u) { Label("Open link", systemImage: "safari") }
            }
        }
        if group.contains(where: { $0.sha256 != nil }) {
            Button { save(group) } label: {
                Label(group.count == 1 ? "Save or share" : "Save or share all", systemImage: "square.and.arrow.up")
            }
        }
        let allPinned = group.allSatisfy(\.pinned)
        Button {
            Task {
                if group.count == 1 { await store.setPinned(it, !allPinned) }
                else { await store.bulk(ids, "pin", extra: ["pinned": !allPinned]) }
            }
        } label: {
            Label(group.count == 1 ? (allPinned ? "Unpin" : "Pin") : (allPinned ? "Unpin all" : "Pin all"),
                  systemImage: allPinned ? "pin.slash" : "pin")
        }
        if group.count == 1 {
            Button { tagging = it } label: { Label("Tags", systemImage: "number") }
        }
        Button { selecting = true; selected = Set(ids) } label: { Label("Select", systemImage: "checkmark.circle") }
        Divider()
        Button(role: .destructive) { Task { await store.trash(ids) } } label: {
            Label(group.count == 1 ? "Delete" : "Delete all", systemImage: "trash")
        }
        Button(role: .destructive) { confirmForever = ids } label: {
            Label(group.count == 1 ? "Delete forever" : "Delete all forever", systemImage: "xmark.bin")
        }
    }

    private func open(_ it: TItem, in group: [TItem]? = nil) {
        switch it.kind {
        case .image, .video:
            let media = (group ?? items ?? [it]).filter { $0.isMedia && $0.sha256 != nil }
            viewer = ViewerTarget(items: media, start: media.firstIndex(where: { $0.id == it.id }) ?? 0)
        case .file:
            working = true
            Task { quickLook = await store.original(it); working = false }
        default: break
        }
    }

    private func save(_ group: [TItem]) {
        working = true
        Task {
            var urls: [URL] = []
            for it in group where it.sha256 != nil {
                if let u = await store.original(it) { urls.append(u) } else { break }
            }
            working = false
            if !urls.isEmpty { share = ShareTarget(urls: urls) }
        }
    }

    /// Files dragged onto the thread are staged in the composer, so a caption can be added before sending.
    private func receiveDrop(_ providers: [NSItemProvider]) {
        Task {
            var urls: [URL] = []
            for p in providers {
                if let u = await PickedFile.fromProvider(p) { urls.append(u) }
            }
            if !urls.isEmpty { store.incoming[chatId, default: []] += urls }
        }
    }

    private func exportChat() {
        guard let chat else { return }
        working = true
        Task {
            if let u = await store.export(chat) { share = ShareTarget(urls: [u]) }
            working = false
        }
    }

    private func jump(_ proxy: ScrollViewProxy, to target: Int? = nil) {
        guard let fid = target ?? self.focus, let items, let it = items.first(where: { $0.id == fid }) else { return }
        let rowId = ThreadRow.build(items).first(where: { $0.items.contains(where: { $0.id == it.id }) })?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            withAnimation(Motion.standard) { proxy.scrollTo(rowId ?? "i\(fid)", anchor: .center) }
            flash = fid
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { flash = nil }
        }
    }

    // MARK: select mode

    private func toggle(_ id: Int) { toggleOn(id, !selected.contains(id)) }
    private func toggleOn(_ id: Int, _ on: Bool) {
        if on { selected.insert(id) } else { selected.remove(id) }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    private func endSelect() { withAnimation(Motion.standard) { selecting = false; selected = [] } }

    private var selectBar: some View {
        let ids = Array(selected)
        let sel = (items ?? []).filter { selected.contains($0.id) }
        let allPinned = !sel.isEmpty && sel.allSatisfy(\.pinned)
        return HStack(spacing: 0) {
            barButton("Save", "square.and.arrow.up") {
                working = true
                Task {
                    let files = sel.filter { $0.sha256 != nil }
                    var urls: [URL] = []
                    if files.count == 1, let u = await store.original(files[0]) { urls = [u] }
                    else if files.count > 1, let u = await store.zip(files.map(\.id)) { urls = [u] }
                    working = false
                    if !urls.isEmpty { share = ShareTarget(urls: urls) }
                }
            }
            .disabled(!sel.contains(where: { $0.sha256 != nil }))
            barButton("Tag", "number") { bulkTagging = true }
            barButton(allPinned ? "Unpin" : "Pin", allPinned ? "pin.slash" : "pin") {
                Task { await store.bulk(ids, "pin", extra: ["pinned": !allPinned]); endSelect() }
            }
            barButton("Delete", "trash", tint: Palette.bad) {
                Task { await store.trash(ids); endSelect() }
            }
        }
        .disabled(selected.isEmpty)
        .padding(.vertical, Space.s)
        .background(Palette.surface1)
        .overlay(alignment: .top) { Divider().overlay(Palette.line) }
    }

    private func barButton(_ title: String, _ symbol: String, tint: Color = Palette.text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                Text(title).font(Type_.micro)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.plain)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("Done") { endSelect() }
            }
            ToolbarItem(placement: .principal) {
                Text("\(selected.count) selected").font(Type_.headline).foregroundStyle(Palette.text)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmForever = Array(selected) } label: {
                    Image(systemName: "xmark.bin")
                }
                .tint(Palette.bad)
                .disabled(selected.isEmpty)
                .accessibilityLabel("Delete selected forever")
            }
        } else if let chat {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newName = chat.title; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    Button { Task { await store.patchChat(chatId, ["pinned": !chat.pinned]) } } label: {
                        Label(chat.pinned ? "Unpin chat" : "Pin chat to top", systemImage: chat.pinned ? "pin.slash" : "pin")
                    }
                    Button { Task { await store.patchChat(chatId, ["muted": !chat.muted]) } } label: {
                        Label(chat.muted ? "Unmute notifications" : "Mute notifications",
                              systemImage: chat.muted ? "bell" : "bell.slash")
                    }
                    Button { pinnedOpen = true } label: { Label("Pinned items", systemImage: "pin.circle") }
                    Button { selecting = true } label: { Label("Select items", systemImage: "checkmark.circle") }
                    Button { exportChat() } label: { Label("Export chat as ZIP", systemImage: "archivebox") }
                    if !chat.is_inbox {
                        Divider()
                        Button(role: .destructive) {
                            Task { if await store.trashChat(chat) { dismiss() } }
                        } label: { Label("Delete chat", systemImage: "trash") }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Chat menu")
            }
        }
    }
}

// MARK: - Bubbles

struct MessageBubble: View {
    @ObservedObject var store: TunnelStore
    let item: TItem
    let mine: Bool
    let open: () -> Void
    var editTags: (() -> Void)? = nil
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch item.kind {
            case .text:
                MarkdownText(text: item.text ?? "").padding(.horizontal, 14).padding(.vertical, 10)
            case .link:
                LinkBubble(item: item)
            case .image, .video:
                Button(action: open) { MediaThumb(store: store, item: item, maxWidth: 260) }.buttonStyle(.plain)
                caption
            case .audio:
                AudioBubble(store: store, item: item).padding(Space.m)
                caption
            case .file:
                Button(action: open) { FileCard(item: item) }.buttonStyle(.plain)
                caption
            }
            if let tags = item.tags, !tags.isEmpty {
                // Tapping a tag edits the tags, as on the website.
                Button { editTags?() } label: {
                    Text(tags.map { "#\($0)" }.joined(separator: " "))
                        .font(Type_.caption).foregroundStyle(Palette.text2)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 14).padding(.bottom, 10)
                .accessibilityHint("Edit tags")
            }
        }
        .background(mine ? accent.opacity(0.16) : Palette.surface2,
                    in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
    }

    @ViewBuilder private var caption: some View {
        if let t = item.text, !t.isEmpty {
            MarkdownText(text: t).padding(.horizontal, 14).padding(.vertical, 10)
        }
    }
}

struct MarkdownText: View {
    let text: String
    var body: some View {
        let parts = Self.split(text)
        if parts.count == 1, !parts[0].code {
            prose(parts[0].text)
        } else {
            VStack(alignment: .leading, spacing: Space.s) {
                ForEach(parts.indices, id: \.self) { i in
                    if parts[i].code { code(parts[i].text) } else { prose(parts[i].text) }
                }
            }
        }
    }

    private func prose(_ s: String) -> some View {
        Text(Self.attributed(s))
            .font(Type_.body).foregroundStyle(Palette.text)
            .tint(Palette.info)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A fenced code block (```lang ... ```), as the website renders it: monospaced, on its own surface,
    /// scrolling sideways instead of wrapping.
    private func code(_ s: String) -> some View {
        ScrollView(.horizontal) {
            Text(s)
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: true, vertical: true)
                .padding(Space.m)
        }
        .scrollIndicators(.hidden)
        .background(Palette.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
    }

    struct Part { let text: String; let code: Bool }

    /// Splits on ``` fences; the language word after an opening fence is dropped. An unclosed fence runs to the end.
    static func split(_ s: String) -> [Part] {
        guard s.contains("```") else { return [Part(text: s, code: false)] }
        var out: [Part] = []
        var prose: [Substring] = []
        var code: [Substring] = []
        var inCode = false
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                if inCode {
                    out.append(Part(text: code.joined(separator: "\n"), code: true)); code = []
                } else {
                    let p = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
                    if !p.isEmpty { out.append(Part(text: p, code: false)) }
                    prose = []
                }
                inCode.toggle()
                continue
            }
            if inCode { code.append(line) } else { prose.append(line) }
        }
        if inCode, !code.isEmpty { out.append(Part(text: code.joined(separator: "\n"), code: true)) }
        let p = prose.joined(separator: "\n").trimmingCharacters(in: .newlines)
        if !p.isEmpty { out.append(Part(text: p, code: false)) }
        return out.isEmpty ? [Part(text: s, code: false)] : out
    }
    static func attributed(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

struct LinkBubble: View {
    let item: TItem
    private var raw: String { (item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let u = item.meta?.unfurl, u.error == nil, (u.title != nil || u.image != nil) {
                // The card opens the link too, like the website's.
                if let url = URL(string: raw) {
                    Link(destination: url) { card(u) }.buttonStyle(.plain)
                } else {
                    card(u)
                }
            }
            if let url = URL(string: raw) {
                Link(destination: url) {
                    Text(raw).font(Type_.callout).foregroundStyle(Palette.info)
                        .multilineTextAlignment(.leading).lineLimit(3)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            } else {
                MarkdownText(text: raw).padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .frame(maxWidth: 260, alignment: .leading)
    }

    private func card(_ u: Unfurl) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let img = u.image, let url = URL(string: img) {
                // External image: loaded without cookies (plain AsyncImage).
                AsyncImage(url: url) { phase in
                    if let i = phase.image { i.resizable().scaledToFill() } else { Palette.surface3 }
                }
                .frame(width: 260, height: 136).clipped()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(u.title ?? raw).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(2)
                if let d = u.description { Text(d).font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(3) }
                if let site = u.site { Text(site).font(Type_.caption).foregroundStyle(Palette.text3) }
            }
            .padding(.horizontal, 14).padding(.top, 10)
        }
        .frame(maxWidth: 260, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct MediaThumb: View {
    @ObservedObject var store: TunnelStore
    let item: TItem
    var maxWidth: CGFloat = 260
    var square = false
    @State private var image: UIImage?

    init(store: TunnelStore, item: TItem, maxWidth: CGFloat = 260, square: Bool = false) {
        self.store = store
        self.item = item
        self.maxWidth = maxWidth
        self.square = square
        _image = State(initialValue: store.images.cached(item.id))   // decoded, in memory: no fade-in on return
    }

    var body: some View {
        let ratio = square ? 1 : min(max(item.aspect, 0.6), 1.9)
        ZStack {
            Palette.surface3
            if let image {
                Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
            } else if !item.hasPreview {
                VStack(spacing: 6) {
                    Image(systemName: item.kind == .video ? "film" : "photo").font(.system(size: 22))
                    Text(item.filename ?? "").font(Type_.caption).lineLimit(1)
                }
                .foregroundStyle(Palette.text3).padding(Space.s)
            }
            if item.kind == .video {
                Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.black.opacity(0.45), in: Circle())
                if let d = item.duration {
                    Text(TTime.duration(d)).font(Type_.micro.monospacedDigit()).foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(6)
                }
            }
        }
        .frame(width: square ? nil : maxWidth, height: square ? nil : maxWidth / ratio)
        .aspectRatio(square ? 1 : nil, contentMode: .fit)
        .clipped()
        .contentShape(Rectangle())
        .task(id: item.id) {
            if image == nil, let i = await store.images.load(item) {
                withAnimation(Motion.quick) { image = i }
            }
        }
        .onAppear { if image == nil { image = store.images.cached(item.id) } }
    }
}

struct FileCard: View {
    let item: TItem
    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: Self.symbol(item)).font(.system(size: 20)).foregroundStyle(Palette.text2)
                .frame(width: 40, height: 40).background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.s))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.filename ?? "File").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                Text(Bytes.text(item.size) + (item.extract_state == "pending" ? ", indexing" : ""))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer(minLength: 0)
        }
        .padding(Space.m)
        .frame(maxWidth: 260, alignment: .leading)
        .contentShape(Rectangle())
    }
    static func symbol(_ i: TItem) -> String {
        let ext = ((i.filename ?? "") as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "zip", "7z", "rar", "tar", "gz": return "doc.zipper"
        case "txt", "md", "log", "csv", "json": return "doc.text"
        case "xlsx", "xls", "numbers": return "tablecells"
        default: return "doc"
        }
    }
}

struct AlbumBubble: View {
    @ObservedObject var store: TunnelStore
    let items: [TItem]
    let mine: Bool
    var saveAll: (() -> Void)? = nil
    let tap: (Int) -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        let media = items.enumerated().filter { $0.element.isMedia }
        let files = items.enumerated().filter { !$0.element.isMedia }
        let cols = media.count == 1 ? 1 : (media.count == 2 || media.count == 4 ? 2 : 3)
        VStack(alignment: .leading, spacing: 0) {
            // The website's album head: count, total size, and one button for the whole set.
            HStack(spacing: Space.s) {
                Text("\(items.count) \(ChatView.albumNoun(items))").font(Type_.callout.weight(.semibold))
                    .foregroundStyle(Palette.text)
                Text(Bytes.text(items.reduce(0) { $0 + $1.size })).font(Type_.caption.monospacedDigit())
                    .foregroundStyle(Palette.text3)
                Spacer(minLength: Space.s)
                if let saveAll, items.contains(where: { $0.sha256 != nil }) {
                    Button(action: saveAll) {
                        Label(files.isEmpty ? "Save all to Photos" : "Save all", systemImage: "square.and.arrow.down")
                            .font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Palette.surface3, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            if !media.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: cols), spacing: 2) {
                    ForEach(media, id: \.element.id) { pair in
                        Button { tap(pair.offset) } label: { MediaThumb(store: store, item: pair.element, square: true) }
                            .buttonStyle(.plain)
                    }
                }
                .frame(width: 264)
            }
            ForEach(files, id: \.element.id) { pair in
                Button { tap(pair.offset) } label: { FileCard(item: pair.element) }.buttonStyle(.plain)
            }
            if let cap = items.first(where: { !($0.text ?? "").isEmpty })?.text {
                MarkdownText(text: cap).padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .frame(width: 264, alignment: .leading)
        .background(mine ? accent.opacity(0.16) : Palette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
    }
}

// MARK: - Audio

@MainActor
final class AudioPlayback: ObservableObject {
    @Published var playing = false
    @Published var position: Double = 0
    @Published var length: Double = 0
    private var player: AVPlayer?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?

    func toggle(url: URL, cookies: [HTTPCookie]) {
        if player == nil {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies])
            let item = AVPlayerItem(asset: asset)
            let p = AVPlayer(playerItem: item)
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
                MainActor.assumeIsolated {
                    self?.position = t.seconds
                    if let d = p.currentItem?.duration.seconds, d.isFinite { self?.length = d }
                }
            }
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.playing = false
                    self?.player?.seek(to: .zero)
                }
            }
            player = p
        }
        if playing { player?.pause() } else { player?.play() }
        playing.toggle()
    }

    func seek(to fraction: Double) {
        guard let player, length > 0 else { return }
        let t = max(0, min(1, fraction)) * length
        position = t
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        player?.pause(); playing = false
        if let observer { player?.removeTimeObserver(observer) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        observer = nil; endObserver = nil; player = nil
    }
}

struct AudioBubble: View {
    @ObservedObject var store: TunnelStore
    let item: TItem
    @StateObject private var audio = AudioPlayback()
    @Environment(\.appAccent) private var accent

    var body: some View {
        HStack(spacing: Space.m) {
            Button {
                if let u = store.streamURL(item) { audio.toggle(url: u, cookies: store.cookies) }
            } label: {
                Image(systemName: audio.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Palette.bg)
                    .frame(width: 40, height: 40).background(accent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(audio.playing ? "Pause" : "Play")
            VStack(alignment: .leading, spacing: 6) {
                Text(item.filename ?? "Voice note").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                if audio.length > 0 {
                    // Drag to seek, like the website's audio controls.
                    Slider(value: Binding(get: { min(audio.position / audio.length, 1) },
                                          set: { audio.seek(to: $0) }))
                        .tint(accent)
                        .controlSize(.mini)
                } else {
                    ProgressView(value: 0).tint(accent)
                }
                Text(audio.length > 0 ? "\(TTime.duration(audio.position)) / \(TTime.duration(audio.length))" : Bytes.text(item.size))
                    .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
        }
        .frame(width: 236)
        .onDisappear { audio.stop() }
    }
}

// MARK: - Share sheet

struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Tags

struct TagEditor: View {
    @ObservedObject var store: TunnelStore
    let initial: [String]
    let title: String
    let save: ([String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var tags: [String] = []
    @State private var input = ""
    @State private var known: [TTag] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if tags.isEmpty {
                        EmptyNote(text: "No tags yet.")
                    } else {
                        FlowRow(tags, id: \.self) { t in
                            Button { withAnimation(Motion.quick) { tags.removeAll { $0 == t } } } label: {
                                HStack(spacing: 4) { Text("#\(t)"); Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                                    .font(Type_.callout).foregroundStyle(Palette.text)
                                    .padding(.horizontal, 10).frame(height: 32)
                                    .background(Palette.surface3, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: Space.s) {
                        TextField("", text: $input, prompt: Text("Add a tag").foregroundColor(Palette.text3))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .font(Type_.body).foregroundStyle(Palette.text)
                            .padding(.horizontal, Space.l).frame(height: 46)
                            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                            .onSubmit(add)
                        Button("Add", action: add).buttonStyle(SecondaryButtonStyle(compact: true))
                            .disabled(clean(input).isEmpty)
                    }
                    let sugg = known.map(\.tag).filter { !tags.contains($0) && (input.isEmpty || $0.localizedCaseInsensitiveContains(clean(input))) }.prefix(12)
                    if !sugg.isEmpty {
                        SectionLabel(text: "Used before")
                        FlowRow(Array(sugg), id: \.self) { t in
                            Button { withAnimation(Motion.quick) { tags.append(t); input = "" } } label: {
                                Text("#\(t)").font(Type_.callout).foregroundStyle(Palette.text2)
                                    .padding(.horizontal, 10).frame(height: 32)
                                    .overlay(Capsule().strokeBorder(Palette.lineStrong, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(Space.xl)
            }
            .background(Palette.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { add(); save(tags); dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task { tags = initial; known = await store.tags() }
    }

    private func clean(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespaces)
        while t.hasPrefix("#") { t.removeFirst() }
        return String(t.prefix(40))
    }
    private func add() {
        let t = clean(input)
        guard !t.isEmpty else { return }
        if !tags.contains(t) { withAnimation(Motion.quick) { tags.append(t) } }
        input = ""
    }
}

/// Wrapping row of chips.
struct FlowRow<Data: RandomAccessCollection, ID: Hashable, Cell: View>: View {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let cell: (Data.Element) -> Cell
    init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder cell: @escaping (Data.Element) -> Cell) {
        self.data = data; self.id = id; self.cell = cell
    }
    var body: some View {
        FlowLayout(spacing: 8) { ForEach(data, id: id) { cell($0) } }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing; rowH = max(rowH, s.height); maxX = max(maxX, x - spacing)
        }
        return CGSize(width: min(maxX, width), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing; rowH = max(rowH, s.height)
        }
    }
}

// MARK: - Pinned items of one chat

struct PinnedSheet: View {
    @ObservedObject var store: TunnelStore
    let chatId: Int
    var pick: ((TItem) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var results: [TItem]?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let results {
                        if results.isEmpty { EmptyNote(text: "Nothing pinned in this chat.").padding(Space.xl) }
                        ForEach(results) { it in
                            Button { pick?(it) } label: { SearchRow(store: store, item: it) }
                                .buttonStyle(RowPressStyle())
                        }
                    } else { LoadingBlock().padding(Space.xl) }
                }
            }
            .background(Palette.bg)
            .navigationTitle("Pinned")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .task { results = (try? await store.search("", kind: nil, pinned: true, tag: nil, chat: chatId)) ?? [] }
    }
}
