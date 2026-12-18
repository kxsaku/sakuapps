import SwiftUI
import WidgetKit

// SakuWoL home-screen and Lock Screen widget. Read only: GET /api/hosts and GET /api/ups with the widget token
// (header X-SakuWoL-Widget), which can never power anything. The app reloads this widget only when a machine's
// state actually changes; otherwise the timeline asks again every 15 minutes (5 while something is changing).

struct WolWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLink.wolKind, provider: WolProvider()) { entry in
            WolWidgetView(entry: entry)
        }
        .configurationDisplayName("SakuWoL")
        .description("Which machines are on, and the UPS.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct WolWidgetView: View {
    let entry: WolWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        Group {
            if family == .systemSmall || family == .systemMedium {
                WolWidgetFace(entry: entry, family: family).padding(16)
            } else {
                WolWidgetFace(entry: entry, family: family)
            }
        }
        .widgetURL(URL(string: "sakuapps://wol"))
        .containerBackground(for: .widget) {
            switch family {
            case .systemSmall, .systemMedium: WolWidgetBackground(entry: entry)
            case .accessoryCircular: AccessoryWidgetBackground()
            default: Color.clear
            }
        }
    }
}

struct WolProvider: TimelineProvider {
    func placeholder(in context: Context) -> WolWidgetEntry { .sample() }

    func getSnapshot(in context: Context, completion: @escaping (WolWidgetEntry) -> Void) {
        if context.isPreview { completion(.sample()); return }
        Task { completion(await WolFeed.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WolWidgetEntry>) -> Void) {
        Task {
            let e = await WolFeed.load()
            let wait: TimeInterval = e.hosts.contains(where: \.isMoving) ? 5 * 60 : 15 * 60
            completion(Timeline(entries: [e], policy: .after(e.date.addingTimeInterval(wait))))
        }
    }
}

enum WolFeed {
    private enum Failure: Error { case rejected, offline(String), server(Int) }
    private struct Cached: Codable { let hosts: [WolHost]; let ups: WolUPS?; let at: Date }
    private static let cacheKey = "wol.widget.last"
    private static let maxCacheAge: TimeInterval = 12 * 3600

    static func load() async -> WolWidgetEntry {
        guard let link = WidgetLink.readWolLink(), !link.token.isEmpty else {
            return WolWidgetEntry(date: Date(), hosts: [], ups: nil, fetchedAt: nil, problem: .notLinked)
        }
        do {
            let hosts: WolHostsReply = try await get(origin: link.origin, path: "/api/hosts", token: link.token)
            let ups: WolUPSReply? = try? await get(origin: link.origin, path: "/api/ups", token: link.token)
            let main = ups?.ups.first { $0.onBattery } ?? ups?.ups.first
            let now = Date()
            if let d = try? JSONEncoder().encode(Cached(hosts: hosts.hosts, ups: main, at: now)) {
                UserDefaults.standard.set(d, forKey: cacheKey)
            }
            return WolWidgetEntry(date: now, hosts: hosts.hosts, ups: main, fetchedAt: now, problem: nil)
        } catch Failure.rejected {
            WidgetLink.markWolRejected()
            UserDefaults.standard.removeObject(forKey: cacheKey)
            return WolWidgetEntry(date: Date(), hosts: [], ups: nil, fetchedAt: nil, problem: .rejected)
        } catch {
            let problem: WolWidgetEntry.Problem
            switch error {
            case Failure.offline(let why): problem = .offline(why)
            case Failure.server(let code): problem = .server(code)
            default: problem = .offline("No reply")
            }
            let c = readCache()
            return WolWidgetEntry(date: Date(), hosts: c?.hosts ?? [], ups: c?.ups, fetchedAt: c?.at, problem: problem)
        }
    }

    private static func get<T: Decodable>(origin: String, path: String, token: String) async throws -> T {
        guard let url = URL(string: origin + path) else { throw Failure.offline("Bad server address") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps-Widget/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        req.setValue(token, forHTTPHeaderField: "X-SakuWoL-Widget")
        req.setValue(UUID().uuidString.lowercased(), forHTTPHeaderField: "X-Request-ID")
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
        guard (200..<300).contains(http.statusCode), let v = try? JSONDecoder().decode(T.self, from: data) else {
            throw Failure.server(http.statusCode)
        }
        return v
    }

    private static func readCache() -> Cached? {
        guard let d = UserDefaults.standard.data(forKey: cacheKey),
              let c = try? JSONDecoder().decode(Cached.self, from: d),
              Date().timeIntervalSince(c.at) < maxCacheAge else { return nil }
        return c
    }
}
