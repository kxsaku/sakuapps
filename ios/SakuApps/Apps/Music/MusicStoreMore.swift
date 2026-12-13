import Foundation
import SwiftUI

/// Library, playlists, live trackers, lyrics, browse-by-genre and the live queue stream.
/// Every route and body mirrors ~/sakumusic/app.py; wording of toasts mirrors frontend/src/store/useStore.js.
extension MusicStore {

    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    /// Server-relative paths (Plex thumbs are "/api/plex/thumb/...") become absolute URLs on this server.
    func absURL(_ s: String?) -> URL? {
        guard let s, !s.isEmpty else { return nil }
        if s.hasPrefix("http") { return URL(string: s) }
        return URL(string: s, relativeTo: api.base)?.absoluteURL
    }

    // MARK: library (Plex)

    func refreshLibraryStats() async {
        if let s: MLibraryStats = try? await api.getCached(Snap.libStats) { libStats = s }
    }
    func libraryRecent() async throws -> [MPlexAlbum] { try await api.getCached(Snap.libRecent) }
    func libraryTracks(page: Int) async throws -> MTrackPage { try await api.get("api/plex/library/tracks?page=\(page)") }
    func libraryAlbums(page: Int) async throws -> MAlbumPage { try await api.get("api/plex/library/albums?page=\(page)") }
    func libraryArtists(page: Int) async throws -> MArtistListPage { try await api.get("api/plex/library/artists?page=\(page)") }
    func searchLibrary(_ q: String) async throws -> [MPlexTrack] { try await api.get("api/plex/library/search?q=\(Self.enc(q))") }
    func plexAlbum(_ key: String) async throws -> MPlexAlbumDetail { try await api.get("api/plex/library/album/\(key)") }

    // MARK: playlists

    func loadPlaylists() async {
        do {
            let p: [MPlaylist] = try await api.getCached(Snap.playlists)
            playlists = p
        } catch is CancellationError {
        } catch { if playlists.isEmpty { report(error) } }
        playlistsLoaded = true
    }

    func playlistTracks(_ key: String) async throws -> [MPlexTrack] { try await api.get("api/plex/playlists/\(key)") }
    func origins(_ key: String) async -> MOrigins? { try? await api.get("api/plex/playlists/\(key)/origins") }

    @discardableResult
    func createPlaylist(_ title: String) async -> Bool {
        do {
            _ = try await api.raw("POST", "api/plex/playlists", json: ["title": title, "trackKeys": [String]()] as [String: Any])
            toaster.show("Playlist created", tone: .ok)
            await loadPlaylists()
            return true
        } catch { toaster.show("Failed to create playlist", tone: .bad); return false }
    }

    /// Make a Plex playlist from an album (album order). Owned songs go in now; missing ones download
    /// and join as they land. Returns the playlist's key when it exists already, or nil while it is being built.
    struct AlbumPlaylistResult: Decodable { let playlist: String?; let plexKey: String?; let queued: Int?; let existing: Bool?; let alreadyOwned: Int? }
    func playlistFromAlbum(_ a: MAlbum, name: String) async -> AlbumPlaylistResult? {
        do {
            let r: AlbumPlaylistResult = try await api.send("POST", "api/plex/playlists/from-album",
                                                            json: ["albumId": a.id, "name": name] as [String: Any], timeout: 60)
            let pl = r.playlist ?? name
            if r.existing == true {
                toaster.show("\u{201C}\(pl)\u{201D} is already a playlist", tone: .ok)
            } else if let q = r.queued, q > 0 {
                toaster.show("Playlist \u{201C}\(pl)\u{201D} made; \(q) song\(q == 1 ? "" : "s") join\(q == 1 ? "s" : "") as \(q == 1 ? "it downloads" : "they download")", tone: .ok, seconds: 4)
                (a.tracks?.items ?? []).filter { state($0) == .available }.forEach { requested.insert($0.id) }
                await loadQueue()
            } else {
                toaster.show("Playlist \u{201C}\(pl)\u{201D} is in Plexamp", tone: .ok)
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)   // the server builds it in the background
            await loadPlaylists()
            return r
        } catch { report(error); return nil }
    }

    @discardableResult
    func deletePlaylist(_ key: String) async -> Bool {
        do {
            _ = try await api.raw("DELETE", "api/plex/playlists/\(key)")
            toaster.show("Playlist deleted", tone: .ok)
            await loadPlaylists()
            return true
        } catch { report(error); return false }
    }

    func mergePlaylist(_ src: String, into dest: String, deleteSource: Bool) async -> MMergeResult? {
        do {
            let r: MMergeResult = try await api.send("POST", "api/plex/playlists/\(src)/merge",
                                                     json: ["destKey": dest, "deleteSource": deleteSource] as [String: Any], timeout: 120)
            let added = r.added ?? 0
            let skipped = (r.skipped ?? 0) > 0 ? ", \(r.skipped ?? 0) already there" : ""
            toaster.show("Added \(added) track\(added == 1 ? "" : "s")\(skipped)\(r.deletedSource == true ? " · source deleted" : "")", tone: .ok)
            await loadPlaylists()
            return r
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Add to playlist failed" : error.localizedDescription, tone: .bad)
            return nil
        }
    }

    func removeFromPlaylist(_ key: String, itemIds: [String]) async -> Bool {
        do {
            struct R: Decodable { let removed: Int? }
            let r: R = try await api.send("POST", "api/plex/playlists/\(key)/remove-items", json: ["playlistItemIDs": itemIds], timeout: 60)
            toaster.show("Removed \(r.removed ?? itemIds.count) from playlist", tone: .ok)
            await loadPlaylists()
            return true
        } catch { toaster.show("Remove failed", tone: .bad); return false }
    }

    func copyToPlaylist(_ dest: String, ratingKeys: [String]) async -> Bool {
        do {
            struct R: Decodable { let added: Int?; let skipped: Int? }
            let r: R = try await api.send("POST", "api/plex/playlists/\(dest)/add-tracks", json: ["ratingKeys": ratingKeys], timeout: 60)
            let added = r.added ?? 0
            let skipped = (r.skipped ?? 0) > 0 ? ", \(r.skipped ?? 0) already there" : ""
            toaster.show("Copied \(added) track\(added == 1 ? "" : "s")\(skipped)", tone: .ok)
            await loadPlaylists()
            return true
        } catch { toaster.show("Copy failed", tone: .bad); return false }
    }

    /// PERMANENT: deletes the files from the library (server: /api/library/tracks/delete).
    func deleteFromLibrary(ratingKeys: [String]) async -> Bool {
        do {
            struct R: Decodable { let deleted: Int? }
            let r: R = try await api.send("POST", "api/library/tracks/delete", json: ["ratingKeys": ratingKeys], timeout: 120)
            let n = r.deleted ?? ratingKeys.count
            toaster.show("Permanently deleted \(n) track\(n == 1 ? "" : "s")", tone: .ok)
            await loadPlaylists()
            return true
        } catch { toaster.show("Delete failed", tone: .bad); await loadPlaylists(); return false }
    }

    func renameTrack(ratingKey: String, title: String) async -> Bool {
        do {
            _ = try await api.raw("PUT", "api/library/tracks/\(ratingKey)/title", json: ["title": title])
            toaster.show("Track renamed", tone: .ok)
            return true
        } catch { toaster.show("Rename failed", tone: .bad); return false }
    }

    // MARK: Spotify import

    func previewSpotify(_ url: String) async throws -> MSpotifyPreview {
        try await api.get("api/spotify/playlist-preview?url=\(Self.enc(url))")
    }

    /// newOnly: the playlist holds only the not-owned songs. createPlaylist: build a Plex playlist at all.
    func syncSpotify(url: String, name: String, newOnly: Bool, createPlaylist: Bool) async -> Bool {
        do {
            let d: MSyncResult = try await api.send("POST", "api/plex/playlists/sync-spotify",
                                                    json: ["url": url, "name": name, "newOnly": newOnly, "createPlaylist": createPlaylist] as [String: Any],
                                                    timeout: 120)
            let n = d.queued ?? 0
            let s = n == 1 ? "" : "s"
            let owned = (d.alreadyOwned ?? 0) > 0 ? ", \(d.alreadyOwned ?? 0) already owned" : ""
            let pl = d.playlist ?? name
            let msg: String
            if !createPlaylist {
                msg = n > 0 ? "Adding \(n) new song\(s) to your library\(owned), no playlist created"
                            : "Nothing new to add, you already own all \(d.total ?? 0) songs"
            } else if newOnly {
                msg = n > 0 ? "Downloading \(n) new track\(s)\(owned) into playlist \u{201C}\(pl)\u{201D}"
                            : "Nothing new to download, you already own all \(d.total ?? 0) tracks"
            } else {
                msg = n > 0 ? "Importing \u{201C}\(pl)\u{201D}, downloading \(n) track\(s)\(owned)"
                            : "Building \u{201C}\(pl)\u{201D} from your library"
            }
            toaster.show(msg, tone: .ok, seconds: 5)
            await loadQueue()
            return true
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Import failed" : error.localizedDescription, tone: .bad)
            return false
        }
    }

    // MARK: live trackers

    func loadTrackers() async {
        if let t: [MTracker] = try? await api.getCached(Snap.trackers) { trackers = t }
        trackersLoaded = true
    }
    func tracker(_ id: Int) async throws -> MTracker { try await api.get("api/trackers/\(id)") }
    func readerHealth() async -> MReaderHealth? { try? await api.get("api/spotify/reader-health") }

    func createTracker(url: String, target: String, plexKey: String?, name: String, settings: MTrackerSettings) async -> Bool {
        var body = settings.body(includeInitial: true)
        body["url"] = url
        body["target"] = target
        body["name"] = name
        if let plexKey { body["plexKey"] = plexKey }
        do {
            struct R: Decodable { let tracker: MTracker }
            let r: R = try await api.send("POST", "api/trackers", json: body, timeout: 60)
            toaster.show("Tracking \u{201C}\(r.tracker.name ?? name)\u{201D}, first check running now", tone: .ok, seconds: 5)
            await loadTrackers()
            return true
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Could not start tracking" : error.localizedDescription, tone: .bad)
            return false
        }
    }

    func updateTracker(_ id: Int, _ s: MTrackerSettings) async -> Bool {
        do {
            _ = try await api.raw("PUT", "api/trackers/\(id)", json: s.body(includeInitial: false))
            toaster.show("Tracking settings saved", tone: .ok)
            await loadTrackers()
            return true
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Could not save settings" : error.localizedDescription, tone: .bad)
            return false
        }
    }

    /// check | pause | resume | stop. Toast wording mirrors the website.
    func trackerAction(_ id: Int, _ action: String, _ body: [String: Any] = [:]) async -> Bool {
        do {
            let (data, _) = try await api.raw("POST", "api/trackers/\(id)/\(action)", json: body, timeout: action == "check" ? 120 : 30)
            let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let summary = obj["summary"] as? [String: Any] ?? [:]
            let kinds: [(String, String)] = [("added", "added"), ("queued", "downloading"), ("removed", "removed"), ("gone", "left Spotify")]
            var parts: [String] = []
            for pair in kinds {
                let n = (summary[pair.0] as? NSNumber)?.intValue ?? 0
                if n > 0 { parts.append("\(n) \(pair.1)") }
            }
            let removed = (obj["removed"] as? NSNumber)?.intValue ?? 0
            let msg: String
            switch action {
            case "check": msg = parts.isEmpty ? "Checked: no changes" : "Checked: " + parts.joined(separator: ", ")
            case "pause": msg = "Tracking paused"
            case "resume": msg = "Tracking resumed"
            case "stop": msg = removed > 0 ? "Tracking stopped, \(removed) auto-added song\(removed == 1 ? "" : "s") removed from the playlist" : "Tracking stopped"
            default: msg = "Done"
            }
            toaster.show(msg, tone: .ok)
            await loadTrackers()
            if action == "stop" && removed > 0 { await loadPlaylists() }
            return true
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Action failed" : error.localizedDescription, tone: .bad)
            return false
        }
    }

    func deleteTracker(_ id: Int) async -> Bool {
        do {
            _ = try await api.raw("DELETE", "api/trackers/\(id)")
            toaster.show("Tracker removed", tone: .ok)
            await loadTrackers()
            return true
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Could not remove tracker" : error.localizedDescription, tone: .bad)
            return false
        }
    }

    // MARK: lyrics

    func trackLyrics(artist: String, title: String, album: String?, durationMs: Int?) async -> MTrackLyrics? {
        var path = "api/lyrics?artist=\(Self.enc(artist))&title=\(Self.enc(title))"
        if let album, !album.isEmpty { path += "&album=\(Self.enc(album))" }
        if let durationMs, durationMs > 0 { path += "&duration=\(durationMs)" }
        return try? await api.get(path)
    }

    func lyricsScan(force: Bool) async -> MLyricsScan? { try? await api.get("api/lyrics/scan" + (force ? "?force=1" : "")) }

    @discardableResult
    func pollLyricsJob() async -> MLyricsJob? {
        guard let j: MLyricsJob = try? await api.get("api/lyrics/job") else { return nil }
        if j != lyricsJob { lyricsJob = j }
        return j
    }

    /// Starts a server-side job. Returns the number of tracks queued, or nil (toast already shown).
    func startLyricsFetch(ratingKeys: [String]?, label: String) async -> Int? {
        var body: [String: Any] = ["label": label]
        if let ratingKeys { body["ratingKeys"] = ratingKeys } else { body["all"] = true }
        do {
            struct R: Decodable { let total: Int? }
            let r: R = try await api.send("POST", "api/lyrics/fetch", json: body, timeout: 60)
            let n = r.total ?? 0
            toaster.show("Fetching lyrics for \(n) track\(n == 1 ? "" : "s")…", tone: .ok)
            await pollLyricsJob()
            return n
        } catch {
            toaster.show(error.localizedDescription.isEmpty ? "Fetch failed to start" : error.localizedDescription, tone: .bad)
            return nil
        }
    }

    func cancelLyricsJob() async {
        _ = try? await api.raw("POST", "api/lyrics/job/cancel", json: [String: Any]())
        await pollLyricsJob()
    }

    func lyricsBlacklist() async -> [MLyricsBlacklisted] { (try? await api.get("api/lyrics/blacklist")) ?? [] }
    func blacklistLyrics(_ t: MPlexTrack) async {
        _ = try? await api.raw("POST", "api/lyrics/blacklist", json: ["ratingKey": t.key, "artist": t.artist ?? "", "title": t.title ?? ""])
    }
    func unblacklistLyrics(_ key: String) async {
        _ = try? await api.raw("DELETE", "api/lyrics/blacklist/\(key)")
    }

    // MARK: explore: browse by genre

    func genres() async -> [String] {
        let g: MGenreList? = try? await api.get("api/spotify/browse/genres")
        return g?.genres ?? []
    }
    func genreData(_ g: String) async throws -> MGenreData {
        try await api.get("api/spotify/recommendations?seed_genres=\(Self.enc(g))&limit=10")
    }

    // MARK: live queue (server-sent events)

    /// Same stream the website keeps open: a snapshot on connect, then one event per row change. Reconnects
    /// with the website's backoff (1, 2, 5, then 15 s). The 10 s snapshot poll stays on as the safety net.
    func streamQueue() async {
        if Demo.isOn { return }
        let backoff: [UInt64] = [1, 2, 5, 15]
        var attempt = 0
        while !Task.isCancelled {
            do {
                var req = URLRequest(url: api.url("api/download/queue"))
                req.timeoutInterval = 90                         // the server pings every 30 s
                req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
                for (k, v) in api.extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
                let (bytes, resp) = try await api.session.bytes(for: req)
                guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                attempt = 0
                liveStream = true
                for try await line in bytes.lines {
                    guard line.hasPrefix("data:") else { continue }
                    let payload = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    guard let d = payload.data(using: .utf8),
                          let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { continue }
                    handleQueueEvent(obj)
                }
            } catch is CancellationError {
                break
            } catch {}
            liveStream = false
            if Task.isCancelled { break }
            let wait = backoff[min(attempt, backoff.count - 1)]
            attempt += 1
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
        }
        liveStream = false
    }

    private func handleQueueEvent(_ e: [String: Any]) {
        let type = e["type"] as? String ?? ""
        switch type {
        case "snapshot":
            if let q = e["queue"], let d = try? JSONSerialization.data(withJSONObject: q),
               let rows = try? JSONDecoder().decode([MQueueRow].self, from: d), rows != queue {
                queue = rows
            }
            if let a = e["activity"], let d = try? JSONSerialization.data(withJSONObject: a),
               let act = try? JSONDecoder().decode(MActivity.self, from: d), act != activity {
                activity = act
            }
        case "progress", "complete", "error":
            guard let id = (e["id"] as? NSNumber)?.intValue else { return }
            if let i = queue.firstIndex(where: { $0.id == id }) {
                var r = queue[i]
                if let s = e["status"] as? String { r.status = s }
                if let p = (e["progress"] as? NSNumber)?.doubleValue { r.progress = p }
                if let s = e["step"] as? String { r.step = s }
                if let f = e["fmt"] as? String { r.fmt = f }
                if let m = e["error"] as? String { r.error = m }
                if type == "complete" { r.progress = 1 }
                queue[i] = r
            } else if type != "complete" {
                Task { await loadQueue() }                   // a row queued after our last snapshot
            }
            if type == "complete" {
                recentDone = Array((recentDone + [Date().timeIntervalSince1970]).suffix(40))
            }
        case "soulseek_batch":
            if (e["state"] as? String) == "start" {
                let n = (e["count"] as? NSNumber)?.intValue ?? 0
                activity = MActivity(phase: "soulseek_batch", paused: activity?.paused,
                                     soulseek: MActivity.Batch(total: n, fetched: 0, elapsed: 0), tiers: activity?.tiers)
            } else {
                activity = MActivity(phase: "idle", paused: activity?.paused, soulseek: nil, tiers: activity?.tiers)
            }
        default:
            break
        }
    }

    /// Songs per second over the recent completions, or nil until there is enough evidence (website rule: 3+).
    var completionRate: Double? {
        guard recentDone.count >= 3, let first = recentDone.first, let last = recentDone.last else { return nil }
        let span = last - first
        return span > 0 ? Double(recentDone.count - 1) / span : nil
    }
}
