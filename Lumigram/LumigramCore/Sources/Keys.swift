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
}
