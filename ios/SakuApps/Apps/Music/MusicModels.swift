import Foundation

// Wire models for ~/sakumusic (Deezer-backed "spotify" routes). Times are epoch SECONDS (floats).
// Everything optional that the server ever omits; ids that arrive as Int or String decode through FlexID.

struct FlexID: Decodable, Hashable {
    let value: String
    init(_ v: String) { value = v }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let s = try? c.decode(String.self) { value = s }
        else if let i = try? c.decode(Int.self) { value = String(i) }
        else if let f = try? c.decode(Double.self) { value = String(Int(f)) }
        else { throw DecodingError.typeMismatch(String.self, .init(codingPath: d.codingPath, debugDescription: "id")) }
    }
}

struct MImage: Decodable, Hashable { let url: String? }

struct MArtistRef: Decodable, Hashable {
    let id: FlexID?
    let name: String?
    /// Routes need "dz_artist_<n>"; some responses give the bare number.
    var routeId: String? {
        guard let v = id?.value, !v.isEmpty else { return nil }
        return Int(v) != nil ? "dz_artist_\(v)" : v
    }
}

struct MAlbumRef: Decodable, Hashable { let id: FlexID?; let name: String?; let images: [MImage]? }
struct MISRC: Decodable, Hashable { let isrc: String? }

struct MTrack: Decodable, Identifiable, Hashable {
    let id: String
    let name: String?
    let title: String?
    let artists: [MArtistRef]?
    let album: MAlbumRef?
    let duration_ms: Int?
    let explicit: Bool?
    let external_ids: MISRC?
    let preview_url: String?
    let track_number: Int?
    let inLibrary: Bool?
    let inHistory: Bool?
    let _via: String?

    var displayTitle: String { name ?? title ?? "Untitled" }
    var artistLine: String { (artists ?? []).compactMap(\.name).filter { !$0.isEmpty }.joined(separator: ", ") }
    var art: URL? { album?.images?.first?.url.flatMap(URL.init(string:)) }
    var owned: Bool { inLibrary == true || inHistory == true }

    /// Same track with the album filled in (album tracks arrive without one).
    func with(album a: MAlbum) -> MTrack {
        MTrack(id: id, name: name, title: title, artists: artists,
               album: MAlbumRef(id: FlexID(a.id), name: a.name, images: a.images),
               duration_ms: duration_ms, explicit: explicit, external_ids: external_ids, preview_url: preview_url,
               track_number: track_number, inLibrary: inLibrary, inHistory: inHistory, _via: _via)
    }
}

struct MAlbumSummary: Decodable, Identifiable, Hashable {
    let id: String
    let name: String?
    let artists: [MArtistRef]?
    let images: [MImage]?
    let record_type: String?
    let album_group: String?
    let release_date: String?
    let inLibrary: Bool?
    let fullyOwned: Bool?
    let partiallyOwned: Bool?
    let _artist: String?
    let _daysAgo: Int?
    let _new: Bool?
    let _tracked: Bool?

    var art: URL? { (images?.count ?? 0) > 1 ? images?[1].url.flatMap(URL.init(string:)) : images?.first?.url.flatMap(URL.init(string:)) }
    var artistLine: String { _artist ?? (artists ?? []).compactMap(\.name).filter { !$0.isEmpty }.joined(separator: ", ") }
    var year: String? { release_date.flatMap { $0.count >= 4 ? String($0.prefix(4)) : nil } }
}

struct MAlbum: Decodable, Identifiable {
    struct Items: Decodable { let items: [MTrack] }
    let id: String
    let name: String?
    let release_date: String?
    let artists: [MArtistRef]?
    let images: [MImage]?
    let total_tracks: Int?
    let ownedTracks: Int?
    let fullyOwned: Bool?
    let tracks: Items?
    var art: URL? { images?.first?.url.flatMap(URL.init(string:)) }
}

struct MArtist: Decodable, Identifiable, Hashable {
    struct Followers: Decodable, Hashable { let total: Int? }
    let id: String
    let name: String?
    let followers: Followers?
    let images: [MImage]?
    var image: URL? { images?.first?.url.flatMap(URL.init(string:)) }
}

struct MArtistPage: Decodable {
    let artist: MArtist
    let top_tracks: [MTrack]?
    let albums: [MAlbumSummary]?
    let related_artists: [MArtist]?
}

struct MSearch: Decodable {
    struct T: Decodable { let items: [MTrack] }
    struct A: Decodable { let items: [MAlbumSummary] }
    struct R: Decodable { let items: [MArtist] }
    let tracks: T?
    let albums: A?
    let artists: R?
}

struct MGenre: Decodable { let match: Bool; let genre: String?; let total: Int?; let tracks: [MTrack]? }

struct MFeed: Decodable {
    struct YourArtist: Decodable, Identifiable, Hashable { let id: String; let name: String?; let image: String?; let owned: Bool?; let tracked: Bool? }
    struct Shelf: Decodable, Identifiable { let title: String; let seed: String?; let seedId: String?; let items: [MTrack]; var id: String { title } }
    let yourArtists: [YourArtist]?
    let hero: [MAlbumSummary]?
    let releaseRadar: [MAlbumSummary]?
    let discoveryShelves: [Shelf]?
}

struct MArtistMark: Decodable, Identifiable { let id: Int; let artist_id: String; let name: String?; let image_url: String? }

// MARK: downloads

struct MQueueRow: Decodable, Identifiable, Equatable {
    let id: Int
    let spotify_id: String?
    let artist: String?
    let title: String?
    let album: String?
    let album_art_url: String?
    var status: String
    var progress: Double?
    var error: String?
    let created_at: Double?
    let completed_at: Double?
    let batch_id: String?
    let file_size: Int?
    let playlist_name: String?
    let track_number: Int?
    let duration_ms: Int?
    /// Live-only (from the queue event stream): the step the worker is on and the file format it got.
    var step: String?
    var fmt: String?
}

struct MActivity: Decodable, Equatable {
    struct Batch: Decodable, Equatable { let total: Int?; let fetched: Int?; let elapsed: Double? }
    struct Tiers: Decodable, Equatable { let soulseek: Bool?; let tidal: Bool?; let ytdlp: Bool? }
    let phase: String?
    let paused: String?
    let soulseek: Batch?
    let tiers: Tiers?
}

struct MHistoryRow: Decodable, Identifiable {
    let id: Int
    let artist: String?
    let title: String?
    let album: String?
    let album_art_url: String?
    let file_path: String?
    let file_size: Int?
    let status: String?
    let completed_at: Double?
}

struct MLibraryStats: Decodable { let tracks: Int?; let albums: Int?; let artists: Int?; let storageBytes: Double? }

struct MHealth: Decodable {
    struct Worker: Decodable { let alive: Bool?; let busy: String?; let paused: String? }
    struct Queue: Decodable { let depth: Int?; let pending: Int?; let downloading: Int?; let failed: Int?; let held: Int? }
    let worker: Worker?
    let queue: Queue?
    let last_success_at: Double?
}

// MARK: review

struct MReviewItem: Decodable, Identifiable, Equatable {
    let id: Int
    let artist: String?
    let title: String?
    let album: String?
    let source: String?
    let kind: String?
    let reason: String?
    let status: String?
    let created_at: Double?
    let resolved_at: Double?
}
struct MReviewList: Decodable {
    struct Counts: Decodable { let open: Int?; let kept: Int?; let replaced: Int?; let removed: Int? }
    let items: [MReviewItem]
    let counts: Counts?
}

struct MOption: Decodable, Identifiable, Equatable {
    struct Gate: Decodable, Equatable { let kind: String?; let why: String? }
    let id: String
    let source: String?
    let label: String?
    let sublabel: String?
    let format: String?
    let lossless: Bool?
    let kbps: Int?
    let size: Int?
    let duration: Double?
    let explicit: Bool?
    let hint: Int?
    let note: String?
    let reference: Bool?
    let state: String?
    let error: String?
    let gate: Gate?
    let quality: String?

    enum Verdict { case good, bad, maybe, neutral }
    var verdict: (String, Verdict) {
        if reference == true || source == "reference" { return ("Official explicit clip", .good) }
        switch gate?.kind {
        case "proven": return ("Proven explicit", .good)
        case "censored": return ("Censored", .bad)
        case "clean-cut": return ("Clean edit", .bad)
        default: break
        }
        if source == "tidal", let e = explicit { return e ? ("Tidal: explicit", .good) : ("Tidal: clean", .bad) }
        if hint == 1 { return ("Labelled explicit by uploader", .maybe) }
        if gate?.kind == "unverified" { return ("Unverified", .maybe) }
        return ("Not checked yet", .neutral)
    }
}

struct MJob: Decodable, Equatable {
    let state: String?
    let step: String?
    let error: String?
    let choose: String?
    let choose_error: String?
}
struct MCheckpoint: Decodable, Hashable { let t: Double; let line: String?; let words: [String]? }
struct MReviewDetail: Decodable {
    let item: MReviewItem
    let options: [MOption]
    let job: MJob?
    let checkpoints: [MCheckpoint]?
}

// MARK: duplicates

struct MCopy: Decodable, Identifiable, Equatable {
    struct PL: Decodable, Equatable { let title: String?; let pos: Int? }
    let id: String
    let rel: String?
    let artist_dir: String?
    let album_dir: String?
    let file: String?
    let title: String?
    let plex_title: String?
    let quality: String?
    let lossless: Bool?
    let size: Int?
    let duration: Double?
    let explicit: Bool?
    let playlists: [PL]?
}
struct MFinding: Decodable, Identifiable, Equatable {
    let id: String
    let kind: String
    let title: String?
    let artist: String?
    let conf: String?
    let score: Double?
    let keeper: String?
    let why: [String]?
    let offsets: [String: Double]?
    let extras_in_playlists: Bool?
    let copies: [MCopy]

    var mergeable: Bool { ["duplicate", "label", "explicit", "listen", "name_clash"].contains(kind) }
}
struct MDupes: Decodable {
    struct Status: Decodable, Equatable {
        let phase: String?; let done: Int?; let total: Int?; let error: String?; let last_scan: Double?
        var scanning: Bool { !["idle", "done", "error", nil].contains(phase) }
    }
    let files: Int?
    let full_audio: Bool?
    let finished: Double?
    let groups: [MFinding]?
    let pairs: [MFinding]?
    let status: Status?
}
struct MUndo: Decodable, Identifiable {
    let ts: Double
    let path: String?
    let slots: [AnyDecodable]?
    var id: Double { ts }
    var shortPath: String { path.map { $0.components(separatedBy: "/Music/").last ?? $0 } ?? "" }
}
/// Accepts any JSON value (used only to count array entries).
struct AnyDecodable: Decodable { init(from d: Decoder) throws {} }

enum MFmt {
    static func duration(ms: Int?) -> String {
        guard let ms else { return "" }
        let s = ms / 1000
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func seconds(_ t: Double) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func ago(_ ts: Double?) -> String {
        guard let ts else { return "" }
        let now = Demo.isOn ? Demo.fixedNow.timeIntervalSince1970 : Date().timeIntervalSince1970
        let d = max(0, now - ts)
        if d < 90 { return "just now" }
        if d < 3600 { return "\(Int(d / 60)) min ago" }
        if d < 86400 { return "\(Int(d / 3600)) h ago" }
        return "\(Int(d / 86400)) d ago"
    }
    static func bytes(_ n: Int?) -> String {
        guard let n else { return "" }
        let f = ByteCountFormatter(); f.countStyle = .file
        return f.string(fromByteCount: Int64(n))
    }
    static func followers(_ n: Int?) -> String {
        guard let n else { return "" }
        if n >= 1_000_000 { return String(format: "%.1fM followers", Double(n) / 1_000_000) }
        if n >= 1_000 { return String(format: "%.0fK followers", Double(n) / 1_000) }
        return "\(n) followers"
    }
}
