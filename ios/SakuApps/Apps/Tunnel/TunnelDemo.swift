import UIKit

/// Synthetic SakuTunnel server for demo mode: invented chats, generated pictures, nothing real.
enum TunnelDemo {
    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow.timeIntervalSince1970 * 1000
        let min = 60_000.0, hour = 3_600_000.0, day = 86_400_000.0
        func chat(_ id: Int, _ t: String, inbox: Bool = false, pinned: Bool = false, muted: Bool = false,
                  at: Double, count: Int, last: String?, kind: String?) -> [String: Any] {
            ["id": id, "title": t, "is_inbox": inbox, "pinned": pinned, "muted": muted, "created_at": now - 90 * day,
             "updated_at": at, "item_count": count, "last_preview": last as Any, "last_kind": kind as Any]
        }
        let chats: [[String: Any]] = [
            chat(1, "Quick Drop", inbox: true, pinned: true, at: now - 12 * min, count: 3, last: "boarding-pass.pdf", kind: "file"),
            chat(2, "Desk setup", at: now - 40 * min, count: 6, last: "Cable lengths for the new shelf", kind: "text"),
            chat(3, "Receipts", at: now - 2 * day, count: 14, last: "receipt-1204.jpg", kind: "image"),
            chat(4, "Recipes", muted: true, at: now - 6 * day, count: 9, last: "https://example.com/soup", kind: "link"),
        ]
        func item(_ id: Int, _ chatId: Int, _ kind: String, at: Double, text: String? = nil, file: String? = nil,
                  size: Int = 0, w: Int? = nil, h: Int? = nil, dev: Int = 7, group: String? = nil, pinned: Bool = false,
                  tags: [String] = [], meta: [String: Any] = [:], dur: Double? = nil) -> [String: Any] {
            let hasBlob = file != nil
            var d: [String: Any] = [
                "id": id, "chat_id": chatId, "kind": kind, "text": text as Any, "filename": file as Any,
                "mime": NSNull(), "size": size, "sha256": hasBlob ? String(repeating: "a", count: 64) as Any : NSNull(),
                "preview_kind": (kind == "image" || kind == "video") ? "image" as Any : (hasBlob ? "none" as Any : NSNull()),
                "width": w as Any, "height": h as Any, "duration": dur as Any, "pinned": pinned, "device_id": dev,
                "extract_state": "done", "created_at": at, "deleted_at": NSNull(), "meta": meta,
                "blob_location": hasBlob ? "nas" as Any : NSNull(), "group_id": group as Any, "tags": tags,
            ]
            if hasBlob { d["download_url"] = "/api/items/\(id)/download" }
            if kind == "image" || kind == "video" { d["preview_url"] = "/api/items/\(id)/preview" }
            return d
        }
        let base = now - 40 * min
        var items: [Int: [[String: Any]]] = [
            2: [
                item(20, 2, "text", at: base - 26 * hour, text: "Measurements from the shop: shelf is **120 cm** wide, 30 deep.", dev: 8),
                item(21, 2, "image", at: base - 25 * hour, file: "IMG_4102.HEIC", size: 2_412_000, w: 4032, h: 3024, dev: 8),
                item(22, 2, "image", at: base - 30 * min, file: "IMG_4110.HEIC", size: 2_100_000, w: 3024, h: 4032, group: "g1"),
                item(23, 2, "image", at: base - 30 * min + 1, file: "IMG_4111.HEIC", size: 1_980_000, w: 4032, h: 3024, group: "g1"),
                item(24, 2, "video", at: base - 30 * min + 2, file: "IMG_4112.MOV", size: 48_200_000, w: 1920, h: 1080, group: "g1", dur: 14),
                item(25, 2, "file", at: base - 20 * min, text: "Assembly guide", file: "shelf-assembly.pdf", size: 3_400_000, pinned: true, tags: ["home"]),
                item(26, 2, "link", at: base - 10 * min, text: "https://example.com/cable-trays", dev: 8,
                     meta: ["unfurl": ["url": "https://example.com/cable-trays", "title": "Under-desk cable trays",
                                       "description": "Steel trays that screw under any desk.", "site": "example.com"]]),
                item(27, 2, "text", at: base, text: "Cable lengths for the new shelf"),
            ],
            1: [
                item(10, 1, "text", at: now - 3 * hour, text: "Wi-Fi name for the guest network is on the fridge", dev: 8),
                item(11, 1, "audio", at: now - 2 * hour, file: "voice-20261210-091500.m4a", size: 182_000),
                item(12, 1, "file", at: now - 12 * min, file: "boarding-pass.pdf", size: 220_000, dev: 8),
            ],
        ]
        let devices: [[String: Any]] = [
            ["id": 7, "alias": NSNull(), "dtype": "iPhone", "tailscale_node": NSNull(), "last_ip": "100.64.0.12", "mac": NSNull(),
             "last_seen": now - 1 * min, "created_at": now - 200 * day, "uploads": 182, "downloads": 340],
            ["id": 8, "alias": "Desk PC", "dtype": "Windows", "tailscale_node": NSNull(), "last_ip": "100.64.0.21", "mac": NSNull(),
             "last_seen": now - 9 * min, "created_at": now - 300 * day, "uploads": 512, "downloads": 260],
            ["id": 9, "alias": "Work laptop", "dtype": "Windows", "tailscale_node": NSNull(), "last_ip": "100.64.0.30", "mac": NSNull(),
             "last_seen": now - 3 * day, "created_at": now - 120 * day, "uploads": 40, "downloads": 77],
        ]
        Demo.register(host: TunnelStore.host) { method, path, query, body in
            switch (method, path) {
            case ("GET", "/api/auth/status"):
                return (200, ["authenticated": true, "has_passkeys": true, "has_pin": true, "autolock_min": 15,
                              "device": ["id": 7, "alias": NSNull(), "dtype": "iPhone"] as [String: Any]] as [String: Any])
            case ("GET", "/api/chats"): return (200, chats)
            case ("GET", "/api/devices"): return (200, devices)
            case ("GET", "/api/tags"): return (200, [["tag": "home", "count": 6], ["tag": "receipts", "count": 14], ["tag": "travel", "count": 3]])
            case ("GET", "/api/settings"):
                return (200, ["exif_strip": false, "dedup_detect": true, "theme": "dark", "autolock_min": 15,
                              "features": [String: Any](),
                              "storage": ["blobs": 18_400_000_000, "previews": 610_000_000, "staging": 0],
                              "nas_available": true] as [String: Any])
            case ("GET", "/api/search"):
                let all = items.values.flatMap { $0 }.sorted { ($0["created_at"] as! Double) > ($1["created_at"] as! Double) }
                let q = (query["q"] ?? "").lowercased()
                var hits = all.filter { q.isEmpty || ((($0["text"] as? String) ?? "") + (($0["filename"] as? String) ?? "")).lowercased().contains(q) }
                if let k = query["kind"] { hits = hits.filter { $0["kind"] as? String == k } }
                if query["pinned"] == "1" { hits = hits.filter { $0["pinned"] as? Bool == true } }
                if let c = query["chat_id"].flatMap(Int.init) { hits = hits.filter { $0["chat_id"] as? Int == c } }
                return (200, hits.map { var h = $0; h["snippet"] = NSNull(); return h })
            case ("GET", "/api/auth/webauthn/credentials"):
                let k1: [String: Any] = ["id": 1, "label": "iPhone", "created_at": now - 40 * day, "last_used_at": now - 2 * day]
                let k2: [String: Any] = ["id": 2, "label": "Windows", "created_at": now - 120 * day, "last_used_at": NSNull()]
                return (200, ["passkeys": [k1, k2]] as [String: Any])
            case ("POST", "/api/auth/pin"):
                return (200, ["ok": true])
            case ("POST", "/api/upload/init"):
                return (200, ["upload_id": "demo-upload", "chunk_size": 8 * 1024 * 1024] as [String: Any])
            case ("GET", "/api/export"), ("GET", "/api/items/zip"):
                return (200, picture(seed: 1))
            case ("GET", "/api/trash"):
                var old = item(90, 3, "image", at: now - 8 * day, file: "receipt-1130.jpg", size: 840_000, w: 3000, h: 4000)
                old["deleted_at"] = now - 2 * day; old["chat_title"] = "Receipts"
                var note = item(91, 2, "text", at: now - 9 * day, text: "Old measurements, ignore")
                note["deleted_at"] = now - 5 * day; note["chat_title"] = "Desk setup"
                return (200, ["items": [old, note],
                              "chats": [["id": 5, "title": "Old project", "item_count": 4, "deleted_at": now - 4 * day]],
                              "retention_days": 30] as [String: Any])
            default: break
            }
            let parts = path.split(separator: "/").map(String.init)      // ["api", "chats", "2", "items"]
            if parts.count == 4, parts[1] == "chats", parts[3] == "items", let id = Int(parts[2]) {
                return (200, items[id] ?? [])
            }
            if parts.count == 4, parts[1] == "devices", parts[3] == "activity" {
                return (200, [
                    ["id": 1, "action": "upload", "detail": NSNull(), "item_id": 22, "chat_id": 2, "filename": "IMG_4110.HEIC", "kind": "image", "created_at": now - 70 * min],
                    ["id": 2, "action": "send_text", "detail": "Cable lengths for the new shelf", "item_id": 27, "chat_id": 2, "filename": NSNull(), "kind": "text", "created_at": now - 40 * min],
                    ["id": 3, "action": "view", "detail": NSNull(), "item_id": 21, "chat_id": 2, "filename": "IMG_4102.HEIC", "kind": "image", "created_at": now - 20 * min],
                ] as [[String: Any]])
            }
            if parts.count == 4, parts[1] == "items", parts[3] == "preview" || parts[3] == "download", let id = Int(parts[2]) {
                return (200, picture(seed: id))
            }
            if method == "POST", parts.count == 4, parts[1] == "chats", parts[3] == "text", let cid = Int(parts[2]) {
                let t = ((body as? [String: Any])?["text"] as? String) ?? ""
                let new = item(1000 + (items[cid]?.count ?? 0), cid, "text", at: now, text: t)
                items[cid, default: []].append(new)
                return (200, new)
            }
            // A file that was sent: small (multipart) or the end of a chunked upload.
            if method == "POST", (parts.count == 4 && parts[1] == "chats" && parts[3] == "upload")
                || (parts.count == 4 && parts[1] == "upload" && parts[3] == "complete") {
                let cid = parts[1] == "chats" ? (Int(parts[2]) ?? 1) : 2
                let new = item(2000 + (items[cid]?.count ?? 0), cid, "file", at: now, file: "sent-file.pdf", size: 120_000)
                items[cid, default: []].append(new)
                return (200, new)
            }
            if parts.count == 4, parts[1] == "upload", parts[3] == "status" {
                return (200, ["received": [Int](), "next": 0] as [String: Any])
            }
            if method == "POST", parts.count == 4, parts[1] == "chats", parts[3] == "restore", let id = Int(parts[2]) {
                return (200, chat(id, "Old project", at: now, count: 4, last: nil, kind: nil))
            }
            if method == "POST", parts.count == 4, parts[1] == "items", parts[3] == "restore", let id = Int(parts[2]) {
                return (200, item(id, 2, "text", at: now - 9 * day, text: "Old measurements, ignore"))
            }
            if method == "POST", path == "/api/chats" {
                return (200, chat(6, ((body as? [String: Any])?["title"] as? String) ?? "New chat", at: now, count: 0, last: nil, kind: nil))
            }
            if method == "PATCH", parts.count == 3, parts[1] == "items", let id = Int(parts[2]),
               var it = items.values.flatMap({ $0 }).first(where: { $0["id"] as? Int == id }) {
                (body as? [String: Any])?.forEach { it[$0.key] = $0.value }
                return (200, it)
            }
            if method == "PATCH", parts.count == 3, parts[1] == "chats", let id = Int(parts[2]),
               var c = chats.first(where: { $0["id"] as? Int == id }) {
                (body as? [String: Any])?.forEach { c[$0.key] = $0.value }
                return (200, c)
            }
            if method == "POST", path == "/api/pair/create" {
                return (200, ["token": "demo", "url": "https://\(TunnelStore.host):9570/pair?token=demo-token", "expires_in": 600] as [String: Any])
            }
            return (200, ["ok": true])
        }
    }

    /// A soft generated gradient, different per item.
    static func picture(seed: Int) -> Data {
        let palettes: [(UInt32, UInt32)] = [(0x2B3A55, 0xC9A27E), (0x1F4E4A, 0xA8D5BA), (0x3D2C4E, 0xE0A3B5),
                                           (0x24364F, 0x8EB8E5), (0x4A3B2A, 0xE8C58C), (0x203040, 0x7FA6A0)]
        let p = palettes[seed % palettes.count]
        let size = CGSize(width: 480, height: seed % 2 == 0 ? 360 : 640)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            let cs = CGColorSpaceCreateDeviceRGB()
            func c(_ h: UInt32) -> CGColor {
                CGColor(red: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
            }
            let g = CGGradient(colorsSpace: cs, colors: [c(p.0), c(p.1)] as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor(white: 1, alpha: 0.10).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: size.width * 0.55, y: size.height * 0.15, width: size.width * 0.35, height: size.width * 0.35))
        }
        return img.pngData() ?? Data()
    }
}
