import Foundation

/// Synthetic SakuClips server for demo mode: invented clips, numbers, pages and Studio projects; generated thumbnails.
/// Every write is accepted and answered with a plausible success. Built from small typed pieces so the type checker stays fast.
enum ClipsDemo {
    static var now: Double { Demo.fixedNow.timeIntervalSince1970 }
    static let hooks = ["Why rent is never coming down", "The one habit that doubled my savings", "He finally explains the trade",
                        "Nobody talks about this tax rule", "The interview question that ends careers", "This changed how I train"]

    static func install() {
        guard Demo.isOn else { return }
        Demo.register(host: ClipsStore.host) { method, path, query, body in
            route(method, path, query, body)
        }
    }

    // MARK: router

    static func route(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any) {
        if path.hasPrefix("/media/thumb/") || path.hasPrefix("/media/studio/") && (path.hasSuffix("/thumb") || path.hasSuffix("/pic")) {
            let seed = path.split(separator: "/").compactMap { Int($0) }.first ?? 0
            return (200, TunnelDemo.picture(seed: seed))
        }
        if path.hasPrefix("/media/") { return (404, ["error": "no video in demo mode"]) }
        if path.hasPrefix("/api/studio/") && path != "/api/studio/keys" { return studioRoute(method, path, query, body) }
        if path.hasPrefix("/api/clips/") { return clipRoute(method, path, body) }
        if method == "POST" { return write(path, body) }
        switch path {
        case "/api/auth": return (200, ["setup": false, "authed": true])
        case "/api/pulse": return (200, ["stamp": "demo", "review": 3, "post": 1, "ui": 0])
        case "/api/overview": return (200, overview())
        case "/api/insights/views": return (200, views(query["range"] ?? "24h"))
        case "/api/insights/posted": return (200, posted())
        case "/api/insights/earnings": return (200, earnings())
        case "/api/insights/pipeline": return (200, pipeline(query["kind"] ?? "sources"))
        case "/api/events": return (200, events())
        case "/api/works": return (200, works())
        case "/api/queue": return (200, queue())
        case "/api/burst/preview": return (200, burstPreview())
        case "/api/requests": return (200, requests())
        case "/api/bounce": return (200, bounce())
        case "/api/bounce/reader": return (200, ["account": "readeracct", "session": true] as [String: Any])
        case "/api/sources": return (200, sources())
        case "/api/creators": return (200, creators())
        case "/api/clips": return (200, reviewClips(query["status"] ?? "review"))
        case "/api/music": return (200, music())
        case "/api/campaigns": return (200, campaigns())
        case "/api/stats": return (200, stats())
        case "/api/settings": return (200, settings())
        case "/api/accounts": return (200, accounts())
        case "/api/taste": return (200, taste())
        case "/api/directions": return (200, directions())
        case "/api/studio": return (200, studioHome())
        case "/api/ideas": return (200, ["ideas": ideas()])
        default: return (200, ["ok": true])
        }
    }

    /// Writes: accepted, with the answer the real server gives.
    static func write(_ path: String, _ body: Any?) -> (Int, Any) {
        let b = body as? [String: Any] ?? [:]
        switch path {
        case "/api/autopost":
            var a = autoPost()
            for (k, v) in b { a[k] = v }
            return (200, a)
        case "/api/burst":
            if (b["action"] as? String) == "prefs" {
                var p: [String: Any] = ["youtube": true, "instagram": true, "facebook": false, "gap": 10]
                for (k, v) in (b["prefs"] as? [String: Any] ?? [:]) { p[k] = v }
                return (200, ["burst_prefs": p])
            }
            return (200, ["ok": true])
        case "/api/bounce/auto":
            var a: [String: Any] = ["on": true, "window": 72, "per_day": 3]
            for (k, v) in b { a[k] = v }
            return (200, a)
        case "/api/bounce/grab", "/api/bounce/grab_all":
            return (200, ["queued": (b["ids"] as? [Any])?.count ?? 4])
        case "/api/bounce/accounts": return (200, ["added": ["newpage"]])
        case "/api/bounce/reader": return (200, ["account": "readeracct", "username": "readeracct"])
        case "/api/creators": return (200, ["id": 9, "name": "New creator"])
        case "/api/campaigns": return (200, ["id": 9, "problems": [String]()] as [String: Any])
        case "/api/studio": return (200, ["id": 1])
        case "/api/studio/keys": return (200, ["ok": true, "cloudflare": true])
        case "/api/ideas": return (200, ["id": 9])
        case "/api/alerts/test": return (200, ["bark": true, "push": true, "discord": true])
        case "/api/accounts/youtube/creds": return (200, ["auth_url": "https://example.com/auth"])
        case "/api/accounts/youtube/finish": return (200, ["channel": ["title": "Demo channel"]])
        case "/api/accounts/instagram/connect": return (200, ["username": "demo.page"])
        case "/api/accounts/instagram/test":
            return (200, ["token": ["valid": true], "quota": [4, 50]] as [String: Any])
        default: return (200, ["ok": true])
        }
    }

    // MARK: today

    static func overview() -> [String: Any] {
        let actions: [String: Any] = ["review": 3, "waiting_tap": 1, "handoff": 0, "submit": 1, "held": 2, "drafts": 1]
        let current: [String: Any] = ["id": 5, "title": "Market wrap podcast, ep. 212", "status": "rendering"]
        let pipe: [String: Any] = ["queued": 12, "rendering": 2, "scheduled": 21, "current": current]
        let numbers: [String: Any] = ["posted_24h": 46, "posted_7d": 301, "views_total": 278_890, "clips_made_7d": 133,
                                      "est_earnings": 412.5, "actual_earnings": 180.0]
        let plats: [String: Any] = ["instagram": true, "youtube": true, "facebook": true]
        let health: [String: Any] = ["worker": true, "worker_age": 12, "ai": true, "disk_free_gb": 2811.4, "paused": false, "platforms": plats]
        return ["actions": actions, "pipeline": pipe, "numbers": numbers, "health": health, "events": Array(events().prefix(5))]
    }

    static func events() -> [[String: Any]] {
        func ev(_ id: Int, _ m: String, _ lvl: String, _ stage: String, _ ago: Double) -> [String: Any] {
            ["id": id, "at": now - ago, "level": lvl, "stage": stage, "ref": NSNull(), "message": m]
        }
        return [ev(9, "Posted \"The one habit that doubled my savings\" to Instagram", "info", "poster", 300),
                ev(8, "Rendered 3 clips from a finance podcast", "info", "render", 1500),
                ev(7, "YouTube upload retry 1 of 5 (timeout)", "warn", "poster", 4000),
                ev(6, "Learned: finance beats gaming on Instagram this week", "info", "perf", 7200),
                ev(5, "Source download failed: video unavailable", "error", "fetch", 9000)]
    }

    static func views(_ range: String) -> [String: Any] {
        var pts: [[String: Any]] = []
        var yt: [Int] = [], ig: [Int] = [], fb: [Int] = []
        for i in 0..<41 {
            let v = 250_000 + i * 700 + Int(sin(Double(i) / 3) * 900)
            pts.append(["t": now - Double(40 - i) * 15_000, "v": v])
            yt.append(v * 3 / 10); ig.append(v * 6 / 10); fb.append(v / 10)
        }
        let t1: [String: Any] = ["platform": "instagram", "views": 9100, "title": hooks[1], "gain": 6200, "clip_id": 2, "posted_at": now - 30000,
                                 "url": "https://example.com/p/1"]
        let t2: [String: Any] = ["platform": "youtube", "views": 4300, "title": hooks[0], "gain": 3100, "clip_id": 1, "posted_at": now - 60000]
        let t3: [String: Any] = ["platform": "facebook", "views": 2900, "title": hooks[3], "gain": 2400, "clip_id": 4, "posted_at": now - 90000]
        let plats: [String: Any] = ["youtube": yt, "instagram": ig, "facebook": fb]
        return ["range": range, "series": pts, "platforms": plats, "total": 278_890, "gain": 28_400, "avg": 164,
                "top": [t1, t2, t3], "tracked_posts": 1694, "checked_at": now - 1200]
    }

    static func posted() -> [String: Any] {
        let plats = ["youtube", "instagram", "facebook"]
        var posts: [[String: Any]] = []
        for i in 0..<12 {
            var p: [String: Any] = ["id": 300 + i, "platform": plats[i % 3], "url": "https://example.com/p/\(i)", "posted_at": now - Double(i) * 9000]
            p["views"] = 300 + (i * 977) % 6000
            p["likes"] = 10 + (i * 37) % 400
            p["comments"] = (i * 7) % 40
            p["clip_id"] = 20 + i
            p["title"] = hooks[i % 6]
            p["duration"] = 22.0 + Double((i * 5) % 40)
            posts.append(p)
        }
        let tot: [String: Any] = ["youtube": ["count": 4, "views": 9800, "likes": 410, "comments": 33],
                                  "instagram": ["count": 4, "views": 15400, "likes": 820, "comments": 61],
                                  "facebook": ["count": 4, "views": 2100, "likes": 90, "comments": 8]]
        var days: [[String: Any]] = []
        for d in 0..<14 {
            days.append(["t": now - Double(13 - d) * 86400, "youtube": 10 + d % 5, "instagram": 18 + (d * 3) % 7, "facebook": 6 + d % 3])
        }
        return ["posts": posts, "platforms": tot, "days": days]
    }

    static func earnings() -> [String: Any] {
        let c1: [String: Any] = ["id": 1, "name": "Fitness app launch", "marketplace": "whop", "cpm": 1.5, "status": "active", "views": 182_000, "estimate": 273.0]
        let c2: [String: Any] = ["id": 2, "name": "Budgeting tool", "marketplace": "direct", "cpm": 2.0, "status": "paused", "views": 69_750, "estimate": 139.5]
        let e1: [String: Any] = ["id": 1, "amount": 120.0, "kind": "actual", "at": now - 86400 * 9, "note": "November payout", "campaign": "Fitness app launch"]
        let e2: [String: Any] = ["id": 2, "amount": 60.0, "kind": "actual", "at": now - 86400 * 2, "note": "first week", "campaign": "Budgeting tool"]
        return ["campaigns": [c1, c2], "earnings": [e1, e2]]
    }

    static func pipeline(_ kind: String) -> [String: Any] {
        if kind == "clips" {
            var days: [[String: Any]] = []
            for d in 0..<7 {
                days.append(["t": now - Double(6 - d) * 86400, "posted": 12 + d, "review": d == 6 ? 3 : 0, "rejected": 2 + d % 3, "other": 1])
            }
            return ["kind": "clips", "days": days, "kept": 98, "rejected": 17]
        }
        let lanes = ["podcasts", "politics", "streamers", "news", "comedy"]
        let statuses = ["selected", "transcribed", "fetched", "queued"]
        var items: [[String: Any]] = []
        for i in 0..<6 {
            var r: [String: Any] = ["id": 60 + i, "title": kind == "sources" ? "Invented show, episode \(100 + i)" : hooks[i], "at": now - Double(i) * 4000]
            r["status"] = kind == "sources" ? statuses[i % 4] : "rendering"
            r["lane"] = lanes[i % 5]
            r["views"] = 20_000 + i * 3100
            r["source"] = "Invented show, episode \(100 + i)"
            r["duration"] = 31.0 + Double(i * 4)
            if kind == "scheduled" { r["at"] = now + Double(i + 1) * 3600 }
            items.append(r)
        }
        return ["kind": kind, "items": items]
    }

    static func works() -> [String: Any] {
        let winners: [[String: Any]] = [["name": "Finance", "n": 120, "x": 2.4, "dim": "subject"], ["name": "under 30 s", "n": 300, "x": 1.8, "dim": "length"]]
        let duds: [[String: Any]] = [["name": "Gaming", "n": 60, "x": 0.4, "dim": "subject"], ["name": "over 60 s", "n": 80, "x": 0.6, "dim": "length"]]
        let caps: [String: Any] = ["podcasts": 0.35, "politics": 0.25, "streamers": 0.3, "news": 0.1]
        let record: [String: Any] = ["podcasts": [40, 22], "politics": [18, 20], "streamers": [25, 15], "news": [3, 4]]
        let lane: [[String: Any]] = [["name": "Podcasts", "n": 62, "x": 1.4, "views": 120_000.0], ["name": "Politics", "n": 38, "x": 0.9, "views": 50_000.0]]
        let kinds: [String: Any] = ["lane": lane, "topic": winners, "channel": [[String: Any]](), "length": duds]
        let base: [String: Any] = ["youtube": ["median_views": 310], "instagram": ["median_views": 540], "facebook": ["median_views": 90]]
        let top: [String: Any] = ["clip_id": 2, "title": hooks[1], "lane": "podcasts", "channel": "A podcast", "score": 1.1,
                                  "likes": 820, "comments": 44, "platforms": ["instagram": ["views": 9100]]]
        let bottom: [String: Any] = ["clip_id": 5, "title": hooks[4], "lane": "politics", "channel": "Late show", "score": -1.3,
                                     "likes": 3, "comments": 0, "platforms": ["youtube": ["views": 41]]]
        let perf: [String: Any] = ["at": now - 2400, "n": 1694, "zero": 40, "winners": winners, "duds": duds, "caps": caps, "record": record,
                                   "kinds": kinds, "base": base, "top": [top], "bottom": [bottom]]
        let wc: [String: Any] = ["id": 77, "status": "review", "hook_text": "The cut nobody expected"]
        let wave: [String: Any] = ["id": 3, "title": "Rate decision surprise", "summary": "Markets react to an unexpected cut; clips are being made from three shows.",
                                   "magnitude": 8, "status": "riding", "first_seen": now - 5000, "clips": [wc], "requests": [[String: Any]]()]
        let breaking: [String: Any] = ["waves": [wave], "checked": now - 400, "enabled": true, "autopost": false, "min": 7]
        return ["perf": perf, "drives_mix": true, "breaking": breaking]
    }

    // MARK: post queue

    static func autoPost() -> [String: Any] {
        let times: [String] = ["09:00", "12:00", "15:00", "18:00", "21:00"]
        let plats: [String: Any] = ["youtube": true, "instagram": true, "facebook": true]
        return ["on": true, "times": times, "days": [0, 1, 2, 3, 4, 5, 6], "platforms": plats, "connected": plats,
                "next": now + 1800, "tz": "America/Los_Angeles"]
    }

    static func queue() -> [String: Any] {
        var queued: [[String: Any]] = []
        for i in 0..<5 {
            let row: [String: Any] = ["id": 10 + i, "hook_text": hooks[i], "title": i == 1 ? "Save more without trying" : hooks[i],
                                      "duration": 28.0 + Double(i * 7), "at": now + Double(i + 1) * 3600, "platforms": ["youtube", "instagram", "facebook"]]
            queued.append(row)
        }
        let sending: [String: Any] = ["clip_id": 30, "title": hooks[5], "platforms": ["youtube"], "errors": ["youtube: timed out, retrying"], "at": now]
        let scheduled: [String: Any] = ["clip_id": 31, "title": "Repost from a tracked page", "platforms": ["instagram"], "errors": [String](),
                                        "at": now + 9000, "bounce": true]
        let plats = ["instagram", "youtube", "facebook", "instagram"]
        let views = [1200, 340, 12, 880]
        var recent: [[String: Any]] = []
        for i in 0..<4 {
            let row: [String: Any] = ["id": 90 + i, "platform": plats[i], "url": "https://example.com/p/\(i)", "posted_at": now - Double(i + 1) * 2400,
                                      "views": views[i], "hook_text": hooks[(i + 2) % 6], "clip_id": 20 + i]
            recent.append(row)
        }
        let tap: [String: Any] = ["id": 40, "hook_text": "The app that pays you to walk", "duration": 34.0, "campaign": "Fitness app launch",
                                  "campaign_id": 1, "status": "approved"]
        let sub: [String: Any] = ["id": 5, "campaign": "Fitness app launch", "platform": "instagram", "hook_text": "Ten thousand steps, explained",
                                  "deadline": now + 1260, "post_url": "https://example.com/p/9", "campaign_url": "https://example.com/campaign", "status": "pending"]
        let prefs: [String: Any] = ["youtube": true, "instagram": true, "facebook": false, "gap": 10]
        let burst: [String: Any] = ["on": false]
        return ["queued": queued, "sending": [sending], "scheduled": [scheduled], "auto": autoPost(), "recent": recent, "now": now,
                "tap": [tap], "submissions": [sub], "burst": burst, "burst_prefs": prefs]
    }

    static func burstPreview() -> [String: Any] {
        let lanes = ["podcasts", "politics", "world", "streamers", "news"]
        var clips: [[String: Any]] = []
        for i in 0..<5 {
            let texts: [String: Any] = ["youtube": hooks[i] + "\n\nAn invented description for the demo. #money #podcast",
                                        "instagram": hooks[i] + " #money #podcast #clips"]
            let c: [String: Any] = ["id": 10 + i, "hook": hooks[i], "title": hooks[i], "duration": 28.0 + Double(i * 7), "texts": texts,
                                    "eta": now + Double(i) * 600, "paid": i == 0, "lane": lanes[i]]
            clips.append(c)
        }
        return ["clips": clips, "connected": ["youtube": true, "instagram": true, "facebook": true]]
    }

    // MARK: create

    static func requests() -> [[String: Any]] {
        let video: [String: Any] = ["title": "Money basics with an expert", "channel": "A podcast", "views": 120_000, "platform": "youtube",
                                    "url": "https://example.com/v/1", "duration": 3900.0, "at": now - 86400 * 2, "kind": "link"]
        var prop: [String: Any] = ["video": video, "start": 812.0, "end": 851.0, "length": 39.0, "confidence": "high"]
        prop["quote"] = "You don't need to pick winners. You need to own the haystack."
        prop["summary"] = "A clear 40-second explanation with a strong opening line."
        prop["why_video"] = "The only recent upload where she covers index funds at length."
        prop["why_moment"] = "Starts on the question, ends right after the punchline."
        let alt: [String: Any] = ["platform": "youtube", "title": "Index funds in five minutes", "channel": "Another show", "url": "https://example.com/v/2", "at": now - 86400 * 9]
        let r3: [String: Any] = ["id": 3, "at": now - 600, "text": "the part where she explains index funds", "status": "proposed",
                                 "result": ["proposal": prop, "alternatives": [alt]] as [String: Any]]
        let r2: [String: Any] = ["id": 2, "at": now - 3600, "text": "best moment from yesterday's stream", "status": "researching", "stage": "Searching 3 platforms"]
        let clip: [String: Any] = ["id": 44, "status": "review", "hook_text": "This changed how I train"]
        let r1: [String: Any] = ["id": 1, "at": now - 86400, "text": "a clip about sleep and training", "status": "confirmed", "clip": clip,
                                 "result": ["proposal": prop] as [String: Any]]
        let r0: [String: Any] = ["id": 0, "at": now - 90000, "text": "that viral cooking fail", "status": "failed", "error": "No video matched that description."]
        return [r3, r2, r1, r0]
    }

    // MARK: review

    static func reviewClips(_ status: String) -> [[String: Any]] {
        var out: [[String: Any]] = []
        let n = status == "qa_failed" ? 2 : 3
        for i in 0..<n {
            let scores: [String: Any] = ["overall": 8 - i, "hook": 9 - i, "clarity": 7, "payoff": 8]
            var qa: [String: Any] = [:]
            if status == "qa_failed" { qa["technical"] = ["Speaker's face is cut off for 3 seconds"] }
            var c: [String: Any] = ["id": 50 + i, "hook_text": hooks[i], "title": hooks[i], "caption": "An invented description for the demo.",
                                    "hashtags": ["money", "podcast"], "status": status, "duration": 31.0 + Double(i * 6)]
            c["clip_type"] = ["hot_take", "story", "nugget"][i % 3]
            c["source_title"] = "Invented show, episode \(200 + i)"
            c["scores"] = scores
            c["qa"] = qa
            c["keep_score"] = 7.5
            c["keep_note"] = "Close to clips you kept: one clear idea, strong first line."
            c["transcript"] = "So here is the thing nobody tells you about saving. You do not need more willpower. You need fewer decisions."
            c["campaign"] = i == 2 ? "Fitness app launch" as Any : NSNull() as Any
            c["edit"] = ["reply": "Smoother camera, music lower."] as [String: Any]
            out.append(c)
        }
        return out
    }

    static func music() -> [String: Any] {
        let s1: [String: Any] = ["id": 1, "title": "Night Drive", "artist": "Invented Artist", "lists": ["phonk": 3], "used": 12]
        let s2: [String: Any] = ["id": 2, "title": "Gold Hour", "artist": "Another Name, Guest", "lists": ["viral": 7], "used": 4]
        return ["songs": [s1, s2], "refreshed": now - 7200, "on": true, "ig": true]
    }

    static func clipRoute(_ method: String, _ path: String, _ body: Any?) -> (Int, Any) {
        let parts = path.split(separator: "/").map(String.init)      // api clips <id> <what>
        let id = parts.count > 2 ? Int(parts[2]) ?? 0 : 0
        let what = parts.count > 3 ? parts[3] : ""
        if what == "timeline" {
            var words: [[Any]] = []
            let text = "so here is the thing nobody tells you about saving you do not need more willpower you need fewer decisions and that is it".split(separator: " ")
            for (i, w) in text.enumerated() { words.append([800.0 + Double(i) * 0.45, 800.0 + Double(i) * 0.45 + 0.4, String(w)]) }
            return (200, ["id": id, "start": 802.0, "end": 812.5, "duration": 3900.0, "has_video": true, "fetching": false, "words": words,
                          "title": "Invented show", "section": true, "max_len": 180] as [String: Any])
        }
        if what == "text" {
            let b = body as? [String: Any] ?? [:]
            let posts: [[String: Any]] = [["platform": "instagram", "status": "queued", "caption": "An invented caption #money"],
                                          ["platform": "youtube", "status": "queued", "caption": "An invented description.\n\n#money #podcast"]]
            let tags: [String] = ((b["hashtags"] as? String) ?? "money podcast").split(separator: " ").map(String.init)
            return (200, ["id": id, "hook_text": hooks[id % 6], "title": (b["title"] as? String) ?? hooks[id % 6],
                          "caption": (b["caption"] as? String) ?? "An invented description.", "hashtags": tags, "status": "approved", "posts": posts])
        }
        return (200, ["ok": true])
    }

    // MARK: bounce

    static func bounce() -> [String: Any] {
        let users = ["citynotes", "dailyform", "smallwins", "citynotes"]
        let views = [88_000, 41_000, 23_000, 15_000]
        let outliers = [6.2, 3.4, 2.1, 1.7]
        let kinds = ["reel", "reel", "image", "carousel"]
        var posts: [[String: Any]] = []
        for i in 0..<4 {
            var p: [String: Any] = ["id": 200 + i, "username": users[i], "caption": "An invented caption for the demo."]
            p["thumb"] = NSNull()
            p["views"] = views[i]
            p["likes"] = views[i] / 20
            p["comments"] = views[i] / 400
            p["outlier"] = outliers[i]
            p["status"] = i == 1 ? "grabbed" : "new"
            p["kind"] = kinds[i]
            p["best"] = i < 3
            p["posted_at"] = now - Double(i + 1) * 20000
            p["post_state"] = i == 1 ? "scheduled" as Any : NSNull() as Any
            p["post_at"] = now + 7200
            p["permalink"] = "https://example.com/ig/\(i)"
            if i == 2 { p["dup"] = "a post from last week" }
            posts.append(p)
        }
        let n1: [String: Any] = ["reel": ["normal": 14_000.0], "still": ["normal": 900.0]]
        let a1: [String: Any] = ["id": 1, "username": "citynotes", "followers": 410_000, "normal_views": 14_000.0, "status": "active", "credit": 1,
                                 "checked_at": now - 3000, "norms": n1]
        let a2: [String: Any] = ["id": 2, "username": "dailyform", "followers": 96_000, "normal_views": 12_000.0, "status": "active", "credit": 0,
                                 "checked_at": now - 3000, "norms": ["reel": ["normal": 12_000.0]] as [String: Any]]
        let auto: [String: Any] = ["on": true, "window": 72, "per_day": 3]
        let up: [String: Any] = ["id": 201, "auto_at": now + 7200, "status": "grabbed", "username": "dailyform", "kind": "reel", "post_status": "scheduled"]
        let look: [String: Any] = ["24": 72, "72": 168, "168": 336, "336": 720]
        return ["posts": posts, "accounts": [a1, a2], "auto": auto, "upcoming": [up], "busy": false, "min_x": 3, "lookback": look,
                "cycle": ["end": now + 86400] as [String: Any], "reader_ok_at": now - 5000]
    }

    // MARK: sources / campaigns / stats

    static func sources() -> [[String: Any]] {
        let s1: [String: Any] = ["id": 1, "kind": "own", "url": "https://example.com/v/10", "title": "Market wrap podcast, ep. 212", "status": "rendering",
                                 "creator": "A podcast", "clips": 3, "created_at": now - 3000, "updated_at": now - 300]
        let s2: [String: Any] = ["id": 2, "kind": "own", "url": "https://example.com/v/11", "title": "Training science, ep. 40", "status": "queued",
                                 "creator": "Coach show", "clips": 0, "created_at": now - 6000, "updated_at": now - 3000]
        let s3: [String: Any] = ["id": 3, "kind": "campaign", "url": "https://example.com/v/12", "title": "Launch footage", "status": "failed",
                                 "campaign": "Fitness app launch", "clips": 0, "created_at": now - 9000, "stage_error": "Download blocked (private video)"]
        return [s1, s2, s3]
    }

    static func creators() -> [[String: Any]] {
        let c1: [String: Any] = ["id": 1, "name": "A podcast", "url": "https://example.com/c/1", "kind": "podcast", "platform": "youtube", "status": "active", "sources": 41, "views": 120_000]
        let c2: [String: Any] = ["id": 2, "name": "Coach show", "kind": "podcast", "platform": "youtube", "status": "active", "sources": 22, "views": 40_000]
        let c3: [String: Any] = ["id": 3, "name": "Late stream", "kind": "streamer", "platform": "kick", "status": "blocked", "sources": 9, "views": 3_100,
                                 "blocked_reason": "copyright strike"]
        return [c1, c2, c3]
    }

    static func campaigns() -> [[String: Any]] {
        let brief: [String: Any] = ["content_focus": "Everyday fitness wins", "do": ["Show the app on screen", "Keep it upbeat"], "dont": ["No medical claims"],
                                    "required_hashtags": ["ad", "fitness"], "required_mentions": ["@demoapp"], "min_len": 15, "max_len": 60,
                                    "notes": "Paid per 1k views after approval."]
        let c1: [String: Any] = ["id": 1, "name": "Fitness app launch", "marketplace": "whop", "cpm": 1.5, "budget_used": 0.35, "status": "active",
                                 "url": "https://example.com/campaign", "platforms": ["instagram", "youtube"], "sources": 6, "clips": 14,
                                 "views": 182_000, "estimate": 273.0, "max_payout_per_clip": 50, "brief": brief]
        let c2: [String: Any] = ["id": 2, "name": "Budgeting tool", "marketplace": "direct", "cpm": 2.0, "status": "draft",
                                 "reject_reason": "Budget is 90% used, above your limit.", "platforms": ["instagram"], "sources": 1, "clips": 2,
                                 "views": 69_750, "estimate": 139.5, "brief": ["content_focus": "Saving money"] as [String: Any]]
        return [c1, c2]
    }

    static func stats() -> [String: Any] {
        let g1: [[String: Any]] = [["k": "hot_take", "posts": 120, "views": 90_000, "avg_views": 750.0], ["k": "story", "posts": 80, "views": 41_000, "avg_views": 512.5]]
        let g2: [[String: Any]] = [["k": "instagram", "posts": 400, "views": 180_000, "avg_views": 450.0], ["k": "youtube", "posts": 380, "views": 70_000, "avg_views": 184.2]]
        let g3: [[String: Any]] = [["k": "short", "posts": 700, "views": 230_000, "avg_views": 328.6]]
        var series: [[String: Any]] = []
        for d in 0..<10 { series.append(["d": "2026-12-0\(d)", "posts": 30 + d, "views": 18_000 + d * 1300]) }
        let top: [[String: Any]] = [["platform": "instagram", "url": "https://example.com/p/1", "views": 9100, "hook_text": hooks[1], "clip_type": "story", "clip_id": 2]]
        let earn: [[String: Any]] = [["id": 1, "at": now - 86400 * 9, "amount": 120.0, "note": "November payout"]]
        return ["by_type": g1, "by_platform": g2, "by_variant": g3, "series": series, "top": top, "earnings": earn]
    }

    static func settings() -> [String: Any] {
        var s: [String: Any] = ["niche": "money, fitness, interviews", "active_hours": [8, 22], "rate_band": [1, 3], "max_budget_used": 0.8]
        s["clips_per_source"] = 3; s["min_score"] = 7; s["sources_per_day"] = 4
        s["campaign_post_mode"] = "on_tap"; s["require_review"] = false; s["own_channel_enabled"] = true; s["streamers_enabled"] = true
        s["stream_moments_per_day"] = 6; s["stream_min_clip_views"] = 5000; s["sfx_enabled"] = true; s["sfx_campaign_default"] = false
        s["music_bed_enabled"] = true; s["visuals_enabled"] = true; s["demusic_enabled"] = true; s["translate_foreign"] = true
        s["caption_speaker_colors"] = true; s["ig_trending_audio"] = true; s["ig_audio_volume"] = 20
        s["banned_words"] = ["example"]; s["blocked_campaign_terms"] = ["gambling", "crypto"]
        s["discord_webhook"] = "https://example.com/webhook/..."; s["bark_keys"] = [String]()
        return s
    }

    static func accounts() -> [String: Any] {
        let yt: [String: Any] = ["configured": true, "connected": true, "can_edit": false, "channel": ["title": "Demo channel"], "redirect": "http://127.0.0.1:8765/"]
        let ig: [String: Any] = ["configured": true, "connected": true, "username": "demo.page", "page": "Demo Page",
                                 "scopes": ["instagram_basic", "instagram_content_publish", "pages_show_list"]]
        let fb: [String: Any] = ["connected": true, "page": "Demo Page", "missing": [String](), "instagram_connected": true]
        let keys: [String: Any] = ["cloudflare": false, "cloudflare_account": "", "pexels": true, "pixabay": false]
        return ["youtube": yt, "instagram": ig, "facebook": fb, "keys": keys]
    }

    static func taste() -> [String: Any] {
        let s1: [String: Any] = ["key": "moment", "label": "Picking the moment", "rules": ["Start on the question, not the warm-up.", "One idea per clip."]]
        let s2: [String: Any] = ["key": "title", "label": "Titles", "rules": ["Under 60 characters.", "Say the surprising part first."]]
        let rule: [String: Any] = ["section": "moment", "n": 1, "text": "Start on the question, not the warm-up."]
        let c1: [String: Any] = ["at": now - 4000, "verdict": "reject", "reason": "Starts too slow, cut the first 5 seconds", "hook": hooks[2], "rule": rule]
        let c2: [String: Any] = ["at": now - 9000, "verdict": "approve", "reason": "Perfect length", "hook": hooks[1], "rule": NSNull()]
        var days: [[String: Any]] = []
        for d in 0..<5 { days.append(["day": "2026-12-0\(d + 5)", "kept": 10 + d, "rejected": 5 - d]) }
        let judge: [String: Any] = ["accuracy": 0.78, "keeps_kept": 0.84, "rejects_caught": 0.66, "n": 140, "live_accuracy": 0.74, "live_n": 38,
                                    "on": true, "history": [0.61, 0.7, 0.78]]
        return ["notes": "No clips over 45 seconds.", "sections": [s1, s2], "verdicts": 140, "updated_at": now - 2000, "pending": false,
                "comments": [c1, c2], "days": days, "judge": judge]
    }

    static func directions() -> [[String: Any]] {
        let a: [String: Any] = ["changed": ["Streamer share raised to 35%", "Titles capped at 50 characters"]]
        let d1: [String: Any] = ["id": 2, "at": now - 900, "text": "More streamer clips, shorter titles.", "status": "done",
                                 "reply": "Done: more streamer clips from now on, titles kept short.", "actions": a]
        let d2: [String: Any] = ["id": 1, "at": now - 86400, "text": "Add a split-screen layout for reactions.", "status": "done",
                                 "reply": "That needs new code.", "actions": ["needs_developer": "A split-screen layout option for reaction clips."] as [String: Any]]
        return [d1, d2]
    }

    // MARK: studio

    static func studioHome() -> [String: Any] {
        let voices: [String: Any] = ["am_michael": "Michael (warm US male)", "bf_emma": "Emma (British female)", "saku_mochi": "Mochi (anime presenter girl)"]
        let chars: [String: Any] = ["rin": ["name": "Rin"], "usagi": ["name": "Usagi"]]
        let defaults: [String: Any] = ["format": "long", "minutes": 8, "short_seconds": 50, "voice": "am_michael", "speed": 1.0, "tone": "documentary",
                                       "visuals": "ai", "character": "rotate", "art_style": "cinematic 3D animation, dramatic lighting, no text",
                                       "prefer": "video", "captions": true, "caption_style": "clean", "music": true, "music_volume": -24,
                                       "music_track": NSNull(), "grade": true, "soft_cuts": false, "make_short": true, "review_each_step": true,
                                       "platforms": ["youtube": true, "facebook": true, "instagram": false]]
        let p1: [String: Any] = ["id": 1, "prompt": "What if the Moon disappeared for one day?", "title": "The Day Without a Moon", "stage": "storyboard",
                                 "state": "waiting", "updated_at": now - 1200, "created_at": now - 86400, "thumb": true]
        let p2: [String: Any] = ["id": 2, "prompt": "How deep can a submarine really go?", "title": NSNull(), "stage": "script", "state": "working",
                                 "busy": "Writing the script", "progress": 0.4, "updated_at": now - 60, "created_at": now - 600, "thumb": false]
        let p3: [String: Any] = ["id": 3, "prompt": "The oldest tree on Earth", "title": "The Oldest Tree", "stage": "published", "state": "waiting",
                                 "updated_at": now - 86400 * 3, "created_at": now - 86400 * 5, "thumb": true]
        return ["projects": [p1, p2, p3], "voices": voices, "characters": chars, "tones": ["documentary", "dramatic", "mystery", "calm"],
                "defaults": defaults, "music": ["calm_piano.mp3", "deep_drone.mp3"], "keys": ["cloudflare": false, "pexels": true, "pixabay": false]]
    }

    static func studioProject(_ id: Int) -> [String: Any] {
        let narr = ["Tonight, look up. The Moon is gone.", "Within hours, the tides begin to fall flat.", "Night animals lose their compass.",
                    "And then, just as suddenly, it returns."]
        var scenes: [[String: Any]] = []
        var t = 0.0
        for i in 0..<4 {
            var a: [String: Any] = ["kind": i == 2 ? "video" : "image", "source": i == 2 ? "pexels" : "ai"]
            if i == 1 { a["standin"] = true }
            var s: [String: Any] = ["id": 100 + i, "n": i + 1, "beat": i / 2, "narration": narr[i], "visual": "A night sky over the sea",
                                    "queries": ["night sky ocean"], "onscreen": i == 0 ? "DAY 1" : "", "motion": "auto", "trim_in": 0.0]
            s["locked"] = i == 2; s["start"] = t; s["sec"] = 6.5; s["voiced"] = true; s["asset"] = a; s["has_pic"] = true
            s["alts"] = 4; s["stamp"] = 1000 + i; s["counter"] = NSNull(); s["changed"] = i == 3
            scenes.append(s)
            t += 6.5
        }
        let outline: [[String: Any]] = [["beat": "The sky goes dark", "seconds": 120, "summary": "The first hours without the Moon."],
                                        ["beat": "The tides stop", "seconds": 180, "summary": "What happens to the oceans."]]
        let pitch: [String: Any] = ["titles": ["The Day Without a Moon", "What If the Moon Vanished?"], "angle": "A calm, scientific walk through one strange day.",
                                    "hook": "Open on an empty night sky.", "look": "Moody blue night tones.", "outline": outline,
                                    "counter": ["label": "HOURS", "unit": "h", "start": 0, "decimals": 0], "why": "Space what-ifs do well on long-form."]
        let reply: [String: Any] = ["at": now - 3000, "note": "Make the intro punchier", "reply": "Shortened scene 1 and moved the hook first."]
        let meta: [String: Any] = ["title": "The Day Without a Moon", "description": "What would happen if the Moon vanished for a day?",
                                   "tags": ["space", "moon"], "hashtags": ["space", "whatif"], "thumbnail_text": "NO MOON?", "last_reply": reply,
                                   "chapters": [[0, "The sky goes dark"], [120, "The tides stop"]], "credits": ["Footage: an invented archive"]]
        let facts: [[String: Any]] = [["title": "An invented source about tides", "url": "https://example.com/tides"]]
        let stages = ["pitch", "script", "storyboard", "draft", "final", "published"]
        let posts: [[String: Any]] = [["platform": "youtube", "status": "posted", "url": "https://example.com/yt/1", "views": 1200, "posted_at": now - 86400]]
        let stage = id == 3 ? "published" : (id == 2 ? "script" : "storyboard")
        var p: [String: Any] = ["id": id, "prompt": "What if the Moon disappeared for one day?", "title": "The Day Without a Moon", "stage": stage]
        p["state"] = id == 2 ? "working" : "waiting"
        p["busy"] = id == 2 ? "Writing the script" as Any : NSNull() as Any
        p["progress"] = 0.4
        p["settings"] = (studioHome()["defaults"] as? [String: Any]) ?? [:]
        p["pitch"] = pitch; p["meta"] = meta; p["facts"] = facts; p["scenes"] = scenes; p["total"] = t; p["changed"] = 1
        p["jobs"] = [[String: Any]](); p["draft"] = true; p["draft_key"] = "k1"; p["final"] = id == 3; p["final_key"] = "k2"
        p["thumb"] = true; p["short"] = false; p["short_clip_id"] = NSNull(); p["long_clip_id"] = id == 3 ? 70 as Any : NSNull() as Any
        p["posts"] = id == 3 ? posts : [[String: Any]](); p["updated_at"] = now - 1200; p["stages"] = stages
        return p
    }

    static func studioRoute(_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any) {
        let parts = path.split(separator: "/").map(String.init)      // api studio <id> [what ...]
        let id = parts.count > 2 ? Int(parts[2]) ?? 1 : 1
        if parts.count > 3 && parts[3] == "stamp" {
            return (200, ["stamp": "demo-\(id)", "busy": id == 2 ? "Writing the script" as Any : NSNull() as Any, "progress": 0.4, "state": "waiting"])
        }
        if parts.count > 5 && (parts[5] == "alts" || parts[5] == "search") && method == "GET" {
            var alts: [[String: Any]] = []
            for i in 0..<6 {
                alts.append(["kind": i % 2 == 0 ? "video" : "image", "source": i % 2 == 0 ? "pexels" : "wikimedia", "thumb": NSNull(), "dur": 12.0, "tags": "night sky"])
            }
            return (200, ["alts": alts])
        }
        if parts.count > 3 && parts[3] == "archive" { return (200, ["ok": true]) }
        return (200, studioProject(id))
    }

    static func ideas() -> [[String: Any]] {
        let v1: [String: Any] = ["title": "What if the Moon vanished?", "channel": "An invented channel", "views": 2_400_000, "published": "2024-03-01T00:00:00",
                                 "url": "https://example.com/v/20", "thumb": NSNull(), "same": true, "style": "ai_animation", "short": false]
        let v2: [String: Any] = ["title": "Moon facts in 60 seconds", "channel": "Another channel", "views": 80_000, "published": "2025-06-10T00:00:00",
                                 "url": "https://example.com/v/21", "thumb": NSNull(), "same": false, "style": "stock_footage", "short": true]
        let cov: [String: Any] = ["phrasings": 18, "videos_seen": 412, "languages": "8 languages"]
        let r: [String: Any] = ["verdict": "taken_other_style", "summary": "Made before as stock footage; nobody has done it as AI animation.",
                                "confidence": "medium", "coverage": cov, "videos": [v1, v2], "angles": ["The Moon vanishes for one hour, minute by minute"]]
        let i1: [String: Any] = ["id": 2, "text": "What if the Moon vanished for a day", "status": "done", "created_at": now - 3000, "result": r]
        let i2: [String: Any] = ["id": 1, "text": "The loudest sound ever recorded", "status": "checking", "stage": "Reading the closest videos", "created_at": now - 120]
        return [i1, i2]
    }
}
