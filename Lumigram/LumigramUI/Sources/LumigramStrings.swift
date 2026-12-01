import Foundation
import TelegramPresentationData
import LumigramBase

/// Lumigram's own interface text. Telegram's strings come from server language
/// packs that know nothing of these, so each text carries its translations here
/// and follows the app's language.
public struct LumigramStrings {
    private let isChinese: Bool

    public init(_ strings: PresentationStrings) {
        self.init(languageCode: strings.baseLanguageCode)
    }

    /// For places without the app's strings (a notification reply, layout on a background queue).
    init(languageCode: String) {
        self.isChinese = languageCode.hasPrefix("zh")
    }

    func text(_ english: String, zh: String) -> String {
        return self.isChinese ? zh : english
    }

    public var settingsTitle: String { self.text("Lumigram", zh: "Lumigram") }
    public var chatsHeader: String { self.text("Chats", zh: "聊天") }
    public var secondsInTimestamps: String { self.text("Seconds in Message Times", zh: "消息时间显示秒") }
    public var sendWithReturn: String { self.text("Send with Return Key", zh: "回车键发送") }
    public var deletionEffect: String { self.text("Deletion Animation", zh: "删除动画") }
    public var hideReactions: String { self.text("Hide Reactions", zh: "隐藏回应") }
    public var nextChannelSwipe: String { self.text("Swipe Up to Next Channel", zh: "上滑进入下一个频道") }
    public var hideChannelBar: String { self.text("Hide Bottom Bar in Channels", zh: "隐藏频道底栏") }
    public var roundVideoRearCamera: String { self.text("Rear Camera for Video Messages", zh: "视频消息默认用后置摄像头") }
    public var forwardWithoutNames: String { self.text("Forward Without Sender Names", zh: "转发时隐藏发送者") }
    public var forwardDates: String { self.text("Original Date on Forwards", zh: "转发消息显示原始日期") }
    public var jumpToFirstMessage: String { self.text("Jump to First Message", zh: "跳到第一条消息") }
    public func forwardToSaved(_ savedMessages: String) -> String { self.text("Forward to \(savedMessages)", zh: "转发到\(savedMessages)") }
    public var aiButton: String { self.text("AI Button in Message Field", zh: "输入框中的 AI 按钮") }
    public var chatListHeader: String { self.text("Chat List", zh: "聊天列表") }
    public var hideStories: String { self.text("Hide Stories", zh: "隐藏动态") }
    public var appliesAfterRestart: String { self.text("Applies after the app restarts.", zh: "重启应用后生效。") }
    public var profilesHeader: String { self.text("Profiles", zh: "资料页") }
    public var showUserInfo: String { self.text("User Info", zh: "用户信息") }
    public var showUserInfoFooter: String { self.text("Adds ID, data center and an estimated sign-up month to profiles.", zh: "在资料页显示 ID、数据中心和估算的注册月份。") }
    public var userId: String { self.text("ID", zh: "ID") }
    public var dataCenter: String { self.text("Data Center", zh: "数据中心") }
    public var registered: String { self.text("Registered", zh: "注册于") }
    public var mutualContact: String { self.text("Mutual Contact", zh: "双向联系人") }
    public var notificationsHeader: String { self.text("Notifications", zh: "通知") }
    public var silentPinnedNotifications: String { self.text("Silent Pinned Message Alerts", zh: "置顶消息通知静音") }
    public var silentMentionNotifications: String { self.text("Silent Mention and Reply Alerts", zh: "提及和回复通知静音") }
    public var notificationsFooter: String { self.text("These still arrive, just without sound.", zh: "这些通知照常收到，只是不响。") }
    public var privacyHeader: String { self.text("Privacy", zh: "隐私") }
    public var hideInAppSwitcher: String { self.text("Hide Chats in App Switcher", zh: "在应用切换器中隐藏聊天") }
    public var keepChatsOutOfSiri: String { self.text("Keep Chats Out of Siri and Spotlight", zh: "不向 Siri 和聚焦搜索提供聊天") }
    public var cleanLinks: String { self.text("Remove Tracking from Links", zh: "移除链接中的跟踪参数") }
    public var stripFileMetadata: String { self.text("Remove Location from Photo Files", zh: "移除照片文件中的位置信息") }
    public var privacyCheckup: String { self.text("Privacy Checkup", zh: "隐私检查") }
    public var privacyCheckupFooter: String { self.text("✓ means it already matches the suggestion. Tap a row to change it.", zh: "✓ 表示已符合建议，点按可修改。") }
    public var linkPreviews: String { self.text("Link Previews", zh: "链接预览") }
    public var confirmCalls: String { self.text("Ask Before Calling", zh: "拨打前确认") }
    public var confirmCall: String { self.text("Start a voice call?", zh: "要发起语音通话吗？") }
    public var confirmVideoCall: String { self.text("Start a video call?", zh: "要发起视频通话吗？") }
    public var call: String { self.text("Call", zh: "呼叫") }
    public var speedBoostHeader: String { self.text("Upload and Download Speed", zh: "上传和下载速度") }
    public func speedBoost(_ boost: LumigramSpeedBoost) -> String {
        switch boost {
        case .off:
            return self.text("Off", zh: "关闭")
        case .medium:
            return self.text("Medium", zh: "中等")
        case .maximum:
            return self.text("Maximum", zh: "最大")
        }
    }
    public var speedBoostFooter: String { self.text("Higher speeds put more load on Telegram's servers.", zh: "速度越高，Telegram 服务器的负担越大。") }
    public var settingsSync: String { self.text("Sync Settings with iCloud", zh: "通过 iCloud 同步设置") }
    public var settingsSyncFooter: String { self.text("Keeps these settings the same on your devices with this Apple ID.", zh: "让使用同一 Apple ID 的设备保持相同设置。") }
    public var aboutHeader: String { self.text("About", zh: "关于") }
    public var sourceCode: String { self.text("Source Code", zh: "源代码") }
    public var aboutFooter: String { self.text("An unofficial app built on the Telegram API, free software under the GNU GPL.", zh: "基于 Telegram API 的非官方应用，以 GNU GPL 发布的自由软件。") }
}
