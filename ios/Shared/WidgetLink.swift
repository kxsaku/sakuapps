import Foundation

// Compiled into BOTH the SakuApps app and the SakuAppsWidget extension (see project.yml).
// Nothing here may use app-only code: the extension cannot see the app module.

/// The link between SakuLaunch (in the app) and the home-screen widget.
///
/// The app fetches the read-only widget token after a Face ID unlock and writes it, with the server origin,
/// to a file in the shared App Group container. The widget reads it from there.
///
/// Group id: the signer (Impactor, via atvloadly) rewrites both the bundle id and the app group to end in the
/// signing team id: `com.saku.sakuapps` -> `com.saku.sakuapps.<TEAM>`, `group.com.saku.sakuapps` ->
/// `group.com.saku.sakuapps.<TEAM>`. So the group is derived from the running bundle id, with the plain id kept
/// as the fallback for unsigned / Xcode builds. If no group container is available at all (`container == nil`),
/// the widget asks for the token in its own Edit Widget settings instead.
enum WidgetLink {
    /// WidgetKit kind of the SakuLaunch widget.
    static let launchKind = "SakuLaunchStatus"
    /// Same origin as LaunchStore.origin.
    static let defaultOrigin = "https://sakulaunch.saku.local:9575"
    static let baseGroup = "group.com.saku.sakuapps"
    static let widgetSuffix = ".widget"

    /// The containing app's bundle id, from the app or from the extension (`<app id>.widget`).
    static var appBundleID: String {
        let id = Bundle.main.bundleIdentifier ?? "com.saku.sakuapps"
        return id.hasSuffix(widgetSuffix) ? String(id.dropLast(widgetSuffix.count)) : id
    }

    static var candidateGroups: [String] {
        var out: [String] = []
        for g in ["group." + appBundleID, baseGroup] where !out.contains(g) { out.append(g) }
        return out
    }

    /// The shared container, or nil when this install has no usable App Group (signing dropped it).
    static var container: URL? {
        for g in candidateGroups {
            if let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) { return u }
        }
        return nil
    }

    static var groupAvailable: Bool { container != nil }

    struct Link: Codable, Equatable {
        var token: String
        var origin: String
        var linkedAt: Date
    }

    private static func file(_ name: String) -> URL? {
        container?.appendingPathComponent("Library/Application Support/SakuLaunchWidget", isDirectory: true)
            .appendingPathComponent(name)
    }

    private static func write(_ data: Data, to name: String) -> Bool {
        guard let url = file(name) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Readable while the phone is locked (after the first unlock since boot), so the widget can refresh.
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }

    // MARK: app -> widget

    static func readLink() -> Link? {
        guard let url = file("link.json"), let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Link.self, from: d)
    }

    /// Returns false when there is no shared container (the widget then needs the token pasted in Edit Widget).
    @discardableResult
    static func writeLink(_ link: Link) -> Bool {
        guard let d = try? JSONEncoder().encode(link) else { return false }
        return write(d, to: "link.json")
    }

    static func clearLink() {
        for n in ["link.json", "rejected"] {
            if let u = file(n) { try? FileManager.default.removeItem(at: u) }
        }
    }

    // MARK: widget -> app

    /// The widget got a 401 with the shared token (rotated on the server): the app fetches a new one next time.
    static func markRejected() { _ = write(Data("1".utf8), to: "rejected") }
    static var rejected: Bool { file("rejected").map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    static func clearRejected() { if let u = file("rejected") { try? FileManager.default.removeItem(at: u) } }
}

/// GET /api/widget/status (~/sakulaunch/backend/app.py). `sessions` and `last_dispatch` are newer fields: the
/// widget falls back to `newest` when a server without them answers.
struct WidgetStatus: Codable, Equatable {
    struct Session: Codable, Equatable {
        let name: String
        var title: String? = nil     // name set in the Claude app; nil from an older server
        var label: String { (title?.isEmpty == false) ? title! : name }
        let created_at: Double?      // ms since 1970
        let attached: Bool?
    }
    struct Auth: Codable, Equatable {
        let state: String            // ok | expiring | logged_out | no_oauth | missing | unreadable
        let ok: Bool?
        let dispatchable: Bool?
        let message: String?
        let days_left: Double?
    }
    struct LastDispatch: Codable, Equatable {
        let at: Double               // ms since 1970
        let ok: Bool
    }

    let claude: Int
    let total: Int?
    let managed: Int?
    let newest: Session?
    let sessions: [Session]?
    let last_dispatch: LastDispatch?
    let auth: Auth?

    /// Running Claude sessions, newest first.
    var list: [Session] { sessions ?? (newest.map { [$0] } ?? []) }
}

// MARK: - SakuSpoof widget link

/// The link between SakuSpoof (in the app) and its widget. Same App Group container as SakuLaunch, its own files
/// (`spoof-link.json`, `spoof-rejected`, `spoof-clearing`), so neither app's link can touch the other's.
extension WidgetLink {
    /// WidgetKit kind of the SakuSpoof widget.
    static let spoofKind = "SakuSpoofStatus"
    /// Same origin as SpoofStore.origin.
    static let spoofDefaultOrigin = "https://sakuspoof.saku.local:9581"

    static func readSpoofLink() -> Link? {
        guard let url = file("spoof-link.json"), let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Link.self, from: d)
    }

    @discardableResult
    static func writeSpoofLink(_ link: Link) -> Bool {
        guard let d = try? JSONEncoder().encode(link) else { return false }
        return write(d, to: "spoof-link.json")
    }

    static func clearSpoofLink() {
        for n in ["spoof-link.json", "spoof-rejected", "spoof-clearing"] {
            if let u = file(n) { try? FileManager.default.removeItem(at: u) }
        }
    }

    /// The widget got a 401 with the shared token: the app fetches a fresh one the next time SakuSpoof opens.
    static func markSpoofRejected() { _ = write(Data("1".utf8), to: "spoof-rejected") }
    static var spoofRejected: Bool { file("spoof-rejected").map { FileManager.default.fileExists(atPath: $0.path) } ?? false }
    static func clearSpoofRejected() { if let u = file("spoof-rejected") { try? FileManager.default.removeItem(at: u) } }

    /// The widget's Real location button was tapped and the server may still be talking to the phone. The widget
    /// shows "Switching to real location" until the status says it is off, or this is older than `spoofClearingMax`.
    static let spoofClearingMax: TimeInterval = 180
    static func markSpoofClearing() {
        _ = write(Data(String(Date().timeIntervalSince1970).utf8), to: "spoof-clearing")
    }
    static var spoofClearingSince: Date? {
        guard let u = file("spoof-clearing"), let d = try? Data(contentsOf: u),
              let s = String(data: d, encoding: .utf8), let t = Double(s) else { return nil }
        let at = Date(timeIntervalSince1970: t)
        return Date().timeIntervalSince(at) < spoofClearingMax ? at : nil
    }
    /// `ended` of the stopped location whose return to real the phone confirmed later (a retry after a failed clear).
    static var spoofConfirmedEnd: Double? {
        if let u = file("spoof-confirmed"), let d = try? Data(contentsOf: u), let s = String(data: d, encoding: .utf8) { return Double(s) }
        return UserDefaults.standard.object(forKey: "spoof.confirmed") as? Double
    }
    static func confirmSpoofEnd(_ ended: Double?) {
        guard let ended else { return }
        if !write(Data(String(ended).utf8), to: "spoof-confirmed") { UserDefaults.standard.set(ended, forKey: "spoof.confirmed") }
    }

    // The widget's side of the activity log: one JSON object per line, taken by the app the next time it opens.
    static func addSpoofEvent(_ e: [String: Any]) {
        guard let url = file("spoof-events.jsonl"), var d = try? JSONSerialization.data(withJSONObject: e) else { return }
        var all = (try? Data(contentsOf: url)) ?? Data()
        if all.count > 50_000 { all = Data() }
        d.append(10)
        _ = write(all + d, to: "spoof-events.jsonl")
    }

    static func takeSpoofEvents() -> [[String: Any]] {
        guard let url = file("spoof-events.jsonl"), let d = try? Data(contentsOf: url) else { return [] }
        try? FileManager.default.removeItem(at: url)
        return d.split(separator: 10).compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? [String: Any] }
    }

    static func clearSpoofClearing() { if let u = file("spoof-clearing") { try? FileManager.default.removeItem(at: u) } }
}
