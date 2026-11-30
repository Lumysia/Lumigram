import Foundation
import LumigramPGPCore

/// OpenPGP for encrypted messages: Swift face of the Rust core (rust/src). Keys and messages are ASCII-armored
/// strings; every call is synchronous and safe from any thread.
public enum LumigramPGP {
    public struct Failure: Error, Decodable, Equatable {
        public enum Code: String, Decodable {
            case badRequest, tooLarge, malformed, notEncrypted, notForUs, integrityFailure, notText
            case wrongPassphrase, notASecretKey, multipleKeys, noEncryptionKey, noSigningKey, expired, revoked
            case unsupported, `internal`
        }

        public let code: Code
        public let detail: String
    }

    public struct KeyInfo: Codable, Equatable {
        public let fingerprint: String
        public let userIds: [String]
        public let created: UInt32
        public let algorithm: String
        /// The key reduced to what encrypted messages use, ready to share.
        public let publicKey: String
    }

    public struct SecretKey: Decodable {
        /// The armored secret key, without a passphrase (it is kept in the Keychain).
        public let secretKey: String
        public let key: KeyInfo
    }

    public enum Signature: Equatable {
        /// Signed by the certificate with this fingerprint, one of the expected senders.
        case verified(fingerprint: String)
        case unsigned
        /// Signed by a key that isn't an expected sender's; the issuer if the signature names one.
        case unknownSigner(issuer: String?)
        /// Names an expected sender's key but doesn't verify.
        case bad
    }

    public struct Decrypted {
        public let text: String
        public let signature: Signature
    }

    public static func generate(userId: String) throws -> SecretKey {
        return try call(["op": "generate", "userId": userId])
    }

    public static func importSecret(armored: String, passphrase: String) throws -> SecretKey {
        return try call(["op": "importSecret", "armored": armored, "passphrase": passphrase])
    }

    /// The secret key protected with `passphrase`, for the user to keep or move to another app.
    public static func exportSecret(secretKey: String, passphrase: String) throws -> String {
        let result: Armored = try call(["op": "exportSecret", "secretKey": secretKey, "passphrase": passphrase])
        return result.armored
    }

    /// Checks a shared public key: parses, self-signatures verify, not expired or revoked, can encrypt and sign.
    public static func inspectPublic(_ armored: String) throws -> KeyInfo {
        return try call(["op": "inspectPublic", "armored": armored])
    }

    /// Signed with `secretKey`, encrypted to `recipients` and to the sender. One armored message per piece of text,
    /// each within Telegram's 4,096-character limit.
    public static func encrypt(text: String, recipients: [String], secretKey: String) throws -> [String] {
        let result: Messages = try call(["op": "encrypt", "text": text, "recipients": recipients, "secretKey": secretKey])
        return result.messages
    }

    /// Decrypts one armored message; `senders` are the public keys allowed to have signed it.
    public static func decrypt(message: String, secretKey: String, senders: [String]) throws -> Decrypted {
        let result: DecryptResult = try call(["op": "decrypt", "message": message, "secretKey": secretKey, "senders": senders])
        let signature: Signature
        switch result.signature.status {
        case "verified":
            signature = .verified(fingerprint: result.signature.fingerprint ?? "")
        case "unsigned":
            signature = .unsigned
        case "unknownSigner":
            signature = .unknownSigner(issuer: result.signature.issuer)
        default:
            signature = .bad
        }
        return Decrypted(text: result.text, signature: signature)
    }

    /// 60 digits in groups of five, the same on both sides, to compare in person or on a call.
    public static func safetyCode(_ a: String, _ b: String) throws -> String {
        let result: SafetyCodeResult = try call(["op": "safetyCode", "a": a, "b": b])
        return result.code
    }

    private struct Armored: Decodable { let armored: String }
    private struct Messages: Decodable { let messages: [String] }
    private struct SafetyCodeResult: Decodable { let code: String }
    private struct DecryptResult: Decodable {
        struct SignatureResult: Decodable {
            let status: String
            let fingerprint: String?
            let issuer: String?
        }
        let text: String
        let signature: SignatureResult
    }

    private struct Response<T: Decodable>: Decodable {
        let ok: T?
        let error: Failure?
    }

    private static func call<T: Decodable>(_ request: [String: Any]) throws -> T {
        let body = try JSONSerialization.data(withJSONObject: request)
        let buffer = body.withUnsafeBytes { raw -> LumigramPGPBuffer in
            return lumigram_pgp_call(raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
        }
        defer { lumigram_pgp_free(buffer) }
        guard let pointer = buffer.ptr, buffer.len > 0 else {
            throw Failure(code: .internal, detail: "empty response")
        }
        let data = Data(bytesNoCopy: pointer, count: buffer.len, deallocator: .none)
        let response = try JSONDecoder().decode(Response<T>.self, from: data)
        if let ok = response.ok {
            return ok
        }
        throw response.error ?? Failure(code: .internal, detail: "no result")
    }
}
