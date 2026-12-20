import SwiftUI
import UIKit

/// SakuTexts: the phone side of saku-texts, the assistant that texts the owner's IT clients for them.
/// Server: saku-texts on docker-host behind Caddy (texts.saku.local:9584). Contract: ~/saku-texts/API-APP.md.
///
/// Rules on this side:
/// - Owner actions (approve, send, mode, resume, confirm a task, approve a contact, new thread) are signed with the
///   Face ID key: one Face ID per action, nothing cached. Pause, reject and stop never need Face ID.
/// - Client text is untrusted: shown with Text(verbatim:) only (no links, Markdown or data detectors).
/// - The thread list and status are kept on disk for an instant open; messages stay in memory only.
@MainActor
final class TextsStore: ObservableObject {
    static let host = "texts.saku.local"
    static let origin = "https://\(TextsStore.host):9584"
    let client = TextsClient(origin: TextsStore.origin)
    var api: APIClient { client.api }
    let toaster = Toaster()

    enum Gate: Equatable {
        case checking
        /// Not paired yet, or the server refused the session (message says why).
        case pair(String?)
        case open
        case unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }

    enum Pane: String, CaseIterable, Identifiable { case threads, drafts, tasks; var id: String { rawValue } }

    @Published var gate: Gate = .checking
    @Published var pane: Pane = .threads
    @Published private(set) var status: TextsStatus?
    @Published private(set) var threads: [TextsThread]?
    @Published private(set) var drafts: [TextsDraft]?
    @Published private(set) var tasks: [TextsTask]?
    /// Bills by status ("pending", "invoiced", "paid").
    @Published private(set) var bills: [String: [TextsBill]] = [:]
    @Published private(set) var billErrors: [String: String] = [:]
    @Published private(set) var unknown: [TextsUnknown]?
    @Published private(set) var unknownError: String?
    @Published private(set) var details: [String: TextsThreadDetail] = [:]
    @Published private(set) var messages: [String: [TextsMessage]] = [:]
    /// Threads whose oldest message has been reached.
    @Published private(set) var historyDone: Set<String> = []
    @Published private(set) var threadErrors: [String: String] = [:]
    /// Action keys in flight ("approve.12", "mode.4", "pause.global"...): their buttons wait, no double taps.
    @Published private(set) var busy: Set<String> = []
    /// Set by a deep link; TextsHome turns it into navigation.
    @Published var route: TextsLink?

    static let statusPath = "/app/status"
    static let threadsPath = "/app/threads"
    static let draftsPath = "/app/drafts"
    static let tasksPath = "/app/tasks?status=pending_confirm"
    static let pageSize = 50

    private let flight = SingleFlight()
    private var lastRefresh: Date?
    /// Bumped by Unpair: a reply that was in flight when the phone forgot its pairing is dropped (it must not reopen
    /// the lists or write a snapshot back to disk).
    private var epoch = 0

    init() {
        if let d = api.peekData(Self.statusPath), let s = try? JSONDecoder().decode(TextsStatus.self, from: d) { status = s }
        if let d = api.peekData(Self.threadsPath), let t = try? JSONDecoder().decode(TextsList<TextsThread>.self, from: d) {
            threads = t.items
        }
        if TextsAuth.isPaired, threads != nil { gate = .open }
    }

    // MARK: derived

    func thread(_ id: String) -> TextsThread? { details[id]?.thread ?? threads?.first { $0.id == id } }
    func pendingDrafts(in threadID: String) -> [TextsDraft] { (drafts ?? []).filter { $0.threadID == threadID } }
    func isBusy(_ key: String) -> Bool { busy.contains(key) }
    var draftCount: Int { drafts?.count ?? status?.pendingDrafts ?? 0 }
    var taskCount: Int { tasks?.count ?? status?.pendingTasks ?? 0 }
    var pendingBillCount: Int { bills["pending"]?.count ?? 0 }
    var unknownCount: Int { unknown?.count ?? status?.unknown ?? 0 }
    static let billStatuses = ["pending", "invoiced", "paid"]

    // MARK: open / pair

    func enter() async {
        if gate == .open {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 4 { return }
            await refresh()
        } else {
            await start()
        }
    }

    func start() async {
        guard TextsAuth.isPaired else { gate = .pair(nil); return }
        if gate != .open { gate = threads == nil ? .checking : .open }
        await refresh(loud: false)
    }

    /// Returns an error to show under the code field, or nil once paired.
    func pair(code: String) async -> String? {
        let digits = code.filter(\.isNumber)
        guard digits.count == 8 else { return "The code has 8 digits." }
        do {
            try await TextsAuth.pair(code: digits, client: client)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("This iPhone is paired.", tone: .ok)
            gate = .checking
            await refresh(loud: true)
            return nil
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Unpair: the server revokes this phone's session token and key first (POST /app/devices/self/revoke, bearer
    /// only, no Face ID: it must work even when the key is gone), then the Keychain items go. A dead token (401)
    /// counts as already unpaired; if the server can't be reached the phone still forgets everything and says how
    /// to revoke it on docker-host.
    func unpair() async {
        guard !busy.contains("unpair") else { return }
        busy.insert("unpair")
        defer { busy.remove("unpair") }
        var note: String?
        if TextsAuth.token != nil, !Demo.isOn {
            do {
                _ = try await client.call("POST", "/app/devices/self/revoke", timeout: 10)
            } catch TextsError.repair(_) {
                // 401: the server had already dropped this session.
            } catch is CancellationError {
                note = "Unpaired on this iPhone only. Revoke it on docker-host: saku-texts list-devices, then revoke-device."
            } catch {
                let why = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                note = "Saku Texts couldn't be reached (\(why)). Unpaired on this iPhone only: revoke it on docker-host with saku-texts revoke-device."
            }
        }
        forgetLocally()
        if let note {
            toaster.show(note, tone: .warn, seconds: 9)
        } else {
            toaster.show("This iPhone is unpaired. Its session and key no longer work on the server.", tone: .ok)
        }
    }

    private func forgetLocally() {
        epoch += 1
        TextsAuth.forget()
        api.forgetSnapshots()
        status = nil; threads = nil; drafts = nil; tasks = nil
        details = [:]; messages = [:]; historyDone = []; threadErrors = [:]
        bills = [:]; billErrors = [:]; unknown = nil; unknownError = nil
        withAnimation(Motion.standard) { gate = .pair(nil) }
    }

    // MARK: loading

    /// Status, threads, drafts and pending tasks, together. `loud`: show errors as toasts (pull to refresh).
    func refresh(loud: Bool = true) async {
        await flight.run { [weak self] in await self?.refreshNow(loud: loud) }
    }

    private func refreshNow(loud: Bool) async {
        lastRefresh = Date()
        let started = epoch
        async let s = fetch(Self.statusPath, TextsStatus.self)
        async let t = fetch(Self.threadsPath, TextsList<TextsThread>.self)
        async let d = fetch(Self.draftsPath, TextsList<TextsDraft>.self, keep: false)
        async let k = fetch(Self.tasksPath, TextsList<TextsTask>.self, keep: false)
        async let b = fetch(Self.billsPath("pending"), TextsList<TextsBill>.self, keep: false)
        let (rs, rt, rd, rk, rb) = await (s, t, d, k, b)
        guard started == epoch else { return }                  // unpaired meanwhile
        // Bills are an extra: their errors show on the Bills screen, never block the main lists.
        if case .success(let v) = rb, v.items != bills["pending"] { withAnimation(Motion.standard) { bills["pending"] = v.items } }

        var firstError: Error?
        switch rs {
        case .success(let v): if v != status { status = v }
        case .failure(let e): firstError = firstError ?? e
        }
        switch rt {
        case .success(let v): if v.items != threads { withAnimation(Motion.standard) { threads = v.items } }
        case .failure(let e): firstError = firstError ?? e
        }
        switch rd {
        case .success(let v):
            let live = v.items.filter { $0.isLive() }
            if live != drafts { withAnimation(Motion.standard) { drafts = live } }
        case .failure(let e): firstError = firstError ?? e
        }
        switch rk {
        case .success(let v): if v.items != tasks { withAnimation(Motion.standard) { tasks = v.items } }
        case .failure(let e): firstError = firstError ?? e
        }

        guard let e = firstError else {
            if gate != .open { withAnimation(Motion.standard) { gate = .open } }
            resolveRoute()
            return
        }
        if e is CancellationError { return }
        if case TextsError.repair(let m)? = e as? TextsError {
            withAnimation(Motion.standard) { gate = .pair(m ?? "Saku Texts no longer accepts this iPhone's session. Pair again.") }
            return
        }
        if threads == nil {
            gate = .unreachable((e as? LocalizedError)?.errorDescription ?? e.localizedDescription)
        } else {
            if gate != .open { gate = .open }
            if loud { report(e) }
        }
    }

    private func fetch<T: Decodable>(_ path: String, _ type: T.Type, keep: Bool = true) async -> Result<T, Error> {
        let started = epoch
        do {
            let data = try await client.call("GET", path)
            let v = try client.decode(T.self, data)
            guard started == epoch else { throw CancellationError() }   // unpaired meanwhile: keep nothing
            if keep { api.remember(path, data: data) }           // only after it decoded
            return .success(v)
        } catch {
            return .failure(error)
        }
    }

    /// One thread: its detail and the newest page of messages. Marks it read.
    func loadThread(_ id: String) async {
        let path = "/app/threads/\(id.pathSafe)"
        let started = epoch
        async let d = fetch(path, TextsThreadDetail.self, keep: false)
        async let m = fetch(path + "/messages?limit=\(Self.pageSize)", TextsList<TextsMessage>.self, keep: false)
        let (rd, rm) = await (d, m)
        guard started == epoch else { return }
        switch rd {
        case .success(let v):
            if details[id] != v { withAnimation(Motion.standard) { details[id] = v } }
            replaceRow(v.thread)
        case .failure(let e): threadFailed(id, e)
        }
        switch rm {
        case .success(let v):
            merge(id, newest: v.items.filter { !$0.hiddenInThread })
            if v.items.count < Self.pageSize { historyDone.insert(id) }
            threadErrors[id] = nil
        case .failure(let e): threadFailed(id, e)
        }
        if (thread(id)?.unread ?? 0) > 0 { await markRead(id) }
    }

    /// The page before the oldest message on screen.
    func loadOlder(_ id: String) async {
        guard !historyDone.contains(id), let first = messages[id]?.first, !busy.contains("older.\(id)") else { return }
        busy.insert("older.\(id)")
        defer { busy.remove("older.\(id)") }
        let path = "/app/threads/\(id.pathSafe)/messages?before=\(first.id.pathSafe)&limit=\(Self.pageSize)"
        switch await fetch(path, TextsList<TextsMessage>.self, keep: false) {
        case .success(let v):
            let known = Set((messages[id] ?? []).map(\.id))
            let older = v.items.filter { !known.contains($0.id) && !$0.hiddenInThread }
            messages[id] = older + (messages[id] ?? [])
            if v.items.count < Self.pageSize || v.items.allSatisfy({ known.contains($0.id) }) { historyDone.insert(id) }
        case .failure(let e): report(e)
        }
    }

    /// The newest page replaces the same span; older pages already loaded are kept.
    private func merge(_ id: String, newest: [TextsMessage]) {
        let current = messages[id] ?? []
        guard let firstNew = newest.first else {
            if current.isEmpty { messages[id] = [] }
            return
        }
        let newIDs = Set(newest.map(\.id))
        // Keep loaded history strictly older than this page (by position: everything before the page's first id).
        var older: [TextsMessage] = []
        if let cut = current.firstIndex(where: { $0.id == firstNew.id }) {
            older = Array(current[..<cut])
        } else if let firstDate = firstNew.createdAt {
            older = current.filter { ($0.createdAt ?? .distantFuture) < firstDate && !newIDs.contains($0.id) }
        }
        let merged = older + newest
        if merged != current { withAnimation(Motion.standard) { messages[id] = merged } }
    }

    private func replaceRow(_ t: TextsThread) {
        guard var list = threads, let i = list.firstIndex(where: { $0.id == t.id }), list[i] != t else { return }
        list[i] = t
        threads = list
    }

    private func threadFailed(_ id: String, _ e: Error) {
        if e is CancellationError { return }
        if case TextsError.repair(let m)? = e as? TextsError {
            withAnimation(Motion.standard) { gate = .pair(m ?? "Saku Texts no longer accepts this iPhone's session. Pair again.") }
            return
        }
        threadErrors[id] = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
    }

    private func markRead(_ id: String) async {
        _ = try? await client.call("POST", "/app/threads/\(id.pathSafe)/read", json: [:])
        if var list = threads, let i = list.firstIndex(where: { $0.id == id }) {
            list[i].unread = 0
            threads = list
        }
        if var d = details[id], d.thread.unread != 0 {
            d.thread.unread = 0
            details[id] = d
        }
    }

    // MARK: actions

    /// Runs one action with its button held, errors reported. Returns false when it failed or was cancelled.
    @discardableResult
    private func act(_ key: String, failed: (Error) -> Void = { _ in }, _ work: () async throws -> Void) async -> Bool {
        guard !busy.contains(key) else { return false }
        busy.insert(key)
        defer { busy.remove(key) }
        do {
            try await work()
            return true
        } catch {
            report(error)
            failed(error)
            return false
        }
    }

    private static func code(_ e: Error?) -> String? { (e as? TextsError)?.serverCode }

    /// Approve a draft as written, or with `edited` text. Face ID. Returns the reply (nil on error); a WARN reply
    /// changes nothing yet: the caller shows the warnings and calls again with `override: true`
    /// (body field `override_warnings`). Error replies (API-APP.md) are toasted by `act`; here they only decide
    /// what to reload: a send failure or an already-handled draft leaves the list, a changed thread is re-read.
    @discardableResult
    func approve(_ d: TextsDraft, edited: String? = nil, override: Bool = false) async -> TextsSendReply? {
        var reply: TextsSendReply?
        var failure: Error?
        let ok = await act("draft.\(d.id)", failed: { failure = $0 }) {
            var json: [String: Any] = [:]
            if let edited { json["body"] = edited }
            if override { json["override_warnings"] = true }
            let reason = override ? "Send anyway to \(d.title)"
                : (edited == nil ? "Approve the text to \(d.title)" : "Send your edited text to \(d.title)")
            let data = try await client.call("POST", "/app/drafts/\(d.id.pathSafe)/approve", json: json, signed: true, reason: reason)
            reply = try client.decode(TextsSendReply.self, data)
        }
        if !ok {
            switch Self.code(failure) {
            case "send_failed", "not_pending", "expired":
                removeDraft(d.id)
                await reloadAfterAction(thread: d.threadID)
            case "thread_changed", "blocked", "no_thread":
                await reloadAfterAction(thread: d.threadID)
            default: break
            }
            return nil
        }
        guard let reply else { return nil }
        if reply.outcome == "WARN" { return reply }
        announce(reply, to: d.title)
        if reply.outcome != "BLOCK" { removeDraft(d.id) }
        await reloadAfterAction(thread: d.threadID)
        return reply
    }

    func reject(_ d: TextsDraft) async {
        var failure: Error?
        let ok = await act("draft.\(d.id)", failed: { failure = $0 }) {
            _ = try await client.call("POST", "/app/drafts/\(d.id.pathSafe)/reject", json: [:], reason: "Reject the draft to \(d.title)")
        }
        guard ok else {
            // 409 not_pending: approved, sent or expired elsewhere. The toast says so; the card leaves and the thread
            // shows what really happened.
            if Self.code(failure) == "not_pending" {
                removeDraft(d.id)
                await reloadAfterAction(thread: d.threadID)
            }
            return
        }
        removeDraft(d.id)
        toaster.show("Draft rejected. Nothing was sent.")
        await reloadAfterAction(thread: d.threadID)
    }

    /// Manual send. Returns the server's reply (SEND / BLOCK / WARN) or nil on error. Face ID.
    func send(thread id: String, body: String, override: Bool = false) async -> TextsSendReply? {
        var reply: TextsSendReply?
        var failure: Error?
        let name = thread(id)?.title ?? "this contact"
        await act("send.\(id)", failed: { failure = $0 }) {
            var json: [String: Any] = ["body": body]
            if override { json["override_warnings"] = true }
            let data = try await client.call("POST", "/app/threads/\(id.pathSafe)/send", json: json, signed: true,
                                             reason: override ? "Send anyway to \(name)" : "Send this text to \(name)")
            reply = try client.decode(TextsSendReply.self, data)
        }
        if let reply, reply.outcome != "WARN" {
            if reply.outcome != "BLOCK" { announce(reply, to: name) }
            await reloadAfterAction(thread: id)
        } else if Self.code(failure) == "send_failed" {
            // The text exists on the server (Failed, or waiting for its one retry): show it in the thread.
            await reloadAfterAction(thread: id)
        }
        return reply
    }

    /// New contact + first text. Returns the reply (with the new thread id when the server gives one). Face ID.
    func newThread(e164: String, name: String?, channel: String, body: String, override: Bool = false) async -> TextsSendReply? {
        var reply: TextsSendReply?
        await act("new") {
            var json: [String: Any] = ["e164": e164, "channel": channel, "body": body]
            if let name, !name.isEmpty { json["name"] = name }
            if override { json["override_warnings"] = true }
            let data = try await client.call("POST", "/app/threads/new", json: json, signed: true,
                                             reason: "Text a new number")
            reply = try client.decode(TextsSendReply.self, data)
        }
        if let reply, reply.outcome != "WARN" {
            if reply.outcome != "BLOCK" { announce(reply, to: name?.isEmpty == false ? name! : "the new number") }
            await refresh(loud: false)
        }
        return reply
    }

    func setMode(_ id: String, _ autonomy: String) async -> Bool {
        let name = thread(id)?.title ?? "this thread"
        let ok = await act("mode.\(id)") {
            _ = try await client.call("POST", "/app/threads/\(id.pathSafe)/mode", json: ["autonomy": autonomy], signed: true,
                                      reason: "Set \(name) to \(TextsWords.mode(autonomy))")
        }
        if ok {
            toaster.show("\(name): \(TextsWords.mode(autonomy))", tone: .ok)
            await reloadAfterAction(thread: id)
        }
        return ok
    }

    /// Anyone may pause; no Face ID.
    func pause(thread id: String?) async {
        let key = id.map { "pause.\($0)" } ?? "pause.global"
        var json: [String: Any] = ["scope": id == nil ? "global" : "thread"]
        if let id { json["thread_id"] = Self.idValue(id) }
        let ok = await act(key) {
            _ = try await client.call("POST", "/app/pause", json: json, reason: "Pause texting")
        }
        guard ok else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toaster.show(id == nil ? "All autonomous texting is paused." : "This thread is paused.", tone: .warn)
        if let id { await reloadAfterAction(thread: id) } else { await refresh(loud: false) }
    }

    /// Resume needs Face ID.
    func resume(thread id: String?) async {
        let key = id.map { "pause.\($0)" } ?? "pause.global"
        var json: [String: Any] = ["scope": id == nil ? "global" : "thread"]
        if let id { json["thread_id"] = Self.idValue(id) }
        let reason = id == nil ? "Resume autonomous texting" : "Resume \(thread(id!)?.title ?? "this thread")"
        let ok = await act(key) {
            _ = try await client.call("POST", "/app/resume", json: json, signed: true, reason: reason)
        }
        guard ok else { return }
        toaster.show(id == nil ? "Autonomous texting is back on." : "This thread is running again.", tone: .ok)
        if let id { await reloadAfterAction(thread: id) } else { await refresh(loud: false) }
    }

    /// Confirm the repeated-back brief. Face ID. The body `{"version": N}` names the brief on screen and is inside
    /// the signature, so the server starts exactly what the owner read; 409 task_changed means it moved on: re-read and
    /// show the new brief, nothing is started.
    func confirm(_ t: TextsTask) async {
        let who = t.name ?? t.threadID.flatMap { thread($0)?.title } ?? "this client"
        guard let version = t.version else {
            // A brief without its version can't be confirmed: fetch it again so the next tap has one.
            toaster.show("Reloading the brief first. Check it and tap Confirm again.", tone: .warn)
            await reloadTask(t)
            return
        }
        var failure: Error?
        let ok = await act("task.\(t.id)", failed: { failure = $0 }) {
            _ = try await client.call("POST", "/app/tasks/\(t.id.pathSafe)/confirm", json: ["version": version],
                                      signed: true, reason: "Start the task with \(who)")
        }
        guard ok else {
            switch Self.code(failure) {
            case "task_changed":
                await reloadTask(t)
            case "not_pending", "expired", "no_task":
                removeTask(t.id)
                await reloadTask(t)
            default: break
            }
            return
        }
        toaster.show("Task confirmed. Claude starts with \(who).", tone: .ok)
        removeTask(t.id)
        if let th = t.threadID { await reloadAfterAction(thread: th) } else { await refresh(loud: false) }
    }

    private func reloadTask(_ t: TextsTask) async {
        if let th = t.threadID { await reloadAfterAction(thread: th) } else { await refresh(loud: false) }
    }

    /// Stopping is always allowed; no Face ID.
    func stop(_ t: TextsTask) async {
        let ok = await act("task.\(t.id)") {
            _ = try await client.call("POST", "/app/tasks/\(t.id.pathSafe)/stop", json: [:], reason: "Stop the task")
        }
        guard ok else { return }
        toaster.show("Task stopped.", tone: .warn)
        removeTask(t.id)
        if let th = t.threadID { await reloadAfterAction(thread: th) } else { await refresh(loud: false) }
    }

    /// Approve texting a new recipient. Face ID.
    func approveContact(_ c: TextsContact, thread id: String) async {
        let ok = await act("contact.\(c.id)") {
            _ = try await client.call("POST", "/app/contacts/\(c.id.pathSafe)/approve", signed: true,
                                      reason: "Allow texting \(c.name ?? "this number")")
        }
        guard ok else { return }
        toaster.show("Texting this number is approved.", tone: .ok)
        await reloadAfterAction(thread: id)
    }

    /// Bytes of an attachment (bearer auth), for the viewer.
    func media(_ m: TextsMedia) async throws -> Data {
        guard !m.url.isEmpty else { throw TextsError.local("This attachment has no address.") }
        if m.url.hasPrefix("/") { return try await client.call("GET", m.url, timeout: 60) }
        guard let u = URL(string: m.url), let host = u.host else { throw TextsError.local("Bad attachment address.") }
        // Only our own server gets the bearer token; any other origin is fetched without it.
        if host == Self.host {
            var p = u.path
            if let q = u.query { p += "?" + q }
            return try await client.call("GET", p, timeout: 60)
        }
        var req = URLRequest(url: u)
        req.timeoutInterval = 60
        let (data, resp) = try await api.session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw TextsError.local("The attachment could not be loaded.")
        }
        return data
    }

    // MARK: bills

    static func billsPath(_ status: String) -> String { "/app/bills?status=\(status)" }

    func loadBills(_ status: String) async {
        switch await fetch(Self.billsPath(status), TextsList<TextsBill>.self, keep: false) {
        case .success(let v):
            if v.items != bills[status] { withAnimation(Motion.standard) { bills[status] = v.items } }
            billErrors[status] = nil
        case .failure(let e):
            if e is CancellationError { return }
            if case .repair(_)? = e as? TextsError { report(e); return }
            billErrors[status] = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
        }
    }

    /// The status list a bill is in (deep links name only the id). Loads the lists it hasn't seen yet.
    func findBill(_ id: String) async -> String? {
        for st in Self.billStatuses {
            if bills[st] == nil { await loadBills(st) }
            if bills[st]?.contains(where: { $0.id == id }) == true { return st }
        }
        return nil
    }

    /// Creates and sends the Stripe invoice. Face ID.
    func confirmBill(_ b: TextsBill) async {
        let amount = b.totalCents.map(TextsFormat.cents) ?? "this bill"
        let ok = await act("bill.\(b.id)") {
            _ = try await client.call("POST", "/app/bills/\(b.id.pathSafe)/confirm", signed: true,
                                      reason: "Send the \(amount) invoice to \(b.title)")
        }
        guard ok else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toaster.show("Invoice sent to \(b.title).", tone: .ok)
        await reloadBills()
    }

    /// Paid outside Stripe (cash, check...). Face ID.
    func markPaid(_ b: TextsBill, method: String, note: String?) async -> Bool {
        var json: [String: Any] = ["method": method]
        if let note, !note.isEmpty { json["note"] = note }
        let ok = await act("bill.\(b.id)") {
            _ = try await client.call("POST", "/app/bills/\(b.id.pathSafe)/mark-paid", json: json, signed: true,
                                      reason: "Mark \(b.title)'s bill paid")
        }
        guard ok else { return false }
        toaster.show("\(b.title): marked paid.", tone: .ok)
        await reloadBills()
        return true
    }

    func voidBill(_ b: TextsBill) async {
        let ok = await act("bill.\(b.id)") {
            _ = try await client.call("POST", "/app/bills/\(b.id.pathSafe)/void", signed: true,
                                      reason: "Void \(b.title)'s bill")
        }
        guard ok else { return }
        toaster.show("Bill voided.", tone: .warn)
        await reloadBills()
    }

    private func reloadBills() async {
        for st in Self.billStatuses where st == "pending" || bills[st] != nil { await loadBills(st) }
    }

    // MARK: unknown numbers

    func loadUnknown() async {
        switch await fetch("/app/unknown", TextsList<TextsUnknown>.self, keep: false) {
        case .success(let v):
            if v.items != unknown { withAnimation(Motion.standard) { unknown = v.items } }
            unknownError = nil
        case .failure(let e):
            if e is CancellationError { return }
            if case .repair(_)? = e as? TextsError { report(e); return }
            unknownError = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
        }
    }

    /// Makes the number a contact with a thread. Returns the reply (new thread id), nil on failure. Face ID.
    func promote(_ u: TextsUnknown, name: String?) async -> TextsPromoteReply? {
        var json: [String: Any] = [:]
        if let name, !name.isEmpty { json["name"] = name }
        var reply: TextsPromoteReply?
        let ok = await act("unknown.\(u.id)") {
            let data = try await client.call("POST", "/app/unknown/\(u.id.pathSafe)/promote", json: json, signed: true,
                                             reason: "Add \(name?.isEmpty == false ? name! : u.e164) as a contact")
            reply = try client.decode(TextsPromoteReply.self, data)
        }
        guard ok else { return nil }
        toaster.show("Added as a contact.", tone: .ok)
        if let list = unknown { withAnimation(Motion.standard) { unknown = list.filter { $0.id != u.id } } }
        await refresh(loud: false)
        await loadUnknown()
        return reply
    }

    // MARK: helpers

    private func announce(_ r: TextsSendReply, to name: String) {
        switch r.outcome {
        case "SEND" where !r.ok:
            // The guard passed but the carrier / Mac send failed (or waits for its one retry).
            let e = TextsError.server(status: 409, code: "send_failed", detail: r.detail)
            UINotificationFeedbackGenerator().notificationOccurred(e.tone == .warn ? .warning : .error)
            toaster.show("\(name): " + TextsError.sendFailed(r.detail), tone: e.tone, seconds: 8)
        case "SEND":
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            toaster.show("Sent to \(name).", tone: .ok)
        case "QUEUE":
            toaster.show("Queued. It goes out when \(name)'s daytime hours start.", tone: .info, seconds: 6)
        case "BLOCK":
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            let why = r.warnings.map(TextsWords.reason).joined(separator: ". ")
            toaster.show("Not sent: " + (why.isEmpty ? (r.detail ?? "the guard blocked it") : why) + ".", tone: .bad, seconds: 8)
        case "DRAFT":
            let why = r.warnings.map(TextsWords.reason).joined(separator: ". ")
            toaster.show("Kept as a draft" + (why.isEmpty ? ". Approve it from Drafts." : ": " + why + "."), tone: .warn, seconds: 7)
        default:
            if !r.warnings.isEmpty {
                toaster.show(r.warnings.map(TextsWords.reason).joined(separator: ". "), tone: .warn, seconds: 6)
            } else if r.ok {
                toaster.show("Done.", tone: .ok)
            } else {
                toaster.show("Saku Texts didn't confirm the send (\(r.detail ?? (r.outcome.isEmpty ? "no outcome" : r.outcome))). Check the conversation before resending.", tone: .warn, seconds: 7)
            }
        }
    }

    private func reloadAfterAction(thread id: String) async {
        async let a: Void = loadThread(id)
        async let b: Void = refresh(loud: false)
        _ = await (a, b)
    }

    private func removeDraft(_ id: String) {
        guard let list = drafts, list.contains(where: { $0.id == id }) else { return }
        withAnimation(Motion.standard) { drafts = list.filter { $0.id != id } }
    }

    private func removeTask(_ id: String) {
        guard let list = tasks, list.contains(where: { $0.id == id }) else { return }
        withAnimation(Motion.standard) { tasks = list.filter { $0.id != id } }
    }

    /// Ids go back to the server as numbers when they look like numbers (bigserial), else as strings.
    static func idValue(_ id: String) -> Any { Int64(id).map { $0 as Any } ?? id }

    func report(_ error: Error) {
        if error is CancellationError { return }
        if let e = error as? TextsError {
            if e.isCancel { toaster.show(e.errorDescription ?? "Cancelled."); return }
            if case .repair(let m) = e {
                withAnimation(Motion.standard) { gate = .pair(m ?? "Saku Texts no longer accepts this iPhone's session. Pair again.") }
                return
            }
        }
        let tone = (error as? TextsError)?.tone ?? .bad
        UINotificationFeedbackGenerator().notificationOccurred(tone == .warn ? .warning : .error)
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        toaster.show(text.isEmpty ? "Something went wrong. Nothing was changed on this iPhone." : text, tone: tone, seconds: 8)
    }

    // MARK: deep links

    func open(_ link: TextsLink) {
        route = link
        resolveRoute()
    }

    /// Draft and task links name their thread only after the lists load; until then they wait in `route`.
    func resolveRoute() {
        guard gate == .open, let r = route else { return }
        switch r {
        case .thread, .bill: return                          // TextsHome handles these directly
        case .draft(let id):
            if let d = drafts?.first(where: { $0.id == id }) { route = .thread(d.threadID) }
            else if drafts != nil { route = nil; pane = .drafts; toaster.show("That draft was already handled.") }
        case .task(let id):
            if let t = tasks?.first(where: { $0.id == id }), let th = t.threadID { route = .thread(th) }
            else if tasks != nil { route = nil; pane = .tasks }
        }
    }
}

/// sakuapps://texts/thread/<id> · /draft/<id> · /task/<id> · /bill/<id>
enum TextsLink: Equatable {
    case thread(String), draft(String), task(String), bill(String)

    init?(parts: [String]) {
        guard parts.count >= 2 else { return nil }
        switch parts[0] {
        case "thread": self = .thread(parts[1])
        case "draft": self = .draft(parts[1])
        case "task": self = .task(parts[1])
        case "bill": self = .bill(parts[1])
        default: return nil
        }
    }
}

extension TextsStore: WarmableStore {
    /// Silent: bearer reads only. Never Face ID, never the pairing screen pop-up (an unpaired phone stays as is).
    func warm() async {
        guard TextsAuth.isPaired, !Demo.isOn else { return }
        await refresh(loud: false)
    }
}
