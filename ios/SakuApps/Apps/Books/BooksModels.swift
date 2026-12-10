import Foundation

// SakuBooks wire types (Kavita DTOs passed through SakuBooks, plus Shelfmark search/queue types).
// Every field is optional unless the server always sends it, so a Kavita upgrade can't break decoding.

struct BSeries: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String?
    let localizedName: String?
    let format: Int?
    let pages: Int?
    let pagesRead: Int?
    let libraryId: Int?
    let created: String?
    var title: String { [name, localizedName].compactMap { $0 }.first(where: { !$0.isEmpty }) ?? "Untitled" }
}

struct BLibrary: Decodable { let series: [BSeries] }

struct BPerson: Decodable, Hashable { let name: String }
struct BTag: Decodable, Hashable { let title: String }

struct BMetadata: Decodable {
    let summary: String?
    let releaseYear: Int?
    let language: String?
    let writers: [BPerson]?
    let publishers: [BPerson]?
    let genres: [BTag]?
    let tags: [BTag]?
}

struct BFile: Decodable {
    let id: Int
    let bytes: Int?
    let ext: String?
    let format: Int?
    let pages: Int?
    let koreaderHash: String?
    enum CodingKeys: String, CodingKey { case id, bytes, ext = "extension", format, pages, koreaderHash }
}

struct BChapter: Decodable { let id: Int; let pages: Int?; let pagesRead: Int?; let files: [BFile]? }
struct BVolume: Decodable { let id: Int; let pages: Int?; let chapters: [BChapter]? }

struct BDetail: Decodable {
    let series: BSeries
    let metadata: BMetadata?
    let volumes: [BVolume]

    /// The readable file: CWA books are one volume, one chapter, one file.
    var book: BookFile? {
        for v in volumes {
            for c in v.chapters ?? [] {
                if let f = c.files?.first {
                    return BookFile(seriesId: series.id, volumeId: v.id, chapterId: c.id, fileId: f.id,
                                    bytes: f.bytes ?? 0, ext: (f.ext ?? "").lowercased(), kavitaFormat: f.format ?? -1,
                                    pages: f.pages ?? c.pages ?? series.pages ?? 0, hash: f.koreaderHash,
                                    title: series.title)
                }
            }
        }
        return nil
    }

    /// Kavita splits "Last, First, author" into three writers; drop the role words.
    var byline: String? {
        let roles: Set<String> = ["author", "editor", "translator", "illustrator", "contributor"]
        let names = (metadata?.writers ?? []).map(\.name).filter { !roles.contains($0.lowercased()) }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }
}

struct BookFile: Hashable {
    let seriesId: Int, volumeId: Int, chapterId: Int, fileId: Int
    let bytes: Int
    let ext: String
    let kavitaFormat: Int
    let pages: Int
    let hash: String?
    let title: String

    enum Kind { case pdf, epub, other }
    var kind: Kind {
        if kavitaFormat == 4 || ext == ".pdf" { return .pdf }
        if kavitaFormat == 3 || ext == ".epub" { return .epub }
        return .other
    }
    var formatName: String {
        switch kind {
        case .pdf: return "PDF"
        case .epub: return "EPUB"
        case .other: return ext.isEmpty ? "File" : ext.dropFirst().uppercased()
        }
    }
    /// Stable name for the copy kept on the phone; a replaced file gets a new name.
    var cacheName: String { "\(fileId)-\(bytes)-\((hash ?? "x").prefix(12))\(ext.isEmpty ? "" : ext)" }
}

struct BExtra: Decodable { let isbn: String?; let edition: String?; let year: String?; let subjects: [String]? }

struct BProgress: Codable, Equatable {
    var chapterId: Int
    var seriesId: Int?
    var volumeId: Int?
    var format: String?
    var locator: String?
    var page: Int?
    var totalPages: Int?
    var progression: Double?
    var finished: Bool?
    var clientUpdatedAt: String?
    var source: String?
}

struct BProgressBrief: Decodable { let seriesId: Int; let progression: Double; let finished: Bool }

/// Shelfmark search hit (Open Library metadata).
struct BFound: Decodable, Identifiable, Hashable {
    let provider: String
    let provider_id: String
    let title: String
    let authors: [String]?
    let publish_year: Int?
    let cover_url: String?
    let publisher: String?
    let subtitle: String?
    var id: String { provider + ":" + provider_id }
}

/// One downloadable copy of a book from a source.
struct BRelease: Decodable, Identifiable, Hashable {
    let source: String?
    let source_id: String?
    let title: String?
    let format: String?
    let language: String?
    let size: String?
    let indexer: String?
    var id: String { (source ?? "") + ":" + (source_id ?? title ?? UUID().uuidString) }
}

/// A Shelfmark queue task.
struct BTask: Decodable, Identifiable, Hashable {
    let id: String
    let title: String?
    let author: String?
    let format: String?
    let size: String?
    let preview: String?
    let progress: Double?
    let status: String?
    let status_message: String?
    let added_time: Double?
    let source_display_name: String?
}

struct BTaskRow: Identifiable, Hashable {
    let task: BTask
    let bucket: String        // queued resolving locating downloading complete error cancelled
    var id: String { task.id }
    var active: Bool { ["queued", "resolving", "locating", "downloading"].contains(bucket) }
}

enum BFmt {
    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static func date(_ s: String?) -> Date? {
        guard let s else { return nil }
        if let d = iso.date(from: s) { return d }
        let plain = ISO8601DateFormatter(); plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: s)
    }
    /// Plain text from the HTML Kavita keeps in summaries.
    static func plain(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "<br\\s*/?>|</p>", with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " ")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        return s.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
