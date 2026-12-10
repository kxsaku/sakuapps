import Foundation

/// Live events from the SakuTunnel server, the same channel the website listens on: a small Socket.IO client
/// (Engine.IO 4, as served by python-socketio 5) over a WebSocket. It joins the default namespace, answers the
/// server's pings, hands every event to `onEvent`, can `emit` (clipboard sync), and reconnects with backoff.
/// The server only accepts the socket with a valid st_session cookie, so the app's cookies ride the handshake.
@MainActor
final class TunnelSocket {
    var onEvent: ((String, Any?) -> Void)?
    /// Called each time the namespace is joined; `again` is true after a drop (the caller catches up then).
    var onConnect: ((_ again: Bool) -> Void)?
    private(set) var connected = false

    private let base: URL
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var loop: Task<Void, Never>?
    private var running = false
    private var attempts = 0
    private var joinedBefore = false

    init(base: URL) { self.base = base }

    func start() {
        guard !running, !Demo.isOn else { return }
        running = true
        connect()
    }

    func stop() {
        running = false
        loop?.cancel(); loop = nil
        task?.cancel(with: .goingAway, reason: nil); task = nil
        session?.invalidateAndCancel(); session = nil
        connected = false
        joinedBefore = false
        attempts = 0
    }

    /// Sends an event to the server. False when the socket isn't joined right now.
    @discardableResult
    func emit(_ name: String, _ data: [String: Any]) -> Bool {
        let packet: [Any] = [name, data]
        guard connected, let task,
              let json = try? JSONSerialization.data(withJSONObject: packet),
              let s = String(data: json, encoding: .utf8) else { return false }
        task.send(.string("42" + s)) { _ in }
        return true
    }

    // MARK: connection

    private func connect() {
        guard running, var c = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return }
        c.scheme = base.scheme == "http" ? "ws" : "wss"
        c.path = "/socket.io/"
        c.queryItems = [URLQueryItem(name: "EIO", value: "4"), URLQueryItem(name: "transport", value: "websocket")]
        guard let url = c.url else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        let cookies = HTTPCookieStorage.shared.cookies(for: base) ?? []
        for (k, v) in HTTPCookie.requestHeaderFields(with: cookies) { req.setValue(v, forHTTPHeaderField: k) }
        let cfg = URLSessionConfiguration.default
        cfg.httpShouldSetCookies = false            // the Cookie header above is the one that counts
        let s = URLSession(configuration: cfg)
        session?.invalidateAndCancel()
        session = s
        let t = s.webSocketTask(with: req)
        task = t
        t.resume()
        loop = Task { [weak self] in await self?.receive(t) }
    }

    private func receive(_ t: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            let msg: URLSessionWebSocketTask.Message
            do { msg = try await t.receive() } catch { break }
            var text: String?
            switch msg {
            case .string(let s): text = s
            case .data(let d): text = String(data: d, encoding: .utf8)
            @unknown default: text = nil
            }
            if let text { handle(text, on: t) }
        }
        guard task === t else { return }           // stopped or replaced: nothing to do
        dropped()
    }

    private func dropped() {
        connected = false
        task = nil
        guard running else { return }
        attempts += 1
        let delay = min(30.0, pow(2.0, Double(min(attempts, 5))))
        loop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    // MARK: packets

    /// Engine.IO packet: 0 open, 1 close, 2 ping, 3 pong, 4 message (a Socket.IO packet follows).
    private func handle(_ p: String, on t: URLSessionWebSocketTask) {
        guard let type = p.first else { return }
        let rest = String(p.dropFirst())
        switch type {
        case "0": t.send(.string("40")) { _ in }                  // open: join the default namespace
        case "2": t.send(.string("3")) { _ in }                   // ping: pong
        case "1": t.cancel(with: .normalClosure, reason: nil)
        case "4": socketPacket(rest)
        default: break
        }
    }

    /// Socket.IO packet: 0 connect, 1 disconnect, 2 event, 4 connect refused.
    private func socketPacket(_ p: String) {
        guard let kind = p.first else { return }
        var body = Substring(p.dropFirst())
        switch kind {
        case "0":
            let again = joinedBefore
            connected = true; joinedBefore = true; attempts = 0
            onConnect?(again)
        case "1", "4":                                             // left, or refused (no valid session)
            connected = false
            task?.cancel(with: .normalClosure, reason: nil)
        case "2":
            if body.hasPrefix("/"), let comma = body.firstIndex(of: ",") { body = body[body.index(after: comma)...] }
            while let c = body.first, c.isNumber { body = body.dropFirst() }   // optional ack id
            guard let data = String(body).data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  let name = arr.first as? String else { return }
            onEvent?(name, arr.count > 1 ? arr[1] : nil)
        default: break
        }
    }
}
