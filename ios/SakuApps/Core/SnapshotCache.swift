import CryptoKit
import Foundation

/// Each app's last successful main-screen replies, kept on disk (Caches/Snapshots/<host>/<sha256(path)>.json)
/// and in memory, so an app can draw what it showed last time the instant it opens, then refresh quietly
/// (stale-while-revalidate).
///
/// Rules:
/// - Only replies a store explicitly opts in (via `APIClient.getCached` / `remember`) are kept: main-screen
///   JSON lists and summaries. Never credentials, tokens, config or anything secret.
/// - JSON only (`{` or `[` first), at most `maxEntryBytes` per reply, `maxTotalBytes` in all (oldest dropped).
/// - The file's modification date is the snapshot's timestamp.
/// - Off in demo mode, so screenshots are exactly what the fixtures produce and nothing leaks between runs.
final class SnapshotCache: @unchecked Sendable {
    static let shared = SnapshotCache()

    struct Entry {
        let data: Data
        let at: Date
        var age: TimeInterval { Date().timeIntervalSince(at) }
    }

    static let maxEntryBytes = 3_000_000
    static let maxTotalBytes = 40_000_000

    var enabled: Bool { !Demo.isOn }

    private let lock = NSLock()
    private var memory: [String: Entry] = [:]
    private var missing: Set<String> = []                 // known not on disk (saves a stat per peek)
    private let io = DispatchQueue(label: "sakuapps.snapshots", qos: .utility)
    private let root: URL
    private var writesSincePrune = 0

    private init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        root = caches.appendingPathComponent("Snapshots-v1", isDirectory: true)
    }

    private static func key(_ app: String, _ path: String) -> String { app + "|" + path }

    private func file(_ app: String, _ path: String) -> URL {
        let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        let safeApp = app.replacingOccurrences(of: "/", with: "_")
        return root.appendingPathComponent(safeApp, isDirectory: true).appendingPathComponent(digest + ".json")
    }

    /// The last reply kept for `path`, from memory or disk. Synchronous: small files, read once, then in memory.
    func entry(app: String, path: String) -> Entry? {
        guard enabled else { return nil }
        let k = Self.key(app, path)
        lock.lock()
        if let e = memory[k] { lock.unlock(); return e }
        if missing.contains(k) { lock.unlock(); return nil }
        lock.unlock()
        let url = file(app, path)
        guard let data = try? Data(contentsOf: url) else {
            lock.lock(); missing.insert(k); lock.unlock()
            return nil
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let at = (attrs?[.modificationDate] as? Date) ?? Date.distantPast
        let e = Entry(data: data, at: at)
        lock.lock(); memory[k] = e; lock.unlock()
        return e
    }

    /// Keep a reply. Ignored when it isn't JSON or is too big.
    func store(app: String, path: String, data: Data) {
        guard enabled, !data.isEmpty, data.count <= Self.maxEntryBytes else { return }
        guard let first = data.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }),
              first == UInt8(ascii: "{") || first == UInt8(ascii: "[") else { return }
        let k = Self.key(app, path)
        let now = Date()
        lock.lock()
        memory[k] = Entry(data: data, at: now)
        missing.remove(k)
        writesSincePrune += 1
        let prune = writesSincePrune >= 40
        if prune { writesSincePrune = 0 }
        lock.unlock()
        let url = file(app, path)
        io.async { [weak self] in
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if prune { self?.pruneNow() }
        }
    }

    /// Forget one reply (e.g. the thing it described was deleted).
    func remove(app: String, path: String) {
        let k = Self.key(app, path)
        lock.lock(); memory[k] = nil; missing.insert(k); lock.unlock()
        let url = file(app, path)
        io.async { try? FileManager.default.removeItem(at: url) }
    }

    /// Forget everything kept for one app (call on sign-out).
    func clear(app: String) {
        let prefix = app + "|"
        lock.lock()
        for k in memory.keys where k.hasPrefix(prefix) { memory[k] = nil }
        missing = missing.filter { !$0.hasPrefix(prefix) }
        lock.unlock()
        let dir = root.appendingPathComponent(app.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
        io.async { try? FileManager.default.removeItem(at: dir) }
    }

    /// Drop the oldest files until the whole cache fits `maxTotalBytes`. Runs on the io queue.
    private func pruneNow() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: keys) else { return }
        var files: [(url: URL, size: Int, at: Date)] = []
        var total = 0
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let size = v.fileSize ?? 0
            files.append((url: url, size: size, at: v.contentModificationDate ?? .distantPast))
            total += size
        }
        guard total > Self.maxTotalBytes else { return }
        for f in files.sorted(by: { $0.at < $1.at }) {
            try? fm.removeItem(at: f.url)
            total -= f.size
            if total <= Self.maxTotalBytes * 3 / 4 { break }
        }
        // Memory copies of pruned files are harmless (they only live until the app quits).
    }
}

// MARK: - APIClient helpers

extension APIClient {
    /// Snapshots are kept per server host (one per Saku app).
    var snapshotApp: String { base.host ?? base.absoluteString }

    /// GET + decode like `get`, and keep the raw reply so the next open can draw it instantly.
    func getCached<T: Decodable>(_ path: String, as type: T.Type = T.self, timeout: TimeInterval? = nil) async throws -> T {
        let data = try await raw("GET", path, timeout: timeout).0
        let value: T = try decodeJSON(data)
        SnapshotCache.shared.store(app: snapshotApp, path: path, data: data)   // only after it decoded
        return value
    }

    /// Keep a reply fetched some other way (e.g. `raw` + a custom decoder).
    func remember(_ path: String, data: Data) {
        SnapshotCache.shared.store(app: snapshotApp, path: path, data: data)
    }

    /// The last kept reply for `path`, decoded with the default JSONDecoder; nil when none or it no longer decodes.
    func peek<T: Decodable>(_ path: String, as type: T.Type = T.self) -> T? {
        guard let e = SnapshotCache.shared.entry(app: snapshotApp, path: path) else { return nil }
        return try? JSONDecoder().decode(T.self, from: e.data)
    }

    /// The raw last kept reply for `path` (for stores with their own decoders).
    func peekData(_ path: String) -> Data? {
        SnapshotCache.shared.entry(app: snapshotApp, path: path)?.data
    }

    /// Seconds since `path` was last kept, or nil.
    func snapshotAge(_ path: String) -> TimeInterval? {
        SnapshotCache.shared.entry(app: snapshotApp, path: path)?.age
    }

    func forgetSnapshots() { SnapshotCache.shared.clear(app: snapshotApp) }
}

// MARK: - Single flight

/// Runs one async job at a time: a second caller while it runs waits for the same job instead of starting
/// another. The job runs in its own task, so a screen that goes away does not cancel a load whose result the
/// long-lived store still wants.
@MainActor
final class SingleFlight {
    private var task: Task<Void, Never>?
    private var generation = 0

    var isRunning: Bool { task != nil }

    func run(_ work: @escaping @MainActor () async -> Void) async {
        if let t = task { await t.value; return }
        generation += 1
        let mine = generation
        let t = Task { @MainActor in await work() }
        task = t
        await t.value
        if generation == mine { task = nil }
    }
}

// MARK: - In-memory screen memo

/// Last value a secondary screen loaded (course page, assignment, insights...), kept in memory for the life of
/// the process, so reopening the screen draws it at once and refreshes in place. Keys are free-form strings,
/// namespaced by app ("learn.course.42"). Values are whatever the screen decoded. Bypassed in demo mode.
/// Lock-guarded, so it can be read from a View's init on any actor.
enum ScreenMemo {
    private static var values: [String: Any] = [:]
    private static var order: [String] = []
    private static let limit = 160
    private static let lock = NSLock()

    static func get<T>(_ key: String, as type: T.Type = T.self) -> T? {
        guard !Demo.isOn else { return nil }
        lock.lock(); defer { lock.unlock() }
        return values[key] as? T
    }

    static func set(_ key: String, _ value: Any?) {
        guard !Demo.isOn else { return }
        lock.lock(); defer { lock.unlock() }
        guard let value else { values[key] = nil; order.removeAll { $0 == key }; return }
        if values[key] == nil { order.append(key) }
        values[key] = value
        if order.count > limit {
            let drop = Array(order.prefix(order.count - limit))
            for k in drop { values[k] = nil }
            order.removeFirst(drop.count)
        }
    }

    /// Forget everything one app kept (prefix "learn.") - call on sign-out.
    static func clear(prefix: String) {
        lock.lock(); defer { lock.unlock() }
        for k in values.keys where k.hasPrefix(prefix) { values[k] = nil }
        order.removeAll { $0.hasPrefix(prefix) }
    }
}
