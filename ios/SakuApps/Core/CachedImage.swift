import CryptoKit
import SwiftUI
import UIKit

/// One image pipeline for every app: decoded images in memory (NSCache), bytes on disk (URLCache for plain
/// URLs, a small Caches folder for images fetched through an app's own APIClient). Switching back to an app
/// draws its artwork from memory on the first frame: no re-download, no fade-in flicker.
final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memory = NSCache<NSString, UIImage>()
    let session: URLSession
    private let diskDir: URL
    private let lock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        memory.totalCostLimit = 120 * 1024 * 1024           // decoded bytes, roughly
        memory.countLimit = 600
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 24 * 1024 * 1024, diskCapacity: 250 * 1024 * 1024,
                                directory: nil)
        // Artwork URLs don't change content; use what's kept and only go to the network when nothing is.
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.timeoutIntervalForRequest = 30
        if Demo.isOn { cfg.protocolClasses = [DemoURLProtocol.self] }
        session = URLSession(configuration: cfg)
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskDir = caches.appendingPathComponent("Images-v1", isDirectory: true)
    }

    private static func cost(_ img: UIImage) -> Int {
        let px = img.size.width * img.scale * img.size.height * img.scale
        return Int(px * 4)
    }

    /// Already decoded and in memory (synchronous; safe to call from a view's init).
    func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }
    func cached(_ url: URL) -> UIImage? { cached(url.absoluteString) }

    func put(_ img: UIImage, for key: String) {
        memory.setObject(img, forKey: key as NSString, cost: Self.cost(img))
    }

    /// A plain image URL (artwork, thumbnails): memory, then URLCache, then the network.
    func image(_ url: URL) async -> UIImage? {
        let key = url.absoluteString
        if let hit = cached(key) { return hit }
        return await dedupe(key) { [session] in
            var req = URLRequest(url: url)
            req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
            guard let pair = try? await session.data(for: req) else { return nil }
            if let http = pair.1 as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            return Self.decode(pair.0)
        }
    }

    /// An image fetched some other way (through an app's APIClient, with its cookies). `disk: false` keeps it in
    /// memory only (use for anything private, e.g. SakuTunnel files).
    func image(key: String, disk: Bool = true, load: @escaping () async -> Data?) async -> UIImage? {
        if let hit = cached(key) { return hit }
        let file = diskFile(key)
        return await dedupe(key) {
            if disk, Demo.isOn == false, let d = try? Data(contentsOf: file), let img = Self.decode(d) { return img }
            guard let d = await load(), let img = Self.decode(d) else { return nil }
            if disk, Demo.isOn == false {
                DispatchQueue.global(qos: .utility).async {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? d.write(to: file, options: .atomic)
                }
            }
            return img
        }
    }

    /// Forget an image (e.g. a cover was replaced).
    func remove(key: String) {
        memory.removeObject(forKey: key as NSString)
        try? FileManager.default.removeItem(at: diskFile(key))
    }

    private func diskFile(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent(digest)
    }

    /// One fetch per key at a time; the result lands in memory.
    private func dedupe(_ key: String, _ work: @escaping () async -> UIImage?) async -> UIImage? {
        lock.lock()
        if let t = inflight[key] { lock.unlock(); return await t.value }
        let t = Task.detached(priority: .userInitiated) { await work() }
        inflight[key] = t
        lock.unlock()
        let img = await t.value
        lock.lock(); inflight[key] = nil; lock.unlock()
        if let img { put(img, for: key) }
        return img
    }

    /// Decode off the main thread and force-decompress, so the first draw doesn't hitch.
    private static func decode(_ data: Data) -> UIImage? {
        guard let img = UIImage(data: data) else { return nil }
        return img.preparingForDisplay() ?? img
    }
}

/// Drop-in for `AsyncImage` that goes through `ImagePipeline`: a cached image is there on the very first frame
/// (phase starts as `.success`), so returning to a screen never flashes a placeholder.
struct CachedAsyncImage<Content: View>: View {
    private let url: URL?
    private let transaction: Transaction
    private let content: (AsyncImagePhase) -> Content
    @State private var phase: AsyncImagePhase
    @State private var loadedURL: URL?

    init(url: URL?, transaction: Transaction = Transaction(), @ViewBuilder content: @escaping (AsyncImagePhase) -> Content) {
        self.url = url
        self.transaction = transaction
        self.content = content
        if let url, let img = ImagePipeline.shared.cached(url) {
            _phase = State(initialValue: .success(Image(uiImage: img)))
            _loadedURL = State(initialValue: url)
        } else {
            _phase = State(initialValue: .empty)
            _loadedURL = State(initialValue: nil)
        }
    }

    var body: some View {
        content(phase)
            .task(id: url) { await load() }
    }

    private func load() async {
        guard let url else { phase = .empty; loadedURL = nil; return }
        if loadedURL == url, case .success = phase { return }
        if let img = ImagePipeline.shared.cached(url) {
            phase = .success(Image(uiImage: img)); loadedURL = url; return
        }
        if loadedURL != url { phase = .empty }
        let img = await ImagePipeline.shared.image(url)
        guard !Task.isCancelled else { return }
        withTransaction(transaction) {
            if let img { phase = .success(Image(uiImage: img)) }
            else { phase = .failure(URLError(.cannotDecodeContentData)) }
        }
        loadedURL = url
    }
}

extension CachedAsyncImage {
    /// Same shape as `AsyncImage(url:content:placeholder:)`.
    init<I: View, P: View>(url: URL?, @ViewBuilder content: @escaping (Image) -> I,
                           @ViewBuilder placeholder: @escaping () -> P) where Content == _ConditionalContent<I, P> {
        self.init(url: url) { phase in
            if let img = phase.image { content(img) } else { placeholder() }
        }
    }
}
