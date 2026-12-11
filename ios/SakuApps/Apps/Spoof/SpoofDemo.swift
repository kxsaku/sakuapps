import CoreLocation
import Foundation

/// Synthetic SakuSpoof server for demo mode: public landmarks only, nothing real about anyone. Writes are accepted
/// and change the demo state, so the start / return flows can be exercised in the simulator. Never reaches the
/// real server (and so never moves a real phone).
enum SpoofDemo {
    struct Place { let title: String; let subtitle: String; let lat: Double; let lon: Double }

    static let navona = Place(title: "Piazza Navona", subtitle: "Rome, Italy", lat: 41.89921, lon: 12.47307)
    static let luxembourg = Place(title: "Jardin du Luxembourg", subtitle: "6th Arrondissement, Paris, France",
                                  lat: 48.84622, lon: 2.33717)
    static let shibuya = Place(title: "Shibuya Crossing", subtitle: "Shibuya, Tokyo, Japan", lat: 35.65952, lon: 139.70054)
    static let goldenGate = Place(title: "Golden Gate Park", subtitle: "San Francisco, CA, United States",
                                  lat: 37.76904, lon: -122.48348)
    static let stanley = Place(title: "Stanley Park", subtitle: "Vancouver, BC, Canada", lat: 49.30425, lon: -123.14425)
    static let bondi = Place(title: "Bondi Beach", subtitle: "Sydney, NSW, Australia", lat: -33.89148, lon: 151.27674)

    static let searchable: [Place] = [
        Place(title: "Café de Flore", subtitle: "172 Boulevard Saint-Germain, Paris, France", lat: 48.85410, lon: 2.33258),
        Place(title: "Café Central", subtitle: "Herrengasse 14, Vienna, Austria", lat: 48.21035, lon: 16.36537),
        Place(title: "Antico Caffè Greco", subtitle: "Via dei Condotti 86, Rome, Italy", lat: 41.90574, lon: 12.48093),
        Place(title: "Café Tortoni", subtitle: "Avenida de Mayo 825, Buenos Aires, Argentina", lat: -34.60866, lon: -58.37859),
        Place(title: "Cafe Lafayette", subtitle: "Broadway, New York, NY, United States", lat: 40.72310, lon: -73.99760),
        navona, luxembourg, shibuya, goldenGate, stanley, bondi,
    ]

    static func suggestions(_ q: String) -> [Place] {
        let k = q.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        return searchable.filter {
            ($0.title + " " + $0.subtitle).lowercased().folding(options: .diacriticInsensitive, locale: nil).contains(k)
        }
    }

    // A drive along two straight streets of downtown Chicago.
    static let union = Place(title: "Union Station", subtitle: "Chicago, IL, United States", lat: 41.87930, lon: -87.63960)
    static let waterTower = Place(title: "Water Tower", subtitle: "Michigan Avenue, Chicago, IL", lat: 41.89715, lon: -87.62420)
    static var route: SpoofTripRoute {
        let corners = [(41.87930, -87.63960), (41.87945, -87.62448), (41.88870, -87.62450), (41.89715, -87.62420)]
        var c: [CLLocationCoordinate2D] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for i in 0..<30 {
                let k = Double(i) / 30
                c.append(CLLocationCoordinate2D(latitude: a.0 + (b.0 - a.0) * k, longitude: a.1 + (b.1 - a.1) * k))
            }
        }
        c.append(CLLocationCoordinate2D(latitude: corners[3].0, longitude: corners[3].1))
        return SpoofTripRoute(coords: c, eta: 640, metres: 3260)
    }
    private static let tripSeconds = 660.0
    private static var tripPlan: [String: Any] {
        let stops: [(t: Double, dwell: Double, kind: String)] = [(70, 34, "light"), (180, 22, "light"), (262, 4, "stop sign"),
                                                                 (330, 46, "light"), (455, 3, "stop sign"), (540, 28, "light")]
        let speeds = (0...Int(tripSeconds)).map { i -> Double in
            let t = Double(i)
            var v = 24 + 4 * sin(t / 17)
            for s in stops {
                if t >= s.t, t <= s.t + s.dwell { return 0 }
                let d = t < s.t ? s.t - t : t - s.t - s.dwell
                v = min(v, d * 2.6)
            }
            return (max(0, min(v, t * 2.6, (tripSeconds - t) * 2.2)) * 10).rounded() / 10
        }
        let events: [[String: Any]] = stops.map { ["t": $0.t, "s": $0.t * 5, "kind": $0.kind, "dwell": $0.dwell] }
        return ["plan_id": "demo", "mode": "drive", "duration_s": tripSeconds, "distance_m": 3260, "avg_mph": 11.1, "max_mph": 28.0,
                "events": events, "speed_mph_1hz": speeds, "route_preview": route.coords.map { [$0.latitude, $0.longitude] },
                "start_label": union.title, "dest_label": waterTower.title]
    }
    /// Seconds into the demo trip when the app opens.
    private static var tripOffset: Double? {
        switch screen {
        case "spoof.trip.live", "spoof.trip.stale": return 278
        case "spoof.trip.redlight": return 350
        case "spoof.trip.arrived": return tripSeconds + 340
        default: return nil
        }
    }

    private static var screen: String { Demo.screen ?? "" }
    private static var activeScreens: Set<String> { ["spoof.active", "spoof.stale", "spoof.paused"] }

    /// Store state for the demo screen that is not server data (draft pin, a start in flight, notes).
    @MainActor static func prepare(_ store: SpoofStore) {
        guard Demo.isOn else { return }
        let lux = SpoofDraft(lat: luxembourg.lat, lon: luxembourg.lon, label: luxembourg.title, subtitle: luxembourg.subtitle)
        switch screen {
        case "spoof", "spoof.save":
            store.demoSet(status: nil, draft: lux)
        case "spoof.setting":
            store.demoSet(status: nil, draft: lux, action: .setting(label: lux.label, since: Date().addingTimeInterval(-12)))
        case "spoof.error":
            store.demoSet(status: nil, draft: lux,
                          problem: "The phone did not answer in time. It must be unlocked, on Wi-Fi, with Tailscale on.")
        case "spoof.cleared":
            store.demoSet(status: nil, draft: nil, cleared: SpoofStore.reopenNote)
        case "spoof.trip.plan", "spoof.trip.plan.nostart", "spoof.trip.plan.nopin", "spoof.trip.plan.nocam", "spoof.trip.review", "spoof.trip.error":
            store.trip.mode = .drive
            store.trip.start = SpoofTripStart(lat: union.lat, lon: union.lon, label: union.title, kind: .picked)
            store.demoSet(status: nil, draft: SpoofDraft(lat: waterTower.lat, lon: waterTower.lon, label: waterTower.title,
                                                         subtitle: waterTower.subtitle))
        case "spoof.replace":
            store.demoSet(status: nil, draft: lux)
        default: break
        }
    }

    static func install() {
        guard Demo.isOn else { return }
        var running = activeScreens.contains(screen) || screen == "spoof.replace" || tripOffset != nil
        var total: Double = 30 * 60
        var tripStart = tripOffset.map { Date().timeIntervalSince1970 - $0 }
        var left: Double = 11.6 * 60
        var place = navona
        var favourites: [[String: Any]] = [
            ["id": "f1", "name": "Rome weekend", "lat": navona.lat, "lon": navona.lon, "subtitle": navona.subtitle,
             "minutes": 120, "at": 1_765_000_000.0],
            ["id": "f2", "name": "Tokyo", "lat": shibuya.lat, "lon": shibuya.lon, "subtitle": shibuya.subtitle,
             "minutes": 60, "at": 1_765_100_000.0],
            ["id": "f3", "name": "Park run", "lat": goldenGate.lat, "lon": goldenGate.lon, "subtitle": goldenGate.subtitle,
             "minutes": 30, "at": 1_765_200_000.0],
        ]
        var recents: [[String: Any]] = [navona, shibuya, stanley, luxembourg, bondi].enumerated().map { i, p in
            ["id": "r\(i)", "lat": p.lat, "lon": p.lon, "label": p.title, "subtitle": p.subtitle,
             "at": 1_765_300_000.0 - Double(i) * 86_400]
        }
        var startedAt = Date().timeIntervalSince1970 - (total - left)

        func status() -> [String: Any] {
            let now = Date().timeIntervalSince1970
            if running, let start = tripStart {
                let t = min(max(0, now - start), tripSeconds), stale = screen == "spoof.trip.stale"
                let deadline = start + tripSeconds + total
                let trip: [String: Any] = ["travel": "drive", "phase": t >= tripSeconds ? "arrived" : "moving", "t": t,
                                           "duration_s": tripSeconds, "eta_s": tripSeconds - t, "progress": t / tripSeconds,
                                           "speed_mph": 24.0, "distance_m": 3260, "start_label": union.title,
                                           "dest_label": waterTower.title, "plan_id": "demo"]
                return ["running": true, "state": stale ? "reconnecting" : "active", "server_time": now, "label": waterTower.title,
                        "lat": union.lat, "lon": union.lon, "started": start, "deadline": deadline,
                        "seconds_left": Int(deadline - now), "last_ok": now - (stale ? 74 : 1),
                        "seconds_since_accepted": stale ? 74.0 : 1.0, "mode": "route", "health": stale ? "reconnecting" : "live",
                        "install_running": false, "trip": trip]
            }
            if running {
                let health = screen == "spoof.stale" ? "stale" : screen == "spoof.paused" ? "paused" : "live"
                let deadline = startedAt + total
                left = max(0, deadline - now)
                return ["running": true, "state": health == "live" ? "active" : health, "server_time": now,
                        "label": place.title, "lat": place.lat, "lon": place.lon, "started": startedAt,
                        "deadline": deadline, "seconds_left": Int(left), "last_ok": now - (health == "live" ? 3 : 74),
                        "seconds_since_accepted": health == "live" ? 3.0 : 74.0, "mode": "hold", "health": health,
                        "install_running": health == "paused"]
            }
            return ["running": false, "state": "off", "server_time": now, "ended": now - 47 * 60,
                    "ended_why": "time limit", "clear_ok": screen != "spoof.unconfirmed", "last_label": shibuya.title,
                    "install_running": false]
        }

        Demo.register(host: SpoofStore.host) { method, path, _, body in
            let b = body as? [String: Any] ?? [:]
            switch (method, path) {
            case ("GET", "/api/auth/status"):
                return (200, ["unlocked": screen != "spoof.gate", "pin_set": true])
            case ("POST", "/api/auth/login"), ("POST", "/api/auth/set-pin"), ("POST", "/api/auth/logout"):
                return (200, ["ok": true])
            case ("GET", "/api/status"):
                return (200, status())
            case ("POST", "/api/set"):
                let lat = b["lat"] as? Double ?? navona.lat, lon = b["lon"] as? Double ?? navona.lon
                let label = b["label"] as? String ?? "Dropped pin"
                place = Place(title: label, subtitle: b["subtitle"] as? String ?? "", lat: lat, lon: lon)
                running = true
                tripStart = nil
                startedAt = Date().timeIntervalSince1970
                let minutes = Double(b["minutes"] as? Int ?? 30)
                left = minutes * 60
                recents.insert(["id": "r\(recents.count + 10)", "lat": lat, "lon": lon, "label": label,
                                "subtitle": place.subtitle, "at": Date().timeIntervalSince1970], at: 0)
                var s = status()
                s["deadline"] = startedAt + minutes * 60
                s["seconds_left"] = Int(minutes * 60)
                return (200, ["ok": true, "note": "Holds only while the phone is unlocked and on Wi-Fi.", "now": s] as [String: Any])
            case ("POST", "/api/trip/plan"):
                if screen == "spoof.trip.error" {
                    return (422, ["error": "The route could not be matched to roads (outside Southern California?)."])
                }
                return (200, tripPlan)
            case ("GET", "/api/trip/demo"):
                return (200, tripPlan)
            case ("POST", "/api/trip/start"):
                running = true
                tripStart = Date().timeIntervalSince1970
                total = Double(b["hold_minutes"] as? Int ?? 30) * 60
                return (200, ["ok": true, "now": status()] as [String: Any])
            case ("POST", "/api/extend"):
                total += Double(b["minutes"] as? Int ?? 30) * 60
                return (200, ["ok": true])
            case ("POST", "/api/clear"):
                running = false
                return (200, ["ok": true, "cleared": true, "was": place.title,
                              "note": "If an app still shows the old spot, close and reopen that app."] as [String: Any])
            case ("GET", "/api/places"):
                return (200, ["favourites": favourites, "recents": recents])
            case ("POST", "/api/favourites"):
                let fav: [String: Any] = ["id": "f\(favourites.count + 10)", "name": b["name"] as? String ?? "Place",
                                          "lat": b["lat"] as? Double ?? 0, "lon": b["lon"] as? Double ?? 0,
                                          "subtitle": b["subtitle"] as? String ?? "", "minutes": b["minutes"] as? Int ?? 30,
                                          "at": Date().timeIntervalSince1970]
                favourites.append(fav)
                return (200, fav)
            case ("POST", "/api/favourites/order"):
                let ids = b["ids"] as? [String] ?? []
                favourites.sort { (ids.firstIndex(of: $0["id"] as? String ?? "") ?? 99) < (ids.firstIndex(of: $1["id"] as? String ?? "") ?? 99) }
                return (200, ["ok": true])
            case ("DELETE", "/api/recents"):
                recents = []
                return (200, ["ok": true])
            case ("GET", "/api/widget/token"):
                return (200, ["token": "demo-widget-token"])
            default:
                if path.hasPrefix("/api/favourites/") {
                    let id = String(path.split(separator: "/").last ?? "")
                    if method == "DELETE" { favourites.removeAll { $0["id"] as? String == id } }
                    if method == "PATCH", let i = favourites.firstIndex(where: { $0["id"] as? String == id }),
                       let n = b["name"] as? String { favourites[i]["name"] = n }
                    return (200, ["ok": true])
                }
                return (404, ["error": "not in demo"])
            }
        }
    }
}
