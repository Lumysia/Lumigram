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
        /// Has a post-quantum (RFC 9980 ML-KEM-768+X25519) encryption subkey. Absent in records from before.
        public let pq: Bool?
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

        /// The expected sender's key that made a valid signature, wherever it was written.
        public var fingerprint: String? {
            switch self {
            case let .verified(fingerprint, _), let .readdressed(fingerprint):
                return fingerprint
            case .unsigned, .unknownSigner, .bad:
                return nil
            }
        }
    }

    public struct Decrypted {
        public let text: String
        public let signature: Signature
        /// Encrypted only to post-quantum keys.
        public let quantumSafe: Bool
        /// Whom the sender encrypted it to (fingerprints the verified signature names), empty if unverified.
        public let recipients: [String]
        /// Carried in the signature that verified, or else in the first one.
        public let notations: [Notation]
    }

    public struct Upgraded: Decodable {
        public let secretKey: String
        public let key: KeyInfo
        /// The post-quantum subkey was added now (else the key already had one, or can't get one).
        public let added: Bool
    }

    /// `secretKey` with a post-quantum encryption subkey, derived from the key itself so every device holding it
    /// derives the same one; the fingerprint stays.
    public static func withPqSubkey(secretKey: String) throws -> Upgraded {
        return try call(["op": "withPqSubkey", "secretKey": secretKey])
    }

    public struct Encrypted: Decodable {
        public let message: String
        public let quantumSafe: Bool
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

    /// Signed with `secretKey`, encrypted to `recipients` and to the sender, as one armored message within
    /// Telegram's 4,096-character limit; `tooLarge` if it doesn't fit (it goes as a file then).
    /// `chat`: the chat it is written for (`LumigramEncryptionRules.chatName`), named in the signature, like
    /// `notations`.
    public static func encrypt(text: String, recipients: [String], secretKey: String, chat: String? = nil, notations: [Notation] = []) throws -> Encrypted {
        var request: [String: Any] = ["op": "encrypt", "text": text, "recipients": recipients, "secretKey": secretKey, "notations": notations.map(\.json)]
        request["chat"] = chat
        return try call(request)
    }

    /// Decrypts one armored message; `senders` are the public keys allowed to have signed it.
    /// `chat`: the chat it is shown in; a signature naming another chat makes it `readdressed`.
    public static func decrypt(message: String, secretKey: String, senders: [String], chat: String? = nil) throws -> Decrypted {
        var request: [String: Any] = ["op": "decrypt", "message": message, "secretKey": secretKey, "senders": senders]
        request["chat"] = chat
        let result: DecryptResult = try call(request)
        return Decrypted(text: result.text, signature: result.signature.signature, quantumSafe: result.quantumSafe ?? false, recipients: result.recipients ?? [], notations: result.notations ?? [])
    }

    /// A name and value carried in a file's signature (OpenPGP notation), inside the encryption.
    public struct Notation: Codable, Equatable {
        public let name: String
        public let value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }

        var json: [String: String] {
            return ["name": self.name, "value": self.value]
        }
    }

    public struct DecryptedFile {
        /// The name in the literal packet; empty for files made by rPGP, which name the file in a notation instead.
        public let fileName: String
        public let size: Int64
        public let signature: Signature
        public let notations: [Notation]
        public let quantumSafe: Bool
        public let recipients: [String]
    }

    /// Encrypts the file at `input` into `output` (an OpenPGP file GnuPG opens), signed and carrying `notations`.
    /// Streams, so any size works in little memory.
    public static func encryptFile(input: String, output: String, recipients: [String], secretKey: String, notations: [Notation]) throws {
        let _: Empty = try call(["op": "encryptFile", "input": input, "output": output, "recipients": recipients, "secretKey": secretKey, "notations": notations.map(\.json)])
    }

    /// Decrypts an OpenPGP file (binary or armored) with any of `secretKeys`. `output` exists afterwards only if the
    /// whole file decrypted and its integrity check passed.
    /// `maxOutput`: a smaller cap on the decrypted size than the general one, for files decrypted without a tap.
    public static func decryptFile(input: String, output: String, secretKeys: [String], senders: [String], chat: String? = nil, maxOutput: UInt64? = nil) throws -> DecryptedFile {
        var request: [String: Any] = ["op": "decryptFile", "input": input, "output": output, "secretKeys": secretKeys, "senders": senders]
        request["chat"] = chat
        request["maxOutput"] = maxOutput
        let result: DecryptFileResult = try call(request)
        return DecryptedFile(fileName: result.fileName, size: result.size, signature: result.signature.signature, notations: result.notations, quantumSafe: result.quantumSafe, recipients: result.recipients)
    }

    /// `text` signed in the clear with `secretKey`, readable by anyone.
    public static func clearsign(_ text: String, secretKey: String) throws -> String {
        let result: Armored = try call(["op": "clearsign", "text": text, "secretKey": secretKey])
        return result.armored
    }

    /// Checks a cleartext-signed message against `senders`; the text is the signed text with plain line breaks.
    public static func verifyClearsigned(_ text: String, senders: [String]) throws -> Decrypted {
        let result: DecryptResult = try call(["op": "verifyClearsigned", "text": text, "senders": senders])
        return Decrypted(text: result.text, signature: result.signature.signature, quantumSafe: false, recipients: [], notations: [])
    }

    /// The public key to share for `secretKey`, certified by `certifiers` (the account's earlier secret keys), so
    /// partners who trusted one of those take it without a warning.
    public static func shareKey(secretKey: String, certifiers: [String]) throws -> String {
        let result: SharedKey = try call(["op": "shareKey", "secretKey": secretKey, "certifiers": certifiers])
        return result.publicKey
    }

    /// Fingerprints of `certifiers` (public keys) that certified the key `armored`.
    public static func certifiedBy(_ armored: String, certifiers: [String]) throws -> [String] {
        let result: Fingerprints = try call(["op": "certifiedBy", "armored": armored, "certifiers": certifiers])
        return result.fingerprints
    }

    /// Two copies of the same key as one, so a copy missing a part (the post-quantum subkey, a revocation) can't
    /// take it away.
    private struct PublicKeyResult: Decodable { let publicKey: String }

    public static func mergePublic(stored: String, incoming: String) throws -> String {
        let result: PublicKeyResult = try call(["op": "mergePublic", "stored": stored, "incoming": incoming])
        return result.publicKey
    }

    /// The on-device search index of decrypted messages: a file of records sealed with `key` (64 hex digits).
    public enum Index {
        public struct Record: Encodable {
            public let account: Int64
            public let chat: Int64
            public let id: Int32
            public let timestamp: Int32
            public let text: String

            public init(account: Int64, chat: Int64, id: Int32, timestamp: Int32, text: String) {
                self.account = account
                self.chat = chat
                self.id = id
                self.timestamp = timestamp
                self.text = text
            }
        }

        public struct Hit: Decodable, Equatable {
            public let chat: Int64
            public let id: Int32
            public let timestamp: Int32
            public let snippet: String
        }

        public static func add(path: String, key: String, records: [Record]) throws {
            let encoded = records.map { ["account": $0.account, "chat": $0.chat, "id": $0.id, "timestamp": $0.timestamp, "text": $0.text] as [String: Any] }
            let _: Empty = try call(["op": "indexAdd", "path": path, "key": key, "records": encoded])
        }

        public static func search(path: String, key: String, query: String, account: Int64, chat: Int64?, limit: Int) throws -> [Hit] {
            let result: Hits = try call(["op": "indexSearch", "path": path, "key": key, "query": query, "account": account, "chat": chat.map { $0 as Any } ?? NSNull(), "limit": limit])
            return result.hits
        }

        /// Removes the account's records: all, or those of `chats`, or the messages `(chat, id)`.
        public static func remove(path: String, key: String, account: Int64, chats: [Int64]? = nil, messages: [(Int64, Int32)]? = nil) throws {
            let _: Empty = try call(["op": "indexRemove", "path": path, "key": key, "account": account, "chats": chats.map { $0 as Any } ?? NSNull(), "messages": messages.map { $0.map { [$0.0, $0.1] as [Any] } as Any } ?? NSNull()])
        }

        /// The messages `(chat, id)` the index holds for `account`.
        public static func messages(path: String, key: String, account: Int64) throws -> [(Int64, Int32)] {
            let result: Messages = try call(["op": "indexMessages", "path": path, "key": key, "account": account])
            return result.messages.compactMap { pair in pair.count == 2 ? (pair[0], Int32(clamping: pair[1])) : nil }
        }

        private struct Hits: Decodable { let hits: [Hit] }
        private struct Messages: Decodable { let messages: [[Int64]] }
    }

    /// Emoji verification (short authentication strings); see `rust/src/sas.rs` for the exchange.
    public enum Sas {
        public struct Transaction {
            public let id: String
            public let initiatorFingerprint: String
            public let initiatorKey: String
            public let responderFingerprint: String
            public let responderKey: String

            public init(id: String, initiatorFingerprint: String, initiatorKey: String, responderFingerprint: String, responderKey: String) {
                self.id = id
                self.initiatorFingerprint = initiatorFingerprint
                self.initiatorKey = initiatorKey
                self.responderFingerprint = responderFingerprint
                self.responderKey = responderKey
            }

            var json: [String: Any] {
                return ["id": self.id, "initiatorFingerprint": self.initiatorFingerprint, "initiatorKey": self.initiatorKey, "responderFingerprint": self.responderFingerprint, "responderKey": self.responderKey]
            }
        }

        public struct KeyPair: Decodable {
            public let secret: String
            public let publicKey: String
        }

        public static func keyPair() throws -> KeyPair {
            return try call(["op": "sasKeypair"])
        }

        public static func commitment(publicKey: String, start: String) throws -> String {
            let result: Commitment = try call(["op": "sasCommitment", "publicKey": publicKey, "start": start])
            return result.commitment
        }

        public static func checkCommitment(publicKey: String, start: String, commitment: String) throws -> Bool {
            let result: Matches = try call(["op": "sasCheckCommitment", "publicKey": publicKey, "start": start, "commitment": commitment])
            return result.matches
        }

        /// Seven indices into the 64-emoji table.
        public static func emoji(secret: String, theirKey: String, transaction: Transaction) throws -> [Int] {
            let result: Emoji = try call(["op": "sasEmoji", "secret": secret, "theirKey": theirKey, "transaction": transaction.json])
            return result.emoji
        }

        /// A one-time secret for the in-person QR code.
        public static func noteSecret() throws -> String {
            let result: Secret = try call(["op": "verifyNoteSecret"])
            return result.secret
        }

        /// The verified note's MAC under the secret scanned from the other phone.
        public static func noteMac(secret: String, scanner: String, shown: String) throws -> String {
            let result: Mac = try call(["op": "verifyNoteMac", "secret": secret, "scanner": scanner, "shown": shown])
            return result.mac
        }

        public static func checkNoteMac(secret: String, scanner: String, shown: String, mac: String) throws -> Bool {
            let result: Matches = try call(["op": "verifyNoteCheck", "secret": secret, "scanner": scanner, "shown": shown, "mac": mac])
            return result.matches
        }

        public static func mac(secret: String, theirKey: String, transaction: Transaction, sender: String, receiver: String) throws -> String {
            let result: Mac = try call(["op": "sasMac", "secret": secret, "theirKey": theirKey, "transaction": transaction.json, "sender": sender, "receiver": receiver])
            return result.mac
        }

        public static func verifyMac(secret: String, theirKey: String, transaction: Transaction, sender: String, receiver: String, mac: String) throws -> Bool {
            let result: Matches = try call(["op": "sasVerifyMac", "secret": secret, "theirKey": theirKey, "transaction": transaction.json, "sender": sender, "receiver": receiver, "mac": mac])
            return result.matches
        }

        private struct Commitment: Decodable { let commitment: String }
        private struct Matches: Decodable { let matches: Bool }
        private struct Emoji: Decodable { let emoji: [Int] }
        private struct Mac: Decodable { let mac: String }
        private struct Secret: Decodable { let secret: String }
    }

    /// 60 digits in groups of five, the same on both sides, to compare in person or on a call.
    public static func safetyCode(_ a: String, _ b: String) throws -> String {
        let result: SafetyCodeResult = try call(["op": "safetyCode", "a": a, "b": b])
        return result.code
    }

    private struct Empty: Decodable {}
    private struct SharedKey: Decodable { let publicKey: String }
    private struct Fingerprints: Decodable { let fingerprints: [String] }
    private struct Armored: Decodable { let armored: String }
    private struct SafetyCodeResult: Decodable { let code: String }
    private struct SignatureResult: Decodable {
        let status: String
        let fingerprint: String?
        let addressed: Bool?
        let issuer: String?

        var signature: Signature {
            switch self.status {
            case "verified":
                return .verified(fingerprint: self.fingerprint ?? "", addressed: self.addressed ?? false)
            case "readdressed":
                return .readdressed(fingerprint: self.fingerprint ?? "")
            case "unsigned":
                return .unsigned
            case "unknownSigner":
                return .unknownSigner(issuer: self.issuer)
            default:
                return .bad
            }
        }
    }

    private struct DecryptResult: Decodable {
        let text: String
        let signature: SignatureResult
        let quantumSafe: Bool?
        let recipients: [String]?
        let notations: [Notation]?
    }

    private struct DecryptFileResult: Decodable {
        let fileName: String
        let size: Int64
        let signature: SignatureResult
        let notations: [Notation]
        let quantumSafe: Bool
        let recipients: [String]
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
