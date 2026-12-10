import SwiftUI

// MARK: - Library tab (website: pages/Library.jsx + StatsPanel + PlexAlbumModal)

struct MusicLibrary: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    @State private var tab = "recent"
    @State private var recent: [MPlexAlbum]?
    @State private var tracks: [MPlexTrack] = []
    @State private var albums: [MPlexAlbum] = []
    @State private var artists: [MPlexArtist] = []
    @State private var total = 0
    @State private var page = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var error: String?
    @State private var query = ""
    @State private var searchResults: [MPlexTrack]?
    @State private var openAlbum: MPlexAlbum?

    init(store: MusicStore, goHome: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        let m = store.library                              // as it was last time (memory, recent also from disk)
        _tab = State(initialValue: m.tab)
        _recent = State(initialValue: m.recent)
        _tracks = State(initialValue: m.tracks)
        _albums = State(initialValue: m.albums)
        _artists = State(initialValue: m.artists)
        _total = State(initialValue: m.total)
        _page = State(initialValue: m.page)
    }

    /// Keep what's on screen in the long-lived store.
    private func remember() {
        store.library = MusicStore.LibraryMemo(tab: tab, recent: recent, tracks: tracks, albums: albums,
                                               artists: artists, total: total, page: page)
    }

    private static let tabs: [(String, String)] = [("recent", "Recent"), ("tracks", "Tracks"), ("albums", "Albums"), ("artists", "Artists")]
    private var cardWidth: CGFloat { (UIScreen.main.bounds.width - Space.l * 2 - Space.m) / 2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                LibraryStatsPanel(stats: store.libStats)
                VStack(spacing: Space.s) {
                    NavigationLink(value: MusicRoute.lyrics) {
                        entryRow(symbol: "text.quote", title: "Lyrics manager", sub: "find and fetch missing lyrics", badge: nil)
                    }
                    .buttonStyle(PressScale(amount: 0.98))
                    NavigationLink(value: MusicRoute.health) {
                        entryRow(symbol: "checkmark.seal", title: "Library health", sub: "explicit check and duplicates",
                                 badge: (store.openReviews ?? 0) > 0 ? "\(store.openReviews ?? 0) to review" : nil)
                    }
                    .buttonStyle(PressScale(amount: 0.98))
                }
                Picker("", selection: $tab) {
                    ForEach(Self.tabs.indices, id: \.self) { i in Text(Self.tabs[i].1).tag(Self.tabs[i].0) }
                }
                .pickerStyle(.segmented)
                if let error { Banner(tone: .bad, text: error) }
                content
            }
            .padding(Space.l)
            .padding(.bottom, 110)
        }
        .background(Palette.bg)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Search your library")
        .onSubmit(of: .search) { Task { await runSearch() } }
        .onChange(of: query) { _, q in
            if q.trimmingCharacters(in: .whitespaces).isEmpty, searchResults != nil {
                withAnimation(Motion.standard) { searchResults = nil }
            }
        }
        .refreshable { await store.refreshLibraryStats(); await load(reset: true) }
        .navigationTitle("Library")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task {
            // Counts and storage update live while music lands (website polls every 6 s).
            while !Task.isCancelled {
                await store.refreshLibraryStats()
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            }
        }
        .task(id: tab) { store.library.tab = tab; await load(reset: true) }
        .sheet(item: $openAlbum) { PlexAlbumSheet(store: store, album: $0) }
        .task(id: recent?.count) {
            guard Demo.isOn, Demo.screen == "music.library.album", openAlbum == nil, let f = recent?.first else { return }
            try? await Task.sleep(nanoseconds: 600_000_000)
            openAlbum = f
        }
        .onAppear { if Demo.isOn, Demo.screen == "music.library.tracks" { tab = "tracks" } }
    }

    private func entryRow(symbol: String, title: String, sub: String, badge: String?) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.text2).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text(sub).font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer(minLength: Space.s)
            if let badge { Pill(text: badge, tone: .warn) }
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .contentShape(Rectangle())
    }

    @ViewBuilder private var content: some View {
        if let results = searchResults {
            HStack {
                Text("\(results.count) result\(results.count == 1 ? "" : "s") for \u{201C}\(query)\u{201D}")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                Spacer()
                Button("Clear") { withAnimation(Motion.standard) { query = ""; searchResults = nil } }.font(Type_.caption.weight(.semibold))
            }
            if results.isEmpty { EmptyNote(text: "Nothing in your library matches.") }
            VStack(spacing: 0) { ForEach(results) { PlexTrackRow(store: store, track: $0) } }
        } else if loading {
            if tab == "tracks" {
                VStack(spacing: Space.m) { ForEach(0..<6, id: \.self) { _ in LoadingRow().padding(.horizontal, -Space.l) } }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)], spacing: Space.l) {
                    ForEach(0..<6, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 6) {
                            Placeholder(width: cardWidth, height: cardWidth)
                            Placeholder(width: cardWidth * 0.8, height: 12)
                        }
                    }
                }
            }
        } else {
            switch tab {
            case "recent":
                let list = recent ?? []
                if list.isEmpty {
                    emptyState("Your library is empty", "Search and download tracks to get started")
                } else { albumGrid(list) }
            case "tracks":
                VStack(spacing: 0) { ForEach(tracks) { PlexTrackRow(store: store, track: $0) } }
            case "albums":
                albumGrid(albums)
            default:
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: Space.s)], spacing: Space.l) {
                    ForEach(artists) { a in
                        VStack(spacing: 6) {
                            ZStack {
                                Circle().fill(Palette.surface3)
                                Text(String((a.title ?? "").prefix(2)).uppercased()).font(Type_.headline).foregroundStyle(Palette.text2)
                                Artwork(url: store.absURL(a.thumb), size: 72, round: true)
                            }
                            .frame(width: 72, height: 72)
                            Text(a.title ?? "").font(Type_.caption).foregroundStyle(Palette.text).lineLimit(1)
                        }
                    }
                }
            }
            if tab != "recent", total > loadedCount {
                Button {
                    Task { await loadMore() }
                } label: {
                    if loadingMore { ProgressView() } else { Text("Load more") }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(loadingMore)
            }
        }
    }

    private var loadedCount: Int {
        switch tab { case "tracks": return tracks.count; case "albums": return albums.count; default: return artists.count }
    }

    private func albumGrid(_ list: [MPlexAlbum]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)], spacing: Space.l) {
            ForEach(list) { a in
                Button { openAlbum = a } label: { PlexAlbumCard(store: store, album: a, width: cardWidth) }
                    .buttonStyle(PressScale())
            }
        }
    }

    private func emptyState(_ t: String, _ sub: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "music.note").font(.system(size: 32, weight: .light)).foregroundStyle(Palette.text3)
            Text(t).font(Type_.headline).foregroundStyle(Palette.text2)
            Text(sub).font(Type_.callout).foregroundStyle(Palette.text3)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 48)
    }

    // MARK: loading

    private func load(reset: Bool) async {
        if reset { page = 1 }
        let empty: Bool
        switch tab {
        case "recent": empty = recent == nil
        case "tracks": empty = tracks.isEmpty
        case "albums": empty = albums.isEmpty
        default: empty = artists.isEmpty
        }
        if empty { loading = true }
        defer { loading = false }
        do {
            switch tab {
            case "recent":
                let r = try await store.libraryRecent()
                withAnimation(Motion.standard) { recent = r }
            case "tracks":
                let p = try await store.libraryTracks(page: 1)
                withAnimation(Motion.standard) { tracks = p.tracks ?? []; total = p.total ?? 0 }
            case "albums":
                let p = try await store.libraryAlbums(page: 1)
                withAnimation(Motion.standard) { albums = p.albums ?? []; total = p.total ?? 0 }
            default:
                let p = try await store.libraryArtists(page: 1)
                withAnimation(Motion.standard) { artists = p.artists ?? []; total = p.total ?? 0 }
            }
            error = nil
            remember()
        } catch is CancellationError {
        } catch let e { if empty { error = e.localizedDescription } else { store.report(e) } }
    }

    private func loadMore() async {
        loadingMore = true
        defer { loadingMore = false }
        let next = page + 1
        do {
            switch tab {
            case "tracks":
                let p = try await store.libraryTracks(page: next)
                let seen = Set(tracks.map(\.id))
                tracks += (p.tracks ?? []).filter { !seen.contains($0.id) }
                total = p.total ?? total
            case "albums":
                let p = try await store.libraryAlbums(page: next)
                let seen = Set(albums.map(\.id))
                albums += (p.albums ?? []).filter { !seen.contains($0.id) }
                total = p.total ?? total
            default:
                let p = try await store.libraryArtists(page: next)
                let seen = Set(artists.map(\.id))
                artists += (p.artists ?? []).filter { !seen.contains($0.id) }
                total = p.total ?? total
            }
            page = next
            remember()
        } catch { store.report(error) }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true
        defer { loading = false }
        do {
            let r = try await store.searchLibrary(q)
            withAnimation(Motion.standard) { searchResults = r }
        } catch { store.report(error) }
    }
}

// MARK: - Pieces

struct LibraryStatsPanel: View {
    let stats: MLibraryStats?
    @Environment(\.appAccent) private var accent

    var body: some View {
        VStack(spacing: Space.s) {
            HStack(spacing: Space.s) {
                tile("Tracks", stats?.tracks, symbol: "music.note")
                tile("Albums", stats?.albums, symbol: "square.stack")
                tile("Artists", stats?.artists, symbol: "person.2")
            }
            HStack(spacing: Space.m) {
                Image(systemName: "externaldrive").font(.system(size: 17, weight: .medium)).foregroundStyle(accent.opacity(0.8))
                VStack(alignment: .leading, spacing: 2) {
                    if let s = MFmt2.storage(stats?.storageBytes) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(s.0).font(Type_.title.weight(.bold).monospacedDigit()).foregroundStyle(Palette.text)
                                .contentTransition(.numericText())
                            Text(s.1).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text3)
                        }
                    } else {
                        Text(stats == nil ? " " : "\u{2013}").font(Type_.title.weight(.bold)).foregroundStyle(Palette.text3)
                            .redacted(reason: stats == nil ? .placeholder : [])
                    }
                    Text("Music storage").font(Type_.micro).foregroundStyle(Palette.text3)
                }
                Spacer()
            }
            .padding(Space.m)
            .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            .animation(Motion.standard, value: stats?.storageBytes)
        }
    }

    private func tile(_ k: String, _ v: Int?, symbol: String) -> some View {
        let zero = stats != nil && (v ?? 0) == 0
        return VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(zero ? Palette.warn : accent.opacity(0.8))
            Text(stats == nil ? "0000" : (v ?? 0).formatted())
                .font(Type_.headline.monospacedDigit()).foregroundStyle(zero ? Palette.warn : Palette.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
                .redacted(reason: stats == nil ? .placeholder : [])
            Text(k).font(Type_.micro).foregroundStyle(Palette.text3)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .animation(Motion.standard, value: v)
    }
}

struct PlexAlbumCard: View {
    let store: MusicStore
    let album: MPlexAlbum
    let width: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface2)
                    Image(systemName: "music.note").font(.system(size: 28, weight: .light)).foregroundStyle(Palette.text3)
                    Artwork(url: store.absURL(album.thumb), size: width)
                }
                .frame(width: width, height: width)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.bg)
                    .frame(width: 20, height: 20).background(Palette.ok, in: Circle()).padding(6)
            }
            Text(album.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
            Text([album.artist, album.year.map { String($0) }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct PlexTrackRow: View {
    let store: MusicStore
    let track: MPlexTrack
    var body: some View {
        HStack(spacing: Space.m) {
            Artwork(url: store.absURL(track.thumb), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text([track.artist, track.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            Text(MFmt.duration(ms: track.duration)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
        }
        .padding(.vertical, 6)
    }
}

struct PlexAlbumSheet: View {
    @ObservedObject var store: MusicStore
    let album: MPlexAlbum
    @Environment(\.dismiss) private var dismiss
    @State private var detail: MPlexAlbumDetail?
    @State private var error: String?
    @Environment(\.appAccent) private var accent

    init(store: MusicStore, album: MPlexAlbum) {
        self.store = store
        self.album = album
        if let k = album.ratingKey?.value { _detail = State(initialValue: ScreenMemo.get("music.plexalbum.\(k)")) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(spacing: Space.m) {
                        Artwork(url: store.absURL(detail?.thumb ?? album.thumb), size: 180)
                        VStack(spacing: 4) {
                            Text(detail?.title ?? album.title ?? "").font(Type_.title).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                            Text(detail?.artist ?? album.artist ?? "").font(Type_.callout).foregroundStyle(Palette.text2)
                            if let y = detail?.year ?? album.year { Text(String(y)).font(Type_.caption).foregroundStyle(Palette.text3) }
                        }
                        Label("In your library", systemImage: "checkmark")
                            .font(Type_.callout.weight(.semibold)).foregroundStyle(accent)
                            .padding(.horizontal, Space.l).frame(height: 36)
                            .background(accent.opacity(0.12), in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    if let error { Banner(tone: .bad, text: error) }
                    if let d = detail {
                        let tracks = d.tracks ?? []
                        let size = tracks.reduce(0) { $0 + ($1.size ?? 0) }
                        let mins = tracks.reduce(0) { $0 + ($1.duration ?? 0) } / 60000
                        HStack(spacing: Space.s) {
                            info("Tracks", "\(tracks.count)")
                            info("Duration", mins > 0 ? "\(mins) min" : "-")
                            info("Size", MFmt2.size(size).isEmpty ? "-" : MFmt2.size(size))
                        }
                        Card(padding: Space.m) {
                            SectionLabel(text: "Tracklist")
                            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                                HStack(spacing: Space.m) {
                                    Text("\(t.index ?? i + 1)").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 24)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(t.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                        if let a = t.artist, !a.isEmpty, a != d.artist {
                                            Text(a).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                                        }
                                    }
                                    Spacer(minLength: Space.s)
                                    Text(MFmt.duration(ms: t.duration)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                                    Text((t.codec ?? "").uppercased()).font(Type_.micro).foregroundStyle(Palette.text3).frame(width: 36)
                                    Text(MFmt2.size(t.size)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                                        .frame(width: 62, alignment: .trailing)
                                }
                            }
                        }
                    } else if error == nil {
                        LoadingBlock(height: 240)
                    }
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .task {
            guard let k = album.ratingKey?.value else { error = "Album not found"; return }
            do {
                let d = try await store.plexAlbum(k)
                detail = d
                ScreenMemo.set("music.plexalbum.\(k)", d)
            }
            catch is CancellationError {}
            catch let e { if detail == nil { error = e.localizedDescription } }
        }
    }

    private func info(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text)
            Text(k).font(Type_.micro).foregroundStyle(Palette.text3)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }
}

// MARK: - Explore: Browse by Genre (website: pages/Explore.jsx, bottom section)

struct GenreBrowse: View {
    @ObservedObject var store: MusicStore
    @State private var genres: [String] = []
    @State private var selected: String?
    @State private var data: MGenreData?
    @State private var loading = false
    @State private var error: String?

    private static let fallback = ["pop", "hip-hop", "r&b", "rock", "electronic", "dance", "jazz",
                                   "classical", "country", "latin", "metal", "alternative", "indie",
                                   "reggae", "folk", "soul", "blues", "k-pop", "afrobeats"]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Browse by Genre").font(Type_.title).foregroundStyle(Palette.text)
                Text("Explore charts by mood").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            .padding(.horizontal, Space.l)
            ScrollView(.horizontal) {
                HStack(spacing: Space.s) {
                    ForEach(genres.isEmpty ? Self.fallback : genres, id: \.self) { g in
                        Button { pick(g) } label: { ChipLabel(text: MFmt2.titleCase(g), on: selected == g) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Space.l)
            }
            .scrollIndicators(.hidden)
            if let g = selected {
                Group {
                    if loading {
                        VStack(spacing: Space.m) { ForEach(0..<5, id: \.self) { _ in LoadingRow() } }
                    } else if let error {
                        Banner(tone: .bad, text: error).padding(.horizontal, Space.l)
                    } else if let d = data {
                        VStack(alignment: .leading, spacing: Space.l) {
                            if let al = d.chartAlbums, !al.isEmpty {
                                Text("Trending \(MFmt2.titleCase(g)) Albums").font(Type_.headline).foregroundStyle(Palette.text2)
                                    .padding(.horizontal, Space.l)
                                ScrollView(.horizontal) {
                                    HStack(alignment: .top, spacing: Space.m) { ForEach(al) { AlbumCard(album: $0) } }
                                        .padding(.horizontal, Space.l)
                                }
                                .scrollIndicators(.hidden)
                            }
                            if let tr = d.chartTracks, !tr.isEmpty {
                                Text("Top \(MFmt2.titleCase(g)) Tracks").font(Type_.headline).foregroundStyle(Palette.text2)
                                    .padding(.horizontal, Space.l)
                                VStack(spacing: 0) { ForEach(tr.prefix(10)) { TrackRow(store: store, track: $0) } }
                            }
                            if (d.chartAlbums ?? []).isEmpty && (d.chartTracks ?? []).isEmpty {
                                EmptyNote(text: "Nothing charting for \(MFmt2.titleCase(g)) right now.").padding(.horizontal, Space.l)
                            }
                        }
                    }
                }
                .id(g)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.standard, value: selected)
        .animation(Motion.standard, value: loading)
        .task {
            genres = await store.genres()
            if Demo.isOn, Demo.screen == "music.explore.genre", selected == nil { pick(genres.first ?? "pop") }
        }
    }

    private func pick(_ g: String) {
        if selected == g { selected = nil; data = nil; return }
        selected = g
        data = nil
        error = nil
        loading = true
        Task {
            do {
                let d = try await store.genreData(g)
                if selected == g { data = d }
            } catch let e { if selected == g { error = e.localizedDescription } }
            if selected == g { loading = false }
        }
    }
}
