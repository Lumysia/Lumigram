import Foundation
import LumigramPGPCore

/// OpenPGP for encrypted messages: Swift face of the Rust core (rust/src). Keys and messages are ASCII-armored
/// strings; every call is synchronous and safe from any thread.
public enum LumigramPGP {
    public struct Failure: Error, Decodable, Equatable {
        public enum Code: String, Decodable {
            case badRequest, tooLarge, malformed, notEncrypted, notForUs, integrityFailure, notText
            case wrongPassphrase, notASecretKey, multipleKeys, noEncryptionKey, noSigningKey, expired, revoked
            case weakHash, weakPassphrase, unsupported, `internal`
        }

        public let code: Code
        public let detail: String
    }

    public struct KeyInfo: Codable, Equatable {
        public let fingerprint: String
        /// Every valid user ID, the primary one first.
        public let userIds: [String]
        /// The one user ID `publicKey` carries, what chat partners see.
        public let sharedUserId: String?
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

    /// The stored own key as it is now, even after it expired (it still decrypts); `problem` says why it can't
    /// sign or be encrypted to.
    public struct OwnKeyStatus: Decodable {
        public let key: KeyInfo
        public let problem: Failure.Code?
    }

    public enum Signature: Equatable {
        /// Signed by the certificate with this fingerprint, one of the expected senders. `addressed`: the signature
        /// names us among its recipients (messages from apps that don't name recipients can't say).
        case verified(fingerprint: String, addressed: Bool)
        /// A valid signature by an expected sender, made for someone else and re-encrypted to us.
        case readdressed(fingerprint: String)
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

    public static func ownKeyStatus(secretKey: String) throws -> OwnKeyStatus {
        return try call(["op": "ownKeyStatus", "secretKey": secretKey])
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
            signature = .verified(fingerprint: result.signature.fingerprint ?? "", addressed: result.signature.addressed ?? false)
        case "readdressed":
            signature = .readdressed(fingerprint: result.signature.fingerprint ?? "")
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
            let addressed: Bool?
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
        var body = try JSONSerialization.data(withJSONObject: request)
        let buffer = body.withUnsafeBytes { raw -> LumigramPGPBuffer in
            return lumigram_pgp_call(raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
        }
        // The request may hold a secret key or a passphrase.
        body.resetBytes(in: 0 ..< body.count)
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
