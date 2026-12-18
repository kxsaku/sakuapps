import Foundation

/// Synthetic SakuLaunch server for demo mode: invented session names, nothing real.
enum LaunchDemo {
    static let modelOptions: [[String: String]] = [
        ["id": "claude-opus-5-5", "label": "Opus 5.5", "family": "Opus", "note": "Most capable Opus"],
        ["id": "claude-fable-5-2", "label": "Fable 5.2", "family": "Fable", "note": "Newest Fable"],
        ["id": "claude-sonnet-5-5", "label": "Sonnet 5.5", "family": "Sonnet", "note": "Fast and capable"],
        ["id": "claude-haiku-5-5", "label": "Haiku 5.5", "family": "Haiku", "note": "Fastest"],
        ["id": "claude-opus-4-6", "label": "Opus 4.6", "family": "Opus", "note": "Previous Opus"],
        ["id": "claude-sonnet-4-6", "label": "Sonnet 4.6", "family": "Sonnet", "note": "Previous Sonnet"],
        ["id": "claude-opus-4-5", "label": "Opus 4.5", "family": "Opus", "note": "Retires Jan 22, 2027"],
        ["id": "claude-haiku-4-5", "label": "Haiku 4.5", "family": "Haiku", "note": "Previous Haiku"],
    ]
    static var modelIds: [String] { modelOptions.compactMap { $0["id"] } }

    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow.timeIntervalSince1970 * 1000
        var sessions: [[String: Any]] = [
            ["name": "sl-1210-091502", "title": "SakuVision", "socket": "sakulaunch", "managed": true, "created_at": now - 25 * 60_000,
             "attached": false, "windows": 1, "is_claude": true, "commands": ["claude"]],
            ["name": "sl-1209-183011", "socket": "sakulaunch", "managed": true, "created_at": now - 17 * 3_600_000,
             "attached": false, "windows": 1, "is_claude": true, "commands": ["claude"]],
            ["name": "builds", "socket": "default", "managed": false, "created_at": now - 3 * 86_400_000,
             "attached": true, "windows": 2, "is_claude": false, "commands": ["bash"]],
        ]
        let authOK: [String: Any] = ["state": "ok", "ok": true, "dispatchable": true,
                                     "message": "Logged in, 21 days left.", "days_left": 21.0]
        let authExpiring: [String: Any] = ["state": "expiring", "ok": true, "dispatchable": true, "days_left": 3.0,
                                           "message": "Claude Code's login on docker-host expires in 3 days. Run `claude` and `/login` to renew it."]
        let passkeys: [[String: Any]] = [
            ["id": 2, "label": "iPhone", "created_at": now - 40 * 86_400_000, "last_used_at": now - 86_400_000],
            ["id": 1, "label": "Desktop", "created_at": now - 120 * 86_400_000, "last_used_at": NSNull()],
        ]
        let devices: [[String: Any]] = [
            ["id": 2, "key_id": "demo", "label": "iPhone", "fingerprint": "7F3A-91C2",
             "created_at": now - 86_400_000, "last_used_at": now - 25 * 60_000],
            ["id": 1, "key_id": "demo-old", "label": "Old iPhone", "fingerprint": "C04E-2B19",
             "created_at": now - 60 * 86_400_000, "last_used_at": now - 30 * 86_400_000],
        ]
        Demo.register(host: LaunchStore.host) { method, path, _, body in
            switch (method, path) {
            case ("GET", "/api/status"):
                let auth = Demo.screen == "launch.authwarn" ? authExpiring : authOK
                let status: [String: Any] = ["unlocked": true, "has_pin": true, "has_passkeys": true, "needs_enrollment": false,
                                             "default_model": "claude-opus-5-5", "default_cwd": "/home/saku",
                                             "models": Self.modelIds, "model_options": Self.modelOptions, "claude_auth": auth]
                return (200, status)
            case ("GET", "/api/auth/credentials"): return (200, ["passkeys": passkeys])
            case ("POST", "/api/settings/pin"), ("POST", "/api/auth/pin"), ("POST", "/api/auth/lock"):
                return (200, ["ok": true])
            case ("GET", "/api/sessions"): return (200, ["sessions": sessions])
            case ("POST", "/api/settings/model"): return (200, ["ok": true] as [String: Any])
            case ("GET", "/api/notify/setup"):
                return (200, ["server": "https://ntfy.saku.local:9579", "username": "phone", "password": "shown-on-your-phone",
                              "token": "tk_demo", "topic": "saku-apps"] as [String: Any])
            case ("POST", "/api/device/challenge"): return (200, ["challenge": "demo"])
            case ("POST", "/api/device/verify"): return (200, ["ok": true, "ticket": "demo"] as [String: Any])
            case ("POST", "/api/dispatch"), ("POST", "/api/sessions"):
                let name = ((body as? [String: Any])?["name"] as? String) ?? "sl-1210-112000"
                sessions.insert(["name": name, "socket": "sakulaunch", "managed": true, "created_at": now,
                                 "attached": false, "windows": 1, "is_claude": true, "commands": ["claude"]], at: 0)
                return (200, ["ok": true, "session": name, "url": "https://claude.ai/code/session_DEMO",
                              "warning": NSNull()] as [String: Any])
            case ("GET", "/api/widget/token"): return (200, ["token": "demo-widget-token"])
            case ("GET", "/api/device/keys"):
                return (200, ["devices": devices])
            case ("GET", "/api/audit"):
                return (200, ["audit": [
                    ["ts": now - 25 * 60_000, "action": "Session dispatched", "target": "sl-1210-091502"] as [String: Any],
                    ["ts": now - 17 * 3_600_000, "action": "Session dispatched", "target": "sl-1209-183011"] as [String: Any],
                    ["ts": now - 20 * 3_600_000, "action": "Session killed", "target": "`sl-1209-101500` on socket `sakulaunch`"] as [String: Any],
                    ["ts": now - 86_400_000, "action": "device.link", "target": "iPhone 7F3A-91C2"] as [String: Any],
                    ["ts": now - 2 * 86_400_000, "action": "settings.model", "target": "claude-opus-5-5"] as [String: Any],
                ]])
            default:
                if path.hasSuffix("/url") { return (200, ["url": "https://claude.ai/code/session_DEMO"]) }
                if method == "DELETE" {
                    if path.hasPrefix("/api/sessions/"), let name = path.split(separator: "/").last.map(String.init) {
                        sessions.removeAll { ($0["name"] as? String) == name }
                    }
                    return (200, ["ok": true])
                }
                return (404, ["error": "not in demo"])
            }
        }
    }
}
