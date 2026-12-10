import Foundation

/// Synthetic SakuLearn server for demo mode: invented courses, teachers and assignments. Nothing real.
enum LearnDemo {
    static func install() {
        guard Demo.isOn else { return }
        let now = Demo.fixedNow
        let iso = ISO8601DateFormatter()
        func at(_ hours: Double) -> String { iso.string(from: now.addingTimeInterval(hours * 3600)) }
        let host = "https://canvas.example.edu"
        func orNull(_ v: Any?) -> Any { v ?? NSNull() }

        func course(_ id: Int, _ name: String, _ score: Double?, _ grade: String?) -> [String: Any] {
            ["id": id, "name": name, "code": String(name.split(separator: ":").first ?? "").trimmingCharacters(in: .whitespaces),
             "status": "active", "is_service": false, "current_score": orNull(score),
             "current_grade": orNull(grade), "term_name": "Fall 2026", "workflow_state": "available"]
        }

        let courses: [[String: Any]] = [
            course(501, "WRIT 110 : Writing About Places", 93.4, "A"),
            course(502, "DATA 140 : Statistics in Practice", 86.2, "B"),
            course(503, "GEOL 101 : Earth Systems", 78.9, "C"),
            course(504, "MUS 120 : Listening to Film", nil, nil),
            ["id": 590, "name": "Student Success Center", "code": "SSC", "status": "active", "is_service": true,
             "current_score": NSNull(), "current_grade": NSNull(), "term_name": "Default Term"] as [String: Any],
            ["id": 480, "name": "HIST 100 : Cities Through Time", "code": "HIST 100", "status": "completed", "is_service": false,
             "current_score": 91.0, "current_grade": "A", "term_name": "Spring 2026"] as [String: Any],
        ]

        func a(_ id: Int, _ c: Int, _ name: String, _ dueH: Double?, _ pts: Double, state: String = "unsubmitted",
               score: Double? = nil, types: String = "[\"online_upload\"]", quiz: Int? = nil, missing: Bool = false,
               locked: Bool = false) -> [String: Any] {
            let cname: String = (courses.first { ($0["id"] as? Int) == c }?["name"] as? String) ?? ""
            let code: String = String(cname.split(separator: ":").first ?? "").trimmingCharacters(in: .whitespaces)
            let null = NSNull()
            var d: [String: Any] = [:]
            d["id"] = id; d["course_id"] = c; d["name"] = name
            d["due_at"] = orNull(dueH.map { at($0) })
            d["points_possible"] = pts; d["sub_state"] = state
            d["score"] = orNull(score)
            d["graded_at"] = orNull(score != nil ? at(-30) : nil)
            d["submitted_at"] = orNull(state == "unsubmitted" ? nil : at(-40))
            d["html_url"] = "\(host)/courses/\(c)/assignments/\(id)"
            d["late"] = 0; d["missing"] = missing ? 1 : 0; d["excused"] = 0
            d["locked_for_user"] = locked ? 1 : 0
            d["lock_explanation"] = locked ? "This assignment was locked Dec 6 at 11:59pm." : ""
            d["quiz_id"] = orNull(quiz)
            d["discussion_topic_id"] = null
            d["submission_types_json"] = types
            d["course_name"] = cname; d["course_code"] = code
            d["description"] = "<p>Write a 900 to 1,200 word essay about a place you know well. Describe it through at least three senses, then explain how it has changed.</p><ul><li>Use two outside sources</li><li>MLA format</li><li>Submit as a PDF or Word file</li></ul>"
            d["rubric_json"] = "[{\"description\":\"Sensory detail\",\"points\":30},{\"description\":\"Argument about change\",\"points\":40},{\"description\":\"Sources and MLA\",\"points\":20},{\"description\":\"Mechanics\",\"points\":10}]"
            if score != nil {
                d["submission_comments_json"] = "[{\"author_name\":\"Prof. Alder\",\"comment\":\"Strong opening image. Tighten the second section.\",\"created_at\":\"\(at(-28))\"}]"
            }
            return d
        }
        func ann(_ id: Int, _ c: Int, _ title: String, _ h: Double) -> [String: Any] {
            ["id": id, "title": title, "course_id": c, "course_name": "WRIT 110 : Writing About Places", "posted_at": at(h),
             "author_name": "Prof. Alder",
             "message": "<p>Starting next week, office hours are on Thursday from 2 to 4 pm in room 214, or by video.</p><p>Bring a draft of Essay 3 if you want feedback before it is due.</p>"]
        }
        func gpaBlock() -> [String: Any] {
            ["gpa": 3.25, "courses_counted": 3, "cumulative_gpa": 3.41, "cumulative_courses_counted": 9,
             "courses": [["course_id": 501, "course_name": "WRIT 110 : Writing About Places", "code": "WRIT 110", "score": 93.4, "grade": "A", "gpa": 4.0] as [String: Any],
                         ["course_id": 502, "course_name": "DATA 140 : Statistics in Practice", "code": "DATA 140", "score": 86.2, "grade": "B", "gpa": 3.0] as [String: Any],
                         ["course_id": 503, "course_name": "GEOL 101 : Earth Systems", "code": "GEOL 101", "score": 78.9, "grade": "C", "gpa": 2.0] as [String: Any]],
             "completed": [["course_id": 480, "course_name": "HIST 100 : Cities Through Time", "code": "HIST 100", "term_name": "Spring 2026",
                            "score": 91.0, "grade": "A", "gpa": 4.0] as [String: Any],
                           ["course_id": 470, "course_name": "ART 101 : Seeing and Drawing", "code": "ART 101", "term_name": "Fall 2025",
                            "score": 84.0, "grade": "B", "gpa": 3.0] as [String: Any]]] as [String: Any]
        }
        func item(_ id: Int, _ t: String, _ type: String, _ cid: Int?, _ done: Bool) -> [String: Any] {
            ["id": id, "title": t, "type": type, "html_url": "\(host)/courses/501/modules/items/\(id)", "external_url": NSNull(),
             "content_id": orNull(cid), "completed": done ? 1 : 0]
        }
        func convo(_ id: Int, _ s: String, _ who: String, _ last: String, _ h: Double, _ unread: Bool, _ ctx: String) -> [String: Any] {
            ["id": id, "subject": s, "workflow_state": unread ? "unread" : "read", "last_message": last, "last_message_at": at(h),
             "message_count": 2, "participants": [["id": 1, "name": "You"] as [String: Any], ["id": 2, "name": who] as [String: Any]], "context_name": ctx]
        }

        let today = [a(9101, 501, "Essay 3: A Place You Know", 12.6, 100), a(9102, 502, "Quiz 9: Confidence Intervals", 10.0, 20, types: "[\"online_quiz\"]", quiz: 77)]
        let tomorrow = [a(9103, 503, "Lab 8: Plate Boundaries", 36.6, 25)]
        let week = [a(9104, 504, "Listening Journal 6", 60.6, 10, types: "[\"online_text_entry\"]"),
                    a(9105, 502, "Problem Set 10", 84.6, 40), a(9106, 501, "Peer Review: Essay 3", 108.6, 15, types: "[\"discussion_topic\"]")]
        let next = [a(9107, 503, "Midterm 2 Study Guide", 180.6, 0, types: "[\"none\"]"), a(9108, 502, "Project Proposal", 204.6, 50)]
        let awaiting = [a(9109, 504, "Listening Journal 5", -50, 10, state: "submitted", types: "[\"online_text_entry\"]")]
        let missing = [a(9110, 503, "Lab 7: Rock Cycle", -70, 25, missing: true)]
        let locked = [a(9111, 502, "Quiz 7: Sampling", -100, 20, types: "[\"online_quiz\"]", quiz: 70, missing: true, locked: true)]
        let graded = [a(9120, 501, "Essay 2: Small Objects", -200, 100, state: "graded", score: 94),
                      a(9121, 502, "Problem Set 9", -150, 40, state: "graded", score: 33),
                      a(9122, 503, "Lab 6: Minerals", -170, 25, state: "graded", score: 19)]
        let all = today + tomorrow + week + next + awaiting + missing + locked + graded

        let dashboard: [String: Any] = [
            "courses": courses,
            "gpa": gpaBlock(),
            "grouped_upcoming": ["overdue": [] as [Any], "in_progress": [] as [Any], "today": today, "tomorrow": tomorrow, "this_week": week,
                                 "next_week": next, "later": [] as [Any], "no_date": [] as [Any], "awaiting_grade": awaiting, "locked": locked,
                                 "missing": missing + locked] as [String: Any],
            "missing": missing,
            "announcements": [ann(1, 501, "Office hours move to Thursday", -20)],
            "activity": [
                ["type": "announcement", "title": "Office hours move to Thursday", "course_id": 501, "course_name": "WRIT 110 : Writing About Places",
                 "timestamp": at(-20), "id": 1, "author": "Prof. Alder"] as [String: Any],
                ["type": "graded", "title": "Essay 2: Small Objects", "course_id": 501, "course_name": "WRIT 110 : Writing About Places",
                 "timestamp": at(-30), "id": 9120, "score": 94, "points_possible": 100, "grade": "94"] as [String: Any],
                ["type": "graded", "title": "Problem Set 9", "course_id": 502, "course_name": "DATA 140 : Statistics in Practice",
                 "timestamp": at(-44), "id": 9121, "score": 33, "points_possible": 40, "grade": "33"] as [String: Any],
                ["type": "graded", "title": "Lab 6: Minerals", "course_id": 503, "course_name": "GEOL 101 : Earth Systems",
                 "timestamp": at(-70), "id": 9122, "score": 19, "points_possible": 25, "grade": "19"] as [String: Any],
            ],
            "last_sync": ["started_at": at(-0.05), "completed_at": at(-0.04), "status": "completed", "items_synced": 124] as [String: Any],
        ]

        let dayF: DateFormatter = { let f = DateFormatter(); f.timeZone = LTime.zone; f.dateFormat = "yyyy-MM-dd"; return f }()
        let nameF: DateFormatter = { let f = DateFormatter(); f.timeZone = LTime.zone; f.locale = Locale(identifier: "en_US"); f.dateFormat = "EEE"; return f }()
        let hours: [Double] = [3.5, 1.2, 2.4, 0.5, 4.0, 0, 0.8, 2.2, 1.0, 3.1, 0.4, 0, 1.6, 2.8]
        let forecast: [String: Any] = [
            "days": hours.enumerated().map { i, h -> [String: Any] in
                let d = now.addingTimeInterval(Double(i) * 86400)
                return ["date": dayF.string(from: d), "day_name": nameF.string(from: d), "day_num": i,
                        "intensity": h >= 3 ? "heavy" : (h >= 1.5 ? "moderate" : (h > 0 ? "light" : "none")), "total_hours": h,
                        "assignments": i == 0 ? [["id": 9101, "name": "Essay 3: A Place You Know", "course_name": "WRIT 110", "estimated_hours": 3.0] as [String: Any],
                                                 ["id": 9102, "name": "Quiz 9: Confidence Intervals", "course_name": "DATA 140", "estimated_hours": 0.5] as [String: Any]] : [] as [[String: Any]]]
            },
            "this_week_summary": ["assignments": 6, "hours": 12.4, "intensity": "moderate"] as [String: Any],
        ]

        let modules: [[String: Any]] = [
            ["id": 1, "name": "Week 14: Revising for Place", "state": "started", "items_count": 5, "items_completed_count": 3,
             "items": [item(1, "Before you start", "SubHeader", nil, false), item(2, "Reading: The Art of Noticing", "Page", nil, true),
                       item(3, "Lecture video: Showing Change", "ExternalTool", nil, true), item(4, "Essay 3: A Place You Know", "Assignment", 9101, false),
                       item(5, "Peer Review: Essay 3", "Discussion", nil, false)]] as [String: Any],
            ["id": 2, "name": "Week 13: Sources", "state": "completed", "items_count": 3, "items_completed_count": 3,
             "items": [item(6, "Library guide", "ExternalUrl", nil, true), item(7, "MLA quick sheet", "File", nil, true)]] as [String: Any],
        ]

        let conversations: [[String: Any]] = [
            convo(77, "Final project rubric", "Prof. Alder", "The rubric for the final portfolio is posted. Read the reflection section closely.", -3, true, "WRIT 110 : Writing About Places"),
            convo(78, "Lab group for week 15", "Sam Ortiz", "Want to pair up for the field lab? I can drive.", -26, false, "GEOL 101 : Earth Systems"),
            convo(79, "Problem Set 9 regrade", "Dr. Fenn", "I've updated your score on question 4.", -80, false, "DATA 140 : Statistics in Practice"),
        ]

        Demo.register(host: LearnStore.host) { method, path, query, body in
            if let r = LearnDemoParts.handle(method, path, query, body) { return r }
            switch (method, path) {
            case ("GET", "/api/auth/status"): return (200, ["unlocked": true, "pin_set": true])
            case ("GET", "/api/dashboard"): return (200, dashboard)
            case ("GET", "/api/sync/status"):
                return (200, ["progress": ["status": "idle", "step": "Complete", "percent": 100] as [String: Any],
                              "last_sync": dashboard["last_sync"] as Any, "token_status": "ok", "token_error_at": NSNull()] as [String: Any])
            case ("GET", "/api/sync/history"):
                return (200, (0..<6).map { i in ["started_at": at(-Double(i) * 0.034 - 0.05), "completed_at": at(-Double(i) * 0.034 - 0.04),
                                                 "status": "completed", "items_synced": 124 - i * 3] as [String: Any] })
            case ("POST", "/api/sync/start"): return (200, ["success": true, "type": "quick"] as [String: Any])
            case ("GET", "/api/forecast"): return (200, forecast)
            case ("GET", "/api/inbox/unread"): return (200, ["unread_count": "1"])
            case ("GET", "/api/inbox"):
                let scope = query["scope"] ?? "inbox"
                return (200, scope == "unread" ? conversations.filter { ($0["workflow_state"] as? String) == "unread" } : (scope == "inbox" ? conversations : []))
            case ("GET", "/api/grades"): return (200, gpaBlock())
            case ("GET", "/api/analytics/productivity"):
                return (200, ["total_submissions": 48, "avg_hours_before_due": 19.5, "current_streak": 4, "longest_streak": 11,
                              "timing": ["early": 21, "on_time": 17, "last_minute": 8, "late": 2]] as [String: Any])
            case ("GET", "/api/calendar"):
                return (200, ["events": [["id": 1, "title": "Field trip: Coastal Bluffs", "start_at": at(60), "end_at": at(66), "context_code": "course_503"] as [String: Any]],
                              "assignments": all] as [String: Any])
            case ("GET", "/api/search"):
                return (200, ["courses": [] as [Any], "assignments": [["id": 9101, "name": "Essay 3: A Place You Know", "due_at": at(12.6), "course_id": 501, "course_name": "WRIT 110 : Writing About Places"] as [String: Any],
                                                             ["id": 9120, "name": "Essay 2: Small Objects", "due_at": at(-200), "course_id": 501, "course_name": "WRIT 110 : Writing About Places"] as [String: Any]],
                              "announcements": [["id": 1, "title": "Essay 3 office hours", "posted_at": at(-20), "course_id": 501, "course_name": "WRIT 110 : Writing About Places"] as [String: Any]],
                              "modules": [] as [Any]] as [String: Any])
            default: break
            }
            let parts = path.split(separator: "/").map(String.init)      // ["api", ...]
            if parts.count == 3, parts[1] == "assignments", let id = Int(parts[2]) {
                if let x = all.first(where: { ($0["id"] as? Int) == id }) { return (200, x) }
                return (404, ["error": "Assignment not found"])
            }
            if parts.count == 3, parts[1] == "inbox", let id = Int(parts[2]), let c = conversations.first(where: { ($0["id"] as? Int) == id }) {
                return (200, ["id": id, "subject": c["subject"] as Any, "participants": c["participants"] as Any,
                              "messages": [["id": 1, "author_id": 2, "created_at": at(-5), "body": "Hello everyone,\n\nThe rubric for the final portfolio is posted under Week 15. Read the reflection section closely: it is worth a third of the grade.", "attachments": [["id": 5, "display_name": "Portfolio rubric.pdf", "url": "\(host)/files/5"] as [String: Any]]] as [String: Any],
                                           ["id": 2, "author_id": 1, "created_at": at(-3), "body": "Thanks, I'll read it tonight.", "attachments": [] as [Any]] as [String: Any]]] as [String: Any])
            }
            if parts.count >= 4, parts[1] == "courses", let cid = Int(parts[2]) {
                switch parts[3] {
                case "assignments": return (200, all.filter { ($0["course_id"] as? Int) == cid })
                case "modules": return (200, cid == 501 ? modules : [])
                case "discussions":
                    return (200, [["id": 31, "title": "Peer Review: Essay 3", "posted_at": at(-48), "last_reply_at": at(-2), "author_name": "Prof. Alder",
                                   "discussion_subentry_count": 14, "unread_count": 3] as [String: Any]])
                case "grades":
                    let mine = all.filter { ($0["course_id"] as? Int) == cid }
                    return (200, ["canvas_score": 93.4, "canvas_grade": NSNull(), "weighted_percentage": 93.4, "weighted_grade": "A", "grade_source": "canvas",
                                  "groups": [["id": 1, "name": "Essays", "weight": 60, "earned": 94, "possible": 100, "percentage": 94.0, "assignments": Array(mine.prefix(3))] as [String: Any],
                                             ["id": 2, "name": "Participation", "weight": 40, "earned": 46, "possible": 50, "percentage": 92.0, "assignments": [] as [Any]] as [String: Any]]] as [String: Any])
                default: break
                }
            }
            if path == "/api/announcements" { return (200, [ann(1, 501, "Office hours move to Thursday", -20), ann(2, 501, "Essay 3 rubric posted", -96)]) }
            return (404, ["error": "not found"])
        }
    }
}
