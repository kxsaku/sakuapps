import Foundation

/// Synthetic SakuMusic server for demo mode: invented artists and songs, generated artwork, nothing real.
enum MusicDemo {
    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow.timeIntervalSince1970
        let art = "https://\(MusicStore.host):8087/demo/art"
        func track(_ n: Int, _ title: String, _ artist: String = "Lantern Avenue", album: String = "Night Bus Home",
                   ms: Int = 201_000, explicit: Bool = false, lib: Bool = false) -> [String: Any] {
            ["id": "dz_\(1000 + n)", "name": title, "artists": [["id": 501, "name": artist]],
             "album": ["id": "dz_album_77", "name": album, "images": [["url": "\(art)/\(n % 6)"]]],
             "duration_ms": ms, "explicit": explicit, "external_ids": ["isrc": NSNull()], "preview_url": NSNull(),
             "inLibrary": lib, "inHistory": false]
        }
        let tracks = [track(1, "Streetlight Hymn", explicit: true, lib: true), track(2, "Paper Moons"),
                      track(3, "Last Stop, Westbound", ms: 245_000), track(4, "Glass Harbor", lib: true),
                      track(5, "Overpass", explicit: true), track(6, "Slow Signals"), track(7, "Copper Sky")]
        func album(_ n: Int, _ name: String, _ year: String, new: Bool = false, owned: Bool = false) -> [String: Any] {
            ["id": "dz_album_\(70 + n)", "name": name, "artists": [["id": "dz_artist_501", "name": "Lantern Avenue"]],
             "images": [["url": "\(art)/\(n)"]], "record_type": "album", "album_group": "album", "release_date": "\(year)-03-14",
             "_new": new, "fullyOwned": owned, "inLibrary": owned]
        }
        let albums = [album(1, "Night Bus Home", "2026", new: true), album(2, "Harbor Lights", "2024", owned: true),
                      album(3, "Small Hours", "2022"), album(4, "Static Bloom", "2021")]
        // Release radar carries age + tracked flags (website shows "Tracked · 3d ago").
        let ages = [2, 9, 40, 400]
        let radar: [[String: Any]] = albums.indices.map { i in
            var a = albums[i]; a["_daysAgo"] = ages[i]; a["_tracked"] = i != 2; a["_artist"] = "Lantern Avenue"; return a
        }
        let artist: [String: Any] = ["id": "dz_artist_501", "name": "Lantern Avenue", "followers": ["total": 412_000],
                                     "images": [["url": "\(art)/5"]]]
        let queue: [[String: Any]] = [
            ["id": 91, "spotify_id": "dz_1003", "artist": "Lantern Avenue", "title": "Last Stop, Westbound", "album": "Night Bus Home",
             "album_art_url": "\(art)/3", "status": "downloading", "progress": 0.5, "error": NSNull(), "created_at": now - 120,
             "step": "Soulseek", "fmt": "flac"],
            ["id": 92, "spotify_id": "dz_1005", "artist": "Lantern Avenue", "title": "Overpass", "album": "Night Bus Home",
             "album_art_url": "\(art)/5", "status": "pending", "progress": 0, "error": NSNull(), "created_at": now - 100],
            ["id": 93, "spotify_id": "dz_1006", "artist": "Lantern Avenue", "title": "Slow Signals", "album": "Night Bus Home",
             "album_art_url": "\(art)/0", "status": "pending", "progress": 0, "error": NSNull(), "created_at": now - 90],
            ["id": 80, "spotify_id": "dz_2001", "artist": "June Atlas", "title": "Northbound", "album": "Field Notes",
             "album_art_url": "\(art)/2", "status": "error", "progress": 0, "error": "No source had a copy that matched the song length",
             "created_at": now - 9000],
            ["id": 70, "spotify_id": "dz_1004", "artist": "Lantern Avenue", "title": "Glass Harbor", "album": "Harbor Lights",
             "album_art_url": "\(art)/4", "status": "done", "progress": 1, "error": NSNull(), "created_at": now - 20000,
             "completed_at": now - 19000, "file_size": 31_200_000, "track_number": 3],
            ["id": 71, "spotify_id": "dz_1001", "artist": "Lantern Avenue", "title": "Streetlight Hymn", "album": "Harbor Lights",
             "album_art_url": "\(art)/4", "status": "done", "progress": 1, "error": NSNull(), "created_at": now - 20000,
             "completed_at": now - 19500, "file_size": 29_800_000, "track_number": 1, "duration_ms": 201_000],
            ["id": 72, "spotify_id": "dz_2002", "artist": "Mira Vale", "title": "Saltwater Static", "album": "Undertow",
             "album_art_url": "\(art)/1", "status": "done", "progress": 1, "error": NSNull(), "created_at": now - 4000,
             "completed_at": now - 3500, "file_size": 33_100_000, "playlist_name": "Coastal Drive", "duration_ms": 252_000],
        ]
        let reviewItems: [[String: Any]] = [
            ["id": 12, "artist": "June Atlas", "title": "Static Bloom", "album": "Field Notes", "source": "Soulseek", "kind": "unverified",
             "reason": "unverified", "status": "open", "created_at": now - 7200],
            ["id": 11, "artist": "Lantern Avenue", "title": "Overpass", "album": "Night Bus Home", "source": "yt-dlp/isrc", "kind": "clean-cut",
             "reason": "clean", "status": "open", "created_at": now - 86400 * 2],
        ]
        func opt(_ id: String, _ src: String, _ label: String, _ q: String, lossless: Bool, state: String = "ready",
                 gate: String? = nil, ref: Bool = false) -> [String: Any] {
            var o: [String: Any] = ["id": id, "source": src, "label": label, "format": lossless ? "FLAC" : "MP3", "lossless": lossless,
                                    "kbps": lossless ? 0 : 320, "size": lossless ? 31_000_000 : 8_100_000, "duration": 224.0,
                                    "state": state, "quality": q]
            if let gate { o["gate"] = ["kind": gate, "why": ""] }
            if ref { o["reference"] = true; o["duration"] = 30.0 }
            return o
        }
        let copy: (String, String, String, Bool, Int) -> [String: Any] = { id, album, q, ll, pls in
            ["id": id, "rel": "June Atlas/\(album)/Northbound.flac", "artist_dir": "June Atlas", "album_dir": album, "file": "Northbound.\(ll ? "flac" : "opus")",
             "quality": q, "lossless": ll, "size": ll ? 30_000_000 : 5_000_000, "duration": 239.6, "explicit": true,
             "playlists": (0..<pls).map { ["title": ["Drive", "Morning", "Focus"][$0], "pos": $0 * 10] }]
        }
        Demo.register(host: MusicStore.host) { method, path, query, body in
            if path.hasPrefix("/demo/art/") { return (200, TunnelDemo.picture(seed: Int(path.split(separator: "/").last ?? "0") ?? 0)) }
            if let r = MusicDemoMore.handle(method, path, query, now: now, art: art, tracks: tracks, albums: radar) { return r }
            switch (method, path) {
            case ("GET", "/api/auth/status"): return (200, ["unlocked": true, "pin_set": true])
            case ("GET", "/api/spotify/search"):
                return (200, ["tracks": ["items": tracks], "albums": ["items": albums], "artists": ["items": [artist]]])
            case ("GET", "/api/genre/detect"): return (200, ["match": false])
            case ("GET", "/api/tracked-artists"):
                return (200, [["id": 1, "artist_id": "dz_artist_501", "name": "Lantern Avenue", "image_url": "\(art)/5", "added_at": now]])
            case ("GET", "/api/blocked-artists"): return (200, [[String: Any]]())
            case ("GET", "/api/download/queue/snapshot"): return (200, queue)
            case ("GET", "/api/download/activity"):
                return (200, ["phase": "idle", "paused": NSNull(), "soulseek": NSNull(),
                              "tiers": ["soulseek": true, "tidal": false, "ytdlp": true]] as [String: Any])
            case ("GET", "/api/plex/library"):
                return (200, ["tracks": 9184, "albums": 5990, "artists": 2930, "storageBytes": 139_000_000_000.0])
            case ("GET", "/api/download/history"):
                return (200, [["id": 1, "artist": "Lantern Avenue", "title": "Glass Harbor", "album": "Harbor Lights", "album_art_url": "\(art)/4",
                               "file_path": "Lantern Avenue/Harbor Lights/Glass Harbor.flac", "file_size": 31_200_000, "status": "ok",
                               "completed_at": now - 19000]])
            case ("GET", "/api/explore/feed"):
                var hero = albums; hero[0]["_artist"] = "Lantern Avenue"
                return (200, ["yourArtists": [["id": "dz_artist_501", "name": "Lantern Avenue", "image": "\(art)/5", "tracked": true],
                                              ["id": "dz_artist_502", "name": "June Atlas", "image": "\(art)/2", "tracked": false],
                                              ["id": "dz_artist_503", "name": "The Quiet Hours", "image": "\(art)/3", "tracked": true]],
                              "hero": hero, "releaseRadar": radar,
                              "discoveryShelves": [["title": "Because you like Lantern Avenue", "seed": "Lantern Avenue",
                                                    "seedId": "dz_artist_501", "items": Array(tracks.prefix(4))]]] as [String: Any])
            case ("GET", "/api/review"):
                let status = query["status"] ?? "open"
                return (200, ["items": status == "open" ? reviewItems : [], "counts": ["open": 2, "kept": 4, "replaced": 9, "removed": 0]] as [String: Any])
            case ("GET", "/api/dupes"):
                let g: [String: Any] = ["id": "a1b2c3d4e5f6", "kind": "duplicate", "title": "Northbound", "artist": "June Atlas", "conf": "high",
                                        "score": 0.97, "keeper": "c1", "why": ["lossless", "in more playlists"], "offsets": ["c1": 0.0, "c2": -1.2],
                                        "extras_in_playlists": true, "copies": [copy("c1", "Field Notes", "FLAC 16-bit / 44.1 kHz", true, 2),
                                                                                  copy("c2", "Field Notes (Deluxe)", "OPUS 168 kbps", false, 1)]]
                return (200, ["files": 8402, "finished": now - 86400 * 3, "groups": [g], "pairs": [[String: Any]](),
                              "status": ["phase": "idle", "done": 0, "total": 0]] as [String: Any])
            case ("GET", "/api/dupes-undo"): return (200, [[String: Any]]())
            default: break
            }
            if path.hasPrefix("/api/spotify/album/") {
                return (200, ["id": "dz_album_71", "name": "Night Bus Home", "release_date": "2026-03-14",
                              "artists": [["id": 501, "name": "Lantern Avenue"]], "images": [["url": "\(art)/1"]],
                              "total_tracks": tracks.count, "tracks": ["items": tracks.enumerated().map { i, t in
                                  var x = t; x["track_number"] = i + 1; x["album"] = NSNull(); return x }]] as [String: Any])
            }
            if path.hasPrefix("/api/spotify/artist/") {
                return (200, ["artist": artist, "top_tracks": tracks, "albums": albums,
                              "related_artists": [["id": "dz_artist_502", "name": "June Atlas", "images": [["url": "\(art)/2"]]],
                                                  ["id": "dz_artist_503", "name": "The Quiet Hours", "images": [["url": "\(art)/3"]]]]] as [String: Any])
            }
            if path.hasPrefix("/api/review/"), method == "GET" {
                return (200, ["item": reviewItems[0],
                              "options": [opt("library", "library", "In your library now", "OPUS 160 kbps", lossless: false, gate: "unverified"),
                                          opt("reference", "reference", "Official explicit preview", "MP3 128 kbps", lossless: false, ref: true),
                                          opt("a1b2c3d4e5f6", "tidal", "Tidal", "FLAC 16-bit / 44.1 kHz", lossless: true, gate: "proven"),
                                          opt("b2c3d4e5f6a1", "soulseek", "Soulseek", "FLAC 24-bit / 48 kHz", lossless: true, state: "needs-fetch"),
                                          opt("c3d4e5f6a1b2", "youtube", "YouTube", "Opus 160 kbps", lossless: false, gate: "censored")],
                              "job": ["state": "ready"],
                              "checkpoints": [["t": 41.2, "line": "", "words": ["damn"]], ["t": 98.5, "line": "", "words": ["hell"]],
                                              ["t": 171.0, "line": "", "words": ["damn"]]]] as [String: Any])
            }
            return (200, ["ok": true])
        }
    }
}
