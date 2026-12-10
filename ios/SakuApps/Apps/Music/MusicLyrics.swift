import SwiftUI

// MARK: - Lyrics manager (website: pages/Lyrics.jsx)

private let lyricsStatus: [String: (String, Tone)] = [
    "saved": ("Saved", .ok), "not_found": ("No match", .neutral), "instrumental": ("Instrumental", .info),
    "no_file": ("No file", .bad), "error": ("Error", .bad),
]
private func lyricsLabel(_ s: String?) -> (String, Tone) {
    let k = s ?? ""
    return lyricsStatus[k] ?? (k, .neutral)
}

struct LyricsManager: View {
    @ObservedObject var store: MusicStore
    @State private var scan: MLyricsScan?
    @State private var missing: [MPlexTrack]?            // local copy so blacklisting removes rows at once
    @State private var query = ""
    @State private var selected: Set<String> = []
    @State private var blacklist: [MLyricsBlacklisted] = []
    @State private var showBlacklist = false
    @State private var scanRequested = false
    @Environment(\.appAccent) private var accent

    init(store: MusicStore) {
        self.store = store
        // Last coverage scan this session: draw it now, refresh in place.
        let s: MLyricsScan? = ScreenMemo.get("music.lyrics.scan")
        _scan = State(initialValue: s)
        _missing = State(initialValue: ScreenMemo.get("music.lyrics.missing", as: [MPlexTrack].self) ?? s?.data?.missing)
        _blacklist = State(initialValue: ScreenMemo.get("music.lyrics.blacklist", as: [MLyricsBlacklisted].self) ?? [])
    }

    private var job: MLyricsJob? { store.lyricsJob }
    private var running: Bool { job?.isRunning == true }
    private var scanning: Bool { scan?.running == true || scanRequested }
    private var filtered: [MPlexTrack] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = missing ?? []
        guard !q.isEmpty else { return all }
        return all.filter { "\($0.artist ?? "") \($0.title ?? "")".lowercased().contains(q) }
    }
    private var shown: [MPlexTrack] { Array(filtered.prefix(400)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Find and fetch lyrics across your library").font(Type_.callout).foregroundStyle(Palette.text2)
                if let e = scan?.error { Banner(tone: .bad, text: "Last scan failed: \(e)") }
                if let d = scan?.data { coverage(d) }
                else if scanning { LoadingBlock(height: 110) }
                if running, let j = job { jobCard(j) }
                if !running, let j = job, let s = j.summary, !s.isEmpty { lastSummary(j, s) }
                if showBlacklist { blacklistPanel }
                if let d = scan?.data { missingList(d) }
            }
            .padding(Space.l)
            .padding(.bottom, selected.isEmpty || running ? 110 : 180)
        }
        .background(Palette.bg)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Lyrics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(scanning ? "Scanning…" : "Rescan") { Task { await rescan() } }.disabled(scanning)
            }
        }
        .overlay(alignment: .bottom) { if !selected.isEmpty && !running { selectionBar.padding(.bottom, 64) } }
        .animation(Motion.standard, value: selected.isEmpty)
        .animation(Motion.standard, value: running)
        .onAppear { store.lyricsPageOpen = true }
        .onDisappear { store.lyricsPageOpen = false; ScreenMemo.set("music.lyrics.missing", missing) }
        .task {
            let s = await store.lyricsScan(force: false)
            apply(s)
            blacklist = await store.lyricsBlacklist()
            ScreenMemo.set("music.lyrics.blacklist", blacklist)
            await store.pollLyricsJob()
        }
        .task(id: scan?.running == true) {
            // Poll the scan while it runs (website: every 2.5 s).
            while scan?.running == true && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                apply(await store.lyricsScan(force: false))
            }
        }
        .task(id: running) {
            // Poll the job while it runs (website: every 1.5 s); a finished job refreshes the coverage.
            guard running else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let j = await store.pollLyricsJob()
                if j?.isRunning != true {
                    apply(await store.lyricsScan(force: true))
                    break
                }
            }
        }
    }

    private func apply(_ s: MLyricsScan?) {
        guard let s else { return }
        let changed = s.data?.scanned_at != scan?.data?.scanned_at
        withAnimation(Motion.standard) {
            scan = s
            scanRequested = false
            ScreenMemo.set("music.lyrics.scan", s)
            if changed || missing == nil, let m = s.data?.missing { missing = m }
        }
    }

    private func rescan() async {
        scanRequested = true
        apply(await store.lyricsScan(force: true))
    }

    // MARK: sections

    private func coverage(_ d: MLyricsScan.Coverage) -> some View {
        let total = d.total ?? 0
        let have = d.withLyrics ?? 0
        let pct = total > 0 ? Int((Double(have) / Double(total) * 100).rounded()) : 0
        return Card {
            HStack {
                Text("\(pct)% have lyrics").font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                Text("\(have.formatted()) / \(total.formatted())").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
            ProgressView(value: Double(have), total: Double(max(total, 1))).tint(accent)
            HStack(spacing: 4) {
                Text("\((d.missingCount ?? 0).formatted()) missing").font(Type_.caption.weight(.semibold)).foregroundStyle(Palette.text2)
                if (d.blacklisted ?? 0) > 0 {
                    Text("·").font(Type_.caption).foregroundStyle(Palette.text3)
                    Button("\(d.blacklisted ?? 0) blacklisted") {
                        withAnimation(Motion.standard) { showBlacklist.toggle() }
                        if showBlacklist { Task { blacklist = await store.lyricsBlacklist() } }
                    }
                    .font(Type_.caption).foregroundStyle(Palette.text3).underline()
                }
            }
        }
    }

    private func jobCard(_ j: MLyricsJob) -> some View {
        Card {
            HStack {
                Text("Fetching lyrics (\(j.label ?? ""))").font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                Button("Stop") { Task { await store.cancelLyricsJob() } }
                    .font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.bad)
            }
            Text("\(j.done ?? 0) / \(j.total ?? 0)").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            ProgressView(value: Double(j.done ?? 0), total: Double(max(j.total ?? 0, 1))).tint(accent)
            resultsFeed(j.results ?? [], title: nil)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func lastSummary(_ j: MLyricsJob, _ s: [String: Int]) -> some View {
        Card(padding: Space.m) {
            Text("Last fetch").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            FlowLayout(spacing: 6) {
                ForEach(s.keys.sorted(), id: \.self) { k in
                    let l = lyricsLabel(k)
                    Pill(text: "\(l.0): \(s[k] ?? 0)", tone: l.1)
                }
            }
            resultsFeed((j.results ?? []).filter { $0.status != "saved" }, title: "Didn't get lyrics:")
        }
    }

    @ViewBuilder private func resultsFeed(_ results: [MLyricsJob.Result], title: String?) -> some View {
        if !results.isEmpty {
            let recent = Array(results.suffix(40).reversed())
            VStack(alignment: .leading, spacing: 4) {
                if let title { Text(title).font(Type_.caption).foregroundStyle(Palette.text3) }
                ForEach(recent.indices, id: \.self) { i in
                    let r = recent[i]
                    let l = lyricsLabel(r.status)
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text(l.0).font(Type_.micro).foregroundStyle(l.1 == .neutral ? Palette.text3 : l.1.color).frame(width: 78, alignment: .leading)
                        Text("\(r.title ?? "") · \(r.artist ?? "")" + (r.status != "saved" && !(r.reason ?? "").isEmpty ? ", \(r.reason ?? "")" : ""))
                            .font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(2)
                    }
                }
            }
            .padding(.top, 4)
        }
    }

    private var blacklistPanel: some View {
        Card(padding: Space.m) {
            Text("Blacklisted (\(blacklist.count))").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            if blacklist.isEmpty { EmptyNote(text: "Nothing blacklisted.") }
            ForEach(blacklist) { b in
                HStack {
                    (Text(b.title ?? "").font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text)
                     + Text(" · \(b.artist ?? "")").font(Type_.caption).foregroundStyle(Palette.text3))
                        .lineLimit(1)
                    Spacer()
                    Button("Restore") {
                        Task { await store.unblacklistLyrics(b.id); blacklist = await store.lyricsBlacklist() }
                    }
                    .font(Type_.caption.weight(.semibold))
                }
            }
        }
        .transition(.opacity)
    }

    @ViewBuilder private func missingList(_ d: MLyricsScan.Coverage) -> some View {
        HStack(spacing: Space.s) {
            TextField("", text: $query, prompt: Text("Filter missing tracks…").foregroundColor(Palette.text3))
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .font(Type_.callout).foregroundStyle(Palette.text)
                .padding(.horizontal, Space.m).frame(height: 40)
                .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            Button("Fetch all (\((d.missingCount ?? 0).formatted()))") {
                Task { if await store.startLyricsFetch(ratingKeys: nil, label: "all missing") != nil { selected = [] } }
            }
            .buttonStyle(PrimaryButtonStyle()).frame(width: 150)
            .disabled(running || (d.missingCount ?? 0) == 0)
        }
        HStack {
            Button("Select shown") {
                let keys = shown.map(\.key)
                let allOn = !keys.isEmpty && keys.allSatisfy { selected.contains($0) }
                if allOn { keys.forEach { selected.remove($0) } } else { keys.forEach { selected.insert($0) } }
            }
            .font(Type_.caption.weight(.semibold))
            Spacer()
            Text("\(filtered.count.formatted()) missing" + (filtered.count > 400 ? " (showing first 400)" : ""))
                .font(Type_.caption).foregroundStyle(Palette.text3)
        }
        if filtered.isEmpty {
            EmptyNote(text: (missing ?? []).isEmpty ? "Every track has lyrics" : "No missing tracks match your filter")
                .padding(.vertical, Space.xl)
        }
        LazyVStack(spacing: 2) {
            ForEach(shown) { t in
                let on = selected.contains(t.key)
                HStack(spacing: Space.m) {
                    Button {
                        if on { selected.remove(t.key) } else { selected.insert(t.key) }
                    } label: {
                        HStack(spacing: Space.m) {
                            SelectBox(on: on)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                Text(t.artist ?? "").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        Task {
                            await store.blacklistLyrics(t)
                            withAnimation(Motion.standard) { missing?.removeAll { $0.key == t.key } }
                            selected.remove(t.key)
                            blacklist = await store.lyricsBlacklist()
                        }
                    } label: {
                        Image(systemName: "nosign").font(.system(size: 14, weight: .medium)).foregroundStyle(Palette.text3)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Blacklist (never has lyrics)")
                }
                .padding(.horizontal, Space.s).padding(.vertical, 6)
                .background(on ? accent.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
            }
        }
    }

    private var selectionBar: some View {
        HStack(spacing: Space.m) {
            Text("\(selected.count) selected").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
            Button("Clear") { withAnimation(Motion.standard) { selected = [] } }.font(Type_.callout).foregroundStyle(Palette.text3)
            Spacer()
            Button("Fetch lyrics") {
                let keys = Array(selected)
                Task { if await store.startLyricsFetch(ratingKeys: keys, label: "\(keys.count) selected") != nil { selected = [] } }
            }
            .buttonStyle(PrimaryButtonStyle()).frame(width: 140)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m)
        .background(Palette.surface3, in: RoundedRectangle(cornerRadius: Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.l, style: .continuous).strokeBorder(Palette.lineStrong, lineWidth: 1))
        .padding(.horizontal, Space.m)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct SelectBox: View {
    let on: Bool
    @Environment(\.appAccent) private var accent
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(on ? accent : Palette.lineStrong, lineWidth: 2)
                .background(on ? accent : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            if on { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Palette.bg) }
        }
        .frame(width: 22, height: 22)
        .animation(Motion.quick, value: on)
    }
}

/// Lyrics-fetch progress shown on every screen while a server-side job runs (website: the lyrics pill in Layout).
struct LyricsPill: View {
    @ObservedObject var store: MusicStore
    let open: () -> Void
    @Environment(\.appAccent) private var accent

    var body: some View {
        if let j = store.lyricsJob, j.isRunning, !store.lyricsPageOpen {
            HStack(spacing: Space.m) {
                Image(systemName: "text.quote").font(.system(size: 14, weight: .semibold)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fetching lyrics · \(j.done ?? 0)/\(j.total ?? 0)").font(Type_.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Palette.text)
                    ProgressView(value: Double(j.done ?? 0), total: Double(max(j.total ?? 0, 1))).tint(accent)
                }
                Button("Stop") { Task { await store.cancelLyricsJob() } }
                    .font(Type_.caption.weight(.bold)).foregroundStyle(Palette.bad)
                    .frame(minWidth: 44, minHeight: 36)
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            .background(Palette.surface3, in: Capsule())
            .overlay(Capsule().strokeBorder(accent.opacity(0.6), lineWidth: 1))
            .padding(.horizontal, Space.s)
            .contentShape(Capsule())
            .onTapGesture(perform: open)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

// MARK: - Song details (website: components/TrackDetail.jsx)

struct TrackDetailSheet: View {
    @ObservedObject var store: MusicStore
    @ObservedObject var preview: PreviewPlayer
    let track: MTrack
    let navigate: (MusicRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var lyrics: MTrackLyrics?
    @State private var loading = true

    init(store: MusicStore, track: MTrack, navigate: @escaping (MusicRoute) -> Void) {
        _store = ObservedObject(wrappedValue: store)
        _preview = ObservedObject(wrappedValue: store.preview)
        self.track = track
        self.navigate = navigate
        if let l: MTrackLyrics = ScreenMemo.get("music.tracklyrics.\(track.id)") {
            _lyrics = State(initialValue: l)
            _loading = State(initialValue: false)
        }
    }

    private var lyricText: String {
        let raw = lyrics?.synced ?? lyrics?.plain ?? ""
        return raw.replacingOccurrences(of: #"\[\d+:\d+\.\d+\]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        let playing = preview.current?.id == track.id && preview.playing
        NavigationStack {
            ScrollView {
                VStack(spacing: Space.l) {
                    ZStack {
                        RoundedRectangle(cornerRadius: Radius.m, style: .continuous).fill(Palette.surface2)
                        Image(systemName: "music.note").font(.system(size: 40, weight: .light)).foregroundStyle(Palette.text3)
                        Artwork(url: track.art, size: 180)
                    }
                    .frame(width: 180, height: 180)
                    VStack(spacing: 4) {
                        Text(track.displayTitle).font(Type_.title).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                        if let a = track.artists?.first, let id = a.routeId {
                            Button(track.artistLine) { dismiss(); navigate(.artist(id)) }
                                .font(Type_.callout.weight(.medium))
                        } else {
                            Text(track.artistLine).font(Type_.callout).foregroundStyle(Palette.text2)
                        }
                        let sub = [track.album?.name, track.duration_ms.map { MFmt.duration(ms: $0) }].compactMap { $0 }.filter { !$0.isEmpty }
                        if !sub.isEmpty { Text(sub.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3) }
                    }
                    HStack(spacing: Space.s) {
                        Button {
                            store.preview.toggle(track)
                        } label: {
                            Label(playing ? "Pause" : "Preview", systemImage: playing ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                        if let al = track.album?.id?.value, al.hasPrefix("dz_album") {
                            Button { dismiss(); navigate(.album(al)) } label: { Label("Go to album", systemImage: "square.stack") }
                                .buttonStyle(SecondaryButtonStyle(compact: true))
                        }
                        DownloadButton(store: store, track: track)
                            .background(Palette.surface3, in: Circle())
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(text: "Lyrics")
                        if loading {
                            LoadingBlock(height: 100)
                        } else if !lyricText.isEmpty {
                            Text(lyricText).font(Type_.callout).foregroundStyle(Palette.text2).lineSpacing(6)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(Space.l)
                                .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                        } else {
                            EmptyNote(text: "No lyrics available").frame(maxWidth: .infinity).padding(.vertical, Space.l)
                        }
                    }
                }
                .padding(Space.l)
                .padding(.bottom, Space.xl)
            }
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .modifier(ToastHost(toaster: store.toaster))
        .task {
            let artist = track.artistLine
            guard !artist.isEmpty else { loading = false; return }
            let l = await store.trackLyrics(artist: artist, title: track.displayTitle, album: track.album?.name, durationMs: track.duration_ms)
            if let l { lyrics = l; ScreenMemo.set("music.tracklyrics.\(track.id)", l) }
            loading = false
        }
    }
}
