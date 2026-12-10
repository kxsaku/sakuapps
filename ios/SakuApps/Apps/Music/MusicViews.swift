import SwiftUI

enum MusicRoute: Hashable { case artist(String), album(String), tracked }
enum MusicTab: Hashable { case search, explore, downloads, health }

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
    @StateObject private var store = MusicStore()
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
        .task { await store.start() }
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
    @State private var tab: MusicTab = .search
    @State private var paths: [MusicTab: [MusicRoute]] = [:]
    @Environment(\.appAccent) private var accent

    var body: some View {
        TabView(selection: $tab) {
            stack(.search) { MusicSearch(store: store, goHome: goHome) }
                .tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(MusicTab.search)
            stack(.explore) { MusicExplore(store: store, goHome: goHome) }
                .tabItem { Label("Explore", systemImage: "sparkles") }.tag(MusicTab.explore)
            stack(.downloads) { MusicDownloads(store: store, goHome: goHome) { tab = .health } }
                .tabItem { Label("Downloads", systemImage: "arrow.down.circle") }.tag(MusicTab.downloads)
                .badge(store.queue.filter { $0.status == "downloading" || $0.status == "pending" }.count)
            stack(.health) { MusicHealth(store: store, goHome: goHome) }
                .tabItem { Label("Library health", systemImage: "checkmark.seal") }.tag(MusicTab.health)
                .badge(store.openReviews ?? 0)
        }
        .tint(accent)
        .overlay(alignment: .bottom) {
            PreviewBar(store: store, preview: store.preview).padding(.bottom, 54)
        }
        .onAppear {
            guard Demo.isOn, let s = Demo.screen else { return }
            switch s {
            case "music.explore": tab = .explore
            case "music.downloads": tab = .downloads
            case "music.health", "music.review", "music.dupes": tab = .health
            default: break
            }
        }
    }

    private func stack<V: View>(_ t: MusicTab, @ViewBuilder _ v: () -> V) -> some View {
        NavigationStack(path: Binding(get: { paths[t] ?? [] }, set: { paths[t] = $0 })) {
            v().navigationDestination(for: MusicRoute.self) { r in
                switch r {
                case .artist(let id): ArtistPage(store: store, artistId: id)
                case .album(let id): AlbumPage(store: store, albumId: id)
                case .tracked: TrackedArtists(store: store)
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
        AsyncImage(url: url, transaction: Transaction(animation: Motion.quick)) { phase in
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
            if let a = track.artists?.first, let id = a.routeId {
                Button { navigate(.artist(id)) } label: { Label("Go to \(a.name ?? "artist")", systemImage: "person") }
            }
            if let al = track.album?.id?.value, al.hasPrefix("dz_album") {
                Button { navigate(.album(al)) } label: { Label("Go to album", systemImage: "square.stack") }
            }
        }
    }
}

struct AlbumCard: View {
    let album: MAlbumSummary
    var width: CGFloat = 140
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
                        Rectangle().fill(accent).frame(width: g.size.width * min(preview.position / 30, 1))
                    }
                    .frame(height: 2)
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
    @State private var query = ""
    @State private var result: MSearch?
    @State private var genre: MGenre?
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
        .onAppear { if Demo.isOn, query.isEmpty, Demo.screen == "music" || Demo.screen == "music.search" { query = "Lantern" } }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { result = nil; genre = nil; error = nil; return }
        try? await Task.sleep(nanoseconds: 400_000_000)
        guard !Task.isCancelled else { return }
        loading = true; error = nil
        do {
            let (r, g) = try await store.search(q)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.quick) { result = r; genre = g?.match == true ? g : nil }
        } catch is CancellationError {
        } catch let e { error = e.localizedDescription }
        loading = false
    }

    @ViewBuilder private func results(_ r: MSearch) -> some View {
        let tracks = r.tracks?.items ?? []
        let albums = r.albums?.items ?? []
        if tracks.isEmpty && albums.isEmpty && (r.artists?.items ?? []).isEmpty {
            EmptyNote(text: "No results found.").padding(.horizontal, Space.l)
        }
        if let g = genre, let name = g.genre {
            Button { genreOpen = true } label: {
                Card {
                    SectionLabel(text: "Genre")
                    Text(name).font(Type_.title).foregroundStyle(Palette.text)
                    Text("\(g.total ?? g.tracks?.count ?? 0) trending tracks").font(Type_.caption).foregroundStyle(Palette.text3)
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

    /// Same rule as the website: a strong name match with enough fans, else the first song's artist.
    static func topArtist(_ r: MSearch, _ q: String) -> MArtist? {
        let ql = q.lowercased().trimmingCharacters(in: .whitespaces)
        let short = !ql.contains(" ") && ql.count <= 5
        var best: (MArtist, Int)?
        for a in r.artists?.items ?? [] {
            let n = (a.name ?? "").lowercased()
            let fans = a.followers?.total ?? 0
            var score = 0
            if n == ql, fans >= (short ? 50_000 : 1_000) { score = 100 }
            else if n.hasPrefix(ql), ql.count >= 3, fans >= (short ? 100_000 : 5_000) { score = 80 }
            else if ql.split(separator: " ").allSatisfy({ n.contains($0) }), fans >= 50_000 { score = 70 }
            if score > (best?.1 ?? 0) { best = (a, score) }
        }
        return best?.0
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
                } else if error == nil {
                    LoadingBlock(height: 220).padding(.horizontal, Space.l)
                    VStack(spacing: Space.m) { ForEach(0..<4, id: \.self) { _ in LoadingRow() } }
                }
            }
            .padding(.top, Space.m)
            .padding(.bottom, 110)
        }
        .background(Palette.bg)
        .refreshable { await load(force: true) }
        .navigationTitle("Explore")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task { if feed == nil { await load(force: false) } }
        .confirmationDialog("Download this album?", isPresented: Binding(get: { confirmAlbum != nil }, set: { if !$0 { confirmAlbum = nil } }),
                            titleVisibility: .visible) {
            Button("Download \u{201C}\(confirmAlbum?.name ?? "")\u{201D}") {
                if let a = confirmAlbum { Task { await store.downloadAlbum(id: a.id) } }
            }
        } message: { Text("Every track you don't have yet goes into the download queue.") }
    }

    private func heroRow(_ hero: [MAlbumSummary]) -> some View {
        TabView {
            ForEach(hero.prefix(6)) { a in
                ZStack(alignment: .bottomLeading) {
                    AsyncImage(url: a.images?.first?.url.flatMap(URL.init(string:))) { p in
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
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .automatic))
        .frame(height: 260)
    }

    private func load(force: Bool) async {
        do {
            let f = try await store.feed(force: force)
            withAnimation(Motion.standard) { feed = f; error = nil }
        } catch is CancellationError {
        } catch let e { if feed == nil { error = e.localizedDescription } else { store.report(e) } }
    }

    private func reshuffle() async {
        shuffling = true
        do { let f = try await store.reshuffle(); withAnimation(Motion.standard) { feed = f }; store.toaster.show("Fresh picks loaded", tone: .ok) }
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
            do { page = try await store.artist(artistId) }
            catch is CancellationError {}
            catch let e { error = e.localizedDescription }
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
            do { album = try await store.album(albumId) }
            catch is CancellationError {}
            catch let e { error = e.localizedDescription }
        }
    }
}

// MARK: - Tracked artists

struct TrackedArtists: View {
    @ObservedObject var store: MusicStore
    var body: some View {
        List {
            Section("Tracked") {
                if store.tracked.isEmpty { Text("No tracked artists yet. Open an artist and tap Track artist.").foregroundStyle(Palette.text3) }
                ForEach(store.tracked) { a in
                    NavigationLink(value: MusicRoute.artist(a.artist_id)) {
                        HStack(spacing: Space.m) {
                            Artwork(url: a.image_url.flatMap(URL.init(string:)), size: 40, round: true)
                            Text(a.name ?? a.artist_id).foregroundStyle(Palette.text)
                        }
                    }
                    .swipeActions { Button("Remove", role: .destructive) { Task { await store.untrack(a.artist_id) } } }
                }
            }
            Section("Not recommended") {
                if store.blocked.isEmpty { Text("Nobody.").foregroundStyle(Palette.text3) }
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
        .navigationTitle("Your artists")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadMarks() }
    }
}
