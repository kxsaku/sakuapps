import AppIntents
import SwiftUI
import WidgetKit

// SakuLaunch home-screen and Lock Screen widget.
//
// Reads GET /api/widget/status with the read-only widget token: counts, session names and ages, the Claude login
// state, and when the last start happened. The token can never start, stop or open a session; tapping the widget
// opens SakuApps > SakuLaunch, where Face ID gates every start.

@main
struct SakuAppsWidgets: WidgetBundle {
    var body: some Widget {
        LaunchWidget()
        SpoofWidget()
        WolWidget()
    }
}

struct LaunchWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetLink.launchKind, intent: LaunchWidgetIntent.self,
                               provider: LaunchProvider()) { entry in
            LaunchWidgetView(entry: entry)
        }
        .configurationDisplayName("SakuLaunch")
        .description("Claude sessions on docker-host, the login state and the last start.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

// MARK: - Configuration (fallback link)

/// Edit Widget settings. Normally empty: the app links the widget through the shared App Group. Only when that
/// storage is missing (signing dropped it) is the token pasted here, from SakuLaunch > Settings > Home Screen widget.
struct LaunchWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "SakuLaunch"
    static var description = IntentDescription("Only needed if the widget says it is not linked. Copy the token in SakuApps > SakuLaunch > Settings > Home Screen widget.")

    @Parameter(title: "Widget token")
    var token: String?

    init() {}
}

// MARK: - Timeline

struct LaunchEntry: TimelineEntry {
    enum Problem: Equatable {
        case notLinked, rejected
        case offline(String)
        case server(Int)
    }
    let date: Date
    let status: WidgetStatus?
    let fetchedAt: Date?
    let problem: Problem?

    func at(_ d: Date) -> LaunchEntry { LaunchEntry(date: d, status: status, fetchedAt: fetchedAt, problem: problem) }

    static var sample: LaunchEntry {
        let now = Date()
        let ms = now.timeIntervalSince1970 * 1000
        let s = WidgetStatus(
            claude: 2, total: 3, managed: 2,
            newest: WidgetStatus.Session(name: "sl-1210-091502", created_at: ms - 25 * 60_000, attached: false),
            sessions: [WidgetStatus.Session(name: "sl-1210-091502", created_at: ms - 25 * 60_000, attached: false),
                       WidgetStatus.Session(name: "sl-1209-183011", created_at: ms - 17 * 3_600_000, attached: true)],
            last_dispatch: WidgetStatus.LastDispatch(at: ms - 25 * 60_000, ok: true),
            auth: WidgetStatus.Auth(state: "ok", ok: true, dispatchable: true, message: nil, days_left: 21))
        return LaunchEntry(date: now, status: s, fetchedAt: now, problem: nil)
    }
}

struct LaunchProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> LaunchEntry { .sample }

    func snapshot(for configuration: LaunchWidgetIntent, in context: Context) async -> LaunchEntry {
        if context.isPreview { return .sample }
        return await LaunchFeed.load(pasted: configuration.token)
    }

    /// One fetch, then entries every 5 minutes so ages and "Updated ... ago" stay true until the next fetch
    /// (15 minutes: inside WidgetKit's daily budget). The app also reloads the widget when sessions change.
    func timeline(for configuration: LaunchWidgetIntent, in context: Context) async -> Timeline<LaunchEntry> {
        let now = Date()
        let entry = await LaunchFeed.load(pasted: configuration.token)
        let next = now.addingTimeInterval(15 * 60)
        if entry.problem == .notLinked { return Timeline(entries: [entry], policy: .after(next)) }
        let entries = stride(from: 0, through: 15, by: 5).map { entry.at(now.addingTimeInterval(Double($0) * 60)) }
        return Timeline(entries: entries, policy: .after(next))
    }
}

enum LaunchFeed {
    private enum Failure: Error { case rejected, offline(String), server(Int) }
    private struct Cached: Codable { let status: WidgetStatus; let at: Date }
    private static let cacheKey = "launch.widget.last"
    /// Older data than this is not worth showing: the error state alone is clearer.
    private static let maxCacheAge: TimeInterval = 24 * 3600

    static func load(pasted: String?) async -> LaunchEntry {
        let link = WidgetLink.readLink()
        let origin = link?.origin ?? WidgetLink.defaultOrigin
        var tokens: [(String, Bool)] = []               // (token, from the app's shared link)
        if let t = link?.token, !t.isEmpty { tokens.append((t, true)) }
        if let p = pasted?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty,
           !tokens.contains(where: { $0.0 == p }) { tokens.append((p, false)) }
        guard !tokens.isEmpty else {
            return LaunchEntry(date: Date(), status: nil, fetchedAt: nil, problem: .notLinked)
        }

        var lastProblem: LaunchEntry.Problem = .rejected
        attempts: for (token, shared) in tokens {
            do {
                let s = try await fetch(origin: origin, token: token)
                let now = Date()
                save(Cached(status: s, at: now))
                return LaunchEntry(date: now, status: s, fetchedAt: now, problem: nil)
            } catch Failure.rejected {
                if shared { WidgetLink.markRejected() }      // the app fetches a fresh token next time it opens
                lastProblem = .rejected
                continue
            } catch Failure.offline(let why) {
                lastProblem = .offline(why); break attempts
            } catch Failure.server(let code) {
                lastProblem = .server(code); break attempts
            } catch {
                lastProblem = .offline("No reply"); break attempts
            }
        }
        if lastProblem == .rejected {
            UserDefaults.standard.removeObject(forKey: cacheKey)
            return LaunchEntry(date: Date(), status: nil, fetchedAt: nil, problem: .rejected)
        }
        let cached = readCache()
        return LaunchEntry(date: Date(), status: cached?.status, fetchedAt: cached?.at, problem: lastProblem)
    }

    private static func fetch(origin: String, token: String) async throws -> WidgetStatus {
        var c = URLComponents(string: origin + "/api/widget/status")
        c?.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = c?.url else { throw Failure.offline("Bad server address") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps-Widget/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch let e as URLError {
            switch e.code {
            case .timedOut: throw Failure.offline("Timed out")
            case .notConnectedToInternet, .networkConnectionLost: throw Failure.offline("No connection")
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost: throw Failure.offline("Can't reach docker-host")
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .secureConnectionFailed:
                throw Failure.offline("Certificate not trusted")
            default: throw Failure.offline("Can't reach docker-host")
            }
        }
        guard let http = resp as? HTTPURLResponse else { throw Failure.offline("No reply") }
        if http.statusCode == 401 || http.statusCode == 403 { throw Failure.rejected }
        guard (200..<300).contains(http.statusCode) else { throw Failure.server(http.statusCode) }
        guard let s = try? JSONDecoder().decode(WidgetStatus.self, from: data) else { throw Failure.server(http.statusCode) }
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

// MARK: - Look (copied from Core/Theme.swift and App/Catalog.swift: the extension cannot import the app)

enum WTheme {
    static let bg = Color(wHex: 0x0A0C11)
    static let surface1 = Color(wHex: 0x12151A)
    static let line = Color(wHex: 0x2B2E34)
    static let text = Color(wHex: 0xEFF0F3)
    static let text2 = Color(wHex: 0xAFB3BB)
    static let text3 = Color(wHex: 0x7C8089)
    static let ok = Color(wHex: 0x61CA8B)
    static let warn = Color(wHex: 0xEDB65C)
    static let bad = Color(wHex: 0xED6863)
    static let accent = Color(wHex: 0x6EE0BF)          // SakuLaunch mint
}

extension Color {
    init(wHex hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

/// Text and tone decisions, shared by every size.
struct LaunchFacts {
    enum Tone { case ok, warn, bad, quiet
        var color: Color {
            switch self {
            case .ok: return WTheme.ok
            case .warn: return WTheme.warn
            case .bad: return WTheme.bad
            case .quiet: return WTheme.text3
            }
        }
    }

    let entry: LaunchEntry
    var now: Date { entry.date }
    var status: WidgetStatus? { entry.status }
    var count: Int { status?.claude ?? 0 }
    var sessions: [WidgetStatus.Session] { status?.list ?? [] }

    var countLabel: String { count == 1 ? "session running" : "sessions running" }

    static func age(_ ms: Double?, now: Date) -> String {
        guard let ms else { return "" }
        let s = max(0, Int(now.timeIntervalSince1970 - ms / 1000))
        let d = s / 86_400, h = (s % 86_400) / 3600, m = (s % 3600) / 60
        if d > 0 { return h > 0 ? "\(d)d \(h)h" : "\(d)d" }
        if h > 0 { return m > 0 ? "\(h)h \(m)m" : "\(h)h" }
        return m > 0 ? "\(m)m" : "now"
    }

    /// Claude login line, or nil when all is well. Amber while Dispatch still works, red when it won't.
    var login: (text: String, tone: Tone)? {
        guard let a = status?.auth else { return nil }
        switch a.state {
        case "ok", "unreadable": return nil
        case "expiring":
            if let d = a.days_left { return ("Login expires in \(max(1, Int(d.rounded(.up))))d", .warn) }
            return ("Login expiring soon", .warn)
        default:
            return (a.dispatchable == true ? "Check Claude login" : "Claude logged out", a.dispatchable == true ? Tone.warn : Tone.bad)
        }
    }

    var lastDispatch: (text: String, tone: Tone)? {
        guard let l = status?.last_dispatch else { return nil }
        let ago = Self.age(l.at, now: now)
        let when = ago == "now" ? "just now" : "\(ago) ago"
        return l.ok ? ("Last start \(when)", .quiet) : ("Last start failed \(when)", .bad)
    }

    var updated: String {
        guard let f = entry.fetchedAt else { return "" }
        let m = Int(now.timeIntervalSince(f) / 60)
        let when = m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) h ago"
        return "Updated \(when)"
    }

    /// Shown with cached data when the latest fetch failed.
    var staleNote: String? {
        guard entry.problem != nil, status != nil else { return nil }
        let m = entry.fetchedAt.map { Int(now.timeIntervalSince($0) / 60) } ?? 0
        return m < 60 ? "Offline · \(max(m, 1)) min old" : "Offline · \(m / 60) h old"
    }

    /// Overall health, for the header dot.
    var health: Tone {
        if status == nil { return entry.problem == .notLinked ? .quiet : .bad }
        if let l = login { return l.tone }
        if entry.problem != nil { return .warn }
        return count > 0 ? .ok : .quiet
    }

    /// Title and detail when there is nothing to show.
    var problemText: (title: String, detail: String, tone: Tone) {
        switch entry.problem {
        case .notLinked?: return ("Not linked", "Open SakuApps > SakuLaunch to link the widget.", .quiet)
        case .rejected?: return ("Token refused", "Open SakuApps > SakuLaunch to link the widget again.", .warn)
        case .offline(let why)?: return ("Offline", "\(why). Tailscale off?", .bad)
        case .server(let code)?: return ("Server error", "SakuLaunch answered \(code).", .bad)
        case nil: return ("", "", .quiet)
        }
    }

    /// The footer under the numbers: the most important single thing.
    var footer: (text: String, tone: Tone) {
        if let l = login { return l }
        if let s = staleNote { return (s, .warn) }
        return (updated, .quiet)
    }
}

// MARK: - Views

struct LaunchWidgetView: View {
    let entry: LaunchEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content
            .widgetURL(URL(string: "sakuapps://launch"))
            .containerBackground(for: .widget) {
                switch family {
                case .systemSmall, .systemMedium: WTheme.bg
                default: Color.clear
                }
            }
    }

    @ViewBuilder private var content: some View {
        let f = LaunchFacts(entry: entry)
        switch family {
        case .systemMedium: MediumView(f: f)
        case .accessoryRectangular: RectangularView(f: f)
        case .accessoryCircular: CircularView(f: f)
        case .accessoryInline: InlineView(f: f)
        default: SmallView(f: f)
        }
    }
}

private struct Header: View {
    let f: LaunchFacts
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            Text("SAKULAUNCH")
                .font(.system(size: 11, weight: .semibold)).tracking(0.8)
                .foregroundStyle(WTheme.text3)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(.system(size: 11)).foregroundStyle(WTheme.text3).lineLimit(1)
            }
            Circle().fill(f.health.color).frame(width: 7, height: 7)
        }
    }
}

private struct BigCount: View {
    let f: LaunchFacts
    var size: CGFloat = 44
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(f.count)")
                .font(.system(size: size, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(f.count > 0 ? WTheme.accent : WTheme.text2)
                .widgetAccentable()
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(f.countLabel)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(WTheme.text2)
                .lineLimit(1)
        }
    }
}

private struct FooterLine: View {
    let text: String
    let tone: LaunchFacts.Tone
    var body: some View {
        HStack(spacing: 5) {
            if tone != .quiet { Circle().fill(tone.color).frame(width: 6, height: 6) }
            Text(text)
                .font(.system(size: 11, weight: tone == .quiet ? .regular : .semibold))
                .foregroundStyle(tone == .quiet ? WTheme.text3 : tone.color)
                .lineLimit(1).minimumScaleFactor(0.85)
        }
    }
}

private struct ProblemBlock: View {
    let f: LaunchFacts
    var body: some View {
        let p = f.problemText
        VStack(alignment: .leading, spacing: 4) {
            Text(p.title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(p.tone == .quiet ? WTheme.text : p.tone.color)
            Text(p.detail)
                .font(.system(size: 12))
                .foregroundStyle(WTheme.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct SmallView: View {
    let f: LaunchFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(f: f)
            Spacer(minLength: 4)
            if f.status == nil {
                ProblemBlock(f: f)
                Spacer(minLength: 0)
            } else {
                BigCount(f: f)
                Group {
                    if let s = f.sessions.first {
                        Text("\(s.label) · \(LaunchFacts.age(s.created_at, now: f.now))").privacySensitive()
                    } else {
                        Text("Tap to start one")
                    }
                }
                .font(.system(size: 12)).foregroundStyle(WTheme.text3).lineLimit(1)
                .padding(.top, 2)
                Spacer(minLength: 6)
                FooterLine(text: f.footer.text, tone: f.footer.tone)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct MediumView: View {
    let f: LaunchFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Header(f: f, trailing: f.status != nil && f.login == nil && f.staleNote == nil ? f.updated : nil)
            Spacer(minLength: 6)
            if f.status == nil {
                ProblemBlock(f: f)
                Spacer(minLength: 0)
            } else {
                HStack(alignment: .top, spacing: 14) {
                    BigCount(f: f)
                        .frame(width: 104, alignment: .leading)
                    Rectangle().fill(WTheme.line).frame(width: 1)
                    sessionList
                }
                Spacer(minLength: 6)
                HStack(spacing: 10) {
                    if let l = f.login { FooterLine(text: l.text, tone: l.tone) }
                    else if let s = f.staleNote { FooterLine(text: s, tone: .warn) }
                    Spacer(minLength: 0)
                    if let d = f.lastDispatch { FooterLine(text: d.text, tone: d.tone) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var sessionList: some View {
        let list = f.sessions
        VStack(alignment: .leading, spacing: 5) {
            if list.isEmpty {
                Text("Nothing running.")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(WTheme.text2)
                Text("Tap to open SakuLaunch and dispatch.")
                    .font(.system(size: 12)).foregroundStyle(WTheme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(list.prefix(3).enumerated()), id: \.offset) { _, s in
                    HStack(spacing: 6) {
                        Circle().fill(s.attached == true ? WTheme.ok : WTheme.text3).frame(width: 5, height: 5)
                        Text(s.label)
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(WTheme.text)
                            .lineLimit(1).truncationMode(.middle)
                            .privacySensitive()
                        Spacer(minLength: 4)
                        Text(LaunchFacts.age(s.created_at, now: f.now))
                            .font(.system(size: 12)).monospacedDigit().foregroundStyle(WTheme.text3)
                    }
                }
                let more = max(f.count, list.count) - min(list.count, 3)
                if more > 0 {
                    Text("+\(more) more").font(.system(size: 11)).foregroundStyle(WTheme.text3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// Lock Screen: the system tints these; hierarchy comes from weight and opacity only.

private struct RectangularView: View {
    let f: LaunchFacts
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("SakuLaunch").font(.system(size: 15, weight: .semibold)).widgetAccentable()
            if f.status == nil {
                Text(f.problemText.title).font(.system(size: 13, weight: .medium))
                Text(f.problemText.detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Group {
                    if let s = f.sessions.first {
                        Text("\(f.count) running · newest \(LaunchFacts.age(s.created_at, now: f.now))")
                    } else {
                        Text("No sessions running")
                    }
                }
                .font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(f.login?.text ?? f.staleNote ?? f.lastDispatch?.text ?? f.updated)
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CircularView: View {
    let f: LaunchFacts
    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: -1) {
                if f.status == nil {
                    Text("–").font(.system(size: 22, weight: .bold))
                    Text("SAKU").font(.system(size: 8, weight: .semibold))
                } else {
                    Text("\(f.count)").font(.system(size: 24, weight: .bold)).monospacedDigit().widgetAccentable()
                    Text(f.login == nil ? "CLAUDE" : "LOGIN").font(.system(size: 8, weight: .semibold))
                }
            }
        }
    }
}

private struct InlineView: View {
    let f: LaunchFacts
    var body: some View {
        if f.status == nil {
            Text("SakuLaunch \(f.problemText.title.lowercased())")
        } else if let l = f.login {
            Text("SakuLaunch \(f.count) · \(l.text)")
        } else {
            Text("SakuLaunch \(f.count) running")
        }
    }
}
