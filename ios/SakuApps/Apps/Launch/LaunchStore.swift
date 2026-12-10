import SwiftUI
import UIKit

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

    static let keyName = "launch.device"
    private static let keyIdKey = "launch.keyid"
    var keyId: String? { Demo.isOn ? "demo" : Keychain.get(Self.keyIdKey) }
    /// This phone has an approved Face ID key. Without one (PIN unlock) sessions can be seen and killed,
    /// but nothing can be started: the server only mints a dispatch ticket for a signed challenge.
    var linked: Bool { keyId != nil && (Demo.isOn || DeviceKey.existing(Self.keyName) != nil) }

    init() {
        api.reauth = { [weak self] in try await self?.unlock() }
    }

    // MARK: sign-in

    func start() async {
        gate = .checking
        do {
            let s: LaunchStatus = try await api.get("api/status")
            status = s
            if Demo.isOn, Demo.screen == "launch.locked" { gate = .locked(nil); return }
            if !s.unlocked {
                guard linked else { gate = .needsLink; return }
                try await unlock()
            }
            gate = .open
            await loadSessions()
        } catch is CancellationError {
            return
        } catch DeviceKey.Failure.cancelled {
            gate = .locked("Face ID was cancelled.")
        } catch let e as APIError {
            if case .server(let code, _) = e, code == 403 || code == 404 { gate = .needsLink; return }
            gate = .unreachable(e.localizedDescription)
        } catch {
            gate = .unreachable(error.localizedDescription)
        }
    }

    /// Session cookie from a Face ID signature (what the website's passkey unlock gives).
    private func unlock() async throws {
        let sig = try await sign(purpose: "unlock", reason: "Unlock SakuLaunch")
        try await api.raw("POST", "api/device/verify", json: sig, retry: false)
    }

    /// Fresh challenge -> Face ID signature -> request body for /api/device/verify.
    private func sign(purpose: String, reason: String) async throws -> [String: String] {
        guard let kid = keyId else { throw APIError.unauthorized }
        let c: Challenge = try await api.send("POST", "api/device/challenge", json: ["key_id": kid])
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
        } catch APIError.server(let code, _) where code == 403 || code == 404 {
            gate = .needsLink                          // the server no longer knows this phone's key
            return nil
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
            let list = try await api.get("api/sessions", as: SessionList.self).sessions
            withAnimation(Motion.standard) { sessions = list }
        } catch { report(error) }
    }

    /// The website's 15 s refresh. Quiet: no error toasts, and never a Face ID prompt from a background poll.
    func pollSessions() async {
        guard gate == .open,
              let reply = try? await api.raw("GET", "api/sessions", retry: false),
              let decoded = try? api.decodeJSON(reply.0, as: SessionList.self) else { return }
        let list = decoded.sessions
        if list.map(\.id) != sessions?.map(\.id) {
            withAnimation(Motion.standard) { sessions = list }
        } else {
            sessions = list                            // same rows: just new uptimes, no row animation
        }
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
            let body = try await sign(purpose: "dispatch", reason: reason)
            let t: Ticket = try await api.send("POST", "api/device/verify", json: body)
            phase = .starting
            var payload: [String: String] = extra
            payload["ticket"] = t.ticket
            let r: SpawnResult = try await api.send("POST", path, json: payload, timeout: 90)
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
        sessions = nil; lastStarted = nil
        gate = .needsLink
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
