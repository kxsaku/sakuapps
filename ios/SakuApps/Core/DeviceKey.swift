import Foundation
import LocalAuthentication
import Security

/// A P-256 key inside the iPhone's Secure Enclave that can only be used after Face ID
/// (biometryCurrentSet: re-enrolling Face ID invalidates it). The private key never leaves the chip.
/// Used by SakuLaunch to prove "the owner, on this phone, just now" for every dispatch.
enum DeviceKey {
    enum Failure: LocalizedError {
        case unavailable(String), cancelled, failed(String)
        var errorDescription: String? {
            switch self {
            case .unavailable(let m): return m
            case .cancelled: return "Face ID was cancelled."
            case .failed(let m): return m
            }
        }
    }

    private static func tag(_ name: String) -> Data { "com.saku.sakuapps.\(name)".data(using: .utf8)! }

    static func existing(_ name: String) -> SecKey? {
        let q: [String: Any] = [kSecClass as String: kSecClassKey,
                                kSecAttrApplicationTag as String: tag(name),
                                kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                kSecReturnRef as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let out else { return nil }
        return (out as! SecKey)
    }

    static func delete(_ name: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag(name)]
        SecItemDelete(q as CFDictionary)
    }

    /// Creates the key (replacing any old one) and returns its public half, X9.63 uncompressed (65 bytes).
    static func create(_ name: String) throws -> Data {
        delete(name)
        var err: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, [.privateKeyUsage, .biometryCurrentSet], &err) else {
            throw Failure.unavailable("Could not set up the Face ID key.")
        }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: [kSecAttrIsPermanent as String: true,
                                            kSecAttrApplicationTag as String: tag(name),
                                            kSecAttrAccessControl as String: access],
        ]
        guard let key = SecKeyCreateRandomKey(attrs as CFDictionary, &err) else {
            let msg = (err?.takeRetainedValue()).map { CFErrorCopyDescription($0) as String } ?? "unknown error"
            throw Failure.unavailable("This iPhone could not create a Face ID key (\(msg)). Face ID must be set up.")
        }
        return try publicKey(of: key)
    }

    static func publicKey(of key: SecKey) throws -> Data {
        guard let pub = SecKeyCopyPublicKey(key),
              let data = SecKeyCopyExternalRepresentation(pub, nil) as Data? else {
            throw Failure.failed("Could not read the public key.")
        }
        return data
    }

    /// Signs with Face ID. Runs off the main thread (SecKeyCreateSignature blocks while Face ID is up).
    static func sign(_ name: String, message: Data, reason: String) async throws -> Data {
        guard let key = existing(name) else { throw Failure.unavailable("This iPhone is not linked yet.") }
        let ctx = LAContext()
        ctx.localizedReason = reason
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                // Reference the key through the context so the prompt shows our reason.
                let q: [String: Any] = [kSecClass as String: kSecClassKey,
                                        kSecAttrApplicationTag as String: tag(name),
                                        kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                        kSecReturnRef as String: true,
                                        kSecUseAuthenticationContext as String: ctx]
                var out: CFTypeRef?
                let k: SecKey = SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess && out != nil
                    ? (out as! SecKey) : key
                var err: Unmanaged<CFError>?
                if let sig = SecKeyCreateSignature(k, .ecdsaSignatureMessageX962SHA256, message as CFData, &err) {
                    cont.resume(returning: sig as Data)
                } else {
                    let e = err?.takeRetainedValue()
                    let code = e.map { CFErrorGetCode($0) } ?? 0
                    if code == LAError.userCancel.rawValue || code == -128 || code == LAError.appCancel.rawValue {
                        cont.resume(throwing: Failure.cancelled)
                    } else {
                        cont.resume(throwing: Failure.failed("Face ID check failed (\(code))."))
                    }
                }
            }
        }
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}
