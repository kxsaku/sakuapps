import CoreLocation
import SwiftUI

// SpoofStatus and SpoofHealth live in Shared/SpoofStatus.swift (the widget decodes the same reply).

struct SpoofFavourite: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    let lat: Double
    let lon: Double
    var subtitle: String?
    var minutes: Int?
    var at: Double?
}

struct SpoofRecent: Codable, Identifiable, Equatable {
    let id: String
    let lat: Double
    let lon: Double
    let label: String
    var subtitle: String?
    var at: Double?
}

struct SpoofPlaces: Codable, Equatable {
    var favourites: [SpoofFavourite]
    var recents: [SpoofRecent]
    static let empty = SpoofPlaces(favourites: [], recents: [])
}

/// The place being prepared (dropped pin, search result, favourite or recent), not yet sent to the phone.
struct SpoofDraft: Equatable {
    var lat: Double
    var lon: Double
    var label: String
    var subtitle: String
    /// Reverse geocoding is still naming the pin.
    var resolving = false
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }

    var coordText: String { String(format: "%.5f, %.5f", lat, lon) }
}

/// How the phone should be placed: standing still, or travelling a real route at realistic speed.
enum SpoofMode: String, CaseIterable {
    case stay, drive, bike, walk
    var title: String {
        switch self { case .stay: return "Stay"; case .drive: return "Drive"; case .bike: return "Bike"; case .walk: return "Walk" }
    }
    /// "a driving route"
    var noun: String {
        switch self { case .stay: return ""; case .drive: return "driving"; case .bike: return "cycling"; case .walk: return "walking" }
    }
    /// "Start the drive"
    var trip: String {
        switch self { case .stay: return "stay"; case .drive: return "drive"; case .bike: return "ride"; case .walk: return "walk" }
    }
    /// "Driving to ..."
    var verb: String {
        switch self { case .stay: return "Staying"; case .drive: return "Driving"; case .bike: return "Riding"; case .walk: return "Walking" }
    }
    var moving: String { "On the way" }
}

enum SpoofDuration {
    static let choices = [15, 30, 60, 120, 240]
    static let standard = 30

    static func label(_ m: Int) -> String {
        if m < 60 { return "\(m) min" }
        if m % 60 == 0 { return "\(m / 60) h" }
        return "\(m / 60) h \(m % 60) min"
    }

    /// The nearest offered choice (favourites may carry any value 1...240).
    static func nearest(_ m: Int?) -> Int {
        guard let m else { return standard }
        return choices.min(by: { abs($0 - m) < abs($1 - m) }) ?? standard
    }
}

/// Words and colours for a running location's health.
extension SpoofHealth {
    var title: String {
        switch self {
        case .live: return "Holding"
        case .starting: return "Starting"
        case .stale, .reconnecting: return "Not holding"
        case .paused: return "Paused"
        }
    }

    var tone: Tone {
        switch self {
        case .live: return .ok
        case .starting: return .info
        case .stale, .reconnecting, .paused: return .warn
        }
    }

    func detail(acceptedAgo: Double?) -> String {
        switch self {
        case .live:
            guard let a = acceptedAgo else { return "Your iPhone is taking the location." }
            let s = max(0, Int(a.rounded()))
            return s < 5 ? "Your iPhone took it just now." : "Your iPhone took it \(s) s ago."
        case .starting: return "Waiting for your iPhone to take it. Keep it unlocked, on Wi-Fi."
        case .stale, .reconnecting:
            return "Your iPhone stopped taking it: locked, off Wi-Fi or Tailscale off. It keeps trying."
        case .paused: return "An app is installing on your iPhone. It carries on after the install."
        }
    }
}
