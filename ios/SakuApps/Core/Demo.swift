import Foundation

/// Demo mode: launched with `-demo YES` (CI screenshots, simulator). Every request is answered from
/// synthetic fixtures by DemoURLProtocol, so nothing ever reaches a real server and no real data is in the
/// repo. Writes are accepted and echoed back, so whole flows can be exercised safely.
enum Demo {
    static let isOn = UserDefaults.standard.bool(forKey: "demo")
    /// Screen to open on launch (`-screen time.day`), used by the screenshot job.
    static let screen = UserDefaults.standard.string(forKey: "screen")

    typealias Handler = (_ method: String, _ path: String, _ query: [String: String], _ body: Any?) -> (Int, Any)
    private static var handlers: [String: Handler] = [:]      // keyed by host
    private static let lock = NSLock()

    static func register(host: String, _ h: @escaping Handler) {
        lock.lock(); handlers[host] = h; lock.unlock()
    }
    static func handler(for host: String) -> Handler? {
        lock.lock(); defer { lock.unlock() }; return handlers[host]
    }
}

final class DemoURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        var query: [String: String] = [:]
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.forEach { query[$0.name] = $0.value ?? "" }
        var body: Any?
        if let data = request.httpBody ?? request.httpBodyStream.map(Self.read) {
            body = try? JSONSerialization.jsonObject(with: data)
        }
        let result: (Int, Any)
        if let h = Demo.handler(for: url.host ?? "") {
            result = h(request.httpMethod ?? "GET", url.path, query, body)
        } else {
            result = (404, ["error": "no demo handler"])
        }
        let status = result.0, payload = result.1
        let data: Data
        var headers = ["Content-Type": "application/json"]
        if let d = payload as? Data { data = d; headers["Content-Type"] = "image/png" }
        else { data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data() }
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        // A short delay so loading states are real but brief, like a fast LAN.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.12) { [self] in
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}

    private static func read(_ s: InputStream) -> Data {
        s.open(); defer { s.close() }
        var d = Data(); var buf = [UInt8](repeating: 0, count: 4096)
        while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; d.append(buf, count: n) }
        return d
    }
}
