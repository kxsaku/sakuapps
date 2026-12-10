import SwiftUI

// MARK: - One playlist (website: playlist detail in Playlists.jsx + PlaylistTrackManager.jsx)

private let trackSorts: [(String, String)] = [("order", "Playlist order"), ("title", "Title (A–Z)"),
                                              ("artist", "Artist (A–Z)"), ("album", "Album (A–Z)")]

struct PlaylistPage: View {
    @ObservedObject var store: MusicStore
    let key: String
    @Environment(\.dismiss) private var dismiss
    @Environment(\.musicNavigate) private var navigate
    @Environment(\.appAccent) private var accent
    @State private var tracks: [MPlexTrack]?
    @State private var origins: MOrigins?
    @State private var error: String?
    @State private var query = ""
    @State private var sort = "order"
    @State private var originFilter = "all"
    @State private var selecting = false
    @State private var selected: Set<String> = []          // playlistItemIDs
    @State private var busy = false
    @State private var copyOpen = false
    @State private var mergeOpen = false
    @State private var renameOpen = false
    @State private var renameText = ""
    @State private var confirmLibraryDelete = false
    @State private var confirmPlaylistDelete = false

    init(store: MusicStore, key: String) {
        self.store = store
        self.key = key
        // Shown last time this session: draw it now, refresh in place.
        _tracks = State(initialValue: ScreenMemo.get("music.playlist.\(key)"))
        _origins = State(initialValue: ScreenMemo.get("music.playlist.origins.\(key)"))
    }

    private var playlist: MPlaylist? { store.playlists.first { $0.key == key } }
    private var auto: [String: MOrigins.Auto] { origins?.auto ?? [:] }
    private var all: [MPlexTrack] { tracks ?? [] }
    private var autoCount: Int { all.filter { auto[$0.key] != nil }.count }

    private var view: [MPlexTrack] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var v = all
        if originFilter == "auto" { v = v.filter { auto[$0.key] != nil } }
        if originFilter == "yours" { v = v.filter { auto[$0.key] == nil } }
        if !q.isEmpty {
            v = v.filter { "\($0.title ?? "") \($0.artist ?? "") \($0.album ?? "")".lowercased().contains(q) }
        }
        func cmp(_ a: String?, _ b: String?) -> Bool { (a ?? "").localizedCaseInsensitiveCompare(b ?? "") == .orderedAscending }
        switch sort {
        case "title": v.sort { cmp($0.title, $1.title) }
        case "artist": v.sort { cmp($0.artist, $1.artist) }
        case "album": v.sort { cmp($0.album, $1.album) }
        default: break
        }
        return v
    }
    private var selectedTracks: [MPlexTrack] { all.filter { selected.contains($0.id) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                header
                if let error { Banner(tone: .bad, text: error) }
                ForEach(origins?.trackers ?? []) { t in originRow(t) }
                if tracks != nil { controls }
                list
            }
            .padding(Space.l)
            .padding(.bottom, selecting && !selected.isEmpty ? 200 : 120)
        }
        .background(Palette.bg)
        .scrollDismissesKeyboard(.immediately)
        .refreshable { await load() }
        .navigationTitle(playlist?.title ?? "Playlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !all.isEmpty {
                    Button(selecting ? "Done" : "Select") {
                        withAnimation(Motion.standard) { selecting.toggle(); if !selecting { selected = [] } }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { if selecting && !selected.isEmpty { selectionBar.padding(.bottom, 64) } }
        .animation(Motion.standard, value: selected.isEmpty)
        .task { await load() }
        .sheet(isPresented: $copyOpen) {
            PlaylistPicker(store: store, title: "Copy \(selected.count) track\(selected.count == 1 ? "" : "s") to…",
                           note: "Tracks already in the destination are skipped \u{2014} no duplicates.", exclude: key) { dest in
                let keys = selectedTracks.map(\.key)
                Task {
                    if await store.copyToPlaylist(dest.key, ratingKeys: keys) { withAnimation(Motion.standard) { selected = [] } }
                }
            }
        }
        .sheet(isPresented: $mergeOpen) {
            MergeSheet(store: store, source: playlist, count: all.count) { deleted in
                if deleted { dismiss() }
            }
        }
        .alert("Rename track", isPresented: $renameOpen) {
            TextField("Title", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Save") { Task { await rename() } }
        } message: { Text(selectedTracks.first?.artist ?? "") }
        .confirmationDialog("Delete \(selected.count) track\(selected.count == 1 ? "" : "s") from library?", isPresented: $confirmLibraryDelete, titleVisibility: .visible) {
            Button("Delete forever", role: .destructive) { Task { await deleteFromLibrary() } }
        } message: {
            Text(selected.count == 1
                 ? "This permanently deletes this track and its file from your whole Plexamp library \u{2014} not just this playlist. This cannot be undone."
                 : "This permanently deletes these tracks and their files from your whole Plexamp library \u{2014} not just this playlist. This cannot be undone.")
        }
        .confirmationDialog("Delete Playlist", isPresented: $confirmPlaylistDelete, titleVisibility: .visible) {
            Button("Delete playlist", role: .destructive) {
                Task { if await store.deletePlaylist(key) { dismiss() } }
            }
        } message: {
            Text("Delete the playlist \u{201C}\(playlist?.title ?? "")\u{201D}? Only the playlist is removed \u{2014} all the songs stay in your library.")
        }
    }

    // MARK: pieces

    private var header: some View {
        HStack(alignment: .center, spacing: Space.l) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface2)
                Image(systemName: "music.note.list").font(.system(size: 30, weight: .light)).foregroundStyle(Palette.text3)
                if playlist?.thumb != nil { Artwork(url: store.absURL(playlist?.thumb), size: 104) }
            }
            .frame(width: 104, height: 104)
            VStack(alignment: .leading, spacing: Space.s) {
                Text(playlist?.title ?? "").font(Type_.title).foregroundStyle(Palette.text).lineLimit(2)
                let n = tracks?.count ?? playlist?.count ?? 0
                Text("\(n) track\(n == 1 ? "" : "s")" + (MFmt2.hoursMinutes(ms: playlist?.duration).isEmpty ? "" : " · \(MFmt2.hoursMinutes(ms: playlist?.duration))"))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                HStack(spacing: Space.s) {
                    Button { mergeOpen = true } label: { Label("Add to playlist", systemImage: "arrow.triangle.merge") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        .disabled(all.isEmpty)
                    Menu {
                        Button(role: .destructive) { confirmPlaylistDelete = true } label: { Label("Delete playlist", systemImage: "trash") }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.text2)
                            .frame(width: 40, height: 36)
                            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    }
                    .accessibilityLabel("More")
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func originRow(_ t: MTracker) -> some View {
        HStack(spacing: Space.m) {
            Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(accent)
            Text("Tracking Spotify \u{201C}\(t.name ?? "")\u{201D} · \(t.counts?.added ?? 0) auto-added")
                .font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(2)
            Spacer(minLength: Space.s)
            Button("Manage") { navigate(.tracker(t.id)) }.font(Type_.caption.weight(.semibold))
        }
        .padding(Space.m)
        .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
    }

    @ViewBuilder private var controls: some View {
        TextField("", text: $query, prompt: Text("Filter by title, artist, album…").foregroundColor(Palette.text3))
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .font(Type_.callout).foregroundStyle(Palette.text)
            .padding(.horizontal, Space.m).frame(height: 40)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        ScrollView(.horizontal) {
            HStack(spacing: Space.s) {
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(trackSorts.indices, id: \.self) { i in Text(trackSorts[i].1).tag(trackSorts[i].0) }
                    }
                } label: { ChipLabel(text: trackSorts.first { $0.0 == sort }?.1 ?? "Sort", on: false, menu: true) }
                if autoCount > 0 {
                    Button { originFilter = "all" } label: { ChipLabel(text: "All \(all.count)", on: originFilter == "all") }.buttonStyle(.plain)
                    Button { originFilter = "yours" } label: { ChipLabel(text: "Yours \(all.count - autoCount)", on: originFilter == "yours") }.buttonStyle(.plain)
                    Button { originFilter = "auto" } label: { ChipLabel(text: "Auto-added \(autoCount)", on: originFilter == "auto") }.buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
        HStack {
            if selecting {
                let ids = view.map(\.id)
                let allOn = !ids.isEmpty && ids.allSatisfy { selected.contains($0) }
                Button(allOn ? "Deselect all" : "Select all") {
                    withAnimation(Motion.quick) {
                        if allOn { ids.forEach { selected.remove($0) } } else { ids.forEach { selected.insert($0) } }
                    }
                }
                .font(Type_.caption.weight(.semibold))
            }
            Spacer()
            Text(selected.isEmpty ? "\(view.count)" + (view.count != all.count ? " of \(all.count)" : "") + " tracks" : "\(selected.count) selected")
                .font(Type_.caption).foregroundStyle(Palette.text3)
        }
        .animation(Motion.quick, value: selecting)
    }

    @ViewBuilder private var list: some View {
        if tracks == nil && error == nil {
            VStack(spacing: Space.m) { ForEach(0..<6, id: \.self) { _ in LoadingRow().padding(.horizontal, -Space.l) } }
        } else if all.isEmpty && tracks != nil {
            EmptyNote(text: "Empty playlist").frame(maxWidth: .infinity).padding(.vertical, Space.xl)
        } else if view.isEmpty {
            EmptyNote(text: "No tracks match your search").frame(maxWidth: .infinity).padding(.vertical, Space.xl)
        } else {
            LazyVStack(spacing: 2) {
                ForEach(view) { t in
                    let on = selected.contains(t.id)
                    let a = auto[t.key]
                    Button {
                        guard selecting else { return }
                        withAnimation(Motion.quick) { if on { selected.remove(t.id) } else { selected.insert(t.id) } }
                    } label: {
                        HStack(spacing: Space.m) {
                            if selecting { SelectBox(on: on).transition(.move(edge: .leading).combined(with: .opacity)) }
                            Artwork(url: store.absURL(t.thumb), size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(t.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                    if let a { Pill(text: a.goneSince != nil ? "Auto · off Spotify" : "Auto", tone: .info) }
                                }
                                Text([t.artist, t.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                            }
                            Spacer(minLength: Space.s)
                            Text(MFmt.duration(ms: t.duration)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                        }
                        .padding(.horizontal, Space.s).padding(.vertical, 6)
                        .background(on ? accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            selecting = true; selected = [t.id]; copyOpen = true
                        } label: { Label("Copy to…", systemImage: "plus.square.on.square") }
                        Button {
                            selecting = true; selected = [t.id]; renameText = t.title ?? ""; renameOpen = true
                        } label: { Label("Rename", systemImage: "pencil") }
                        Button(role: .destructive) {
                            Task { _ = await store.removeFromPlaylist(key, itemIds: [t.itemId]); await load() }
                        } label: { Label("Remove from playlist", systemImage: "minus.circle") }
                    }
                }
            }
        }
    }

    private var selectionBar: some View {
        let n = selected.count
        return VStack(spacing: Space.s) {
            HStack {
                Text("\(n) selected").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
            HStack(spacing: Space.s) {
                barButton("Remove", "minus.circle") { Task { await removeSelected() } }
                barButton("Copy to…", "plus.square.on.square") { copyOpen = true }
                if n == 1 {
                    barButton("Rename", "pencil") { renameText = selectedTracks.first?.title ?? ""; renameOpen = true }
                }
                barButton("Delete", "trash", destructive: true) { confirmLibraryDelete = true }
            }
        }
        .padding(Space.m)
        .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
        .padding(.horizontal, Space.m)
        .disabled(busy)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private func barButton(_ t: String, _ sym: String, destructive: Bool = false, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 3) {
                Image(systemName: sym).font(.system(size: 16, weight: .medium))
                Text(t).font(Type_.micro)
            }
            .foregroundStyle(destructive ? Palette.bad : Palette.text)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel(destructive ? "Delete from library" : t)
    }

    // MARK: actions

    private func load() async {
        do {
            let t = try await store.playlistTracks(key)
            let o = await store.origins(key)
            withAnimation(Motion.standard) {
                tracks = t
                origins = o
                error = nil
                selected = selected.intersection(Set(t.map(\.id)))
            }
            ScreenMemo.set("music.playlist.\(key)", t)
            ScreenMemo.set("music.playlist.origins.\(key)", o)
            if store.playlists.isEmpty { await store.loadPlaylists() }
            if Demo.isOn, Demo.screen == "music.playlist.select", selected.isEmpty {
                selecting = true
                selected = Set(t.prefix(2).map(\.id))
            }
            if Demo.isOn, Demo.screen == "music.playlist.merge", !mergeOpen { mergeOpen = true }
        } catch is CancellationError {
        } catch let e {
            if tracks == nil { error = e.localizedDescription }
        }
    }

    private func removeSelected() async {
        busy = true
        let ids = selectedTracks.map(\.itemId).filter { !$0.isEmpty }
        if await store.removeFromPlaylist(key, itemIds: ids) { selected = [] }
        await load()
        busy = false
    }

    private func rename() async {
        let t = renameText.trimmingCharacters(in: .whitespaces)
        guard let tr = selectedTracks.first, !t.isEmpty, t != tr.title else { return }
        busy = true
        if await store.renameTrack(ratingKey: tr.key, title: t) { selected = [] }
        await load()
        busy = false
    }

    private func deleteFromLibrary() async {
        busy = true
        let keys = selectedTracks.map(\.key)
        if await store.deleteFromLibrary(ratingKeys: keys) { selected = [] }
        await load()
        busy = false
    }
}

// MARK: - Add this playlist into another (website: merge sheet in Playlists.jsx)

struct MergeSheet: View {
    @ObservedObject var store: MusicStore
    let source: MPlaylist?
    let count: Int
    let done: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var dest: String?
    @State private var deleteSource = false
    @State private var working = false

    private var dests: [MPlaylist] {
        store.playlists.filter { $0.key != source?.key }.sorted { a, b in
            if (a.lastMergedAt ?? 0) != (b.lastMergedAt ?? 0) { return (a.lastMergedAt ?? 0) > (b.lastMergedAt ?? 0) }
            return (a.addedAt ?? 0) > (b.addedAt ?? 0)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("Add all \(count) tracks from \(source?.title ?? "this playlist") into another playlist. Tracks already in the destination are skipped \u{2014} no duplicates.")
                        .font(Type_.callout).foregroundStyle(Palette.text2)
                    VStack(spacing: 2) {
                        ForEach(dests) { p in
                            ChoiceRow(title: p.title ?? "", hint: "\(p.count) track\(p.count == 1 ? "" : "s")", on: dest == p.key) { dest = p.key }
                        }
                    }
                    if dests.isEmpty { EmptyNote(text: "No other playlists") }
                    Toggle(isOn: $deleteSource) {
                        Text("Delete \u{201C}\(source?.title ?? "")\u{201D} after adding").font(Type_.callout).foregroundStyle(Palette.text)
                    }
                    .tint(Palette.bad)
                    .padding(.top, Space.s)
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .safeAreaInset(edge: .bottom) {
                Button(working ? "Adding…" : deleteSource ? "Add & delete" : "Add tracks") { Task { await go() } }
                    .buttonStyle(PrimaryButtonStyle(destructive: deleteSource))
                    .disabled(working || dest == nil)
                    .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                    .background(.bar)
            }
            .navigationTitle("Add to playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(working)
        .modifier(ToastHost(toaster: store.toaster))
        .onAppear { if Demo.isOn, dest == nil { dest = dests.first?.key } }
    }

    private func go() async {
        guard let src = source?.key, let dest else { return }
        working = true
        let r = await store.mergePlaylist(src, into: dest, deleteSource: deleteSource)
        working = false
        guard let r else { return }
        dismiss()
        if r.deletedSource == true {
            try? await Task.sleep(nanoseconds: 350_000_000)
            done(true)
        }
    }
}

// MARK: - One live tracker (website: TrackerModal in LiveTracking.jsx)

private let itemStateOrder = ["pending", "failed", "added", "notified", "skipped", "dismissed", "capped", "removed"]
private let itemStateLabel: [String: (String, Tone)] = [
    "added": ("In playlist", .ok), "pending": ("Downloading", .info), "failed": ("Download failed", .bad),
    "removed": ("Removed", .neutral), "capped": ("Dropped (limit)", .neutral), "dismissed": ("You removed it", .neutral),
    "skipped": ("Not owned, skipped", .neutral), "notified": ("New on Spotify", .warn),
]
private let logKinds: [(String, String)] = [("added", "Added"), ("queued", "Downloading"), ("removed", "Removed"),
                                            ("gone", "Left Spotify"), ("back", "Back on Spotify"), ("failed", "Failed"),
                                            ("noticed", "New on Spotify"), ("skipped", "Skipped (not owned)")]

struct TrackerPage: View {
    @ObservedObject var store: MusicStore
    let trackerId: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.musicNavigate) private var navigate
    @State private var t: MTracker?
    @State private var error: String?
    @State private var tab = "songs"
    @State private var busy: String?
    @State private var settingsOpen = false
    @State private var confirmStop = false
    @State private var confirmRemove = false

    init(store: MusicStore, trackerId: Int) {
        self.store = store
        self.trackerId = trackerId
        _t = State(initialValue: ScreenMemo.get("music.tracker.\(trackerId)"))
    }

    private var songs: [MTracker.Item] {
        (t?.items ?? []).filter { $0.origin == "tracker" }.sorted { a, b in
            let ia = itemStateOrder.firstIndex(of: a.state ?? "") ?? 99
            let ib = itemStateOrder.firstIndex(of: b.state ?? "") ?? 99
            if ia != ib { return ia < ib }
            return (a.addedAt ?? a.firstSeen ?? 0) > (b.addedAt ?? b.firstSeen ?? 0)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let t {
                    header(t)
                    stats(t)
                    if t.truncated == true {
                        Banner(tone: .warn, text: "The last check couldn't read this playlist's full song list from Spotify, so it only added songs and removed nothing. It retries on every check.")
                    }
                    if let e = t.lastError, !e.isEmpty { Banner(tone: .bad, text: e) }
                    actions(t)
                    Picker("", selection: $tab) { Text("Songs").tag("songs"); Text("Activity").tag("activity") }
                        .pickerStyle(.segmented)
                    if tab == "songs" { songList } else { activity(t) }
                } else if let error {
                    Banner(tone: .bad, text: error)
                } else {
                    LoadingBlock(height: 120)
                    LoadingBlock(height: 240)
                }
            }
            .padding(Space.l)
            .padding(.bottom, 110)
        }
        .background(Palette.bg)
        .refreshable { await load() }
        .navigationTitle(t?.name ?? "Live playlist")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await load()
            if Demo.isOn, Demo.screen == "music.tracker.activity" { tab = "activity" }
            if Demo.isOn, Demo.screen == "music.tracker.settings" { settingsOpen = true }
        }
        .task(id: (t?.counts?.pending ?? 0) > 0) {
            // While songs are downloading, keep the numbers moving.
            guard (t?.counts?.pending ?? 0) > 0 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await load()
            }
        }
        .sheet(isPresented: $settingsOpen) {
            if let t { TrackerSettingsSheet(store: store, tracker: t) { Task { await load() } } }
        }
        .confirmationDialog("Stop tracking \u{201C}\(t?.name ?? "")\u{201D}?", isPresented: $confirmStop, titleVisibility: .visible) {
            let n = t?.counts?.added ?? 0
            Button("Stop, keep the \(n) auto-added song\(n == 1 ? "" : "s")") { Task { await act("stop", ["undo": false]) } }
            if n > 0 {
                Button("Stop and take the \(n) auto-added song\(n == 1 ? "" : "s") out of the playlist", role: .destructive) {
                    Task { await act("stop", ["undo": true]) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("No more checks or downloads. Songs already in your library stay there either way.") }
        .confirmationDialog("Remove this tracker?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove tracker", role: .destructive) {
                Task { busy = "delete"; if await store.deleteTracker(trackerId) { dismiss() }; busy = nil }
            }
        } message: { Text("Its history and the Auto labels go with it. The playlist and its songs stay.") }
    }

    private func load() async {
        do {
            let r = try await store.tracker(trackerId)
            withAnimation(Motion.standard) { t = r; error = nil }
            ScreenMemo.set("music.tracker.\(trackerId)", r)
        } catch is CancellationError {
        } catch let e { if t == nil { error = e.localizedDescription } }
    }

    private func act(_ a: String, _ body: [String: Any] = [:]) async {
        busy = a
        _ = await store.trackerAction(trackerId, a, body)
        await load()
        busy = nil
    }

    // MARK: pieces

    private func header(_ t: MTracker) -> some View {
        HStack(spacing: Space.l) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface2)
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 24)).foregroundStyle(Palette.text3)
                if t.image != nil { Artwork(url: t.image.flatMap(URL.init(string:)), size: 76) }
            }
            .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(t.name ?? "").font(Type_.headline).foregroundStyle(Palette.text).lineLimit(2)
                    TrackerStatusPill(status: t.status)
                }
                Text((t.targetKind == "existing" ? "Feeding an existing playlist" : "Its own playlist")
                     + (t.status == "active" ? " · next check \(MFmt2.agoOrIn(t.nextCheck))" : ""))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer(minLength: 0)
        }
    }

    private func stats(_ t: MTracker) -> some View {
        let c = t.counts
        let items: [(String, Int)] = [("Auto-added", c?.added ?? 0), ("Downloading", c?.pending ?? 0),
                                      ("Already yours", c?.existing ?? 0), ("Removed", c?.removed ?? 0)]
        return HStack(spacing: Space.s) {
            ForEach(items.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(items[i].1)").font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text)
                        .contentTransition(.numericText())
                    Text(items[i].0).font(Type_.micro).foregroundStyle(Palette.text3).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
            }
        }
    }

    private func actions(_ t: MTracker) -> some View {
        FlowLayout(spacing: Space.s) {
            if t.status == "active" {
                actionButton("Check now", "arrow.clockwise", key: "check") { Task { await act("check") } }
                actionButton("Pause", "pause", key: "pause") { Task { await act("pause") } }
            }
            if t.status == "paused" || t.status == "stopped" {
                actionButton("Resume", "play", key: "resume") { Task { await act("resume") } }
            }
            if t.status != "orphaned" {
                actionButton("Settings", "slider.horizontal.3", key: "") { settingsOpen = true }
            }
            if let k = t.plexKey?.value, t.status != "orphaned" {
                actionButton("Open playlist", "music.note.list", key: "") {
                    if store.playlists.contains(where: { $0.key == k }) { navigate(.playlist(k)) }
                    else { store.toaster.show("That playlist hasn\u{2019}t been created yet", tone: .bad) }
                }
            }
            if t.status == "active" || t.status == "paused" {
                actionButton("Stop", "stop", key: "stop", tone: .bad) { confirmStop = true }
            }
            if t.status == "stopped" || t.status == "orphaned" {
                actionButton("Remove tracker", "trash", key: "delete", tone: .bad) { confirmRemove = true }
            }
        }
        .disabled(busy != nil)
    }

    private func actionButton(_ title: String, _ sym: String, key: String, tone: Tone = .neutral, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) {
                if busy == key && !key.isEmpty { ProgressView().controlSize(.mini) }
                else { Image(systemName: sym).font(.system(size: 12, weight: .semibold)) }
                Text(title).font(Type_.callout.weight(.medium))
            }
            .foregroundStyle(tone == .bad ? Palette.bad : Palette.text)
            .padding(.horizontal, Space.m).frame(height: 36)
            .background(Palette.surface2, in: Capsule())
        }
        .buttonStyle(PressScale())
    }

    @ViewBuilder private var songList: some View {
        if songs.isEmpty {
            EmptyNote(text: "Nothing added yet").frame(maxWidth: .infinity).padding(.vertical, Space.xl)
        }
        LazyVStack(spacing: 0) {
            ForEach(songs) { i in
                let st = itemStateLabel[i.state ?? ""] ?? (i.state ?? "", .neutral)
                let dim = ["removed", "capped", "dismissed", "skipped"].contains(i.state ?? "")
                HStack(spacing: Space.m) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                        Text((i.artist ?? "") + (i.addedAt != nil ? " · added \(MFmt2.agoOrIn(i.addedAt))" : "") + (i.goneSince != nil ? " · off Spotify" : ""))
                            .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                    }
                    Spacer(minLength: Space.s)
                    Pill(text: st.0, tone: st.1)
                }
                .padding(.vertical, Space.s)
                .opacity(dim ? 0.5 : 1)
                Divider().overlay(Palette.line)
            }
        }
    }

    @ViewBuilder private func activity(_ t: MTracker) -> some View {
        let log = t.log ?? []
        if log.isEmpty {
            EmptyNote(text: "No changes yet").frame(maxWidth: .infinity).padding(.vertical, Space.xl)
        }
        ForEach(log.indices, id: \.self) { li in
            let e = log[li]
            Card(padding: Space.m) {
                Text(MFmt2.agoOrIn(e.ts)).font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                if e.lists.values.allSatisfy({ $0.isEmpty }) {
                    Text("First check, nothing to change").font(Type_.caption).foregroundStyle(Palette.text3)
                }
                ForEach(logKinds.indices, id: \.self) { ki in
                    let k = logKinds[ki]
                    if let names = e.lists[k.0], !names.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(k.1) (\(names.count))").font(Type_.micro.weight(.bold)).foregroundStyle(Palette.text3)
                            Text(names.prefix(8).joined(separator: "\n") + (names.count > 8 ? "\nand \(names.count - 8) more" : ""))
                                .font(Type_.caption).foregroundStyle(Palette.text2)
                        }
                    }
                }
            }
        }
    }
}

struct TrackerSettingsSheet: View {
    @ObservedObject var store: MusicStore
    let tracker: MTracker
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var s = MTrackerSettings()
    @State private var working = false

    var body: some View {
        NavigationStack {
            ScrollView {
                TrackerSettingsForm(s: $s, showInitial: false).padding(Space.l)
            }
            .background(Palette.bg)
            .navigationTitle("Tracking settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(working ? "Saving…" : "Save") {
                        Task {
                            working = true
                            if await store.updateTracker(tracker.id, s) { saved(); dismiss() }
                            working = false
                        }
                    }
                    .disabled(working || s == tracker.settings)
                }
            }
        }
        .presentationDragIndicator(.visible)
        .modifier(ToastHost(toaster: store.toaster))
        .onAppear { s = tracker.settings }
    }
}
