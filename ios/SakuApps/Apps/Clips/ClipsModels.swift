import Foundation

// SakuClips wire types. Times are UNIX seconds (floats). Some SQL booleans arrive as 0/1, so flags use FlexBool.

struct FlexBool: Decodable, Hashable {
    let value: Bool
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else { value = false }
    }
}

struct CEvent: Decodable, Identifiable, Hashable {
    let id: Int
    let at: Double
    let level: String?
    let stage: String?
    let ref: String?
    let message: String?
}

struct COverview: Decodable {
    struct Actions: Decodable { let held: Int? }
    struct Current: Decodable { let id: Int?; let title: String?; let status: String? }
    struct Pipeline: Decodable { let queued: Int?; let current: Current?; let rendering: Int?; let scheduled: Int? }
    struct Numbers: Decodable { let posted_24h: Int?; let posted_7d: Int?; let views_total: Int?; let clips_made_7d: Int? }
    struct Health: Decodable {
        let worker: Bool?; let worker_age: Double?; let ai: Bool?; let disk_free_gb: Double?; let paused: Bool?
    }
    let actions: Actions?
    let pipeline: Pipeline?
    let numbers: Numbers?
    let health: Health?
    let events: [CEvent]?
}

struct CPulse: Decodable { let stamp: String }

struct CViews: Decodable {
    struct Point: Decodable, Hashable { let t: Double; let v: Int }
    struct Top: Decodable, Hashable { let platform: String?; let url: String?; let views: Int?; let clip_id: Int?; let title: String?; let gain: Int? }
    let range: String?
    let series: [Point]
    let platforms: [String: [Int]]?
    let total: Int?
    let gain: Int?
    let top: [Top]?
    let tracked_posts: Int?
    let checked_at: Double?
}

struct CPosted: Decodable {
    struct Post: Decodable, Identifiable, Hashable {
        let id: Int; let platform: String?; let url: String?; let posted_at: Double?; let views: Int?; let likes: Int?
        let comments: Int?; let clip_id: Int?; let title: String?; let hook_text: String?
    }
    struct Totals: Decodable, Hashable { let count: Int?; let views: Int?; let likes: Int?; let comments: Int? }
    let posts: [Post]
    let platforms: [String: Totals]?
}

struct CPostRef: Decodable, Hashable {
    let id: Int?; let platform: String?; let status: String?; let url: String?; let views: Int?
    let scheduled_at: Double?; let posted_at: Double?; let error: String?
}

struct CClip: Decodable, Identifiable, Hashable {
    let id: Int
    let hook_text: String?
    let title: String?
    let caption: String?
    let hashtags: [String]?
    let status: String?
    let status_note: String?
    let duration: Double?
    let created_at: Double?
    let updated_at: Double?
    let has_video: FlexBool?
    let source_title: String?
    let source_url: String?
    let reason: String?
    let keep_note: String?
    let posts: [CPostRef]?
    var heading: String { [title, hook_text].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Clip \(id)" }
}

struct CClipText: Decodable {
    struct P: Decodable, Hashable { let platform: String?; let status: String?; let caption: String? }
    let id: Int
    let hook_text: String?
    let title: String?
    let caption: String?
    let hashtags: [String]?
    let posts: [P]?
}

struct CAuto: Decodable, Equatable {
    let on: Bool
    let times: [String]
    let days: [Int]
    let platforms: [String: Bool]
    let connected: [String: Bool]
    let next: Double?
    let tz: String?
}

struct CQueue: Decodable {
    struct Queued: Decodable, Identifiable, Hashable {
        let id: Int; let hook_text: String?; let title: String?; let duration: Double?; let at: Double?; let platforms: [String]?
        var heading: String { [title, hook_text].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Clip \(id)" }
    }
    struct Timed: Decodable, Hashable {
        let clip_id: Int; let title: String?; let platforms: [String]?; let errors: [String]?; let at: Double?; let bounce: Bool?
    }
    struct Recent: Decodable, Identifiable, Hashable {
        let id: Int; let platform: String?; let url: String?; let posted_at: Double?; let views: Int?; let hook_text: String?; let clip_id: Int?
    }
    let queued: [Queued]
    let sending: [Timed]
    let scheduled: [Timed]
    let auto: CAuto
    let recent: [Recent]
    let now: Double?
}

struct CRequest: Decodable, Identifiable, Hashable {
    struct Video: Decodable, Hashable {
        let title: String?; let channel: String?; let url: String?; let thumb: String?; let duration: Double?; let platform: String?; let views: Int?
    }
    struct Proposal: Decodable, Hashable {
        let video: Video?; let start: Double?; let end: Double?; let length: Double?; let confidence: String?
        let summary: String?; let quote: String?; let why_video: String?; let why_moment: String?
    }
    struct Alt: Decodable, Hashable { let platform: String?; let title: String?; let channel: String?; let url: String? }
    struct Result: Decodable, Hashable { let proposal: Proposal?; let alternatives: [Alt]? }
    struct ClipRef: Decodable, Hashable { let id: Int; let status: String?; let hook_text: String? }
    let id: Int
    let at: Double?
    let text: String?
    let url: String?
    let status: String
    let stage: String?
    let error: String?
    let wave_id: Int?
    let result: Result?
    let clip: ClipRef?
    let source_status: String?
}

struct CDirection: Decodable, Identifiable, Hashable {
    struct Actions: Decodable, Hashable { let changed: [String]?; let needs_developer: String? }
    let id: Int
    let at: Double?
    let text: String
    let status: String
    let reply: String?
    let actions: Actions?
}

struct CWorks: Decodable {
    struct Item: Decodable, Hashable { let name: String; let n: Int?; let score: Double?; let x: Double?; let views: Double? }
    struct Perf: Decodable {
        let n: Int?
        let winners: [Item]?
        let duds: [Item]?
        let zero: Int?
        let alloc: [String: Double]?
        let kinds: [String: [Item]]?
    }
    struct Wave: Decodable, Identifiable, Hashable {
        let id: Int; let title: String?; let summary: String?; let magnitude: Double?; let status: String?
        let first_seen: Double?; let last_seen: Double?
    }
    struct Breaking: Decodable { let waves: [Wave]? }
    let perf: Perf?
    let drives_mix: Bool?
    let breaking: Breaking?
}

struct CSource: Decodable, Identifiable, Hashable {
    let id: Int; let title: String?; let status: String?; let url: String?; let at: Double?; let lane: String?; let views: Int?
}

struct CPipelineList: Decodable { let kind: String?; let items: [CSource]? }

struct CCreator: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let url: String?
    let kind: String?
    let status: String?
    let sources: Int?
    let views: Int?
}

struct CSourceRow: Decodable, Identifiable, Hashable {
    let id: Int
    let kind: String?
    let url: String?
    let title: String?
    let status: String?
    let stage_error: String?
    let duration: Double?
    let created_at: Double?
    let updated_at: Double?
    let creator: String?
    let clips: Int?
}

struct CBounce: Decodable {
    struct Post: Decodable, Identifiable, Hashable {
        let id: Int; let username: String?; let caption: String?; let thumb: String?; let permalink: String?
        let views: Int?; let likes: Int?; let outlier: Double?; let status: String?; let kind: String?
        let posted_at: Double?; let best: Bool?; let post_state: String?; let post_at: Double?; let dup: String?
    }
    struct Account: Decodable, Identifiable, Hashable {
        let id: Int; let username: String?; let followers: Int?; let normal_views: Double?; let status: String?
        let credit: FlexBool?; let error: String?
    }
    struct Auto: Decodable, Equatable { let on: Bool; let window: Int?; let per_day: Int? }
    struct Upcoming: Decodable, Identifiable, Hashable {
        let id: Int; let auto_at: Double?; let status: String?; let username: String?; let thumb: String?
    }
    let posts: [Post]
    let accounts: [Account]
    let auto: Auto?
    let upcoming: [Upcoming]?
    let busy: Bool?
    let reader_ok_at: Double?
}

struct CAccounts: Decodable {
    struct YT: Decodable { let configured: Bool?; let connected: Bool?; let can_edit: Bool? }
    struct IG: Decodable { let configured: Bool?; let connected: Bool?; let username: String?; let page: String? }
    struct FB: Decodable { let connected: Bool?; let page: String?; let missing: [String]? }
    let youtube: YT?
    let instagram: IG?
    let facebook: FB?
}

struct CTaste: Decodable { let notes: String? }

enum CFmt {
    static func n(_ v: Int?) -> String {
        guard let v else { return "–" }
        if v >= 1_000_000 { return String(format: "%.1fM", Double(v) / 1_000_000) }
        if v >= 10_000 { return String(format: "%.0fK", Double(v) / 1000) }
        if v >= 1000 { return String(format: "%.1fK", Double(v) / 1000) }
        return String(v)
    }
    static func ago(_ t: Double?) -> String {
        guard let t else { return "" }
        let s = (Demo.isOn ? Demo.fixedNow : Date()).timeIntervalSince1970 - t
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86400 { return "\(Int(s / 3600)) h ago" }
        return "\(Int(s / 86400)) d ago"
    }
    static let pt: TimeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    static func when(_ t: Double?) -> String {
        guard let t else { return "" }
        let d = Date(timeIntervalSince1970: t)
        let f = DateFormatter(); f.timeZone = .current
        f.dateFormat = Calendar.current.isDateInToday(d) ? "h:mm a" : (Calendar.current.isDateInTomorrow(d) ? "'Tomorrow' h:mm a" : "EEE h:mm a")
        return f.string(from: d)
    }
    static func dur(_ s: Double?) -> String {
        guard let s, s > 0 else { return "" }
        return s >= 60 ? String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) : "\(Int(s.rounded())) s"
    }
    static func platform(_ p: String?) -> String {
        switch p { case "youtube": return "YouTube"; case "instagram": return "Instagram"; case "facebook": return "Facebook"; default: return p?.capitalized ?? "" }
    }
}
