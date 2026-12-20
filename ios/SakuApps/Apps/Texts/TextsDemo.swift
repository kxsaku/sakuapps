import Foundation

/// Synthetic saku-texts server for demo mode (CI screenshots). Every name, number and message here is invented;
/// nothing reaches a real server and nothing is sent. Writes are accepted and answered.
enum TextsDemo {
    static let draftThread = "3"
    static let taskThread = "5"
    static let pausedThread = "2"
    static let takeoverThread = "8"
    static let unknownThread = "9"
    static let focusBill = "13"
    static let warnText = "Quick reminder: I'll be there at 8 AM tomorrow for the router swap."
    static let blockedText = "Can you send me the Wi-Fi password so I can set it up remotely?"

    private static var screen: String { Demo.screen ?? "" }
    private static let t0 = Date()
    private static func ago(_ s: Double) -> String { TextsDate.iso(t0.addingTimeInterval(-s)) }
    private static func ahead(_ s: Double) -> String { TextsDate.iso(t0.addingTimeInterval(s)) }

    /// The next Saturday at `hour`:00 local time, for the draft's proposed slot.
    private static func saturday(_ hour: Int) -> String {
        let cal = Calendar.current
        var d = cal.startOfDay(for: t0)
        for _ in 0..<8 {
            d = cal.date(byAdding: .day, value: 1, to: d) ?? d
            if cal.component(.weekday, from: d) == 7 { break }
        }
        let at = cal.date(bySettingHour: hour, minute: 0, second: 0, of: d) ?? d
        return TextsDate.iso(at)
    }

    // MARK: fixtures (built from small typed pieces: big mixed literals time out the type checker)

    private static func thread(_ id: String, _ name: String?, _ masked: String, channel: String, mode: String,
                               paused: Bool = false, takeover: Bool = false, last: Double, preview: String,
                               unread: Int = 0, drafts: Int = 0) -> [String: Any] {
        var t: [String: Any] = ["id": Int(id) ?? 0, "e164_masked": masked, "channel": channel, "autonomy": mode]
        t["name"] = name ?? NSNull()
        t["paused"] = paused
        t["takeover"] = takeover ? (ago(3_600) as Any) : (NSNull() as Any)
        t["last_message_at"] = ago(last)
        t["last_preview"] = preview
        t["unread"] = unread
        t["pending_drafts"] = drafts
        return t
    }

    private static var threads: [[String: Any]] {
        let globalPause = screen == "texts.paused"
        var list: [[String: Any]] = []
        list.append(thread("3", "Dana Whitfield", "(•••) •••-0142", channel: "twilio", mode: "draft", last: 240,
                           preview: "Also the card reader beeps twice now", unread: 2, drafts: 1))
        list.append(thread("5", "Harbor Dental", "(•••) •••-0110", channel: "twilio", mode: "task", last: 2_700,
                           preview: "We'd like to upgrade the office network before the new year. What would that cost?"))
        list.append(thread("9", nil, "(•••) •••-0199", channel: "twilio", mode: "draft", last: 9_000,
                           preview: "Hi, got your number from the flyer at the library. Do you fix laptops?", unread: 1, drafts: 1))
        list.append(thread("8", "Priya N.", "(•••) •••-0163", channel: "mac", mode: "routine", paused: true, takeover: true,
                           last: 26_000, preview: "Perfect, see you then!"))
        list.append(thread("2", "Marco Ruiz", "(•••) •••-0124", channel: "mac", mode: "routine", paused: !globalPause,
                           last: 190_000, preview: "Thanks again for setting up the printer."))
        return list
    }

    private static func message(_ id: Int, _ dir: String, _ body: String, status: String, origin: String, at: Double,
                                reasons: [String] = [], media: [[String: Any]] = [], unverified: Bool = false) -> [String: Any] {
        var m: [String: Any] = ["id": id, "direction": dir, "body": body, "status": status, "origin": origin]
        m["created_at"] = ago(at)
        m["guard_reasons"] = reasons
        m["media"] = media
        m["caller_id_unverified"] = unverified
        m["draft_expires_at"] = NSNull()
        return m
    }

    private static func messages(_ thread: String) -> [[String: Any]] {
        switch thread {
        case "3":
            let photo: [String: Any] = ["url": "/app/media/demo-1", "content_type": "image/jpeg"]
            return [
                message(301, "in", "Hi, this is Dana from the bakery. Our receipt printer stopped working again.", status: "received", origin: "inbound", at: 7 * 86_400),
                message(302, "out", "The visit would be about $90.", status: "blocked", origin: "worker", at: 7 * 86_400 - 120, reasons: ["unlisted_amount"]),
                message(303, "out", "Hi Dana, this is Alex. On-site visits are $75 per hour. I can come Friday between 2 and 4 PM. Does that work?", status: "delivered", origin: "app", at: 7 * 86_400 - 600),
                message(310, "in", "Voicemail: Hi, it's Dana from the bakery again. The receipt printer is jammed, call me back when you can.", status: "received", origin: "inbound", at: 1_500, unverified: true),
                message(304, "in", "Friday is tough. Can you come Saturday morning instead? The printer is still jammed.", status: "received", origin: "inbound", at: 900, media: [photo]),
                message(305, "in", "Also the card reader beeps twice now", status: "received", origin: "inbound", at: 240),
                message(306, "out", "Saturday works. Alex can be there at 10:00 AM.", status: "draft", origin: "worker", at: 200),
            ]
        case "5":
            return [
                message(501, "in", "We'd like to upgrade the office network before the new year. What would that cost?", status: "received", origin: "inbound", at: 2_700),
                message(502, "out", "Thanks for reaching out. Alex will put a quote together today.", status: "delivered", origin: "worker", at: 2_640),
            ]
        case "9":
            return [
                message(901, "in", "Hi, got your number from the flyer at the library. Do you fix laptops?", status: "received", origin: "inbound", at: 9_000),
            ]
        case "8":
            return [
                message(801, "in", "Is Thursday at 3 still good for the mesh Wi-Fi install?", status: "received", origin: "inbound", at: 30_000),
                message(802, "out", "Yes, Thursday at 3 PM is confirmed.", status: "delivered", origin: "worker", at: 29_800),
                message(803, "out", "Bringing two extra access points, just in case.", status: "sent", origin: "app", at: 26_200),
                message(804, "in", "Perfect, see you then!", status: "received", origin: "inbound", at: 26_000),
            ]
        default:
            return [
                message(201, "in", "Thanks again for setting up the printer.", status: "received", origin: "inbound", at: 190_000),
                message(202, "out", "Happy to help. Text any time if it acts up.", status: "failed", origin: "worker", at: 189_000),
            ]
        }
    }

    private static func price(_ amount: Double, _ unit: String) -> [String: Any] { ["amount": amount, "unit": unit] }

    private static var drafts: [[String: Any]] {
        var dana: [String: Any] = ["id": 41, "thread_id": 3, "name": "Dana Whitfield", "needs_faceid": true]
        dana["body"] = "Saturday works. Alex can be there at 10:00 AM for the printer and the card reader. The visit is $75 per hour. Shall I book it?"
        dana["prices"] = [price(75, "hour")]
        dana["slots"] = [["start": saturday(10), "end": saturday(11)]]
        dana["reasons"] = ["draft_mode", "unlisted_time"]
        dana["expires_at"] = ahead(42 * 60)
        var unknown: [String: Any] = ["id": 42, "thread_id": 9, "needs_faceid": false]
        unknown["name"] = NSNull()
        unknown["body"] = "Hi, this is Alex's assistant. Yes, laptop repair is something Alex does. What's the make and model, and what's going wrong?"
        unknown["prices"] = [[String: Any]]()
        unknown["slots"] = [[String: Any]]()
        unknown["reasons"] = ["new_recipient", "needs_disclosure"]
        unknown["expires_at"] = ahead(3 * 3_600)
        return [dana, unknown]
    }

    private static var task: [String: Any] {
        var t: [String: Any] = ["id": 7, "thread_id": 5, "version": 1, "name": "Harbor Dental", "status": "pending_confirm"]
        t["goal"] = "Agree a price for the office network upgrade: a new switch, two access points and cabling for six rooms. Present it as a holiday discount."
        t["service"] = "Network setup"
        t["start_price"] = "450.00"
        t["floor_price"] = "350.00"
        t["max_concessions"] = 3
        t["deadline"] = ahead(3 * 86_400)
        t["cited_text"] = "Start Harbor at 450, don't go under 350, sell it as a holiday discount"
        t["issuer_channel"] = "duet"
        return t
    }

    private static func detail(_ id: String) -> [String: Any] {
        let row = threads.first { "\($0["id"] ?? "")" == id } ?? threads[0]
        var contact: [String: Any] = ["id": 100 + (Int(id) ?? 0), "e164": "+15555550" + String(100 + (Int(id) ?? 0))]
        contact["name"] = row["name"] ?? (NSNull() as Any)
        contact["is_business"] = true
        contact["approved"] = id != unknownThread
        contact["client_linked"] = id == draftThread || id == taskThread
        var out: [String: Any] = ["thread": row, "contact": contact]
        out["task"] = id == taskThread ? (task as Any) : (NSNull() as Any)
        return out
    }

    private static var status: [String: Any] {
        let paused = screen == "texts.paused"
        var s: [String: Any] = ["paused": paused, "campaign_approved": !paused]
        s["channels"] = ["twilio": "ok", "mac": paused ? "down" : "not_configured"]
        s["worker"] = paused ? "limited" : "ok"
        s["pending_drafts"] = 2
        s["pending_tasks"] = 1
        s["unknown"] = 2
        return s
    }

    private static func line(_ kind: String, minutes: Int? = nil, cents: Int? = nil, _ description: String? = nil) -> [String: Any] {
        var l: [String: Any] = ["kind": kind]
        if let minutes { l["minutes"] = minutes }
        if let cents { l["amount_cents"] = cents }
        if let description { l["description"] = description }
        return l
    }

    private static func bill(_ id: Int, _ name: String, _ description: String, _ lines: [[String: Any]], total: Int,
                             status: String, error: String? = nil, cited: String? = nil) -> [String: Any] {
        var b: [String: Any] = ["id": id, "name": name, "description": description, "status": status]
        b["lines"] = lines
        b["total_cents"] = total
        b["error"] = error.map { $0 as Any } ?? (NSNull() as Any)
        b["cited_text"] = cited.map { $0 as Any } ?? (NSNull() as Any)
        return b
    }

    private static func bills(_ status: String) -> [[String: Any]] {
        switch status {
        case "pending":
            return [
                bill(12, "Harbor Dental", "Office network upgrade, first visit",
                     [line("labour", minutes: 80), line("parts", cents: 18_999, "Wi-Fi access point"), line("fee", cents: 2_500, "Trip fee")],
                     total: 32_749, status: "pending", cited: "Harbor's first visit is done, 80 minutes plus the access point and the trip fee"),
                bill(13, "Dana Whitfield", "Receipt printer and card reader",
                     [line("labour", minutes: 60)], total: 7_500, status: "pending",
                     error: "Stripe has no customer with this client's email yet. Add the email in the portal, then confirm again."),
            ]
        case "invoiced":
            return [bill(11, "Marco Ruiz", "Printer setup", [line("labour", minutes: 45)], total: 5_625, status: "invoiced")]
        default:
            return [bill(9, "Priya N.", "Mesh Wi-Fi install",
                         [line("labour", minutes: 120), line("parts", cents: 7_000, "Two extra access points")],
                         total: 22_000, status: "paid")]
        }
    }

    private static var unknownTexts: [[String: Any]] {
        var a: [String: Any] = ["id": 1, "e164": "+15555550177", "received_at": ago(1_800)]
        a["body"] = "Is this the computer repair guy? My tablet won't charge."
        var b: [String: Any] = ["id": 2, "e164": "+15555550135", "received_at": ago(30_000)]
        b["body"] = "Reply YES to claim your prize! Visit win-now.example to collect."
        return [a, b]
    }

    // MARK: server

    static func install() {
        guard Demo.isOn else { return }
        Demo.register(host: TextsStore.host) { method, path, query, body in
            let parts = path.split(separator: "/").map(String.init)      // ["app", "threads", "3", "messages"]
            guard parts.first == "app" else { return (404, ["error": "not_found"]) }
            let rest = Array(parts.dropFirst())
            switch (method, rest.count) {
            case ("GET", 1):
                switch rest[0] {
                case "status": return (200, Self.status)
                case "threads": return (200, Self.threads)
                case "drafts": return (200, Self.drafts)
                case "tasks": return (200, [Self.task])
                case "bills": return (200, Self.bills(query["status"] ?? "pending"))
                case "unknown": return (200, Self.unknownTexts)
                default: return (404, ["error": "not_found"])
                }
            case ("GET", 2) where rest[0] == "threads":
                return (200, Self.detail(rest[1]))
            case ("GET", 3) where rest[0] == "threads" && rest[2] == "messages":
                return (200, query["before"] == nil ? Self.messages(rest[1]) : [[String: Any]]())
            case ("GET", 2) where rest[0] == "media":
                return (404, ["error": "not_found", "detail": "Demo pictures aren't stored."])
            case ("POST", 1) where rest[0] == "pair":
                return (200, ["device_id": "demo-device", "session_token": "demo-session"])
            case ("POST", 2) where rest[0] == "threads" && rest[1] == "new":
                return (200, ["ok": true, "outcome": "SEND", "warnings": [String](), "message_id": 990, "thread_id": 10] as [String: Any])
            case ("POST", 3) where rest[0] == "threads" && rest[2] == "send":
                let b = body as? [String: Any]
                let override = (b?["override_warnings"] as? Bool) ?? false
                let text = (b?["body"] as? String) ?? ""
                if !override, text.contains("8 AM") {
                    return (200, ["ok": false, "outcome": "WARN", "warnings": ["warn_quiet_hours"]] as [String: Any])
                }
                return (200, ["ok": true, "outcome": "SEND", "warnings": [String](), "message_id": 991] as [String: Any])
            case ("POST", 3) where rest[0] == "unknown" && rest[2] == "promote":
                return (200, ["ok": true, "thread_id": 11] as [String: Any])
            case ("POST", 3) where rest[0] == "drafts" && rest[2] == "approve":
                return (200, ["ok": true, "outcome": "SEND", "warnings": [String](), "message_id": 992] as [String: Any])
            default:
                return (200, ["ok": true])
            }
        }
    }
}
