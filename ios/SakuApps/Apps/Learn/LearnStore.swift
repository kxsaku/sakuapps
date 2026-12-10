import SwiftUI

/// SakuLearn: Canvas courses, due dates, grades and inbox, read through the SakuLearn server
/// (~/sakulearn, Flask :5557 behind Caddy :5558).
///
/// A full 1:1 port of the SakuLearn web app: everything it can do (submit, post, reply, quizzes, AI writer,
/// automation, settings) is here too, through the same server endpoints. Feature areas extend this store in
/// their own files (LearnWork, LearnQuiz, LearnWriter, LearnMail, LearnKnowledge, LearnSettings2, LearnDash...).
@MainActor
final class LearnStore: ObservableObject {
    static let host = "sakulearn.saku.local"
    let api = APIClient(base: URL(string: "https://\(LearnStore.host):5558/")!)
    let toaster = Toaster()

    enum Gate: Equatable {
        case checking, enterPin, createPin, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }
    @Published var gate: Gate = .checking
    @Published var dashboard: LDashboard?
    @Published var dashboardError: String?
    @Published var forecast: LForecast?
    @Published var sync: LSyncStatus?
    @Published var unread: Int = 0
    /// The Canvas site the assignment links point at, learnt from the data (never hard-coded).
    @Published var canvasBase: URL?

    private static let pinKey = "learn.pin"
    private var lastDashboard: Date?
    private let starting = SingleFlight()
    /// Shown from the snapshot cache before the server answered (stale-while-revalidate).
    private(set) var showingSaved = false
    private var offlineToastShown = false

    // Where the user was (kept for the life of the process, restored when SakuLearn is opened again).
    var savedTab: LearnTab = .today
    var savedPaths: [LearnTab: [LearnRoute]] = [:]
    /// The "finish setting up" check ran once this process (and found setup complete or the server silent).
    var setupChecked = false

    /// Main-screen replies kept on disk so the next open draws instantly (never config/settings/secrets).
    static let dashboardPath = "api/dashboard"
    static let syncPath = "api/sync/status"
    static let forecastPath = "api/forecast?weeks=2"
    static let unreadPath = "api/inbox/unread"

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
        prefillFromSnapshots()
    }

    /// Draw the last kept dashboard at once; with a saved PIN on this phone, open straight to it while
    /// the server is asked (the PIN gate still appears if the server says the PIN is no longer valid).
    private func prefillFromSnapshots() {
        guard !Demo.isOn, let d: LDashboard = api.peek(Self.dashboardPath) else { return }
        dashboard = d
        learnBase(from: d)
        if let s: LSyncStatus = api.peek(Self.syncPath) { sync = s }
        if let f: LForecast = api.peek(Self.forecastPath) { forecast = f }
        if let u: LUnread = api.peek(Self.unreadPath) { unread = u.unread_count?.value ?? 0 }
        if Keychain.get(Self.pinKey) != nil {
            gate = .open
            showingSaved = true
        }
    }

    // MARK: sign-in

    /// Called each time SakuLearn's screen appears. Already open: refresh quietly (throttled), no loading state.
    func enter() async {
        if gate == .open && !showingSaved {
            await refreshQuiet(minAge: 15)
            return
        }
        await start()
    }

    func start() async {
        await starting.run { [weak self] in await self?.startNow() }
    }

    private func startNow() async {
        let wasOpen = gate == .open
        if !wasOpen { gate = .checking }
        do {
            struct S: Decodable { let unlocked: Bool; let pin_set: Bool }
            let s: S = try await api.get("api/auth/status")
            if s.unlocked { await opened(); return }
            if !s.pin_set { gate = .createPin; return }
            if Keychain.get(Self.pinKey) != nil, (try? await reauthenticate()) != nil { await opened(); return }
            gate = .enterPin
        } catch is CancellationError {
        } catch {
            if wasOpen && dashboard != nil {
                // Keep showing what we have; say so once.
                if !offlineToastShown {
                    offlineToastShown = true
                    toaster.show("Offline. Showing saved data.", tone: .neutral)
                }
            } else {
                gate = .unreachable(error.localizedDescription)
            }
        }
    }

    private func opened() async {
        if gate != .open { withAnimation(Motion.standard) { gate = .open } }
        showingSaved = false
        offlineToastShown = false
        await refresh(force: true)
    }

    /// Refresh in place if the data is older than `minAge` seconds.
    func refreshQuiet(minAge: TimeInterval) async {
        if let t = lastDashboard, Date().timeIntervalSince(t) < minAge { return }
        await refresh(force: true)
    }

    private func reauthenticate() async throws {
        guard let pin = Keychain.get(Self.pinKey) else { gate = .enterPin; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/auth/unlock", json: ["pin": pin], retry: false)
        } catch let e as APIError {
            // With retry: false the client reports a 401 (wrong PIN) as .unauthorized; 400 = no PIN set.
            switch e {
            case .unauthorized, .server(400, _), .server(401, _):
                Keychain.set(nil, for: Self.pinKey)
                gate = .enterPin
                throw APIError.unauthorized
            default:
                throw e
            }
        }
    }

    func submitPin(_ pin: String, creating: Bool) async -> String? {
        do {
            try await api.raw("POST", creating ? "api/auth/set-pin" : "api/auth/unlock", json: ["pin": pin], retry: false)
            Keychain.set(pin, for: Self.pinKey)
            await opened()
            return nil
        } catch APIError.unauthorized {
            return "Wrong PIN"                      // 401 arrives as .unauthorized because retry is off
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong PIN" : msg
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        _ = try? await api.raw("POST", "api/auth/lock", retry: false)
        Keychain.set(nil, for: Self.pinKey)
        dashboard = nil; forecast = nil; sync = nil
        api.forgetSnapshots()
        ScreenMemo.clear(prefix: "learn.")
        savedTab = .today; savedPaths = [:]
        showingSaved = false
        gate = .enterPin
    }

    func report(_ e: Error) {
        if e is CancellationError { return }
        toaster.show(LFmt.clean(e), tone: .bad, seconds: 6)
    }

    /// The server shares one worker with its Canvas sync; a GET can stall for ~15 s. One retry hides a blip.
    func fetch<T: Decodable>(_ path: String, timeout: TimeInterval = 35) async throws -> T {
        do { return try api.decodeJSON(try await api.raw("GET", path, timeout: timeout).0) }
        catch let e as APIError {
            switch e {
            case .offline, .server(500, _), .server(502, _), .server(504, _): break
            default: throw e
            }
            try await Task.sleep(nanoseconds: 900_000_000)
            return try api.decodeJSON(try await api.raw("GET", path, timeout: timeout).0)
        }
    }

    /// `fetch` that also keeps the reply on disk for an instant next open. Only for read-only main-screen data
    /// (lists, summaries); never config, settings, tokens or anything secret.
    func fetchKept<T: Decodable>(_ path: String, timeout: TimeInterval = 35) async throws -> T {
        func once() async throws -> T {
            let data = try await api.raw("GET", path, timeout: timeout).0
            let v: T = try api.decodeJSON(data)
            api.remember(path, data: data)
            return v
        }
        do { return try await once() }
        catch let e as APIError {
            switch e {
            case .offline, .server(500, _), .server(502, _), .server(504, _): break
            default: throw e
            }
            try await Task.sleep(nanoseconds: 900_000_000)
            return try await once()
        }
    }

    /// The last kept reply for a `fetchKept` path (nil in demo mode or when none).
    func kept<T: Decodable>(_ path: String, as type: T.Type = T.self) -> T? {
        Demo.isOn ? nil : api.peek(path)
    }

    // MARK: data

    /// Dashboard + sync state + workload + unread count. The server syncs Canvas every 2 minutes,
    /// so re-reading more often than every 20 s gains nothing.
    func refresh(force: Bool = false) async {
        if !force, let t = lastDashboard, Date().timeIntervalSince(t) < 20 { return }
        lastDashboard = Date()
        async let d: LDashboard? = await loadDashboard()
        async let s: LSyncStatus? = try? await fetchKept(Self.syncPath)
        async let f: LForecast? = try? await fetchKept(Self.forecastPath)
        async let u: LUnread? = try? await fetchKept(Self.unreadPath, timeout: 25)
        let (dash, st, fc, un) = await (d, s, f, u)
        withAnimation(Motion.standard) {
            if let dash { dashboard = dash; dashboardError = nil }
            if let st { sync = st }
            if let fc { forecast = fc }
            if let un { unread = un.unread_count?.value ?? 0 }
        }
    }

    private func loadDashboard() async -> LDashboard? {
        do {
            let d: LDashboard = try await fetchKept(Self.dashboardPath, timeout: 45)
            learnBase(from: d)
            return d
        } catch is CancellationError { return nil
        } catch {
            if dashboard == nil { dashboardError = LFmt.clean(error) }
            return nil
        }
    }

    private func learnBase(from d: LDashboard) {
        guard canvasBase == nil else { return }
        let all = d.grouped_upcoming.values.flatMap { $0 } + (d.missing ?? [])
        for a in all {
            if let s = a.html_url, let u = URL(string: s), let scheme = u.scheme, let host = u.host {
                canvasBase = URL(string: "\(scheme)://\(host)")
                return
            }
        }
    }

    /// A Canvas page for this course path, e.g. "courses/1/discussion_topics/2".
    func canvas(_ path: String) -> URL? {
        guard let b = canvasBase else { return nil }
        return URL(string: path, relativeTo: b)?.absoluteURL
    }

    var courses: [LCourse] { dashboard?.courses ?? [] }
    func course(_ id: Int?) -> LCourse? { courses.first { $0.id == id } }

    func assignment(_ id: Int) async throws -> LAssignment { try await fetchKept("api/assignments/\(id)", timeout: 30) }
    func courseAssignments(_ id: Int) async throws -> [LAssignment] { try await fetchKept("api/courses/\(id)/assignments") }
    func modules(_ id: Int) async throws -> [LModule] { try await fetchKept("api/courses/\(id)/modules") }
    func courseGrades(_ id: Int) async throws -> LCourseGrades { try await fetchKept("api/courses/\(id)/grades") }
    func discussions(_ id: Int) async throws -> [LDiscussion] { try await fetchKept("api/courses/\(id)/discussions") }
    func announcements(_ id: Int) async throws -> [LAnnouncement] { try await fetchKept("api/announcements?course_id=\(id)") }
    func grades() async throws -> LGPA { try await fetch("api/grades") }
    func productivity() async throws -> LProductivity { try await fetch("api/analytics/productivity") }
    func calendar(start: Date, end: Date) async throws -> LCalendar {
        try await fetchKept(Self.calendarPath(start: start, end: end), timeout: 45)
    }
    static func calendarPath(start: Date, end: Date) -> String {
        let f = ISO8601DateFormatter()
        return "api/calendar?start=\(f.string(from: start))&end=\(f.string(from: end))"
    }
    func search(_ q: String) async throws -> LSearch {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
        return try await fetch("api/search?q=\(enc)")
    }
    func syncHistory() async -> [LSyncLog] { (try? await fetch("api/sync/history")) ?? [] }

    // Inbox. Listing only reads; opening a conversation marks it read on Canvas (Canvas does that itself).
    func inbox(_ scope: String) async throws -> [LConversation] { try await fetch("api/inbox?scope=\(scope)", timeout: 60) }
    func conversation(_ id: Int) async throws -> LConversationDetail { try await fetch("api/inbox/\(id)", timeout: 40) }

    /// Canvas reads into SakuLearn's own database (no Canvas writes). Same as the web app's "Sync now".
    func syncNow() async {
        do {
            try await api.raw("POST", "api/sync/start", json: ["type": "quick"])
            toaster.show("Syncing with Canvas", tone: .ok)
            for _ in 0..<20 {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                if let s: LSyncStatus = try? await fetch("api/sync/status") {
                    sync = s
                    if s.progress?.status != "running" && s.progress?.status != "syncing" { break }
                }
            }
            await refresh(force: true)
        } catch { report(error) }
    }

    // MARK: derived

    /// The dashboard buckets in the web app's order, empty ones dropped.
    struct Bucket: Identifiable { let id: String; let title: String; let tone: Tone; let items: [LAssignment] }

    var buckets: [Bucket] {
        guard let d = dashboard else { return [] }
        let order: [(String, String, Tone)] = [
            ("overdue", "Overdue", .bad), ("in_progress", "Still open", .warn), ("today", "Due today", .warn),
            ("tomorrow", "Tomorrow", .info), ("this_week", "This week", .neutral), ("next_week", "Next week", .neutral),
            ("later", "Later", .neutral), ("no_date", "No due date", .neutral), ("awaiting_grade", "Waiting for a grade", .info),
        ]
        var out: [Bucket] = []
        for (k, t, tone) in order {
            let items = d.grouped_upcoming[k] ?? []
            if !items.isEmpty { out.append(Bucket(id: k, title: t, tone: tone, items: items)) }
        }
        return out
    }

    var missingItems: [LAssignment] { dashboard?.missing ?? [] }
    /// The server can list the same assignment twice; keep the first of each id.
    var lockedItems: [LAssignment] {
        var seen = Set<Int>()
        return (dashboard?.grouped_upcoming["locked"] ?? []).filter { seen.insert($0.id).inserted }
    }
    func count(_ key: String) -> Int { dashboard?.grouped_upcoming[key]?.count ?? 0 }
    var tokenExpired: Bool { sync?.token_status == "expired" }
}

extension LearnStore: WarmableStore {
    /// Silent: uses only the cookie session or the PIN saved in the Keychain. Never shows the PIN screen
    /// (if neither works the gate just ends up at .enterPin, which is what opening the app would show anyway).
    func warm() async {
        if gate == .open && !showingSaved {
            await refreshQuiet(minAge: 60)
        } else {
            await start()
        }
        guard gate == .open else { return }
        // Main data of the other tabs, kept for an instant first draw. One at a time: the server shares a
        // single worker with its Canvas sync, so a burst of parallel reads would only queue up there.
        _ = try? await ldashGrades()
        _ = try? await mailList("inbox")
        let w = LDashCalendarScreen.window(for: LDashCalendarScreen.currentMonth)
        _ = try? await calendar(start: w.0, end: w.1)
        _ = try? await ldashAnalytics()
        _ = try? await mailDrafts()
    }
}
