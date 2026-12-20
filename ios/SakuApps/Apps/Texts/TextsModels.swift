import SwiftUI

// SakuTexts models. Contract: ~/saku-texts/API-APP.md on docker-host.
//
// Decoding is deliberately lenient: ids may arrive as numbers or strings, amounts as numbers or strings (Postgres
// numeric), flags as booleans, numbers or timestamps, and a missing field never fails a whole list. Every body,
// name and preview here can come from a client, so it is only ever shown with Text(verbatim:) (no Markdown, no
// links, no data detectors).

// MARK: - Lenient decoding

struct TextsKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ s: String) { stringValue = s }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

extension KeyedDecodingContainer where K == TextsKey {
    func txString(_ k: String) -> String? {
        let key = TextsKey(k)
        if let s = try? decodeIfPresent(String.self, forKey: key) { return s }
        if let i = try? decodeIfPresent(Int64.self, forKey: key) { return String(i) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) {
            return d == d.rounded() && abs(d) < 1e15 ? String(Int64(d)) : String(d)
        }
        return nil
    }

    func txDouble(_ k: String) -> Double? {
        let key = TextsKey(k)
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return d }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    func txInt(_ k: String) -> Int? {
        let key = TextsKey(k)
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Int(d) }
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b ? 1 : 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) { return Int(s) }
        return nil
    }

    /// true / 1 / any non-empty string other than "false"/"0" (e.g. a takeover timestamp).
    func txBool(_ k: String) -> Bool {
        let key = TextsKey(k)
        if let b = try? decodeIfPresent(Bool.self, forKey: key) { return b }
        if let i = try? decodeIfPresent(Int.self, forKey: key) { return i != 0 }
        if let s = try? decodeIfPresent(String.self, forKey: key) {
            let t = s.trimmingCharacters(in: .whitespaces).lowercased()
            return !(t.isEmpty || t == "false" || t == "0" || t == "null")
        }
        return false
    }

    func txDate(_ k: String) -> Date? {
        let key = TextsKey(k)
        if let s = try? decodeIfPresent(String.self, forKey: key) { return TextsDate.parse(s) }
        if let d = try? decodeIfPresent(Double.self, forKey: key) { return Date(timeIntervalSince1970: d > 1e11 ? d / 1000 : d) }
        return nil
    }

    func txStrings(_ k: String) -> [String] {
        let key = TextsKey(k)
        if let a = try? decodeIfPresent([String].self, forKey: key) { return a }
        if let s = try? decodeIfPresent(String.self, forKey: key), !s.isEmpty { return [s] }
        return []
    }

    func txList<T: Decodable>(_ type: T.Type, _ k: String) -> [T] {
        (try? decodeIfPresent([TextsLossy<T>].self, forKey: TextsKey(k)))?.compactMap(\.value) ?? []
    }

    func txObject<T: Decodable>(_ type: T.Type, _ k: String) -> T? {
        try? decodeIfPresent(T.self, forKey: TextsKey(k))
    }
}

/// One element of a list that is skipped (nil) instead of failing the whole list when it does not decode.
struct TextsLossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

/// A top-level JSON list decoded element by element.
struct TextsList<T: Decodable>: Decodable {
    let items: [T]
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        items = (try c.decode([TextsLossy<T>].self)).compactMap(\.value)
    }
}

enum TextsDate {
    private static let frac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f
    }()

    static func parse(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }
        if s.contains(" "), !s.contains("T") { s = s.replacingOccurrences(of: " ", with: "T") }
        // No zone at all: the contract says UTC.
        let tail = s.suffix(6)
        if !(s.hasSuffix("Z") || tail.contains("+") || (tail.first == "-" || tail.dropFirst().first == "-")) { s += "Z" }
        if let d = frac.date(from: s) ?? plain.date(from: s) { return d }
        // More than millisecond precision (Python's isoformat gives microseconds): trim to 3 digits.
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
            let digits = s[s.index(after: dot)..<end]
            if digits.count > 3 {
                let trimmed = String(s[..<s.index(dot, offsetBy: 4)]) + String(s[end...])
                return frac.date(from: trimmed)
            }
        }
        return nil
    }

    static func iso(_ d: Date) -> String { plain.string(from: d) }
}

// MARK: - Status

struct TextsStatus: Decodable, Equatable {
    var paused: Bool
    var campaignApproved: Bool
    var twilio: String
    var mac: String
    var worker: String
    var pendingDrafts: Int
    var pendingTasks: Int
    /// Texts from numbers that aren't contacts (quarantine).
    var unknown: Int

    init(paused: Bool, campaignApproved: Bool, twilio: String, mac: String, worker: String, pendingDrafts: Int,
         pendingTasks: Int, unknown: Int = 0) {
        self.paused = paused; self.campaignApproved = campaignApproved; self.twilio = twilio; self.mac = mac
        self.worker = worker; self.pendingDrafts = pendingDrafts; self.pendingTasks = pendingTasks; self.unknown = unknown
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        paused = c.txBool("paused")
        // Missing = not approved: the safe reading (the notice shows, nothing is hidden).
        campaignApproved = c.txBool("campaign_approved")
        let ch = c.txObject([String: String].self, "channels") ?? [:]
        twilio = ch["twilio"] ?? "unknown"
        mac = ch["mac"] ?? "unknown"
        worker = c.txString("worker") ?? "unknown"
        pendingDrafts = c.txInt("pending_drafts") ?? 0
        pendingTasks = c.txInt("pending_tasks") ?? 0
        unknown = c.txInt("unknown") ?? 0
    }
}

// MARK: - Threads

struct TextsThread: Decodable, Identifiable, Equatable, Hashable {
    var id: String
    var name: String?
    var e164Masked: String
    var channel: String
    var autonomy: String
    var paused: Bool
    var takeover: Bool
    var lastMessageAt: Date?
    var lastPreview: String
    var unread: Int
    var pendingDrafts: Int

    init(id: String, name: String?, e164Masked: String, channel: String, autonomy: String, paused: Bool, takeover: Bool,
         lastMessageAt: Date?, lastPreview: String, unread: Int, pendingDrafts: Int) {
        self.id = id; self.name = name; self.e164Masked = e164Masked; self.channel = channel; self.autonomy = autonomy
        self.paused = paused; self.takeover = takeover; self.lastMessageAt = lastMessageAt; self.lastPreview = lastPreview
        self.unread = unread; self.pendingDrafts = pendingDrafts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let id = c.txString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "thread without id"))
        }
        self.id = id
        name = c.txString("name").flatMap { $0.isEmpty ? nil : $0 }
        e164Masked = c.txString("e164_masked") ?? ""
        channel = c.txString("channel") ?? "twilio"
        autonomy = c.txString("autonomy") ?? "draft"
        paused = c.txBool("paused")
        takeover = c.txBool("takeover")
        lastMessageAt = c.txDate("last_message_at")
        lastPreview = c.txString("last_preview") ?? ""
        unread = c.txInt("unread") ?? 0
        pendingDrafts = c.txInt("pending_drafts") ?? 0
    }

    /// The name to show: the contact's name, else the masked number, else "Client #id".
    var title: String {
        if let n = name, !n.trimmingCharacters(in: .whitespaces).isEmpty { return n }
        if !e164Masked.isEmpty { return e164Masked }
        return "Client #\(id)"
    }
}

struct TextsContact: Decodable, Equatable {
    var id: String
    var name: String?
    var e164: String
    var isBusiness: Bool
    var approved: Bool
    var clientLinked: Bool

    init(id: String, name: String?, e164: String, isBusiness: Bool, approved: Bool, clientLinked: Bool) {
        self.id = id; self.name = name; self.e164 = e164; self.isBusiness = isBusiness; self.approved = approved
        self.clientLinked = clientLinked
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        id = c.txString("id") ?? ""
        name = c.txString("name")
        e164 = c.txString("e164") ?? ""
        isBusiness = c.txBool("is_business")
        approved = c.txBool("approved")
        clientLinked = c.txBool("client_linked")
    }
}

/// A delegated task. Same type for the thread detail's `task` and the pending-tasks list (which adds name,
/// max_concessions, cited_text, issuer_channel).
struct TextsTask: Decodable, Identifiable, Equatable {
    var id: String
    var threadID: String?
    var name: String?
    var version: Int?
    var goal: String
    var service: String?
    var startPrice: Double?
    var floorPrice: Double?
    var maxConcessions: Int?
    var status: String
    var deadline: Date?
    var citedText: String?
    var issuerChannel: String?

    init(id: String, threadID: String?, name: String?, version: Int?, goal: String, service: String?, startPrice: Double?,
         floorPrice: Double?, maxConcessions: Int?, status: String, deadline: Date?, citedText: String?, issuerChannel: String?) {
        self.id = id; self.threadID = threadID; self.name = name; self.version = version; self.goal = goal
        self.service = service; self.startPrice = startPrice; self.floorPrice = floorPrice
        self.maxConcessions = maxConcessions; self.status = status; self.deadline = deadline
        self.citedText = citedText; self.issuerChannel = issuerChannel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let id = c.txString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "task without id"))
        }
        self.id = id
        threadID = c.txString("thread_id")
        name = c.txString("name")
        version = c.txInt("version")
        goal = c.txString("goal") ?? ""
        service = c.txString("service").flatMap { $0.isEmpty ? nil : $0 }
        startPrice = c.txDouble("start_price")
        floorPrice = c.txDouble("floor_price")
        maxConcessions = c.txInt("max_concessions")
        // The pending list is filtered by status=pending_confirm and may leave the field out.
        status = c.txString("status") ?? "pending_confirm"
        deadline = c.txDate("deadline")
        citedText = c.txString("cited_text").flatMap { $0.isEmpty ? nil : $0 }
        issuerChannel = c.txString("issuer_channel")
    }

    var needsConfirm: Bool { status == "pending_confirm" }
    var isLive: Bool { status == "pending_confirm" || status == "active" }
}

struct TextsThreadDetail: Decodable, Equatable {
    var thread: TextsThread
    var contact: TextsContact?
    var task: TextsTask?

    init(thread: TextsThread, contact: TextsContact?, task: TextsTask?) {
        self.thread = thread; self.contact = contact; self.task = task
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        thread = try c.decode(TextsThread.self, forKey: TextsKey("thread"))
        contact = c.txObject(TextsContact.self, "contact")
        task = c.txObject(TextsTask.self, "task")
    }
}

// MARK: - Messages

struct TextsMedia: Decodable, Equatable, Hashable {
    var url: String
    var contentType: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        url = c.txString("url") ?? ""
        contentType = c.txString("content_type") ?? ""
    }

    var isImage: Bool {
        ["image/jpeg", "image/jpg", "image/png", "image/gif", "image/heic", "image/heif"].contains(contentType.lowercased())
    }
}

struct TextsMessage: Decodable, Identifiable, Equatable {
    var id: String
    var direction: String
    var body: String
    var status: String
    var origin: String
    var createdAt: Date?
    var media: [TextsMedia]
    var guardReasons: [String]
    /// Voicemail transcripts: the caller's number comes from the phone network and can be faked.
    var callerIDUnverified: Bool
    var draftExpiresAt: Date?
    /// Server-side error code on the row (e.g. "edited" on a canceled draft that became a new approved text).
    var error: String?

    init(id: String, direction: String, body: String, status: String, origin: String, createdAt: Date?,
         media: [TextsMedia] = [], guardReasons: [String] = [], callerIDUnverified: Bool = false,
         draftExpiresAt: Date? = nil, error: String? = nil) {
        self.id = id; self.direction = direction; self.body = body; self.status = status; self.origin = origin
        self.createdAt = createdAt; self.media = media; self.guardReasons = guardReasons
        self.callerIDUnverified = callerIDUnverified; self.draftExpiresAt = draftExpiresAt; self.error = error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let id = c.txString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "message without id"))
        }
        self.id = id
        direction = c.txString("direction") ?? "in"
        body = c.txString("body") ?? ""
        status = c.txString("status") ?? ""
        origin = c.txString("origin") ?? ""
        createdAt = c.txDate("created_at")
        media = c.txList(TextsMedia.self, "media")
        guardReasons = c.txStrings("guard_reasons")
        callerIDUnverified = c.txBool("caller_id_unverified")
        draftExpiresAt = c.txDate("draft_expires_at")
        error = c.txString("error").flatMap { $0.isEmpty ? nil : $0 }
    }

    var outbound: Bool { direction == "out" }
    /// Canceled rows never show in a conversation: a rejected draft, or a draft whose edited text went out as a new
    /// message (error "edited"). The server already leaves them out of /messages; this is the client-side backstop.
    var hiddenInThread: Bool { status == "canceled" || status == "cancelled" || error == "edited" }
}

// MARK: - Drafts

struct TextsPrice: Decodable, Equatable, Hashable {
    var amount: Double?
    var unit: String

    init(amount: Double?, unit: String) { self.amount = amount; self.unit = unit }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        amount = c.txDouble("amount")
        unit = c.txString("unit") ?? "flat"
    }
}

struct TextsSlot: Decodable, Equatable, Hashable {
    var start: Date?
    var end: Date?

    init(start: Date?, end: Date?) { self.start = start; self.end = end }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        start = c.txDate("start")
        end = c.txDate("end")
    }
}

struct TextsDraft: Decodable, Identifiable, Equatable {
    var id: String
    var threadID: String
    var name: String?
    var body: String
    var prices: [TextsPrice]
    var slots: [TextsSlot]
    var reasons: [String]
    var needsFaceID: Bool
    var expiresAt: Date?

    init(id: String, threadID: String, name: String?, body: String, prices: [TextsPrice], slots: [TextsSlot],
         reasons: [String], needsFaceID: Bool, expiresAt: Date?) {
        self.id = id; self.threadID = threadID; self.name = name; self.body = body; self.prices = prices
        self.slots = slots; self.reasons = reasons; self.needsFaceID = needsFaceID; self.expiresAt = expiresAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let id = c.txString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "draft without id"))
        }
        self.id = id
        threadID = c.txString("thread_id") ?? ""
        name = c.txString("name")
        body = c.txString("body") ?? ""
        prices = c.txList(TextsPrice.self, "prices")
        slots = c.txList(TextsSlot.self, "slots")
        reasons = c.txStrings("reasons")
        needsFaceID = c.txBool("needs_faceid")
        expiresAt = c.txDate("expires_at")
    }

    var title: String { (name?.isEmpty == false ? name : nil) ?? "Client #\(threadID)" }
    /// The draft names a price or a time: the approve button says so.
    var hasMoneyOrDate: Bool { !prices.isEmpty || !slots.isEmpty }
    /// Expired drafts can't be approved; the server leaves them out of /drafts, this hides one that expires on screen.
    func isLive(now: Date = Date()) -> Bool { expiresAt.map { $0 > now } ?? true }
}

// MARK: - Bills

struct TextsBillLine: Decodable, Equatable, Hashable {
    var kind: String
    var minutes: Int?
    var amountCents: Int?
    var description: String?

    init(kind: String, minutes: Int?, amountCents: Int?, description: String?) {
        self.kind = kind; self.minutes = minutes; self.amountCents = amountCents; self.description = description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        kind = c.txString("kind") ?? "fee"
        minutes = c.txInt("minutes")
        amountCents = c.txInt("amount_cents")
        description = c.txString("description").flatMap { $0.isEmpty ? nil : $0 }
    }

    /// "80 min General IT" / "Parts: Wi-Fi access point".
    var label: String {
        switch kind {
        case "labour", "labor":
            let m = minutes.map { "\($0) min" } ?? "Labour"
            return m + " " + (description ?? "General IT")
        case "parts": return "Parts" + (description.map { ": " + $0 } ?? "")
        case "fee": return description ?? "Fee"
        default: return description ?? TextsWords.pretty(kind)
        }
    }
}

struct TextsBill: Decodable, Identifiable, Equatable {
    var id: String
    var name: String?
    var description: String
    var lines: [TextsBillLine]
    var totalCents: Int?
    var status: String
    var error: String?
    var citedText: String?

    init(id: String, name: String?, description: String, lines: [TextsBillLine], totalCents: Int?, status: String,
         error: String?, citedText: String?) {
        self.id = id; self.name = name; self.description = description; self.lines = lines
        self.totalCents = totalCents; self.status = status; self.error = error; self.citedText = citedText
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let id = c.txString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bill without id"))
        }
        self.id = id
        name = c.txString("name").flatMap { $0.isEmpty ? nil : $0 }
        description = c.txString("description") ?? ""
        lines = c.txList(TextsBillLine.self, "lines")
        totalCents = c.txInt("total_cents")
        status = c.txString("status") ?? "pending"
        error = c.txString("error").flatMap { $0.isEmpty ? nil : $0 }
        citedText = c.txString("cited_text").flatMap { $0.isEmpty ? nil : $0 }
    }

    var title: String { name ?? "Bill #\(id)" }
}

// MARK: - Unknown numbers

struct TextsUnknown: Decodable, Identifiable, Equatable {
    var id: String
    var e164: String
    var body: String
    var receivedAt: Date?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let id = c.txString("id") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown text without id"))
        }
        self.id = id
        e164 = c.txString("e164") ?? ""
        body = c.txString("body") ?? ""
        receivedAt = c.txDate("received_at")
    }
}

struct TextsPromoteReply: Decodable {
    var ok: Bool
    var threadID: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        ok = c.txBool("ok")
        threadID = c.txString("thread_id")
    }
}

// MARK: - Replies

/// /send, /threads/new and /drafts/{id}/approve.
struct TextsSendReply: Decodable, Equatable {
    var ok: Bool
    var outcome: String
    var warnings: [String]
    var messageID: String?
    var threadID: String?
    var detail: String?

    init(ok: Bool, outcome: String, warnings: [String], messageID: String?, threadID: String?, detail: String? = nil) {
        self.ok = ok; self.outcome = outcome; self.warnings = warnings; self.messageID = messageID
        self.threadID = threadID; self.detail = detail
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        ok = c.txBool("ok")
        outcome = (c.txString("outcome") ?? (ok ? "SEND" : "")).uppercased()
        // Guard reasons may come as warnings or reasons; both are only shown as text.
        let w = c.txStrings("warnings")
        warnings = w.isEmpty ? c.txStrings("reasons") : w
        messageID = c.txString("message_id")
        // The new-thread reply's thread id: thread_id, or a nested thread object.
        if let t = c.txString("thread_id") { threadID = t }
        else if let t = c.txObject(TextsThread.self, "thread") { threadID = t.id }
        else { threadID = nil }
        detail = c.txString("detail")
    }
}

struct TextsPairReply: Decodable {
    var deviceID: String
    var sessionToken: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TextsKey.self)
        guard let d = c.txString("device_id"), let t = c.txString("session_token"), !d.isEmpty, !t.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "pair reply without device_id/session_token"))
        }
        deviceID = d; sessionToken = t
    }
}

// MARK: - Words

enum TextsWords {
    static func mode(_ a: String) -> String {
        switch a {
        case "draft": return "Draft"
        case "routine": return "Handle routine"
        case "task": return "Delegated task"
        default: return a.capitalized
        }
    }

    static func modeShort(_ a: String) -> String {
        switch a {
        case "draft": return "Draft"
        case "routine": return "Routine"
        case "task": return "Task"
        default: return a.capitalized
        }
    }

    static func modeDetail(_ a: String) -> String {
        switch a {
        case "draft": return "Claude writes every reply. Nothing is sent until you approve it."
        case "routine": return "Claude answers routine texts that commit you to nothing new. Anything else becomes a draft for you."
        case "task": return "Claude works toward the goal in this thread's brief, inside its prices, and reports when done or stuck."
        default: return ""
        }
    }

    static func channel(_ c: String) -> String {
        switch c {
        case "twilio": return "Twilio"
        case "mac": return "Mac"
        default: return c.capitalized
        }
    }

    static func health(_ h: String) -> String {
        switch h {
        case "ok": return "OK"
        case "down": return "Down"
        case "limited": return "Limited"
        case "not_configured": return "Not set up"
        default: return "Unknown"
        }
    }

    static func healthTone(_ h: String) -> Tone {
        switch h {
        case "ok": return .ok
        case "down": return .bad
        case "limited": return .warn
        default: return .neutral
        }
    }

    static func status(_ s: String) -> String {
        switch s {
        case "queued": return "Queued"
        case "draft": return "Draft"
        case "approved": return "Approved"
        case "sending": return "Sending"
        case "sent": return "Sent"
        case "delivered": return "Delivered"
        case "failed": return "Failed"
        case "received": return "Received"
        case "blocked": return "Blocked"
        case "canceled", "cancelled": return "Canceled"
        case "expired": return "Expired"
        default: return s.isEmpty ? "" : pretty(s)
        }
    }

    static func statusTone(_ s: String) -> Tone {
        switch s {
        case "delivered": return .ok
        case "failed", "blocked": return .bad
        case "queued", "approved", "sending": return .info
        case "expired", "canceled", "cancelled": return .warn
        default: return .neutral
        }
    }

    static func origin(_ o: String) -> String? {
        switch o {
        case "worker": return "Claude"
        case "app": return "You"
        case "portal": return "Portal"
        case "claude_session": return "Claude Code"
        case "system": return "System"
        default: return nil
        }
    }

    static func taskStatus(_ s: String) -> String {
        switch s {
        case "pending_confirm": return "Waiting for your confirm"
        case "active": return "Running"
        case "done": return "Done"
        case "stopped": return "Stopped"
        case "expired": return "Expired"
        default: return pretty(s)
        }
    }

    static func issuer(_ s: String) -> String {
        switch s {
        case "app_faceid": return "this app"
        case "portal": return "the portal"
        case "claude_session": return "a Claude Code session"
        case "duet": return "Duet"
        case "system": return "the system"
        default: return pretty(s).lowercased()
        }
    }

    static func billStatus(_ s: String) -> String {
        switch s {
        case "pending": return "Waiting for your confirm"
        case "invoiced": return "Invoice sent"
        case "paid": return "Paid"
        case "void", "voided": return "Void"
        case "failed", "error": return "Failed"
        default: return pretty(s)
        }
    }

    static let payMethods: [(String, String)] = [("cash", "Cash"), ("check", "Check"), ("zelle", "Zelle"),
                                                 ("bank", "Bank transfer"), ("other", "Other")]

    /// Guard reason codes as plain sentences. Unknown codes are shown as their words, never interpreted.
    static func reason(_ r: String) -> String {
        switch r {
        case "paused": return "Paused"
        case "draft_mode", "mode_draft", "autonomy_draft": return "This thread is in Draft mode"
        case "too_long", "length": return "Too long for one text"
        case "url", "link", "unlisted_url": return "Contains a link that is not allowed"
        case "emoji", "non_gsm7": return "Contains emoji or special characters"
        case "unlisted_amount": return "Mentions an amount that is not in the brief"
        case "unlisted_time": return "Mentions a time or date that is not in the brief"
        case "price_not_allowed": return "Price is not the next allowed offer"
        case "discount_word", "discount": return "Uses discount wording"
        case "not_bookable", "slot_not_bookable": return "Time is not free on your calendar"
        case "mentions_other_client": return "Mentions another client"
        case "asks_secret": return "Asks for private information"
        case "needs_disclosure": return "First assistant text must say it is an assistant"
        case "cap": return "Daily or hourly text limit reached"
        case "duplicate", "near_duplicate": return "Almost the same as a recent text"
        case "warn_quiet_hours": return "It's outside the contact's daytime hours (8 AM to 9 PM)"
        case "warn_duplicate": return "Almost the same as a text sent in the last day"
        case "campaign_not_approved": return "The business number's carrier registration is not approved yet"
        case "suppressed", "opted_out": return "This number has opted out (STOP)"
        case "wrong_number": return "Marked as a wrong number"
        case "recipient_mismatch", "recipients": return "Recipients don't match this contact"
        case "consent_none", "no_consent": return "No texting consent from this contact"
        case "outside_window": return "Waiting for the contact's daytime hours"
        case "judge", "judge_flag": return "Second check flagged it"
        case "off_scope": return "Outside what the assistant may talk about"
        case "commitment": return "Commits you to something new"
        case "rude": return "Tone check flagged it"
        case "leaks_private": return "May reveal private information"
        case "impersonation": return "May sound like someone else"
        case "contact_not_approved", "new_recipient", "recipient_not_approved": return "New number: approve texting it first"
        case "wrong_channel": return "The business number can't text a personal contact. Use the Mac channel"
        case "expired": return "Expired"
        case "quiet_hours", "quiet_hours_no_window", "quiet_holding": return "Outside the contact's daytime hours"
        case "cap_global_day", "cap_thread_day", "cap_thread_hour", "cap_in_a_row", "per_thread_day_no_task":
            return "Daily or hourly text limit reached"
        case "url_not_allowed": return "Contains a link that is not allowed"
        case "contains_phone_number", "phone_number": return "Contains a phone number"
        case "unlisted_percent", "discount_words", "half_off": return "Uses discount wording that is not in the brief"
        case "price_below_ladder": return "Price is below the lowest price in the brief"
        case "price_invalid": return "A price couldn't be read"
        case "unit_mismatch": return "Price unit doesn't match the brief"
        case "unknown_service": return "Names a service that isn't on the price list"
        case "slot_in_past": return "Offers a time that has already passed"
        case "slot_invalid": return "A time couldn't be read"
        case "slot_without_task": return "Offers a time without a task brief"
        case "date_time", "relative_date_queued": return "Mentions a date or time"
        case "task_expired": return "The task's deadline passed"
        case "task_inactive", "no_active_task": return "No running task for this thread"
        case "task_thread_mismatch", "ladder_task_mismatch": return "Doesn't match this thread's task"
        case "faceid_content": return "Price, time, service or link: only this app can approve it"
        case "first_contact_text": return "First text to this number"
        case "disclosure_not_in_text": return "First assistant text must say it is an assistant"
        case "location_word": return "Mentions a place"
        case "squeezed_leet": return "Hidden or disguised wording"
        case "terms_in_holding": return "Mentions terms while the thread is on hold"
        case "guard_error", "scan_error", "bookable_error": return "The safety check hit an error, so it was held"
        case "unknown_warning": return "The server asked for a check before sending"
        default:
            // The guard's "claims to be the owner" code carries the owner's name: matched by prefix, never spelled here.
            if r.hasPrefix("claims_") { return "Sounds as if you wrote it yourself" }
            return pretty(r)
        }
    }

    /// "price_not_allowed" -> "Price not allowed".
    static func pretty(_ code: String) -> String {
        let words = code.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespaces)
        guard let f = words.first else { return code }
        return f.uppercased() + words.dropFirst()
    }
}

// MARK: - Formatting

enum TextsFormat {
    static func money(_ v: Double) -> String {
        let cents = (v * 100).rounded()
        if cents.truncatingRemainder(dividingBy: 100) == 0 { return "$" + grouped(Int64(cents / 100)) }
        let whole = Int64((cents / 100).rounded(.towardZero))
        let rest = Int64(abs(cents.truncatingRemainder(dividingBy: 100)))
        return "$" + grouped(whole) + "." + (rest < 10 ? "0" : "") + String(rest)
    }

    private static func grouped(_ n: Int64) -> String {
        let s = String(abs(n))
        var out = ""
        for (i, ch) in s.reversed().enumerated() {
            if i > 0, i % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return (n < 0 ? "-" : "") + String(out.reversed())
    }

    /// Cents -> "$112.50" / "$400".
    static func cents(_ c: Int) -> String { money(Double(c) / 100) }

    static func price(_ p: TextsPrice) -> String {
        guard let a = p.amount else { return "Price missing" }
        switch p.unit {
        case "hour": return money(a) + " per hour"
        case "month": return money(a) + " per month"
        case "visit": return money(a) + " per visit"
        default: return money(a)
        }
    }

    private static func fmt(_ pattern: String) -> DateFormatter {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = pattern; return f
    }
    private static let timeF = fmt("h:mm a")
    private static let dayF = fmt("EEE")
    private static let dateF = fmt("MMM d")
    private static let longF = fmt("EEE MMM d, h:mm a")

    static func time(_ d: Date) -> String { timeF.string(from: d) }

    /// Thread list: time today, "Yesterday", weekday this week, else the date.
    static func listStamp(_ d: Date?, now: Date = Date()) -> String {
        guard let d else { return "" }
        let cal = Calendar.current
        if cal.isDate(d, inSameDayAs: now) { return timeF.string(from: d) }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        if now.timeIntervalSince(d) < 6 * 86_400, d < now { return dayF.string(from: d) }
        return dateF.string(from: d)
    }

    static func long(_ d: Date) -> String { longF.string(from: d) }

    static func slot(_ s: TextsSlot) -> String {
        guard let a = s.start else { return "Time missing" }
        guard let b = s.end else { return longF.string(from: a) }
        if Calendar.current.isDate(a, inSameDayAs: b) { return longF.string(from: a) + " to " + timeF.string(from: b) }
        return longF.string(from: a) + " to " + longF.string(from: b)
    }

    /// "in 2 h 10 min" / "in 4 min" / "expired".
    static func until(_ d: Date?, now: Date = Date()) -> String? {
        guard let d else { return nil }
        let s = d.timeIntervalSince(now)
        if s <= 0 { return "expired" }
        let m = Int((s / 60).rounded(.up))
        if m < 60 { return "in \(m) min" }
        let h = m / 60, r = m % 60
        if h < 48 { return r == 0 ? "in \(h) h" : "in \(h) h \(r) min" }
        return "on " + dateF.string(from: d)
    }

    /// Whatever the user typed -> E.164 (+15555550142), or nil. 10 digits are read as a US number.
    static func e164(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        let digits = t.filter(\.isNumber)
        var out: String
        if t.hasPrefix("+") { out = "+" + digits }
        else if digits.count == 10 { out = "+1" + digits }
        else if digits.count == 11, digits.hasPrefix("1") { out = "+" + digits }
        else { return nil }
        let body = out.dropFirst()
        guard (8...15).contains(body.count), body.first != "0" else { return nil }
        return out
    }
}
