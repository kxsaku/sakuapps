import CoreLocation
import MapKit
import SwiftUI

/// Place search on the phone, with Apple MapKit only (MKLocalSearchCompleter as you type, MKLocalSearch to resolve
/// a pick) and Apple reverse geocoding for dropped pins. No other outside service. Demo mode answers from
/// SpoofDemo so screenshots are deterministic.
@MainActor
final class SpoofSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    struct Suggestion: Identifiable, Equatable {
        let id: String
        let title: String
        let subtitle: String
        fileprivate let completion: MKLocalSearchCompletion?
        fileprivate let demo: (lat: Double, lon: Double)?
        static func == (a: Suggestion, b: Suggestion) -> Bool { a.id == b.id }
    }

    @Published var query = "" { didSet { if query != oldValue { update() } } }
    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var searching = false
    @Published private(set) var failed: String?

    private let completer = MKLocalSearchCompleter()
    private let geocoder = CLGeocoder()
    private var geocodeTask: Task<Void, Never>?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    /// Bias suggestions to what is on screen.
    func bias(to region: MKCoordinateRegion) { completer.region = region }

    private func update() {
        failed = nil
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            completer.cancel()
            suggestions = []
            searching = false
            return
        }
        if Demo.isOn {
            suggestions = SpoofDemo.suggestions(q).map {
                Suggestion(id: $0.title, title: $0.title, subtitle: $0.subtitle, completion: nil, demo: ($0.lat, $0.lon))
            }
            return
        }
        searching = true
        completer.queryFragment = q
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let rows = completer.results.prefix(12).map {
            Suggestion(id: $0.title + "|" + $0.subtitle, title: $0.title, subtitle: $0.subtitle, completion: $0, demo: nil)
        }
        Task { @MainActor in
            self.searching = false
            if rows != self.suggestions { withAnimation(Motion.quick) { self.suggestions = Array(rows) } }
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.searching = false
            self.failed = "Search is not answering. Check the connection."
        }
    }

    /// The pick, resolved to a place (one MKLocalSearch).
    func resolve(_ s: Suggestion) async -> SpoofDraft? {
        if let d = s.demo { return SpoofDraft(lat: d.lat, lon: d.lon, label: s.title, subtitle: s.subtitle) }
        guard let c = s.completion else { return nil }
        let req = MKLocalSearch.Request(completion: c)
        guard let item = try? await MKLocalSearch(request: req).start().mapItems.first else {
            failed = "Could not find that place."
            return nil
        }
        let coord = item.placemark.coordinate
        let name = item.name ?? s.title
        let sub = s.subtitle.isEmpty ? Self.subtitle(item.placemark) : s.subtitle
        return SpoofDraft(lat: coord.latitude, lon: coord.longitude, label: name, subtitle: sub)
    }

    /// Names a dropped or dragged pin. Calls `done` with (label, subtitle); later calls cancel earlier ones.
    func name(_ lat: Double, _ lon: Double, done: @escaping (String, String) -> Void) {
        geocodeTask?.cancel()
        geocoder.cancelGeocode()
        if Demo.isOn { done("Dropped pin", String(format: "%.4f, %.4f", lat, lon)); return }
        geocodeTask = Task { [geocoder] in
            try? await Task.sleep(nanoseconds: 250_000_000)            // a quick drag-drop-drag names once
            guard !Task.isCancelled else { return }
            let marks = try? await geocoder.reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon))
            guard !Task.isCancelled else { return }
            guard let p = marks?.first else {
                done(String(format: "%.5f, %.5f", lat, lon), "")
                return
            }
            let title = p.areasOfInterest?.first ?? p.name ?? p.locality ?? String(format: "%.5f, %.5f", lat, lon)
            done(title, Self.subtitle(p, skipping: title))
        }
    }

    static func subtitle(_ p: CLPlacemark, skipping title: String? = nil) -> String {
        var parts: [String] = []
        for s in [p.thoroughfare.map { t in p.subThoroughfare.map { "\($0) \(t)" } ?? t }, p.locality,
                  p.administrativeArea, p.country] {
            if let s, !s.isEmpty, s != title, !parts.contains(s) { parts.append(s) }
        }
        return parts.prefix(3).joined(separator: ", ")
    }
}
