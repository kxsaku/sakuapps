import CryptoKit
import Foundation
import UIKit

// SakuTexts auth (API-APP.md "Auth"):
// - Pairing once: a Secure Enclave P-256 key (Face ID per signature, .biometryCurrentSet + .privateKeyUsage, see
//   Core/DeviceKey.swift) is made on this phone; its public half goes to POST /app/pair as DER SubjectPublicKeyInfo
//   with the 8-digit code from `saku-texts pair`. The reply's device_id + session_token live in the Keychain.
// - Reads and pause: Authorization: Bearer <session_token>.
// - Owner actions (SIGNED): bearer + X-Saku-Device, X-Saku-Ts, X-Saku-Sig = base64(DER ECDSA-SHA256) over
//   METHOD \n PATH \n TS \n hex(sha256(body)). The signature itself is the Face ID check.
// Every request goes through TextsClient.call, the one place that builds headers and signs.

enum TextsAuth {
    static let keyName = "texts.device"
    private static let deviceIDKey = "texts.device_id"
    private static let tokenKey = "texts.session_token"

    static var deviceID: String? { Demo.isOn ? "demo-device" : Keychain.get(deviceIDKey) }
    static var token: String? { Demo.isOn ? "demo-token" : Keychain.get(tokenKey) }

    /// Paired = credentials saved AND the Face ID key still exists (deleting it, or a new phone, means pair again).
    static var isPaired: Bool {
        if Demo.isOn { return Demo.screen != "texts.pair" }
        return token != nil && deviceID != nil && DeviceKey.existing(keyName) != nil
    }

    static func save(deviceID: String, token: String) {
        Keychain.set(deviceID, for: deviceIDKey)
        Keychain.set(token, for: tokenKey)
    }

    static func forget() {
        Keychain.set(nil, for: deviceIDKey)
        Keychain.set(nil, for: tokenKey)
        DeviceKey.delete(keyName)
    }

    // MARK: key encoding

    /// DER prefix of a P-256 SubjectPublicKeyInfo: SEQUENCE { SEQUENCE { id-ecPublicKey, prime256v1 }, BIT STRING }.
    /// Followed by the 65-byte uncompressed point (04 || X || Y) it is the full 91-byte SPKI.
    static let spkiHeader: [UInt8] = [
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ]

    /// SecKeyCopyExternalRepresentation's X9.63 public key (65 bytes) -> DER SPKI (91 bytes).
    static func spki(fromX963 raw: Data) throws -> Data {
        guard raw.count == 65, raw.first == 0x04 else {
            throw TextsError.local("The Face ID key has an unexpected format (\(raw.count) bytes).")
        }
        return Data(spkiHeader) + raw
    }

    // MARK: signing

    static func sha256Hex(_ d: Data) -> String {
        SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// The exact bytes the server verifies: METHOD\nPATH\nTS\nhex(sha256(body)). PATH includes the query string.
    static func canonical(method: String, path: String, ts: String, body: Data) -> Data {
        Data([method.uppercased(), path, ts, sha256Hex(body)].joined(separator: "\n").utf8)
    }

    /// Face ID, then the DER ECDSA signature from the Secure Enclave key.
    static func sign(_ message: Data, reason: String) async throws -> Data {
        if Demo.isOn { return Data("demo-signature".utf8) }
        do {
            return try await DeviceKey.sign(keyName, message: message, reason: reason)
        } catch DeviceKey.Failure.cancelled {
            throw TextsError.faceIDCancelled
        } catch DeviceKey.Failure.unavailable {
            throw TextsError.repair("This iPhone's Face ID key is missing. Pair again.")
        } catch {
            throw TextsError.faceID(error.localizedDescription)
        }
    }

    /// Pairing: make the key (replacing any old one), send its public half with the code.
    static func pair(code: String, client: TextsClient) async throws {
        let spkiB64: String
        if Demo.isOn {
            spkiB64 = Data(spkiHeader + [UInt8](repeating: 4, count: 65)).base64EncodedString()
        } else {
            let raw = try DeviceKey.create(keyName)
            spkiB64 = try spki(fromX963: raw).base64EncodedString()
        }
        do {
            let data = try await client.call("POST", "/app/pair", json: [
                "code": code, "device_pubkey": spkiB64, "device_name": UIDevice.current.name,
            ], auth: false)
            let r = try client.decode(TextsPairReply.self, data)
            if !Demo.isOn { save(deviceID: r.deviceID, token: r.sessionToken) }
        } catch {
            if !Demo.isOn { DeviceKey.delete(keyName) }          // the server never saw this key: no orphan
            throw error
        }
    }
}

// MARK: - Errors

enum TextsError: LocalizedError, Equatable {
    /// 401: the session token was refused (or the device revoked). Pair again.
    case repair(String?)
    /// 403 {error:"faceid_required"}: this action needs a signed request.
    case faceIDRequired
    case faceIDCancelled
    case faceID(String)
    /// Any other error reply; `detail` is plain text from the server, `warnings` are guard codes (409 blocked).
    case server(status: Int, code: String, detail: String?, warnings: [String] = [])
    case offline(String)
    case decoding(String)
    case local(String)

    var errorDescription: String? {
        switch self {
        case .repair(let m): return m ?? "This iPhone needs to be paired with Saku Texts again."
        case .faceIDRequired: return "This needs Face ID."
        case .faceIDCancelled: return "Face ID was cancelled. Nothing was sent."
        case .faceID(let m): return m
        case .server(let status, let code, let detail, let warnings):
            return TextsError.describe(status: status, code: code, detail: detail, warnings: warnings)
        case .offline(let m): return m
        case .decoding(let m): return "Unexpected reply from Saku Texts (\(m))."
        case .local(let m): return m
        }
    }

    /// The toast for an error reply. Never blank: known codes read as sentences, a send failure says whether to
    /// resend, guard blocks list their reasons, and anything else shows the server's detail or the code in words.
    static func describe(status: Int, code: String, detail: String?, warnings: [String]) -> String {
        let d = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch code {
        case "send_failed":
            return sendFailed(d)
        case "blocked":
            let why = warnings.map(TextsWords.reason).joined(separator: ". ")
            return why.isEmpty ? "Not sent: the guard blocked it." : "Not sent: \(why)."
        default:
            break
        }
        if let w = words(code) { return w }
        if !d.isEmpty { return d }
        if !code.isEmpty { return "Saku Texts couldn't do that (\(TextsWords.pretty(code).lowercased()))." }
        switch status {
        case 404: return "Not found. It may have been handled somewhere else."
        case 500...: return "Saku Texts hit an error (\(status)). Try again in a moment."
        default: return "Saku Texts answered \(status)."
        }
    }

    /// 409 send_failed detail -> what happened and whether to resend (API-APP.md "Send-failure detail values").
    static func sendFailed(_ detail: String?) -> String {
        let d = detail?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if d.hasPrefix("retry_scheduled") {
            return "The carrier didn't take it this time. Saku Texts tries once more in about a minute, so don't resend."
        }
        if d.hasPrefix("unknown_outcome") {
            return "It may already have gone out. Saku Texts is checking with the carrier and tells you if it didn't, so don't resend."
        }
        if d == "channel_not_configured" {
            return "Not sent: that channel isn't set up on the server. It shows as Failed in the conversation."
        }
        let shown = (d.isEmpty || d == "error") ? "" : " (\(d))"
        return "The send failed\(shown). It shows as Failed in the conversation."
    }

    /// The server's error code, when this is an error reply.
    var serverCode: String? { if case .server(_, let code, _, _) = self { return code } else { return nil } }

    /// Known error codes as sentences; unknown codes fall back to the detail or the status line.
    static func words(_ code: String) -> String? {
        switch code {
        case "bad_code", "invalid_code", "code_invalid": return "That pairing code isn't right. Check it, or run saku-texts pair again."
        case "code_expired", "expired_code": return "That pairing code expired. Run saku-texts pair again for a new one."
        case "stale", "stale_ts", "clock_skew", "ts_out_of_window": return "This iPhone's clock is off by more than two minutes. Fix the time and try again."
        case "replay": return "That request was already used. Try again."
        case "bad_signature", "signature_invalid":
            return "The Face ID signature was refused. Check the iPhone's clock is set automatically; if this keeps happening, pair again."
        case "unauthorized": return "This iPhone needs to be paired with Saku Texts again."
        case "blocked": return "Not sent: the guard blocked it."
        case "not_pending": return "Already handled: it was approved, rejected or expired elsewhere. Nothing new was sent."
        case "faceid_required": return "This needs Face ID in the Texts app."
        case "bad_body": return "Not sent: the text is empty or longer than 1,600 characters."
        case "bad_request": return "The request was incomplete. Refresh and try again."
        case "no_thread": return "That conversation doesn't exist any more."
        case "no_contact": return "That contact doesn't exist any more."
        case "bad_mode": return "Unknown mode."
        case "floor_above_start": return "The lowest price is above the start price. Fix the brief first."
        case "task_changed": return "The brief changed since you opened it. Nothing was started: check the new brief and confirm again."
        case "no_task": return "That task doesn't exist any more."
        case "bad_number": return "That phone number isn't valid."
        case "not_found": return "Not found. It may have been handled somewhere else."
        case "draft_expired", "expired": return "This expired before it was approved. Nothing was sent."
        case "thread_changed": return "The client wrote again since this was drafted. Nothing was sent: read the new texts first."
        case "recipient_not_approved": return "Not sent: this number isn't approved for texting yet. Approve it first; the text waits as a draft."
        case "wrong_channel": return "Not sent: the business number can't text a personal contact. Use the Mac channel."
        case "needs_review": return "Not sent: the guard wants you to look at it first. Check the warnings and send again."
        case "opted_out", "suppressed": return "Not sent: this number has opted out (STOP)."
        case "no_consent": return "Not sent: there is no texting consent from this contact."
        case "campaign_not_approved": return "Not sent: the business number's carrier registration isn't approved yet."
        case "channel_not_configured": return "Not sent: that channel isn't set up on the server."
        case "billing_not_configured": return "Stripe isn't set up on the server, so no invoice was sent."
        case "bad_via", "forbidden": return "Saku Texts refused this from the app."
        case "internal_error", "error": return "Saku Texts hit an error. Try again in a moment."
        case "paused": return "Texting is paused."
        case "rate_limited": return "Too many requests. Wait a moment."
        default: return nil
        }
    }

    var isCancel: Bool { self == .faceIDCancelled }

    /// Toast colour: "check again / don't resend" answers are warnings, the rest are failures.
    var tone: Tone {
        guard case .server(_, let code, let detail, _) = self else { return .bad }
        switch code {
        case "task_changed", "thread_changed", "not_pending", "expired", "needs_review": return .warn
        case "send_failed":
            let d = detail ?? ""
            return d.hasPrefix("retry_scheduled") || d.hasPrefix("unknown_outcome") ? .warn : .bad
        default: return .bad
        }
    }
}

// MARK: - HTTP

/// The one HTTP path for SakuTexts. Uses the APIClient's URLSession (so demo mode answers from fixtures) but builds
/// every request itself: signed requests must hash exactly the bytes that are sent.
final class TextsClient {
    let api: APIClient
    let origin: String

    init(origin: String) {
        self.origin = origin
        api = APIClient(base: URL(string: origin + "/")!)
    }

    /// `path` starts with "/" and is exactly what is signed (query included).
    /// - auth: send the bearer token (everything but pairing).
    /// - signed: owner action; Face ID with `reason`, then the X-Saku-* headers.
    /// A 403 faceid_required on an unsigned call is retried once signed (the server decides what needs Face ID).
    func call(_ method: String, _ path: String, json: [String: Any]? = nil, auth: Bool = true,
              signed: Bool = false, reason: String = "Confirm in Saku Texts", timeout: TimeInterval = 20) async throws -> Data {
        do {
            return try await perform(method, path, json: json, auth: auth, signed: signed, reason: reason, timeout: timeout)
        } catch TextsError.faceIDRequired where auth && !signed {
            return try await call(method, path, json: json, auth: auth, signed: true, reason: reason, timeout: timeout)
        } catch TextsError.faceIDRequired where signed {
            // A signed request refused as unsigned: the signature didn't verify (clock skew, replay, or a key the
            // server doesn't know).
            throw TextsError.server(status: 403, code: "bad_signature", detail: nil)
        }
    }

    private func perform(_ method: String, _ path: String, json: [String: Any]?, auth: Bool, signed: Bool,
                         reason: String, timeout: TimeInterval) async throws -> Data {
        guard let url = URL(string: origin + path) else { throw TextsError.local("Bad address: \(path)") }
        let body: Data
        if let json {
            do { body = try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) }
            catch { throw TextsError.local("Could not encode the request.") }
        } else {
            body = Data()
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("SakuApps/1 (iPhone)", forHTTPHeaderField: "User-Agent")
        if json != nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        if auth {
            guard let token = TextsAuth.token else { throw TextsError.repair(nil) }
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if signed {
            guard let device = TextsAuth.deviceID else { throw TextsError.repair(nil) }
            // The timestamp is part of the signed message, so it is taken before Face ID (the server allows 120 s).
            let ts = String(Int(Date().timeIntervalSince1970))
            let msg = TextsAuth.canonical(method: method, path: path, ts: ts, body: body)
            let sig = try await TextsAuth.sign(msg, reason: reason)
            req.setValue(device, forHTTPHeaderField: "X-Saku-Device")
            req.setValue(ts, forHTTPHeaderField: "X-Saku-Ts")
            req.setValue(sig.base64EncodedString(), forHTTPHeaderField: "X-Saku-Sig")
        }

        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await api.session.data(for: req)
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        } catch let e as URLError {
            throw TextsError.offline(APIClient.describe(e))
        }
        guard let http = resp as? HTTPURLResponse else { throw TextsError.offline("No reply") }
        if (200..<300).contains(http.statusCode) { return data }

        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = (obj?["error"] as? String) ?? ""
        let detail = obj?["detail"] as? String               // FastAPI may also put a list here: ignored
        let warnings = (obj?["warnings"] as? [Any])?.compactMap { $0 as? String } ?? []
        if http.statusCode == 401 { throw TextsError.repair(detail) }
        if http.statusCode == 403, code == "faceid_required" { throw TextsError.faceIDRequired }
        throw TextsError.server(status: http.statusCode, code: code, detail: detail, warnings: warnings)
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(T.self, from: data) }
        catch { throw TextsError.decoding(String(describing: error).prefix(140).description) }
    }

    func get<T: Decodable>(_ path: String, as type: T.Type) async throws -> T {
        try decode(T.self, try await call("GET", path))
    }
}
