import SwiftUI

struct MusicDownloads: View {
    @ObservedObject var store: MusicStore
    let goHome: () -> Void
    let openHealth: () -> Void
    @State private var segment = 0
    @State private var history: [MHistoryRow]?
    @State private var stats: MLibraryStats?
    @State private var showAllWaiting = false
    @State private var confirmRetryAll = false
    @Environment(\.appAccent) private var accent

    private var active: [MQueueRow] { store.queue.filter { $0.status == "downloading" } }
    private var waiting: [MQueueRow] { store.queue.filter { $0.status == "pending" }.sorted { $0.id < $1.id } }
    private var held: [MQueueRow] { store.queue.filter { $0.status == "held" } }
    private var failed: [MQueueRow] { store.queue.filter { $0.status == "error" } }
    private var done: [MQueueRow] { store.queue.filter { $0.status == "done" } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                statsRow
                if let n = store.openReviews, n > 0 {
                    Button(action: openHealth) {
                        Banner(tone: .warn, text: "\(n) song\(n == 1 ? "" : "s") need a listen: downloaded without proof they're the uncensored version.") {
                            Text("Review").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Picker("", selection: $segment) { Text("Queue").tag(0); Text("History").tag(1) }.pickerStyle(.segmented)
                if segment == 0 { queueView } else { historyView }
            }
            .padding(Space.l)
            .padding(.bottom, 100)
        }
        .background(Palette.bg)
        .refreshable { await store.loadQueue(); await store.loadActivity(); stats = await store.libraryStats() }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        .task {
            stats = await store.libraryStats()
            await store.loadReviewCount()
            var tick = 0
            while !Task.isCancelled {
                await store.loadActivity()
                if tick % 3 == 0 { await store.loadQueue() }
                tick += 1
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
        .task(id: segment) {
            if segment == 1 { history = try? await store.history() }
        }
        .confirmationDialog("Retry \(failed.count) failed downloads?", isPresented: $confirmRetryAll, titleVisibility: .visible) {
            Button("Retry all") { Task { await store.retryAll() } }
        } message: { Text("They go back into the queue and the worker tries every source again.") }
    }

    private var statsRow: some View {
        HStack(spacing: Space.s) {
            tile("Tracks", stats?.tracks.map { $0.formatted() })
            tile("Albums", stats?.albums.map { $0.formatted() })
            tile("Artists", stats?.artists.map { $0.formatted() })
            tile("Storage", stats?.storageBytes.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .decimal) })
        }
    }

    private func tile(_ k: String, _ v: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v ?? "–").font(Type_.headline.monospacedDigit()).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(k).font(Type_.micro).foregroundStyle(Palette.text3)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    // MARK: queue

    @ViewBuilder private var queueView: some View {
        if let reason = store.activity?.paused {
            Banner(tone: .warn, text: "Paused: \(reason). Downloads wait until it's back.")
        }
        if store.activity?.phase == "soulseek_batch" || !active.isEmpty || !waiting.isEmpty { liveCard }
        if !active.isEmpty || !waiting.isEmpty {
            group("Up next", count: active.count + waiting.count) {
                ForEach(active) { row($0) }
                ForEach(showAllWaiting ? waiting : Array(waiting.prefix(5))) { row($0) }
                if waiting.count > 5 {
                    Button(showAllWaiting ? "Show fewer" : "Show all \(waiting.count) waiting") {
                        withAnimation(Motion.standard) { showAllWaiting.toggle() }
                    }
                    .font(Type_.callout).padding(.top, Space.xs)
                }
            }
        }
        if !held.isEmpty {
            group("Waiting to retry", count: held.count) { ForEach(held) { row($0) } }
        }
        if !failed.isEmpty {
            group("Failed", count: failed.count, trailing: AnyView(Button("Retry all") { confirmRetryAll = true }.font(Type_.callout))) {
                ForEach(failed.prefix(60)) { row($0) }
            }
        }
        if !done.isEmpty {
            group("Completed", count: done.count) { ForEach(done.prefix(40)) { row($0) } }
        }
        if store.queue.isEmpty {
            EmptyNote(text: "The queue is empty. Search for music to download.")
        }
    }

    private var liveCard: some View {
        Card {
            if store.activity?.phase == "soulseek_batch", let b = store.activity?.soulseek {
                Text("Fetching from Soulseek").font(Type_.headline).foregroundStyle(Palette.text)
                Text("\(b.fetched ?? 0) of \(b.total ?? 0) tracks fetched. One sign-in serves a batch, so this takes a few minutes.")
                    .font(Type_.caption).foregroundStyle(Palette.text2)
                ProgressView(value: Double(b.fetched ?? 0), total: Double(max(b.total ?? 1, 1))).tint(accent)
            } else if let cur = active.first {
                Text("Downloading").font(Type_.headline).foregroundStyle(Palette.text)
                Text("\(cur.title ?? "") · \(cur.artist ?? "")").font(Type_.callout).foregroundStyle(Palette.text2).lineLimit(1)
                ProgressView(value: cur.progress ?? 0).tint(accent)
                Text("\(waiting.count) waiting").font(Type_.caption).foregroundStyle(Palette.text3)
            } else {
                Text("Queued").font(Type_.headline).foregroundStyle(Palette.text)
                Text("\(waiting.count) waiting for the worker").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            if let t = store.activity?.tiers {
                HStack(spacing: 6) {
                    Pill(text: "Soulseek", tone: t.soulseek == true ? .ok : .neutral)
                    Pill(text: "Tidal", tone: t.tidal == true ? .ok : .neutral)
                    Pill(text: "YouTube", tone: t.ytdlp == true ? .ok : .neutral)
                }
            }
        }
    }

    private func group<C: View>(_ title: String, count: Int, trailing: AnyView? = nil, @ViewBuilder _ c: () -> C) -> some View {
        Card {
            HStack {
                SectionLabel(text: "\(title) (\(count))")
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
                if r.status == "downloading" { ProgressView(value: r.progress ?? 0).tint(accent) }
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
            if h.isEmpty { EmptyNote(text: "No history yet.") }
            Card {
                ForEach(h) { r in
                    HStack(spacing: Space.m) {
                        Artwork(url: r.album_art_url.flatMap(URL.init(string:)), size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                            Text([r.artist, r.album].compactMap { $0 }.joined(separator: " · ")).font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            if r.status == "error" { Pill(text: "Error", tone: .bad) }
                            else { Text(((r.file_path ?? "") as NSString).pathExtension.uppercased()).font(Type_.micro).foregroundStyle(Palette.text3) }
                            Text(MFmt.ago(r.completed_at)).font(Type_.caption).foregroundStyle(Palette.text3)
                        }
                    }
                }
            }
        } else {
            LoadingBlock()
        }
    }
}
