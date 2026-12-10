import Foundation

// SakuClips wire types. Times are UNIX seconds (floats). Some SQL booleans arrive as 0/1, so flags use FlexBool.
// Shapes that vary a lot (settings, Studio pitch/meta, QA reports, Idea results) use CJ, a plain JSON value.

/// A number the server may send as int, float or numeric string; anything else decodes as nil value.
struct FlexDouble: Decodable, Hashable {
    let value: Double?
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let v = try? c.decode(Double.self) { value = v }
        else if let s = try? c.decode(String.self) { value = Double(s) }
        else { value = nil }
    }
}

struct FlexBool: Decodable, Hashable {
    let value: Bool
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let i = try? c.decode(Int.self) { value = i != 0 }
        else { value = false }
    }
}

/// Any JSON value. Read with subscripts and the typed accessors; `any` turns it back into a JSONSerialization value.
enum CJ: Decodable, Hashable {
    case null
    case bool(Bool)
    case num(Double)
    case str(String)
    case arr([CJ])
    case obj([String: CJ])

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .num(n) }
        else if let s = try? c.decode(String.self) { self = .str(s) }
        else if let a = try? c.decode([CJ].self) { self = .arr(a) }
        else if let o = try? c.decode([String: CJ].self) { self = .obj(o) }
        else { self = .null }
    }

    subscript(_ k: String) -> CJ {
        if case .obj(let o) = self { return o[k] ?? .null }
        return .null
    }
    subscript(_ i: Int) -> CJ {
        if case .arr(let a) = self, i >= 0, i < a.count { return a[i] }
        return .null
    }
    var isNull: Bool { if case .null = self { return true }; return false }
    var string: String? {
        switch self {
        case .str(let s): return s
        case .num(let n): return n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        default: return nil
        }
    }
    var str: String { string ?? "" }
    var double: Double? {
        switch self {
        case .num(let n): return n
        case .str(let s): return Double(s)
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }
    var int: Int? { double.map { Int($0.rounded()) } }
    var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .num(let n): return n != 0
        default: return nil
        }
    }
    var truthy: Bool { bool ?? false }
    var array: [CJ] { if case .arr(let a) = self { return a }; return [] }
    var object: [String: CJ] { if case .obj(let o) = self { return o }; return [:] }
    var strings: [String] { array.compactMap { $0.string } }

    /// Back to Foundation types for a request body. Whole numbers go out as Int (Python keeps them ints).
    var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .num(let n): return n == n.rounded() && abs(n) < 1e15 ? Int(n) as Any : n as Any
        case .str(let s): return s
        case .arr(let a): return a.map { $0.any }
        case .obj(let o): return o.mapValues { $0.any }
        }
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
    struct Actions: Decodable {
        let review: Int?; let waiting_tap: Int?; let handoff: Int?; let submit: Int?; let held: Int?; let drafts: Int?
    }
    struct Current: Decodable { let id: Int?; let title: String?; let status: String? }
    struct Pipeline: Decodable { let queued: Int?; let current: Current?; let rendering: Int?; let scheduled: Int? }
    struct Numbers: Decodable {
        let posted_24h: Int?; let posted_7d: Int?; let views_total: Int?; let clips_made_7d: Int?
        let est_earnings: Double?; let actual_earnings: Double?
    }
    struct Health: Decodable {
        let worker: Bool?; let worker_age: Double?; let ai: Bool?; let disk_free_gb: Double?; let paused: Bool?
        let platforms: [String: Bool]?
    }
    let actions: Actions?
    let pipeline: Pipeline?
    let numbers: Numbers?
    let health: Health?
    let events: [CEvent]?
}

struct CPulse: Decodable { let stamp: String; let review: Int?; let post: Int?; let ui: Int? }

struct CViews: Decodable {
    struct Point: Decodable, Hashable { let t: Double; let v: Int }
    struct Top: Decodable, Hashable {
        let platform: String?; let url: String?; let views: Int?; let clip_id: Int?; let title: String?; let gain: Int?
        let posted_at: Double?
    }
    let range: String?
    let series: [Point]
    let platforms: [String: [Int]]?
    let total: Int?
    let gain: Int?
    let avg: Int?
    let top: [Top]?
    let tracked_posts: Int?
    let checked_at: Double?
}

struct CPosted: Decodable {
    struct Post: Decodable, Identifiable, Hashable {
        let id: Int; let platform: String?; let url: String?; let posted_at: Double?; let views: Int?; let likes: Int?
        let comments: Int?; let clip_id: Int?; let title: String?; let hook_text: String?; let duration: Double?
    }
    struct Totals: Decodable, Hashable { let count: Int?; let views: Int?; let likes: Int?; let comments: Int? }
    struct Day: Decodable, Hashable { let t: Double; let youtube: Int?; let instagram: Int?; let facebook: Int? }
    let posts: [Post]
    let platforms: [String: Totals]?
    let days: [Day]?
}

struct CEarnings: Decodable {
    struct Campaign: Decodable, Identifiable, Hashable {
        let id: Int; let name: String?; let marketplace: String?; let cpm: Double?; let status: String?
        let budget_used: Double?; let views: Int?; let estimate: Double?
    }
    struct Entry: Decodable, Identifiable, Hashable {
        let id: Int; let amount: Double?; let kind: String?; let at: Double?; let note: String?
        let campaign: String?; let source: String?
    }
    let campaigns: [Campaign]
    let earnings: [Entry]
}

struct CClipsMade: Decodable {
    struct Day: Decodable, Hashable { let t: Double; let posted: Int?; let review: Int?; let rejected: Int?; let other: Int? }
    let days: [Day]
    let kept: Int?
    let rejected: Int?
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
    let keep_score: FlexDouble?
    let posts: [CPostRef]?
    let clip_type: String?
    let variant: String?
    let campaign: String?
    let campaign_id: Int?
    let music: String?
    let transcript: String?
    let scores: CJ?
    let qa: CJ?
    let edit: CJ?
    var heading: String { [title, hook_text].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Clip \(id)" }
    /// Every QA note: technical, words and Claude's issues.
    var issues: [String] {
        guard let qa else { return [] }
        return qa["technical"].strings + qa["words"].strings + qa["claude"]["issues"].strings
    }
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

struct CTimeline: Decodable {
    let id: Int
    let start: Double?
    let end: Double?
    let duration: Double?
    let has_video: Bool?
    let fetching: Bool?
    let words: [[CJ]]?
    let title: String?
    let section: Bool?
    let max_len: Double?
}

struct CSong: Decodable, Identifiable, Hashable {
    let id: Int
    let title: String?
    let artist: String?
    let lists: [String: CJ]?
    let used: Int?
}

struct CMusic: Decodable {
    let songs: [CSong]
    let refreshed: Double?
    let on: Bool?
    let ig: Bool?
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

struct CBurst: Decodable, Equatable {
    let on: Bool?
    let clips: [Int]?
    let done: [Int]?
    let platforms: [String: Bool]?
    let gap: Double?
    let waiting: CJ?
    let next_at: Double?
}

struct CBurstPrefs: Decodable, Equatable {
    let youtube: Bool?; let instagram: Bool?; let facebook: Bool?; let gap: Int?
}

struct CBurstPreview: Decodable {
    struct Clip: Decodable, Identifiable, Hashable {
        let id: Int; let hook: String?; let title: String?; let duration: Double?; let texts: [String: String]?
        let eta: Double?; let paid: Bool?; let lane: String?
    }
    let clips: [Clip]
    let connected: [String: Bool]?
}

struct CQueue: Decodable {
    struct Queued: Decodable, Identifiable, Hashable {
        let id: Int; let hook_text: String?; let title: String?; let duration: Double?; let at: Double?; let platforms: [String]?
        let campaign_id: Int?
        var heading: String { [title, hook_text].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Clip \(id)" }
    }
    struct Timed: Decodable, Hashable {
        let clip_id: Int; let title: String?; let platforms: [String]?; let errors: [String]?; let at: Double?; let bounce: Bool?
    }
    struct Recent: Decodable, Identifiable, Hashable {
        let id: Int; let platform: String?; let url: String?; let posted_at: Double?; let views: Int?; let hook_text: String?; let clip_id: Int?
    }
    struct Submission: Decodable, Identifiable, Hashable {
        let id: Int; let campaign: String?; let platform: String?; let hook_text: String?; let deadline: Double?
        let post_url: String?; let campaign_url: String?; let status: String?
    }
    let queued: [Queued]
    let sending: [Timed]
    let scheduled: [Timed]
    let auto: CAuto
    let recent: [Recent]
    let now: Double?
    let tap: [CClip]?
    let submissions: [Submission]?
    let burst: CBurst?
    let burst_prefs: CBurstPrefs?
}

struct CRequest: Decodable, Identifiable, Hashable {
    struct Video: Decodable, Hashable {
        let title: String?; let channel: String?; let url: String?; let thumb: String?; let duration: Double?; let platform: String?
        let views: Int?; let at: Double?; let kind: String?
    }
    struct Proposal: Decodable, Hashable {
        let video: Video?; let start: Double?; let end: Double?; let length: Double?; let confidence: String?
        let summary: String?; let quote: String?; let why_video: String?; let why_moment: String?
    }
    struct Alt: Decodable, Hashable { let platform: String?; let title: String?; let channel: String?; let url: String?; let at: Double? }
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
    struct Item: Decodable, Hashable { let name: String; let n: Int?; let score: Double?; let x: Double?; let views: Double?; let dim: String? }
    struct PClip: Decodable, Hashable {
        struct Plat: Decodable, Hashable { let views: Int?; let url: String? }
        let clip_id: Int; let title: String?; let lane: String?; let channel: String?; let platforms: [String: Plat]?
        let score: Double?; let likes: Int?; let comments: Int?; let views: Int?
    }
    struct Base: Decodable, Hashable { let median_views: Int? }
    struct Perf: Decodable {
        let at: Double?
        let n: Int?
        let winners: [Item]?
        let duds: [Item]?
        let zero: Int?
        let alloc: [String: Double]?
        let caps: [String: Double]?
        let record: [String: [Int]]?
        let kinds: [String: [Item]]?
        let base: [String: Base]?
        let top: [PClip]?
        let bottom: [PClip]?
    }
    struct WaveClip: Decodable, Hashable { let id: Int; let status: String?; let hook_text: String? }
    struct WaveRequest: Decodable, Hashable { let id: Int; let status: String?; let error: String? }
    struct Wave: Decodable, Identifiable, Hashable {
        let id: Int; let title: String?; let summary: String?; let magnitude: Double?; let status: String?
        let first_seen: Double?; let last_seen: Double?
        let clips: [WaveClip]?; let requests: [WaveRequest]?
    }
    struct Breaking: Decodable {
        let waves: [Wave]?
        let checked: Double?
        let enabled: Bool?
        let autopost: Bool?
        let min: Double?
    }
    let perf: Perf?
    let drives_mix: Bool?
    let breaking: Breaking?
}

struct CSource: Decodable, Identifiable, Hashable {
    let id: Int; let title: String?; let status: String?; let url: String?; let at: Double?; let lane: String?; let views: Int?
    let status_note: String?; let source: String?; let duration: Double?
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
    let platform: String?
    let notes: String?
    let blocked_reason: String?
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
    let campaign: String?
    let clips: Int?
}

struct CBounce: Decodable {
    struct Post: Decodable, Identifiable, Hashable {
        let id: Int; let username: String?; let caption: String?; let thumb: String?; let permalink: String?
        let views: Int?; let likes: Int?; let comments: Int?; let outlier: Double?; let status: String?; let kind: String?
        let posted_at: Double?; let best: Bool?; let post_state: String?; let post_at: Double?; let post_url: String?
        let dup: String?; let error: String?
    }
    struct Account: Decodable, Identifiable, Hashable {
        let id: Int; let username: String?; let followers: Int?; let normal_views: Double?; let status: String?
        let credit: FlexBool?; let error: String?; let checked_at: Double?; let norms: CJ?
    }
    struct Auto: Decodable, Equatable { let on: Bool; let window: Int?; let per_day: Int? }
    struct Upcoming: Decodable, Identifiable, Hashable {
        let id: Int; let auto_at: Double?; let status: String?; let username: String?; let thumb: String?
        let kind: String?; let post_status: String?
    }
    let posts: [Post]
    let accounts: [Account]
    let auto: Auto?
    let upcoming: [Upcoming]?
    let busy: Bool?
    let reader_ok_at: Double?
    let min_x: Double?
    let lookback: [String: Int]?
    let cycle: CJ?
}

struct CReader: Decodable { let account: String?; let session: CJ?; let username: String?; let error: String? }

struct CAccounts: Decodable {
    struct YT: Decodable {
        let configured: Bool?; let connected: Bool?; let can_edit: Bool?; let channel: CJ?; let redirect: String?
    }
    struct IG: Decodable {
        let configured: Bool?; let connected: Bool?; let username: String?; let page: String?; let scopes: [String]?
    }
    struct FB: Decodable { let connected: Bool?; let page: String?; let missing: [String]?; let instagram_connected: Bool? }
    struct Keys: Decodable { let cloudflare: Bool?; let cloudflare_account: String?; let pexels: Bool?; let pixabay: Bool? }
    let youtube: YT?
    let instagram: IG?
    let facebook: FB?
    let keys: Keys?
}

struct CTaste: Decodable {
    struct Section: Decodable, Hashable { let key: String?; let label: String; let rules: [String] }
    struct Rule: Decodable, Hashable { let section: String?; let n: Int?; let text: String? }
    struct Comment: Decodable, Hashable {
        let at: Double?; let verdict: String?; let reason: String?; let hook: String?; let rule: Rule?; let pending: Bool?
    }
    struct Day: Decodable, Hashable { let day: String?; let kept: Int?; let rejected: Int? }
    struct Judge: Decodable {
        let accuracy: Double?; let keeps_kept: Double?; let rejects_caught: Double?; let n: Int?
        let live_accuracy: Double?; let live_n: Int?; let on: Bool?; let history: [Double?]?
    }
    let notes: String?
    let sections: [Section]?
    let verdicts: Int?
    let updated_at: Double?
    let pending: Bool?
    let comments: [Comment]?
    let days: [Day]?
    let judge: Judge?
}

struct CCampaign: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let marketplace: String?
    let cpm: Double?
    let budget_used: Double?
    let status: String?
    let url: String?
    let platforms: [String]?
    let reject_reason: String?
    let max_payout_per_clip: Double?
    let sources: Int?
    let clips: Int?
    let views: Int?
    let estimate: Double?
    let brief: CJ?
}

struct CStats: Decodable {
    struct Group: Decodable, Hashable { let k: String?; let posts: Int?; let views: Int?; let avg_views: Double? }
    struct Day: Decodable, Hashable { let d: String?; let posts: Int?; let views: Int? }
    struct Top: Decodable, Hashable {
        let platform: String?; let url: String?; let views: Int?; let hook_text: String?; let clip_type: String?; let clip_id: Int?
    }
    struct Earning: Decodable, Identifiable, Hashable { let id: Int; let at: Double?; let amount: Double?; let note: String? }
    let by_type: [Group]
    let by_platform: [Group]
    let by_variant: [Group]
    let series: [Day]
    let top: [Top]
    let earnings: [Earning]
}

enum CFmt {
    static func n(_ v: Int?) -> String {
        guard let v else { return "–" }
        if v >= 1_000_000 { return String(format: "%.1fM", Double(v) / 1_000_000) }
        if v >= 10_000 { return String(format: "%.0fK", Double(v) / 1000) }
        if v >= 1000 { return String(format: "%.1fK", Double(v) / 1000) }
        return String(v)
    }
    /// Full number with separators (the PWA's fmt()).
    static func full(_ v: Int?) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal
        return f.string(from: NSNumber(value: v ?? 0)) ?? String(v ?? 0)
    }
    static func money(_ v: Double?) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
        return "$" + (f.string(from: NSNumber(value: v ?? 0)) ?? String(format: "%.2f", v ?? 0))
    }
    static var now: Double { (Demo.isOn ? Demo.fixedNow : Date()).timeIntervalSince1970 }
    static func ago(_ t: Double?) -> String {
        guard let t else { return "" }
        let s = now - t
        if s < 0 { return "in " + span(-s) }
        if s < 60 { return "just now" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        if s < 86400 { return "\(Int(s / 3600)) h ago" }
        return "\(Int(s / 86400)) d ago"
    }
    static func span(_ s: Double) -> String {
        let a = abs(s)
        if a < 3600 { return "\(max(1, Int((a / 60).rounded()))) min" }
        if a < 86400 { return "\(Int((a / 3600).rounded())) h" }
        return "\(Int((a / 86400).rounded())) d"
    }
    static let pt: TimeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
    static func when(_ t: Double?) -> String {
        guard let t else { return "" }
        let d = Date(timeIntervalSince1970: t)
        let f = DateFormatter(); f.timeZone = .current
        f.dateFormat = Calendar.current.isDateInToday(d) ? "h:mm a" : (Calendar.current.isDateInTomorrow(d) ? "'Tomorrow' h:mm a" : "EEE h:mm a")
        return f.string(from: d)
    }
    /// "Today, 3:00 PM" / "Tomorrow, 9:00 AM" / "Wed, Dec 9, 3:00 PM" (the PWA's slotWhen()).
    static func slot(_ t: Double?) -> String {
        guard let t else { return "" }
        let d = Date(timeIntervalSince1970: t)
        let f = DateFormatter(); f.timeZone = .current
        let cal = Calendar.current
        let day: String
        if cal.isDateInToday(d) { day = "Today" }
        else if cal.isDateInTomorrow(d) { day = "Tomorrow" }
        else { f.dateFormat = "EEE, MMM d"; day = f.string(from: d) }
        f.dateFormat = "h:mm a"
        return "\(day), \(f.string(from: d))"
    }
    static func dateTime(_ t: Double?) -> String {
        guard let t else { return "" }
        let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short
        return f.string(from: Date(timeIntervalSince1970: t))
    }
    static func dur(_ s: Double?) -> String {
        guard let s, s > 0 else { return "" }
        return s >= 60 ? String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) : "\(Int(s.rounded())) s"
    }
    /// 1:02:03 / 4:05 (the PWA's fmtClock()).
    static func clock(_ s: Double?) -> String {
        let v = max(0, Int((s ?? 0).rounded()))
        let h = v / 3600, m = (v % 3600) / 60, x = v % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, x) : String(format: "%d:%02d", m, x)
    }
    /// 1:02:03.4 / 4:05.6 (the timeline editor's tfmt()).
    static func tenths(_ t: Double) -> String {
        let v = max(0, t)
        let h = Int(v) / 3600, m = (Int(v) % 3600) / 60
        let s = v - Double(h * 3600 + m * 60)
        let sec = String(format: "%04.1f", s)
        return h > 0 ? String(format: "%d:%02d:", h, m) + sec : "\(m):" + sec
    }
    static func platform(_ p: String?) -> String {
        switch p { case "youtube": return "YouTube"; case "instagram": return "Instagram"; case "facebook": return "Facebook"; default: return p?.capitalized ?? "" }
    }
    static let types: [String: String] = ["hot_take": "hot take", "story": "story", "clash": "clash", "shock_fact": "shock fact",
                                          "nugget": "nugget", "raw": "raw moment", "funny": "funny", "insider": "insider"]
    static func type(_ t: String?) -> String { guard let t else { return "" }; return types[t] ?? t }
    static let lanes: [String: String] = ["politics": "Politics", "news": "News", "world": "World", "exposed": "Exposed",
                                          "comedy": "Comedy", "creators": "Creators", "streamers": "Streamers",
                                          "podcasts": "Podcasts", "unsorted": "Unsorted"]
    static func lane(_ l: String?) -> String { guard let l else { return "" }; return lanes[l] ?? l }
    static func status(_ s: String?) -> String { (s ?? "").replacingOccurrences(of: "_", with: " ") }
}
