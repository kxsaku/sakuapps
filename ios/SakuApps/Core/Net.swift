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
