import CryptoKit
import LocalAuthentication
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// SakuTunnel: chats of messages and files shared between the owner's devices.
/// Server: ~/sakutunnel/backend. Sign-in is the SakuTunnel password, once; the 30-day session cookie
/// renews itself on use, and the saved password signs back in if the session is ever gone.
/// Live updates come from the server's Socket.IO channel (TunnelSocket, like the website), with polling of the
/// chat list as a safety net (refetching a thread only when it changed).
@MainActor
final class TunnelStore: ObservableObject {
    static let host = "sakutunnel.saku.local"
    let api = APIClient(base: URL(string: "https://\(TunnelStore.host):9570/")!)
    let toaster = Toaster()
    lazy var images = TunnelImages(api: api)

    enum Gate: Equatable {
        case checking, signIn, open, unreachable(String)
        var needsRetry: Bool { switch self { case .checking, .unreachable: return true; default: return false } }
    }
    @Published var gate: Gate = .checking
    @Published var me: Int?
    @Published var chats: [TChat]?
    @Published var items: [Int: [TItem]] = [:]
    @Published var devices: [TDevice] = []
    @Published var settings: TSettings?
    @Published var uploads: [Int: [Upload]] = [:]           // per chat, files being sent
    /// Files dropped on a thread, waiting for that chat's composer to stage them.
    @Published var incoming: [Int: [URL]] = [:]
    /// Bumped whenever something may have gone into or out of Trash (the Trash screen reloads on it).
    @Published var trashTick = 0
    /// A chat deleted on another device while it was open here: its screen closes itself.
    @Published var goneChat: Int?
    /// The in-app lock (Settings > Auto-lock, or Lock now). The session stays valid; only the screen is covered.
    @Published var locked = false
    @Published var hasPin = false
    @Published var hasPasskeys = false
    private var statusAutolock: Int?
    private var lastActivity = Date()
    private var lockTask: Task<Void, Never>?
    lazy var socket: TunnelSocket = {
        let s = TunnelSocket(base: self.api.base)
        s.onEvent = { [weak self] name, data in self?.socketEvent(name, data) }
        s.onConnect = { [weak self] again in
            if again { Task { await self?.resync() } }
        }
        return s
    }()

    private static let passwordKey = "tunnel.password"
    private var pollTask: Task<Void, Never>?
    private var seen: [Int: (Double, Int)] = [:]               // chat id -> (updated_at, item_count) last loaded

    // Long-lived (AppStores.shared.tunnel). Everything below is kept in MEMORY only: SakuTunnel content
    // (chat titles, messages, files, thumbnails) is never written to the snapshot cache on disk.
    /// Selected tab and navigation paths, restored when you come back to SakuTunnel.
    var uiTab: TunnelTab = .chats
    var uiChatsPath: [TunnelRoute] = []
    var uiSettingsPath: [TunnelRoute] = []
    /// The Search tab as last shown (filters + results).
    var searchMemo: TunnelSearchMemo?
    /// SakuTunnel's screens are up (Root appeared). Live updates and the auto-lock clock only run then.
    var onScreen = false
    private let entry = SingleFlight()
    private var verified = false
    private var lastRefresh: Date?

    init() {
        api.reauth = { [weak self] in try await self?.reauthenticate() }
    }

    // MARK: sign-in

    /// Root's entry point. Already open: go live and refresh quietly (at most every 15 s). Otherwise sign in.
    /// An in-app lock that is on stays on.
    func enter() async {
        onScreen = true
        if gate == .open && verified {
            goLive()
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshQuiet()
        } else {
            await start()
        }
    }

    /// Root went away (back to the SakuApps list): stop the socket, polling and the auto-lock clock.
    func leave() {
        onScreen = false
        stopPolling()
        lockTask?.cancel(); lockTask = nil
    }

    /// Socket + polling + auto-lock, only while the screens are up.
    private func goLive() {
        guard gate == .open else { return }
        startPolling()
        startAutolock()
    }

    func start() async {
        await entry.run { [weak self] in await self?.startNow() }
        if onScreen, gate == .open { goLive() }
    }

    /// Sign in with the saved password if needed (never asks), then load. Does not go live by itself.
    private func startNow() async {
        let showing = gate == .open                      // data from earlier this session is on screen
        if !showing { gate = .checking }
        do {
            // Always first: identifies this phone as a device and sets its st_device cookie.
            let s: TStatus = try await api.get("api/auth/status")
            me = s.device?.id
            note(s)
            if !s.authenticated {
                guard Keychain.get(Self.passwordKey) != nil else { gate = .signIn; return }
                try await reauthenticate()
            }
            gate = .open
            verified = true
            if Demo.isOn, Demo.screen == "tunnel.lock" { locked = true }
            await refresh()
        } catch is CancellationError {
            return
        } catch APIError.unauthorized {
            gate = .signIn
        } catch {
            if showing { toaster.show("Offline. Showing saved data.") }
            else { gate = .unreachable(error.localizedDescription) }
        }
    }

    private func reauthenticate() async throws {
        guard let pw = Keychain.get(Self.passwordKey) else { gate = .signIn; throw APIError.unauthorized }
        do {
            try await api.raw("POST", "api/auth/login", json: ["password": pw], retry: false)
        } catch APIError.server(let status, _) where status == 401 {
            Keychain.set(nil, for: Self.passwordKey)        // password changed elsewhere: ask again
            gate = .signIn
            throw APIError.unauthorized
        }
    }

    func signIn(password: String) async -> String? {
        do {
            try await api.raw("POST", "api/auth/login", json: ["password": password], retry: false)
            Keychain.set(password, for: Self.passwordKey)
            try await opened()
            return nil
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong password" : msg
        } catch {
            return error.localizedDescription
        }
    }

    /// After any successful sign-in (password or pairing link): who am I, then load and go live.
    private func opened() async throws {
        let s: TStatus = try await api.get("api/auth/status")
        me = s.device?.id
        note(s)
        bump()
        verified = true
        withAnimation(Motion.standard) { gate = .open; locked = false }
        await refresh()
        startPolling()
        startAutolock()
    }

    private func note(_ s: TStatus) {
        hasPin = s.has_pin ?? false
        hasPasskeys = s.has_passkeys ?? false
        statusAutolock = s.autolock_min
    }

    /// Sign in with a pairing link (or its bare token) shown by another signed-in device (Pair a device).
    /// The link works once and expires 10 minutes after it was made.
    func claimPair(_ link: String) async -> String? {
        let raw = link.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = URLComponents(string: raw)?.queryItems?.first(where: { $0.name == "token" })?.value ?? raw
        guard !token.isEmpty, !token.contains("/") else { return "That isn't a pairing link." }
        do {
            try await api.raw("POST", "api/pair/claim", json: ["token": token], retry: false)
            try await opened()
            return nil
        } catch APIError.server(let status, let msg) {
            return status == 400 ? "That pairing link is invalid or has expired. Make a new one on the other device." : msg
        } catch {
            return error.localizedDescription
        }
    }

    func signOut() async {
        stopPolling()
        lockTask?.cancel(); lockTask = nil
        locked = false
        try? await api.raw("POST", "api/auth/logout", retry: false)
        Keychain.set(nil, for: Self.passwordKey)
        chats = nil; items = [:]; images.clear()
        verified = false
        searchMemo = nil; uiChatsPath = []; uiSettingsPath = []
        ScreenMemo.clear(prefix: "tunnel.")
        gate = .signIn
    }

    // MARK: live updates (socket while on screen; polling as the safety net; both stop in the background)

    var openChat: Int?

    func startPolling() {
        pollTask?.cancel()
        socket.start()
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                tick += 1
                // With the live socket up, polling is only a slow safety net.
                if self.socket.connected && tick % 6 != 0 { continue }
                await self.loadChats(quiet: true)
            }
        }
    }
    func stopPolling() { pollTask?.cancel(); pollTask = nil; socket.stop() }

    /// Catch up after the socket dropped and came back (live events are not replayed).
    func resync() async {
        await loadChats(quiet: true)
        if let c = openChat { await loadItems(c) }
    }

    // MARK: live events (same handling as the website's store)

    private func socketEvent(_ name: String, _ data: Any?) {
        let d = data as? [String: Any]
        switch name {
        case "item:new":
            if let it = Self.decode(d?["item"], as: TItem.self), items[it.chat_id] != nil {
                withAnimation(Motion.standard) { upsert(it) }
            }
            if d?["restored"] as? Bool == true { trashTick += 1 }
            Task { await loadChats(quiet: true) }
        case "item:update":
            if let it = Self.decode(data, as: TItem.self), items[it.chat_id]?.contains(where: { $0.id == it.id }) == true {
                upsert(it)
            }
        case "item:delete":
            if let id = d?["id"] as? Int {
                withAnimation(Motion.standard) { drop([id]) }
                if d?["permanent"] as? Bool == true { images.forget(id) }
            }
            trashTick += 1
            Task { await loadChats(quiet: true) }
        case "chat:new":
            trashTick += 1
            Task { await loadChats(quiet: true) }
        case "chat:update":
            Task { await loadChats(quiet: true) }
        case "chat:delete":
            if let id = d?["id"] as? Int {
                withAnimation(Motion.standard) { chats?.removeAll { $0.id == id } }
                if openChat == id { goneChat = id }
            }
            trashTick += 1
            Task { await loadChats(quiet: true) }
        case "trash:empty":
            trashTick += 1
        case "items:bulk":
            trashTick += 1
            Task { await resync() }
        case "settings:update":
            Task { await loadSettings() }
        case "clipboard":
            if let t = d?["text"] as? String, !t.isEmpty {
                UIPasteboard.general.string = t
                toaster.show("Clipboard synced from another device")
            }
        default: break
        }
    }

    private static func decode<T: Decodable>(_ v: Any?, as type: T.Type) -> T? {
        guard let v, JSONSerialization.isValidJSONObject(v),
              let data = try? JSONSerialization.data(withJSONObject: v) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Puts text on the clipboard of every other signed-in device (Settings > Clipboard sync).
    func pushClipboard(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if Demo.isOn || socket.emit("clipboard", ["text": t]) {
            toaster.show("Pushed to all devices", tone: .ok)
        } else {
            toaster.show("Not connected to the other devices right now. Try again in a moment.", tone: .bad)
        }
    }

    // MARK: in-app lock (the website's auto-lock and Lock button)

    var autolockMinutes: Int { settings?.autolock_min ?? statusAutolock ?? 15 }

    func bump() { lastActivity = Date() }

    func lockNow() { withAnimation(Motion.standard) { locked = true } }

    private func startAutolock() {
        lockTask?.cancel()
        bump()
        guard !Demo.isOn else { return }
        lockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let mins = self.autolockMinutes
                if self.gate == .open, !self.locked, mins > 0,
                   Date().timeIntervalSince(self.lastActivity) > Double(mins) * 60 {
                    self.lockNow()
                }
            }
        }
    }

    private func unlocked() {
        bump()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(Motion.standard) { locked = false }
    }

    func unlock(pin: String) async -> String? {
        struct R: Decodable { let ok: Bool }
        do {
            let r: R = try await api.send("POST", "api/auth/pin", json: ["pin": pin])
            if r.ok { unlocked(); return nil }
            return "Wrong PIN"
        } catch { return error.localizedDescription }
    }

    func unlock(password: String) async -> String? {
        do {
            try await api.raw("POST", "api/auth/login", json: ["password": password], retry: false)
            Keychain.set(password, for: Self.passwordKey)
            unlocked()
            return nil
        } catch APIError.server(let status, let msg) {
            return status == 401 ? "Wrong password" : msg
        } catch { return error.localizedDescription }
    }

    /// Face ID (or the iPhone passcode): this app's stand-in for the website's passkey unlock.
    func unlockWithDevice() async -> String? {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            return "Face ID isn't available on this iPhone."
        }
        do {
            if try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock SakuTunnel") {
                unlocked(); return nil
            }
            return "Not unlocked"
        } catch let e as LAError where e.code == .userCancel || e.code == .appCancel || e.code == .systemCancel {
            return nil
        } catch { return error.localizedDescription }
    }

    func refresh() async {
        lastRefresh = Date()
        await loadChats(quiet: false)
        await loadDevices()
        if let c = openChat { await loadItems(c) }
    }

    /// The same data in place, without error toasts (coming back to an app that is already showing data).
    func refreshQuiet() async {
        lastRefresh = Date()
        await loadChats(quiet: true)
        await loadDevices()
        if let c = openChat { await loadItems(c) }
    }

    func loadChats(quiet: Bool) async {
        do {
            let list: [TChat] = try await api.get("api/chats")
            if list != chats { withAnimation(Motion.standard) { chats = list } }
            // Refetch the open thread only when the server says it changed.
            if let c = openChat, let chat = list.first(where: { $0.id == c }),
               let last = seen[c], last != (chat.updated_at, chat.item_count) {
                await loadItems(c)
            }
        } catch is CancellationError {
        } catch {
            if !quiet { toaster.show(error.localizedDescription, tone: .bad) }
        }
    }

    func loadItems(_ chat: Int) async {
        do {
            let list: [TItem] = try await api.get("api/chats/\(chat)/items")
            if let c = chats?.first(where: { $0.id == chat }) { seen[chat] = (c.updated_at, c.item_count) }
            if items[chat] != list { items[chat] = list }
        } catch is CancellationError {
        } catch {
            toaster.show(error.localizedDescription, tone: .bad)
        }
    }

    func loadDevices() async {
        if let d: [TDevice] = try? await api.get("api/devices") { devices = d }
    }

    func deviceName(_ id: Int?) -> String? {
        guard let id else { return nil }
        return devices.first(where: { $0.id == id })?.name
    }

    private func upsert(_ item: TItem) {
        var list = items[item.chat_id] ?? []
        if let i = list.firstIndex(where: { $0.id == item.id }) { list[i] = item } else { list.append(item) }
        list.sort { ($0.created_at, $0.id) < ($1.created_at, $1.id) }
        items[item.chat_id] = list
    }
    private func drop(_ ids: Set<Int>) {
        for (k, v) in items { items[k] = v.filter { !ids.contains($0.id) } }
    }

    // MARK: chats

    /// Nil plus the reason when it failed (the New chat sheet shows it, like the website's modal).
    func createChat(_ title: String) async -> Result<TChat, Error> {
        do {
            let c: TChat = try await api.send("POST", "api/chats", json: ["title": String(title.prefix(120))])
            await loadChats(quiet: true)
            return .success(c)
        } catch { return .failure(error) }
    }

    /// The chat (or, with nil, everything) as one ZIP: every file plus manifest.json with the messages.
    func export(_ chat: TChat?) async -> URL? {
        let path = chat.map { "api/export?chat=\($0.id)" } ?? "api/export"
        let name = chat.map { "\($0.title.replacingOccurrences(of: "/", with: "-")).zip" } ?? "sakutunnel-full-export.zip"
        do { return try await api.download(path, as: name, timeout: 1800) }
        catch is CancellationError { return nil }
        catch { toaster.show(error.localizedDescription, tone: .bad); return nil }
    }

    func patchChat(_ id: Int, _ body: [String: Any]) async {
        do {
            let _: TChat = try await api.send("PATCH", "api/chats/\(id)", json: body)
            await loadChats(quiet: true)
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    func trashChat(_ chat: TChat) async -> Bool {
        do {
            try await api.raw("DELETE", "api/chats/\(chat.id)")
            await loadChats(quiet: true)
            toaster.show("\u{201C}\(chat.title)\u{201D} moved to Trash", seconds: 7, action: "Undo") { [weak self] in
                Task { await self?.restoreChat(chat.id) }
            }
            return true
        } catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }

    func restoreChat(_ id: Int) async {
        do {
            let _: TChat = try await api.send("POST", "api/chats/\(id)/restore")
            await loadChats(quiet: true)
            toaster.show("Chat restored", tone: .ok)
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    // MARK: items

    func sendText(_ text: String, to chat: Int) async -> Bool {
        do {
            let it: TItem = try await api.send("POST", "api/chats/\(chat)/text", json: ["text": text])
            withAnimation(Motion.standard) { upsert(it) }
            if it.kind == .link {
                // The link card is fetched in the background; pick it up a moment later.
                Task { try? await Task.sleep(nanoseconds: 3_000_000_000); await self.loadItems(chat) }
            }
            await loadChats(quiet: true)
            return true
        } catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }

    func setPinned(_ item: TItem, _ pinned: Bool) async {
        do {
            let it: TItem = try await api.send("PATCH", "api/items/\(item.id)", json: ["pinned": pinned])
            upsert(it)
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    func setTags(_ item: TItem, _ tags: [String]) async {
        do {
            let it: TItem = try await api.send("PATCH", "api/items/\(item.id)", json: ["tags": tags])
            upsert(it)
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    func tags() async -> [TTag] { (try? await api.get("api/tags")) ?? [] }

    func copied(_ item: TItem) {
        Task { try? await api.raw("POST", "api/items/\(item.id)/copy") }
        toaster.show("Copied", tone: .ok, seconds: 2)
    }

    func trash(_ ids: [Int]) async {
        guard !ids.isEmpty else { return }
        do {
            if ids.count == 1 { try await api.raw("DELETE", "api/items/\(ids[0])") }
            else { try await api.raw("POST", "api/items/bulk", json: ["ids": ids, "action": "delete"]) }
            withAnimation(Motion.standard) { drop(Set(ids)) }
            await loadChats(quiet: true)
            toaster.show(ids.count == 1 ? "Moved to Trash" : "\(ids.count) items moved to Trash", seconds: 7,
                         action: "Undo") { [weak self] in
                Task { await self?.bulk(ids, "restore", note: "Restored") }
            }
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    /// Permanent: the content and its encryption key are destroyed on the server.
    func destroy(_ ids: [Int]) async {
        guard !ids.isEmpty else { return }
        do {
            if ids.count == 1 { try await api.raw("DELETE", "api/items/\(ids[0])?permanent=1") }
            else { try await api.raw("POST", "api/items/bulk", json: ["ids": ids, "action": "delete_permanent"]) }
            withAnimation(Motion.standard) { drop(Set(ids)) }
            ids.forEach { images.forget($0) }
            await loadChats(quiet: true)
            toaster.show("Deleted permanently", tone: .ok)
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    func bulk(_ ids: [Int], _ action: String, extra: [String: Any] = [:], note: String? = nil) async {
        var body: [String: Any] = ["ids": ids, "action": action]
        body.merge(extra) { $1 }
        do {
            try await api.raw("POST", "api/items/bulk", json: body)
            if let c = openChat { await loadItems(c) }
            await loadChats(quiet: true)
            if let note { toaster.show(note, tone: .ok) }
        } catch { toaster.show(error.localizedDescription, tone: .bad) }
    }

    /// Original file in a temporary folder, for the viewer, sharing and saving.
    /// `view: true` is logged by the server as "viewed" (the viewer); otherwise as a download.
    func original(_ item: TItem, view: Bool = false) async -> URL? {
        guard let path = item.download_url else { return nil }
        do { return try await api.download(String(path.dropFirst()) + (view ? "" : "?dl=1"), as: item.filename ?? "file-\(item.id)") }
        catch is CancellationError { return nil }
        catch { toaster.show(error.localizedDescription, tone: .bad); return nil }
    }

    func zip(_ ids: [Int]) async -> URL? {
        do {
            return try await api.download("api/items/zip?ids=" + ids.map(String.init).joined(separator: ","),
                                          as: "SakuTunnel \(ids.count) items.zip")
        } catch is CancellationError { return nil }
        catch { toaster.show(error.localizedDescription, tone: .bad); return nil }
    }

    /// Streaming URL + cookies for AVPlayer (video and audio play straight from the server, with seeking).
    func streamURL(_ item: TItem) -> URL? {
        guard let p = item.download_url else { return nil }
        return api.url(String(p.dropFirst()))
    }
    var cookies: [HTTPCookie] { HTTPCookieStorage.shared.cookies(for: api.base) ?? [] }

    // MARK: uploads

    struct Upload: Identifiable, Equatable {
        let id = UUID()
        let name: String
        let size: Int
        var progress: Double = 0
        var failed: String?
    }

    /// Sends files one after another; the caption rides on the first, and 2+ files share an album id.
    func send(files: [URL], caption: String, to chat: Int) async -> Bool {
        bump()
        // Keep going for a while if the app is sent to the background mid-upload.
        let background = BackgroundWork(name: "SakuTunnel upload")
        defer { background.end() }
        let group: String? = files.count > 1 ? Self.groupId() : nil
        var rows = files.map { Upload(name: $0.lastPathComponent, size: Self.size($0)) }
        uploads[chat] = rows
        var ok = true
        for (i, f) in files.enumerated() {
            do {
                let it = try await upload(f, chat: chat, caption: i == 0 && !caption.isEmpty ? caption : nil,
                                          group: group) { p in
                    rows[i].progress = p
                    self.uploads[chat] = rows
                }
                withAnimation(Motion.standard) { upsert(it) }
                rows[i].progress = 1
            } catch is CancellationError {
                ok = false; break
            } catch {
                ok = false
                rows[i].failed = error.localizedDescription
                toaster.show("Upload failed: \(f.lastPathComponent) — \(error.localizedDescription)", tone: .bad, seconds: 7)
            }
            uploads[chat] = rows
        }
        withAnimation(Motion.standard) { uploads[chat] = rows.filter { $0.failed != nil } }
        if uploads[chat]?.isEmpty == true { uploads[chat] = nil }
        await loadChats(quiet: true)
        return ok
    }

    func clearFailedUploads(_ chat: Int) { uploads[chat] = nil }

    /// 8 MiB, as the website: small files go in one request, bigger ones in 8 MiB chunks (each a whole
    /// number of the server's 1 MiB encryption segments; only the last may be shorter).
    private static let small = 8 * 1024 * 1024
    /// Uploads that failed part-way, per file, so a retry carries on from the last chunk the server has.
    private var resumable: [String: String] = [:]

    private func upload(_ file: URL, chat: Int, caption: String?, group: String?,
                        progress: @escaping (Double) -> Void) async throws -> TItem {
        let size = Self.size(file)
        let name = file.lastPathComponent
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        if size <= Self.small {
            let boundary = "sakuapps-" + UUID().uuidString
            var body = Data()
            func field(_ k: String, _ v: String) {
                body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n".data(using: .utf8)!)
            }
            if let caption { field("caption", caption) }
            if let group { field("group", group) }
            let quoted = name.replacingOccurrences(of: "\"", with: "'")
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(quoted)\"\r\nContent-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
            body.append(try Data(contentsOf: file))
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            progress(0.5)
            let (data, _) = try await api.body("POST", "api/chats/\(chat)/upload", data: body,
                                               contentType: "multipart/form-data; boundary=\(boundary)", timeout: 300)
            return try api.decodeJSON(data)
        }
        // Chunked: 8 MiB pieces, strictly in order, each with its SHA-256 (the server checks every chunk,
        // encrypts it and appends it to the stored file). Resumes from /status after a failure.
        let chunk = Self.small
        let total = Int(ceil(Double(size) / Double(chunk)))
        let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?
            .timeIntervalSince1970 ?? 0
        let key = "\(chat)|\(name)|\(size)|\(mtime)"
        var uploadId = resumable[key]
        var idx = 0
        if let u = uploadId {
            if let st: TUploadStatus = try? await api.get("api/upload/\(u)/status") { idx = st.next } else { uploadId = nil }
        }
        if uploadId == nil {
            let initReply: TUploadInit = try await api.send("POST", "api/upload/init", json: [
                "chat_id": chat, "filename": name, "total_chunks": total, "mime": mime, "size": size,
            ])
            uploadId = initReply.upload_id
            resumable[key] = initReply.upload_id
            idx = 0
        }
        guard let uid = uploadId else { throw APIError.offline("Upload could not start") }
        let fh = try FileHandle(forReadingFrom: file)
        defer { try? fh.close() }
        progress(Double(idx) / Double(total) * 0.97)
        do {
            while idx < total {
                try Task.checkCancellation()
                try fh.seek(toOffset: UInt64(idx * chunk))
                let piece = try fh.read(upToCount: chunk) ?? Data()
                let sha = SHA256.hash(data: piece).map { String(format: "%02x", $0) }.joined()
                var attempt = 0
                while true {
                    do {
                        try await api.body("PUT", "api/upload/\(uid)/chunk/\(idx)", data: piece,
                                           contentType: "application/octet-stream",
                                           headers: ["X-Chunk-SHA256": sha], timeout: 180)
                        idx += 1
                        break
                    } catch APIError.server(let status, _) where status == 409 {
                        struct St: Decodable { let next: Int }
                        let st: St = try await api.get("api/upload/\(uid)/status")
                        idx = st.next
                        break
                    } catch APIError.server(let status, let msg) where status == 400 || status == 404 {
                        if status == 404 { resumable[key] = nil }            // the server no longer knows it
                        throw APIError.server(status: status, message: msg)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        attempt += 1
                        if attempt > 6 { throw error }
                        try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
                    }
                }
                progress(Double(idx) / Double(total) * 0.97)
            }
            var done: [String: Any] = [:]
            if let caption { done["caption"] = caption }
            if let group { done["group"] = group }
            let item: TItem = try await api.send("POST", "api/upload/\(uid)/complete", json: done, timeout: 300)
            resumable[key] = nil
            return item
        } catch {
            if error is CancellationError {
                resumable[key] = nil
                try? await api.raw("DELETE", "api/upload/\(uid)", retry: false)
            }
            throw error
        }
    }

    private static func size(_ u: URL) -> Int {
        (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }
    private static func groupId() -> String {
        let t = String(Int(Date().timeIntervalSince1970 * 1000), radix: 36)
        let chars = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return t + String((0..<6).map { _ in chars.randomElement()! })
    }

    // MARK: search, trash, devices, settings

    func search(_ q: String, kind: String?, pinned: Bool, tag: String?, chat: Int?,
                device: Int? = nil, since: Date? = nil) async throws -> [TItem] {
        var c = URLComponents()
        var qi: [URLQueryItem] = []
        if !q.isEmpty { qi.append(.init(name: "q", value: q)) }
        if let kind { qi.append(.init(name: "kind", value: kind)) }
        if pinned { qi.append(.init(name: "pinned", value: "1")) }
        if let tag { qi.append(.init(name: "tag", value: tag)) }
        if let chat { qi.append(.init(name: "chat_id", value: String(chat))) }
        if let device { qi.append(.init(name: "device_id", value: String(device))) }
        if let since { qi.append(.init(name: "since", value: String(Int(since.timeIntervalSince1970 * 1000)))) }
        c.queryItems = qi
        // URLComponents leaves '+' alone, but servers read a bare '+' in a query as a space
        let query = (c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        return try await api.get("api/search" + (qi.isEmpty ? "" : "?" + query))
    }

    func trashList() async throws -> TTrash { try await api.get("api/trash") }

    func restoreChatQuiet(_ id: Int) async -> Bool {
        do { let _: TChat = try await api.send("POST", "api/chats/\(id)/restore"); await loadChats(quiet: true)
             toaster.show("Chat restored", tone: .ok); return true }
        catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }
    func restoreItem(_ id: Int) async -> Bool {
        do { let _: TItem = try await api.send("POST", "api/items/\(id)/restore"); await loadChats(quiet: true); return true }
        catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }
    func destroyChat(_ id: Int) async -> Bool {
        do { try await api.raw("DELETE", "api/chats/\(id)?permanent=1"); await loadChats(quiet: true); return true }
        catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }
    func emptyTrash() async -> Bool {
        do {
            try await api.raw("POST", "api/trash/empty", timeout: 120)
            images.clear()
            toaster.show("Trash emptied", tone: .ok)
            return true
        } catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }

    func renameDevice(_ id: Int, _ alias: String) async {
        do { try await api.raw("PATCH", "api/devices/\(id)", json: ["alias": String(alias.prefix(60))]); await loadDevices() }
        catch { toaster.show(error.localizedDescription, tone: .bad) }
    }
    func activity(_ id: Int) async throws -> [TEvent] { try await api.get("api/devices/\(id)/activity") }

    func loadSettings() async {
        do { settings = try await api.get("api/settings") }
        catch is CancellationError {}
        catch { toaster.show(error.localizedDescription, tone: .bad) }
    }
    func saveSettings(_ patch: [String: Any]) async {
        do { try await api.raw("PUT", "api/settings", json: patch); await loadSettings() }
        catch { toaster.show(error.localizedDescription, tone: .bad); await loadSettings() }
    }
    func changePassword(current: String, new: String) async -> String? {
        do {
            try await api.raw("POST", "api/settings/password", json: ["current": current, "new": new])
            Keychain.set(new, for: Self.passwordKey)
            return nil
        } catch APIError.server(let s, let m) { return s == 403 ? "Current password is wrong" : m }
        catch { return error.localizedDescription }
    }
    func setPin(_ pin: String?) async -> Bool {
        do {
            try await api.raw("POST", "api/settings/pin", json: ["pin": pin ?? ""])
            hasPin = !(pin ?? "").isEmpty
            toaster.show(hasPin ? "PIN saved" : "PIN removed", tone: .ok)
            return true
        } catch { toaster.show(error.localizedDescription, tone: .bad); return false }
    }

    func passkeys() async throws -> [TPasskey] {
        let r: TPasskeys = try await api.get("api/auth/webauthn/credentials")
        return r.passkeys
    }

    func removePasskey(_ p: TPasskey) async -> Bool {
        do {
            try await api.raw("DELETE", "api/auth/webauthn/credentials/\(p.id)")
            toaster.show("Passkey removed", tone: .ok)
            return true
        } catch { toaster.show("Could not remove passkey: \(error.localizedDescription)", tone: .bad); return false }
    }

    func pairLink(alias: String) async -> String? {
        struct P: Decodable { let url: String }
        do {
            let p: P = try await api.send("POST", "api/pair/create", json: alias.isEmpty ? [:] : ["alias": alias])
            return p.url
        } catch { toaster.show(error.localizedDescription, tone: .bad); return nil }
    }
}

/// Previews (JPEG, cached forever by the server's rules) loaded with the app's session cookie.
/// At most 4 at a time: the server is one worker on slow NAS storage.
@MainActor
final class TunnelImages {
    private let api: APIClient
    private let cache = NSCache<NSNumber, UIImage>()
    private var inflight: [Int: Task<UIImage?, Never>] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(api: APIClient) { self.api = api; cache.countLimit = 300 }

    func cached(_ id: Int) -> UIImage? { cache.object(forKey: NSNumber(value: id)) }

    func load(_ item: TItem) async -> UIImage? {
        if let i = cached(item.id) { return i }
        guard let p = item.preview_url else { return nil }
        if let t = inflight[item.id] { return await t.value }
        let t = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            await self.acquire()
            defer { self.release() }
            for attempt in 0..<3 {
                if let r = try? await self.api.raw("GET", String(p.dropFirst()), retry: true, timeout: 60),
                   let img = UIImage(data: r.0) {
                    let ready = await img.byPreparingForDisplay() ?? img
                    self.cache.setObject(ready, forKey: NSNumber(value: item.id))
                    return ready
                }
                try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_200_000_000)
            }
            return nil
        }
        inflight[item.id] = t
        let img = await t.value
        inflight[item.id] = nil
        return img
    }

    func forget(_ id: Int) { cache.removeObject(forKey: NSNumber(value: id)) }
    func clear() { cache.removeAllObjects() }

    private func acquire() async {
        if running < 4 { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if waiters.isEmpty { running -= 1 } else { waiters.removeFirst().resume() }
    }
}

/// Asks iOS for extra time to finish an upload when the app leaves the screen.
@MainActor
final class BackgroundWork {
    private var id: UIBackgroundTaskIdentifier = .invalid
    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}


extension TunnelStore: WarmableStore {
    /// Silent: signs in only with the saved password (never asks, never Face ID), loads the chat list and
    /// devices into memory. No socket, no polling, no auto-lock clock unless SakuTunnel is on screen.
    func warm() async {
        if gate == .open && verified {
            if let t = lastRefresh, Date().timeIntervalSince(t) < 15 { return }
            await refreshQuiet()
        } else if gate != .signIn {
            await start()
        }
    }
}
