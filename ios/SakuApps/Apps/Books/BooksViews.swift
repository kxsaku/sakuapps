import SwiftUI

enum BooksTab: Hashable { case library, find, downloads }

struct BooksRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.books
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.gate == .open {
                BooksTabs(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .enterPin: PinEntry(appName: "SakuBooks", creating: false) { await store.submitPin($0, creating: false) }
                        case .createPin: PinEntry(appName: "SakuBooks", creating: true) { await store.submitPin($0, creating: true) }
                        case .unreachable(let m): UnreachableView(appName: "SakuBooks", message: m) { Task { await store.start() } }
                        default: ConnectingView()
                        }
                    }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { await store.enter() }
        .onChange(of: phase) { _, p in
            if p == .active {
                if store.gate.needsRetry { Task { await store.start() } }
                else if store.gate == .open { Task { await store.flushPending() } }
            }
        }
    }
}

struct BooksTabs: View {
    @ObservedObject var store: BooksStore
    let goHome: () -> Void
    @State private var tab: BooksTab
    @State private var libPath: [Int]
    @Environment(\.appAccent) private var accent

    init(store: BooksStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        // Back from another app: the same tab and page as before.
        _tab = State(initialValue: store.savedTab)
        _libPath = State(initialValue: store.savedLibPath)
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $libPath) { LibraryView(store: store, goHome: goHome) }
                .tabItem { Label("Library", systemImage: "books.vertical") }.tag(BooksTab.library)
            NavigationStack { FindView(store: store, goHome: goHome) { tab = .downloads } }
                .tabItem { Label("Find", systemImage: "magnifyingglass") }.tag(BooksTab.find)
            NavigationStack { BooksDownloads(store: store, goHome: goHome) }
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }.tag(BooksTab.downloads)
                .badge(store.tasks.filter(\.active).count)
        }
        .tint(accent)
        .onAppear {
            guard Demo.isOn, let s = Demo.screen else { return }
            if s == "books.find" || s == "books.releases" { tab = .find }
            if s == "books.downloads" { tab = .downloads }
            if s == "books.detail" || s == "books.reader" { libPath = [12] }
        }
        .onChange(of: tab) { _, t in store.savedTab = t }
        .onChange(of: libPath) { _, p in store.savedLibPath = p }
    }
}

// MARK: - Cover

struct BookCover: View {
    let store: BooksStore
    let path: String?
    var tint: Color = Palette.surface3
    @State private var image: UIImage?

    init(store: BooksStore, path: String?, tint: Color = Palette.surface3) {
        self.store = store
        self.path = path
        self.tint = tint
        _image = State(initialValue: path.flatMap { store.images.cached($0) })   // seen before: no fade-in
    }

    var body: some View {
        tint
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill().transition(.opacity)
                } else {
                    Image(systemName: "book.closed").font(.system(size: 22, weight: .regular)).foregroundStyle(Palette.text3)
                }
            }
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: path) {
            guard let path else { image = nil; return }
            if let c = store.images.cached(path) { if image !== c { image = c }; return }
            let i = await store.images.load(path)
            withAnimation(Motion.quick) { image = i }
        }
    }
}

// MARK: - Library

struct LibraryView: View {
    @ObservedObject var store: BooksStore
    let goHome: () -> Void
    @State private var manageOpen = false

    private let cols = [GridItem(.flexible(), spacing: Space.l), GridItem(.flexible(), spacing: Space.l)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let e = store.libraryError, store.library == nil {
                    Banner(tone: .bad, text: e) {
                        Button("Retry") { Task { await store.loadLibrary() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
                if let books = store.library {
                    if books.isEmpty {
                        Card {
                            Text("No books yet").font(Type_.headline).foregroundStyle(Palette.text)
                            Text("Search and download books to build your library. A new book shows up here a minute or two after it downloads.")
                                .font(Type_.callout).foregroundStyle(Palette.text2)
                        }
                    } else {
                        Text("\(books.count) \(books.count == 1 ? "book" : "books")")
                            .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                        LazyVGrid(columns: cols, alignment: .leading, spacing: Space.xl) {
                            ForEach(books) { b in
                                NavigationLink(value: b.id) { LibraryCard(store: store, book: b) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                } else if store.libraryError == nil {
                    LazyVGrid(columns: cols, spacing: Space.xl) {
                        ForEach(0..<4, id: \.self) { _ in
                            VStack(alignment: .leading, spacing: Space.s) {
                                RoundedRectangle(cornerRadius: 6).fill(Palette.surface2).aspectRatio(2 / 3, contentMode: .fit)
                                Placeholder(width: 110)
                            }
                        }
                    }
                }
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .refreshable { await store.loadLibrary() }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Int.self) { BookDetailView(store: store, seriesId: $0) }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { manageOpen = true } label: { Image(systemName: "internaldrive") }
                    .accessibilityLabel("Books saved on this phone")
            }
        }
        .sheet(isPresented: $manageOpen) { OnPhoneSheet(store: store) }
    }
}

struct LibraryCard: View {
    @ObservedObject var store: BooksStore
    let book: BSeries
    @Environment(\.appAccent) private var accent

    var body: some View {
        let p = store.progress[book.id]
        VStack(alignment: .leading, spacing: Space.s) {
            BookCover(store: store, path: "api/covers/series/\(book.id)")
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(alignment: .bottom) {
                    if let p, p > 0 {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.black.opacity(0.55))
                                Rectangle().fill(p >= 1 ? Palette.ok : accent).frame(width: g.size.width * p)
                            }
                        }
                        .frame(height: 4)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            Text(book.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(subtitle(p)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
        }
    }

    private func subtitle(_ p: Double?) -> String {
        if let p, p >= 1 { return "Finished" }
        let n = book.pages ?? 0
        if let p, p > 0 {
            let pct = "\(Int((p * 100).rounded()))%"
            return n > 0 ? "\(BooksPages.read(p, of: n, kavita: book.pagesRead))/\(n) pages · \(pct)" : "\(pct) read"
        }
        if n > 0 { return "\(n) pages" }
        return " "
    }
}

struct OnPhoneSheet: View {
    @ObservedObject var store: BooksStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    let total = store.onPhone.values.reduce(0, +)
                    LabeledContent("Books saved", value: "\(store.onPhone.count)")
                    LabeledContent("Space used", value: BFmt.size(total))
                } footer: {
                    Text("A book is saved on the phone the first time you open it, so it opens instantly and reads offline. Your place is kept on the server either way.")
                }
                Section {
                    Button("Remove all saved copies", role: .destructive) { confirm = true }
                        .disabled(store.onPhone.isEmpty)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("On this phone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
            .confirmationDialog("Remove the saved copies?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Remove from this phone", role: .destructive) { store.removeAllCopies() }
            } message: { Text("The books stay in your library and download again when you open them.") }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Book page

struct ReaderLaunch: Identifiable { let id = UUID(); let book: BookFile; let file: URL; let start: BProgress? }

struct BookDetailView: View {
    @ObservedObject var store: BooksStore
    let seriesId: Int
    @Environment(\.appAccent) private var accent
    @State private var detail: BDetail?
    @State private var extra: BExtra?
    @State private var error: String?
    @State private var fetching: Double?
    @State private var fetchingVolume: Int?
    @State private var saving: Double?
    @State private var reader: ReaderLaunch?
    @State private var confirmReset = false
    @State private var shareURL: URL?

    init(store: BooksStore, seriesId: Int) {
        self.store = store
        self.seriesId = seriesId
        // Opened before: draw it at once; load() below refreshes it in place.
        _detail = State(initialValue: store.cachedDetail(seriesId))
        _extra = State(initialValue: ScreenMemo.get("books.extra.\(seriesId)"))
    }

    var body: some View {
        ScrollView {
            if let d = detail { content(d) }
            else if let error {
                Banner(tone: .bad, text: error) {
                    Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                }.padding(Space.l)
            } else {
                VStack(spacing: Space.l) {
                    RoundedRectangle(cornerRadius: 6).fill(Palette.surface2).frame(width: 150, height: 225)
                    Placeholder(width: 200, height: 20)
                    Placeholder(width: 140)
                }
                .frame(maxWidth: .infinity).padding(.top, Space.xl)
            }
        }
        .background(Palette.bg)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .fullScreenCover(item: $reader) { r in
            BookReader(store: store, book: r.book, file: r.file, start: r.start) { reader = nil }
                .environment(\.appAccent, accent)
        }
        .sheet(item: Binding(get: { shareURL.map { ShareItem(url: $0) } }, set: { shareURL = $0?.url })) { item in
            ShareSheet(urls: [item.url])
        }
    }

    private func load() async {
        error = nil
        do {
            let d = try await store.detail(seriesId)
            if detail == nil { withAnimation(Motion.standard) { detail = d } } else { detail = d }
            if let x = await store.extra(seriesId) {
                extra = x
                ScreenMemo.set("books.extra.\(seriesId)", x)
            }
            if Demo.isOn, Demo.screen == "books.reader", let b = d.book { await open(b) }
        } catch is CancellationError {
        } catch APIError.server(404, _) {
            detail = nil
            error = "This book isn't in the library any more."
        } catch {
            if detail == nil { self.error = error.localizedDescription }   // keep showing the saved page
        }
    }

    @ViewBuilder private func content(_ d: BDetail) -> some View {
        let book = d.book
        let p = store.progress[seriesId]
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .top, spacing: Space.l) {
                BookCover(store: store, path: "api/covers/series/\(seriesId)").frame(width: 120, height: 180)
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(d.series.title).font(Type_.title).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
                    if let by = d.byline { Text(by).font(Type_.callout).foregroundStyle(Palette.text2) }
                    FlowPills(items: pills(d, book))
                }
            }

            if let book {
                VStack(alignment: .leading, spacing: Space.m) {
                    if let p, p > 0 {
                        HStack {
                            Text(p >= 1 ? "Finished" : "\(Int((p * 100).rounded()))% read").font(Type_.callout.weight(.medium))
                                .foregroundStyle(Palette.text)
                            Spacer()
                            Button("Start over") { confirmReset = true }.font(Type_.callout).foregroundStyle(Palette.text2)
                        }
                        ProgressView(value: min(p, 1)).tint(p >= 1 ? Palette.ok : accent)
                        if let n = d.series.pages, n > 0 {
                            Text("\(BooksPages.read(p, of: n, kavita: d.series.pagesRead)) / \(n) pages")
                                .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                        }
                    }
                    if book.kind == .other {
                        Banner(tone: .info, text: "SakuBooks can't show \(book.formatName) files. Save it to Files to open it in another app.")
                    }
                    Button { Task { await open(book) } } label: {
                        if let f = fetching, fetchingVolume == book.volumeId {
                            HStack(spacing: Space.s) {
                                ProgressView().tint(Palette.bg)
                                Text(f > 0 ? "Downloading \(Int(f * 100))%" : "Getting the book…")
                            }
                        } else {
                            Text(book.kind == .other ? "Save to Files" : ((p ?? 0) > 0 && (p ?? 0) < 1 ? "Continue reading" : "Read"))
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(fetching != nil || saving != nil)
                    if book.kind != .other, store.localCopy(book) == nil {
                        // The PWA's "Download" button: the book file itself, to keep or open elsewhere.
                        Button { Task { await saveCopy(book) } } label: {
                            if let f = saving {
                                HStack(spacing: Space.s) {
                                    ProgressView().tint(Palette.text3)
                                    Text(f > 0 ? "Downloading \(Int(f * 100))%" : "Getting the file…")
                                }
                            } else {
                                Label("Download", systemImage: "arrow.down.to.line")
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(fetching != nil || saving != nil)
                    }
                    if store.localCopy(book) != nil {
                        HStack(spacing: Space.m) {
                            Label("Saved on this phone", systemImage: "checkmark.circle").font(Type_.caption).foregroundStyle(Palette.text3)
                            Spacer()
                            Button("Share") { shareURL = store.localCopy(book) }.font(Type_.callout)
                            Button("Remove") { store.removeCopy(book) }.font(Type_.callout).foregroundStyle(Palette.text2)
                        }
                    }
                }
                .confirmationDialog("Start this book over?", isPresented: $confirmReset, titleVisibility: .visible) {
                    Button("Start over", role: .destructive) { Task { _ = await store.resetPosition(book) } }
                } message: { Text("This resets all reading progress for \u{201C}\(book.title)\u{201D} back to the beginning, here and in Kavita. This can't be undone.") }
            } else {
                Banner(tone: .warn, text: "Kavita hasn't finished adding this book's file yet. Try again in a minute.")
            }

            if let s = d.metadata?.summary.map(BFmt.plain), !s.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel(text: "About")
                    Text(s).font(Type_.body).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            let topics = (d.metadata?.genres ?? []).map(\.title) + (d.metadata?.tags ?? []).map(\.title)
                + (extra?.subjects ?? []).flatMap { $0.components(separatedBy: "; ") }
            if !topics.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel(text: "Subjects")
                    FlowPills(items: Self.unique(topics, limit: 12))
                }
            }
            if !d.volumes.isEmpty { files(d) }
        }
        .padding(Space.l)
    }

    /// Every file of the book, each with its own Read, as the PWA's "Files" list.
    @ViewBuilder private func files(_ d: BDetail) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(text: "Files")
            ForEach(d.volumes, id: \.id) { v in
                let f = d.file(in: v)
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(v.label).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                        Text(fileMeta(v, f)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let f {
                        Button { Task { await open(f) } } label: {
                            if fetchingVolume == v.id, let p = fetching {
                                Text(p > 0 ? "\(Int(p * 100))%" : "…").monospacedDigit()
                            } else {
                                Text(f.kind == .other ? "Save" : "Read")
                            }
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(fetching != nil || saving != nil)
                    }
                }
                .padding(Space.m)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
        }
    }

    private func fileMeta(_ v: BVolume, _ f: BookFile?) -> String {
        var parts: [String] = ["\(v.pages ?? f?.pages ?? 0) pages"]
        if let f {
            parts.append(f.formatName)
            if f.bytes > 0 { parts.append(BFmt.size(f.bytes)) }
            if store.localCopy(f) != nil { parts.append("On this phone") }
        } else {
            parts.append("Not ready yet")
        }
        return parts.joined(separator: " · ")
    }

    static func unique(_ xs: [String], limit: Int) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for x in xs.map({ $0.trimmingCharacters(in: .whitespaces) }) where !x.isEmpty && !seen.contains(x.lowercased()) {
            seen.insert(x.lowercased()); out.append(x)
            if out.count == limit { break }
        }
        return out
    }

    private func pills(_ d: BDetail, _ b: BookFile?) -> [String] {
        var out: [String] = []
        if let b { out.append(b.formatName) }
        if let y = d.metadata?.releaseYear, y > 0 { out.append(String(y)) } else if let y = extra?.year { out.append(y) }
        if let n = d.series.pages, n > 0 { out.append("\(n) pages") }
        if let b, b.bytes > 0 { out.append(BFmt.size(b.bytes)) }
        if let e = extra?.edition { out.append(e) }
        if let i = extra?.isbn { out.append("ISBN \(i)") }
        return out
    }

    private func open(_ b: BookFile) async {
        guard fetching == nil, saving == nil else { return }
        fetching = 0
        fetchingVolume = b.volumeId
        defer { fetching = nil; fetchingVolume = nil }
        do {
            async let pos = store.position(b)
            let url = try await store.fetch(b) { f in fetching = f }
            let start = await pos
            if b.kind == .other { shareURL = url; return }
            reader = ReaderLaunch(book: b, file: url, start: start)
        } catch {
            store.report(error)
        }
    }

    /// Fetches the file (kept on the phone, so reading later is instant) and offers it to Files or another app.
    private func saveCopy(_ b: BookFile) async {
        guard fetching == nil, saving == nil else { return }
        saving = 0
        defer { saving = nil }
        do {
            let url = try await store.fetch(b) { f in saving = f }
            shareURL = url
        } catch {
            store.report(error)
        }
    }
}

/// Pages read for a progress bar label: Kavita's own count when it has one, else from the saved progression.
enum BooksPages {
    static func read(_ p: Double, of n: Int, kavita: Int?) -> Int {
        let fromProgress = Int((min(max(p, 0), 1) * Double(n)).rounded())
        guard let k = kavita, k > 0 else { return fromProgress }
        return abs(Double(k) / Double(n) - p) < 0.02 ? min(k, n) : fromProgress
    }
}

struct ShareItem: Identifiable { let url: URL; var id: String { url.path } }

/// Wrapping row of small pills.
struct FlowPills: View {
    let items: [String]
    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { Pill(text: $0) }
        }
    }
}

// MARK: - Find

struct FindView: View {
    @ObservedObject var store: BooksStore
    let goHome: () -> Void
    let showDownloads: () -> Void
    @State private var query = ""
    @State private var busy = false
    @State private var outcome: BooksStore.SearchOutcome?
    @State private var error: String?
    @State private var picked: BFound?
    @State private var debounce: Task<Void, Never>?
    @State private var queued: String?
    @State private var lastRun = ""
    @FocusState private var focused: Bool

    init(store: BooksStore, goHome: @escaping () -> Void, showDownloads: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        self.showDownloads = showDownloads
        // The last search stays on screen when coming back to SakuBooks.
        _query = State(initialValue: store.findQuery)
        _outcome = State(initialValue: store.findOutcome)
        _lastRun = State(initialValue: store.findOutcome == nil ? "" : store.findQuery)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(spacing: Space.s) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Palette.text3)
                    TextField("", text: $query, prompt: Text("Title, author or ISBN").foregroundColor(Palette.text3))
                        .foregroundStyle(Palette.text)
                        .focused($focused)
                        .submitLabel(.search)
                        .onSubmit(go)
                        .autocorrectionDisabled()
                    if busy { ProgressView().controlSize(.small).tint(Palette.text3) }
                }
                .padding(.horizontal, Space.m)
                .frame(height: 48)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))

                if let error { Banner(tone: .bad, text: error) }
                if busy {
                    Text("Searching… a search can take up to half a minute.").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                switch outcome {
                case .found(let rows):
                    Text("\(rows.count) book\(rows.count == 1 ? "" : "s") found").font(Type_.caption).foregroundStyle(Palette.text3)
                    VStack(spacing: 0) {
                        ForEach(rows) { r in
                            Button { picked = r } label: { FoundRow(store: store, found: r) }.buttonStyle(RowPressStyle())
                            if r.id != rows.last?.id { Divider().overlay(Palette.line).padding(.leading, 72) }
                        }
                    }
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                case .nothing:
                    EmptyNote(text: "Nothing found for that. Try fewer words, or the author's surname.")
                case .stalled:
                    Banner(tone: .warn, text: "The book search service isn't answering right now. Give it a couple of minutes, then try again.")
                case .none:
                    if !busy {
                        EmptyNote(text: "Search Open Library, pick an edition, then choose a copy to download into your library.")
                    }
                }
            }
            .padding(Space.l)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .navigationTitle("Find books")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .sheet(item: $picked) { b in ReleasesSheet(store: store, found: b, showDownloads: showDownloads) }
        .onChange(of: query) { _, v in
            // As in the PWA: searches by itself once 3+ characters sit still for 0.6 s.
            debounce?.cancel()
            let q = v.trimmingCharacters(in: .whitespaces)
            guard q.count >= 3 else { return }
            debounce = Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard !Task.isCancelled else { return }
                run(q, typed: true)
            }
        }
        .task {
            guard Demo.isOn, outcome == nil, Demo.screen == "books.find" || Demo.screen == "books.releases" else { return }
            query = "Lantern"; go()
        }
    }

    private func go() {
        debounce?.cancel()
        focused = false
        run(query.trimmingCharacters(in: .whitespaces), typed: false)
    }

    /// One search at a time (Shelfmark has a single worker); a newer query waits and runs when the current one ends.
    private func run(_ q: String, typed: Bool) {
        guard q.count >= 2 else { return }
        if typed, q == lastRun, outcome != nil || busy { return }
        if busy { if q != lastRun { queued = q }; return }
        busy = true; error = nil; lastRun = q
        Task {
            do {
                let o = try await store.search(q)
                withAnimation(Motion.standard) { outcome = o }
                store.findQuery = q
                store.findOutcome = o
                if Demo.isOn, Demo.screen == "books.releases", case .found(let rows) = o { picked = rows.first }
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
            if let next = queued {
                queued = nil
                if next != q { run(next, typed: true) }
            }
        }
    }
}

struct FoundRow: View {
    let store: BooksStore
    let found: BFound
    var body: some View {
        HStack(spacing: Space.m) {
            BookCover(store: store, path: BooksStore.shelfmarkCoverPath(found.cover_url)).frame(width: 44, height: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(found.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                let who = (found.authors ?? []).prefix(2).joined(separator: ", ")
                let line = [who.isEmpty ? nil : who, found.publish_year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
                if !line.isEmpty { Text(line).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1) }
                let genres = Array((found.genres ?? []).filter { !$0.isEmpty }.prefix(2))
                if !genres.isEmpty {
                    HStack(spacing: 6) { ForEach(genres, id: \.self) { Pill(text: $0) } }.padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .contentShape(Rectangle())
    }
}

struct ReleasesSheet: View {
    @ObservedObject var store: BooksStore
    let found: BFound
    let showDownloads: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [BRelease]?
    @State private var error: String?
    @State private var confirm: BRelease?
    @State private var sending: String?

    init(store: BooksStore, found: BFound, showDownloads: @escaping () -> Void) {
        self.store = store
        self.found = found
        self.showDownloads = showDownloads
        _rows = State(initialValue: ScreenMemo.get(Self.memoKey(found)))   // looked up before: show at once
    }
    private static func memoKey(_ f: BFound) -> String { "books.releases.\(f.provider).\(f.provider_id)" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(found.title).font(Type_.headline).foregroundStyle(Palette.text)
                        if let a = found.authors?.first { Text(a).font(Type_.callout).foregroundStyle(Palette.text2) }
                    }
                    if let error {
                        Banner(tone: .bad, text: error) {
                            Button("Retry") { Task { await load() } }.buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                    } else if let rows {
                        if rows.isEmpty {
                            EmptyNote(text: "No downloadable copies were found for this edition. Try another edition from the results.")
                        } else {
                            SectionLabel(text: "\(rows.count) cop\(rows.count == 1 ? "y" : "ies") found")
                            ForEach(rows) { r in releaseRow(r) }
                        }
                    } else {
                        HStack(spacing: Space.m) {
                            ProgressView().tint(Palette.text3)
                            Text("Looking for copies… this can take up to a minute.").font(Type_.callout).foregroundStyle(Palette.text3)
                        }
                    }
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle("Copies")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close") { dismiss() } } }
            .task { await load() }
            .alert("Download this copy?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                   presenting: confirm) { r in
                Button("Download") { Task { await send(r) } }
                Button("Cancel", role: .cancel) {}
            } message: { r in
                Text("\(r.title ?? found.title)\n\n\((r.format ?? "file").uppercased())\(r.size.map { ", \($0)" } ?? ""). The server fetches it from LibGen, Anna's Archive or Z-Library and adds it to your library. Books can only be removed later in Calibre-Web.")
            }
        }
        .presentationDetents([.large])
    }

    private func releaseRow(_ r: BRelease) -> some View {
        let fmt = (r.format ?? "?").uppercased()
        let tone: Tone = fmt == "EPUB" ? .ok : (fmt == "PDF" ? .info : .neutral)
        return HStack(alignment: .center, spacing: Space.m) {
            Pill(text: fmt, tone: tone).frame(width: 56, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                Text(r.title ?? found.title).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                let meta = [r.size, r.language?.uppercased(), r.origin].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty { Text(meta).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { confirm = r } label: {
                if sending == r.id { ProgressView().controlSize(.small) } else { Text("Get") }
            }
            .buttonStyle(SecondaryButtonStyle(compact: true))
            .disabled(sending != nil)
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private func load() async {
        error = nil
        do {
            let r = try await store.releases(found)
            withAnimation(Motion.standard) { rows = r }
            ScreenMemo.set(Self.memoKey(found), r)
        }
        catch is CancellationError {}
        catch { if rows == nil { self.error = error.localizedDescription } }
    }

    private func send(_ r: BRelease) async {
        sending = r.id
        let ok = await store.requestDownload(r)
        sending = nil
        if ok { dismiss(); showDownloads() }
    }
}

// MARK: - Downloads

struct BooksDownloads: View {
    @ObservedObject var store: BooksStore
    let goHome: () -> Void
    @State private var confirmCancel: BTask?
    @State private var confirmRetry: BTask?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let e = store.tasksError { Banner(tone: .bad, text: e) }
                let active = store.tasks.filter(\.active)
                let failed = store.tasks.filter { $0.bucket == "error" }
                let done = store.tasks.filter { $0.bucket == "complete" }
                let cancelled = store.tasks.filter { $0.bucket == "cancelled" }
                if store.tasks.isEmpty && store.tasksError == nil {
                    EmptyNote(text: "Nothing downloading. Books you get from Find show up here while they download.")
                }
                group("Downloading", active)
                group("Failed", failed)
                group("Added", done)
                group("Cancelled", cancelled)
            }
            .padding(Space.l)
        }
        .background(Palette.bg)
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .refreshable { await store.refreshTasks() }
        .task {
            while !Task.isCancelled {
                await store.refreshTasks()
                let wait: UInt64 = store.tasks.contains(where: \.active) ? 3 : 12
                try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            }
        }
        .confirmationDialog("Cancel this download?", isPresented: Binding(get: { confirmCancel != nil }, set: { if !$0 { confirmCancel = nil } }),
                            titleVisibility: .visible, presenting: confirmCancel) { t in
            Button("Cancel download", role: .destructive) { Task { await store.cancel(t) } }
            Button("Keep downloading", role: .cancel) {}
        }
        .confirmationDialog("Try this download again?", isPresented: Binding(get: { confirmRetry != nil }, set: { if !$0 { confirmRetry = nil } }),
                            titleVisibility: .visible, presenting: confirmRetry) { t in
            Button("Try again") { Task { await store.retry(t) } }
        } message: { _ in Text("The server fetches it again from the download sources.") }
    }

    @ViewBuilder private func group(_ title: String, _ rows: [BTaskRow]) -> some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: title)
                ForEach(rows) { r in row(r) }
            }
        }
    }

    private func row(_ r: BTaskRow) -> some View {
        let t = r.task
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title ?? "Book").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                    let meta = [t.author, t.format?.uppercased(), t.size, t.source_display_name].compactMap { $0 }
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    if !meta.isEmpty { Text(meta).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if r.active {
                    Button("Cancel") { confirmCancel = t }.font(Type_.callout).foregroundStyle(Palette.text2)
                } else if r.bucket == "error" || r.bucket == "cancelled" {
                    Button("Retry") { confirmRetry = t }.buttonStyle(SecondaryButtonStyle(compact: true))
                } else if r.bucket == "complete" {
                    Image(systemName: "checkmark").foregroundStyle(Palette.ok)
                }
            }
            if r.active {
                ProgressView(value: min(max((t.progress ?? 0) / 100, 0), 1))
                Text(statusLine(r)).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
            } else if r.bucket == "error", let m = t.status_message, !m.isEmpty {
                Text(m).font(Type_.caption).foregroundStyle(Palette.bad).lineLimit(3)
            } else if r.bucket == "complete" {
                Text("In your library within a minute or two.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        .padding(Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    private func statusLine(_ r: BTaskRow) -> String {
        if let m = r.task.status_message, !m.isEmpty { return m }
        switch r.bucket {
        case "queued": return "Waiting to start"
        case "resolving", "locating": return "Finding a working source"
        default: return "\(Int(r.task.progress ?? 0))%"
        }
    }
}
