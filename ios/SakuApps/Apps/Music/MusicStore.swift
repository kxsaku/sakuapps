import AVFoundation
import SwiftUI

/// SakuMusic: find music, hear 30-second previews, download into the library, and keep the library honest
/// (Needs-review audition, duplicates). Not a music player. Server: ~/sakumusic (one worker: calls are kept serial-ish).
@MainActor
final class MusicStore: ObservableObject {
    static let host = "sakumusic.saku.local"
    let api = APIClient(base: URL(string: "https://\(MusicStore.host):8087/")!)
    let toaster = Toaster()
    let preview = PreviewPlayer()

    enum Gate: Equatable {
        case checking, enterPin, createPin, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }
    @Published var gate: Gate = .checking
    @Published var queue: [MQueueRow] = []
    @Published var activity: MActivity?
    @Published var openReviews: Int?
    @Published var tracked: [MArtistMark] = []
    @Published var blocked: [MArtistMark] = []
    @Published var requested: Set<String> = []          // track ids just sent to the queue from this phone
    @Published var playlists: [MPlaylist] = []
    @Published var playlistsLoaded = false
    @Published var trackers: [MTracker] = []
    @Published var trackersLoaded = false
    @Published var lyricsJob: MLyricsJob?
    @Published var libStats: MLibraryStats?
    @Published var recentDone: [Double] = []           // completion times seen live -> throughput + ETA
    @Published var liveStream = false                  // the queue event stream is connected
    @Published var lyricsPageOpen = false

    private static let pinKey = "music.pin"

    // Long-lived (AppStores.shared.music): what the screens showed last, so re-entry is instant.
    /// Explore feed, kept here (and on disk) so the tab draws at once; refreshed quietly when older than 5 min.
    @Published var exploreFeed: MFeed?
    var feedLoadedAt: Date?
    /// Last search on the Search tab (query + results), restored on re-entry.
    var searchQuery = ""
    var searchResult: MSearch?
    var searchGenre: MGenre?
    /// Selected tab and each tab's navigation path, restored on re-entry.
    var uiTab: MusicTab = .search
    var uiPaths: [MusicTab: [MusicRoute]] = [:]

    /// The Library tab as last shown (segment, lists, paging), restored on re-entry.
    struct LibraryMemo {
        var tab = "recent"
        var recent: [MPlexAlbum]?
        var tracks: [MPlexTrack] = []
        var albums: [MPlexAlbum] = []
        var artists: [MPlexArtist] = []
        var total = 0
        var page = 1
    }
    var library = LibraryMemo()

    private let entry = SingleFlight()
    private let refresher = SingleFlight()
    private var verified = false                       // the server confirmed this session since launch
    private var lastRefresh: Date?
    private var offlineToasted = false

    /// Paths whose replies are kept on disk for an instant first frame (library metadata only, nothing secret).
    enum Snap {
        static let queue = "api/download/queue/snapshot"
        static let tracked = "api/tracked-artists"
        static let blocked = "api/blocked-artists"
        static let reviews = "api/review?status=open"
        static let playlists = "api/plex/playlists"
        static let feed = "api/explore/feed"
        static let libStats = "api/plex/library"
        static let libRecent = "api/plex/library/recent?limit=25"
        static let trackers = "api/trackers"
    }

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
        preview.api = api
        preview.toast = { [weak self] in self?.toaster.show($0, tone: .bad) }
        prefillFromSnapshots()
    }

    /// Draw what was there last time: fill from the snapshot cache and, if this phone has a saved PIN, open
    /// straight away. The session is still checked by `start()`; a wrong/stale PIN still lands on the PIN gate.
    private func prefillFromSnapshots() {
        guard SnapshotCache.shared.enabled else { return }
        var any = false
        if let q: [MQueueRow] = api.peek(Snap.queue) { queue = q; any = true }
        if let t: [MArtistMark] = api.peek(Snap.tracked) { tracked = t; any = true }
        if let b: [MArtistMark] = api.peek(Snap.blocked) { blocked = b }
        if let r: MReviewList = api.peek(Snap.reviews) { openReviews = r.counts?.open ?? r.items.count; any = true }
        if let p: [MPlaylist] = api.peek(Snap.playlists) { playlists = p; playlistsLoaded = true; any = true }
        if let t: [MTracker] = api.peek(Snap.trackers) { trackers = t; trackersLoaded = true }
        if let f: MFeed = api.peek(Snap.feed) { exploreFeed = f; any = true }
        if let s: MLibraryStats = api.peek(Snap.libStats) { libStats = s }
        if let r: [MPlexAlbum] = api.peek(Snap.libRecent) { library.recent = r }
        if any, Keychain.get(Self.pinKey) != nil { gate = .open }
    }

    // MARK: sign-in

    /// Root's entry point: an open app only refreshes quietly (at most every 15 s); otherwise sign in.
    func enter() async {
        if gate == .open && verified {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshQuiet()
        } else {
            await start()
        }
    }

    func start() async {
        await entry.run { [weak self] in await self?.startNow() }
    }

    private func startNow() async {
        let showing = gate == .open                    // cached screens are up: check behind them
        if !showing { gate = .checking }
        do {
            struct S: Decodable { let unlocked: Bool; let pin_set: Bool }
            let s: S = try await api.get("api/auth/status")
            if s.unlocked { await opened(); return }
            if !s.pin_set { gate = .createPin; return }
            if Keychain.get(Self.pinKey) != nil {
                do {
                    try await reauthenticate()
                    await opened(); return
                } catch let e as APIError where showing && e != .unauthorized {
                    // Saved data is on screen and the server can't be reached: keep showing it.
                    if case .server = e { gate = .enterPin; return }
                    if !offlineToasted { offlineToasted = true; toaster.show("Offline. Showing saved data.") }
                    return
                } catch {}
            }
            gate = .enterPin
        } catch is CancellationError {
        } catch {
            if showing {
                if !offlineToasted { offlineToasted = true; toaster.show("Offline. Showing saved data.") }
            } else {
                gate = .unreachable(error.localizedDescription)
            }
        }
    }

    private func opened() async {
        verified = true
        offlineToasted = false
        if gate != .open { withAnimation(Motion.standard) { gate = .open } }
        await refreshQuiet()
    }

    /// The main-screen data, in place: no gate change, no skeletons.
    func refreshQuiet() async {
        await refresher.run { [weak self] in
            guard let self else { return }
            self.lastRefresh = Date()
            await self.loadMarks()
            await self.loadQueue()
            await self.loadReviewCount()
            await self.pollLyricsJob()
        }
    }

    private func reauthenticate() async throws {
        guard let pin = Keychain.get(Self.pinKey) else { gate = .enterPin; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/auth/unlock", json: ["pin": pin], retry: false)
        } catch APIError.unauthorized {
            // retry: false turns a 401 into .unauthorized: the saved PIN is stale
            Keychain.set(nil, for: Self.pinKey)
            gate = .enterPin
            throw APIError.unauthorized
        } catch APIError.server(let status, _) where status == 401 || status == 400 {
            Keychain.set(nil, for: Self.pinKey)
            gate = .enterPin
            throw APIError.unauthorized
        }
    }

    func submitPin(_ pin: String, creating: Bool) async -> String? {
        do {
            try await api.raw("POST", creating ? "api/auth/set-pin" : "api/auth/unlock", json: ["pin": pin], retry: false)
            Keychain.set(pin, for: Self.pinKey)
            await opened()
            return nil
        } catch APIError.unauthorized {
            return "Wrong PIN"                      // retry: false turns a 401 into .unauthorized
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong PIN" : msg
        } catch {
            return error.localizedDescription
        }
    }

    func report(_ error: Error) {
        if error is CancellationError { return }
        toaster.show(error.localizedDescription, tone: .bad)
    }

    // MARK: finding music

    func search(_ q: String) async throws -> (MSearch, MGenre?) {
        let enc = Self.enc(q)                       // strict: & = + must not leak into the query
        async let s: MSearch = api.get("api/spotify/search?q=\(enc)&type=track,album,artist&limit=20")
        let genre: MGenre? = try? await api.get("api/genre/detect?q=\(enc)&limit=20")
        return (try await s, genre)
    }

    func album(_ id: String) async throws -> MAlbum { try await api.get("api/spotify/album/\(id)") }
    func artist(_ id: String) async throws -> MArtistPage { try await api.get("api/spotify/artist/\(id)/full", as: MArtistPage.self) }
    func feed(force: Bool = false) async throws -> MFeed {
        let (data, _) = try await api.raw("GET", Snap.feed + (force ? "?force=1" : ""))
        let f: MFeed = try api.decodeJSON(data)
        api.remember(Snap.feed, data: data)
        exploreFeed = f
        feedLoadedAt = Date()
        return f
    }
    func reshuffle() async throws -> MFeed { try await api.send("POST", "api/explore/reshuffle", json: [String: Any](), timeout: 60) }

    // MARK: taste

    func loadMarks() async {
        if let t: [MArtistMark] = try? await api.getCached(Snap.tracked) { tracked = t }
        if let b: [MArtistMark] = try? await api.getCached(Snap.blocked) { blocked = b }
    }
    /// Tracked ids can be bare Deezer digits ('13631667'); the artist page wants 'dz_artist_13631667'
    /// (same rule as MArtistRef.routeId).
    static func artistRouteId(_ id: String) -> String { Int(id) != nil ? "dz_artist_\(id)" : id }
    static func bareArtistId(_ id: String) -> String {
        id.hasPrefix("dz_artist_") ? String(id.dropFirst("dz_artist_".count)) : id
    }
    func isTracked(_ id: String) -> Bool {
        let want = Self.bareArtistId(id)
        return tracked.contains { Self.bareArtistId($0.artist_id) == want }
    }
    func isBlocked(_ id: String) -> Bool { blocked.contains { $0.artist_id == id } }

    func setTracked(_ a: MArtist, _ on: Bool) async {
        do {
            if on {
                try await api.raw("POST", "api/tracked-artists", json: ["artistId": a.id, "name": a.name ?? "",
                                                                       "imageUrl": a.images?.first?.url ?? ""])
                toaster.show("Tracking \(a.name ?? "artist")", tone: .ok)
            } else {
                try await api.raw("DELETE", "api/tracked-artists/\(a.id)")
                toaster.show("Artist untracked")
            }
            await loadMarks()
        } catch { report(error) }
    }
    func untrack(_ artistId: String) async {
        do { try await api.raw("DELETE", "api/tracked-artists/\(artistId)"); await loadMarks() } catch { report(error) }
    }
    func setBlocked(id: String, name: String, _ on: Bool) async {
        do {
            if on {
                try await api.raw("POST", "api/blocked-artists", json: ["artistId": id, "name": name])
                toaster.show("\(name) won't be recommended")
            } else {
                try await api.raw("DELETE", "api/blocked-artists/\(id)")
                toaster.show("Artist unblocked")
            }
            await loadMarks()
        } catch { report(error) }
    }

    // MARK: downloads (real: the worker fetches the song into the library)

    enum TrackState { case owned, queued, available }
    func state(_ t: MTrack) -> TrackState {
        if t.owned { return .owned }
        if requested.contains(t.id) { return .queued }
        if let r = queue.first(where: { $0.spotify_id == t.id }) {
            switch r.status {
            case "pending", "downloading", "held": return .queued
            case "done": return .owned
            default: break
            }
        }
        return .available
    }

    @discardableResult
    func download(_ t: MTrack, quiet: Bool = false) async -> Bool {
        var body: [String: Any] = ["spotifyId": t.id, "artist": t.artists?.first?.name ?? "Unknown", "title": t.displayTitle]
        if let a = t.album?.name { body["album"] = a }
        if let art = t.album?.images?.first?.url { body["albumArtUrl"] = art }
        if let d = t.duration_ms { body["durationMs"] = d }
        if let n = t.track_number { body["trackNumber"] = n }
        if let i = t.external_ids?.isrc { body["isrc"] = i }
        do {
            try await api.raw("POST", "api/download/track", json: body, retry: true)
            requested.insert(t.id)
            if !quiet { toaster.show("Added to the download queue", tone: .ok, seconds: 2.5) }
            return true
        } catch APIError.server(409, _) {
            requested.insert(t.id)
            if !quiet { toaster.show("Already in the queue") }
            return true
        } catch {
            report(error)
            return false
        }
    }

    func downloadAlbum(_ a: MAlbum) async {
        let tracks = a.tracks?.items ?? []
        let missing = tracks.filter { state($0) == .available }
        if missing.count == tracks.count {
            do {
                struct R: Decodable { let queued: Int? }
                let r: R = try await api.send("POST", "api/download/album", json: ["albumId": a.id], timeout: 60)
                tracks.forEach { requested.insert($0.id) }
                toaster.show("Queued \(r.queued ?? missing.count) tracks from \u{201C}\(a.name ?? "album")\u{201D}", tone: .ok)
            } catch { report(error) }
        } else {
            var ok = 0
            for t in missing {
                if await download(t.with(album: a), quiet: true) { ok += 1 }
            }
            if ok == missing.count { toaster.show("Queued \(ok) tracks", tone: .ok) }
            else { toaster.show("Queued \(ok) of \(missing.count); the rest failed", tone: .warn) }
        }
        await loadQueue()
    }

    func downloadAlbum(id: String) async {
        do { let a = try await album(id); await downloadAlbum(a) } catch { report(error) }
    }

    func loadQueue() async {
        do {
            var q: [MQueueRow] = try await api.getCached(Snap.queue)
            for i in q.indices {                       // keep the live step/format the event stream gave us
                if let old = queue.first(where: { $0.id == q[i].id }), old.status == q[i].status {
                    q[i].step = old.step; q[i].fmt = old.fmt
                }
            }
            if q != queue { queue = q }
            let live = Set(q.filter { ["pending", "downloading", "held"].contains($0.status) }.compactMap(\.spotify_id))
            requested = requested.filter { id in live.contains(id) || !q.contains(where: { $0.spotify_id == id }) }
        } catch is CancellationError {
        } catch { }
    }
    func loadActivity() async {
        if let a: MActivity = try? await api.get("api/download/activity"), a != activity { activity = a }
    }
    func history() async throws -> [MHistoryRow] { try await api.get("api/download/history?limit=100") }
    func libraryStats() async -> MLibraryStats? { try? await api.getCached(Snap.libStats) }

    func cancel(_ row: MQueueRow) async {
        withAnimation(Motion.standard) { queue.removeAll { $0.id == row.id } }
        do { try await api.raw("DELETE", "api/download/queue/\(row.id)") } catch { report(error); await loadQueue() }
    }
    func retry(_ row: MQueueRow) async {
        do { try await api.raw("POST", "api/download/queue/\(row.id)/retry"); toaster.show("Retrying", tone: .ok) }
        catch { report(error) }
        await loadQueue()
    }
    func retryAll() async {
        do {
            struct R: Decodable { let retried: Int? }
            let r: R = try await api.send("POST", "api/download/retry-all-failed", timeout: 60)
            toaster.show("Retrying \(r.retried ?? 0) songs", tone: .ok)
        } catch { report(error) }
        await loadQueue()
    }

    // MARK: needs review

    func loadReviewCount() async {
        if let r: MReviewList = try? await api.getCached(Snap.reviews, as: MReviewList.self) { openReviews = r.counts?.open ?? r.items.count }
    }
    func reviews(_ status: String) async throws -> MReviewList {
        if status == "open" { return try await api.getCached(Snap.reviews) }     // same reply as the badge count
        return try await api.get("api/review?status=\(status)")
    }
    func review(_ id: Int) async throws -> MReviewDetail { try await api.get("api/review/\(id)", as: MReviewDetail.self) }
    func reviewAction(_ id: Int, _ action: String, _ body: [String: Any] = [:], timeout: TimeInterval? = nil) async throws {
        try await api.raw("POST", "api/review/\(id)/\(action)", json: body, timeout: timeout)
    }
    func reviewAudio(_ id: Int, _ option: String) -> URL { api.url("api/review/\(id)/audio/\(option)") }

    // MARK: duplicates

    func dupes() async throws -> MDupes { try await api.get("api/dupes", as: MDupes.self) }
    func scanDupes() async throws { try await api.raw("POST", "api/dupes/scan", json: ["full": true]) }
    func merge(_ f: MFinding, keeper: String) async throws {
        try await api.raw("POST", "api/dupes/\(f.id)/merge", json: ["keeper": keeper], timeout: 600)
    }
    func dismiss(_ f: MFinding, _ decision: String) async throws {
        try await api.raw("POST", "api/dupes/\(f.id)/dismiss", json: ["decision": decision])
    }
    func sendToReview(_ f: MFinding, copy: String, reason: String) async throws {
        try await api.raw("POST", "api/dupes/\(f.id)/review", json: ["copy": copy, "reason": reason])
    }
    func undoList() async throws -> [MUndo] { try await api.get("api/dupes-undo") }
    func restore(_ u: MUndo) async throws { try await api.raw("POST", "api/dupes-undo", json: ["ts": u.ts], timeout: 300) }
    func dupeAudio(_ copy: String) -> URL { api.url("api/dupes/audio/\(copy)") }

    var cookies: [HTTPCookie] { HTTPCookieStorage.shared.cookies(for: api.base) ?? [] }
}

// MARK: - 30-second previews

/// One preview at a time. Plays Deezer's public preview URL directly; if it has expired (they last ~3 h)
/// or is missing, downloads the server's proxied copy (~480 KB) and plays that.
@MainActor
final class PreviewPlayer: ObservableObject {
    @Published var current: MTrack?
    @Published var playing = false
    @Published var loading = false
    @Published var position: Double = 0
    weak var api: APIClient?
    private var player: AVPlayer?
    private var timeObs: Any?
    private var endObs: NSObjectProtocol?
    private var statusObs: NSKeyValueObservation?
    private var triedFallback = false

    func toggle(_ t: MTrack) {
        if current?.id == t.id {
            if playing { player?.pause(); playing = false } else { player?.play(); playing = true }
            return
        }
        play(t)
    }

    func play(_ t: MTrack) {
        stop()
        current = t
        triedFallback = false
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if Demo.isOn { playing = true; position = 11; return }
        if let s = t.preview_url, let u = URL(string: s) { start(u) } else { Task { await fallback() } }
    }

    private func start(_ url: URL) {
        loading = true
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        player = p
        statusObs = item.observe(\.status) { [weak self] it, _ in
            Task { @MainActor in
                guard let self else { return }
                if it.status == .readyToPlay { self.loading = false }
                if it.status == .failed { await self.fallback() }
            }
        }
        timeObs = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.position = t.seconds }
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { withAnimation(Motion.standard) { self?.stop() } }
        }
        p.play()
        playing = true
    }

    private func fallback() async {
        guard !triedFallback, let t = current, let api else {
            if current != nil { stop(); toast?("Preview not available for this track") }
            return
        }
        triedFallback = true
        teardown()
        loading = true
        do {
            let file = try await api.download("api/spotify/preview/\(t.id)", as: "preview-\(t.id).mp3", timeout: 30)
            guard current?.id == t.id else { return }
            start(file)
        } catch {
            stop()
            toast?("Preview not available for this track")
        }
    }

    var toast: ((String) -> Void)?

    /// Jump within the preview (tap/drag on the progress line, like the website's seek bar).
    func seek(to seconds: Double) {
        let len = duration
        let t = min(max(seconds, 0), len)
        position = t
        player?.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    /// Preview length in seconds (30 until the item reports its own).
    var duration: Double {
        if let d = player?.currentItem?.duration.seconds, d.isFinite, d > 0 { return d }
        return 30
    }

    private func teardown() {
        player?.pause()
        if let timeObs { player?.removeTimeObserver(timeObs) }
        if let endObs { NotificationCenter.default.removeObserver(endObs) }
        statusObs?.invalidate()
        timeObs = nil; endObs = nil; statusObs = nil; player = nil
    }

    func stop() {
        teardown()
        current = nil; playing = false; loading = false; position = 0
    }
}


extension MusicStore: WarmableStore {
    /// Silent: signs in only with the saved PIN (never asks), then loads the main screens.
    func warm() async {
        await enter()
        if gate == .open, exploreFeed == nil { _ = try? await feed(force: false) }
    }
}
