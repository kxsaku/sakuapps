import AVFoundation
import SwiftUI

/// SakuClips: the autonomous clipping pipeline's dashboard. Watch it, steer it, and use the few switches
/// that matter. Server: sakuclips-vm (Flask, one worker) behind Caddy :9582. Password once, kept in the Keychain.
/// Public actions (post now, make a clip, auto-posting on) always go through a confirmation in the views.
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

    private static let passKey = "clips.password"
    private var pulseTask: Task<Void, Never>?

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
    }

    // MARK: sign-in

    func start() async {
        gate = .checking
        do {
            struct S: Decodable { let setup: Bool; let authed: Bool }
            let s: S = try await api.get("api/auth")
            if s.authed { opened(); return }
            if s.setup { gate = .setup; return }
            if Keychain.get(Self.passKey) != nil, (try? await reauthenticate()) != nil { opened(); return }
            gate = .signIn
        } catch is CancellationError {
        } catch {
            gate = .unreachable(error.localizedDescription)
        }
    }

    private func opened() {
        withAnimation(Motion.standard) { gate = .open }
        startPulse()
        Task { await loadOverview() }
    }

    private func reauthenticate() async throws {
        guard let pw = Keychain.get(Self.passKey) else { gate = .signIn; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/auth/login", json: ["password": pw], retry: false)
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
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong password" : msg
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        _ = try? await api.raw("POST", "api/auth/logout", retry: false)
        Keychain.set(nil, for: Self.passKey)
        stopPulse()
        gate = .signIn
    }

    func report(_ e: Error) {
        if e is CancellationError { return }
        toaster.show(e.localizedDescription, tone: .bad, seconds: 6)
    }

    // MARK: live refresh

    func startPulse() {
        pulseTask?.cancel()
        pulseTask = Task { [weak self] in
            while !Task.isCancelled {
                if let self, let p: CPulse = try? await self.api.get("api/pulse"), p.stamp != self.stamp {
                    let first = self.stamp.isEmpty
                    self.stamp = p.stamp
                    if !first { await self.loadOverview() }
                }
                try? await Task.sleep(nanoseconds: 6_000_000_000)
            }
        }
    }
    func stopPulse() { pulseTask?.cancel(); pulseTask = nil }

    // MARK: today

    func loadOverview() async {
        do {
            let o: COverview = try api.decodeJSON(try await api.raw("GET", "api/overview", timeout: 30).0)
            overview = o
            overviewError = nil
        } catch is CancellationError {
        } catch {
            overviewError = error.localizedDescription
        }
    }

    /// Kill switch for the whole pipeline.
    func setPaused(_ on: Bool) async {
        do {
            try await api.raw("POST", "api/settings", json: ["paused": on])
            toaster.show(on ? "Paused. Nothing new is made or posted." : "Running again", tone: on ? .warn : .ok)
            await loadOverview()
        } catch { report(error) }
    }

    func views(_ range: String) async throws -> CViews { try await api.get("api/insights/views?range=\(range)") }
    func posted(_ range: String) async throws -> CPosted { try await api.get("api/insights/posted?range=\(range)") }
    func pipeline(_ kind: String) async throws -> [CSource] {
        let r: CPipelineList = try await api.get("api/insights/pipeline?kind=\(kind)")
        return r.items ?? []
    }
    func held() async throws -> [CClip] { try await api.get("api/clips?status=qa_failed&limit=60") }
    func events(_ level: String?) async throws -> [CEvent] {
        try await api.get("api/events" + (level.map { "?level=\($0)" } ?? ""))
    }

    // MARK: posting queue

    func queue() async throws -> CQueue { try api.decodeJSON(try await api.raw("GET", "api/queue", timeout: 30).0) }

    func setAuto(_ body: [String: Any]) async -> CAuto? {
        do { return try await api.send("POST", "api/autopost", json: body) }
        catch { report(error); return nil }
    }

    func queueAction(_ clip: Int, _ action: String, index: Int? = nil) async -> Bool {
        // Only the safe actions plus "now" (confirmed in the view). "hand" and "review" are never sent:
        // both break a clip since the pipeline went autonomous.
        guard ["move", "remove", "now"].contains(action) else { return false }
        var body: [String: Any] = ["action": action]
        if let index { body["index"] = index }
        do { try await api.raw("POST", "api/clips/\(clip)/queue", json: body); return true }
        catch { report(error); return false }
    }

    func text(_ clip: Int) async throws -> CClipText { try await api.get("api/clips/\(clip)/text") }
    func saveText(_ clip: Int, title: String, caption: String, hashtags: String) async -> CClipText? {
        do {
            return try await api.send("POST", "api/clips/\(clip)/text",
                                      json: ["title": title, "caption": caption, "hashtags": hashtags])
        } catch { report(error); return nil }
    }

    // MARK: create

    func requests() async throws -> [CRequest] { try await api.get("api/requests") }
    func newRequest(text: String, url: String?) async -> Bool {
        var body: [String: Any] = ["text": text]
        if let url, !url.isEmpty { body["url"] = url }
        do { try await api.raw("POST", "api/requests", json: body); return true }
        catch { report(error); return false }
    }
    func confirmRequest(_ id: Int) async -> Bool {
        do { try await api.raw("POST", "api/requests/\(id)/confirm"); return true }
        catch { report(error); return false }
    }
    func dismissRequest(_ id: Int) async {
        do { try await api.raw("POST", "api/requests/\(id)/dismiss") } catch { report(error) }
    }

    // MARK: steering

    func directions() async throws -> [CDirection] { try await api.get("api/directions") }
    func direct(_ text: String) async -> Bool {
        do { try await api.raw("POST", "api/directions", json: ["text": text]); return true }
        catch { report(error); return false }
    }
    func works() async throws -> CWorks { try api.decodeJSON(try await api.raw("GET", "api/works", timeout: 30).0) }
    func setSetting(_ key: String, _ value: Any) async -> Bool {
        do { try await api.raw("POST", "api/settings", json: [key: value]); return true }
        catch { report(error); return false }
    }
    func taste() async throws -> CTaste { try await api.get("api/taste") }
    func saveNotes(_ notes: String) async -> Bool {
        do { try await api.raw("POST", "api/taste", json: ["notes": notes]); return true }
        catch { report(error); return false }
    }

    // MARK: sources

    func sources() async throws -> [CSourceRow] { try await api.get("api/sources") }
    func creators() async throws -> [CCreator] { try await api.get("api/creators") }
    func addCreator(_ url: String, kind: String) async -> Bool {
        do { try await api.raw("POST", "api/creators", json: ["url": url, "kind": kind], timeout: 90); return true }
        catch { report(error); return false }
    }
    func setCreator(_ id: Int, status: String, reason: String? = nil) async -> Bool {
        var body: [String: Any] = ["status": status]
        if let reason { body["reason"] = reason }
        do { try await api.raw("POST", "api/creators/\(id)", json: body); return true }
        catch { report(error); return false }
    }
    func sourceAction(_ id: Int, _ action: String) async -> Bool {
        guard action == "retry" || action == "skip" else { return false }
        do { try await api.raw("POST", "api/sources/\(id)/\(action)"); return true }
        catch { report(error); return false }
    }

    // MARK: bounce

    func bounce(hours: Int, show: String) async throws -> CBounce {
        try api.decodeJSON(try await api.raw("GET", "api/bounce?hours=\(hours)&show=\(show)", timeout: 30).0)
    }
    func bounceDismiss(_ id: Int) async -> Bool {
        do { try await api.raw("POST", "api/bounce/dismiss", json: ["id": id]); return true }
        catch { report(error); return false }
    }
    func bounceAuto(_ body: [String: Any]) async -> CBounce.Auto? {
        do { return try await api.send("POST", "api/bounce/auto", json: body) }
        catch { report(error); return nil }
    }
    func bounceCredit(_ account: Int, _ on: Bool) async -> Bool {
        do { try await api.raw("POST", "api/bounce/accounts/\(account)/credit", json: ["on": on]); return true }
        catch { report(error); return false }
    }
    func bounceRemove(_ account: Int) async -> Bool {
        do { try await api.raw("POST", "api/bounce/accounts/\(account)/remove"); return true }
        catch { report(error); return false }
    }
    func bounceAdd(_ text: String) async -> Bool {
        do { try await api.raw("POST", "api/bounce/accounts", json: ["text": text], timeout: 90); return true }
        catch { report(error); return false }
    }

    // MARK: setup

    func accounts() async throws -> CAccounts { try await api.get("api/accounts") }
    func testAlerts() async {
        struct R: Decodable { let bark: Bool?; let discord: Bool? }
        do {
            let r: R = try await api.send("POST", "api/alerts/test", timeout: 30)
            toaster.show("Test sent. Discord \(r.discord == true ? "OK" : "failed").", tone: r.discord == true ? .ok : .warn)
        } catch { report(error) }
    }

    // MARK: media

    var cookies: [HTTPCookie] { HTTPCookieStorage.shared.cookies(for: api.base) ?? [] }
    func clipURL(_ id: Int) -> URL { api.url("media/clip/\(id)") }
    func player(_ id: Int) -> AVPlayer {
        let asset = AVURLAsset(url: clipURL(id), options: [AVURLAssetHTTPCookiesKey: cookies])
        return AVPlayer(playerItem: AVPlayerItem(asset: asset))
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
