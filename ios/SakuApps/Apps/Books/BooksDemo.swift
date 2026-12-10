import UIKit

/// Synthetic SakuBooks server for demo mode: invented titles and authors, generated covers and a generated PDF.
enum BooksDemo {
    static func install() {
        guard Demo.isOn else { return }
        let books: [(Int, String, String, Int, Int)] = [   // id, title, author, pages, format
            (11, "The Quiet Harbor", "Mara Ellison", 312, 3), (12, "Field Notes on Rivers", "Tomas Reyes", 548, 4),
            (13, "A Short Book of Weather", "Ines Okafor", 188, 3), (14, "Night Trains", "Lantern Avenue", 264, 3),
            (15, "Practical Bridges", "D. Hale", 402, 4), (16, "Small Lights", "June Atlas", 140, 3),
        ]
        func series(_ b: (Int, String, String, Int, Int)) -> [String: Any] {
            ["id": b.0, "name": b.1, "localizedName": b.1, "format": b.4, "pages": b.3,
             "pagesRead": b.0 == 12 ? 120 : 0, "libraryId": 1, "created": "2026-11-02T10:00:00"]
        }
        func volume(_ id: Int, name: String, number: Int, pages: Int, format: Int) -> [String: Any] {
            let ext = format == 4 ? ".pdf" : ".epub"
            let file: [String: Any] = ["id": 300 + id, "bytes": 0, "extension": ext, "format": format,
                                       "pages": pages, "koreaderHash": "demo\(id)"]
            let chapter: [String: Any] = ["id": 200 + id, "pages": pages, "files": [file]]
            return ["id": 100 + id, "name": name, "number": number, "pages": pages, "chapters": [chapter]]
        }
        func detail(_ id: Int) -> [String: Any]? {
            guard let b = books.first(where: { $0.0 == id }) else { return nil }
            let meta: [String: Any] = ["summary": "<p>An invented book used to show the SakuBooks screens. Nothing here is real; the text exists only so the layout has something to hold.</p>",
                                       "releaseYear": 2021, "language": "en",
                                       "writers": [["name": "author"], ["name": b.2]], "genres": [["title": "Nonfiction"]],
                                       "tags": [["title": "Field guides"]]]
            var vols: [[String: Any]] = [volume(id, name: "", number: 1, pages: b.3, format: b.4)]
            if id == 12 { vols.append(volume(40, name: "Companion workbook", number: 2, pages: 96, format: 4)) }
            return ["series": series(b), "metadata": meta, "volumes": vols]
        }
        Demo.register(host: BooksStore.host) { method, path, query, _ in
            if path.hasPrefix("/api/covers/") {
                let seed = Int(path.split(separator: "/").last.map { String($0.prefix(2)) } ?? "0") ?? path.count
                return (200, TunnelDemo.picture(seed: seed))
            }
            if path.hasPrefix("/api/reader/volume/") { return (200, pdf()) }
            switch (method, path) {
            case ("GET", "/api/auth/status"): return (200, ["unlocked": true, "pin_set": true])
            case ("GET", "/api/library"):
                return (200, ["series": books.map(series), "pagination": ["totalItems": books.count]] as [String: Any])
            case ("GET", "/api/progress"):
                return (200, ["211": ["seriesId": 11, "progression": 0.64, "finished": false, "updatedAt": "2026-12-09T21:00:00Z"],
                              "216": ["seriesId": 16, "progression": 1.0, "finished": true, "updatedAt": "2026-12-01T21:00:00Z"]])
            case ("GET", "/api/search"):
                return (200, (0..<6).map { i -> [String: Any] in
                    let g: [String] = i % 2 == 0 ? ["Craft", "History"] : ["Travel"]
                    return ["provider": "openlibrary", "provider_id": "OL\(900 + i)W", "title": ["Lantern Keeping", "The Lantern Road", "Lanterns at Sea",
                     "Lantern Avenue: Collected", "A Field Guide to Lanterns", "Lantern Light"][i],
                     "authors": [["Ada Moreno", "Kit Lowe", "R. Banner", "Lantern Avenue", "Ines Okafor", "Paul Tamsin"][i]],
                     "publish_year": 1998 + i * 4, "cover_url": "/api/covers/openlibrary_\(i)?url=x",
                     "genres": g]
                })
            case ("GET", "/api/search/releases"):
                return (200, [["source": "direct_download", "source_id": "a1", "title": "Lantern Keeping (2nd ed.)", "format": "epub",
                               "language": "en", "size": "2.1 MB", "indexer": "Source A", "source_name": "Source A"],
                              ["source": "direct_download", "source_id": "b2", "title": "Lantern Keeping", "format": "pdf",
                               "language": "en", "size": "14.8 MB", "indexer": "Source B", "source_name": "Source B"],
                              ["source": "direct_download", "source_id": "c3", "title": "Lantern Keeping", "format": "mobi",
                               "language": "en", "size": "1.2 MB", "indexer": "Source C", "source_name": "Source C"]])
            case ("GET", "/api/download/status"):
                let now = Date().timeIntervalSince1970
                return (200, ["downloading": ["t1": ["id": "t1", "title": "The Lantern Road", "author": "Kit Lowe", "format": "epub",
                                                     "size": "3.4 MB", "progress": 42.0, "status": "downloading",
                                                     "status_message": "Downloading from Source A", "added_time": now - 60,
                                                     "source_display_name": "Source A"]],
                              "queued": ["t2": ["id": "t2", "title": "Lanterns at Sea", "author": "R. Banner", "format": "pdf",
                                                "progress": 0.0, "status": "queued", "added_time": now - 30]],
                              "error": ["t3": ["id": "t3", "title": "Lantern Light", "author": "Paul Tamsin", "format": "epub",
                                               "progress": 0.0, "status": "error", "status_message": "No source had a working copy",
                                               "added_time": now - 4000]],
                              "complete": ["t4": ["id": "t4", "title": "Small Lights", "author": "June Atlas", "format": "epub",
                                                  "progress": 100.0, "status": "complete", "added_time": now - 90000]],
                              "cancelled": [String: Any](), "locating": [String: Any](), "resolving": [String: Any]()] as [String: Any])
            default: break
            }
            if path.hasPrefix("/api/library/"), method == "GET" {
                let parts = path.split(separator: "/")
                guard parts.count >= 3, let id = Int(parts[2]) else { return (404, ["error": "No such book"]) }
                if path.hasSuffix("/extra") {
                    return (200, ["isbn": "9780306406157", "edition": "2nd Edition", "year": "2021",
                                  "subjects": ["Rivers; Field guides"]] as [String: Any])
                }
                if let d = detail(id) { return (200, d) }
                return (404, ["error": "No such book"])
            }
            if path.hasPrefix("/api/progress/"), method == "GET" {
                return (200, ["chapterId": 212, "seriesId": 12, "volumeId": 112, "format": "pdf", "page": 2,
                              "totalPages": 4, "progression": 0.5, "finished": false, "source": "sakubooks",
                              "clientUpdatedAt": "2026-12-09T21:00:00.000Z"] as [String: Any])
            }
            return (200, ["success": true])
        }
    }

    /// A four-page generated PDF so the reader screen has something to show.
    static func pdf() -> Data {
        let r = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 595))
        return r.pdfData { ctx in
            for n in 1...4 {
                ctx.beginPage()
                let title = NSAttributedString(string: "Chapter \(n)", attributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold)])
                title.draw(at: CGPoint(x: 40, y: 50))
                let body = String(repeating: "This page is generated for the demo. It stands in for a real book so the reader can be shown without any real content. ", count: 9)
                NSAttributedString(string: body, attributes: [.font: UIFont.systemFont(ofSize: 13)])
                    .draw(in: CGRect(x: 40, y: 95, width: 340, height: 460))
            }
        }
    }
}
