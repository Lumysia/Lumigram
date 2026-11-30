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
public func lumigramNotificationText(_ text: String, pushBody: String?, account: Int64, chat: Int64, author: Int64?, authorName: String?, isGroup: Bool) -> String? {
    guard LumigramSettings.shared[.encryptedNotificationText], pushBody?.contains("-----BEGIN PGP") == true else {
        return nil
    }
    let isMessage = LumigramArmor.isMessage(text)
    guard isMessage || LumigramArmor.isClearsigned(text), let author else {
        return nil
    }
    let entries = LumigramEncryptionStore.storedEntries(account: account) ?? [:]
    let entry = entries[isGroup ? author : chat] ?? LumigramPeerKey()
    let trusted = [entry.key].compactMap { $0 } + entry.retiredKeys
    let senders = trusted.map(\.publicKey)
    let isTrusted = { (signature: LumigramPGP.Signature) -> Bool in
        if case let .verified(fingerprint, _) = signature {
            return trusted.contains { $0.fingerprint == fingerprint }
        }
        return false
    }
    var shown: String?
    if isMessage {
        let keys = (LumigramKeychainBackend(accessGroup: LumigramDefaults.appGroup).keys(account: account) ?? []).sorted { $0.added > $1.added }
        for key in keys {
            guard let decrypted = try? LumigramPGP.decrypt(message: text, secretKey: key.secretKey, senders: senders) else {
                continue
            }
            shown = isTrusted(decrypted.signature) ? decrypted.text : nil
            break
        }
    } else if let verified = try? LumigramPGP.verifyClearsigned(text, senders: senders), isTrusted(verified.signature) {
        shown = verified.text
    }
    guard let shown else {
        return nil
    }
    if isGroup, let authorName {
        return "\(authorName): \(shown)"
    }
    return shown
}
