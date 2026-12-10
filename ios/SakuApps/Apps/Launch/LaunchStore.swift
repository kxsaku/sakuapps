import SwiftUI
import UIKit
import WidgetKit

/// SakuLaunch: start and manage Claude Code sessions on docker-host.
/// Every start (dispatch or custom) needs a fresh Face ID signature from this phone's Secure Enclave key,
/// which the server swaps for its usual single-use 120 s ticket (see ~/sakulaunch/backend/device.py).
@MainActor
final class LaunchStore: ObservableObject {
    static let host = "sakulaunch.saku.local"
    static let origin = "https://\(LaunchStore.host):9575"
    let api = APIClient(base: URL(string: LaunchStore.origin + "/")!)
    let toaster = Toaster()

    enum Gate: Equatable {
        case checking, needsLink, open, unreachable(String)
        /// Signed out (Lock, or Face ID cancelled). Unlock with Face ID, or with the PIN if one is set.
        case locked(String?)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }
    enum Phase: Equatable { case idle, verifying, starting }

    @Published var gate: Gate = .checking
    @Published var status: LaunchStatus?
    @Published var sessions: [TmuxSession]?
    @Published var phase: Phase = .idle
    @Published var lastStarted: SpawnResult?
    @Published var pendingFingerprint: String?
    @Published var widget: WidgetState = .notLinked

    /// Home Screen widget link, for Settings.
    enum WidgetState: Equatable {
        case notLinked
        case linked                 // token in the shared App Group: the widget reads it by itself
        case needsPaste             // token fetched, but this install has no shared App Group: paste it in Edit Widget
    }
    private static let widgetTokenKey = "launch.widget.token"

    static let keyName = "launch.device"
    private static let keyIdKey = "launch.keyid"
    var keyId: String? { Demo.isOn ? "demo" : Keychain.get(Self.keyIdKey) }
    /// This phone has an approved Face ID key. Without one (PIN unlock) sessions can be seen and killed,
    /// but nothing can be started: the server only mints a dispatch ticket for a signed challenge.
    var linked: Bool { keyId != nil && (Demo.isOn || DeviceKey.existing(Self.keyName) != nil) }

    init() {
        api.reauth = { [weak self] in try await self?.unlock() }
        // Last session list, ready for the moment the gate opens (the gate itself always waits for the server:
        // a signed-out SakuLaunch still asks for Face ID before anything is shown).
        if let list: SessionList = api.peek("api/sessions") { sessions = list.sessions }
        if let s: LaunchStatus = api.peek("api/status") { status = s }
    }

    /// The screen opened (first time, or back from another app). Already open: check the server session is
    /// still unlocked without any prompt, then refresh the list quietly. Signed out meanwhile: the usual start
    /// (Face ID), exactly as before.
    func enter() async {
        guard gate == .open, startTask == nil else { await start(); return }
        guard let reply = try? await api.raw("GET", "api/status", retry: false),
              let s = try? api.decodeJSON(reply.0, as: LaunchStatus.self) else { return }   // offline: keep what's shown
        status = s
        api.remember("api/status", data: reply.0)
        if !s.unlocked { await start(); return }
        await pollSessions()
    }

    // MARK: sign-in

    /// In-flight start / unlock. The Face ID prompt makes the app inactive then active again while the gate is
    /// still .checking, and Settings loads three lists at once: each caller joins the one already running
    /// instead of asking for Face ID again.
    private var startTask: Task<Void, Never>?
    private var unlockTask: Task<Void, Error>?

    func start() async {
        if let running = startTask { await running.value; return }
        let t = Task { await self.runStart() }
        startTask = t
        await t.value
        startTask = nil
    }

    private func runStart() async {
        gate = .checking
        do {
            let s: LaunchStatus = try await api.getCached("api/status")
            status = s
            if Demo.isOn, Demo.screen == "launch.locked" { gate = .locked(nil); return }
            if !s.unlocked {
                guard linked else { gate = .needsLink; return }
                try await unlock()
            }
            gate = .open
            await loadSessions()
            await linkWidget()
        } catch is CancellationError {
            return
        } catch DeviceKey.Failure.cancelled {
            gate = .locked("Face ID was cancelled.")
        } catch let e as APIError {
            // Only 404 means the server doesn't know this phone's key. 403 = challenge expired or the signature
            // didn't verify: stay linked (keep the key) and let Face ID be tried again.
            if case .server(let code, let msg) = e {
                if code == 404 { gate = .needsLink; return }
                if code == 403 { gate = .locked(msg); return }
            }
            gate = .unreachable(e.localizedDescription)
        } catch {
            gate = .unreachable(error.localizedDescription)
        }
    }

    /// Session cookie from a Face ID signature (what the website's passkey unlock gives). Single-flight:
    /// concurrent callers (several 401s at once) share one Face ID prompt.
    private func unlock() async throws {
        if let running = unlockTask { try await running.value; return }
        let t = Task { try await self.performUnlock() }
        unlockTask = t
        do {
            try await t.value
            unlockTask = nil
        } catch {
            unlockTask = nil
            throw error
        }
    }

    private func performUnlock() async throws {
        let sig = try await sign(purpose: "unlock", reason: "Unlock SakuLaunch")
        try await api.raw("POST", "api/device/verify", json: sig, retry: false)
    }

    /// Fresh challenge -> Face ID signature -> request body for /api/device/verify.
    private func sign(purpose: String, reason: String) async throws -> [String: String] {
        guard let kid = keyId else { throw APIError.unauthorized }
        // retry: false: a 401 here must not re-enter unlock() (which is waiting on this very call)
        let reply = try await api.raw("POST", "api/device/challenge", json: ["key_id": kid], retry: false)
        let c = try api.decodeJSON(reply.0, as: Challenge.self)
        let msg = "sakulaunch:\(purpose):\(c.challenge)".data(using: .utf8)!
        let sig = Demo.isOn ? Data("demo".utf8) : try await DeviceKey.sign(Self.keyName, message: msg, reason: reason)
        return ["key_id": kid, "purpose": purpose, "signature": sig.base64URL]
    }

    /// Locked screen: Face ID again. Returns an error to show, or nil once open.
    func unlockWithFaceID() async -> String? {
        do {
            try await unlock()
            await enterApp()
            return nil
        } catch DeviceKey.Failure.cancelled {
            return "Face ID was cancelled."
        } catch APIError.server(404, _) {
            gate = .needsLink                          // the server no longer knows this phone's key
            return nil
        } catch APIError.server(403, let msg) {
            return msg                                 // expired challenge / bad signature: try Face ID again
        } catch {
            return error.localizedDescription
        }
    }

    /// The website's PIN unlock: opens the app (see and kill sessions) but can never start one.
    func unlockWithPin(_ pin: String) async -> String? {
        do {
            try await api.raw("POST", "api/auth/pin", json: ["pin": pin], retry: false)
            await enterApp()
            return nil
        } catch APIError.unauthorized {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return "Incorrect PIN."
        } catch {
            return error.localizedDescription
        }
    }

    private func enterApp() async {
        if let s: LaunchStatus = try? await api.get("api/status") { status = s }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(Motion.standard) { gate = .open }
        await loadSessions()
        await linkWidget()
    }

    /// The website's Lock button: ends this server session. Opening again needs Face ID (or the PIN).
    func lock() async {
        _ = try? await api.raw("POST", "api/auth/lock", retry: false)
        sessions = nil; lastStarted = nil
        withAnimation(Motion.standard) { gate = .locked(nil) }
    }

    // MARK: link (once per phone)

    /// Makes the Face ID key and registers it as pending. Returns the approval page URL.
    func beginLink() async -> URL? {
        do {
            let pub = try DeviceKey.create(Self.keyName)
            let r: LinkStart = try await api.send("POST", "api/device/link/start", json: [
                "public_key": pub.base64EncodedString(), "label": UIDevice.current.name])
            pendingFingerprint = r.fingerprint
            Keychain.set(nil, for: Self.keyIdKey)
            pendingKeyId = r.key_id
            return URL(string: r.url)
        } catch {
            report(error); return nil
        }
    }
    private var pendingKeyId: String?

    /// Called with the sakuapps://launch/... URL the approval page redirects to.
    func finishLink(_ callback: URL?) async {
        guard let callback, callback.host == "launch", callback.path == "/linked",
              let kid = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "key" })?.value, kid == pendingKeyId else {
            toaster.show("Linking was cancelled.", tone: .warn)
            return
        }
        Keychain.set(kid, for: Self.keyIdKey)
        pendingFingerprint = nil
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toaster.show("This iPhone is linked.", tone: .ok)
        await start()
    }

    // MARK: data

    func refresh() async {
        if let s: LaunchStatus = try? await api.get("api/status") { status = s }
        await loadSessions()
    }

    func loadSessions() async {
        do {
            let list = try await api.getCached("api/sessions", as: SessionList.self).sessions
            if list != sessions { withAnimation(Motion.standard) { sessions = list } }
            nudgeWidget()
        } catch { report(error) }
    }

    /// The website's 15 s refresh. Quiet: no error toasts, and never a Face ID prompt from a background poll.
    func pollSessions() async {
        guard gate == .open,
              let reply = try? await api.raw("GET", "api/sessions", retry: false),
              let decoded = try? api.decodeJSON(reply.0, as: SessionList.self) else { return }
        api.remember("api/sessions", data: reply.0)
        let list = decoded.sessions
        if list.map(\.id) != sessions?.map(\.id) {
            withAnimation(Motion.standard) { sessions = list }
        } else {
            sessions = list                            // same rows: just new uptimes, no row animation
        }
        nudgeWidget()
    }

    // MARK: actions

    /// The one-tap dispatch: Face ID, then the server's default (model, folder). Returns the started session;
    /// the caller opens its link, like the website does.
    @discardableResult
    func dispatch() async -> SpawnResult? {
        await spawn(path: "api/dispatch", extra: [:], reason: "Start a Claude session")
    }

    /// New session with options. A blank name or folder lets the server choose (auto name, default folder).
    func create(name: String, model: String, cwd: String) async -> SpawnResult? {
        var extra: [String: String] = ["model": model]
        let n = name.trimmingCharacters(in: .whitespaces), c = cwd.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { extra["name"] = n }
        if !c.isEmpty { extra["cwd"] = c }
        let r = await spawn(path: "api/sessions", extra: extra, reason: "Start a Claude session")
        if let r, r.url != nil { toaster.show("\(r.session ?? "Session") created", tone: .ok) }
        return r
    }

    private func spawn(path: String, extra: [String: String], reason: String) async -> SpawnResult? {
        guard phase == .idle else { return nil }
        guard linked else {
            toaster.show("Link this iPhone to start sessions. A PIN can only see and kill them.", tone: .warn, seconds: 6)
            return nil
        }
        lastStarted = nil
        phase = .verifying
        defer { phase = .idle }
        do {
            let t = try await dispatchTicket(reason: reason)
            phase = .starting
            var payload: [String: String] = extra
            payload["ticket"] = t.ticket
            let r = try await postSpawn(path, payload)
            withAnimation(Motion.standard) { lastStarted = r }
            UINotificationFeedbackGenerator().notificationOccurred(r.url == nil ? .warning : .success)
            if r.url == nil {
                // Started, but Claude never printed its link (usually a logged-out Claude Code). Say so and
                // re-read the status so the login warning shows now, not on the next open.
                toaster.show(r.warning ?? "\(r.session ?? "The session") started, but its link is not ready yet. Open it from Sessions.",
                             tone: .warn, seconds: 8)
                if let s: LaunchStatus = try? await api.get("api/status") { status = s }
            } else if let w = r.warning, !w.isEmpty {
                toaster.show(w, tone: .warn, seconds: 8)
            }
            await loadSessions()
            return r
        } catch DeviceKey.Failure.cancelled {
            return nil
        } catch {
            report(error)
            if let s: LaunchStatus = try? await api.get("api/status") { status = s }
            await loadSessions()
            return nil
        }
    }

    /// Face ID signature -> single-use dispatch ticket. A dispatch signature is bound to its challenge, so a
    /// signed-out 401 can't be retried with the same body: unlock, then sign a fresh challenge and send once more.
    private func dispatchTicket(reason: String) async throws -> Ticket {
        let body = try await sign(purpose: "dispatch", reason: reason)
        do {
            let reply = try await api.raw("POST", "api/device/verify", json: body, retry: false)
            return try api.decodeJSON(reply.0, as: Ticket.self)
        } catch APIError.unauthorized {
            try await unlock()
            let again = try await sign(purpose: "dispatch", reason: reason)
            let reply = try await api.raw("POST", "api/device/verify", json: again, retry: false)
            return try api.decodeJSON(reply.0, as: Ticket.self)
        }
    }

    /// POST a start. Like api.send, except a 500 whose body names a session (the server started it but Claude
    /// never printed its link) comes back as a result with no url, so it shows as the amber "open it from
    /// Sessions" warning rather than a red error. The ticket is single-use, so a 401 is not retried here.
    private func postSpawn(_ path: String, _ payload: [String: String]) async throws -> SpawnResult {
        var req = URLRequest(url: api.url(path))
        req.timeoutInterval = 90
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        for (k, v) in api.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await api.session.data(for: req)
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch let e as URLError {
            throw APIError.offline(APIClient.describe(e))
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError.offline("No reply") }
        if http.statusCode == 401 { throw APIError.unauthorized }
        if (200..<300).contains(http.statusCode) { return try api.decodeJSON(data, as: SpawnResult.self) }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let msg = obj?["error"] as? String
        if http.statusCode == 500, let name = obj?["session"] as? String, !name.isEmpty {
            let why = (msg ?? "").isEmpty ? "" : " (\(msg ?? ""))"
            let warning = "\(name) started, but its link is not ready\(why). Open it from Sessions."
            return SpawnResult(ok: false, session: name, url: nil, warning: warning)
        }
        throw APIError.server(status: http.statusCode, message: msg ?? "Error \(http.statusCode)")
    }

    func url(for s: TmuxSession) async -> URL? {
        do {
            let r: SessionURL = try await api.get(
                "api/sessions/\(s.socket.pathSafe)/\(s.name.pathSafe)/url")
            if let u = r.url, let url = URL(string: u) { return url }
            toaster.show("That session has no remote-control link. It may still be starting.", tone: .warn)
        } catch { report(error) }
        return nil
    }

    func kill(_ s: TmuxSession) async {
        do {
            try await api.raw("DELETE", "api/sessions/\(s.socket.pathSafe)/\(s.name.pathSafe)")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("Killed \(s.name)", tone: .ok)
            if lastStarted?.session == s.name { lastStarted = nil }
        } catch { report(error) }
        await loadSessions()
    }

    /// The model one-tap Dispatch uses (kept on the server).
    func setDefaultModel(_ id: String) async -> Bool {
        do {
            try await api.raw("POST", "api/settings/model", json: ["model": id])
            if let s: LaunchStatus = try? await api.get("api/status") { status = s }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("Dispatch now starts \(status?.label(id) ?? id)", tone: .ok)
            return true
        } catch { report(error); return false }
    }

    /// The read-only ntfy login for phone notifications (server keeps it; only sent after the device unlock).
    func notifySetup() async -> NotifySetup? {
        do { return try await api.get("api/notify/setup", as: NotifySetup.self) } catch { report(error); return nil }
    }

    func devices() async -> [DeviceRow] {
        (try? await api.get("api/device/keys", as: DeviceList.self).devices) ?? []
    }

    /// Remove another linked iPhone (it can no longer unlock or start sessions).
    func removeDevice(_ d: DeviceRow) async -> Bool {
        do {
            try await api.raw("DELETE", "api/device/keys/\(d.id)")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("\(d.label ?? "iPhone") removed", tone: .ok)
            return true
        } catch { report(error); return false }
    }

    // MARK: PIN and passkeys (the website's Settings)

    /// Returns an error to show, or nil when saved.
    func setPin(_ pin: String) async -> String? {
        guard pin.count >= 4 else { return "PIN must be at least 4 characters" }
        do {
            try await api.raw("POST", "api/settings/pin", json: ["pin": pin])
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("PIN saved", tone: .ok)
            if let s: LaunchStatus = try? await api.get("api/status") { status = s }
            return nil
        } catch APIError.server(_, let m) {
            return m
        } catch {
            report(error); return nil
        }
    }

    func passkeys() async -> [Passkey]? {
        do { return try await api.get("api/auth/credentials", as: PasskeyList.self).passkeys } catch { report(error); return nil }
    }

    func removePasskey(_ p: Passkey) async -> Bool {
        do {
            try await api.raw("DELETE", "api/auth/credentials/\(p.id)")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("Passkey removed", tone: .ok)
            if let s: LaunchStatus = try? await api.get("api/status") { status = s }
            return true
        } catch { report(error); return false }
    }
    func audit() async -> [AuditRow] {
        (try? await api.get("api/audit", as: AuditList.self).audit) ?? []
    }

    /// Forget this phone: removes the server's record of its key and the key itself.
    func unlinkThisPhone() async {
        if let kid = keyId, let mine = await devices().first(where: { $0.key_id == kid }) {
            _ = try? await api.raw("DELETE", "api/device/keys/\(mine.id)")
        }
        _ = try? await api.raw("POST", "api/auth/lock", retry: false)
        Keychain.set(nil, for: Self.keyIdKey)
        DeviceKey.delete(Self.keyName)
        unlinkWidget()
        sessions = nil; lastStarted = nil
        api.forgetSnapshots()
        ScreenMemo.clear(prefix: "launch.")
        gate = .needsLink
    }

    // MARK: Home Screen widget

    /// After an unlock on a linked iPhone: makes sure the widget has the read-only widget token. Fetched once from
    /// the server (GET /api/widget/token, audited) and kept in the Keychain; written with the server origin to the
    /// shared App Group for the widget. Fetched again when the widget reported the token refused, or on `force`.
    func linkWidget(force: Bool = false) async {
        widgetChecked = true
        guard !widgetLinking else { return }                 // single-flight: start, enter and Settings can overlap
        widgetLinking = true
        defer { widgetLinking = false }
        guard gate == .open, linked else { refreshWidgetState(); return }   // a PIN unlock never links the widget
        if Demo.isOn {
            _ = try? await api.raw("GET", "api/widget/token", retry: false)
            widget = .linked
            return
        }
        var token = Keychain.get(Self.widgetTokenKey)
        if force || token == nil || WidgetLink.rejected {
            // retry: false: linking in the background must never raise a Face ID prompt of its own.
            guard let reply = try? await api.raw("GET", "api/widget/token", retry: false),
                  let t = try? api.decodeJSON(reply.0, as: WidgetToken.self), !t.token.isEmpty else {
                refreshWidgetState()
                if force { toaster.show("Could not link the widget. Try again after unlocking.", tone: .warn) }
                return
            }
            token = t.token
            Keychain.set(t.token, for: Self.widgetTokenKey)
        }
        guard let token else { refreshWidgetState(); return }
        let current = WidgetLink.readLink()
        if force || current?.token != token || current?.origin != Self.origin || WidgetLink.rejected {
            if WidgetLink.writeLink(.init(token: token, origin: Self.origin, linkedAt: Date())) {
                WidgetLink.clearRejected()
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.launchKind)
            }
        }
        refreshWidgetState()
        if force {
            UINotificationFeedbackGenerator().notificationOccurred(widget == .linked ? .success : .warning)
            toaster.show(widget == .linked ? "Widget linked" : "Token ready: paste it in Edit Widget",
                         tone: widget == .linked ? .ok : .warn)
        }
    }

    func refreshWidgetState() {
        if Demo.isOn { widget = .linked; return }
        if WidgetLink.readLink() != nil { widget = .linked }
        else if Keychain.get(Self.widgetTokenKey) != nil { widget = .needsPaste }
        else { widget = .notLinked }
    }

    /// For Edit Widget when there is no shared App Group. Local-only, and gone from the clipboard after 2 minutes.
    func copyWidgetToken() {
        guard let t = Demo.isOn ? "demo-widget-token" : Keychain.get(Self.widgetTokenKey) else { return }
        UIPasteboard.general.setItems([[UIPasteboard.typeAutomatic: t]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        toaster.show("Widget token copied (clears in 2 min)", tone: .ok)
    }

    private func unlinkWidget() {
        Keychain.set(nil, for: Self.widgetTokenKey)
        WidgetLink.clearLink()
        lastWidgetSignature = nil
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.launchKind)
        widget = .notLinked
    }

    /// Reloads the widget when what it shows changed (Claude sessions or login state). Reloads asked while the
    /// app is in the foreground do not use WidgetKit's refresh budget. The first list after the app opens always
    /// reloads, so the widget is fresh whenever the app has been used. Also links the widget once per run when
    /// the gate was opened without a Face ID start (a still-unlocked server session).
    private var lastWidgetSignature: String?
    private var widgetChecked = false
    private var widgetLinking = false
    private func nudgeWidget() {
        guard !Demo.isOn else { return }
        if !widgetChecked { widgetChecked = true; Task { await self.linkWidget() } }
        guard widget != .notLinked else { return }
        let names = (sessions ?? []).filter(\.is_claude).map(\.name).sorted().joined(separator: ",")
        let sig = names + "|" + (status?.claude_auth.state ?? "")
        guard sig != lastWidgetSignature else { return }
        lastWidgetSignature = sig
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.launchKind)
    }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        if let e = error as? APIError, e == .unauthorized {
            withAnimation(Motion.standard) { gate = .locked("Signed out. Unlock again.") }
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        toaster.show(error.localizedDescription, tone: .bad, seconds: 7)
    }
}

extension String {
    var pathSafe: String { addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) ?? self }
}

extension LaunchStore: WarmableStore {
    /// Silent only: reads the status with `retry: false` (a 401 must not reach `reauth`, which is Face ID).
    /// Opens the gate only when the server session is still unlocked; a signed-out SakuLaunch is left for the
    /// moment the user opens it, where Face ID is asked for as before.
    func warm() async {
        guard startTask == nil else { return }               // a real start (maybe showing Face ID) is running
        guard gate == .checking || gate == .open || gate.needsRetry else { return }
        guard let reply = try? await api.raw("GET", "api/status", retry: false),
              let s = try? api.decodeJSON(reply.0, as: LaunchStatus.self) else { return }
        status = s
        api.remember("api/status", data: reply.0)
        guard s.unlocked, startTask == nil else { return }
        if gate != .open { gate = .open }
        await pollSessions()
    }
}
