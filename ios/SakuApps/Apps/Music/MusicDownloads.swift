import SwiftUI

// Website: pages/Queue.jsx (LiveHeader, Up next, Failed, grouped Completed + History) and ReviewBanner.

/// One finished/queued song, whichever list it came from, so completed and history group the same way.
struct DLItem: Identifiable {
    let id: Int
    let title: String
    let artist: String
    let album: String?
    let art: URL?
    let playlist: String?
    let trackNo: Int?
    let durationMs: Int?
    let size: Int?
    let status: String
    let when: Double?

    init(_ r: MQueueRow) {
        id = r.id; title = r.title ?? ""; artist = r.artist ?? ""; album = r.album
        art = r.album_art_url.flatMap(URL.init(string:)); playlist = r.playlist_name
        trackNo = r.track_number; durationMs = r.duration_ms; size = r.file_size; status = r.status; when = r.completed_at
    }
    init(_ h: MHistoryRow) {
        id = h.id; title = h.title ?? ""; artist = h.artist ?? ""; album = h.album
        art = h.album_art_url.flatMap(URL.init(string:)); playlist = nil
        trackNo = nil; durationMs = nil; size = h.file_size; status = h.status ?? ""; when = h.completed_at
    }
    var ok: Bool { status == "done" || status == "ok" }
}

struct DLGroup: Identifiable {
    let name: String
    let sub: String
    let art: URL?
    let isPlaylist: Bool
    var items: [DLItem]
    var id: String { (isPlaylist ? "pl:" : "al:") + name }
}

/// Imported playlists first (by playlist name), then real albums, then loose singles.
func groupDownloads(_ items: [DLItem]) -> (groups: [DLGroup], singles: [DLItem]) {
    var playlists: [DLGroup] = []
    var albums: [DLGroup] = []
    var singles: [DLItem] = []
    for it in items {
        if let p = it.playlist, !p.isEmpty {
            if let i = playlists.firstIndex(where: { $0.name == p }) { playlists[i].items.append(it) }
            else { playlists.append(DLGroup(name: p, sub: "Spotify playlist", art: it.art, isPlaylist: true, items: [it])) }
        } else if let a = it.album, !a.isEmpty, a != "Singles" {
            if let i = albums.firstIndex(where: { $0.name == a }) { albums[i].items.append(it) }
            else { albums.append(DLGroup(name: a, sub: it.artist, art: it.art, isPlaylist: false, items: [it])) }
        } else {
            singles.append(it)
        }
    }
    for i in albums.indices { albums[i].items.sort { ($0.trackNo ?? 0) < ($1.trackNo ?? 0) } }
    return (playlists + albums, singles)
}

private let stepLabels = ["searching": "Searching...", "tagging": "Tagging...", "lyrics": "Lyrics...",
                          "transferring": "Transferring...", "scanning": "Scanning Plex..."]

struct MusicDownloads: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    let openHealth: () -> Void
    @State private var segment = 0
    @State private var history: [MHistoryRow]?
    @State private var showAllWaiting = false
    @State private var confirmRetryAll = false
    @Environment(\.appAccent) private var accent

    init(store: MusicStore, goHome: @escaping () -> Void, openHealth: @escaping () -> Void) {
        self.store = store
        self.goHome = goHome
        self.openHealth = openHealth
        _history = State(initialValue: ScreenMemo.get("music.history"))
    }

    private var active: [MQueueRow] { store.queue.filter { $0.status == "downloading" } }
    private var waiting: [MQueueRow] { store.queue.filter { $0.status == "pending" }.sorted { $0.id < $1.id } }
    private var held: [MQueueRow] { store.queue.filter { $0.status == "held" } }
    private var failed: [MQueueRow] { store.queue.filter { $0.status == "error" } }
    private var done: [MQueueRow] { store.queue.filter { $0.status == "done" } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let n = store.openReviews, n > 0 {
                    Button(action: openHealth) {
                        Banner(tone: .warn, text: "\(n) song\(n == 1 ? "" : "s") need\(n == 1 ? "s" : "") a listen. Downloaded without proof \(n == 1 ? "it's" : "they're") the uncensored version.") {
                            Text("Review").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Picker("", selection: $segment) { Text("Queue").tag(0); Text("History").tag(1) }.pickerStyle(.segmented)
                if segment == 0 { queueView } else { historyView }
            }
            .padding(Space.l)
            .padding(.bottom, 110)
        }
        .background(Palette.bg)
        .refreshable {
            await store.loadQueue(); await store.loadActivity()
            if segment == 1 { await loadHistory() }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) }
            ToolbarItem(placement: .topBarTrailing) {
                if !Demo.isOn {
                    // Live dot: rows are arriving over the event stream (the poll below is the safety net).
                    Circle().fill(store.liveStream ? Palette.ok : Palette.text3).frame(width: 8, height: 8)
                        .accessibilityLabel(store.liveStream ? "Live" : "Reconnecting")
                }
            }
        }
        .task {
            await store.loadReviewCount()
            var tick = 0
            while !Task.isCancelled {
                // Activity is tiny and the only thing that moves during a Soulseek batch: 2 s.
                // The row snapshot is the safety net under the live stream: 10 s.
                await store.loadActivity()
                if tick % 5 == 0 { await store.loadQueue() }
                if tick % 15 == 0 { await store.loadReviewCount() }
                tick += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .task(id: segment) {
            if segment == 1 { await loadHistory() }
        }
        .confirmationDialog("Retry \(failed.count) failed downloads?", isPresented: $confirmRetryAll, titleVisibility: .visible) {
            Button("Retry all") { Task { await store.retryAll() } }
        } message: { Text("They go back into the queue and the worker tries every source again.") }
    }

    /// Keeps what's shown when a refresh fails; remembered for the next visit.
    private func loadHistory() async {
        guard let h = try? await store.history() else { return }
        history = h
        ScreenMemo.set("music.history", h)
    }

    // MARK: queue

    @ViewBuilder private var queueView: some View {
        if let reason = store.activity?.paused {
            Banner(tone: .warn, text: "Paused: \(reason). Downloads wait until it's back.")
        }
        if store.activity?.phase == "soulseek_batch" || !active.isEmpty || !waiting.isEmpty { liveCard }
        if !active.isEmpty || !waiting.isEmpty {
            group("Up next", count: active.count + waiting.count, color: accent,
                  trailing: waiting.count > 5 ? AnyView(Button(showAllWaiting ? "Show less" : "Show all \(waiting.count)") {
                      withAnimation(Motion.standard) { showAllWaiting.toggle() }
                  }.font(Type_.caption.weight(.semibold))) : nil) {
                ForEach(active) { row($0) }
                ForEach(showAllWaiting ? waiting : Array(waiting.prefix(5))) { row($0) }
                if !showAllWaiting && waiting.count > 5 {
                    Text("…and \(waiting.count - 5) more waiting").font(Type_.caption).foregroundStyle(Palette.text3)
                }
            }
        }
        if !held.isEmpty {
            group("Waiting to retry", count: held.count, color: Palette.warn) { ForEach(held) { row($0) } }
        }
        if !failed.isEmpty {
            group("Failed", count: failed.count, color: Palette.bad,
                  trailing: AnyView(Button("Retry all") { confirmRetryAll = true }.font(Type_.caption.weight(.semibold)))) {
                ForEach(failed.prefix(60)) { row($0) }
            }
        }
        if !done.isEmpty {
            let g = groupDownloads(done.map(DLItem.init))
            VStack(alignment: .leading, spacing: Space.s) {
                Text("COMPLETED").font(Type_.label).foregroundStyle(Palette.ok)
                ForEach(g.groups) { DLFolder(group: $0) }
                if !g.singles.isEmpty {
                    VStack(spacing: 0) { ForEach(g.singles) { DLSingleRow(item: $0) } }
                        .padding(.horizontal, Space.m)
                        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
            }
        }
        if store.queue.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "arrow.down.circle").font(.system(size: 36, weight: .light)).foregroundStyle(Palette.text3)
                Text("Queue is empty").font(Type_.headline).foregroundStyle(Palette.text2)
                Text("Search for tracks to download").font(Type_.callout).foregroundStyle(Palette.text3)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 56)
        }
    }

    private var etaText: String? {
        let left = active.count + waiting.count
        guard let rate = store.completionRate, rate > 0, left > 0 else { return nil }
        let mins = Int((Double(left) / rate / 60).rounded())
        if mins < 1 { return "under a minute left" }
        if mins < 60 { return "~\(mins) min left" }
        return "~\(mins / 60)h \(mins % 60)m left"
    }

    private var liveCard: some View {
        let left = active.count + waiting.count
        let total = left + done.count
        let batch = store.activity?.phase == "soulseek_batch" ? store.activity?.soulseek : nil
        let current = active.first
        return Card {
            HStack(alignment: .firstTextBaseline) {
                Text(batch != nil ? "Fetching from Soulseek" : current != nil ? "Downloading" : "Queued")
                    .font(Type_.headline).foregroundStyle(Palette.text)
                Spacer()
                (Text(done.isEmpty ? "" : "\(done.count) done · ")
                 + Text("\(left)").foregroundColor(accent).bold()
                 + Text(" left")
                 + Text(failed.isEmpty ? "" : " · ")
                 + Text(failed.isEmpty ? "" : "\(failed.count) failed").foregroundColor(Palette.bad))
                    .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
            ProgressView(value: Double(done.count), total: Double(max(total, 1))).tint(accent)
                .animation(Motion.standard, value: done.count)
            if let b = batch {
                Text("\(b.fetched ?? 0) of \(b.total ?? 0) tracks fetched").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                Text("One Soulseek session for the whole group \u{2014} lossless where it exists. Tracks start saving as soon as this finishes.")
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                ProgressView(value: Double(b.fetched ?? 0), total: Double(max(b.total ?? 1, 1))).tint(Palette.ok)
            } else if let cur = current {
                VStack(alignment: .leading, spacing: 1) {
                    Text(cur.title ?? "").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                    Text(cur.artist ?? "").font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                }
                FlowLayout(spacing: 6) {
                    if let s = cur.step, !s.isEmpty { chip(s, good: false) }
                    if let f = cur.fmt, !f.isEmpty { chip(f.uppercased(), good: ["flac", "wav"].contains(f.lowercased())) }
                    if left - 1 > 0 { Text("\(left - 1) waiting").font(Type_.caption).foregroundStyle(Palette.text3) }
                    if let eta = etaText { Text("· \(eta)").font(Type_.caption).foregroundStyle(Palette.text3) }
                }
            } else {
                Text("\(left) track\(left == 1 ? "" : "s") waiting to start" + (etaText.map { " · \($0)" } ?? ""))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            if let t = store.activity?.tiers {
                HStack(spacing: 6) {
                    tier("Soulseek", t.soulseek == true)
                    tier("Tidal", t.tidal == true)
                    tier("YouTube", t.ytdlp == true)
                }
            }
        }
        .animation(Motion.standard, value: batch != nil)
    }

    private func chip(_ t: String, good: Bool) -> some View {
        Text(t).font(Type_.micro.weight(.bold))
            .foregroundStyle(good ? Palette.ok : Palette.text2)
            .padding(.horizontal, 7).frame(height: 20)
            .background(good ? Palette.ok.opacity(0.14) : Palette.surface3, in: Capsule())
    }

    private func tier(_ name: String, _ on: Bool) -> some View {
        HStack(spacing: 5) {
            Circle().strokeBorder(on ? Palette.ok : Palette.text3, lineWidth: 1.5)
                .background(Circle().fill(on ? Palette.ok : Color.clear))
                .frame(width: 7, height: 7)
            Text(name).font(Type_.micro.weight(.bold))
        }
        .foregroundStyle(on ? Palette.ok : Palette.text3)
        .opacity(on ? 1 : 0.6)
        .padding(.horizontal, 7).frame(height: 20)
        .background(Palette.surface3, in: Capsule())
        .accessibilityLabel("\(name): \(on ? "available" : "unavailable")")
    }

    private func group<C: View>(_ title: String, count: Int, color: Color, trailing: AnyView? = nil, @ViewBuilder _ c: () -> C) -> some View {
        Card {
            HStack {
                Text("\(title.uppercased()) (\(count))").font(Type_.label).foregroundStyle(color)
                Spacer()
                trailing
            }
            c()
        }
    }

    private func row(_ r: MQueueRow) -> some View {
        HStack(spacing: Space.m) {
            Artwork(url: r.album_art_url.flatMap(URL.init(string:)), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text([r.artist, r.album].compactMap { $0 }.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                if let e = r.error, r.status == "error" || r.status == "held" {
                    Text(e).font(Type_.caption).foregroundStyle(r.status == "error" ? Palette.bad : Palette.warn).lineLimit(2)
                }
                if r.status == "downloading" {
                    if let s = r.step, !s.isEmpty {
                        Text(stepLabels[s] ?? s).font(Type_.micro.weight(.semibold)).foregroundStyle(accent)
                    }
                    ProgressView(value: r.progress ?? 0).tint(accent).animation(Motion.standard, value: r.progress)
                }
                if r.status == "pending" { Text("Queued").font(Type_.micro).foregroundStyle(Palette.text3) }
            }
            Spacer(minLength: Space.s)
            switch r.status {
            case "error":
                Menu {
                    Button("Retry") { Task { await store.retry(r) } }
                    Button("Dismiss", role: .destructive) { Task { await store.cancel(r) } }
                } label: { Image(systemName: "ellipsis").foregroundStyle(Palette.text2).frame(width: 36, height: 36) }
            case "pending", "held":
                Button { Task { await store.cancel(r) } } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text2).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain).accessibilityLabel("Cancel")
            case "downloading":
                Text("\(Int((r.progress ?? 0) * 100))%").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            default:
                Text(MFmt.bytes(r.file_size)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
            }
        }
    }

    // MARK: history

    @ViewBuilder private var historyView: some View {
        if let h = history {
            if h.isEmpty {
                EmptyNote(text: "No history yet").frame(maxWidth: .infinity).padding(.vertical, Space.xxl)
            } else {
                let g = groupDownloads(h.map(DLItem.init))
                ForEach(g.groups) { DLFolder(group: $0) }
                if !g.singles.isEmpty {
                    VStack(spacing: 0) { ForEach(g.singles) { DLSingleRow(item: $0, history: true) } }
                        .padding(.horizontal, Space.m)
                        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
                }
            }
        } else {
            LoadingBlock()
        }
    }
}

/// An album or imported playlist that finished downloading; tap to see its songs.
struct DLFolder: View {
    let group: DLGroup
    @State private var open = false
    @Environment(\.appAccent) private var accent

    var body: some View {
        let doneN = group.items.filter(\.ok).count
        let total = group.items.count
        let size = group.items.reduce(0) { $0 + ($1.size ?? 0) }
        VStack(spacing: 0) {
            Button { withAnimation(Motion.standard) { open.toggle() } } label: {
                HStack(spacing: Space.m) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 6).fill(Palette.surface3)
                        if group.art != nil { Artwork(url: group.art, size: 48) }
                    }
                    .frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            if group.isPlaylist { Image(systemName: "music.note.list").font(.system(size: 12, weight: .bold)).foregroundStyle(accent) }
                            Text(group.name).font(Type_.callout.weight(.bold)).foregroundStyle(Palette.text).lineLimit(1)
                        }
                        Text((group.isPlaylist ? "\(total) tracks" : group.sub) + (size > 0 ? " · \(MFmt2.size(size))" : ""))
                            .font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                    }
                    Spacer(minLength: Space.s)
                    Text("\(doneN)/\(total)").font(Type_.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(doneN == total ? Palette.ok : Palette.text2)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background((doneN == total ? Palette.ok : Palette.text3).opacity(0.14), in: Capsule())
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .padding(Space.m)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(spacing: 0) {
                    ForEach(group.items) { it in
                        HStack(spacing: Space.m) {
                            Text(it.trackNo.map { "\($0)" } ?? "\u{2022}").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3).frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(it.title).font(Type_.caption.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                                if group.isPlaylist { Text(it.artist).font(Type_.micro).foregroundStyle(Palette.text3).lineLimit(1) }
                            }
                            Spacer(minLength: Space.s)
                            if let d = it.durationMs { Text(MFmt.duration(ms: d)).font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text3) }
                            Text(MFmt2.size(it.size)).font(Type_.micro.monospacedDigit()).foregroundStyle(Palette.text3)
                            Image(systemName: it.ok ? "checkmark" : "exclamationmark.circle")
                                .font(.system(size: 11, weight: .bold)).foregroundStyle(it.ok ? Palette.ok : Palette.bad)
                        }
                        .padding(.horizontal, Space.m).padding(.vertical, 6)
                    }
                }
                .padding(.bottom, Space.s)
                .transition(.opacity)
            }
        }
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.m, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }
}

struct DLSingleRow: View {
    let item: DLItem
    var history = false
    var body: some View {
        HStack(spacing: Space.m) {
            Artwork(url: item.art, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text(item.artist).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
            }
            Spacer(minLength: Space.s)
            VStack(alignment: .trailing, spacing: 2) {
                if item.status == "error" { Pill(text: "Error", tone: .bad) }
                else { Text(MFmt2.size(item.size)).font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3) }
                if history { Text(MFmt.ago(item.when)).font(Type_.micro).foregroundStyle(Palette.text3) }
            }
        }
        .padding(.vertical, 6)
    }
}
