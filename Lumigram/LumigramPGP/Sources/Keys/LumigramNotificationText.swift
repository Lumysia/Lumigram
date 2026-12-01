import Foundation
import LumigramBase
import LumigramCore

/// A notification's text for an encrypted message, decrypted by the notification service with the account's keys
/// (they live in the app group's Keychain access group) and checked against the author's key from the contacts store,
/// read as it is. Nil when it isn't one, can't be read, isn't signed by the author, or the setting is off: the
/// notification then says "🔒 Encrypted message" (`lumigramNotificationBody`). `pushBody` is the text Telegram's
/// server sent: without message previews (Telegram's own setting) it holds no OpenPGP text, and nothing is shown.
///
/// iOS shows notification text on the lock screen only as Settings > Notifications > Show Previews allows, and keeps
/// it until the notification is cleared, as for every other chat; the text never leaves the device.
///
/// An encrypted file (media, or a long text) says "🔒 Encrypted message" here; the service then fetches a small one
/// (`lumigramNotificationFetchesFile`) and `lumigramNotificationFileText` puts its text, or what it is, in place.
/// `locKey` is the push's: with Telegram's message previews off it is a `…_NOTEXT` key, and nothing is shown.
public func lumigramNotificationText(_ text: String, fileName: String?, locKey: String?, messageId: Int32, pushBody: String?, account: Int64, chat: Int64, author: Int64?, authorName: String?, isGroup: Bool) -> String? {
    // The notification says only "New message" there; nothing is decrypted or fetched for it.
    guard !lumigramHidesPreview(account: account, chat: chat) else {
        return nil
    }
    let prefixed = { (shown: String) -> String in
        if isGroup, let authorName {
            return "\(authorName): \(shown)"
        }
        return shown
    }
    if fileName == LumigramEncryption.mediaFileName {
        if LumigramSettings.shared[.encryptedNotificationText], let locKey, !locKey.contains("NOTEXT"), let author {
            LumigramNotificationFiles.note(LumigramNotificationFiles.Pending(account: account, chat: chat, messageId: messageId, author: author, authorName: authorName, isGroup: isGroup))
        }
        let languageCode = Locale.preferredLanguages.first ?? "en"
        return prefixed("🔒 " + LumigramEncryptionStrings(languageCode: languageCode).encryptedMessage)
    }
    guard LumigramSettings.shared[.encryptedNotificationText], pushBody?.contains("-----BEGIN PGP") == true else {
        return nil
    }
    let isMessage = LumigramArmor.isMessage(text)
    guard isMessage || LumigramArmor.isClearsigned(text), let author else {
        return nil
    }
    let entries = LumigramEncryptionStore.storedEntries(account: account) ?? [:]
    let entry = entries[isGroup ? author : chat] ?? LumigramPeerKey()
    // Strict mode: a key not trusted yet shows nothing.
    if (entries[chat]?.strict ?? false) && !LumigramEncryptionRules.isTrusted(entry) {
        return nil
    }
    // The same rule as in the chat: their key counts whether or not the chat encrypts now.
    let strict = entries[chat]?.strict ?? false
    let senders = LumigramEncryptionRules.signatureKeys(entry).map(\.publicKey)
    let isTrusted = { (signature: LumigramPGP.Signature) -> Bool in
        if case let .verified(fingerprint, _) = signature {
            return LumigramEncryptionRules.signerKey(entry, fingerprint: fingerprint, strict: strict) == .theirs
        }
        return false
    }
    var shown: String?
    if isMessage {
        let keys = (LumigramKeychainBackend(accessGroup: LumigramDefaults.appGroup).keys(account: account) ?? []).sorted { $0.added > $1.added }
        for key in keys {
            guard let decrypted = try? LumigramPGP.decrypt(message: text, secretKey: key.secretKey, senders: senders, chat: LumigramEncryptionRules.chatName(account: account, chat: chat, isGroup: isGroup)) else {
                continue
            }
            shown = isTrusted(decrypted.signature) ? decrypted.text : nil
            break
        }
    } else if let verified = try? LumigramPGP.verifyClearsigned(text, senders: senders), isTrusted(verified.signature) {
        shown = verified.text
    }
    return shown.map(prefixed)
}

/// Encrypted files the notification service may open: noted when the message is read, used once the file arrives.
enum LumigramNotificationFiles {
    struct Pending {
        let account: Int64
        let chat: Int64
        let messageId: Int32
        let author: Int64
        let authorName: String?
        let isGroup: Bool
    }

    private static let lock = NSLock()
    private static var pending: [String: Pending] = [:]

    static func note(_ item: Pending) {
        self.lock.lock()
        self.pending["\(item.account):\(item.chat):\(item.messageId)"] = item
        self.lock.unlock()
    }

    static func take(account: Int64, chat: Int64, messageId: Int32) -> Pending? {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.pending.removeValue(forKey: "\(account):\(chat):\(messageId)")
    }
}

/// Whether the notification service fetches an encrypted file to show what it holds: ours, small enough for a long
/// text (with many recipients' keys around it), and the text setting on.
public func lumigramNotificationFetchesFile(_ fileName: String?, size: Int64?) -> Bool {
    return fileName == LumigramEncryption.mediaFileName && (size ?? Int64.max) <= 512 * 1024 && LumigramSettings.shared[.encryptedNotificationText]
}

/// The text of a long message sent as an encrypted file, or what kind of media it is, once the notification
/// service fetched it: decrypted with the account's keys, shown only when signed by the author's trusted key.
public func lumigramNotificationFileText(_ data: Data, fileName: String?, account: Int64, chat: Int64, messageId: Int32?) -> String? {
    guard fileName == LumigramEncryption.mediaFileName, let messageId, let item = LumigramNotificationFiles.take(account: account, chat: chat, messageId: messageId) else {
        return nil
    }
    let entries = LumigramEncryptionStore.storedEntries(account: account) ?? [:]
    let entry = entries[item.isGroup ? item.author : chat] ?? LumigramPeerKey()
    if (entries[chat]?.strict ?? false) && !LumigramEncryptionRules.isTrusted(entry) {
        return nil
    }
    let strict = entries[chat]?.strict ?? false
    let trusted = LumigramEncryptionRules.signatureKeys(entry)
    let keys = (LumigramKeychainBackend(accessGroup: LumigramDefaults.appGroup).keys(account: account) ?? []).sorted { $0.added > $1.added }.map(\.secretKey)
    guard !keys.isEmpty, !trusted.isEmpty else {
        return nil
    }
    let directory = NSTemporaryDirectory() + "lumigram-\(UUID().uuidString)"
    defer {
        try? FileManager.default.removeItem(atPath: directory)
    }
    guard (try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])) != nil,
          (try? data.write(to: URL(fileURLWithPath: directory + "/in.pgp"), options: [.completeFileProtection])) != nil,
          let result = try? LumigramPGP.decryptFile(input: directory + "/in.pgp", output: directory + "/out", secretKeys: keys, senders: trusted.map(\.publicKey), chat: LumigramEncryptionRules.chatName(account: account, chat: chat, isGroup: item.isGroup)),
          case let .verified(fingerprint, _) = result.signature, LumigramEncryptionRules.signerKey(entry, fingerprint: fingerprint, strict: strict) == .theirs else {
        return nil
    }
    let details = result.notations.first { $0.name == "media@lumigram.lumysia.net" }.flatMap { try? JSONSerialization.jsonObject(with: Data($0.value.utf8)) as? [String: Any] }
    let kind = details?["kind"] as? String ?? "file"
    let strings = LumigramEncryptionStrings(languageCode: Locale.preferredLanguages.first ?? "en")
    let shown: String
    if kind == "text" {
        guard result.size <= 64 * 1024, let text = try? String(contentsOfFile: directory + "/out", encoding: .utf8) else {
            return nil
        }
        shown = text
    } else {
        shown = "🔒 " + strings.encryptedMedia(kind)
    }
    if item.isGroup, let authorName = item.authorName {
        return "\(authorName): \(shown)"
    }
    return shown
}
