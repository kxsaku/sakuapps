import CoreLocation
import MapKit
import SwiftUI

// Trips: a route chosen on the phone (Apple MapKit), planned on the server into a second-by-second drive, ride or
// walk, then played on the phone's location.

// MARK: - Server data

/// POST api/trip/plan and GET api/trip/<id>.
struct SpoofTripPlan: Decodable, Equatable {
    struct Event: Decodable, Equatable { let t: Double; let s: Double; let kind: String; let dwell: Double }
    let plan_id: String
    let mode: String?
    let duration_s: Double
    let distance_m: Double
    let avg_mph: Double
    let max_mph: Double
    let events: [Event]
    let speed_mph_1hz: [Double]
    let route_preview: [[Double]]
    let start_label: String?
    let dest_label: String?

    /// Stops it really waits at (a dwell of 0 is only slowing down).
    var waits: [Event] { events.filter { $0.dwell > 0 } }
    var waitSeconds: Double { waits.reduce(0) { $0 + $1.dwell } }

    /// "4 red lights and 2 stop signs".
    var waitsText: String {
        func n(_ kind: String) -> Int { waits.filter { $0.kind == kind }.count }
        var parts: [String] = []
        for (kind, one, many) in [("light", "red light", "red lights"), ("stop sign", "stop sign", "stop signs"),
                                  ("crosswalk", "crosswalk", "crosswalks"), ("yield", "yield", "yields"),
                                  ("traffic", "traffic holdup", "traffic holdups"), ("pause", "short pause", "short pauses")] {
            let c = n(kind)
            if c > 0 { parts.append("\(c) \(c == 1 ? one : many)") }
        }
        guard let last = parts.last else { return "No stops on the way" }
        let list = parts.count == 1 ? last : parts.dropLast().joined(separator: ", ") + " and " + last
        return "Waits at \(list), \(SpoofFormat.minutes(waitSeconds)) in all"
    }
}

/// Where a running trip is at one moment.
struct SpoofTripMoment: Equatable {
    var starting = false
    var arrived = false
    var eta: Double = 0
    var progress: Double = 0
    var mph: Double = 0
    var stopKind: String?
    var stopLeft: Double = 0

    /// "Waiting at a red light, 18 s"
    var stopText: String? {
        guard let k = stopKind else { return nil }
        let what: String
        switch k {
        case "light": what = "Waiting at a red light"
        case "stop sign": what = "Stopped at a stop sign"
        case "yield": what = "Giving way"
        case "crosswalk": what = "Waiting at a crosswalk"
        case "traffic": what = "Held up in traffic"
        default: what = "Pausing"
        }
        return "\(what), \(max(1, Int(stopLeft.rounded(.up)))) s"
    }
}

/// The plan as a track: which point of the route belongs to which second.
struct SpoofTrack {
    let plan: SpoofTripPlan
    private let pts: [CLLocationCoordinate2D]
    private let cum: [Double]            // metres along pts
    private let frac: [Double]           // share of the distance covered, per second

    init?(_ plan: SpoofTripPlan) {
        self.plan = plan
        pts = plan.route_preview.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil }
        guard pts.count >= 2 else { return nil }
        var c = [0.0]
        for i in 1..<pts.count { c.append(c[i - 1] + SpoofGeo.metres(pts[i - 1], pts[i])) }
        cum = c
        var f = [0.0]
        for i in 1..<max(2, plan.speed_mph_1hz.count) {
            let a = i - 1 < plan.speed_mph_1hz.count ? plan.speed_mph_1hz[i - 1] : 0
            let b = i < plan.speed_mph_1hz.count ? plan.speed_mph_1hz[i] : a
            f.append(f[i - 1] + (a + b) / 2)
        }
        let total = max(f.last ?? 0, 0.001)
        frac = f.map { $0 / total }
    }

    func fraction(at t: Double) -> Double {
        guard t > 0 else { return 0 }
        let i = Int(t)
        guard i + 1 < frac.count else { return 1 }
        return frac[i] + (frac[i + 1] - frac[i]) * (t - Double(i))
    }

    private func locate(_ f: Double) -> (Int, CLLocationCoordinate2D) {
        let target = min(max(f, 0), 1) * (cum.last ?? 0)
        var lo = 0, hi = cum.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if cum[mid] <= target { lo = mid } else { hi = mid } }
        let span = cum[hi] - cum[lo]
        let k = span > 0 ? (target - cum[lo]) / span : 0
        let a = pts[lo], b = pts[hi]
        return (lo, CLLocationCoordinate2D(latitude: a.latitude + (b.latitude - a.latitude) * k,
                                           longitude: a.longitude + (b.longitude - a.longitude) * k))
    }

    func coordinate(at t: Double) -> CLLocationCoordinate2D { locate(fraction(at: t)).1 }

    /// The travelled and the remaining part of the route.
    func split(at t: Double) -> (done: MKPolyline, rest: MKPolyline) {
        let (i, p) = locate(fraction(at: t))
        let done = Array(pts[0...i]) + [p], rest = [p] + Array(pts[(i + 1)...])
        return (MKPolyline(coordinates: done, count: done.count), MKPolyline(coordinates: rest, count: rest.count))
    }

    var start: CLLocationCoordinate2D { pts[0] }

    func moment(at t: Double) -> SpoofTripMoment {
        var m = SpoofTripMoment()
        m.eta = max(0, plan.duration_s - t)
        m.arrived = t >= plan.duration_s
        m.progress = m.arrived ? 1 : fraction(at: t)
        let i = min(max(0, Int(t)), max(0, plan.speed_mph_1hz.count - 1))
        m.mph = m.arrived || plan.speed_mph_1hz.isEmpty ? 0 : plan.speed_mph_1hz[i]
        if let e = plan.events.first(where: { $0.dwell > 0 && $0.t <= t && t < $0.t + $0.dwell }), !m.arrived {
            m.stopKind = e.kind
            m.stopLeft = e.t + e.dwell - t
            m.mph = 0
        }
        return m
    }
}

enum SpoofGeo {
    static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let k = 111_195.0
        let dy = (b.latitude - a.latitude) * k
        let dx = (b.longitude - a.longitude) * k * cos((a.latitude + b.latitude) / 2 * .pi / 180)
        return (dx * dx + dy * dy).squareRoot()
    }
}

extension SpoofFormat {
    static func minutes(_ s: Double) -> String {
        if s < 60 { return "\(Int(s.rounded())) s" }
        return SpoofDuration.label(max(1, Int((s / 60).rounded())))
    }
    static func miles(_ m: Double) -> String {
        let mi = m / 1609.344
        return mi < 0.1 ? "\(Int((m * 3.28084).rounded())) ft" : String(format: mi < 100 ? "%.1f mi" : "%.0f mi", mi)
    }
}

// MARK: - Planning on the phone

struct SpoofTripStart: Equatable {
    enum Kind { case simulated, here, picked }
    let lat: Double
    let lon: Double
    let label: String
    let kind: Kind
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Apple's route for the chosen mode.
struct SpoofTripRoute {
    let id = UUID()
    let coords: [CLLocationCoordinate2D]
    let eta: Double
    let metres: Double
    let polyline: MKPolyline

    init(coords: [CLLocationCoordinate2D], eta: Double, metres: Double) {
        self.coords = coords
        self.eta = eta
        self.metres = metres
        polyline = MKPolyline(coordinates: coords, count: coords.count)
    }

    /// Frames the whole route in the part of the map above the sheet.
    var region: MKCoordinateRegion {
        let la = coords.map(\.latitude), lo = coords.map(\.longitude)
        let a = la.min() ?? 0, b = la.max() ?? 0, c = lo.min() ?? 0, d = lo.max() ?? 0
        let wide = (d - c) * cos((a + b) / 2 * .pi / 180) * 2.17
        let span = min(60, max((b - a) / 0.20, wide / 0.72, 0.008))
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (a + b) / 2 - span * (0.5 - 0.235), longitude: (c + d) / 2),
                                  span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: 0.0001))
    }
}

/// The trip being prepared: mode, start, Apple's route, then the server's plan to review.
@MainActor
final class SpoofTripModel: ObservableObject {
    enum Busy { case locating, routing, planning }

    @Published var mode: SpoofMode = .stay
    @Published var start: SpoofTripStart?
    @Published var route: SpoofTripRoute?
    @Published var plan: SpoofTripPlan?
    @Published var busy: Busy?
    @Published var problem: String?
    /// Minutes to stay after arriving.
    @Published var hold = SpoofDuration.standard
    /// The next search pick or map tap sets the start, not the destination.
    @Published var pickingStart = false

    private let locator = SpoofLocator()

    func reset() {
        mode = .stay; start = nil; route = nil; plan = nil; busy = nil; problem = nil; pickingStart = false
    }

    /// Changes whenever the route must be found again.
    func key(_ d: SpoofDraft) -> String {
        let s = start?.kind == .picked ? "\(start?.lat ?? 0),\(start?.lon ?? 0)" : "auto"
        return "\(mode.rawValue)|\(d.lat),\(d.lon)|\(s)"
    }

    func findRoute(to d: SpoofDraft, store: SpoofStore) async {
        plan = nil; problem = nil; route = nil
        guard mode != .stay else { busy = nil; return }
        busy = .routing
        try? await Task.sleep(nanoseconds: 350_000_000)           // the pin may still be moving
        if Task.isCancelled { return }
        if start == nil || start?.kind != .picked {
            if let c = store.dot(at: Date()) {
                start = SpoofTripStart(lat: c.latitude, lon: c.longitude, label: "Simulated spot", kind: .simulated)
            } else {
                busy = .locating
                let found = await locator.current()
                if Task.isCancelled { return }
                switch found {
                case .success(let c): start = SpoofTripStart(lat: c.latitude, lon: c.longitude, label: "Where your iPhone is", kind: .here)
                case .failure(let e):
                    start = nil; busy = nil
                    SpoofTelemetry.shared.log("route", ["travel": mode.rawValue, "result": "no start", "error": e.message])
                    problem = e.message
                    return
                }
            }
        }
        guard let s = start else { busy = nil; return }
        busy = .routing
        do {
            let r = try await Self.appleRoute(from: s.coordinate, to: d.coordinate, mode: mode)
            if Task.isCancelled { return }
            withAnimation(Motion.standard) { route = r; busy = nil }
            if Demo.isOn, Demo.screen == "spoof.trip.review" || Demo.screen == "spoof.trip.error" { await review(d, store: store) }
        } catch {
            if Task.isCancelled { return }
            SpoofTelemetry.shared.log("route", ["travel": mode.rawValue, "result": "failed", "from": "\(s.kind)",
                                                "error": (error as? SpoofTripError)?.message ?? SpoofTelemetry.text(error)])
            withAnimation(Motion.standard) {
                busy = nil
                problem = (error as? SpoofTripError)?.message ?? "Apple Maps found no \(mode.noun) route to this place."
            }
        }
    }

    /// Ask the server for the second-by-second plan. Moves nothing.
    func review(_ d: SpoofDraft, store: SpoofStore) async {
        guard let r = route, let s = start, busy == nil else { return }
        problem = nil
        busy = .planning
        defer { if busy == .planning { busy = nil } }
        let dest = d.label.isEmpty ? d.coordText : d.label
        let body: [String: Any] = ["mode": mode.rawValue, "shape": r.coords.map { [$0.latitude, $0.longitude] },
                                   "apple_eta_s": r.eta, "start_label": s.label, "dest_label": dest]
        let asked = r.id, t0 = Date(), travel = mode.rawValue
        func log(_ result: String, plan: String? = nil, seconds: Double? = nil, error: Error? = nil) {
            SpoofTelemetry.shared.log("action", ["what": "trip_plan", "travel": travel, "place": SpoofTelemetry.name(d.label),
                                                 "from": "\(s.kind)", "apple_eta_s": r.eta, "points": r.coords.count, "plan": plan,
                                                 "planned_s": seconds, "result": result,
                                                 "ms": Int(Date().timeIntervalSince(t0) * 1000), "error": error.map(SpoofTelemetry.text)])
        }
        do {
            let p: SpoofTripPlan = try await store.api.send("POST", "api/trip/plan", json: body, timeout: 120)
            log("ok", plan: p.plan_id, seconds: p.duration_s)
            guard route?.id == asked else { return }              // the place or mode changed meanwhile
            withAnimation(Motion.sheet) { plan = p }
        } catch is CancellationError {
        } catch {
            log("failed", error: error)
            guard route?.id == asked else { return }
            withAnimation(Motion.standard) { problem = error.localizedDescription }
        }
    }

    /// Where the phone appears right now, if known (for the "it will jump" note).
    func startsWithJump(_ store: SpoofStore) -> Bool {
        guard let s = start, s.kind == .picked else { return false }
        if let c = store.dot(at: Date()) ?? locator.last { return SpoofGeo.metres(c, s.coordinate) > 150 }
        return true
    }

    private static func appleRoute(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D, mode: SpoofMode) async throws -> SpoofTripRoute {
        if Demo.isOn { return SpoofDemo.route }
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        req.departureDate = Date()
        req.requestsAlternateRoutes = false
        let want: MKDirectionsTransportType              // raw values: 1 driving, 2 walking, 4 transit
        switch mode {
        case .walk: want = .walking
        case .bike:
            guard #available(iOS 26.0, *) else { throw SpoofTripError(message: "Bike routes need iOS 26 on this iPhone.") }
            want = .cycling
        default: want = .automobile
        }
        req.transportType = want
        guard let r = try await MKDirections(request: req).calculate().routes.first else {
            throw SpoofTripError(message: "Apple Maps found no \(mode.noun) route to this place.")
        }
        SpoofTelemetry.shared.log("route", ["travel": mode.rawValue, "requested": Int(want.rawValue), "returned": Int(r.transportType.rawValue),
                                            "eta_s": r.expectedTravelTime, "metres": r.distance, "points": r.polyline.pointCount])
        // Apple can quietly answer a cycling request with a driving route: never pass that off as a ride.
        if !r.transportType.contains(want) || (mode == .bike && r.distance / max(1, r.expectedTravelTime) > 11) {
            throw SpoofTripError(message: "Apple Maps has no \(mode.noun) route here. It only offered another way to travel.")
        }
        var c = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: r.polyline.pointCount)
        r.polyline.getCoordinates(&c, range: NSRange(location: 0, length: c.count))
        guard c.count >= 2 else { throw SpoofTripError(message: "Start and destination are too close.") }
        return SpoofTripRoute(coords: c, eta: r.expectedTravelTime, metres: r.distance)
    }
}

struct SpoofTripError: Error { let message: String }

/// One location fix, asked for only when a trip needs its start. Permission is requested then, not before.
@MainActor
final class SpoofLocator: NSObject, CLLocationManagerDelegate {
    private lazy var manager: CLLocationManager = {
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        return m
    }()
    private var waiting: [CheckedContinuation<Result<CLLocationCoordinate2D, SpoofTripError>, Never>] = []
    private(set) var last: CLLocationCoordinate2D?

    func current() async -> Result<CLLocationCoordinate2D, SpoofTripError> {
        await withCheckedContinuation { c in
            waiting.append(c)
            ask()
        }
    }

    private func ask() {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            finish(.failure(SpoofTripError(message: "SakuApps can't see where your iPhone is. Choose a start above, or allow Location for SakuApps in Settings.")))
        default:
            if manager.accuracyAuthorization == .reducedAccuracy {
                finish(.failure(SpoofTripError(message: "Precise Location is off for SakuApps, so the start would be miles off. Choose a start above, or turn it on in Settings.")))
            } else {
                manager.requestLocation()
            }
        }
    }

    private func finish(_ r: Result<CLLocationCoordinate2D, SpoofTripError>) {
        let w = waiting
        waiting = []
        for c in w { c.resume(returning: r) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if self.manager.authorizationStatus != .notDetermined { self.ask() } }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        Task { @MainActor in self.last = c; self.finish(.success(c)) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            self.finish(.failure(SpoofTripError(message: "Your iPhone could not tell where it is. Choose a start above.")))
        }
    }
}
