import SwiftUI
import UIKit

/// SakuBooks: library (Kavita), reading with the position saved on the server, and finding/downloading
/// new books (Shelfmark). Server: ~/sakubooks (Flask :5559 behind Caddy :8085).
@MainActor
final class BooksStore: ObservableObject {
    static let host = "sakubooks.saku.local"
    let api = APIClient(base: URL(string: "https://\(BooksStore.host):8085/")!)
    let toaster = Toaster()
    lazy var images = BooksImages(api: api)

    enum Gate: Equatable {
        case checking, enterPin, createPin, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }
    @Published var gate: Gate = .checking
    @Published var library: [BSeries]?
    @Published var libraryError: String?
    @Published var progress: [Int: Double] = [:]          // seriesId -> 0...1
    @Published var tasks: [BTaskRow] = []
    @Published var tasksError: String?
    @Published var onPhone: [String: Int] = [:]           // cacheName -> bytes, for "downloaded" marks

    private static let pinKey = "books.pin"
    static let libraryPath = "api/library?page=1&pageSize=100"
    static let tasksPath = "api/download/status"
    private let flight = SingleFlight()
    private var lastRefresh: Date?

    // Where the person was, kept while SakuApps runs (the store outlives the screen).
    var savedTab: BooksTab = .library
    var savedLibPath: [Int] = []
    var findQuery = ""
    var findOutcome: SearchOutcome?

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
        refreshOnPhone()
        // Last time's library and downloads, drawn at once; refreshed quietly once open.
        if let lib: BLibrary = api.peek(Self.libraryPath) {
            library = lib.series
            if let rows: [String: BProgressBrief] = api.peek(progressPath(lib.series.map(\.id))) { applyProgress(rows) }
            else { applyProgress([:]) }
        }
        if let status: [String: [String: BTask]] = api.peek(Self.tasksPath) { tasks = Self.taskRows(status) }
        if library != nil, Keychain.get(Self.pinKey) != nil { gate = .open }
    }

    // MARK: sign-in

    /// The screen opened (first time, or back from another app). Open already: refresh quietly.
    func enter() async {
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshOpen()
        } else {
            await start()
        }
    }

    func start() async {
        await flight.run { [weak self] in await self?.startNow() }
    }

    private func startNow() async {
        let optimistic = gate == .open                // showing saved data: keep it up while checking
        if !optimistic { gate = .checking }
        do {
            struct S: Decodable { let unlocked: Bool; let pin_set: Bool }
            let s: S = try await api.get("api/auth/status")
            if s.unlocked { await opened(); return }
            if !s.pin_set { gate = .createPin; return }
            if Keychain.get(Self.pinKey) != nil, (try? await reauthenticate()) != nil { await opened(); return }
            gate = .enterPin
        } catch is CancellationError {
        } catch {
            if optimistic { toaster.show("Offline. Showing saved data.", tone: .warn); return }
            gate = .unreachable(error.localizedDescription)
        }
    }

    private func opened() async {
        if gate != .open { withAnimation(Motion.standard) { gate = .open } }
        await refreshOpen()
    }

    private func refreshOpen() async {
        lastRefresh = Date()
        await flushPending()
        await loadLibrary()
        await refreshTasks()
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

    func report(_ e: Error) {
        if e is CancellationError { return }
        toaster.show(e.localizedDescription, tone: .bad, seconds: 6)
    }

    /// Kavita's first answer after a quiet spell can stall (stale keep-alive); one quick retry hides that.
    /// `remember`: keep the reply so the next open draws it at once (main-screen data only).
    private func getRetrying<T: Decodable>(_ path: String, timeout: TimeInterval = 45, remember: Bool = false) async throws -> T {
        let data: Data
        do { data = try await api.raw("GET", path, timeout: timeout).0 }
        catch let e as APIError {
            switch e {
            case .offline, .server(500, _), .server(502, _): break
            default: throw e
            }
            try await Task.sleep(nanoseconds: 800_000_000)
            let again = try await api.raw("GET", path, timeout: timeout).0
            let v: T = try api.decodeJSON(again)
            if remember { api.remember(path, data: again) }
            return v
        }
        let v: T = try api.decodeJSON(data)
        if remember { api.remember(path, data: data) }
        return v
    }

    // MARK: library

    func loadLibrary() async {
        do {
            let lib: BLibrary = try await getRetrying(Self.libraryPath, remember: true)
            if lib.series != library { withAnimation(Motion.standard) { library = lib.series } }
            libraryError = nil
            await loadProgress()
        } catch is CancellationError {
        } catch {
            libraryError = error.localizedDescription
        }
    }

    func loadProgress() async {
        guard let ids = library?.map(\.id), !ids.isEmpty else { return }
        guard let rows: [String: BProgressBrief] = try? await api.getCached(progressPath(ids)) else { return }
        applyProgress(rows)
    }

    private func progressPath(_ ids: [Int]) -> String {
        "api/progress?seriesIds=" + ids.map(String.init).joined(separator: ",")
    }

    private func applyProgress(_ rows: [String: BProgressBrief]) {
        var p: [Int: Double] = [:]
        for s in library ?? [] where (s.pages ?? 0) > 0 && (s.pagesRead ?? 0) > 0 {
            p[s.id] = min(1, Double(s.pagesRead ?? 0) / Double(s.pages ?? 1))
        }
        for r in rows.values { p[r.seriesId] = r.finished ? 1 : r.progression }
        if p != progress { progress = p }
    }

    func detail(_ id: Int) async throws -> BDetail { try await getRetrying("api/library/\(id)", remember: true) }
    /// The book page as last seen (instant reopen); nil when never opened.
    func cachedDetail(_ id: Int) -> BDetail? { api.peek("api/library/\(id)") }
    func extra(_ id: Int) async -> BExtra? { try? await api.get("api/library/\(id)/extra") }

    // MARK: find + download (Shelfmark)

    enum SearchOutcome { case found([BFound]), nothing, stalled }

    /// One search at a time: Shelfmark has a single worker and a slow search can hold it for a while.
    func search(_ q: String) async throws -> SearchOutcome {
        let started = Date()
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?"))) ?? q
        let rows: [BFound] = try api.decodeJSON(try await api.raw("GET", "api/search?q=\(enc)", timeout: 45).0)
        if rows.isEmpty { return Date().timeIntervalSince(started) > 25 ? .stalled : .nothing }
        return .found(rows)
    }

    func releases(_ b: BFound) async throws -> [BRelease] {
        let p = b.provider.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? b.provider
        let i = b.provider_id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? b.provider_id
        return try api.decodeJSON(try await api.raw("GET", "api/search/releases?provider=\(p)&book_id=\(i)", timeout: 75).0)
    }

    /// Queues a real download from the shadow-library sources. Only called after the person confirms.
    func requestDownload(_ r: BRelease) async -> Bool {
        do {
            let body: [String: Any] = ["source": r.source ?? "direct_download", "source_id": r.source_id ?? "",
                                       "title": r.title ?? "", "format": r.format ?? "pdf"]
            let (data, _) = try await api.raw("POST", "api/download", json: body, retry: true, timeout: 40)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if let err = obj?["error"] as? String {
                toaster.show("Couldn't queue it: \(err.prefix(120))", tone: .bad, seconds: 7)
                return false
            }
            toaster.show("Queued. It appears in your library once it's downloaded.", tone: .ok)
            await refreshTasks()
            return true
        } catch {
            report(error); return false
        }
    }

    func refreshTasks() async {
        do {
            let status: [String: [String: BTask]] = try await api.getCached(Self.tasksPath)
            let rows = Self.taskRows(status)
            if rows != tasks { withAnimation(Motion.standard) { tasks = rows } }
            tasksError = nil
        } catch is CancellationError {
        } catch {
            tasksError = error.localizedDescription
        }
    }

    private static func taskRows(_ status: [String: [String: BTask]]) -> [BTaskRow] {
        var rows: [BTaskRow] = []
        for (bucket, items) in status { for t in items.values { rows.append(BTaskRow(task: t, bucket: bucket)) } }
        rows.sort { ($0.task.added_time ?? 0) > ($1.task.added_time ?? 0) }
        return rows
    }

    func cancel(_ t: BTask) async {
        struct R: Decodable { let success: Bool }
        do {
            let r: R = try await api.send("DELETE", "api/download/\(Self.pathSafe(t.id))/cancel")
            toaster.show(r.success ? "Cancelled" : "Couldn't cancel it", tone: r.success ? .ok : .bad)
            await refreshTasks()
        } catch { report(error) }
    }

    func retry(_ t: BTask) async {
        struct R: Decodable { let success: Bool }
        do {
            let r: R = try await api.send("POST", "api/download/\(Self.pathSafe(t.id))/retry")
            toaster.show(r.success ? "Trying again" : "Couldn't retry it", tone: r.success ? .ok : .bad)
            await refreshTasks()
        } catch { report(error) }
    }

    /// One path segment: anything but unreserved characters is percent-encoded (a '/', '?' or '#' in an id
    /// would otherwise change the route).
    static func pathSafe(_ s: String) -> String {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: ok) ?? s
    }

    /// Shelfmark cover URLs look like /api/covers/<id>?url=...; SakuBooks proxies them under /api/covers/shelfmark/.
    static func shelfmarkCoverPath(_ url: String?) -> String? {
        guard let url, url.hasPrefix("/api/covers/") else { return nil }
        let rest = String(url.dropFirst("/api/covers/".count))
        guard let enc = rest.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn:
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")) else { return nil }
        return "api/covers/shelfmark/" + enc
    }

    // MARK: book files kept on the phone

    static var shelf: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Books", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = d; var rv = URLResourceValues(); rv.isExcludedFromBackup = true; try? v.setResourceValues(rv)
        return d
    }

    func localCopy(_ b: BookFile) -> URL? {
        let u = Self.shelf.appendingPathComponent(b.cacheName)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func refreshOnPhone() {
        let fm = FileManager.default
        var out: [String: Int] = [:]
        for name in (try? fm.contentsOfDirectory(atPath: Self.shelf.path)) ?? [] {
            let size = (try? fm.attributesOfItem(atPath: Self.shelf.appendingPathComponent(name).path))?[.size] as? Int
            out[name] = size ?? 0
        }
        onPhone = out
    }

    func removeCopy(_ b: BookFile) {
        try? FileManager.default.removeItem(at: Self.shelf.appendingPathComponent(b.cacheName))
        try? FileManager.default.removeItem(at: EpubBook.unpackDir(for: b))
        refreshOnPhone()
    }

    func removeAllCopies() {
        try? FileManager.default.removeItem(at: Self.shelf)
        try? FileManager.default.removeItem(at: EpubBook.root)
        refreshOnPhone()
    }

    /// Fetches the book file once and keeps it, reporting progress 0...1. The server sends Kavita's errors as
    /// errors now, but the bytes are still checked: right size and a real PDF/EPUB signature.
    func fetch(_ b: BookFile, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        if let u = localCopy(b) { return u }
        let grab = TaskGrab()
        let watcher = Task { @MainActor in
            while !Task.isCancelled {
                if let t = grab.task {
                    let total = t.countOfBytesExpectedToReceive > 0 ? t.countOfBytesExpectedToReceive : Int64(max(b.bytes, 1))
                    progress(min(1, Double(t.countOfBytesReceived) / Double(total)))
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        defer { watcher.cancel() }
        var attempt = 0
        while true {
            attempt += 1
            var req = URLRequest(url: api.url("api/reader/volume/\(b.volumeId)/file"))
            req.timeoutInterval = 180
            req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
            let tmp: URL, resp: URLResponse
            do { (tmp, resp) = try await api.session.download(for: req, delegate: grab) }
            catch let e as URLError where e.code == .cancelled { throw CancellationError() }
            catch let e as URLError { throw APIError.offline(APIClient.describe(e)) }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 401, attempt == 1 { try await reauthenticate(); continue }
            guard code == 200 else {
                let msg = (try? JSONSerialization.jsonObject(with: Data(contentsOf: tmp)) as? [String: Any])?["error"] as? String
                throw APIError.server(status: code, message: msg ?? "The book file couldn't be loaded (error \(code)).")
            }
            let size = ((try? FileManager.default.attributesOfItem(atPath: tmp.path))?[.size] as? Int) ?? 0
            let head = (try? FileHandle(forReadingFrom: tmp).readData(ofLength: 4)) ?? Data()
            let isPDF = head.starts(with: Array("%PDF".utf8)), isZip = head.starts(with: [0x50, 0x4B, 0x03, 0x04])
            let okKind = (b.kind == .pdf && isPDF) || (b.kind == .epub && isZip) || b.kind == .other
            if !Demo.isOn, !okKind || (b.bytes > 0 && size != b.bytes) {
                throw APIError.server(status: 0, message: "The file that arrived isn't this book (\(BFmt.size(size))). Try again later.")
            }
            let dest = Self.shelf.appendingPathComponent(b.cacheName)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            progress(1)
            refreshOnPhone()
            return dest
        }
    }

    // MARK: reading position
    // The server keeps the exact spot; the phone keeps the latest one too, so reading works offline and a
    // save that failed is sent again later. Newest clientUpdatedAt wins.

    private static let localKey = "books.positions"
    private static let pendingKey = "books.pending"

    private func local() -> [String: BProgress] {
        guard let d = UserDefaults.standard.data(forKey: Self.localKey) else { return [:] }
        return (try? JSONDecoder().decode([String: BProgress].self, from: d)) ?? [:]
    }
    private func setLocal(_ p: BProgress?, chapter: Int) {
        var all = local(); all[String(chapter)] = p
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: Self.localKey)
    }
    private func pending() -> Set<Int> { Set((UserDefaults.standard.array(forKey: Self.pendingKey) as? [Int]) ?? []) }
    private func setPending(_ s: Set<Int>) { UserDefaults.standard.set(Array(s), forKey: Self.pendingKey) }

    /// Where to open the book: the newer of the server's position and this phone's.
    func position(_ b: BookFile) async -> BProgress? {
        let mine = local()[String(b.chapterId)]
        let server: BProgress? = try? await api.get("api/progress/\(b.chapterId)")
        guard let server else { return mine }
        if server.source == "kavita" {
            // Started in Kavita's own reader: page number only (PDF page, or EPUB section).
            return mine ?? server
        }
        guard let mine else { return server }
        let a = BFmt.date(mine.clientUpdatedAt) ?? .distantPast, c = BFmt.date(server.clientUpdatedAt) ?? .distantPast
        return a >= c ? mine : server
    }

    func save(_ b: BookFile, locator: String?, page: Int?, total: Int?, progression: Double, finished: Bool) async {
        var p = BProgress(chapterId: b.chapterId, seriesId: b.seriesId, volumeId: b.volumeId,
                          format: b.kind == .epub ? "epub" : "pdf", locator: locator, page: page, totalPages: total,
                          progression: max(0, min(1, progression)), finished: finished,
                          clientUpdatedAt: BFmt.iso.string(from: Date()), source: "phone")
        setLocal(p, chapter: b.chapterId)
        progress[b.seriesId] = finished ? 1 : p.progression
        p.source = nil
        await push(p, chapter: b.chapterId)
    }

    private func push(_ p: BProgress, chapter: Int) async {
        var body: [String: Any] = ["seriesId": p.seriesId ?? 0, "volumeId": p.volumeId ?? 0, "format": p.format ?? "pdf",
                                   "progression": p.progression ?? 0, "finished": p.finished ?? false,
                                   "clientUpdatedAt": p.clientUpdatedAt ?? BFmt.iso.string(from: Date()), "device": "iPhone"]
        if let l = p.locator { body["locator"] = l }
        if let pg = p.page { body["page"] = pg }
        if let t = p.totalPages { body["totalPages"] = t }
        do {
            try await api.raw("PUT", "api/progress/\(chapter)", json: body, timeout: 20)
            var s = pending(); s.remove(chapter); setPending(s)
        } catch APIError.server(409, _) {
            var s = pending(); s.remove(chapter); setPending(s)   // a newer spot from elsewhere wins
        } catch APIError.server(let status, _) where (400..<500).contains(status) && status != 401 {
            var s = pending(); s.remove(chapter); setPending(s)   // the server refused this save; resending can't fix it
        } catch {
            var s = pending(); s.insert(chapter); setPending(s)
        }
    }

    func flushPending() async {
        let all = local()
        for chapter in pending() {
            if var p = all[String(chapter)] { p.source = nil; await push(p, chapter: chapter) }
        }
    }

    func resetPosition(_ b: BookFile) async -> Bool {
        do {
            try await api.raw("DELETE", "api/progress/\(b.chapterId)", json: ["seriesId": b.seriesId, "volumeId": b.volumeId])
            setLocal(nil, chapter: b.chapterId)
            var s = pending(); s.remove(b.chapterId); setPending(s)
            progress[b.seriesId] = nil
            toaster.show("Back to the beginning", tone: .ok)
            return true
        } catch { report(error); return false }
    }
}

/// Captures the URLSessionTask behind an async download, so its byte counts can be shown.
final class TaskGrab: NSObject, URLSessionTaskDelegate {
    private let lock = NSLock()
    private var _task: URLSessionTask?
    var task: URLSessionTask? { lock.lock(); defer { lock.unlock() }; return _task }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.lock(); _task = task; lock.unlock()
    }
}

/// Covers through the signed-in session (they need the cookie), at most 4 at a time, kept in memory.
@MainActor
final class BooksImages {
    private let api: APIClient
    private let cache = NSCache<NSString, UIImage>()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(api: APIClient) { self.api = api; cache.countLimit = 200 }

    /// Covers also go through the shared image pipeline (kept on disk), so they're there on the first frame
    /// after switching apps or relaunching.
    static func key(_ path: String) -> String { "books:" + path }

    func cached(_ path: String) -> UIImage? {
        if let i = cache.object(forKey: path as NSString) { return i }
        if let i = ImagePipeline.shared.cached(Self.key(path)) { cache.setObject(i, forKey: path as NSString); return i }
        return nil
    }

    func load(_ path: String) async -> UIImage? {
        if let i = cached(path) { return i }
        if let t = inflight[path] { return await t.value }
        let t = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            let img = await ImagePipeline.shared.image(key: Self.key(path), disk: true) { [weak self] in
                await self?.fetch(path)
            }
            if let img { self.cache.setObject(img, forKey: path as NSString) }
            return img
        }
        inflight[path] = t
        let img = await t.value
        inflight[path] = nil
        return img
    }

    /// The bytes of one cover, at most 4 at a time, one retry.
    private func fetch(_ path: String) async -> Data? {
        await acquire()
        defer { release() }
        for attempt in 0..<2 {
            if let r = try? await api.raw("GET", path, retry: true, timeout: 40), UIImage(data: r.0) != nil { return r.0 }
            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_000_000_000)
        }
        return nil
    }

    private func acquire() async {
        if running < 4 { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }
}

extension BooksStore: WarmableStore {
    /// Silent: the session cookie or the PIN saved in the Keychain, never the PIN screen.
    func warm() async {
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshOpen()
        } else {
            await start()
        }
    }
}
