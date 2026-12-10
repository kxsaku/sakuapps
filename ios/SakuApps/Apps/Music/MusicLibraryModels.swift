import Foundation

// Wire models for the Plex-side of ~/sakumusic: library browsing, playlists, live playlist trackers,
// the library-wide lyrics manager, and Explore's browse-by-genre. Plex ids arrive as strings or numbers,
// so every key goes through FlexID. Plex thumbs are server-relative ("/api/plex/thumb/...").

// MARK: library

struct MPlexTrack: Decodable, Identifiable, Hashable {
    let ratingKey: FlexID?
    let playlistItemID: FlexID?
    let title: String?
    let artist: String?
    let album: String?
    let duration: Int?
    let thumb: String?
    let addedAt: Double?
    let index: Int?
    let year: Int?
    var id: String { playlistItemID?.value ?? ratingKey?.value ?? "\(title ?? "")|\(artist ?? "")" }
    var key: String { ratingKey?.value ?? "" }
    var itemId: String { playlistItemID?.value ?? "" }
}

struct MPlexAlbum: Decodable, Identifiable, Hashable {
    let ratingKey: FlexID?
    let title: String?
    let artist: String?
    let year: Int?
    let thumb: String?
    let addedAt: Double?
    let leafCount: Int?
    var id: String { ratingKey?.value ?? "\(title ?? "")|\(artist ?? "")" }
}

struct MPlexArtist: Decodable, Identifiable, Hashable {
    let ratingKey: FlexID?
    let title: String?
    let thumb: String?
    var id: String { ratingKey?.value ?? (title ?? "") }
}

struct MPlexAlbumDetail: Decodable {
    struct Track: Decodable, Identifiable {
        let ratingKey: FlexID?
        let title: String?
        let artist: String?
        let duration: Int?
        let index: Int?
        let codec: String?
        let size: Int?
        var id: String { ratingKey?.value ?? "\(index ?? 0)|\(title ?? "")" }
    }
    let title: String?
    let artist: String?
    let year: Int?
    let thumb: String?
    let tracks: [Track]?
}

struct MTrackPage: Decodable { let tracks: [MPlexTrack]?; let total: Int? }
struct MAlbumPage: Decodable { let albums: [MPlexAlbum]?; let total: Int? }
struct MArtistListPage: Decodable { let artists: [MPlexArtist]?; let total: Int? }

// MARK: playlists

struct MPlaylist: Decodable, Identifiable, Hashable {
    let ratingKey: FlexID
    let title: String?
    let leafCount: Int?
    let duration: Int?
    let thumb: String?
    let addedAt: Double?
    let lastMergedAt: Double?
    var id: String { ratingKey.value }
    var key: String { ratingKey.value }
    var count: Int { leafCount ?? 0 }
}

struct MSpotifyPreview: Decodable {
    struct Track: Decodable { let title: String?; let artist: String?; let inLibrary: Bool? }
    let name: String?
    let image: String?
    let total: Int?
    let truncated: Bool?
    let inLibrary: Int?
    let toDownload: Int?
    let tracks: [Track]?
}

struct MSyncResult: Decodable { let playlist: String?; let queued: Int?; let total: Int?; let alreadyOwned: Int? }

struct MMergeResult: Decodable { let added: Int?; let skipped: Int?; let deletedSource: Bool? }

// MARK: live playlist trackers

/// Any JSON object key (used to read the tracker activity log, whose keys are the change kinds).
struct MDynKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

struct MTrackerLog: Decodable {
    let ts: Double
    let lists: [String: [String]]
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: MDynKey.self)
        var ts = 0.0
        var lists: [String: [String]] = [:]
        for k in c.allKeys {
            if k.stringValue == "ts" { ts = (try? c.decode(Double.self, forKey: k)) ?? 0 }
            else if let v = try? c.decode([String].self, forKey: k) { lists[k.stringValue] = v }
        }
        self.ts = ts
        self.lists = lists
    }
}

struct MTracker: Decodable, Identifiable {
    struct Counts: Decodable {
        let added: Int?; let pending: Int?; let failed: Int?; let removed: Int?; let gone: Int?; let existing: Int?
    }
    struct Item: Decodable, Identifiable {
        let spotifyId: String?
        let artist: String?
        let title: String?
        let origin: String?
        let state: String?
        let firstSeen: Double?
        let addedAt: Double?
        let goneSince: Double?
        var id: String { spotifyId ?? "\(artist ?? "")|\(title ?? "")" }
    }
    let id: Int
    let name: String?
    let image: String?
    let plexKey: FlexID?
    let targetKind: String?
    let status: String
    let addMode: String?
    let removeMode: String?
    let removeAfterDays: Int?
    let maxSize: Int?
    let intervalHours: Double?
    let truncated: Bool?
    let lastChecked: Double?
    let nextCheck: Double?
    let lastError: String?
    let counts: Counts?
    let items: [Item]?
    let log: [MTrackerLog]?

    var settings: MTrackerSettings {
        MTrackerSettings(addMode: addMode ?? "download", removeMode: removeMode ?? "keep",
                         removeAfterDays: removeAfterDays ?? 7, maxSize: maxSize ?? 0,
                         intervalHours: Int((intervalHours ?? 6).rounded()), initialMode: "all")
    }
}

/// Behaviour settings shared by "start tracking" and "edit settings". Defaults mirror the backend (db.py).
struct MTrackerSettings: Equatable {
    var addMode = "download"
    var removeMode = "keep"
    var removeAfterDays = 7
    var maxSize = 0
    var intervalHours = 6
    var initialMode = "all"

    func body(includeInitial: Bool) -> [String: Any] {
        var b: [String: Any] = ["addMode": addMode, "removeMode": removeMode, "removeAfterDays": removeAfterDays,
                                "maxSize": maxSize, "intervalHours": intervalHours]
        if includeInitial { b["initialMode"] = initialMode }
        return b
    }
}

struct MOrigins: Decodable {
    struct Auto: Decodable { let tracker: String?; let trackerId: Int?; let addedAt: Double?; let goneSince: Double? }
    let trackers: [MTracker]?
    let auto: [String: Auto]?
}

struct MReaderHealth: Decodable { let state: String? }

// MARK: lyrics

struct MLyricsScan: Decodable {
    struct Coverage: Decodable {
        let total: Int?
        let withLyrics: Int?
        let missing: [MPlexTrack]?
        let missingCount: Int?
        let blacklisted: Int?
        let scanned_at: Double?
    }
    let running: Bool?
    let fresh: Bool?
    let error: String?
    let data: Coverage?
}

struct MLyricsJob: Decodable, Equatable {
    struct Result: Decodable, Equatable, Hashable { let artist: String?; let title: String?; let status: String?; let reason: String? }
    let running: Bool?
    let status: String?
    let total: Int?
    let done: Int?
    let summary: [String: Int]?
    let results: [Result]?
    let label: String?
    var isRunning: Bool { running == true }
}

struct MLyricsBlacklisted: Decodable, Identifiable {
    let rating_key: FlexID
    let artist: String?
    let title: String?
    var id: String { rating_key.value }
}

struct MTrackLyrics: Decodable { let synced: String?; let plain: String? }

// MARK: explore: browse by genre

struct MGenreList: Decodable { let genres: [String]? }
struct MGenreData: Decodable { let genre: String?; let chartTracks: [MTrack]?; let chartAlbums: [MAlbumSummary]? }

// MARK: formatting

enum MFmt2 {
    /// Same wording as the website's relTime() for release-radar ages.
    static func relDays(_ days: Int?) -> String {
        guard let days else { return "" }
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        if days < 7 { return "\(days)d ago" }
        if days < 30 { return "\(days / 7)w ago" }
        if days < 365 { return "\(days / 30)mo ago" }
        return "\(days / 365)y ago"
    }

    /// Past and future ("in 3 h"), like the website's ago() for tracker check times.
    static func agoOrIn(_ ts: Double?) -> String {
        guard let ts, ts > 0 else { return "never" }
        let now = Demo.isOn ? Demo.fixedNow.timeIntervalSince1970 : Date().timeIntervalSince1970
        let s = (now - ts).rounded()
        if s < 0 {
            let f = -s
            if f < 3600 { return "in \(max(1, Int((f / 60).rounded()))) min" }
            if f < 86400 { return "in \(Int((f / 3600).rounded())) h" }
            return "in \(Int((f / 86400).rounded())) d"
        }
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int((s / 60).rounded())) min ago" }
        if s < 86400 { return "\(Int((s / 3600).rounded())) h ago" }
        return "\(Int((s / 86400).rounded())) d ago"
    }

    /// "3h 12m" / "47m" for playlist lengths.
    static func hoursMinutes(ms: Int?) -> String {
        guard let ms, ms > 0 else { return "" }
        let h = ms / 3_600_000, m = (ms % 3_600_000) / 60_000
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }

    /// Binary MB/GB like the website's Plex album sheet.
    static func size(_ bytes: Int?) -> String {
        guard let b = bytes, b > 0 else { return "" }
        let mb = Double(b) / 1_048_576
        return mb >= 1000 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.1f MB", mb)
    }

    /// Decimal GB/TB like the website's storage gauge.
    static func storage(_ bytes: Double?) -> (String, String)? {
        guard let b = bytes, b > 0 else { return nil }
        let gb = b / 1e9
        if gb >= 1000 { return (String(format: "%.2f", gb / 1000), "TB") }
        return (String(format: gb >= 100 ? "%.1f" : "%.2f", gb), "GB")
    }

    static func titleCase(_ s: String) -> String {
        s.replacingOccurrences(of: "-", with: " ").split(separator: " ").map { w in
            w.prefix(1).uppercased() + w.dropFirst()
        }.joined(separator: " ")
    }

    static func shortDate(_ ts: Double) -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, h:mm a"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }
}
