import Foundation
import LumigramBase

public extension LumigramSettings.Keys {
    static let secondsInTimestamps = LumigramSettings.Key<Bool>("secondsInTimestamps", default: false)
    static let sendWithReturn = LumigramSettings.Key<Bool>("sendWithReturn", default: false)
    static let deletionEffect = LumigramSettings.Key<Bool>("deletionEffect", default: true)
    static let aiButton = LumigramSettings.Key<Bool>("aiButton", default: true)
    static let hideReactions = LumigramSettings.Key<Bool>("hideReactions", default: false)
    static let nextChannelSwipe = LumigramSettings.Key<Bool>("nextChannelSwipe", default: true)
    static let hideChannelBar = LumigramSettings.Key<Bool>("hideChannelBar", default: false)
    static let roundVideoRearCamera = LumigramSettings.Key<Bool>("roundVideoRearCamera", default: false)
    static let forwardWithoutNames = LumigramSettings.Key<Bool>("forwardWithoutNames", default: false)
    static let forwardDates = LumigramSettings.Key<Bool>("forwardDates", default: false)
    static let jumpToFirstMessage = LumigramSettings.Key<Bool>("jumpToFirstMessage", default: false)
    static let hideStories = LumigramSettings.Key<Bool>("hideStories", default: false)
    static let showUserInfo = LumigramSettings.Key<Bool>("showUserInfo", default: true)
    static let silentPinnedNotifications = LumigramSettings.Key<Bool>("silentPinnedNotifications", default: false)
    static let silentMentionNotifications = LumigramSettings.Key<Bool>("silentMentionNotifications", default: false)
    static let linkPreviews = LumigramSettings.Key<Bool>("linkPreviews", default: false)
    static let hideInAppSwitcher = LumigramSettings.Key<Bool>("hideInAppSwitcher", default: true)
    static let keepChatsOutOfSiri = LumigramSettings.Key<Bool>("keepChatsOutOfSiri", default: true)
    static let stripFileMetadata = LumigramSettings.Key<Bool>(LumigramMetadata.settingName, default: true)
    static let cleanLinks = LumigramSettings.Key<Bool>("cleanLinks", default: true)
    static let confirmCalls = LumigramSettings.Key<Bool>("confirmCalls", default: true)
    static let speedBoost = LumigramSettings.Key<Int>(LumigramSpeedBoost.settingName, default: LumigramSpeedBoost.off.rawValue)
    static let encryptionKeySync = LumigramSettings.Key<Bool>("encryptionKeySync", default: true)
    /// Decrypted text in notifications of encrypted chats (the notification service reads it).
    static let encryptedNotificationText = LumigramSettings.Key<Bool>("encryptedNotificationText", default: true)
    static let encryptedSearch = LumigramSettings.Key<Bool>("encryptedSearch", default: false)
    /// Strict mode for chats turned on from now: only keys the user trusted get messages, and a changed key waits.
    static let encryptionStrictDefault = LumigramSettings.Key<Bool>("encryptionStrictDefault", default: false)
    static let settingsSync = LumigramSettings.Key<Bool>("settingsSync", default: true)
    /// Summaries and suggested replies from Apple's on-device model, where the device can run it.
    static let onDeviceAI = LumigramSettings.Key<Bool>("onDeviceAI", default: true)
    /// Per-chat switches (`LumigramChatOption`): the chats each is on for.
    static let invisibleInkChats = LumigramSettings.Key<[String]>("invisibleInkChats", default: [])
    static let hiddenPreviewChats = LumigramSettings.Key<[String]>("hiddenPreviewChats", default: [])
    /// A backup every week, to the folder chosen in Files when `backupToFiles`, else to Saved Messages.
    static let autoBackup = LumigramSettings.Key<Bool>("autoBackup", default: false)
    static let backupToFiles = LumigramSettings.Key<Bool>("backupToFiles", default: false)
}

public extension LumigramSettings {
    enum Sync {
        /// iCloud key-value storage.
        case iCloud
        /// iCloud Keychain: key-value storage isn't end-to-end encrypted, so settings that decide what encryption
        /// trusts or shows go here.
        case keychain
    }

    /// How each setting reaches the user's other devices. A setting not listed stays on its device: Sync Settings
    /// itself, Send with Return (it depends on the keyboard), the Keychain sync choice, the search index, and backups
    /// (where they go is a folder on this device).
    static let sync: [String: Sync] = {
        var sync: [String: Sync] = [:]
        for key in [Keys.secondsInTimestamps, .deletionEffect, .aiButton, .hideReactions, .nextChannelSwipe, .hideChannelBar, .roundVideoRearCamera, .forwardWithoutNames, .forwardDates, .jumpToFirstMessage, .hideStories, .showUserInfo, .silentPinnedNotifications, .silentMentionNotifications, .linkPreviews, .hideInAppSwitcher, .keepChatsOutOfSiri, .stripFileMetadata, .cleanLinks, .confirmCalls, .onDeviceAI] as [Key<Bool>] {
            sync[key.name] = .iCloud
        }
        sync[Keys.speedBoost.name] = .iCloud
        for key in [Keys.encryptedNotificationText, .encryptionStrictDefault] as [Key<Bool>] {
            sync[key.name] = .keychain
        }
        // Which chats hide their previews or messages says something about them too.
        for key in [Keys.invisibleInkChats, .hiddenPreviewChats] as [Key<[String]>] {
            sync[key.name] = .keychain
        }
        return sync
    }()
}
