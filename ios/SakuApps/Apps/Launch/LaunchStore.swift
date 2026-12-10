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

    init() {
        api.reauth = { [weak self] in try await self?.unlock() }
    }

    // MARK: sign-in

    func start() async {
        gate = .checking
        do {
            let s: LaunchStatus = try await api.get("api/status")
            status = s
            if !s.unlocked {
                guard keyId != nil, Demo.isOn || DeviceKey.existing(Self.keyName) != nil else { gate = .needsLink; return }
                try await unlock()
            }
            gate = .open
            await loadSessions()
        } catch is CancellationError {
            return
        } catch DeviceKey.Failure.cancelled {
            gate = .unreachable("Face ID was cancelled. Try again to open SakuLaunch.")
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
        do { sessions = try await api.get("api/sessions", as: SessionList.self).sessions } catch { report(error) }
    }

    // MARK: actions

    /// The one-tap dispatch: Face ID, then the server's default (model, folder).
    func dispatch() async { await spawn(path: "api/dispatch", extra: [:], reason: "Start a Claude session") }

    func create(name: String, model: String, cwd: String) async -> Bool {
        var extra: [String: String] = ["model": model, "cwd": cwd]
        if !name.trimmingCharacters(in: .whitespaces).isEmpty { extra["name"] = name.trimmingCharacters(in: .whitespaces) }
        await spawn(path: "api/sessions", extra: extra, reason: "Start a Claude session")
        return lastStarted != nil
    }

    private func spawn(path: String, extra: [String: String], reason: String) async {
        guard phase == .idle else { return }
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
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            if let w = r.warning, !w.isEmpty { toaster.show(w, tone: .warn, seconds: 8) }
            await loadSessions()
        } catch DeviceKey.Failure.cancelled {
            return
        } catch {
            report(error)
        }
    }

    func url(for s: TmuxSession) async -> URL? {
        do {
            let r: SessionURL = try await api.get(
                "api/sessions/\(s.socket.pathSafe)/\(s.name.pathSafe)/url")
            if let u = r.url, let url = URL(string: u) { return url }
            toaster.show("No remote-control link in that session yet.", tone: .warn)
        } catch { report(error) }
        return nil
    }

    func kill(_ s: TmuxSession) async {
        do {
            try await api.raw("DELETE", "api/sessions/\(s.socket.pathSafe)/\(s.name.pathSafe)")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("Ended \(s.name)", tone: .ok)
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
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        toaster.show(error.localizedDescription, tone: .bad, seconds: 7)
    }
}

extension String {
    var pathSafe: String { addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-_."))) ?? self }
}
