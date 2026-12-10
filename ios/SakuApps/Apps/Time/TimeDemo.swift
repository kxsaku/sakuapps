import Foundation
import UIKit

extension Demo {
    /// The demo "now": Thu Dec 10 2026, 11:20 PT. Fixed so screenshots are repeatable.
    static let fixedNow: Date = ISO8601DateFormatter().date(from: "2026-12-10T19:20:00Z")!
}

/// Synthetic SakuTime server for demo mode. Made-up codes and messages only, nothing real.
enum TimeDemo {
    static let today = "2026-12-10"
    static let pastDay = "2026-12-08"
    static let failedDay = "2026-12-09"
    static let holiday = "2026-12-25"
    static let selection = ["2026-12-14", "2026-12-15", "2026-12-16"]
    private static let codesChanged = "1793639640000"            // Nov 2 2026, ms like the server

    private static var overrides: [String: [String: Any]] = [
        "2026-12-04": ["status": "pto", "note": "Long weekend"],
        "2026-12-24": ["status": "holac", "hours": 8.0],
    ]
    private static var paused = false
    private static var codes: [String: [String: String]] = [
        "ukg": ["time_code": "WRK", "hour_type": "REG", "job": "JOB100", "activity": "DEMO.ACT.0001", "start": "08:00"],
        "deltek": ["project": "10000.0001.0000", "acct": "1000-01", "org": "10001", "loc": "HQ",
                   "glc": "GEN", "plc": "NONE", "po": "P000000001", "po_line": "1", "pay_type": "R"],
    ]

    static func install() {
        guard Demo.isOn else { return }
        Demo.register(host: TimeStore.host) { method, path, query, body in
            switch (method, path) {
            case ("GET", "/api/session"): return (200, ["authed": true, "has_pin": true])
            case ("GET", "/api/month"): return (200, month(query["ym"] ?? "2026-12"))
            case ("GET", "/api/runs"): return (200, runs())
            case ("GET", "/api/codes"): return (200, ["codes": codes, "updated_at": codesChanged] as [String: Any])
            case ("PUT", "/api/codes"):
                if let b = body as? [String: [String: String]] { codes = b }
                return (200, ["codes": codes, "updated_at": String(Int(Demo.fixedNow.timeIntervalSince1970 * 1000))] as [String: Any])
            case ("POST", "/api/pause"):
                paused = (body as? [String: Any])?["paused"] as? Bool ?? false
                return (200, ["paused": paused, "pause_flag": false] as [String: Any])
            case ("PUT", "/api/days"):
                let b = body as? [String: Any] ?? [:]
                let dates = b["dates"] as? [String] ?? []
                for d in dates { overrides[d] = b }
                return (200, ["ok": true, "count": dates.count] as [String: Any])
            case ("POST", "/api/logout"), ("POST", "/api/login"), ("POST", "/api/pin/setup"):
                return (200, ["ok": true])
            case ("POST", "/api/login-block/ukg/clear"), ("POST", "/api/login-block/deltek/clear"):
                return (200, ["ok": true])
            case ("POST", "/api/run-batch"):
                return (200, ["ok": true, "message": "Demo: nothing is sent in demo mode.", "skipped": [String]()] as [String: Any])
            default:
                if path.hasPrefix("/shots/") { return (200, shotPNG()) }
                if path.hasPrefix("/api/day/") {
                    let d = String(path.dropFirst("/api/day/".count))
                    if method == "DELETE" { overrides[d] = nil; return (200, ["date": d]) }
                    overrides[d] = body as? [String: Any]
                    return (200, ["date": d, "catchup": d < today ? "Demo: a real run would start in about a minute." as Any : NSNull()] as [String: Any])
                }
                return (200, ["ok": true])
            }
        }
    }

    private static func month(_ ym: String) -> [String: Any] {
        let parts = ym.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let first = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))!
        let count = cal.range(of: .day, in: .month, for: first)!.count
        var days: [[String: Any]] = []
        var recon: [[String: Any]] = []
        var tu = 0.0, td = 0.0
        for i in 0..<count {
            let date = cal.date(byAdding: .day, value: i, to: first)!
            let ds = Dates.iso.string(from: date)
            let wd = cal.component(.weekday, from: date)
            var status = (wd == 1 || wd == 7) ? "off" : "work"
            var hours: Any = status == "work" ? 8.0 as Any : NSNull()
            var source = "default"
            var note: Any = NSNull()
            if ds == holiday || ds == "2026-11-26" {
                status = "holiday"; hours = NSNull(); source = "holiday"
                note = (ds == holiday ? "Christmas Day" : "Thanksgiving Day") as Any
            }
            if let o = overrides[ds] {
                status = o["status"] as? String ?? status
                hours = (status == "work" || status == "holac") ? (o["hours"] as? Double ?? 8.0) as Any : NSNull()
                note = (o["note"] as? String).map { $0 as Any } ?? NSNull()
                source = "override"
            }
            let planned = hours as? Double ?? 0
            var sites: [String: Any] = ["ukg": NSNull(), "deltek": NSNull()]
            if ds < today, status == "work" {
                let ukgFailed = ds == failedDay
                sites["ukg"] = run(ukgFailed ? "failed" : "verified", planned, ukgFailed
                                   ? "Stopped: the UKG page did not load. Nothing was typed."
                                   : "08:00-16:00 WRK, clocks 08:00 ON + 16:00 OFF. Submitted and confirmed after reload.",
                                   shots: ukgFailed ? ["demo-ukg-1209-1.png", "demo-ukg-1209-2.png"] : [])
                sites["deltek"] = run("verified", planned, "\(planned.hoursText) h saved and confirmed after reload.")
                let u = ukgFailed ? nil : planned
                tu += u ?? 0; td += planned
                recon.append(["date": ds, "ukg": u.map { $0 as Any } ?? NSNull(), "deltek": planned, "planned": planned, "mismatch": u != planned])
            }
            days.append(["date": ds, "status": status, "hours": hours, "note": note, "source": source,
                         "start": status == "work" || status == "holac" ? "08:00" as Any : NSNull(),
                         "planned": planned, "sites": sites])
        }
        return ["ym": ym, "today": today, "days": days,
                "reconcile": ["days": recon,
                              "month": ["ukg": tu, "deltek": td, "mismatch": tu != td] as [String: Any],
                              "periods": [["start": "2026-11-28", "end": "2026-12-11", "ukg": tu, "deltek": td,
                                           "mismatch": tu != td] as [String: Any]],
                              "ukg_anchor_known": true] as [String: Any],
                "reminders": [["kind": "signoff", "text": "Month-end: Deltek sign-off runs Dec 31 at 6:00 PM."]],
                "paused": paused, "pause_flag": false, "stage": 4, "default_start": "08:00",
                "active": [String: String](), "now_hm": "11:20", "login_blocked": [String]()]
    }

    private static func run(_ result: String, _ h: Double, _ msg: String, shots: [String] = []) -> [String: Any] {
        ["result": result, "hours": h, "message": msg, "screenshots": shots, "ts": 1_765_000_000]
    }

    /// A plain grey "browser page" so the screenshot viewer has something to show. Drawn, not real.
    private static func shotPNG() -> Data {
        let size = CGSize(width: 900, height: 560)
        let img = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor(white: 0.93, alpha: 1).setFill(); ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.80, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 56))
            UIColor(white: 0.86, alpha: 1).setFill()
            for i in 0..<6 { ctx.fill(CGRect(x: 40, y: 100 + i * 66, width: 820 - i * 60, height: 30)) }
            let text = "Demo screenshot" as NSString
            text.draw(at: CGPoint(x: 40, y: 16), withAttributes: [.font: UIFont.systemFont(ofSize: 22, weight: .semibold),
                                                                .foregroundColor: UIColor.darkGray])
        }
        return img.pngData() ?? Data()
    }

    private static func runs() -> [[String: Any]] {
        let rows: [(String, String, String, String)] = [
            ("2026-12-09", "deltek", "verified", "8 h saved and confirmed after reload."),
            ("2026-12-09", "ukg", "failed", "Stopped: the UKG page did not load. Nothing was typed."),
            ("2026-12-08", "deltek", "verified", "8 h saved and confirmed after reload."),
            ("2026-12-08", "ukg", "verified", "08:00-16:00 WRK. Submitted and confirmed after reload."),
            ("2026-12-07", "deltek", "verified", "8 h saved and confirmed after reload."),
            ("2026-12-07", "ukg", "verified", "08:00-16:00 WRK. Submitted and confirmed after reload."),
        ]
        return rows.enumerated().map { i, r in
            ["id": 200 - i, "ts": 1_765_000_000 - i * 3600, "site": r.1, "kind": "fill", "date": r.0,
             "result": r.2, "hours": 8.0, "message": r.3, "screenshots": "[]"] as [String: Any]
        }
    }
}
