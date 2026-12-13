import SwiftUI

enum MusicRoute: Hashable {
    case artist(String), album(String), tracked, health, lyrics, playlist(String), tracker(Int)
}
enum MusicTab: Hashable { case search, explore, library, playlists, downloads }

private struct MusicNavKey: EnvironmentKey { static let defaultValue: (MusicRoute) -> Void = { _ in } }
extension EnvironmentValues {
    /// Push a page on the current tab's stack (used from context menus, where links don't work).
    var musicNavigate: (MusicRoute) -> Void {
        get { self[MusicNavKey.self] }
        set { self[MusicNavKey.self] = newValue }
    }
}

// MARK: - Root

struct MusicRoot: View {
    let goHome: () -> Void
    @StateObject private var store = AppStores.shared.music
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if store.gate == .open {
                MusicTabs(store: store, goHome: goHome)
            } else {
                NavigationStack {
                    Group {
                        switch store.gate {
                        case .enterPin: PinEntry(appName: "SakuMusic", creating: false) { await store.submitPin($0, creating: false) }
                        case .createPin: PinEntry(appName: "SakuMusic", creating: true) { await store.submitPin($0, creating: true) }
                        case .unreachable(let m): UnreachableView(appName: "SakuMusic", message: m) { Task { await store.start() } }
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
            if p == .active, store.gate.needsRetry { Task { await store.start() } }
            if p == .background { store.preview.stop() }
        }
        .onDisappear { store.preview.stop() }
    }
}

struct MusicTabs: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    @State private var tab: MusicTab
    @State private var paths: [MusicTab: [MusicRoute]]
    @Environment(\.appAccent) private var accent

    init(store: MusicStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        _tab = State(initialValue: store.uiTab)          // back where you were
        _paths = State(initialValue: store.uiPaths)
    }

    var body: some View {
        TabView(selection: $tab) {
            stack(.search) { MusicSearch(store: store, goHome: goHome) }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(MusicTab.search)
            stack(.explore) { MusicExplore(store: store, goHome: goHome) }
                .tabItem { Label("Explore", systemImage: "sparkles") }.tag(MusicTab.explore)
            stack(.library) { MusicLibrary(store: store, goHome: goHome) }
                .tabItem { Label("Library", systemImage: "music.note.house") }.tag(MusicTab.library)
                .badge(store.openReviews ?? 0)
            stack(.playlists) { MusicPlaylists(store: store, goHome: goHome) }
                .tabItem { Label("Playlists", systemImage: "music.note.list") }.tag(MusicTab.playlists)
            stack(.downloads) { MusicDownloads(store: store, goHome: goHome) { open(.library, [.health]) } }
                .tabItem { Label("Queue", systemImage: "arrow.down.circle") }.tag(MusicTab.downloads)
                .badge(store.queue.filter { $0.status == "downloading" || $0.status == "pending" }.count)
        }
        .tint(accent)
        .overlay(alignment: .bottom) {
            VStack(spacing: Space.s) {
                LyricsPill(store: store) { open(.library, [.lyrics]) }
                PreviewBar(store: store, preview: store.preview)
            }
            .padding(.bottom, 54)
            .animation(Motion.standard, value: store.lyricsJob?.isRunning == true)
        }
        // Live queue: the same event stream the website keeps open on every page.
        .task { await store.streamQueue() }
        // The lyrics pill follows a server-side job from any screen (website: 4 s while running, 60 s idle).
        .task {
            while !Task.isCancelled {
                let j = await store.pollLyricsJob()
                try? await Task.sleep(nanoseconds: j?.isRunning == true ? 4_000_000_000 : 60_000_000_000)
            }
        }
        .onChange(of: tab) { _, t in store.uiTab = t }
        .onChange(of: paths) { _, p in store.uiPaths = p }
        .onAppear {
            guard Demo.isOn, let s = Demo.screen else { return }
            switch s {
            case "music.explore", "music.explore.genre": tab = .explore
            case "music.album": open(.explore, [.album("dz_album_71")])
            case "music.downloads": tab = .downloads
            case "music.health", "music.review", "music.dupes": open(.library, [.health])
            case "music.library", "music.library.tracks", "music.library.album": tab = .library
            case "music.lyrics": open(.library, [.lyrics])
            case "music.playlists", "music.import", "music.import.live": tab = .playlists
            case "music.playlist", "music.playlist.select", "music.playlist.merge": open(.playlists, [.playlist("pl_road")])
            case "music.tracker", "music.tracker.activity", "music.tracker.settings": open(.playlists, [.tracker(1)])
            default: break
            }
        }
    }

    private func open(_ t: MusicTab, _ path: [MusicRoute]) {
        paths[t] = path
        tab = t
    }

    private func stack<V: View>(_ t: MusicTab, @ViewBuilder _ v: () -> V) -> some View {
        NavigationStack(path: Binding(get: { paths[t] ?? [] }, set: { paths[t] = $0 })) {
            v().navigationDestination(for: MusicRoute.self) { r in
                switch r {
                case .artist(let id): ArtistPage(store: store, artistId: id)
                case .album(let id): AlbumPage(store: store, albumId: id)
                case .tracked: TrackedArtists(store: store)
                case .health: MusicHealth(store: store)
                case .lyrics: LyricsManager(store: store)
                case .playlist(let key): PlaylistPage(store: store, key: key)
                case .tracker(let id): TrackerPage(store: store, trackerId: id)
                }
            }
        }
        .environment(\.musicNavigate) { r in paths[t, default: []].append(r) }
    }
}

// MARK: - Shared pieces

struct Artwork: View {
    let url: URL?
    var size: CGFloat = 48
    var round = false
    var body: some View {
        CachedAsyncImage(url: url, transaction: Transaction(animation: Motion.quick)) { phase in
            if let i = phase.image { i.resizable().scaledToFill() } else { Palette.surface3 }
        }
        .frame(width: size, height: size)
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: size > 100 ? Radius.m : 6, style: .continuous)))
    }
}

struct DownloadButton: View {
    @ObservedObject var store: MusicStore
    let track: MTrack
    @State private var busy = false
    @Environment(\.appAccent) private var accent

    var body: some View {
        let st = store.state(track)
        Button {
            guard st == .available, !busy else { return }
            busy = true
            Task { await store.download(track); busy = false }
        } label: {
            Group {
                if busy { ProgressView().controlSize(.small).tint(Palette.text2) }
                else {
                    switch st {
                    case .owned: Image(systemName: "checkmark").foregroundStyle(accent)
                    case .queued: Image(systemName: "clock").foregroundStyle(Palette.text3)
                    case .available: Image(systemName: "arrow.down").foregroundStyle(Palette.text)
                    }
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .frame(width: 40, height: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(st != .available)
        .accessibilityLabel(st == .owned ? "In your library" : st == .queued ? "In the download queue" : "Download")
    }
}

struct TrackRow: View {
    @ObservedObject var store: MusicStore
    @ObservedObject var preview: PreviewPlayer
    let track: MTrack
    var number: Int? = nil
    var showArt = true
    @Environment(\.appAccent) private var accent

    @Environment(\.musicNavigate) private var navigate
    @State private var details = false

    init(store: MusicStore, track: MTrack, number: Int? = nil, showArt: Bool = true) {
        _store = ObservedObject(wrappedValue: store)
        _preview = ObservedObject(wrappedValue: store.preview)
        self.track = track; self.number = number; self.showArt = showArt
    }

    var body: some View {
        let isCurrent = preview.current?.id == track.id
        HStack(spacing: Space.m) {
            if let number {
                Text("\(number)").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 22)
            }
            if showArt {
                ZStack {
                    Artwork(url: track.art, size: 48)
                    if isCurrent {
                        RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.45)).frame(width: 48, height: 48)
                        Image(systemName: preview.playing ? "pause.fill" : "play.fill").foregroundStyle(.white)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(track.displayTitle).font(Type_.callout.weight(.medium))
                        .foregroundStyle(isCurrent ? accent : Palette.text).lineLimit(1)
                    if track.explicit == true {
                        Text("E").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.bg)
                            .frame(width: 14, height: 14).background(Palette.text3, in: RoundedRectangle(cornerRadius: 3))
                    }
                }
                Text([track.artistLine, track.album?.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            Text(MFmt.duration(ms: track.duration_ms)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            DownloadButton(store: store, track: track)
        }
        .padding(.horizontal, Space.l).padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture { store.preview.toggle(track) }
        .contextMenu {
            Button { store.preview.toggle(track) } label: { Label(isCurrent && preview.playing ? "Pause preview" : "Play preview", systemImage: "play") }
            Button { details = true } label: { Label("Song details and lyrics", systemImage: "text.quote") }
            if let a = track.artists?.first, let id = a.routeId {
                Button { navigate(.artist(id)) } label: { Label("Go to \(a.name ?? "artist")", systemImage: "person") }
            }
            if let al = track.album?.id?.value, al.hasPrefix("dz_album") {
                Button { navigate(.album(al)) } label: { Label("Go to album", systemImage: "square.stack") }
            }
        }
        .task {
            guard Demo.isOn, Demo.screen == "music.track", track.id == "dz_1001", number == nil, !details else { return }
            try? await Task.sleep(nanoseconds: 700_000_000)
            details = true
        }
        .sheet(isPresented: $details) {
            TrackDetailSheet(store: store, track: track) { r in
                // Let the sheet finish closing before the page is pushed.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { navigate(r) }
            }
        }
    }
}

struct AlbumCard: View {
    let album: MAlbumSummary
    var width: CGFloat = 140
    @Environment(\.appAccent) private var accent
    var body: some View {
        NavigationLink(value: MusicRoute.album(album.id)) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Artwork(url: album.art, size: width)
                    if album.fullyOwned == true || album.inLibrary == true {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.bg)
                            .frame(width: 20, height: 20).background(Palette.ok, in: Circle()).padding(6)
                    } else if album._new == true {
                        Text("NEW").font(Type_.micro).foregroundStyle(Palette.bg)
                            .padding(.horizontal, 6).frame(height: 18).background(Palette.warn, in: Capsule()).padding(6)
                    }
                }
                Text(album.name ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text([album.artistLine, album.year].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                if album._daysAgo != nil || album._tracked == true {
                    // Release radar: how fresh it is, and whether it's from an artist you track.
                    HStack(spacing: 6) {
                        if album._tracked == true { Text("Tracked").font(Type_.micro.weight(.bold)).foregroundStyle(accent) }
                        Text(MFmt2.relDays(album._daysAgo)).font(Type_.micro).foregroundStyle(Palette.text3)
                    }
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}

struct MusicSection<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(title).font(Type_.title).foregroundStyle(Palette.text)
                Spacer()
                trailing
            }
            .padding(.horizontal, Space.l)
            content
        }
    }
}

struct PreviewBar: View {
    @ObservedObject var store: MusicStore
    @ObservedObject var preview: PreviewPlayer
    @Environment(\.appAccent) private var accent

    var body: some View {
        Group {
            if let t = preview.current {
                VStack(spacing: 0) {
                    HStack(spacing: Space.m) {
                        Artwork(url: t.art, size: 40)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.displayTitle).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                            Text("Preview · \(t.artistLine)").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Button { preview.toggle(t) } label: {
                            Group {
                                if preview.loading { ProgressView().tint(Palette.text) }
                                else { Image(systemName: preview.playing ? "pause.fill" : "play.fill") }
                            }
                            .font(.system(size: 17)).foregroundStyle(Palette.text).frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(preview.playing ? "Pause" : "Play")
                        DownloadButton(store: store, track: t)
                        Button { withAnimation(Motion.standard) { preview.stop() } } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text2)
                                .frame(width: 32, height: 40)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close preview")
                    }
                    .padding(.horizontal, Space.m).padding(.vertical, Space.s)
                    GeometryReader { g in
                        // Tap or drag anywhere on the line to jump (the line is thin; the hit area is not).
                        ZStack(alignment: .bottomLeading) {
                            Rectangle().fill(Palette.line).frame(height: 3)
                            Rectangle().fill(accent).frame(width: g.size.width * min(preview.position / max(preview.duration, 1), 1), height: 3)
                        }
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            guard g.size.width > 0 else { return }
                            preview.seek(to: Double(v.location.x / g.size.width) * preview.duration)
                        })
                    }
                    .frame(height: 16)
                    .accessibilityLabel("Preview position")
                }
                .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
                .padding(.horizontal, Space.s)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.standard, value: preview.current?.id)
    }
}

// MARK: - Search

struct MusicSearch: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    @State private var query: String
    @State private var result: MSearch?
    @State private var genre: MGenre?

    init(store: MusicStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        _query = State(initialValue: store.searchQuery)    // the last search, as it was
        _result = State(initialValue: store.searchResult)
        _genre = State(initialValue: store.searchGenre)
    }
    @State private var loading = false
    @State private var error: String?
    @State private var genreOpen = false

    private static let chips = ["Hip-Hop", "Pop", "R&B", "Rock", "Electronic", "Jazz", "Lo-Fi", "K-Pop", "Classical"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    VStack(alignment: .leading, spacing: Space.m) {
                        SectionLabel(text: "Browse")
                        FlowLayout(spacing: 8) {
                            ForEach(Self.chips, id: \.self) { c in
                                Button { query = c } label: { ChipLabel(text: c, on: false) }.buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, Space.l)
                } else if let error {
                    Banner(tone: .bad, text: error).padding(.horizontal, Space.l)
                } else if let r = result {
                    results(r)
                } else if loading {
                    VStack(spacing: Space.m) { ForEach(0..<6, id: \.self) { _ in LoadingRow() } }
                }
            }
            .padding(.top, Space.s)
            .padding(.bottom, 110)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Palette.bg)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artist, album, song")
        .navigationTitle("SakuMusic")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task(id: query) { await run() }
        .sheet(isPresented: $genreOpen) { if let genre { GenreSheet(store: store, genre: genre) } }
        .onAppear { if Demo.isOn, query.isEmpty, Demo.screen == "music" || Demo.screen == "music.search" || Demo.screen == "music.track" || Demo.screen == "music.lyrics.pill" { query = "Lantern" } }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else {
            result = nil; genre = nil; error = nil
            store.searchQuery = ""; store.searchResult = nil; store.searchGenre = nil
            return
        }
        // Coming back to the tab: the results for this query are already on screen.
        if q == store.searchQuery.trimmingCharacters(in: .whitespaces), result != nil { return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        loading = true; error = nil
        do {
            let (r, g) = try await store.search(q)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { result = r; genre = g?.match == true ? g : nil }
            store.searchQuery = query; store.searchResult = r; store.searchGenre = genre
        } catch is CancellationError {
        } catch let e { error = e.localizedDescription }
        loading = false
    }

    @ViewBuilder private func results(_ r: MSearch) -> some View {
        let tracks = r.tracks?.items ?? []
        let albums = r.albums?.items ?? []
        if tracks.isEmpty && albums.isEmpty && (r.artists?.items ?? []).isEmpty {
            EmptyNote(text: "No results found").padding(.horizontal, Space.l)
        }
        if let g = genre, let name = g.genre {
            Button { genreOpen = true } label: {
                Card {
                    SectionLabel(text: "Genre")
                    Text(name).font(Type_.title).foregroundStyle(Palette.text)
                    Text(g.total.map { "\($0.formatted()) trending tracks" } ?? "Trending now").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            .buttonStyle(.plain).padding(.horizontal, Space.l)
        } else if let a = Self.topArtist(r, query) {
            NavigationLink(value: MusicRoute.artist(a.id)) {
                HStack(spacing: Space.l) {
                    Artwork(url: a.image, size: 72, round: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Artist").font(Type_.label).foregroundStyle(Palette.text3)
                        Text(a.name ?? "").font(Type_.title).foregroundStyle(Palette.text)
                        Text(MFmt.followers(a.followers?.total)).font(Type_.caption).foregroundStyle(Palette.text3)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Palette.text3)
                }
                .padding(Space.l)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
            }
            .buttonStyle(.plain).padding(.horizontal, Space.l)
        }
        if !tracks.isEmpty {
            MusicSection(title: "Songs") {
                VStack(spacing: 0) { ForEach(tracks.prefix(5)) { TrackRow(store: store, track: $0) } }
            }
        }
        if !albums.isEmpty {
            MusicSection(title: "Albums") {
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: Space.m) { ForEach(albums) { AlbumCard(album: $0) } }
                        .padding(.horizontal, Space.l)
                }
                .scrollIndicators(.hidden)
            }
        }
        if tracks.count > 5 {
            MusicSection(title: "More songs") {
                VStack(spacing: 0) { ForEach(tracks.dropFirst(5)) { TrackRow(store: store, track: $0) } }
            }
        }
    }

    /// Same rule as the website (pages/Search.jsx topResult): best-scoring name match that clears its fan bar,
    /// else the first song's artist when that artist has 10K+ fans.
    static func topArtist(_ r: MSearch, _ q: String) -> MArtist? {
        let ql = q.lowercased().trimmingCharacters(in: .whitespaces)
        guard !ql.isEmpty else { return nil }
        let words = ql.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let short = words.count == 1 && ql.count <= 5
        func score(_ n: String) -> Int {
            if n == ql { return 100 }
            if words.count >= 2 && n.hasPrefix(ql) { return 90 }
            if ql.count >= 3 && n.hasPrefix(ql) { return 80 }
            if words.count >= 2 && words.allSatisfy({ n.contains($0) }) { return 70 }
            if n.contains(ql) && ql.count >= 5 { return 30 }
            return 0
        }
        func clears(_ s: Int, _ fans: Int) -> Bool {
            if s >= 100 { return fans >= (short ? 50_000 : 1_000) }
            if s >= 80 { return fans >= (short ? 100_000 : 5_000) }
            if s >= 70 { return fans >= 50_000 }
            if s >= 30 { return fans >= 100_000 }
            return false
        }
        let artists = r.artists?.items ?? []
        var best: MArtist?
        var bestScore = 0
        for a in artists {
            let s = score((a.name ?? "").lowercased())
            if s > bestScore && clears(s, a.followers?.total ?? 0) { best = a; bestScore = s }
        }
        if let best { return best }
        if let ta = r.tracks?.items.first?.artists?.first?.name?.lowercased(),
           let full = artists.first(where: { ($0.name ?? "").lowercased() == ta }),
           (full.followers?.total ?? 0) >= 10_000 {
            return full
        }
        return nil
    }
}

struct LoadingRow: View {
    var body: some View {
        HStack(spacing: Space.m) {
            Placeholder(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 6) { Placeholder(width: 160); Placeholder(width: 100, height: 10) }
            Spacer()
        }
        .padding(.horizontal, Space.l)
    }
}

struct GenreSheet: View {
    @ObservedObject var store: MusicStore
    let genre: MGenre
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array((genre.tracks ?? []).enumerated()), id: \.element.id) { i, t in
                        TrackRow(store: store, track: t, number: i + 1)
                    }
                }
                .padding(.bottom, 100)
            }
            .background(Palette.bg)
            .navigationTitle("Trending \(genre.genre ?? "")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .modifier(ToastHost(toaster: store.toaster))
    }
}

// MARK: - Explore

struct MusicExplore: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    @State private var feed: MFeed?
    @State private var error: String?
    @State private var shuffling = false
    @State private var confirmAlbum: MAlbumSummary?
    @State private var heroIndex = 0

    init(store: MusicStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        _feed = State(initialValue: store.exploreFeed)     // last feed (memory or disk): no skeleton
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                if let error, feed == nil { Banner(tone: .bad, text: error).padding(.horizontal, Space.l) }
                if let f = feed {
                    if let hero = f.hero, !hero.isEmpty { heroRow(hero) }
                    if let ya = f.yourArtists, !ya.isEmpty {
                        MusicSection(title: "Your artists") {
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: Space.l) {
                                    ForEach(ya) { a in
                                        NavigationLink(value: MusicRoute.artist(a.id)) {
                                            VStack(spacing: 6) {
                                                Artwork(url: a.image.flatMap(URL.init(string:)), size: 76, round: true)
                                                    .overlay(Circle().strokeBorder(a.tracked == true ? Palette.ok : .clear, lineWidth: 2))
                                                Text(a.name ?? "").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                                            }
                                            .frame(width: 80)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, Space.l)
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                    MusicSection(title: "New from artists you love",
                                 trailing: AnyView(NavigationLink(value: MusicRoute.tracked) {
                                     Text("\(store.tracked.count) tracked").font(Type_.callout)
                                 })) {
                        if let rr = f.releaseRadar, !rr.isEmpty {
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: Space.m) { ForEach(rr) { AlbumCard(album: $0) } }
                                    .padding(.horizontal, Space.l)
                            }
                            .scrollIndicators(.hidden)
                        } else {
                            EmptyNote(text: "No recent releases from your artists yet. Track more artists or grow your library.")
                                .padding(.horizontal, Space.l)
                        }
                    }
                    if let shelves = f.discoveryShelves, !shelves.isEmpty {
                        MusicSection(title: "Made for you", trailing: AnyView(Button {
                            Task { await reshuffle() }
                        } label: {
                            if shuffling { ProgressView().controlSize(.small) } else { Text("Shuffle").font(Type_.callout) }
                        }.disabled(shuffling))) {
                            ForEach(shelves) { s in
                                VStack(alignment: .leading, spacing: 2) {
                                    if let id = s.seedId {
                                        NavigationLink(value: MusicRoute.artist(id)) {
                                            Text(s.title).font(Type_.headline).foregroundStyle(Palette.text2)
                                        }
                                        .buttonStyle(.plain).padding(.horizontal, Space.l).padding(.top, Space.s)
                                    } else {
                                        Text(s.title).font(Type_.headline).foregroundStyle(Palette.text2)
                                            .padding(.horizontal, Space.l).padding(.top, Space.s)
                                    }
                                    ForEach(s.items) { TrackRow(store: store, track: $0) }
                                }
                            }
                        }
                    }
                    GenreBrowse(store: store)
                } else if error == nil {
                    LoadingBlock(height: 220).padding(.horizontal, Space.l)
                    VStack(spacing: Space.m) { ForEach(0..<4, id: \.self) { _ in LoadingRow() } }
                }
            }
            .padding(.top, Space.m)
            .padding(.bottom, 110)
        }
        .defaultScrollAnchor(Demo.isOn && Demo.screen == "music.explore.genre" ? .bottom : .top)
        .background(Palette.bg)
        .refreshable { await load(force: true) }
        .navigationTitle("Explore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task {
            // Refresh quietly in place when what's shown is older than 5 minutes.
            let fresh = store.feedLoadedAt.map { Date().timeIntervalSince($0) < 300 } ?? false
            if feed == nil || !fresh { await load(force: false) }
        }
        .confirmationDialog("Download this album?", isPresented: Binding(get: { confirmAlbum != nil }, set: { if !$0 { confirmAlbum = nil } }),
                            titleVisibility: .visible) {
            Button("Download \u{201C}\(confirmAlbum?.name ?? "")\u{201D}") {
                if let a = confirmAlbum { Task { await store.downloadAlbum(id: a.id) } }
            }
        } message: { Text("Every track you don't have yet goes into the download queue.") }
    }

    private func heroRow(_ hero: [MAlbumSummary]) -> some View {
        let slides = Array(hero.prefix(6))
        return VStack(spacing: Space.s) {
        TabView(selection: $heroIndex) {
            ForEach(Array(slides.enumerated()), id: \.element.id) { i, a in
                ZStack(alignment: .bottomLeading) {
                    CachedAsyncImage(url: a.images?.first?.url.flatMap(URL.init(string:))) { p in
                        if let i = p.image { i.resizable().scaledToFill() } else { Palette.surface2 }
                    }
                    .frame(maxWidth: .infinity).frame(height: 240).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(a.name ?? "").font(Type_.title).foregroundStyle(.white).lineLimit(1)
                        Text([a.artistLine, a.year].compactMap { $0 }.joined(separator: " · ")).font(Type_.callout).foregroundStyle(.white.opacity(0.8))
                        HStack(spacing: Space.s) {
                            Button("Download") { confirmAlbum = a }.buttonStyle(SecondaryButtonStyle(compact: true))
                            NavigationLink(value: MusicRoute.album(a.id)) { Text("View album") }
                                .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                        .padding(.top, 4)
                    }
                    .padding(Space.l)
                }
                .clipShape(RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
                .padding(.horizontal, Space.l)
                .tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: 240)
        if slides.count > 1 {
            HStack(spacing: 6) {
                ForEach(slides.indices, id: \.self) { i in
                    Capsule().fill(i == heroIndex ? Palette.text : Palette.text3.opacity(0.5))
                        .frame(width: i == heroIndex ? 16 : 6, height: 6)
                }
            }
            .animation(Motion.standard, value: heroIndex)
            .accessibilityHidden(true)
        }
        }
        .task(id: heroIndex) {
            // Advance every 5 s like the website; a manual swipe restarts the wait.
            guard !Demo.isOn, slides.count > 1 else { return }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.standard) { heroIndex = (heroIndex + 1) % slides.count }
        }
    }

    private func load(force: Bool) async {
        do {
            let f = try await store.feed(force: force)
            if feed == nil { withAnimation(Motion.standard) { feed = f; error = nil } } else { feed = f; error = nil }
        } catch is CancellationError {
        } catch let e {
            if feed == nil { error = e.localizedDescription }
            else if force { store.report(e) }               // a quiet refresh behind cached data stays quiet
        }
    }

    private func reshuffle() async {
        shuffling = true
        do { let f = try await store.reshuffle(); withAnimation(Motion.standard) { feed = f }; store.exploreFeed = f; store.toaster.show("Fresh picks loaded", tone: .ok) }
        catch { store.report(error) }
        shuffling = false
    }
}


// MARK: - Artist

struct ArtistPage: View {
    @ObservedObject var store: MusicStore
    let artistId: String
    @State private var page: MArtistPage?
    @State private var error: String?
    @State private var group = "album"

    init(store: MusicStore, artistId: String) {
        self.store = store
        self.artistId = artistId
        _page = State(initialValue: ScreenMemo.get("music.artist.\(artistId)"))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                if let p = page {
                    header(p.artist)
                    if let top = p.top_tracks, !top.isEmpty {
                        MusicSection(title: "Popular") {
                            VStack(spacing: 0) {
                                ForEach(Array(top.prefix(10).enumerated()), id: \.element.id) { i, t in
                                    TrackRow(store: store, track: t, number: i + 1)
                                }
                            }
                        }
                    }
                    discography(p.albums ?? [])
                    if let rel = p.related_artists, !rel.isEmpty {
                        MusicSection(title: "Fans also like") {
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: Space.l) {
                                    ForEach(rel) { a in
                                        NavigationLink(value: MusicRoute.artist(a.id)) {
                                            VStack(spacing: 6) {
                                                Artwork(url: a.image, size: 76, round: true)
                                                Text(a.name ?? "").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                                            }
                                            .frame(width: 80)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, Space.l)
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                } else if let error {
                    Banner(tone: .bad, text: error).padding(.horizontal, Space.l)
                } else {
                    LoadingBlock(height: 200).padding(.horizontal, Space.l)
                }
            }
            .padding(.top, Space.m).padding(.bottom, 110)
        }
        .background(Palette.bg)
        .navigationTitle(page?.artist.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let p = try await store.artist(artistId)
                page = p
                ScreenMemo.set("music.artist.\(artistId)", p)
            }
            catch is CancellationError {}
            catch let e { if page == nil { error = e.localizedDescription } }
        }
    }

    private func header(_ a: MArtist) -> some View {
        let tracked = store.isTracked(a.id)
        let blocked = store.isBlocked(a.id)
        return HStack(spacing: Space.l) {
            Artwork(url: a.image, size: 96, round: true)
            VStack(alignment: .leading, spacing: Space.s) {
                Text(a.name ?? "").font(Type_.display).foregroundStyle(Palette.text).lineLimit(2).minimumScaleFactor(0.7)
                Text(MFmt.followers(a.followers?.total)).font(Type_.caption).foregroundStyle(Palette.text3)
                HStack(spacing: Space.s) {
                    Button(tracked ? "Tracking" : "Track artist") { Task { await store.setTracked(a, !tracked) } }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    Menu {
                        Button(blocked ? "Recommend again" : "Don't recommend", role: blocked ? nil : .destructive) {
                            Task { await store.setBlocked(id: a.id, name: a.name ?? "", !blocked) }
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text)
                            .frame(width: 36, height: 36).background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.m))
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .padding(.horizontal, Space.l)
    }

    @ViewBuilder private func discography(_ all: [MAlbumSummary]) -> some View {
        if !all.isEmpty {
            let kinds = [("album", "Albums"), ("single", "Singles and EPs"), ("compile", "Compilations")]
            let list = all.filter { ($0.album_group ?? $0.record_type ?? "album") == group || (group == "single" && $0.record_type == "ep") }
            MusicSection(title: "Discography") {
                Picker("", selection: $group) { ForEach(kinds.indices, id: \.self) { i in Text(kinds[i].1).tag(kinds[i].0) } }
                    .pickerStyle(.segmented).padding(.horizontal, Space.l)
                if list.isEmpty {
                    EmptyNote(text: "Nothing here.").padding(.horizontal, Space.l)
                } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)], spacing: Space.l) {
                        ForEach(list) { AlbumCard(album: $0, width: (UIScreen.main.bounds.width - 44) / 2) }
                    }
                    .padding(.horizontal, Space.l)
                }
            }
        }
    }
}

// MARK: - Album

struct AlbumPage: View {
    @ObservedObject var store: MusicStore
    let albumId: String
    @State private var album: MAlbum?
    @State private var error: String?
    @State private var confirm = false
    @State private var queuing = false
    @State private var askName = false
    @State private var plName = ""
    @State private var making = false
    @Environment(\.musicNavigate) private var navigate

    init(store: MusicStore, albumId: String) {
        self.store = store
        self.albumId = albumId
        _album = State(initialValue: ScreenMemo.get("music.album.\(albumId)"))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let a = album {
                    let tracks = (a.tracks?.items ?? []).map { $0.with(album: a) }
                    let missing = tracks.filter { store.state($0) == .available }.count
                    VStack(alignment: .leading, spacing: Space.m) {
                        Artwork(url: a.art, size: 220).frame(maxWidth: .infinity)
                        Text(a.name ?? "").font(Type_.title).foregroundStyle(Palette.text)
                        HStack(spacing: 6) {
                            if let ar = a.artists?.first, let n = ar.name {
                                if let id = ar.routeId {
                                    NavigationLink(value: MusicRoute.artist(id)) { Text(n).font(Type_.callout.weight(.medium)) }
                                } else { Text(n).font(Type_.callout).foregroundStyle(Palette.text2) }
                            }
                            Text([a.release_date.map { String($0.prefix(4)) }, "\(tracks.count) tracks",
                                  MFmt.duration(ms: tracks.compactMap(\.duration_ms).reduce(0, +))].compactMap { $0 }.joined(separator: " · "))
                                .font(Type_.callout).foregroundStyle(Palette.text3)
                        }
                        Button {
                            confirm = true
                        } label: {
                            if queuing { ProgressView().tint(Palette.bg) }
                            else { Text(missing == 0 ? "All tracks in your library" : missing == tracks.count ? "Download all \(missing)" : "Download the \(missing) you don't have") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(missing == 0 || queuing)
                        Button {
                            plName = a.name ?? ""
                            askName = true
                        } label: {
                            HStack(spacing: 8) {
                                if making { ProgressView().tint(Palette.text) }
                                else { Image(systemName: "music.note.list") }
                                Text("Make playlist in Plexamp")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(making || tracks.isEmpty)
                        .accessibilityIdentifier("music.album.makePlaylist")
                    }
                    .padding(.horizontal, Space.l)
                    VStack(spacing: 0) {
                        ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                            TrackRow(store: store, track: t, number: t.track_number ?? i + 1, showArt: false)
                        }
                    }
                    .confirmationDialog("Download \(missing) tracks?", isPresented: $confirm, titleVisibility: .visible) {
                        Button("Download \(missing) tracks") {
                            queuing = true
                            Task { await store.downloadAlbum(a); queuing = false }
                        }
                    } message: { Text("They go into the download queue and land in your library as they finish.") }
                    .alert("Make playlist", isPresented: $askName) {
                        TextField("Name", text: $plName)
                        Button("Make playlist") { makePlaylist(a) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(missing == 0 ? "All \(tracks.count) songs, in album order."
                             : "The \(tracks.count - missing) you have go in now. The other \(missing) download first and join as they land.")
                    }
                } else if let error {
                    Banner(tone: .bad, text: error).padding(.horizontal, Space.l)
                } else {
                    LoadingBlock(height: 260).padding(.horizontal, Space.l)
                }
            }
            .padding(.top, Space.m).padding(.bottom, 110)
        }
        .background(Palette.bg)
        .navigationTitle(album?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                let a = try await store.album(albumId)
                album = a
                ScreenMemo.set("music.album.\(albumId)", a)
            }
            catch is CancellationError {}
            catch let e { if album == nil { error = e.localizedDescription } }
        }
    }

    private func makePlaylist(_ a: MAlbum) {
        let name = plName.trimmingCharacters(in: .whitespaces).isEmpty ? (a.name ?? "Album") : plName.trimmingCharacters(in: .whitespaces)
        making = true
        Task {
            let r = await store.playlistFromAlbum(a, name: name)
            making = false
            guard let r else { return }
            let key = r.plexKey ?? store.playlists.filter { $0.title == (r.playlist ?? name) }
                .max(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) })?.key
            if let key { navigate(.playlist(key)) }
        }
    }
}

// MARK: - Tracked artists

struct TrackedArtists: View {
    @ObservedObject var store: MusicStore
    var body: some View {
        List {
            Section {
                if store.tracked.isEmpty { Text("No tracked artists yet. Open any artist and tap Track artist to track them.").foregroundStyle(Palette.text3) }
                ForEach(store.tracked) { a in
                    NavigationLink(value: MusicRoute.artist(MusicStore.artistRouteId(a.artist_id))) {
                        HStack(spacing: Space.m) {
                            Artwork(url: a.image_url.flatMap(URL.init(string:)), size: 40, round: true)
                            Text(a.name ?? a.artist_id).foregroundStyle(Palette.text)
                        }
                    }
                    .swipeActions { Button("Remove", role: .destructive) { Task { await store.untrack(a.artist_id) } } }
                }
            } header: {
                Text("Tracked Artists")
            } footer: {
                Text("New releases from tracked artists are always surfaced first.")
            }
            Section("Do Not Recommend") {
                if store.blocked.isEmpty { Text("Nobody is blocked.").foregroundStyle(Palette.text3) }
                ForEach(store.blocked) { a in
                    HStack {
                        Text(a.name ?? a.artist_id).foregroundStyle(Palette.text)
                        Spacer()
                        Button("Unblock") { Task { await store.setBlocked(id: a.artist_id, name: a.name ?? "", false) } }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Palette.bg)
        .navigationTitle("Tracked Artists")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadMarks() }
    }
}
