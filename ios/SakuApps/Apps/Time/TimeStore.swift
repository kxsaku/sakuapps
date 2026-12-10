import SwiftUI
import UIKit

/// All SakuTime state and server calls. The server stays the source of truth for every rule
/// (what can run, when); the app shows the server's own messages instead of re-implementing them.
@MainActor
final class TimeStore: ObservableObject {
    static let host = "time.saku.local"
    let api = APIClient(base: URL(string: "https://\(TimeStore.host):9583/")!)
    let toaster = Toaster()

    enum Gate: Equatable {
        case checking, enterPin, createPin, open, unreachable(String)
        var needsRetry: Bool {
            switch self { case .checking, .unreachable: return true; default: return false }
        }
    }
    @Published var gate: Gate = .checking
    @Published var month: Month?
    @Published var runs: [RunRow]?
    @Published var codes: CodesReply?
    @Published var ym: String?
    @Published var loadingMonth = false
    @Published var selecting = false
    @Published var selected: Set<String> = []

    private var pollTask: Task<Void, Never>?
    private static let pinKey = "time.pin"

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
    }

    // MARK: sign-in

    func start() async {
        gate = .checking
        do {
            let s: SessionState = try await api.get("api/session")
            if s.authed { gate = .open; await refreshAll(); return }
            if !s.has_pin { gate = .createPin; return }
            if Keychain.get(Self.pinKey) != nil, (try? await reauthenticate()) != nil {
                gate = .open; await refreshAll(); return
            }
            gate = .enterPin
        } catch is CancellationError {
            return                                    // started again when the screen reappears
        } catch let e as APIError {
            gate = .unreachable(e.localizedDescription)
        } catch {
            gate = .unreachable(error.localizedDescription)
        }
    }

    private func reauthenticate() async throws {
        guard let pin = Keychain.get(Self.pinKey) else { gate = .enterPin; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/login", json: ["pin": pin], retry: false)
        } catch APIError.server(let status, _) where status == 401 {
            Keychain.set(nil, for: Self.pinKey)       // PIN changed on the server: ask again
            gate = .enterPin
            throw APIError.unauthorized
        }
    }

    /// Returns an error message, or nil on success.
    func submitPin(_ pin: String, creating: Bool) async -> String? {
        do {
            try await api.raw("POST", creating ? "api/pin/setup" : "api/login", json: ["pin": pin], retry: false)
            Keychain.set(pin, for: Self.pinKey)
            withAnimation(Motion.standard) { gate = .open }
            await refreshAll()
            return nil
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong PIN" : msg
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        _ = try? await api.raw("POST", "api/logout", retry: false)
        Keychain.set(nil, for: Self.pinKey)
        stopPolling()
        month = nil; runs = nil; codes = nil
        withAnimation(Motion.standard) { gate = .enterPin }
    }

    // MARK: loading

    func refreshAll() async {
        async let m: Void = loadMonth()
        async let r: Void = loadRuns()
        _ = await (m, r)
    }

    func loadMonth() async {
        loadingMonth = true
        defer { loadingMonth = false }
        do {
            let m: Month = try await api.get("api/month" + (ym.map { "?ym=\($0)" } ?? ""))
            month = m
            ym = m.ym
            schedulePoll()
        } catch {
            report(error)
        }
    }

    func loadRuns() async {
        do {
            let all: [RunRow] = try await api.get("api/runs")
            runs = Array(all.filter { $0.date != nil && ($0.kind == "fill" || $0.kind == "sweep") }.prefix(8))
        } catch { /* not fatal: the card shows its empty state */ }
    }

    func loadCodes() async {
        do { codes = try await api.get("api/codes") } catch { report(error) }
    }

    func shiftMonth(_ n: Int) {
        guard let cur = ym ?? month?.ym else { return }
        let parts = cur.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return }
        var y = parts[0], m = parts[1] + n
        if m < 1 { m = 12; y -= 1 }
        if m > 12 { m = 1; y += 1 }
        ym = String(format: "%04d-%02d", y, m)
        UISelectionFeedbackGenerator().selectionChanged()
        Task { await loadMonth() }
    }

    // Live while a run is going: refresh every 8 s, only while something is running or queued.
    private func schedulePoll() {
        pollTask?.cancel()
        guard let m = month, !m.active.isEmpty else { return }
        pollTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.loadMonth()
            await self?.loadRuns()
        }
    }
    func stopPolling() { pollTask?.cancel(); pollTask = nil }

    // MARK: actions

    /// Save one day. The server may start a catch-up entry for a past work day; its message is shown.
    func saveDay(_ date: String, status: DayStatus, hours: Double, start: String, note: String) async -> Bool {
        do {
            let r: SaveDayReply = try await api.send("PUT", "api/day/\(date)", json: [
                "status": status.rawValue, "hours": hours, "start": start, "note": note])
            await refreshAll()
            if let msg = r.catchup { toaster.show(msg, tone: .info, seconds: 8) }
            else { toaster.show("Saved", tone: .ok) }
            return true
        } catch { report(error); return false }
    }

    func resetDay(_ date: String) async -> Bool {
        do {
            try await api.raw("DELETE", "api/day/\(date)")
            await loadMonth()
            toaster.show("Back to the default plan", tone: .ok)
            return true
        } catch { report(error); return false }
    }

    func saveBulk(status: DayStatus, hours: Double, start: String, note: String) async -> Bool {
        do {
            let r: BulkReply = try await api.send("PUT", "api/days", json: [
                "dates": selected.sorted(), "status": status.rawValue, "hours": hours, "start": start, "note": note])
            await loadMonth()
            toaster.show("Saved \(r.count) day\(r.count == 1 ? "" : "s"). Tap Run to submit them.", tone: .ok, seconds: 6)
            return true
        } catch { report(error); return false }
    }

    func runSelected() async {
        let dates = selected.sorted()
        do {
            let (data, _) = try await api.raw("POST", "api/run-batch", json: ["dates": dates])
            let r = try JSONDecoder().decode(BatchReply.self, from: data)
            var text = r.message ?? "Started"
            if let s = r.skipped, !s.isEmpty { text += " Not run: " + s.joined(separator: "; ") + "." }
            toaster.show(text, tone: .info, seconds: 10)
            endSelecting()
        } catch {
            report(error)
        }
        await refreshAll()
    }

    func setPaused(_ on: Bool) async {
        do {
            let _: PauseReply = try await api.send("POST", "api/pause", json: ["paused": on])
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch { report(error) }
        await loadMonth()
    }

    func allowRuns(site: String) async {
        do { try await api.raw("POST", "api/login-block/\(site)/clear") } catch { report(error) }
        await loadMonth()
    }

    func saveCodes(_ c: Codes) async -> Bool {
        do {
            codes = try await api.send("PUT", "api/codes", json: ["ukg": c.ukg, "deltek": c.deltek])
            toaster.show("Charge codes saved. The next run uses them.", tone: .ok)
            return true
        } catch { report(error); return false }
    }

    func screenshot(_ name: String) async -> UIImage? {
        let safe = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        guard let r = try? await api.raw("GET", "shots/\(safe)") else { return nil }
        return UIImage(data: r.0)
    }

    // MARK: selection

    func toggle(_ date: String) {
        if selected.contains(date) { selected.remove(date) } else { selected.insert(date) }
        UISelectionFeedbackGenerator().selectionChanged()
    }
    func beginSelecting() { withAnimation(Motion.standard) { selecting = true } }
    func endSelecting() { withAnimation(Motion.standard) { selecting = false; selected.removeAll() } }

    // MARK: helpers

    func day(_ date: String) -> Day? { month?.days.first { $0.date == date } }

    private func report(_ error: Error) {
        if error is CancellationError { return }
        if let e = error as? APIError, e == .unauthorized { gate = .enterPin; return }
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        toaster.show(error.localizedDescription, tone: .bad, seconds: 6)
    }
}
