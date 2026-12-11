import AppIntents
import SwiftUI
import WidgetKit

// SakuSpoof home-screen and Lock Screen widget.
//
// Reads GET /api/status with the widget token (header X-SakuSpoof-Widget). While a location is simulated the
// timeline has one entry a minute up to the deadline (ring, bar and minute digits step; the countdown text ticks
// on its own), and an entry AT the deadline that already shows Real location. The medium size has a Real location
// button (POST /api/clear with the same token). The looks live in Shared/SpoofWidgetFace.swift.

struct SpoofWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLink.spoofKind, provider: SpoofProvider()) { entry in
            SpoofWidgetView(entry: entry)
        }
        .configurationDisplayName("SakuSpoof")
        .description("Whether your iPhone's location is simulated, where, and how long is left.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct SpoofWidgetView: View {
    let entry: SpoofWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let clear = AnyView(
            Button(intent: SpoofClearIntent()) { SpoofClearLabel() }
                .buttonStyle(.plain)
        )
        Group {
            if family == .systemSmall || family == .systemMedium {
                SpoofWidgetFace(entry: entry, family: family, clear: clear).padding(16)
            } else {
                SpoofWidgetFace(entry: entry, family: family)
            }
        }
        .widgetURL(URL(string: "sakuapps://spoof"))
        .containerBackground(for: .widget) {
            switch family {
            case .systemSmall, .systemMedium: SpoofWidgetBackground(entry: entry)
            case .accessoryCircular: AccessoryWidgetBackground()
            default: Color.clear
            }
        }
    }
}

// MARK: - Timeline

struct SpoofProvider: TimelineProvider {
    func placeholder(in context: Context) -> SpoofWidgetEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (SpoofWidgetEntry) -> Void) {
        if context.isPreview { completion(.sample()); return }
        Task { completion(await SpoofFeed.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SpoofWidgetEntry>) -> Void) {
        Task { completion(Self.timeline(for: await SpoofFeed.load())) }
    }

    /// Simulated: an entry a minute (at most 120) to the deadline, then one at the deadline that reads Real location,
    /// and a fresh fetch soon after it (or in 15 minutes, whichever is first). Real: check again in 30 minutes; the
    /// app reloads the widget whenever it sees a change, and the Real location button reloads it too.
    static func timeline(for entry: SpoofWidgetEntry) -> Timeline<SpoofWidgetEntry> {
        let now = entry.date
        let f = SpoofWidgetFacts(entry: entry)
        if entry.clearing {
            return Timeline(entries: [entry], policy: .after(now.addingTimeInterval(20)))
        }
        guard f.isActive, let deadline = f.deadline else {
            let wait: TimeInterval = entry.problem == nil ? 30 * 60 : 15 * 60
            return Timeline(entries: [entry], policy: .after(now.addingTimeInterval(wait)))
        }
        let span = deadline.timeIntervalSince(now)
        let step = max(60, span / 120)
        var entries: [SpoofWidgetEntry] = []
        var t = now
        while t < deadline {
            entries.append(entry.at(t))
            t = t.addingTimeInterval(step)
        }
        entries.append(entry.at(deadline))
        if f.travelling, let a = f.arrival, a < deadline {               // a trip turns into a stay on arrival
            entries.append(entry.at(a))
            entries.sort { $0.date < $1.date }
        }
        let next = min(deadline.addingTimeInterval(45), now.addingTimeInterval(15 * 60))
        return Timeline(entries: entries, policy: .after(next))
    }
}

enum SpoofFeed {
    private enum Failure: Error { case rejected, offline(String), server(Int) }
    private struct Cached: Codable { let status: SpoofStatus; let at: Date }
    private static let cacheKey = "spoof.widget.last"
    private static let maxCacheAge: TimeInterval = 6 * 3600

    static func load() async -> SpoofWidgetEntry {
        guard let link = WidgetLink.readSpoofLink(), !link.token.isEmpty else {
            return SpoofWidgetEntry(date: Date(), status: nil, fetchedAt: nil, problem: .notLinked)
        }
        let clearingSince = WidgetLink.spoofClearingSince
        do {
            let s = try await fetch(origin: link.origin, token: link.token)
            let now = Date()
            save(Cached(status: s, at: now))
            var clearing = false
            if clearingSince != nil {
                if s.running { clearing = true } else { WidgetLink.clearSpoofClearing() }
            }
            return SpoofWidgetEntry(date: now, status: s, fetchedAt: now, problem: nil, clearing: clearing)
        } catch Failure.rejected {
            WidgetLink.markSpoofRejected()
            UserDefaults.standard.removeObject(forKey: cacheKey)
            return SpoofWidgetEntry(date: Date(), status: nil, fetchedAt: nil, problem: .rejected)
        } catch {
            let problem: SpoofWidgetEntry.Problem
            switch error {
            case Failure.offline(let why): problem = .offline(why)
            case Failure.server(let code): problem = .server(code)
            default: problem = .offline("No reply")
            }
            let c = readCache()
            return SpoofWidgetEntry(date: Date(), status: c?.status, fetchedAt: c?.at, problem: problem,
                                    clearing: clearingSince != nil && c?.status.running == true)
        }
    }

    /// The Real location button. Returns when the server answered or after `timeout` (the server keeps going
    /// either way; the widget shows "Switching" until the status says it is off).
    static func clear(timeout: TimeInterval = 25) async -> (ok: Bool, result: String) {
        guard let link = WidgetLink.readSpoofLink(), !link.token.isEmpty,
              let url = URL(string: link.origin + "/api/clear") else { return (false, "not linked") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("SakuApps-Widget/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        req.setValue(link.token, forHTTPHeaderField: "X-SakuSpoof-Widget")
        req.httpBody = Data("{}".utf8)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await session.data(for: req) }
        catch { return (false, "no reply (\((error as NSError).domain) \((error as NSError).code))") }
        guard let http = resp as? HTTPURLResponse else { return (false, "no reply") }
        var result = "HTTP \(http.statusCode)"
        if http.statusCode == 401 || http.statusCode == 403 { WidgetLink.markSpoofRejected() }
        let ok = (200..<300).contains(http.statusCode)
        if ok {
            // A 200 only says the server stopped; `cleared` says the phone confirmed. The status fetched next shows which.
            struct Reply: Decodable { let cleared: Bool? }
            let confirmed = (try? JSONDecoder().decode(Reply.self, from: data))?.cleared == true
            result += confirmed ? ", confirmed" : ", not confirmed"
            if confirmed, let s = try? await fetch(origin: link.origin, token: link.token) { WidgetLink.confirmSpoofEnd(s.ended) }
            WidgetLink.clearSpoofClearing()
        }
        return (ok, result)
    }

    private static func fetch(origin: String, token: String) async throws -> SpoofStatus {
        guard let url = URL(string: origin + "/api/status") else { throw Failure.offline("Bad server address") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps-Widget/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        req.setValue(token, forHTTPHeaderField: "X-SakuSpoof-Widget")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: throw Failure.offline("Timed out")
            case .notConnectedToInternet, .networkConnectionLost: throw Failure.offline("No connection")
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .secureConnectionFailed:
                throw Failure.offline("Certificate not trusted")
            default: throw Failure.offline("Can't reach the server")
            }
        }
        guard let http = resp as? HTTPURLResponse else { throw Failure.offline("No reply") }
        if http.statusCode == 401 || http.statusCode == 403 { throw Failure.rejected }
        guard (200..<300).contains(http.statusCode),
              let s = try? JSONDecoder().decode(SpoofStatus.self, from: data) else { throw Failure.server(http.statusCode) }
        return s
    }

    private static func save(_ c: Cached) {
        if let d = try? JSONEncoder().encode(c) { UserDefaults.standard.set(d, forKey: cacheKey) }
    }
    private static func readCache() -> Cached? {
        guard let d = UserDefaults.standard.data(forKey: cacheKey),
              let c = try? JSONDecoder().decode(Cached.self, from: d),
              Date().timeIntervalSince(c.at) < maxCacheAge else { return nil }
        return c
    }
}

// MARK: - Real location button

/// Runs in the widget extension: marks "switching" at once (so the widget redraws calm, not stuck), then asks the
/// server to end the simulated location. WidgetKit reloads the timeline when this returns.
struct SpoofClearIntent: AppIntent {
    static var title: LocalizedStringResource = "Real location"
    static var description = IntentDescription("End the simulated location on your iPhone.")
    static var isDiscoverable: Bool = false

    init() {}

    func perform() async throws -> some IntentResult {
        WidgetLink.markSpoofClearing()
        let t0 = Date()
        WidgetLink.addSpoofEvent(["at": t0.timeIntervalSince1970, "what": "real_location_tap"])
        let r = await SpoofFeed.clear()
        WidgetLink.addSpoofEvent(["at": Date().timeIntervalSince1970, "what": "real_location_result", "ok": r.ok,
                                  "result": r.result, "ms": Int(Date().timeIntervalSince(t0) * 1000)])
        return .result()
    }
}
