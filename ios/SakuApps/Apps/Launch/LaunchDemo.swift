import Foundation

/// Synthetic SakuLaunch server for demo mode: invented session names, nothing real.
enum LaunchDemo {
    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow.timeIntervalSince1970 * 1000
        var sessions: [[String: Any]] = [
            ["name": "sl-1210-091502", "socket": "sakulaunch", "managed": true, "created_at": now - 25 * 60_000,
             "attached": false, "windows": 1, "is_claude": true, "commands": ["claude"]],
            ["name": "sl-1209-183011", "socket": "sakulaunch", "managed": true, "created_at": now - 17 * 3_600_000,
             "attached": false, "windows": 1, "is_claude": true, "commands": ["claude"]],
            ["name": "builds", "socket": "default", "managed": false, "created_at": now - 3 * 86_400_000,
             "attached": true, "windows": 2, "is_claude": false, "commands": ["bash"]],
        ]
        Demo.register(host: LaunchStore.host) { method, path, _, body in
            switch (method, path) {
            case ("GET", "/api/status"):
                return (200, ["unlocked": true, "has_pin": true, "default_model": "opus", "default_cwd": "/home/saku",
                              "models": ["opus", "sonnet", "haiku"],
                              "claude_auth": ["state": "ok", "ok": true, "dispatchable": true,
                                              "message": "Logged in, 21 days left.", "days_left": 21.0] as [String: Any]]
                       as [String: Any])
            case ("GET", "/api/sessions"): return (200, ["sessions": sessions])
            case ("POST", "/api/device/challenge"): return (200, ["challenge": "demo"])
            case ("POST", "/api/device/verify"): return (200, ["ok": true, "ticket": "demo"] as [String: Any])
            case ("POST", "/api/dispatch"), ("POST", "/api/sessions"):
                let name = ((body as? [String: Any])?["name"] as? String) ?? "sl-1210-112000"
                sessions.insert(["name": name, "socket": "sakulaunch", "managed": true, "created_at": now,
                                 "attached": false, "windows": 1, "is_claude": true, "commands": ["claude"]], at: 0)
                return (200, ["ok": true, "session": name, "url": "https://claude.ai/code/session_DEMO",
                              "warning": NSNull()] as [String: Any])
            case ("GET", "/api/device/keys"):
                return (200, ["devices": [["id": 1, "key_id": "demo", "label": "iPhone", "fingerprint": "7F3A-91C2",
                                           "created_at": now - 86_400_000, "last_used_at": now - 25 * 60_000] as [String: Any]]])
            case ("GET", "/api/audit"):
                return (200, ["audit": [
                    ["ts": now - 25 * 60_000, "action": "Session dispatched", "target": "sl-1210-091502"] as [String: Any],
                    ["ts": now - 17 * 3_600_000, "action": "Session dispatched", "target": "sl-1209-183011"] as [String: Any],
                    ["ts": now - 86_400_000, "action": "device.link", "target": "iPhone 7F3A-91C2"] as [String: Any],
                ]])
            default:
                if path.hasSuffix("/url") { return (200, ["url": "https://claude.ai/code/session_DEMO"]) }
                if method == "DELETE" { return (200, ["ok": true]) }
                return (404, ["error": "not in demo"])
            }
        }
    }
}
