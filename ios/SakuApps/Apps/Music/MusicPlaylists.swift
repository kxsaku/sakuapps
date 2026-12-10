import SwiftUI

// MARK: - Playlists tab (website: pages/Playlists.jsx, LiveTracking.jsx, PlaylistTrackManager.jsx)

private let playlistSorts: [(String, String)] = [("added", "Recently added"), ("oldest", "Oldest first"),
                                                 ("name", "Name (A–Z)"), ("tracks", "Most tracks")]

struct MusicPlaylists: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    @AppStorage("music.playlistSort") private var sort = "added"
    @State private var creating = false
    @State private var newName = ""
    @State private var importing = false
    @Environment(\.musicNavigate) private var navigate

    private var sorted: [MPlaylist] {
        let p = store.playlists
        switch sort {
        case "oldest": return p.sorted { ($0.addedAt ?? 0) < ($1.addedAt ?? 0) }
        case "name": return p.sorted { ($0.title ?? "").localizedCaseInsensitiveCompare($1.title ?? "") == .orderedAscending }
        case "tracks": return p.sorted { $0.count > $1.count }
        default: return p.sorted { ($0.addedAt ?? 0) > ($1.addedAt ?? 0) }
        }
    }
    private var liveKeys: Set<String> {
        Set(store.trackers.filter { $0.status == "active" }.compactMap { $0.plexKey?.value })
    }
    private var cardWidth: CGFloat { (UIScreen.main.bounds.width - Space.l * 2 - Space.m) / 2 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if store.playlistsLoaded {
                    let tracks = store.playlists.reduce(0) { $0 + $1.count }
                    Text("\(store.playlists.count) playlist\(store.playlists.count == 1 ? "" : "s") · \(tracks.formatted()) tracks")
                        .font(Type_.callout).foregroundStyle(Palette.text3)
                }
                HStack(spacing: Space.s) {
                    Button { importing = true } label: { Label("Import", systemImage: "square.and.arrow.down") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    Button { newName = ""; creating = true } label: { Label("New", systemImage: "plus") }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                    Spacer()
                    Menu {
                        Picker("Sort", selection: $sort) {
                            ForEach(playlistSorts.indices, id: \.self) { i in Text(playlistSorts[i].1).tag(playlistSorts[i].0) }
                        }
                    } label: {
                        ChipLabel(text: playlistSorts.first { $0.0 == sort }?.1 ?? "Sort", on: false, menu: true)
                    }
                }
                LiveSection(store: store)
                if !store.playlistsLoaded {
                    grid { ForEach(0..<4, id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 6) {
                            Placeholder(width: cardWidth, height: cardWidth)
                            Placeholder(width: cardWidth * 0.7, height: 12)
                        }
                    } }
                } else if store.playlists.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "music.note.list").font(.system(size: 32, weight: .light)).foregroundStyle(Palette.text3)
                        Text("No playlists yet").font(Type_.headline).foregroundStyle(Palette.text2)
                        Text("Create one or sync from Spotify").font(Type_.callout).foregroundStyle(Palette.text3)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 56)
                } else {
                    grid {
                        ForEach(sorted) { p in
                            NavigationLink(value: MusicRoute.playlist(p.key)) {
                                PlaylistCard(store: store, playlist: p, live: liveKeys.contains(p.key), width: cardWidth)
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    .animation(Motion.standard, value: sort)
                }
            }
            .padding(Space.l)
            .padding(.bottom, 110)
        }
        .background(Palette.bg)
        .refreshable { await store.loadPlaylists(); await store.loadTrackers() }
        .navigationTitle("Playlists")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task { await store.loadPlaylists() }
        .alert("New Playlist", isPresented: $creating) {
            TextField("Playlist name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                guard !n.isEmpty else { return }
                Task { await store.createPlaylist(n) }
            }
        }
        .sheet(isPresented: $importing) { ImportSheet(store: store) }
        .onAppear {
            if Demo.isOn, Demo.screen == "music.import" || Demo.screen == "music.import.live" { importing = true }
        }
    }

    private func grid<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)], spacing: Space.l, content: c)
    }
}

struct PlaylistCard: View {
    let store: MusicStore
    let playlist: MPlaylist
    let live: Bool
    let width: CGFloat
    @Environment(\.appAccent) private var accent
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                ZStack {
                    RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface2)
                    Image(systemName: "music.note.list").font(.system(size: 28, weight: .light)).foregroundStyle(Palette.text3)
                    if playlist.thumb != nil { Artwork(url: store.absURL(playlist.thumb), size: width) }
                }
                .frame(width: width, height: width)
                if live {
                    HStack(spacing: 4) {
                        Circle().fill(accent).frame(width: 6, height: 6)
                        Text("Live").font(Type_.micro.weight(.bold)).foregroundStyle(Palette.text)
                    }
                    .padding(.horizontal, 8).frame(height: 20)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(6)
                }
            }
            Text(playlist.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
            Text("\(playlist.count) track\(playlist.count == 1 ? "" : "s")" + (MFmt2.hoursMinutes(ms: playlist.duration).isEmpty ? "" : " · \(MFmt2.hoursMinutes(ms: playlist.duration))"))
                .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - Live playlists list

struct TrackerStatusPill: View {
    let status: String
    var body: some View {
        switch status {
        case "active": Pill(text: "Live", tone: .ok)
        case "paused": Pill(text: "Paused", tone: .warn)
        case "orphaned": Pill(text: "Playlist deleted", tone: .bad)
        default: Pill(text: "Stopped", tone: .neutral)
        }
    }
}

struct LiveSection: View {
    @ObservedObject var store: MusicStore
    @State private var health: String?

    var body: some View {
        Group {
            if !store.trackers.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel(text: "Live playlists")
                    if let h = health, h != "ok" {
                        Banner(tone: h == "down" ? .bad : .warn,
                               text: h == "down"
                               ? "SakuMusic can\u{2019}t read full playlists from Spotify right now. Trackers are only adding songs until this recovers; nothing is removed."
                               : "Spotify\u{2019}s main connection changed; SakuMusic switched to a backup and is still reading full playlists.")
                    }
                    VStack(spacing: 0) {
                        ForEach(store.trackers) { t in
                            NavigationLink(value: MusicRoute.tracker(t.id)) { row(t) }
                                .buttonStyle(RowPressStyle())
                            if t.id != store.trackers.last?.id { Divider().overlay(Palette.line).padding(.leading, 64) }
                        }
                    }
                    .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
                .transition(.opacity)
            }
        }
        .animation(Motion.standard, value: store.trackers.count)
        .task {
            // Website polls the list every 30 s so counts move while a check runs.
            while !Task.isCancelled {
                await store.loadTrackers()
                if !store.trackers.isEmpty { health = await store.readerHealth()?.state }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private func row(_ t: MTracker) -> some View {
        let c = t.counts
        var parts = ["\(c?.added ?? 0) auto-added"]
        if (c?.pending ?? 0) > 0 { parts.append("\(c?.pending ?? 0) downloading") }
        if (c?.failed ?? 0) > 0 { parts.append("\(c?.failed ?? 0) failed") }
        parts.append("checked \(MFmt2.agoOrIn(t.lastChecked))")
        return HStack(spacing: Space.m) {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Palette.surface3)
                Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 14)).foregroundStyle(Palette.text3)
                if t.image != nil { Artwork(url: t.image.flatMap(URL.init(string:)), size: 40) }
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(t.name ?? "Playlist").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    TrackerStatusPill(status: t.status)
                }
                Text(parts.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                if let e = t.lastError, !e.isEmpty {
                    Text(e).font(Type_.caption).foregroundStyle(Palette.bad).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.s + 2)
        .contentShape(Rectangle())
    }
}

// MARK: - Tracker settings (website: TrackerSettings in LiveTracking.jsx)

struct ChoiceRow: View {
    let title: String
    let hint: String
    let on: Bool
    var disabled = false
    let tap: () -> Void
    @Environment(\.appAccent) private var accent
    var body: some View {
        Button(action: tap) {
            HStack(alignment: .top, spacing: Space.m) {
                ZStack {
                    Circle().strokeBorder(on ? accent : Palette.lineStrong, lineWidth: 2).frame(width: 20, height: 20)
                    if on { Circle().fill(accent).frame(width: 10, height: 10) }
                }
                .padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    Text(hint).font(Type_.caption).foregroundStyle(Palette.text3)
                }
                Spacer(minLength: 0)
            }
            .padding(Space.m)
            .background(on ? Palette.surface2 : Color.clear, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.s, style: .continuous).strokeBorder(on ? accent.opacity(0.7) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .animation(Motion.quick, value: on)
    }
}

struct TrackerSettingsForm: View {
    @Binding var s: MTrackerSettings
    let showInitial: Bool

    private static let adds: [(String, String, String)] = [
        ("download", "Download and add them", "Songs you don\u{2019}t own are downloaded first"),
        ("owned", "Add only songs I already own", "Nothing new is downloaded"),
        ("notify", "Just list them here", "The Plex playlist is left alone")]
    private static let removes: [(String, String, String)] = [
        ("keep", "Keep them", "The playlist only grows"),
        ("remove", "Remove them too", "Mirrors Spotify; files stay in your library"),
        ("after", "Remove after a few days", "Gives you time to keep favourites")]
    private static let intervals: [(Int, String)] = [(1, "Every hour"), (6, "Every 6 hours"), (12, "Every 12 hours"), (24, "Once a day")]
    private static let caps: [(Int, String)] = [(0, "No limit"), (50, "50 songs"), (100, "100 songs"), (200, "200 songs"), (500, "500 songs")]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if showInitial {
                group("Start with") {
                    ChoiceRow(title: "Everything on it now", hint: "Then keep up with changes", on: s.initialMode == "all") { s.initialMode = "all" }
                    ChoiceRow(title: "Only songs added from now on", hint: "Today\u{2019}s songs are ignored", on: s.initialMode == "future") { s.initialMode = "future" }
                }
            }
            group("When songs are added on Spotify") {
                ForEach(Self.adds.indices, id: \.self) { i in
                    let o = Self.adds[i]
                    ChoiceRow(title: o.1, hint: o.2, on: s.addMode == o.0) { s.addMode = o.0 }
                }
            }
            group("When songs leave Spotify") {
                ForEach(Self.removes.indices, id: \.self) { i in
                    let o = Self.removes[i]
                    ChoiceRow(title: o.1, hint: o.2, on: s.removeMode == o.0) { s.removeMode = o.0 }
                }
                if s.removeMode == "after" {
                    Stepper(value: $s.removeAfterDays, in: 1...365) {
                        Text("After \(s.removeAfterDays) day\(s.removeAfterDays == 1 ? "" : "s") off Spotify")
                            .font(Type_.callout).foregroundStyle(Palette.text)
                    }
                    .padding(.horizontal, Space.m)
                    .transition(.opacity)
                }
            }
            HStack(alignment: .top, spacing: Space.m) {
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Check")
                    Picker("Check", selection: $s.intervalHours) {
                        ForEach(Self.intervals.indices, id: \.self) { i in Text(Self.intervals[i].1).tag(Self.intervals[i].0) }
                    }
                    .pickerStyle(.menu).tint(Palette.text)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 6) {
                    SectionLabel(text: "Auto-added limit")
                    Picker("Auto-added limit", selection: $s.maxSize) {
                        ForEach(Self.caps.indices, id: \.self) { i in Text(Self.caps[i].1).tag(Self.caps[i].0) }
                        if !Self.caps.contains(where: { $0.0 == s.maxSize }) { Text("\(s.maxSize)").tag(s.maxSize) }
                    }
                    .pickerStyle(.menu).tint(Palette.text)
                }
            }
            if s.maxSize > 0 {
                Text("Past \(s.maxSize) auto-added songs, the oldest ones drop off. Your own songs never count.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
        }
        .animation(Motion.standard, value: s.removeMode)
        .animation(Motion.standard, value: s.maxSize)
        .onAppear {
            if !Self.intervals.contains(where: { $0.0 == s.intervalHours }) {
                s.intervalHours = Self.intervals.min { abs($0.0 - s.intervalHours) < abs($1.0 - s.intervalHours) }?.0 ?? 6
            }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: title)
            c()
        }
    }
}

// MARK: - Import from Spotify (once or live)

struct ImportSheet: View {
    @ObservedObject var store: MusicStore
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var preview: MSpotifyPreview?
    @State private var previewing = false
    @State private var working = false
    @State private var name = ""
    @State private var kind = "once"
    @State private var mode = "all"
    @State private var target = "new"
    @State private var dest: MPlaylist?
    @State private var settings = MTrackerSettings()
    @State private var picking = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let p = preview { step2(p) } else { step1 }
                }
                .padding(Space.l)
                .padding(.bottom, Space.xl)
            }
            .background(Palette.bg)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(preview == nil ? "Import from Spotify" : (kind == "live" ? "Track live" : "Import"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if preview != nil {
                        Button("Back") { withAnimation(Motion.standard) { preview = nil; name = "" } }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { if let p = preview { actionBar(p) } }
        }
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(working)
        .modifier(ToastHost(toaster: store.toaster))
        .sheet(isPresented: $picking) {
            PlaylistPicker(store: store, title: "Add to which playlist?", note: nil, exclude: nil) { p in dest = p }
        }
        .task {
            guard Demo.isOn, Demo.screen == "music.import" || Demo.screen == "music.import.live" else { return }
            url = "https://open.spotify.com/playlist/demo0lantern"
            if Demo.screen == "music.import.live" { kind = "live" }
            await runPreview()
        }
    }

    private var step1: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Paste any Spotify playlist or Mix link. We'll read it and download only the tracks you don't already own \u{2014} nothing you have is ever downloaded twice.")
                .font(Type_.callout).foregroundStyle(Palette.text2)
            HStack(spacing: Space.s) {
                TextField("", text: $url, prompt: Text("https://open.spotify.com/playlist/...").foregroundColor(Palette.text3))
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .font(Type_.callout).foregroundStyle(Palette.text)
                    .submitLabel(.go).onSubmit { Task { await runPreview() } }
                    .padding(.horizontal, Space.m).frame(height: 46)
                    .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                Button {
                    if let s = UIPasteboard.general.string { url = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                } label: {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 16, weight: .medium)).frame(width: 46, height: 46)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Paste")
            }
            Button {
                Task { await runPreview() }
            } label: {
                if previewing { ProgressView().tint(Palette.bg) } else { Text("Preview") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(previewing || url.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func runPreview() async {
        guard url.range(of: #"playlist[:/][a-zA-Z0-9]+"#, options: .regularExpression) != nil else {
            store.toaster.show("Paste a Spotify playlist link", tone: .bad); return
        }
        previewing = true
        defer { previewing = false }
        do {
            let p = try await store.previewSpotify(url)
            withAnimation(Motion.standard) { preview = p; name = p.name ?? "" }
            if (p.toDownload ?? 0) == 0, mode == "new" { mode = "all" }
            if store.playlists.isEmpty { await store.loadPlaylists() }
        } catch is CancellationError {
            // The sheet went away mid-request; nothing to tell anyone.
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            store.toaster.show(error.localizedDescription.isEmpty ? "Could not read that playlist" : error.localizedDescription, tone: .bad)
        }
    }

    @ViewBuilder private func step2(_ p: MSpotifyPreview) -> some View {
        let total = p.total ?? 0
        let owned = p.inLibrary ?? 0
        let toDl = p.toDownload ?? 0
        HStack(spacing: Space.m) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.s).fill(Palette.surface3)
                if p.image != nil { Artwork(url: p.image.flatMap(URL.init(string:)), size: 64) }
            }
            .frame(width: 64, height: 64)
            TextField("Playlist name", text: $name)
                .font(Type_.headline).foregroundStyle(Palette.text)
                .padding(.horizontal, Space.m).frame(height: 46)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
        }
        Picker("", selection: $kind.animation(Motion.standard)) {
            Text("Import once").tag("once")
            Text("Track live").tag("live")
        }
        .pickerStyle(.segmented)
        Text("\(toDl) to download · \(owned) already yours (skipped) · \(total) tracks in the playlist")
            .font(Type_.caption).foregroundStyle(Palette.text2)
        if p.truncated == true {
            Banner(tone: .warn, text: "Spotify wouldn't hand over the full list just now, so only the first \(total) songs are shown. Try again in a few minutes.")
        }
        trackList(p.tracks ?? [])
        if kind == "once" {
            Text("When it's done, make a Plex playlist that contains:").font(Type_.callout).foregroundStyle(Palette.text2)
            VStack(spacing: 2) {
                ChoiceRow(title: "Everything in this playlist (\(total) tracks)",
                          hint: owned > 0 ? "the \(owned) you own plus the \(toDl) new \u{2014} a copy of the Spotify playlist" : "a copy of the Spotify playlist",
                          on: mode == "all") { mode = "all" }
                ChoiceRow(title: "Only the \(toDl) new track\(toDl == 1 ? "" : "s")", hint: "skips the ones already in your library",
                          on: mode == "new", disabled: toDl == 0) { mode = "new" }
                ChoiceRow(title: "No playlist", hint: "just add the music to your library", on: mode == "none") { mode = "none" }
            }
        } else {
            Text("SakuMusic re-reads this playlist on a schedule and updates Plex to match, using the rules below.")
                .font(Type_.callout).foregroundStyle(Palette.text2)
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel(text: "Put the songs in")
                Picker("", selection: $target.animation(Motion.standard)) {
                    Text("A new playlist").tag("new")
                    Text("One I already have").tag("existing")
                }
                .pickerStyle(.segmented)
                if target == "existing" {
                    Button { picking = true } label: {
                        HStack {
                            Text(dest?.title ?? "Choose a playlist").font(Type_.callout.weight(.medium))
                                .foregroundStyle(dest == nil ? Palette.text3 : Palette.text)
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)).foregroundStyle(Palette.text3)
                        }
                        .padding(.horizontal, Space.m).frame(height: 46)
                        .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    Text("Songs already in it are never removed or moved. New songs go at the end and are labelled Auto in SakuMusic.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
            TrackerSettingsForm(s: $settings, showInitial: true)
        }
    }

    private func trackList(_ tracks: [MSpotifyPreview.Track]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(tracks.indices, id: \.self) { i in
                    let t = tracks[i]
                    HStack(spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.title ?? "").font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                            Text(t.artist ?? "").font(Type_.micro).foregroundStyle(Palette.text3).lineLimit(1)
                        }
                        Spacer(minLength: Space.s)
                        Text(t.inLibrary == true ? "Owned" : "New").font(Type_.micro.weight(.semibold))
                            .foregroundStyle(t.inLibrary == true ? Palette.ok : Palette.text2)
                    }
                    .padding(.horizontal, Space.m).padding(.vertical, 6)
                }
            }
        }
        .frame(maxHeight: 220)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
    }

    private func actionBar(_ p: MSpotifyPreview) -> some View {
        let toDl = p.toDownload ?? 0
        let label: String
        if working { label = "Starting…" }
        else if kind == "live" { label = "Start tracking" }
        else if toDl == 0 { label = mode == "none" ? "Nothing to do" : "Create playlist" }
        else { label = "Download \(toDl)" + (mode == "none" ? "" : " + create playlist") }
        return Button(label) { Task { await go(p) } }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(working || (kind == "once" && toDl == 0 && mode == "none"))
            .padding(.horizontal, Space.l).padding(.vertical, Space.m)
            .background(.bar)
    }

    private func go(_ p: MSpotifyPreview) async {
        let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? (p.name ?? "") : name.trimmingCharacters(in: .whitespaces)
        if kind == "live" {
            if target == "existing" && dest == nil { store.toaster.show("Pick the Plex playlist to add to", tone: .bad); return }
            working = true
            let ok = await store.createTracker(url: url, target: target, plexKey: target == "existing" ? dest?.key : nil, name: n, settings: settings)
            working = false
            if ok {
                dismiss()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await store.loadPlaylists()
            }
        } else {
            working = true
            let ok = await store.syncSpotify(url: url, name: n, newOnly: mode == "new", createPlaylist: mode != "none")
            working = false
            if ok {
                dismiss()
                if mode != "none" {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    await store.loadPlaylists()
                }
            }
        }
    }
}

/// Pick a destination playlist (copy, merge, live target). Recently used destinations first.
struct PlaylistPicker: View {
    @ObservedObject var store: MusicStore
    let title: String
    let note: String?
    let exclude: String?
    let pick: (MPlaylist) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var list: [MPlaylist] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.playlists
            .filter { $0.key != exclude }
            .filter { q.isEmpty || ($0.title ?? "").lowercased().contains(q) }
            .sorted { a, b in
                if (a.lastMergedAt ?? 0) != (b.lastMergedAt ?? 0) { return (a.lastMergedAt ?? 0) > (b.lastMergedAt ?? 0) }
                return (a.addedAt ?? 0) > (b.addedAt ?? 0)
            }
    }

    var body: some View {
        NavigationStack {
            List {
                if let note { Text(note).font(Type_.caption).foregroundStyle(Palette.text3).listRowBackground(Color.clear) }
                ForEach(list) { p in
                    Button {
                        pick(p)
                        dismiss()
                    } label: {
                        HStack(spacing: Space.m) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 6).fill(Palette.surface3)
                                if p.thumb != nil { Artwork(url: store.absURL(p.thumb), size: 40) }
                            }
                            .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                Text("\(p.count) track\(p.count == 1 ? "" : "s")").font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                        }
                    }
                    .listRowBackground(Palette.surface1)
                }
                if list.isEmpty { EmptyNote(text: "No other playlists").listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .searchable(text: $query, prompt: "Find a playlist")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { if store.playlists.isEmpty { await store.loadPlaylists() } }
    }
}
