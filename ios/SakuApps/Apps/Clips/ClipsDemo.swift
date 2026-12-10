import Foundation

/// Synthetic SakuClips server for demo mode: invented clips, numbers and pages; generated thumbnails.
enum ClipsDemo {
    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow.timeIntervalSince1970
        let hooks = ["Why rent is never coming down", "The one habit that doubled my savings", "He finally explains the trade",
                     "Nobody talks about this tax rule", "The interview question that ends careers", "This changed how I train"]
        func ev(_ id: Int, _ m: String, _ lvl: String = "info", _ stage: String = "poster", ago: Double) -> [String: Any] {
            ["id": id, "at": now - ago, "level": lvl, "stage": stage, "ref": NSNull(), "message": m]
        }
        let events = [ev(9, "Posted \"The one habit that doubled my savings\" to Instagram", ago: 300),
                      ev(8, "Rendered 3 clips from a finance podcast", "info", "render", ago: 1500),
                      ev(7, "YouTube upload retry 1 of 5 (timeout)", "warn", ago: 4000),
                      ev(6, "Learned: finance beats gaming on Instagram this week", "info", "perf", ago: 7200)]
        Demo.register(host: ClipsStore.host) { method, path, query, _ in
            if path.hasPrefix("/media/thumb/") {
                return (200, TunnelDemo.picture(seed: Int(path.split(separator: "/").last ?? "0") ?? 0))
            }
            switch (method, path) {
            case ("GET", "/api/auth"): return (200, ["setup": false, "authed": true])
            case ("GET", "/api/pulse"): return (200, ["stamp": "demo", "review": 0, "post": 0, "ui": 0])
            case ("GET", "/api/overview"):
                return (200, ["actions": ["held": 4],
                              "pipeline": ["queued": 12, "rendering": 2, "scheduled": 21,
                                           "current": ["id": 5, "title": "Market wrap podcast, ep. 212", "status": "render"]],
                              "numbers": ["posted_24h": 46, "posted_7d": 301, "views_total": 278_890, "clips_made_7d": 133],
                              "health": ["worker": true, "worker_age": 12, "ai": true, "disk_free_gb": 2811.4, "paused": false],
                              "events": events] as [String: Any])
            case ("GET", "/api/insights/views"):
                let pts = (0..<41).map { i -> [String: Any] in
                    ["t": now - Double(40 - i) * 15_000, "v": 250_000 + i * 700 + Int(sin(Double(i) / 3) * 900)] }
                return (200, ["range": query["range"] ?? "7d", "series": pts, "total": 278_890, "gain": 28_400,
                              "top": [["platform": "instagram", "views": 9100, "title": hooks[1], "gain": 6200, "clip_id": 2],
                                      ["platform": "youtube", "views": 4300, "title": hooks[0], "gain": 3100, "clip_id": 1],
                                      ["platform": "instagram", "views": 2900, "title": hooks[3], "gain": 2400, "clip_id": 4]],
                              "tracked_posts": 1694] as [String: Any])
            case ("GET", "/api/works"):
                return (200, ["perf": ["n": 1694, "zero": 40,
                                       "winners": [["name": "Finance", "n": 120, "x": 2.4], ["name": "Short (under 30 s)", "n": 300, "x": 1.8],
                                                   ["name": "Interview clips", "n": 90, "x": 1.5]],
                                       "duds": [["name": "Gaming", "n": 60, "x": 0.4], ["name": "Long (over 60 s)", "n": 80, "x": 0.6]],
                                       "alloc": ["podcast": 0.55, "breaking": 0.2, "streamer": 0.15, "bounce": 0.1]],
                              "drives_mix": true,
                              "breaking": ["waves": [["id": 3, "title": "Rate decision surprise", "summary": "Markets react to an unexpected cut; clips are being made from three shows.",
                                                      "magnitude": 8, "status": "riding", "first_seen": now - 5000]]]] as [String: Any])
            case ("GET", "/api/queue"):
                var queued: [[String: Any]] = []
                for i in 0..<5 {
                    let row: [String: Any] = ["id": 10 + i, "hook_text": hooks[i], "title": hooks[i], "duration": 28.0 + Double(i * 7),
                                              "at": now + Double(i + 1) * 3600, "platforms": ["youtube", "instagram", "facebook"]]
                    queued.append(row)
                }
                let sending: [String: Any] = ["clip_id": 30, "title": hooks[5], "platforms": ["youtube"],
                                              "errors": ["youtube: timed out, retrying"], "at": now]
                let scheduled: [String: Any] = ["clip_id": 31, "title": "Repost from a tracked page", "platforms": ["instagram"],
                                                "errors": [String](), "at": now + 9000, "bounce": true]
                let times: [String] = (5...22).map { "\($0):00" }
                let auto: [String: Any] = ["on": true, "times": times, "days": [0, 1, 2, 3, 4, 5, 6],
                                           "platforms": ["youtube": true, "instagram": true, "facebook": true],
                                           "connected": ["youtube": true, "instagram": true, "facebook": true],
                                           "next": now + 1800, "tz": "America/Los_Angeles"]
                let plats = ["instagram", "youtube", "facebook", "instagram"]
                let views = [1200, 340, 12, 880]
                var recent: [[String: Any]] = []
                for i in 0..<4 {
                    let row: [String: Any] = ["id": 90 + i, "platform": plats[i], "url": "https://example.com/p/\(i)",
                                              "posted_at": now - Double(i + 1) * 2400, "views": views[i],
                                              "hook_text": hooks[(i + 2) % 6], "clip_id": 20 + i]
                    recent.append(row)
                }
                let body: [String: Any] = ["queued": queued, "sending": [sending], "scheduled": [scheduled],
                                           "auto": auto, "recent": recent, "now": now]
                return (200, body)
            case ("GET", "/api/requests"):
                let video: [String: Any] = ["title": "Money basics with an expert", "channel": "A podcast", "views": 120_000, "platform": "youtube"]
                var prop: [String: Any] = ["video": video, "start": 812.0, "end": 851.0, "confidence": "high"]
                prop["quote"] = "You don't need to pick winners. You need to own the haystack."
                prop["summary"] = "A clear 40-second explanation with a strong opening line."
                var r3: [String: Any] = ["id": 3, "at": now - 600, "text": "the part where she explains index funds", "status": "proposed"]
                r3["stage"] = NSNull()
                r3["result"] = ["proposal": prop] as [String: Any]
                let r2: [String: Any] = ["id": 2, "at": now - 3600, "text": "best moment from yesterday's stream", "status": "researching", "stage": "Searching 3 platforms"]
                let clip: [String: Any] = ["id": 44, "status": "posted", "hook_text": "This changed how I train"]
                let r1: [String: Any] = ["id": 1, "at": now - 86400, "text": "a clip about sleep and training", "status": "confirmed", "clip": clip]
                let reqs: [[String: Any]] = [r3, r2, r1]
                return (200, reqs)
            case ("GET", "/api/bounce"):
                let users = ["citynotes", "dailyform", "smallwins", "citynotes"]
                let views = [88_000, 41_000, 23_000, 15_000]
                let outliers = [6.2, 3.4, 2.1, 1.7]
                var posts: [[String: Any]] = []
                for i in 0..<4 {
                    var p: [String: Any] = ["id": 200 + i, "username": users[i], "caption": "An invented caption for the demo."]
                    p["thumb"] = NSNull()
                    p["views"] = views[i]
                    p["outlier"] = outliers[i]
                    p["status"] = i == 1 ? "grabbed" : "new"
                    p["kind"] = "reel"
                    p["posted_at"] = now - Double(i + 1) * 20000
                    p["post_state"] = i == 1 ? "scheduled" as Any : NSNull() as Any
                    p["post_at"] = now + 7200
                    posts.append(p)
                }
                let a1: [String: Any] = ["id": 1, "username": "citynotes", "followers": 410_000, "normal_views": 14_000.0, "status": "active", "credit": 1]
                let a2: [String: Any] = ["id": 2, "username": "dailyform", "followers": 96_000, "normal_views": 12_000.0, "status": "active", "credit": 0]
                let auto: [String: Any] = ["on": true, "window": 72, "per_day": 10]
                let up: [String: Any] = ["id": 201, "auto_at": now + 7200, "status": "grabbed", "username": "dailyform"]
                let out: [String: Any] = ["posts": posts, "accounts": [a1, a2], "auto": auto, "upcoming": [up]]
                return (200, out)
            case ("GET", "/api/sources"):
                let s1: [String: Any] = ["id": 1, "kind": "youtube", "title": "Market wrap podcast, ep. 212", "status": "rendering", "creator": "A podcast", "clips": 3, "updated_at": now - 300]
                let s2: [String: Any] = ["id": 2, "kind": "youtube", "title": "Training science, ep. 40", "status": "queued", "creator": "Coach show", "updated_at": now - 3000]
                let srcs: [[String: Any]] = [s1, s2]
                return (200, srcs)
            case ("GET", "/api/creators"):
                let c1: [String: Any] = ["id": 1, "name": "A podcast", "kind": "podcast", "status": "active", "sources": 41, "views": 120_000]
                let c2: [String: Any] = ["id": 2, "name": "Coach show", "kind": "podcast", "status": "active", "sources": 22, "views": 40_000]
                let c3: [String: Any] = ["id": 3, "name": "Late stream", "kind": "streamer", "status": "paused", "sources": 9, "views": 3_100]
                let crs: [[String: Any]] = [c1, c2, c3]
                return (200, crs)
            default: return (200, ["ok": true])
            }
        }
    }
}
