import AVFoundation
import SwiftUI

/// SakuClips: the autonomous clipping pipeline's dashboard. Watch it, steer it, and use every switch the web app has.
/// Server: sakuclips-vm (Flask, one worker) behind Caddy :9582. Password once, kept in the Keychain.
/// Public actions (post now, go live, publish, auto-posting on, posting runs) always go through a confirmation in the views.
@MainActor
final class ClipsStore: ObservableObject {
    static let host = "sakuclips.saku.local"
    let api = APIClient(base: URL(string: "https://\(ClipsStore.host):9582/")!)
    let toaster = Toaster()
    lazy var images = ClipsImages(api: api)

    enum Gate: Equatable {
        case checking, signIn, setup, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }
    @Published var gate: Gate = .checking
    @Published var overview: COverview?
    @Published var overviewError: String?
    /// Changes whenever anything on the server changes; screens refetch when it moves.
    @Published var stamp = ""
    /// Badge counts from the pulse: clips waiting in Review, and campaign clips waiting for Go live / a submission.
    @Published var reviewCount = 0
    @Published var postCount = 0

    private static let passKey = "clips.password"
    private var pulseTask: Task<Void, Never>?

    // Long-lived (AppStores.shared.clips): where the user was, so re-entry shows the same place.
    var savedTab: ClipsTab = .today
    var savedTodayPath: [ClipsMoreRoute] = []
    var savedMorePath: [ClipsMoreRoute] = []
    var savedStudioPath: [ClipsStudioRoute] = []

    private let startFlight = SingleFlight()
    /// The session was confirmed with the server since launch (an open gate from a snapshot isn't, yet).
    private var verified = false
    /// The Clips screens are on screen (the pulse only runs while they are).
    private var visible = false
    private var lastRefresh: Date?
    private var offlineShown = false

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
        // Draw the last Today screen at once when this phone is signed in; start() then checks quietly.
        if let o: COverview = known("api/overview") {
            overview = o
            reviewCount = o.actions?.review ?? 0
            if Keychain.get(Self.passKey) != nil { gate = .open }
        }
    }

    // MARK: sign-in

    /// Opening the app (Root appeared). Already open and checked: refresh quietly, no loading states.
    func enter() async {
        visible = true
        if gate == .open && verified {
            startPulse()
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await loadOverview()
        } else {
            await start()
        }
    }

    /// The Clips screens went away.
    func leave() {
        visible = false
        stopPulse()
        stopAudio()
    }

    func start() async {
        await startFlight.run { [weak self] in await self?.startNow() }
    }

    private func startNow() async {
        let wasOpen = gate == .open
        if !wasOpen { gate = .checking }
        do {
            struct S: Decodable { let setup: Bool; let authed: Bool }
            let s: S = try await api.get("api/auth")
            if s.authed { opened(load: false); await loadOverview(); return }
            if s.setup { gate = .setup; return }
            if Keychain.get(Self.passKey) != nil, (try? await reauthenticate()) != nil { opened(load: false); await loadOverview(); return }
            gate = .signIn
        } catch is CancellationError {
        } catch {
            let unauthorized = (error as? APIError) == APIError.unauthorized
            if wasOpen, gate == .open, !unauthorized {
                // Showing saved data: stay on it, say so once.
                if !offlineShown {
                    offlineShown = true
                    toaster.show("Offline. Showing saved data.", tone: .warn)
                }
            } else {
                gate = .unreachable(error.localizedDescription)
            }
        }
    }

    private func opened(load: Bool = true) {
        verified = true
        offlineShown = false
        if gate != .open { withAnimation(Motion.standard) { gate = .open } }
        if visible { startPulse() }
        if load { Task { await loadOverview() } }
    }

    private func reauthenticate() async throws {
        guard let pw = Keychain.get(Self.passKey) else { gate = .signIn; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/auth/login", json: ["password": pw], retry: false)
        } catch APIError.unauthorized {
            Keychain.set(nil, for: Self.passKey)
            gate = .signIn
            throw APIError.unauthorized
        } catch APIError.server(401, _) {
            Keychain.set(nil, for: Self.passKey)
            gate = .signIn
            throw APIError.unauthorized
        }
    }

    func signIn(_ pw: String) async -> String? {
        do {
            try await api.raw("POST", "api/auth/login", json: ["password": pw], retry: false)
            Keychain.set(pw, for: Self.passKey)
            opened()
            return nil
        } catch APIError.unauthorized {
            return "Wrong password"
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong password" : msg
        } catch {
            return error.localizedDescription
        }
    }

    /// First run: the server has no password yet. Same rule as the web app: at least 10 characters.
    func setPassword(_ pw: String) async -> String? {
        guard pw.count >= 10 else { return "Use at least 10 characters." }
        do {
            try await api.raw("POST", "api/auth/setup", json: ["password": pw], retry: false)
            Keychain.set(pw, for: Self.passKey)
            opened()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        _ = try? await api.raw("POST", "api/auth/logout", retry: false)
        Keychain.set(nil, for: Self.passKey)
        stopPulse()
        verified = false
        api.forgetSnapshots()
        ScreenMemo.clear(prefix: "clips.")
        overview = nil
        savedTodayPath = []; savedMorePath = []; savedStudioPath = []
        gate = .signIn
    }

    func report(_ e: Error) {
        if e is CancellationError { return }
        toaster.show(e.localizedDescription, tone: .bad, seconds: 6)
    }

    // MARK: small helpers

    /// POST and report any error. True when the server said OK.
    @discardableResult
    func post(_ path: String, _ body: [String: Any] = [:], timeout: TimeInterval? = nil) async -> Bool {
        do { try await api.raw("POST", path, json: body, timeout: timeout); return true }
        catch { report(error); return false }
    }
    /// POST and decode the reply; nil (and a toast) on error.
    func postFor<T: Decodable>(_ path: String, _ body: [String: Any] = [:], as type: T.Type = T.self,
                               timeout: TimeInterval? = nil) async -> T? {
        do { return try await api.send("POST", path, json: body, timeout: timeout) }
        catch { report(error); return nil }
    }
    func get<T: Decodable>(_ path: String, as type: T.Type = T.self, timeout: TimeInterval = 30) async throws -> T {
        try api.decodeJSON(try await api.raw("GET", path, timeout: timeout).0)
    }

    // MARK: last known replies (instant screens)

    /// GET that also keeps the reply: in memory (ScreenMemo) always, on disk (snapshot) unless `disk: false`.
    /// Use `disk: false` for anything that may carry tokens or private settings.
    func kept<T: Decodable>(_ path: String, as type: T.Type = T.self, timeout: TimeInterval = 30,
                            disk: Bool = true) async throws -> T {
        let data = try await api.raw("GET", path, timeout: timeout).0
        let v: T = try api.decodeJSON(data)
        if disk { api.remember(path, data: data) }
        ScreenMemo.set("clips." + path, v)
        return v
    }

    /// The last reply kept for `path` (memory first, then the disk snapshot), for drawing a screen at once.
    func known<T: Decodable>(_ path: String, as type: T.Type = T.self) -> T? {
        if let v = ScreenMemo.get("clips." + path, as: T.self) { return v }
        return api.peek(path)
    }

    static func viewsPath(_ range: String) -> String { "api/insights/views?range=\(range)" }
    static func postedPath(_ range: String) -> String { "api/insights/posted?range=\(range)" }
    static func pipelinePath(_ kind: String) -> String { "api/insights/pipeline?kind=\(kind)" }
    static func eventsPath(_ level: String?) -> String { "api/events" + (level.map { "?level=\($0)" } ?? "") }
    static func clipsPath(_ status: String) -> String { "api/clips?status=\(status)&limit=60" }
    static func bouncePath(hours: Int, show: String) -> String { "api/bounce?hours=\(hours)&show=\(show)" }

    // MARK: live refresh

    func startPulse() {
        pulseTask?.cancel()
        pulseTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, let p: CPulse = try? await self.api.get("api/pulse") {
                    if self.reviewCount != (p.review ?? 0) { self.reviewCount = p.review ?? 0 }
                    if self.postCount != (p.post ?? 0) { self.postCount = p.post ?? 0 }
                    if p.stamp != self.stamp {
                        let first = self.stamp.isEmpty
                        self.stamp = p.stamp
                        if !first { await self.loadOverview() }
                    }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }
    func stopPulse() { pulseTask?.cancel(); pulseTask = nil }

    // MARK: today

    func loadOverview() async {
        do {
            let o: COverview = try await kept("api/overview")
            lastRefresh = Date()
            overview = o
            overviewError = nil
            if let a = o.actions {
                reviewCount = a.review ?? 0
                // postCount comes from the pulse only: it counts post rows, the overview counts clips,
                // and writing both made the badge flicker.
            }
        } catch is CancellationError {
        } catch {
            overviewError = error.localizedDescription
        }
    }

    /// Kill switch for the whole pipeline.
    func setPaused(_ on: Bool) async {
        if await post("api/settings", ["paused": on]) {
            toaster.show(on ? "Paused" : "Resumed", tone: on ? .warn : .ok)
            await loadOverview()
        }
    }

    func views(_ range: String) async throws -> CViews { try await kept(Self.viewsPath(range)) }
    func posted(_ range: String) async throws -> CPosted { try await kept(Self.postedPath(range)) }
    func earnings() async throws -> CEarnings { try await kept("api/insights/earnings") }
    func pipeline(_ kind: String) async throws -> [CSource] {
        let r: CPipelineList = try await kept(Self.pipelinePath(kind))
        return r.items ?? []
    }
    func knownPipeline(_ kind: String) -> [CSource]? {
        let r: CPipelineList? = known(Self.pipelinePath(kind))
        return r.map { $0.items ?? [] }
    }
    func clipsMade() async throws -> CClipsMade { try await kept(Self.pipelinePath("clips")) }
    func events(_ level: String?) async throws -> [CEvent] {
        try await kept(Self.eventsPath(level))
    }

    // MARK: review

    func clips(status: String) async throws -> [CClip] { try await kept(Self.clipsPath(status), timeout: 40) }
    func music() async throws -> CMusic { try await kept("api/music") }
    func approve(_ clip: Int, title: String, caption: String, hashtags: [String]) async -> Bool {
        await post("api/clips/\(clip)/approve", ["title": title, "caption": caption, "hashtags": hashtags])
    }
    func reject(_ clip: Int, reason: String) async -> Bool {
        await post("api/clips/\(clip)/reject", ["reason": reason])
    }
    func edit(_ clip: Int, controls: [String: Any], text: String) async -> Bool {
        await post("api/clips/\(clip)/edit", ["controls": controls, "text": text], timeout: 40)
    }
    func timeline(_ clip: Int) async throws -> CTimeline { try await get("api/clips/\(clip)/timeline") }
    func fetchSource(_ clip: Int, wide: Bool) async -> Bool {
        await post("api/clips/\(clip)/source", wide ? ["wide": true] : [:])
    }

    // MARK: posting queue

    func queue() async throws -> CQueue { try await kept("api/queue") }

    func setAuto(_ body: [String: Any]) async -> CAuto? { await postFor("api/autopost", body) }

    func queueAction(_ clip: Int, _ action: String, index: Int? = nil) async -> Bool {
        // "hand" is never sent: Post by hand is gone (poster.tick drops every handoff post since Dec 7).
        guard ["move", "remove", "now", "review"].contains(action) else { return false }
        var body: [String: Any] = ["action": action]
        if let index { body["index"] = index }
        return await post("api/clips/\(clip)/queue", body)
    }

    func goLive(_ clip: Int) async -> Bool { await post("api/clips/\(clip)/golive") }
    func markSubmitted(_ id: Int) async -> Bool { await post("api/submissions/\(id)", ["status": "submitted"]) }

    func burstPrefs(_ prefs: [String: Any]) async -> CBurstPrefs? {
        struct R: Decodable { let burst_prefs: CBurstPrefs }
        let r: R? = await postFor("api/burst", ["action": "prefs", "prefs": prefs])
        return r?.burst_prefs
    }
    func burstPreview(platforms: [String], gap: Int) async throws -> CBurstPreview {
        try await get("api/burst/preview?platforms=\(platforms.joined(separator: ","))&gap=\(gap)")
    }
    func burstStart(clips: [Int], gap: Int, platforms: [String]) async -> Bool {
        var plats: [String: Any] = [:]
        for p in platforms { plats[p] = true }
        return await post("api/burst", ["action": "start", "clips": clips, "gap": gap, "platforms": plats])
    }
    func burstStop() async -> Bool { await post("api/burst", ["action": "stop"]) }

    func text(_ clip: Int) async throws -> CClipText { try await api.get("api/clips/\(clip)/text") }
    func saveText(_ clip: Int, title: String, caption: String, hashtags: String, quiet: Bool = false) async -> CClipText? {
        do {
            return try await api.send("POST", "api/clips/\(clip)/text",
                                      json: ["title": title, "caption": caption, "hashtags": hashtags])
        } catch {
            if !quiet { report(error) }
            return nil
        }
    }

    // MARK: create

    func requests() async throws -> [CRequest] { try await kept("api/requests") }
    func newRequest(text: String, url: String?) async -> Bool {
        var body: [String: Any] = ["text": text]
        if let url, !url.isEmpty { body["url"] = url }
        return await post("api/requests", body)
    }
    func confirmRequest(_ id: Int) async -> Bool { await post("api/requests/\(id)/confirm") }
    func dismissRequest(_ id: Int) async -> Bool { await post("api/requests/\(id)/dismiss") }

    // MARK: steering

    func directions() async throws -> [CDirection] { try await kept("api/directions") }
    func direct(_ text: String) async -> Bool { await post("api/directions", ["text": text]) }
    func works() async throws -> CWorks { try await kept("api/works") }
    func setSetting(_ key: String, _ value: Any) async -> Bool { await post("api/settings", [key: value]) }
    func taste() async throws -> CTaste { try await kept("api/taste") }
    func saveNotes(_ notes: String) async -> Bool { await post("api/taste", ["notes": notes]) }
    func relearn() async -> Bool { await post("api/taste", ["relearn": true]) }

    // MARK: sources

    func sources() async throws -> [CSourceRow] { try await kept("api/sources") }
    func creators() async throws -> [CCreator] { try await kept("api/creators") }
    func addCreator(_ url: String, kind: String) async -> String? {
        struct R: Decodable { let name: String? }
        let r: R? = await postFor("api/creators", ["url": url, "kind": kind], timeout: 90)
        return r.map { $0.name ?? "creator" }
    }
    func setCreator(_ id: Int, status: String, reason: String? = nil) async -> Bool {
        var body: [String: Any] = ["status": status]
        if let reason { body["reason"] = reason }
        return await post("api/creators/\(id)", body)
    }
    func addSource(_ url: String) async -> Bool { await post("api/sources", ["url": url]) }
    func sourceAction(_ id: Int, _ action: String) async -> Bool {
        guard action == "retry" || action == "skip" else { return false }
        return await post("api/sources/\(id)/\(action)")
    }

    // MARK: campaigns + stats

    func campaigns() async throws -> [CCampaign] { try await kept("api/campaigns") }
    func addCampaign(_ body: [String: Any]) async -> [String]? {
        struct R: Decodable { let problems: [String]? }
        let r: R? = await postFor("api/campaigns", body, timeout: 180)
        return r.map { $0.problems ?? [] }
    }
    func updateCampaign(_ id: Int, _ body: [String: Any]) async -> Bool { await post("api/campaigns/\(id)", body) }
    func stats() async throws -> CStats { try await kept("api/stats") }
    func logPayout(amount: String, note: String) async -> Bool { await post("api/earnings", ["amount": amount, "note": note]) }

    // MARK: bounce

    func bounce(hours: Int, show: String) async throws -> CBounce { try await kept(Self.bouncePath(hours: hours, show: show)) }
    /// Memory only: the reply carries the reader's session.
    func bounceReader() async throws -> CReader { try await kept("api/bounce/reader", timeout: 70, disk: false) }
    func bounceDismiss(_ id: Int) async -> Bool { await post("api/bounce/dismiss", ["id": id]) }
    func bounceAuto(_ body: [String: Any]) async -> CBounce.Auto? { await postFor("api/bounce/auto", body) }
    func bounceCredit(_ account: Int, _ on: Bool) async -> Bool { await post("api/bounce/accounts/\(account)/credit", ["on": on]) }
    func bounceRemove(_ account: Int) async -> Bool { await post("api/bounce/accounts/\(account)/remove") }
    func bounceAdd(_ text: String, credit: Bool) async -> Int? {
        struct R: Decodable { let added: [CJ]? }
        let r: R? = await postFor("api/bounce/accounts", ["text": text, "credit": credit], timeout: 120)
        return r.map { $0.added?.count ?? 0 }
    }
    func bounceRefresh() async -> Bool { await post("api/bounce/refresh", timeout: 120) }
    func bounceGrabAll(hours: Int) async -> Int? {
        struct R: Decodable { let queued: Int? }
        let r: R? = await postFor("api/bounce/grab_all", ["hours": hours], timeout: 60)
        return r.map { $0.queued ?? 0 }
    }
    func bounceGrab(_ ids: [Int], force: Bool, mode: String, every: Double, start: Double?) async -> Int? {
        struct R: Decodable { let queued: Int? }
        var body: [String: Any] = ["ids": ids, "force": force, "mode": mode, "every": every]
        body["start"] = start.map { $0 as Any } ?? NSNull()
        let r: R? = await postFor("api/bounce/grab", body, timeout: 60)
        return r.map { $0.queued ?? 0 }
    }
    func bounceConnectReader(_ sessionid: String) async -> CReader? {
        await postFor("api/bounce/reader", ["sessionid": sessionid], timeout: 190)
    }

    // MARK: setup

    // Not kept anywhere: account and settings replies may carry webhooks/keys, and Setup seeds edit fields from them.
    func accounts() async throws -> CAccounts { try await get("api/accounts") }
    func settings() async throws -> CJ { try await get("api/settings") }
    func saveSettings(_ body: [String: Any]) async -> Bool { await post("api/settings", body) }
    func testAlerts() async {
        struct R: Decodable { let bark: Bool?; let push: Bool?; let discord: Bool? }
        guard let r: R = await postFor("api/alerts/test", timeout: 40) else { return }
        let pushed = r.push ?? r.bark ?? false
        toaster.show("Phone push \(pushed ? "sent" : "not sent (outside alert hours, or ntfy not set up)") · Discord \(r.discord == true ? "sent" : "not set")",
                     tone: pushed || r.discord == true ? .ok : .warn)
    }
    func accountAction(_ platform: String, _ action: String, _ body: [String: Any] = [:]) async -> CJ? {
        await postFor("api/accounts/\(platform)/\(action)", body, timeout: 60)
    }
    func youtubeReauthURL() async -> URL? {
        do {
            let r: CJ = try await get("api/accounts/youtube/reauth")
            return URL(string: r["auth_url"].str)
        } catch { report(error); return nil }
    }
    func saveKeys(_ body: [String: Any]) async -> CJ? { await postFor("api/studio/keys", body, timeout: 60) }

    // MARK: studio

    func studioHome() async throws -> CStudioHome { try await kept("api/studio") }
    func studioProject(_ id: Int) async throws -> CStudioProject { try await kept("api/studio/\(id)") }
    func studioStamp(_ id: Int) async throws -> CStudioStamp { try await get("api/studio/\(id)/stamp", timeout: 15) }
    func studioNew(prompt: String, settings: [String: Any], remember: Bool) async -> Int? {
        struct R: Decodable { let id: Int }
        let r: R? = await postFor("api/studio", ["prompt": prompt, "settings": settings, "remember": remember])
        return r?.id
    }
    /// Every Studio write answers with the whole project; nil on error (already reported).
    func studio(_ id: Int, _ path: String, _ body: [String: Any] = [:], timeout: TimeInterval = 40) async -> CStudioProject? {
        await postFor("api/studio/\(id)" + (path.isEmpty ? "" : "/\(path)"), body, timeout: timeout)
    }
    func studioGo(_ id: Int, step: String, args: [String: Any] = [:]) async -> CStudioProject? {
        await studio(id, "go", ["step": step, "args": args])
    }
    func studioArchive(_ id: Int) async -> Bool { await post("api/studio/\(id)/archive") }
    func sceneAlts(_ pid: Int, _ sid: Int) async throws -> [CJ] {
        let r: CJ = try await get("api/studio/\(pid)/scene/\(sid)/alts")
        return r["alts"].array
    }
    func sceneSearch(_ pid: Int, _ sid: Int, q: String, kind: String) async throws -> [CJ] {
        let qq = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+#"))) ?? q
        let r: CJ = try await get("api/studio/\(pid)/scene/\(sid)/search?q=\(qq)&kind=\(kind)", timeout: 90)
        return r["alts"].array
    }
    func ideas() async throws -> [CIdea] {
        let r: CIdeasReply = try await kept("api/ideas")
        return r.ideas
    }
    func knownIdeas() -> [CIdea]? {
        let r: CIdeasReply? = known("api/ideas")
        return r?.ideas
    }
    func newIdea(_ text: String) async -> Bool { await post("api/ideas", ["text": text]) }
    func deleteIdea(_ id: Int) async -> Bool { await post("api/ideas/\(id)/delete") }

    // MARK: media

    var cookies: [HTTPCookie] { HTTPCookieStorage.shared.cookies(for: api.base) ?? [] }
    func clipURL(_ id: Int) -> URL { api.url("media/clip/\(id)") }
    func player(_ id: Int) -> AVPlayer { player(path: "media/clip/\(id)") }
    /// Any signed-in media path (clips, source footage, Studio drafts, voices) as a player with the session cookie.
    func player(path: String) -> AVPlayer {
        let asset = AVURLAsset(url: api.url(path), options: [AVURLAssetHTTPCookiesKey: cookies])
        return AVPlayer(playerItem: AVPlayerItem(asset: asset))
    }
    private var audio: AVPlayer?
    /// Voice samples and scene voices: one at a time.
    func playAudio(_ path: String) {
        audio?.pause()
        let p = player(path: path)
        audio = p
        p.play()
    }
    func stopAudio() { audio?.pause(); audio = nil }
    /// Downloads a signed-in file for the share sheet (save to Photos / Files).
    func download(_ path: String, as name: String) async -> URL? {
        do { return try await api.download(path, as: name) } catch { report(error); return nil }
    }
}

struct CIdeasReply: Decodable { let ideas: [CIdea] }

// MARK: - Warm-up

extension ClipsStore: WarmableStore {
    /// Silent: signs in only with the saved password, never shows the password screen, never starts the pulse.
    func warm() async {
        if gate == .open && verified { await loadOverview() } else { await start() }
        guard gate == .open, verified else { return }
        let range = UserDefaults.standard.string(forKey: "clips.viewsRange") ?? "7d"
        await withTaskGroup(of: Void.self) { g in
            g.addTask { _ = try? await self.queue() }
            g.addTask { _ = try? await self.works() }
            g.addTask { _ = try? await self.requests() }
            g.addTask { _ = try? await self.views(range) }
        }
    }
}

/// Clip thumbnails through the signed-in session, at most 4 at a time.
@MainActor
final class ClipsImages {
    private let api: APIClient
    private let cache = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(api: APIClient) { self.api = api; cache.countLimit = 300 }

    func cached(_ path: String) -> UIImage? { cache.object(forKey: path as NSString) }
    func forget(_ path: String) { cache.removeObject(forKey: path as NSString) }

    func load(_ path: String) async -> UIImage? {
        if let i = cached(path) { return i }
        if let t = inflight[path] { return await t.value }
        let t = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            await self.acquire()
            defer { self.release() }
            guard let r = try? await self.api.raw("GET", path, retry: true, timeout: 30), let img = UIImage(data: r.0) else { return nil }
            let ready = await img.byPreparingForDisplay() ?? img
            self.cache.setObject(ready, forKey: path as NSString)
            return ready
        }
        inflight[path] = t
        let img = await t.value
        inflight[path] = nil
        return img
    }

    private func acquire() async {
        if running < 4 { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }
}
