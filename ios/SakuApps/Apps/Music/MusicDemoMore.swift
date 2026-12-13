import Foundation

/// Demo fixtures for library, playlists, live trackers, lyrics and browse-by-genre. All names are invented.
/// Returns nil when the path is not one of these, so MusicDemo's handler falls through to its own cases.
enum MusicDemoMore {
    static func handle(_ method: String, _ path: String, _ query: [String: String], now: Double, art: String,
                       tracks: [[String: Any]], albums: [[String: Any]]) -> (Int, Any)? {
        let screen = Demo.screen ?? ""

        // Plex artwork is served by the app server; reuse the generated pictures.
        if path.hasPrefix("/api/plex/thumb/") {
            return (200, TunnelDemo.picture(seed: Int(path.split(separator: "/").last ?? "0") ?? 0))
        }

        func ptrack(_ n: Int, _ title: String, _ artist: String, _ album: String, ms: Int = 214_000) -> [String: Any] {
            ["ratingKey": "\(4000 + n)", "playlistItemID": "\(9000 + n)", "title": title, "artist": artist, "album": album,
             "duration": ms, "thumb": "/api/plex/thumb/\(n % 6)", "addedAt": now - Double(n) * 86_400, "index": n, "year": 2024]
        }
        let ptracks: [[String: Any]] = [
            ptrack(1, "Streetlight Hymn", "Lantern Avenue", "Night Bus Home"),
            ptrack(2, "Northbound", "June Atlas", "Field Notes", ms: 239_000),
            ptrack(3, "Glass Harbor", "Lantern Avenue", "Harbor Lights"),
            ptrack(4, "Quiet Engine", "The Quiet Hours", "Low Tide Radio", ms: 188_000),
            ptrack(5, "Saltwater Static", "Mira Vale", "Undertow", ms: 252_000),
            ptrack(6, "Porchlight", "June Atlas", "Field Notes"),
            ptrack(7, "Copper Sky", "Lantern Avenue", "Night Bus Home", ms: 199_000),
            ptrack(8, "Late Ferry", "The Quiet Hours", "Low Tide Radio"),
        ]
        func palbum(_ n: Int, _ title: String, _ artist: String, _ year: Int, _ count: Int) -> [String: Any] {
            ["ratingKey": "\(3000 + n)", "title": title, "artist": artist, "year": year, "thumb": "/api/plex/thumb/\(n % 6)",
             "addedAt": now - Double(n) * 172_800, "leafCount": count]
        }
        let palbums: [[String: Any]] = [
            palbum(1, "Night Bus Home", "Lantern Avenue", 2026, 11), palbum(2, "Field Notes", "June Atlas", 2025, 9),
            palbum(3, "Low Tide Radio", "The Quiet Hours", 2024, 12), palbum(4, "Undertow", "Mira Vale", 2023, 10),
            palbum(5, "Harbor Lights", "Lantern Avenue", 2024, 8), palbum(6, "Paper Satellites", "Cobalt Garden", 2022, 13),
        ]
        func playlist(_ key: String, _ title: String, _ count: Int, _ hours: Double, _ daysAgo: Double, merged: Double = 0) -> [String: Any] {
            ["ratingKey": key, "title": title, "leafCount": count, "duration": Int(hours * 3_600_000),
             "thumb": "/api/plex/thumb/\(count % 6)", "addedAt": now - daysAgo * 86_400, "lastMergedAt": merged]
        }
        let playlists: [[String: Any]] = [
            playlist("pl_road", "Road Trip", 48, 3.2, 2), playlist("pl_focus", "Deep Focus", 121, 7.9, 30, merged: now - 3_600),
            playlist("pl_run", "Morning Run", 35, 2.1, 9), playlist("pl_rain", "Rainy Sundays", 22, 1.4, 60),
        ]
        func item(_ n: Int, _ title: String, _ artist: String, _ state: String, gone: Bool = false) -> [String: Any] {
            var i: [String: Any] = ["spotifyId": "sp_\(n)", "artist": artist, "title": title, "origin": "tracker", "state": state,
                                    "firstSeen": now - Double(n) * 40_000, "addedAt": now - Double(n) * 36_000]
            if gone { i["goneSince"] = now - 7_200 }
            return i
        }
        let items: [[String: Any]] = [
            item(1, "Saltwater Static", "Mira Vale", "pending"), item(2, "Neon Orchard", "Cobalt Garden", "failed"),
            item(3, "Quiet Engine", "The Quiet Hours", "added"), item(4, "Porchlight", "June Atlas", "added", gone: true),
            item(5, "Paper Satellites", "Cobalt Garden", "removed"),
            ["spotifyId": "sp_9", "artist": "Lantern Avenue", "title": "Glass Harbor", "origin": "existing", "state": "added"],
        ]
        let counts: [String: Any] = ["added": 2, "pending": 1, "failed": 1, "removed": 1, "gone": 1, "existing": 46]
        let log1: [String: Any] = ["ts": now - 3_600, "added": ["Mira Vale - Saltwater Static"], "queued": ["Mira Vale - Saltwater Static"],
                                   "gone": ["June Atlas - Porchlight"]]
        let log2: [String: Any] = ["ts": now - 25_200, "added": ["The Quiet Hours - Quiet Engine", "June Atlas - Porchlight"],
                                   "failed": ["Cobalt Garden - Neon Orchard"]]
        let log3: [String: Any] = ["ts": now - 4 * 86_400]
        func tracker(_ id: Int, _ name: String, key: String, status: String, kind: String) -> [String: Any] {
            ["id": id, "name": name, "image": "\(art)/\(id + 1)", "plexKey": key, "targetKind": kind, "status": status,
             "addMode": "download", "removeMode": "after", "removeAfterDays": 7, "maxSize": 100, "intervalHours": 6.0,
             "initialMode": "all", "truncated": false, "lastChecked": now - 3_600, "nextCheck": now + 18_000,
             "lastError": NSNull(), "counts": counts]
        }
        let trackers: [[String: Any]] = [
            tracker(1, "Road Trip", key: "pl_road", status: "active", kind: "new"),
            tracker(2, "Rainy Sundays", key: "pl_rain", status: "paused", kind: "existing"),
        ]

        switch (method, path) {
        // library
        case ("GET", "/api/plex/library/recent"): return (200, palbums)
        case ("GET", "/api/plex/library/tracks"): return (200, ["tracks": ptracks, "total": ptracks.count] as [String: Any])
        case ("GET", "/api/plex/library/albums"): return (200, ["albums": palbums, "total": palbums.count] as [String: Any])
        case ("GET", "/api/plex/library/artists"):
            let names = ["Cobalt Garden", "June Atlas", "Lantern Avenue", "Mira Vale", "The Quiet Hours", "Velvet Transit"]
            let list: [[String: Any]] = names.indices.map { i in
                ["ratingKey": "\(2000 + i)", "title": names[i], "thumb": "/api/plex/thumb/\(i)"]
            }
            return (200, ["artists": list, "total": list.count] as [String: Any])
        case ("GET", "/api/plex/library/search"): return (200, Array(ptracks.prefix(3)))
        // playlists
        case ("GET", "/api/plex/playlists"): return (200, playlists)
        case ("GET", "/api/spotify/reader-health"): return (200, ["state": "ok"])
        case ("GET", "/api/spotify/playlist-preview"):
            let pv: [[String: Any]] = [
                ["title": "Saltwater Static", "artist": "Mira Vale", "inLibrary": false],
                ["title": "Glass Harbor", "artist": "Lantern Avenue", "inLibrary": true],
                ["title": "Neon Orchard", "artist": "Cobalt Garden", "inLibrary": false],
                ["title": "Northbound", "artist": "June Atlas", "inLibrary": true],
                ["title": "Late Ferry", "artist": "The Quiet Hours", "inLibrary": true],
            ]
            return (200, ["id": "demo0lantern", "name": "Coastal Drive", "image": "\(art)/4", "total": 5, "truncated": false,
                          "inLibrary": 3, "toDownload": 2, "tracks": pv] as [String: Any])
        case ("POST", "/api/plex/playlists/from-album"):
            return (200, ["ok": true, "existing": false, "playlist": "Demo album", "queued": 0, "total": 10, "alreadyOwned": 10] as [String: Any])
        case ("POST", "/api/plex/playlists/sync-spotify"):
            return (200, ["playlist": "Coastal Drive", "queued": 2, "total": 5, "alreadyOwned": 3] as [String: Any])
        case ("GET", "/api/trackers"): return (200, trackers)
        case ("POST", "/api/trackers"): return (200, ["tracker": trackers[0]])
        // lyrics
        case ("GET", "/api/lyrics"):
            return (200, ["synced": NSNull(), "source": "demo",
                          "plain": "Under the overpass the streetlights hum\nA bus pulls out before the morning comes\nI count the windows till the city's gone\nAnd hum the chorus of a borrowed song\n\nOh the night is long, the road is longer\nEvery stop I wait a little longer"] as [String: Any])
        case ("GET", "/api/lyrics/scan"):
            let missing: [[String: Any]] = Array(ptracks.suffix(5))
            let data: [String: Any] = ["total": 9184, "withLyrics": 8512, "missing": missing, "missingCount": 668,
                                       "blacklisted": 14, "scanned_at": now - 5_400]
            return (200, ["running": false, "fresh": true, "error": NSNull(), "data": data] as [String: Any])
        case ("GET", "/api/lyrics/job"):
            let running = screen == "music.lyrics.job" || screen == "music.lyrics.pill"
            let results: [[String: Any]] = [
                ["artist": "Mira Vale", "title": "Saltwater Static", "status": "saved", "reason": ""],
                ["artist": "The Quiet Hours", "title": "Quiet Engine", "status": "instrumental", "reason": "no vocals"],
                ["artist": "Cobalt Garden", "title": "Neon Orchard", "status": "not_found", "reason": "no match on any source"],
                ["artist": "June Atlas", "title": "Porchlight", "status": "saved", "reason": ""],
            ]
            let summary: [String: Any] = ["saved": 2, "instrumental": 1, "not_found": 1]
            return (200, ["running": running, "status": running ? "running" : "done", "total": running ? 40 : 4, "done": running ? 17 : 4,
                          "summary": summary, "results": results, "started_at": now - 300, "label": running ? "all missing" : "4 selected",
                          "errors": 0] as [String: Any])
        case ("GET", "/api/lyrics/blacklist"):
            return (200, [["rating_key": "4100", "artist": "The Quiet Hours", "title": "Tide Table (Interlude)", "added_at": now - 86_400]])
        case ("POST", "/api/lyrics/fetch"): return (200, ["ok": true, "total": 668] as [String: Any])
        // explore: browse by genre
        case ("GET", "/api/spotify/browse/genres"):
            return (200, ["genres": ["pop", "hip-hop", "indie", "electronic", "r&b", "rock", "jazz", "folk", "soul"]])
        case ("GET", "/api/spotify/recommendations"):
            return (200, ["genre": query["seed_genres"] ?? "pop", "chartTracks": tracks, "chartAlbums": albums, "artists": [Any]()] as [String: Any])
        default: break
        }

        if path.hasPrefix("/api/plex/library/album/") {
            let names = ["Streetlight Hymn", "Paper Moons", "Last Stop, Westbound", "Overpass", "Slow Signals", "Copper Sky"]
            var t: [[String: Any]] = []
            for i in 1...6 {
                let lossy = i == 4
                let size: Int = lossy ? 5_400_000 : 28_000_000 + i * 900_000
                let row: [String: Any] = ["ratingKey": "\(5000 + i)", "title": names[i - 1], "artist": "Lantern Avenue",
                                          "duration": 180_000 + i * 9_000, "index": i, "codec": lossy ? "opus" : "flac", "size": size]
                t.append(row)
            }
            return (200, ["title": "Night Bus Home", "artist": "Lantern Avenue", "year": 2026, "thumb": "/api/plex/thumb/1", "tracks": t] as [String: Any])
        }
        if path.hasPrefix("/api/plex/playlists/"), path.hasSuffix("/origins") {
            let auto: [String: Any] = [
                "4004": ["tracker": "Road Trip", "trackerId": 1, "addedAt": now - 36_000] as [String: Any],
                "4006": ["tracker": "Road Trip", "trackerId": 1, "addedAt": now - 60_000, "goneSince": now - 7_200] as [String: Any],
            ]
            let mine = path.contains("pl_road")
            return (200, ["trackers": mine ? [trackers[0]] : [[String: Any]](), "auto": mine ? auto : [String: Any]()] as [String: Any])
        }
        if path.hasPrefix("/api/plex/playlists/"), path.hasSuffix("/merge"), method == "POST" {
            return (200, ["added": 31, "skipped": 4, "deletedSource": false] as [String: Any])
        }
        if path.hasPrefix("/api/plex/playlists/"), method == "GET" { return (200, ptracks) }
        if path.hasPrefix("/api/trackers/"), method == "GET" {
            let id = Int(path.split(separator: "/").last ?? "1") ?? 1
            var t = trackers[id == 2 ? 1 : 0]
            t["items"] = items
            t["log"] = [log1, log2, log3]
            return (200, t)
        }
        if path.hasPrefix("/api/trackers/"), path.hasSuffix("/check") {
            return (200, ["summary": ["added": 1, "queued": 1]] as [String: Any])
        }
        if path.hasPrefix("/api/trackers/"), path.hasSuffix("/stop") { return (200, ["removed": 0]) }
        return nil
    }
}
