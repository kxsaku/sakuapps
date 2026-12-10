import Foundation

// Wire models for ~/sakutunnel/backend/app.py (item_dict, chat_dict, devices, settings). Times are ms.

enum ItemKind: String, Codable { case text, link, image, video, audio, file }

struct Unfurl: Codable, Equatable { let url: String?; let title: String?; let description: String?; let image: String?; let site: String?; let error: String? }
struct ItemMeta: Codable, Equatable {
    let exif_stripped: Bool?
    let duplicate_of: Int?
    let unfurl: Unfurl?
}

struct TItem: Codable, Identifiable, Equatable {
    let id: Int
    let chat_id: Int
    let kind: ItemKind
    let text: String?
    let filename: String?
    let mime: String?
    let size: Int
    let sha256: String?
    let preview_kind: String?
    let width: Int?
    let height: Int?
    let duration: Double?
    let pinned: Bool
    let device_id: Int?
    let extract_state: String?
    let created_at: Double
    let deleted_at: Double?
    let meta: ItemMeta?
    let group_id: String?
    let tags: [String]?
    let download_url: String?
    let preview_url: String?
    let snippet: String?
    let chat_title: String?

    var created: Date { Date(timeIntervalSince1970: created_at / 1000) }
    var isMedia: Bool { kind == .image || kind == .video }
    var hasPreview: Bool { preview_url != nil }
    var title: String {
        if let f = filename, !f.isEmpty { return f }
        if let t = text, !t.isEmpty { return String(Plain.text(t).prefix(60)) }
        return kind.rawValue.capitalized
    }
    var aspect: CGFloat {
        guard let w = width, let h = height, w > 0, h > 0 else { return 4 / 3 }
        return CGFloat(w) / CGFloat(h)
    }
}

struct TChat: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let is_inbox: Bool
    let pinned: Bool
    let muted: Bool
    let created_at: Double
    let updated_at: Double
    let item_count: Int
    let last_preview: String?
    let last_kind: String?

    var preview: String {
        guard let k = last_kind else { return "No messages yet" }
        let p = Plain.text(last_preview ?? "")
        switch k {
        case "text", "link": return p.isEmpty ? "Message" : p
        case "image": return p.isEmpty ? "Photo" : "Photo: \(p)"
        case "video": return p.isEmpty ? "Video" : "Video: \(p)"
        case "audio": return p.isEmpty ? "Audio" : "Audio: \(p)"
        default: return p.isEmpty ? "File" : "File: \(p)"
        }
    }
}

struct TDevice: Codable, Identifiable, Equatable {
    let id: Int
    let alias: String?
    let dtype: String
    let tailscale_node: String?
    let last_ip: String?
    let mac: String?
    let last_seen: Double?
    let created_at: Double?
    let uploads: Int?
    let downloads: Int?
    var name: String { (alias?.isEmpty == false ? alias : nil) ?? dtype }
}

struct TEvent: Codable, Identifiable, Equatable {
    let id: Int
    let action: String
    let detail: String?
    let item_id: Int?
    let chat_id: Int?
    let filename: String?
    let kind: String?
    let created_at: Double
}

struct TStatus: Codable {
    struct Me: Codable { let id: Int?; let alias: String?; let dtype: String? }
    let authenticated: Bool
    let has_passkeys: Bool?
    let has_pin: Bool?
    let autolock_min: Int?
    let device: Me?
}

struct TStorage: Codable, Equatable { let blobs: Int?; let previews: Int?; let staging: Int? }
struct TFeatures: Codable, Equatable { var unfurl: Bool?; var clipboard_sync: Bool?; var camera: Bool?; var voice: Bool? }
struct TSettings: Codable, Equatable {
    var exif_strip: Bool?
    var dedup_detect: Bool?
    var autolock_min: Int?
    var theme: String?
    var features: TFeatures?
    let storage: TStorage?
    let nas_available: Bool?
}

struct TTrashChat: Codable, Identifiable, Equatable { let id: Int; let title: String; let item_count: Int; let deleted_at: Double }
struct TTrash: Codable { let items: [TItem]; let chats: [TTrashChat]; let retention_days: Int? }
struct TTag: Codable, Hashable { let tag: String; let count: Int }
struct TUploadInit: Codable { let upload_id: String; let chunk_size: Int }
struct TUploadStatus: Codable { let next: Int }
struct TPasskey: Codable, Identifiable, Equatable { let id: Int; let label: String; let created_at: Double; let last_used_at: Double? }
struct TPasskeys: Codable { let passkeys: [TPasskey] }

/// One-line plain text for previews and titles: markdown marks are noise there (the website's plainText).
enum Plain {
    private static let rules: [(String, String)] = [
        ("(?i)```[a-z]*\\n?", ""),
        ("`([^`]*)`", "$1"),
        ("!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1"),
        ("(\\*\\*|__|~~)(.+?)\\1", "$2"),
        ("(^|\\s)[*_]([^*_\\s][^*_]*)[*_](?=\\s|$)", "$1$2"),
        ("(?m)^\\s{0,3}(#{1,6}|>|[-*+]|\\d+\\.)\\s+", ""),
        ("\\s+", " "),
    ]
    static func text(_ s: String) -> String {
        var out = s
        for (pattern, template) in rules {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum Bytes {
    static func text(_ n: Int) -> String {
        let f = ByteCountFormatter(); f.countStyle = .file; f.allowedUnits = [.useKB, .useMB, .useGB, .useBytes]
        return f.string(fromByteCount: Int64(n))
    }
}

enum TTime {
    static var now: Date { Demo.isOn ? Demo.fixedNow : Date() }
    static func short(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let cal = Calendar.current
        let f = DateFormatter()
        if cal.isDate(d, inSameDayAs: now) { f.dateFormat = "h:mm a" }
        else if now.timeIntervalSince(d) < 6 * 86400 { f.dateFormat = "EEE" }
        else { f.dateFormat = "MMM d" }
        return f.string(from: d)
    }
    /// The website's fmtTime: the time today, otherwise the date and the time.
    static func stamp(_ ms: Double) -> String {
        let d = Date(timeIntervalSince1970: ms / 1000)
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: now) ? "h:mm a" : "MMM d, h:mm a"
        return f.string(from: d)
    }
    static func clock(_ ms: Double) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mm a"; return f.string(from: Date(timeIntervalSince1970: ms / 1000))
    }
    static func day(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return "Today" }
        if let y = cal.date(byAdding: .day, value: -1, to: now), cal.isDate(d, inSameDayAs: y) { return "Yesterday" }
        let f = DateFormatter()
        f.dateFormat = cal.component(.year, from: d) == cal.component(.year, from: now) ? "EEEE, MMM d" : "EEEE, MMM d, yyyy"
        return f.string(from: d)
    }
    static func duration(_ s: Double) -> String {
        let t = Int(s.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}
