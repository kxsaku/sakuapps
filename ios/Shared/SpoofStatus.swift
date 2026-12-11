import Foundation

// Compiled into BOTH the SakuApps app and the SakuAppsWidget extension (see project.yml).

/// GET /api/status on the SakuSpoof server (~/sakuspoof/backend/app.py, `status_now`). Every field but `running`
/// is optional: running replies carry the place and timing, stopped replies carry how the last one ended.
struct SpoofStatus: Codable, Equatable {
    var running: Bool
    var state: String?
    var server_time: Double?
    // running
    var label: String?
    var lat: Double?
    var lon: Double?
    var started: Double?
    var deadline: Double?
    var seconds_left: Double?
    var last_ok: Double?
    var seconds_since_accepted: Double?
    var mode: String?
    var health: String?             // live | starting | stale | reconnecting | paused
    // stopped
    var ended: Double?
    var ended_why: String?          // stopped | time limit
    var clear_ok: Bool?
    var last_label: String?
    var install_running: Bool?

    /// Converts a server timestamp to this device's clock, using the server time of the reply (clock skew safe).
    func local(_ ts: Double?, fetchedAt: Date) -> Date? {
        guard let ts else { return nil }
        let skew = (server_time ?? fetchedAt.timeIntervalSince1970) - fetchedAt.timeIntervalSince1970
        return Date(timeIntervalSince1970: ts - skew)
    }

    /// Stopped, but the phone never confirmed going back (it was locked or unreachable), so it may still report
    /// the old spot. A clear confirmed later is remembered in WidgetLink.spoofConfirmedEnd.
    var unconfirmed: Bool {
        !running && clear_ok == false && (ended == nil || WidgetLink.spoofConfirmedEnd != ended)
    }

    /// The place shown for this reply: the running label, or the last one when stopped.
    var place: String? {
        let p = running ? label : last_label
        guard let p, !p.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return p
    }
}

/// How well the phone is holding a running simulated location, from `health`.
enum SpoofHealth: String {
    case live, starting, stale, reconnecting, paused

    init(_ raw: String?) { self = SpoofHealth(rawValue: raw ?? "") ?? .starting }

    /// Holding is fine; anything else is worth a word on screen.
    var holding: Bool { self == .live }
}
