import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Full-length audition player for Needs review and Duplicates (judging censorship and copies by ear).
@MainActor
final class AuditionPlayer: ObservableObject {
    @Published var key: String?
    @Published var playing = false
    @Published var loading = false
    @Published var position: Double = 0
    @Published var length: Double = 0
    private var player: AVPlayer?
    private var timeObs: Any?
    private var statusObs: NSKeyValueObservation?

    func play(key: String, url: URL, cookies: [HTTPCookie], at start: Double = 0) {
        if self.key == key { toggle(); return }
        stop()
        self.key = key
        if Demo.isOn { playing = true; length = 224; position = start > 0 ? start : 37; return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        loading = true
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: cookies]))
        let p = AVPlayer(playerItem: item)
        player = p
        statusObs = item.observe(\.status) { [weak self] it, _ in
            Task { @MainActor in
                guard let self else { return }
                if it.status == .readyToPlay {
                    self.loading = false
                    let d = it.duration.seconds
                    if d.isFinite { self.length = d }
                }
                if it.status == .failed { self.loading = false; self.playing = false }
            }
        }
        timeObs = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.position = t.seconds }
        }
        if start > 0 { p.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
        p.play()
        playing = true
    }

    func toggle() {
        guard key != nil else { return }
        if playing { player?.pause() } else { player?.play() }
        playing.toggle()
    }

    func seek(_ t: Double) {
        position = max(0, t)
        player?.seek(to: CMTime(seconds: max(0, t), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func stop() {
        player?.pause()
        if let timeObs { player?.removeTimeObserver(timeObs) }
        statusObs?.invalidate()
        timeObs = nil; statusObs = nil; player = nil
        key = nil; playing = false; loading = false; position = 0; length = 0
    }
}

struct MusicHealth: View {
    @ObservedObject var store: MusicStore
    var goHome: (() -> Void)? = nil                    // nil when pushed from the Library tab
    @AppStorage("music.healthSection") private var section = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $section) { Text("Explicit check").tag(0); Text("Duplicates").tag(1) }
                .pickerStyle(.segmented)
                .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            if section == 0 { ReviewList(store: store) } else { DupesList(store: store) }
        }
        .background(Palette.bg)
        .navigationTitle("Library health")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let goHome { ToolbarItem(placement: .topBarLeading) { AppsButton(action: goHome) } }
        }
        .onAppear {
            if Demo.isOn, Demo.screen == "music.dupes" { section = 1 }
            if Demo.isOn, Demo.screen == "music.review" || Demo.screen == "music.health" { section = 0 }
        }
    }
}

// MARK: - Needs review

struct ReviewList: View {
    @ObservedObject var store: MusicStore
    @State private var resolved = false
    @State private var list: [MReviewItem]?
    @State private var error: String?
    @State private var open: MReviewItem?

    init(store: MusicStore) {
        self.store = store
        // Open list: last reply (kept on disk); shown at once, refreshed in place.
        _list = State(initialValue: ScreenMemo.get(Self.memoKey(false), as: [MReviewItem].self) ?? store.api.peek(MusicStore.Snap.reviews, as: MReviewList.self)?.items)
    }

    private static func memoKey(_ resolved: Bool) -> String { resolved ? "music.review.resolved" : "music.review.open" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Picker("", selection: $resolved) {
                    Text("Needs review\(store.openReviews.map { " · \($0)" } ?? "")").tag(false)
                    Text("Resolved").tag(true)
                }
                .pickerStyle(.segmented)
                if !resolved {
                    Text("Songs downloaded without proof they're the uncensored version. Each was the best copy available: give it a listen, then keep it or swap it.")
                        .font(Type_.callout).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                }
                if let error { Banner(tone: .bad, text: error) }
                if let list {
                    if list.isEmpty {
                        EmptyNote(text: resolved ? "Nothing resolved yet." : "Nothing to review. Every download so far was proven explicit or has no explicit version.")
                    }
                    LazyVStack(spacing: 0) {
                        ForEach(list) { it in
                            reviewRow(it)
                            Divider().overlay(Palette.line)
                        }
                    }
                } else { LoadingBlock() }
            }
            .padding(Space.l).padding(.bottom, 100)
        }
        .refreshable { await load() }
        .task(id: resolved) {
            if let m: [MReviewItem] = ScreenMemo.get(Self.memoKey(resolved)) { list = m }
            await load()
        }
        .sheet(item: $open, onDismiss: { Task { await load(); await store.loadReviewCount() } }) { it in
            AuditionSheet(store: store, item: it)
        }
        .task(id: list?.count) {
            guard Demo.isOn, Demo.screen == "music.review", open == nil, let f = list?.first else { return }
            try? await Task.sleep(nanoseconds: 700_000_000)
            open = f
        }
    }

    private func load() async {
        do {
            if resolved {
                var all: [MReviewItem] = []
                for s in ["replaced", "kept", "removed", "superseded"] { all += try await store.reviews(s).items }
                let sorted = all.sorted { ($0.resolved_at ?? 0) > ($1.resolved_at ?? 0) }
                list = sorted
                ScreenMemo.set(Self.memoKey(true), sorted)
            } else {
                let r = try await store.reviews("open")
                list = r.items
                ScreenMemo.set(Self.memoKey(false), r.items)
                store.openReviews = r.counts?.open ?? r.items.count
            }
            error = nil
        } catch is CancellationError {
        } catch let e { error = e.localizedDescription }
    }

    @ViewBuilder private func reviewRow(_ it: MReviewItem) -> some View {
        let content = HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(it.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text(it.artist ?? "").font(Type_.caption).foregroundStyle(Palette.text2).lineLimit(1)
                Text([it.source, MFmt.ago(resolved ? it.resolved_at : it.created_at)].compactMap { $0 }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
            }
            Spacer(minLength: Space.s)
            if resolved {
                // superseded = the server closed it because a newer download of the same song got its own review
                Pill(text: it.status == "superseded" ? "Replaced by a newer copy" : (it.status ?? "").capitalized,
                     tone: it.status == "removed" ? .bad : .ok)
                if it.status != "superseded" {
                    Button("Reopen") {
                        Task { try? await store.reviewAction(it.id, "reopen"); await load(); await store.loadReviewCount() }
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            } else {
                Pill(text: it.kind == "clean-cut" ? "Clean edit kept" : it.kind == "wrong-audio" ? "Wrong audio" : "Unverified",
                     tone: it.kind == "clean-cut" || it.kind == "wrong-audio" ? .bad : .warn)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
            }
        }
        .padding(.vertical, Space.m)
        .contentShape(Rectangle())
        if resolved { content } else { Button { open = it } label: { content }.buttonStyle(.plain) }
    }
}

struct AuditionSheet: View {
    @ObservedObject var store: MusicStore
    let item: MReviewItem
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = AuditionPlayer()
    @State private var detail: MReviewDetail?
    @State private var error: String?
    @State private var confirmReplace: MOption?
    @State private var confirmRemove = false
    @State private var query = ""
    @State private var link = ""
    @State private var uploading = false
    @State private var fileOpen = false
    @State private var busy = false
    @State private var autoplay: String?
    @State private var searchedOnce = false
    @Environment(\.appAccent) private var accent

    private var options: [MOption] { detail?.options ?? [] }
    private var listen: [MOption] { options.filter { $0.id == "library" || $0.id == "reference" } }
    private var others: [MOption] { options.filter { $0.id != "library" && $0.id != "reference" } }
    private var searching: Bool { detail?.job?.state == "searching" }
    private var choosing: Bool { detail?.job?.choose == "working" }
    private var needsPoll: Bool { searching || choosing || options.contains { $0.state == "fetching" } || autoplay != nil }
    private var libraryLossless: Bool { options.first { $0.id == "library" }?.lossless == true }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title ?? "").font(Type_.title).foregroundStyle(Palette.text)
                        Text([item.artist, item.album].compactMap { $0 }.joined(separator: " · ")).font(Type_.callout).foregroundStyle(Palette.text2)
                    }
                    Text(explainer).font(Type_.callout).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                    playerCard
                    if let error { Banner(tone: .bad, text: error) }
                    if let e = detail?.job?.choose_error, detail?.job?.choose == "error" { Banner(tone: .bad, text: e) }
                    Card {
                        SectionLabel(text: "Listen")
                        ForEach(listen) { optionRow($0) }
                        Button("It's uncensored, keep it") {
                            Task { await act("keep", closeAfter: true) }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(busy)
                    }
                    Card {
                        HStack {
                            SectionLabel(text: "Other versions · best quality first")
                            Spacer()
                            if searching {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Searching \(detail?.job?.step ?? "")").font(Type_.caption).foregroundStyle(Palette.text3)
                                }
                            }
                        }
                        if others.isEmpty && !searching { EmptyNote(text: "No other versions found.") }
                        ForEach(others) { optionRow($0) }
                    }
                    moreCard
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .modifier(ToastHost(toaster: store.toaster))
        .onDisappear { player.stop() }
        .task { await load(); await maybeSearch() }
        .task(id: needsPoll) {
            while needsPoll && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                await load()
            }
        }
        .alert("Replace the library copy?", isPresented: Binding(get: { confirmReplace != nil }, set: { if !$0 { confirmReplace = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Replace", role: .destructive) {
                guard let o = confirmReplace else { return }
                Task { await act("choose", ["option": o.id]) }
            }
        } message: {
            let lower = libraryLossless && confirmReplace?.lossless != true
            Text((lower ? "This version is lower quality than your current copy. " : "") +
                 "The current file is saved to quarantine first, then this version takes its place with the same tags and playlists.")
        }
        .alert("Remove this song from your library?", isPresented: $confirmRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { Task { await act("remove", closeAfter: true) } }
        } message: { Text("It's removed from the library and its playlists. A copy is kept in quarantine on the server.") }
        .fileImporter(isPresented: $fileOpen, allowedContentTypes: [.audio]) { r in
            if case .success(let u) = r { Task { await upload(u) } }
        }
        .onChange(of: detail?.job?.choose) { _, c in
            if c == "done" { store.toaster.show("Replaced", tone: .ok); dismiss() }
        }
    }

    private var explainer: String {
        var s = "Nothing could prove the copy in your library is the uncensored recording. "
        if let c = detail?.checkpoints, !c.isEmpty { s += "The marks are the \(c.count) lines a clean edit would mute: listen there." }
        else { s += "No synced lyrics were found, so listen through the verses." }
        if options.contains(where: { $0.id == "reference" }) { s += " Compare against the official explicit clip." }
        return s
    }

    private var playerCard: some View {
        let current = options.first { $0.id == player.key }
        return Card {
            HStack(spacing: Space.m) {
                Button { player.toggle() } label: {
                    Group {
                        if player.loading { ProgressView().tint(Palette.bg) }
                        else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 18, weight: .bold)) }
                    }
                    .foregroundStyle(Palette.bg).frame(width: 48, height: 48)
                    .background(player.key == nil ? Palette.surface3 : accent, in: Circle())
                }
                .buttonStyle(.plain).disabled(player.key == nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(current.map { "\($0.label ?? "") · \($0.quality ?? "")" } ?? "Pick a version below to listen")
                        .font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                    Text("\(MFmt.seconds(player.position)) / \(MFmt.seconds(player.length))")
                        .font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                }
                Spacer()
            }
            scrubber
            HStack(spacing: Space.s) {
                Button("Back 5 s") { player.seek(player.position - 5) }.buttonStyle(SecondaryButtonStyle(compact: true))
                Button("Forward 5 s") { player.seek(player.position + 5) }.buttonStyle(SecondaryButtonStyle(compact: true))
                if let cps = detail?.checkpoints, !cps.isEmpty {
                    Button("Next check") {
                        let next = cps.first { $0.t - 1.5 > player.position + 0.5 } ?? cps[0]
                        player.seek(next.t - 1.5)
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
            .disabled(player.key == nil)
            if let cps = detail?.checkpoints, !cps.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(cps, id: \.t) { c in
                            Button { player.seek(c.t - 1.5) } label: {
                                Text("\(MFmt.seconds(c.t)) · \((c.words ?? []).joined(separator: ", "))")
                                    .font(Type_.caption).foregroundStyle(Palette.warn)
                                    .padding(.horizontal, 10).frame(height: 30)
                                    .background(Palette.warn.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain).disabled(player.key == nil)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private var scrubber: some View {
        GeometryReader { g in
            let len = max(player.length, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surface3).frame(height: 4)
                Capsule().fill(accent).frame(width: g.size.width * min(player.position / len, 1), height: 4)
                ForEach(detail?.checkpoints ?? [], id: \.t) { c in
                    Rectangle().fill(Palette.warn).frame(width: 3, height: 12)
                        .offset(x: g.size.width * min(c.t / len, 1) - 1.5)
                }
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in
                guard player.key != nil else { return }
                player.seek(Double(v.location.x / g.size.width) * len)
            })
        }
        .frame(height: 24)
    }

    private func optionRow(_ o: MOption) -> some View {
        let (verdict, kind) = o.verdict
        let tone: Tone = kind == .good ? .ok : kind == .bad ? .bad : kind == .maybe ? .warn : .neutral
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Space.m) {
                Button { tapPlay(o) } label: {
                    Group {
                        if o.state == "fetching" || (player.key == o.id && player.loading) { ProgressView().controlSize(.small) }
                        else { Image(systemName: player.key == o.id && player.playing ? "pause.fill" : "play.fill") }
                    }
                    .foregroundStyle(Palette.text).frame(width: 40, height: 40).background(Palette.surface3, in: Circle())
                }
                .buttonStyle(.plain).disabled(o.state == "error")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(o.label ?? o.source ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text)
                        if o.id == "library" { Pill(text: "Current") }
                    }
                    Text(o.quality ?? o.format ?? "").font(Type_.caption).foregroundStyle(Palette.text2)
                    Text([MFmt.bytes(o.size), o.duration.map { MFmt.seconds($0) }, o.sublabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                }
                Spacer(minLength: 0)
                Pill(text: verdict, tone: tone)
            }
            if let e = o.error, o.state == "error" { Text(e).font(Type_.caption).foregroundStyle(Palette.bad) }
            if o.state == "fetching" {
                Text("Downloading from \(o.label ?? "the source")… this can take a minute.").font(Type_.caption).foregroundStyle(Palette.text3)
            }
            if o.id != "library" && o.id != "reference" {
                Button(o.state == "ready" ? "Use this" : "Get it, then decide") {
                    if o.state == "ready" { confirmReplace = o } else { Task { await fetch(o) } }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(o.state == "fetching" || o.state == "error" || choosing)
            }
        }
        .padding(.vertical, 4)
    }

    private var moreCard: some View {
        Card {
            SectionLabel(text: "None of these right?")
            HStack(spacing: Space.s) {
                field("Search with your own words", $query)
                Button("Search") { Task { await act("search", ["query": query]); query = "" } }
                    .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
            }
            HStack(spacing: Space.s) {
                field("Paste a YouTube or slsk:// link", $link)
                Button("Add") { Task { await addLink() } }
                    .buttonStyle(SecondaryButtonStyle(compact: true)).disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Button { fileOpen = true } label: {
                if uploading { ProgressView() } else { Text("Upload a file") }
            }
            .buttonStyle(SecondaryButtonStyle()).disabled(uploading)
            Button("Remove song from library", role: .destructive) { confirmRemove = true }
                .foregroundStyle(Palette.bad).font(Type_.callout.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private func field(_ p: String, _ b: Binding<String>) -> some View {
        TextField("", text: b, prompt: Text(p).foregroundColor(Palette.text3))
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .font(Type_.callout).foregroundStyle(Palette.text)
            .padding(.horizontal, Space.m).frame(height: 40)
            .background(Palette.surface2, in: RoundedRectangle(cornerRadius: Radius.s, style: .continuous))
    }

    // MARK: actions

    private func load() async {
        do {
            let d = try await store.review(item.id)
            detail = d
            if let want = autoplay, let o = d.options.first(where: { $0.id == want }) {
                if o.state == "ready" { autoplay = nil; play(o) }
                else if o.state == "error" { autoplay = nil }
            }
            if Demo.isOn, player.key == nil, let lib = d.options.first(where: { $0.id == "library" }) { play(lib) }
        } catch is CancellationError {
        } catch let e { error = e.localizedDescription }
    }

    private func maybeSearch() async {
        guard !searchedOnce, let d = detail else { return }
        searchedOnce = true
        if others.isEmpty && d.job?.state != "searching" {
            try? await store.reviewAction(item.id, "search", [:])
            await load()
        }
    }

    private func tapPlay(_ o: MOption) {
        switch o.state {
        case "ready": play(o)
        case "needs-fetch": Task { await fetch(o) }
        default: break
        }
    }

    private func play(_ o: MOption) {
        player.play(key: o.id, url: store.reviewAudio(item.id, o.id), cookies: store.cookies)
    }

    private func fetch(_ o: MOption) async {
        autoplay = o.id
        do { try await store.reviewAction(item.id, "options/\(o.id)/fetch") } catch { self.error = error.localizedDescription }
        await load()
    }

    private func act(_ action: String, _ body: [String: Any] = [:], closeAfter: Bool = false) async {
        busy = true
        defer { busy = false }
        do {
            try await store.reviewAction(item.id, action, body, timeout: 60)
            error = nil
            if closeAfter {
                store.toaster.show(action == "keep" ? "Kept" : "Removed from library", tone: .ok)
                dismiss()
            } else { await load() }
        } catch { self.error = error.localizedDescription }
    }

    private func addLink() async {
        do {
            let (data, _) = try await store.api.raw("POST", "api/review/\(item.id)/url", json: ["url": link.trimmingCharacters(in: .whitespaces)])
            link = ""
            if let o = try? JSONDecoder().decode(MOption.self, from: data) { autoplay = o.id }
            await load()
        } catch { self.error = error.localizedDescription }
    }

    private func upload(_ url: URL) async {
        uploading = true
        defer { uploading = false }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let boundary = "sakuapps-" + UUID().uuidString
            var body = Data()
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(url.lastPathComponent.replacingOccurrences(of: "\"", with: "'"))\"\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
            body.append(data)
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            try await store.api.body("POST", "api/review/\(item.id)/upload", data: body,
                                     contentType: "multipart/form-data; boundary=\(boundary)", timeout: 300)
            await load()
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Duplicates

struct DupesList: View {
    @ObservedObject var store: MusicStore
    @State private var dupes: MDupes?
    @State private var error: String?
    @State private var kind = "duplicate"
    @State private var open: MFinding?
    @State private var mergeAllOpen = false
    @State private var undoOpen = false

    init(store: MusicStore) {
        self.store = store
        _dupes = State(initialValue: ScreenMemo.get("music.dupes"))
    }

    private static let kinds: [(String, String, String)] = [
        ("duplicate", "Duplicates", "The same recording more than once."),
        ("wrong_file", "Wrong file", "Same audio filed under different song names \u{2014} one of them is mislabeled."),
        ("name_clash", "Same name, different audio", "Same title and length, but the audio is a different recording."),
        ("label", "Version label mismatch", "Same audio, but one is labeled as a remix/live/edit and the other isn\u{2019}t."),
        ("explicit", "Explicit vs clean", "Same song, one tagged explicit and one clean."),
        ("listen", "Needs a listen", "Similar but not conclusive \u{2014} compare by ear."),
    ]

    private var all: [MFinding] { (dupes?.groups ?? []) + (dupes?.pairs ?? []) }
    private var shown: [MFinding] { all.filter { $0.kind == kind } }
    private var highGroups: [MFinding] { (dupes?.groups ?? []).filter { $0.conf == "high" && $0.keeper != nil } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                statusCard
                if let error { Banner(tone: .bad, text: error) }
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Self.kinds.indices, id: \.self) { i in
                            let k = Self.kinds[i]
                            let n = all.filter { $0.kind == k.0 }.count
                            Chip(text: "\(k.1) \(n)", on: kind == k.0) { kind = k.0 }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                Text(Self.kinds.first { $0.0 == kind }?.2 ?? "").font(Type_.caption).foregroundStyle(Palette.text3)
                if kind == "duplicate" && highGroups.count > 1 {
                    Text("\(highGroups.count) high-confidence groups can be merged in one go, each keeping its recommended copy.")
                        .font(Type_.caption).foregroundStyle(Palette.text2)
                    Button("Merge all \(highGroups.count) high-confidence groups") { mergeAllOpen = true }
                        .buttonStyle(SecondaryButtonStyle())
                }
                if dupes != nil {
                    if shown.isEmpty { EmptyNote(text: "Nothing here.") }
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { f in
                            Button { open = f } label: { findingRow(f) }.buttonStyle(.plain)
                            Divider().overlay(Palette.line)
                        }
                    }
                } else { LoadingBlock() }
            }
            .padding(Space.l).padding(.bottom, 100)
        }
        .refreshable { await load() }
        .task {
            await load()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if dupes?.status?.scanning == true { await load() }
            }
        }
        .sheet(item: $open, onDismiss: { Task { await load() } }) { FindingSheet(store: store, finding: $0) }
        .sheet(isPresented: $mergeAllOpen, onDismiss: { Task { await load() } }) { MergeAllSheet(store: store, groups: highGroups) }
        .sheet(isPresented: $undoOpen) { UndoSheet(store: store) }
        .onChange(of: dupes == nil) { _, _ in
            if Demo.isOn, Demo.screen == "music.dupes", open == nil { open = shown.first }
        }
    }

    private var statusCard: some View {
        Card {
            if let st = dupes?.status, st.scanning {
                Text("Scanning: \(st.phase ?? "") \(st.done ?? 0)/\(st.total ?? 0)").font(Type_.headline).foregroundStyle(Palette.text)
                ProgressView(value: Double(st.done ?? 0), total: Double(max(st.total ?? 1, 1)))
            } else if let d = dupes {
                Text(d.finished == nil ? "No scan yet" : "\(all.count) findings in \((d.files ?? 0).formatted()) files")
                    .font(Type_.headline).foregroundStyle(Palette.text)
                if let e = d.status?.error, d.status?.phase == "error" { Text("Last scan failed: \(e)").font(Type_.caption).foregroundStyle(Palette.bad) }
                else if let f = d.finished { Text("Scanned \(MFmt.ago(f))" + (d.full_audio == false ? " · names only" : " · every file fingerprinted")).font(Type_.caption).foregroundStyle(Palette.text3) }
                else { Text("Every file is fingerprinted, so matches are by audio, not by name.").font(Type_.caption).foregroundStyle(Palette.text3) }
            } else {
                Placeholder(width: 200, height: 16)
            }
            HStack(spacing: Space.s) {
                Button("Recently merged") { undoOpen = true }.buttonStyle(SecondaryButtonStyle(compact: true))
                Button(dupes?.status?.scanning == true ? "Scanning…" : "Scan library") {
                    Task {
                        do { try await store.scanDupes(); await load() } catch { store.report(error) }
                    }
                }
                .buttonStyle(SecondaryButtonStyle(compact: true))
                .disabled(dupes?.status?.scanning == true)
            }
        }
    }

    private func findingRow(_ f: MFinding) -> some View {
        let keep = f.copies.first { $0.id == f.keeper }
        return HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                Text(f.title ?? "").font(Type_.callout.weight(.medium)).foregroundStyle(Palette.text).lineLimit(1)
                Text([f.artist, "\(f.copies.count) copies", keep?.quality.map { "keep \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(1)
                if f.extras_in_playlists == true { Text("Playlist spots move").font(Type_.caption).foregroundStyle(Palette.text3) }
            }
            Spacer()
            Pill(text: f.conf == "high" ? "High" : f.conf == "medium" ? "Likely" : "Unsure",
                 tone: f.conf == "high" ? .ok : f.conf == "medium" ? .info : .warn)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.text3)
        }
        .padding(.vertical, Space.m)
        .contentShape(Rectangle())
    }

    private func load() async {
        do { let d = try await store.dupes(); withAnimation(Motion.quick) { dupes = d }; error = nil; ScreenMemo.set("music.dupes", d) }
        catch is CancellationError {}
        catch let e { error = e.localizedDescription }
    }
}

struct FindingSheet: View {
    @ObservedObject var store: MusicStore
    let finding: MFinding
    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = AuditionPlayer()
    @State private var keeper: String = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirmMerge = false
    @State private var confirmWrong: MCopy?
    @Environment(\.appAccent) private var accent

    static let explain: [String: String] = [
        "duplicate": "These files are the same recording. Keep one \u{2014} its playlist spots stay exactly where they are, and the other copies move to quarantine (restorable).",
        "wrong_file": "These have the same audio but different song names, so one file is mislabeled \u{2014} it plays the wrong song. Listen, then send the wrong one to be re-fetched.",
        "name_clash": "Same title and length, but the audio is different. One may be a different recording (a remix, alternate take, or the wrong song entirely).",
        "label": "Same audio, but one copy is labeled as a different version (remix, live, edit\u{2026}). Usually a naming mistake.",
        "explicit": "The same song tagged both explicit and clean. Keeping the explicit copy is recommended.",
        "listen": "The audio is similar but not conclusively the same. Compare them.",
    ]
    private var others: Int { max(finding.copies.count - 1, 0) }
    private var moveSpots: Int {
        finding.copies.filter { $0.id != keeper }.reduce(0) { $0 + ($1.playlists?.count ?? 0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(finding.title ?? "").font(Type_.title).foregroundStyle(Palette.text)
                        Text(finding.artist ?? "").font(Type_.callout).foregroundStyle(Palette.text2)
                    }
                    Pill(text: finding.conf == "high" ? "High confidence" : finding.conf == "medium" ? "Likely" : "Unsure",
                         tone: finding.conf == "high" ? .ok : .warn)
                    if let ex = FindingSheet.explain[finding.kind] {
                        Text(ex).font(Type_.callout).foregroundStyle(Palette.text2)
                    }
                    Text("Audio match \(Int((finding.score ?? 0) * 100))%. Switching between copies keeps your place in the song.")
                        .font(Type_.caption).foregroundStyle(Palette.text3)
                    if finding.kind == "duplicate", let why = finding.why, !why.isEmpty {
                        Text("Recommended because " + why.joined(separator: "; ") + ".").font(Type_.caption).foregroundStyle(Palette.text2)
                    }
                    if player.key != nil {
                        ProgressView(value: min(player.position, max(player.length, 1)), total: max(player.length, 1)).tint(accent)
                        Text("\(MFmt.seconds(player.position)) / \(MFmt.seconds(player.length))").font(Type_.caption.monospacedDigit()).foregroundStyle(Palette.text3)
                    }
                    ForEach(finding.copies) { copyRow($0) }
                    if let error { Banner(tone: .bad, text: error) }
                    actions
                }
                .padding(Space.l)
            }
            .background(Palette.bg)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } } }
        }
        .presentationDragIndicator(.visible)
        .onAppear { keeper = finding.keeper ?? finding.copies.first?.id ?? "" }
        .onDisappear { player.stop() }
        .alert("Keep the selected copy?", isPresented: $confirmMerge) {
            Button("Cancel", role: .cancel) {}
            Button("Merge", role: .destructive) { Task { await merge() } }
        } message: {
            Text("\(others) other cop\(others == 1 ? "y goes" : "ies go") to quarantine (restore any time from Recently merged)" +
                 (moveSpots > 0 ? " and \(moveSpots) playlist spot\(moveSpots == 1 ? "" : "s") move to the kept copy." : "."))
        }
        .alert("Find the right audio?", isPresented: Binding(get: { confirmWrong != nil }, set: { if !$0 { confirmWrong = nil } })) {
            Button("Cancel", role: .cancel) {}
            Button("Send to Review") {
                guard let c = confirmWrong else { return }
                Task { await run { try await store.sendToReview(finding, copy: c.id, reason: finding.kind == "wrong_file" ? "Plays a different song than its name says (duplicate finder)" : "Same name as another song but different audio (duplicate finder)") } }
            }
        } message: { Text("\u{201C}\(confirmWrong?.file ?? "")\u{201D} goes to Needs review, where you can swap in the right version. No file changes now.") }
    }

    private func copyRow(_ c: MCopy) -> some View {
        let selected = keeper == c.id
        return HStack(alignment: .top, spacing: Space.m) {
            if finding.mergeable {
                Button { keeper = c.id } label: {
                    Image(systemName: selected ? "largecircle.fill.circle" : "circle").font(.system(size: 20))
                        .foregroundStyle(selected ? accent : Palette.text3)
                }
                .buttonStyle(.plain).accessibilityLabel("Keep this copy")
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(c.quality ?? "").font(Type_.callout.weight(.semibold)).foregroundStyle(Palette.text)
                    if c.id == finding.keeper { Pill(text: "Recommended", tone: .ok) }
                    if let e = c.explicit { Pill(text: e ? "Explicit tag" : "Clean tag", tone: e ? .neutral : .warn) }
                }
                Text([c.artist_dir, c.album_dir, c.file].compactMap { $0 }.joined(separator: " / ")).font(Type_.caption).foregroundStyle(Palette.text2)
                Text([c.duration.map { MFmt.seconds($0) }, MFmt.bytes(c.size), c.plex_title.flatMap { $0 != c.title ? "Plex calls it \u{201C}\($0)\u{201D}" : nil }].compactMap { $0 }.joined(separator: " · "))
                    .font(Type_.caption).foregroundStyle(Palette.text3)
                let pls = c.playlists ?? []
                Text(pls.isEmpty ? "In no playlists" : "In \(pls.count) playlist\(pls.count == 1 ? "" : "s"): " + pls.compactMap(\.title).joined(separator: ", "))
                    .font(Type_.caption).foregroundStyle(Palette.text3).lineLimit(2)
                if finding.kind == "wrong_file" || finding.kind == "name_clash" {
                    Button(finding.kind == "wrong_file" ? "This one is wrong" : "Re-fetch this copy") { confirmWrong = c }
                        .font(Type_.caption.weight(.semibold))
                }
            }
            Spacer(minLength: 0)
            Button { switchTo(c) } label: {
                Group {
                    if player.key == c.id && player.loading { ProgressView().controlSize(.small) }
                    else { Image(systemName: player.key == c.id && player.playing ? "pause.fill" : "play.fill") }
                }
                .foregroundStyle(Palette.text).frame(width: 40, height: 40).background(Palette.surface3, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(Space.m)
        .background(selected && finding.mergeable ? accent.opacity(0.08) : Palette.surface1, in: RoundedRectangle(cornerRadius: Radius.m, style: .continuous))
    }

    /// Switching copies keeps the musical position using the scan's per-copy offsets.
    private func switchTo(_ c: MCopy) {
        var start = 0.0
        if let old = player.key, old != c.id, player.position > 0 {
            start = player.position - (finding.offsets?[old] ?? 0) + (finding.offsets?[c.id] ?? 0)
        }
        player.play(key: c.id, url: store.dupeAudio(c.id), cookies: store.cookies, at: max(0, start))
    }

    @ViewBuilder private var actions: some View {
        if finding.kind == "wrong_file" {
            Button("They're fine") { Task { await run { try await store.dismiss(finding, "ok") } } }
                .buttonStyle(SecondaryButtonStyle()).disabled(busy)
        } else {
            if finding.mergeable {
                Button {
                    confirmMerge = true
                } label: {
                    if busy { ProgressView().tint(Palette.bg) }
                    else { Text("Keep selected" + (moveSpots > 0 ? " · move \(moveSpots) playlist spot\(moveSpots == 1 ? "" : "s")" : "")) }
                }
                .buttonStyle(PrimaryButtonStyle()).disabled(busy || keeper.isEmpty)
            }
            HStack(spacing: Space.s) {
                Button("Not duplicates") { Task { await run { try await store.dismiss(finding, "not_duplicate") } } }
                Button("Keep all") { Task { await run { try await store.dismiss(finding, "keep_both") } } }
            }
            .buttonStyle(SecondaryButtonStyle()).disabled(busy)
        }
    }

    private func merge() async {
        player.stop()
        await run { try await store.merge(finding, keeper: keeper) }
    }

    private func run(_ op: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do { try await op(); store.toaster.show("Done", tone: .ok); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

struct MergeAllSheet: View {
    @ObservedObject var store: MusicStore
    let groups: [MFinding]
    @Environment(\.dismiss) private var dismiss
    @State private var running = false
    @State private var done = 0
    @State private var failures: [String] = []
    @State private var finished = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Merge \(groups.count) groups").font(Type_.title).foregroundStyle(Palette.text)
                Text("Each group keeps its recommended copy. Playlist spots move to it first; the other copies go to quarantine and can be restored from Recently merged.")
                    .font(Type_.callout).foregroundStyle(Palette.text2).fixedSize(horizontal: false, vertical: true)
                if running || finished {
                    ProgressView(value: Double(done), total: Double(max(groups.count, 1)))
                    Text("\(done) of \(groups.count) done · \(failures.count) skipped").font(Type_.callout.monospacedDigit()).foregroundStyle(Palette.text2)
                    ForEach(failures, id: \.self) { Text($0).font(Type_.caption).foregroundStyle(Palette.bad) }
                }
                Spacer()
                if finished {
                    Button("Close") { dismiss() }.buttonStyle(PrimaryButtonStyle())
                } else {
                    Button(running ? "Merging…" : "Merge \(groups.count) groups") { Task { await run() } }
                        .buttonStyle(PrimaryButtonStyle(destructive: true)).disabled(running)
                    Button("Cancel") { dismiss() }.buttonStyle(SecondaryButtonStyle()).disabled(running)
                }
            }
            .padding(Space.xl)
            .background(Palette.bg)
        }
        .interactiveDismissDisabled(running)
    }

    private func run() async {
        running = true
        for g in groups {
            guard let k = g.keeper else { continue }
            do { try await store.merge(g, keeper: k) }
            catch { failures.append("\(g.title ?? ""): \(error.localizedDescription)") }
            done += 1
        }
        running = false
        finished = true
    }
}

struct UndoSheet: View {
    @ObservedObject var store: MusicStore
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [MUndo]?
    @State private var restoring: Double?

    var body: some View {
        NavigationStack {
            List {
                if let list = rows {
                    if list.isEmpty { Text("Nothing merged yet.").foregroundStyle(Palette.text3) }
                    ForEach(list) { r in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.shortPath).font(Type_.callout).foregroundStyle(Palette.text).lineLimit(2)
                                Text("\(MFmt.ago(r.ts)) · \(r.slots?.count ?? 0) playlist spot\((r.slots?.count ?? 0) == 1 ? "" : "s") moved")
                                    .font(Type_.caption).foregroundStyle(Palette.text3)
                            }
                            Spacer()
                            Button {
                                restoring = r.ts
                                Task {
                                    do { try await store.restore(r); store.toaster.show("Restored", tone: .ok); rows = try? await store.undoList() }
                                    catch { store.report(error) }
                                    restoring = nil
                                }
                            } label: {
                                if restoring == r.ts { ProgressView() } else { Text("Restore") }
                            }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                            .disabled(restoring != nil)
                        }
                    }
                } else { ProgressView() }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.bg)
            .navigationTitle("Recently merged")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .modifier(ToastHost(toaster: store.toaster))
        .task { rows = (try? await store.undoList()) ?? [] }
    }
}
