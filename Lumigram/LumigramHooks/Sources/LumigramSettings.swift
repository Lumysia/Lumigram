import Foundation
import LumigramBase

/// Lumigram's own settings: one UserDefaults key per setting in
/// LumigramDefaults.store. Nothing is stored in Postbox.
public final class LumigramSettings {
    /// Keys are declared as static members of Keys, so call sites can write
    /// `LumigramSettings.shared[.name]`. The ones Telegram's modules read are
    /// below; the rest are in LumigramCore.
    public class Keys {
        fileprivate init() {
        }
    }

    public final class Key<Value>: Keys, Equatable {
        public let name: String
        public let defaultValue: Value

        public init(_ name: String, default defaultValue: Value) {
            self.name = LumigramDefaults.key(name)
            self.defaultValue = defaultValue
            super.init()
        }

        public static func ==(lhs: Key, rhs: Key) -> Bool {
            return lhs.name == rhs.name
        }
    }

    public static let shared = LumigramSettings(defaults: LumigramDefaults.store)

    private let defaults: UserDefaults

    package init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Called after the user changed a setting here: its name and value (LumigramSettingsSync sends it on).
    package var chosen: ((String, Any) -> Void)?

    public subscript<Value>(key: Key<Value>) -> Value {
        get {
            return self.defaults.object(forKey: key.name) as? Value ?? key.defaultValue
        }
        set {
            self.defaults.set(newValue, forKey: key.name)
            self.chosen?(key.name, newValue)
        }
    }

    /// A value chosen on another device, by name, without sending it back.
    package func apply(_ name: String, value: Any) {
        self.defaults.set(value, forKey: name)
    }

    package func value(_ name: String) -> Any? {
        return self.defaults.object(forKey: name)
    }
}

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
    static let hideStories = LumigramSettings.Key<Bool>("hideStories", default: false)
    static let linkPreviews = LumigramSettings.Key<Bool>("linkPreviews", default: false)
    static let hideInAppSwitcher = LumigramSettings.Key<Bool>("hideInAppSwitcher", default: true)
    static let keepChatsOutOfSiri = LumigramSettings.Key<Bool>("keepChatsOutOfSiri", default: true)
    /// Per-chat switches (`LumigramChatOption`): the chats each is on for.
    static let invisibleInkChats = LumigramSettings.Key<[String]>("invisibleInkChats", default: [])
    static let hiddenPreviewChats = LumigramSettings.Key<[String]>("hiddenPreviewChats", default: [])
}
