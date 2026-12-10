import Foundation

enum APIError: LocalizedError, Equatable {
    case unauthorized
    case server(status: Int, message: String)
    case offline(String)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Signed out. Enter your PIN again."
        case .server(_, let m): return m
        case .offline(let m): return m
        case .decoding(let m): return "Unexpected reply from the server (\(m))."
        }
    }
}

/// One HTTP client per Saku app. Cookies live in the shared cookie store, so a session cookie set by a
/// login call is sent on every later call to the same host, and survives app restarts (30-day sessions).
/// `reauth` is called once on a 401 (sign in again with the saved credential) and the call is retried.
final class APIClient {
    let base: URL
    let session: URLSession
    var reauth: (() async throws -> Void)?
    var extraHeaders: [String: String] = [:]

    init(base: URL) {
        self.base = base
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.timeoutIntervalForRequest = 120         // upper bound; each request sets its own (20 s default)
        cfg.waitsForConnectivity = false
        if Demo.isOn { cfg.protocolClasses = [DemoURLProtocol.self] }
        session = URLSession(configuration: cfg)
    }

    func url(_ path: String) -> URL {
        URL(string: path, relativeTo: base)!.absoluteURL
    }

    @discardableResult
    func raw(_ method: String, _ path: String, json: Any? = nil, retry: Bool = true,
             timeout: TimeInterval? = nil) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url(path))
        req.timeoutInterval = timeout ?? 20
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        for (k, v) in extraHeaders { req.setValue(v, forHTTPHeaderField: k) }
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await session.data(for: req)
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()                 // the screen went away; not a network problem
        } catch let e as URLError {
            throw APIError.offline(Self.describe(e))
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError.offline("No reply") }
        if http.statusCode == 401 {
            if retry, let reauth {
                try await reauth()
                return try await raw(method, path, json: json, retry: false, timeout: timeout)
            }
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw APIError.server(status: http.statusCode, message: msg ?? "Error \(http.statusCode)")
        }
        return (data, http)
    }

    /// A request with a raw body (uploads). Same error handling as `raw`. `retry: true` opts in to `raw`'s one-time
    /// 401 reauth + retry; it is off by default so apps that never asked for it behave exactly as before.
    @discardableResult
    func body(_ method: String, _ path: String, data: Data, contentType: String,
              headers: [String: String] = [:], timeout: TimeInterval = 120,
              retry: Bool = false) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url(path))
        req.timeoutInterval = timeout
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        for (k, v) in extraHeaders.merging(headers, uniquingKeysWith: { $1 }) { req.setValue(v, forHTTPHeaderField: k) }
        let out: Data, resp: URLResponse
        do {
            (out, resp) = try await session.upload(for: req, from: data)
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch let e as URLError {
            throw APIError.offline(Self.describe(e))
        }
        guard let http = resp as? HTTPURLResponse else { throw APIError.offline("No reply") }
        if http.statusCode == 401 {
            if retry, let reauth {
                try await reauth()
                return try await body(method, path, data: data, contentType: contentType, headers: headers,
                                      timeout: timeout, retry: false)
            }
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            let msg = (try? JSONSerialization.jsonObject(with: out) as? [String: Any])?["error"] as? String
            throw APIError.server(status: http.statusCode, message: msg ?? "Error \(http.statusCode)")
        }
        return (out, http)
    }

    /// GET a file to a temporary location (for viewing, sharing and saving originals). `retry: true` opts in to
    /// `raw`'s one-time 401 reauth + retry (off by default, so other apps behave exactly as before).
    func download(_ path: String, as name: String, timeout: TimeInterval = 300, retry: Bool = false) async throws -> URL {
        var req = URLRequest(url: url(path))
        req.timeoutInterval = timeout
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        let tmp: URL, resp: URLResponse
        do { (tmp, resp) = try await session.download(for: req) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch let e as URLError { throw APIError.offline(Self.describe(e)) }
        guard let http = resp as? HTTPURLResponse else { throw APIError.offline("No reply") }
        if http.statusCode == 401 {
            try? FileManager.default.removeItem(at: tmp)
            if retry, let reauth {
                try await reauth()
                return try await download(path, as: name, timeout: timeout, retry: false)
            }
            throw APIError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else { throw APIError.server(status: http.statusCode, message: "Error \(http.statusCode)") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let dest = dir.appendingPathComponent(safe.isEmpty ? "file" : safe)
        try FileManager.default.moveItem(at: tmp, to: dest)
        return dest
    }

    func decodeJSON<T: Decodable>(_ data: Data, as type: T.Type = T.self) throws -> T { try decode(data) }

    func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try decode(try await raw("GET", path).0)
    }

    func send<T: Decodable>(_ method: String, _ path: String, json: Any? = nil, as type: T.Type = T.self,
                            timeout: TimeInterval? = nil) async throws -> T {
        try decode(try await raw(method, path, json: json, timeout: timeout).0)
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw APIError.decoding(String(describing: error).prefix(160).description) }
    }

    static func describe(_ e: URLError) -> String {
        switch e.code {
        case .notConnectedToInternet, .networkConnectionLost: return "No connection. Check Wi-Fi or Tailscale."
        case .cannotFindHost, .dnsLookupFailed: return "Can't find the server. Is Tailscale on?"
        case .timedOut: return "The server took too long to answer. It may be busy (the nightly VM backup slows it down); try again in a minute."
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot, .secureConnectionFailed:
            return "The server's certificate isn't trusted on this phone (SAKU-CA)."
        default: return "Can't reach the server (\(e.code.rawValue))."
        }
    }
}

/// Small helper so empty JSON replies ({"ok": true}) can be decoded without a model.
struct OK: Decodable {}
