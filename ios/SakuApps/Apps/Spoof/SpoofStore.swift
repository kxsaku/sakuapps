import SwiftUI
import UIKit
import WidgetKit

/// SakuSpoof: sets where the iPhone says it is (system-wide), from a map. Server: ~/sakuspoof/backend
/// (Flask behind Caddy :9581), which runs the phone link and sends ntfy alerts when a location ends on its own.
@MainActor
final class SpoofStore: ObservableObject {
    static let host = "sakuspoof.saku.local"
    static let origin = "https://\(SpoofStore.host):9581"
    let api = APIClient(base: URL(string: SpoofStore.origin + "/")!)
    let toaster = Toaster()

    enum Gate: Equatable {
        case checking, enterPin, createPin, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }

    /// A change in flight. Setting takes 20-40 s (the server waits for the phone's handshake).
    enum Action: Equatable {
        case idle
        case setting(label: String, since: Date)
        case clearing(since: Date)
        var busy: Bool { self != .idle }
    }

    @Published var gate: Gate = .checking
    @Published private(set) var status: SpoofStatus?
    /// When `status` was fetched, on this device's clock.
    @Published private(set) var statusAt: Date?
    /// False while showing a reply kept from an earlier run (before the first fresh one).
    @Published private(set) var statusFresh = false
    @Published private(set) var statusError: String?
    @Published private(set) var places = SpoofPlaces.empty
    @Published private(set) var action: Action = .idle
    /// The last start that failed, kept on the place card until the next try.
    @Published var setProblem: String?
    /// After a successful return to the real location: the "reopen apps" note, until dismissed.
    @Published var clearedNote: String?
    @Published var draft: SpoofDraft?
    @Published var minutes = SpoofDuration.standard

    private static let pinKey = "spoof.pin"
    private static let widgetTokenKey = "spoof.widget.token"
    static let statusPath = "api/status"
    static let placesPath = "api/places"
    private let flight = SingleFlight()
    private var lastRefresh: Date?
    private var widgetSignature: String?
    private var widgetLinking = false

    static let reopenNote = "Real location is back. Apps that are already open, like Maps, keep showing the old spot until you close and reopen them."

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
        // Last time's places at once; a kept status only if it is recent (the state matters more than speed).
        if let p: SpoofPlaces = api.peek(Self.placesPath) { places = p }
        if let age = api.snapshotAge(Self.statusPath), age < 600, let s: SpoofStatus = api.peek(Self.statusPath) {
            status = s
            statusAt = Date().addingTimeInterval(-age)
        }
        if status != nil || !places.favourites.isEmpty, Keychain.get(Self.pinKey) != nil { gate = .open }
        SpoofDemo.prepare(self)
    }

    // MARK: derived state

    var health: SpoofHealth { SpoofHealth(status?.health) }

    func local(_ ts: Double?) -> Date? {
        guard let s = status, let at = statusAt else { return nil }
        return s.local(ts, fetchedAt: at)
    }
    var started: Date? { local(status?.started) }
    var deadline: Date? { local(status?.deadline) }

    /// Simulated right now, as far as this phone knows (a passed deadline counts as over).
    var isActive: Bool {
        guard let s = status, s.running else { return false }
        if let d = deadline { return d > Date() }
        return true
    }

    var activeCoordinate: (lat: Double, lon: Double)? {
        guard isActive, let la = status?.lat, let lo = status?.lon else { return nil }
        return (la, lo)
    }

    // MARK: sign-in

    func enter() async {
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 4 { return }
            await refreshOpen()
        } else {
            await start()
        }
    }

    func start() async {
        await flight.run { [weak self] in await self?.startNow() }
    }

    private func startNow() async {
        let optimistic = gate == .open
        if !optimistic { gate = .checking }
        do {
            struct S: Decodable { let unlocked: Bool; let pin_set: Bool }
            let s: S = try await api.get("api/auth/status")
            if s.unlocked { await opened(); return }
            if !s.pin_set { gate = .createPin; return }
            if Keychain.get(Self.pinKey) != nil, (try? await reauthenticate()) != nil { await opened(); return }
            if gate != .enterPin { gate = .enterPin }
        } catch is CancellationError {
        } catch {
            if optimistic { statusError = error.localizedDescription; return }
            gate = .unreachable(error.localizedDescription)
        }
    }

    private func opened() async {
        if gate != .open { withAnimation(Motion.standard) { gate = .open } }
        await refreshOpen()
        await linkWidget()
    }

    private func refreshOpen() async {
        lastRefresh = Date()
        async let a: Void = refreshStatus()
        async let b: Void = loadPlaces()
        _ = await (a, b)
    }

    private func reauthenticate() async throws {
        guard let pin = Keychain.get(Self.pinKey) else { gate = .enterPin; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/auth/login", json: ["pin": pin], retry: false)
        } catch APIError.unauthorized {
            Keychain.set(nil, for: Self.pinKey)
            gate = .enterPin
            throw APIError.unauthorized
        } catch APIError.server(let status, _) where status == 400 {
            Keychain.set(nil, for: Self.pinKey)
            gate = .enterPin
            throw APIError.unauthorized
        }
    }

    func submitPin(_ pin: String, creating: Bool) async -> String? {
        do {
            try await api.raw("POST", creating ? "api/auth/set-pin" : "api/auth/login", json: ["pin": pin], retry: false)
            Keychain.set(pin, for: Self.pinKey)
            await opened()
            return nil
        } catch APIError.unauthorized {
            return "Wrong PIN"
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong PIN" : msg                 // 429: "Too many tries. Wait N s."
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: status

    func refreshStatus() async {
        do {
            let (data, _) = try await api.raw("GET", Self.statusPath, timeout: 25)
            let s: SpoofStatus = try api.decodeJSON(data)
            api.remember(Self.statusPath, data: data)
            apply(s, at: Date())
            if statusError != nil { statusError = nil }
        } catch is CancellationError {
        } catch {
            if case APIError.unauthorized = error { return }
            statusError = error.localizedDescription
        }
    }

    private func apply(_ s: SpoofStatus, at: Date) {
        let wasRunning = status?.running
        if wasRunning == true, !s.running, !s.unconfirmed, action != .idle || statusFresh {
            clearedNote = Self.reopenNote                 // ended by the limit, the widget or elsewhere
        } else if s.running { clearedNote = nil }
        if s != status {
            // Only the meaningful changes move things on screen; seconds counters update in place.
            if s.running != wasRunning || s.label != status?.label || s.health != status?.health || s.clear_ok != status?.clear_ok {
                withAnimation(Motion.standard) { status = s }
            } else {
                status = s
            }
        }
        statusAt = at
        if !statusFresh { statusFresh = true }
        nudgeWidget()
    }

    /// Polls every ~5 s while the screen is open and the app active. Cancelled by the caller's task.
    func poll() async {
        while !Task.isCancelled {
            if !action.busy { await refreshStatus() }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }

    // MARK: set / clear

    /// Start (or replace) the simulated location at the draft. Long: up to ~40 s while the phone answers.
    func simulate(_ d: SpoofDraft, minutes: Int) async {
        guard !action.busy else { return }
        setProblem = nil
        clearedNote = nil
        let label = d.label.trimmingCharacters(in: .whitespaces).isEmpty ? d.coordText : d.label
        withAnimation(Motion.standard) { action = .setting(label: label, since: Date()) }
        defer { withAnimation(Motion.standard) { action = .idle } }
        struct Reply: Decodable { let ok: Bool?; let error: String?; let now: SpoofStatus? }
        do {
            let body: [String: Any] = ["lat": d.lat, "lon": d.lon, "label": label, "subtitle": d.subtitle,
                                       "minutes": minutes, "mode": SpoofMode.stay.rawValue]
            let (data, http) = try await api.raw("POST", "api/set", json: body, timeout: 150)
            let r = try? api.decodeJSON(data, as: Reply.self)
            if let s = r?.now { apply(s, at: Date()) }
            withAnimation(Motion.sheet) { draft = nil }
            if http.statusCode == 202 {
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                toaster.show("Started. Your iPhone has not taken it yet; it keeps trying.", tone: .warn, seconds: 6)
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                toaster.show("Location simulated: \(label)", tone: .ok)
            }
            await refreshStatus()
            await loadPlaces()
        } catch is CancellationError {
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            await refreshStatus()
            // The reply can be lost (app left, network blip) while the server carried on: trust the status.
            if isActive, let la = status?.lat, let lo = status?.lon, abs(la - d.lat) < 1e-4, abs(lo - d.lon) < 1e-4 {
                withAnimation(Motion.sheet) { draft = nil }
            } else {
                withAnimation(Motion.standard) { setProblem = error.localizedDescription }
            }
        }
    }

    /// Back to the real location.
    func clear() async {
        guard !action.busy else { return }
        clearedNote = nil
        withAnimation(Motion.standard) { action = .clearing(since: Date()) }
        defer { withAnimation(Motion.standard) { action = .idle } }
        struct Reply: Decodable { let ok: Bool?; let cleared: Bool?; let note: String? }
        do {
            let (data, _) = try await api.raw("POST", "api/clear", json: [String: Any](), timeout: 150)
            let r = try? api.decodeJSON(data, as: Reply.self)
            WidgetLink.clearSpoofClearing()
            await refreshStatus()
            // "ok" only means the server stopped; "cleared" means the phone confirmed it.
            if r?.cleared == true {
                WidgetLink.confirmSpoofEnd(status?.ended)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                withAnimation(Motion.standard) { clearedNote = Self.reopenNote }
                toaster.show("Real location is back", tone: .ok)
                if !Demo.isOn { WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.spoofKind) }
            } else {
                clearedNote = nil
                toaster.show("Stopped, but your iPhone has not confirmed it.", tone: .warn, seconds: 7)
            }
        } catch is CancellationError {
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            var message = error.localizedDescription
            if case APIError.server(502, _) = error {
                message = "Your iPhone did not answer. Unlock it on Wi-Fi with Tailscale on, then try again. Restarting it always clears the location."
            }
            toaster.show(message, tone: .bad, seconds: 8)
            await refreshStatus()
        }
    }

    // MARK: places

    func loadPlaces() async {
        do {
            let p: SpoofPlaces = try await api.getCached(Self.placesPath)
            if p != places { withAnimation(Motion.standard) { places = p } }
        } catch is CancellationError {
        } catch {
            if case APIError.unauthorized = error { return }
        }
    }

    func addFavourite(name: String, draft d: SpoofDraft, minutes: Int) async -> Bool {
        let body: [String: Any] = ["name": name, "lat": d.lat, "lon": d.lon, "subtitle": d.subtitle, "minutes": minutes]
        do {
            let fav: SpoofFavourite = try await api.send("POST", "api/favourites", json: body)
            withAnimation(Motion.standard) { places.favourites.append(fav) }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("Saved to favourites", tone: .ok)
            return true
        } catch {
            report(error)
            return false
        }
    }

    func rename(_ f: SpoofFavourite, to name: String) async {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n != f.name, let i = places.favourites.firstIndex(where: { $0.id == f.id }) else { return }
        let before = places
        places.favourites[i].name = n
        do { try await api.raw("PATCH", "api/favourites/\(f.id)", json: ["name": n]) }
        catch { places = before; report(error) }
    }

    func delete(_ f: SpoofFavourite) async {
        let before = places
        withAnimation(Motion.standard) { places.favourites.removeAll { $0.id == f.id } }
        do { try await api.raw("DELETE", "api/favourites/\(f.id)") }
        catch { withAnimation(Motion.standard) { places = before }; report(error) }
    }

    func moveFavourites(from: IndexSet, to: Int) async {
        let before = places
        places.favourites.move(fromOffsets: from, toOffset: to)
        do { try await api.raw("POST", "api/favourites/order", json: ["ids": places.favourites.map(\.id)]) }
        catch { places = before; report(error) }
    }

    func clearRecents() async {
        let before = places
        withAnimation(Motion.standard) { places.recents = [] }
        do { try await api.raw("DELETE", "api/recents") }
        catch { withAnimation(Motion.standard) { places = before }; report(error) }
    }

    func report(_ e: Error) {
        if e is CancellationError { return }
        toaster.show(e.localizedDescription, tone: .bad, seconds: 6)
    }

    // MARK: widget

    /// Once unlocked: make sure the widget has the status token (fetched once, kept in the Keychain, written with
    /// the origin to the shared App Group). Fetched again when the widget reported it refused.
    func linkWidget() async {
        guard !Demo.isOn, gate == .open, !widgetLinking else { return }
        widgetLinking = true
        defer { widgetLinking = false }
        var token = Keychain.get(Self.widgetTokenKey)
        if token == nil || WidgetLink.spoofRejected {
            struct T: Decodable { let token: String }
            guard let t: T = try? await api.get("api/widget/token"), !t.token.isEmpty else { return }
            token = t.token
            Keychain.set(t.token, for: Self.widgetTokenKey)
        }
        guard let token else { return }
        let current = WidgetLink.readSpoofLink()
        if current?.token != token || current?.origin != Self.origin || WidgetLink.spoofRejected {
            if WidgetLink.writeSpoofLink(.init(token: token, origin: Self.origin, linkedAt: Date())) {
                WidgetLink.clearSpoofRejected()
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.spoofKind)
            }
        }
    }

    /// Reloads the widget when what it shows changed (reloads asked from the foreground are free).
    private func nudgeWidget() {
        guard !Demo.isOn, let s = status else { return }
        let sig = "\(s.running)|\(s.label ?? "")|\(Int(s.deadline ?? 0))|\(s.health ?? "")|\(s.last_label ?? "")|\(s.clear_ok == false)"
        guard sig != widgetSignature else { return }
        widgetSignature = sig
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetLink.spoofKind)
    }

    // MARK: demo

    /// Demo screens only: put the store in a given state without a server round trip.
    func demoSet(status s: SpoofStatus?, draft d: SpoofDraft?, action a: Action = .idle, problem: String? = nil,
                 cleared: String? = nil) {
        guard Demo.isOn else { return }
        if let s { status = s; statusAt = Date(); statusFresh = true }
        draft = d
        action = a
        setProblem = problem
        clearedNote = cleared
    }
}

extension SpoofStore: WarmableStore {
    /// Silent: the session cookie or the PIN saved in the Keychain, never the PIN screen.
    func warm() async {
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshOpen()
        } else {
            await start()
        }
    }
}
