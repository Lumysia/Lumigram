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
    public var roundVideoRearCamera: String { self.text("Video Messages Start with Rear Camera", zh: "视频消息默认用后置摄像头") }
    public var aiButton: String { self.text("AI Button in Message Field", zh: "输入框中的 AI 按钮") }
    public var chatListHeader: String { self.text("Chat List", zh: "聊天列表") }
    public var hideStories: String { self.text("Hide Stories", zh: "隐藏动态") }
    public var appliesAfterRestart: String { self.text("Applies after the app restarts.", zh: "重启应用后生效。") }
    public var profilesHeader: String { self.text("Profiles", zh: "资料页") }
    public var showUserInfo: String { self.text("User Info", zh: "用户信息") }
    public var showUserInfoFooter: String {
        self.text(
            "Shows user ID, data center, mutual contact status, and a registration month estimated on this iPhone from the user ID.",
            zh: "显示用户 ID、数据中心、双向联系人状态，以及由本机根据用户 ID 估算的注册月份。"
        )
    }
    public var userId: String { self.text("ID", zh: "ID") }
    public var dataCenter: String { self.text("Data Center", zh: "数据中心") }
    public var registered: String { self.text("Registered", zh: "注册于") }
    public var mutualContact: String { self.text("Mutual Contact", zh: "双向联系人") }
    public var notificationsHeader: String { self.text("Notifications", zh: "通知") }
    public var silentPinnedNotifications: String { self.text("Silent Pinned Message Alerts", zh: "置顶消息通知静音") }
    public var silentMentionNotifications: String { self.text("Silent Mention and Reply Alerts", zh: "提及和回复通知静音") }
    public var notificationsFooter: String {
        self.text(
            "These alerts still appear, without sound. Mentions and replies include those in muted chats.",
            zh: "这些通知仍会显示，只是没有声音。提及和回复也包括已静音聊天中的。"
        )
    }
    public var privacyHeader: String { self.text("Privacy", zh: "隐私") }
    public var hideInAppSwitcher: String { self.text("Hide Chats in App Switcher", zh: "在应用切换器中隐藏聊天") }
    public var keepChatsOutOfSiri: String { self.text("Keep Chats Out of Siri and Spotlight", zh: "不向 Siri 和聚焦搜索提供聊天") }
    public var cleanLinks: String { self.text("Remove Tracking from Links", zh: "移除链接中的跟踪参数") }
    public var stripFileMetadata: String { self.text("Remove Location from Photo Files", zh: "移除照片文件中的位置信息") }
    public var privacyCheckup: String { self.text("Privacy Checkup", zh: "隐私检查") }
    public var privacyCheckupFooter: String {
        self.text(
            "Who can see what on your Telegram account, next to what Lumigram suggests. A check mark means the setting is already as private as suggested; otherwise the suggested audience follows the arrow. Tap a row to change it in Telegram's own settings.",
            zh: "你的 Telegram 账号上谁可以看到什么，以及 Lumigram 的建议。对勾表示已经达到建议的隐私程度，否则箭头后是建议的范围。点按任意一行，到 Telegram 自带的设置里修改。"
        )
    }
    public var linkPreviews: String { self.text("Link Previews", zh: "链接预览") }
    public var confirmCalls: String { self.text("Ask Before Calling", zh: "拨打前确认") }
    public var privacyFooter: String {
        self.text(
            "A blurred cover replaces your chats in the app switcher, with or without a passcode. Chats and contacts aren't offered to Siri suggestions or the share sheet, and are removed from Spotlight when the app restarts. JPEG and HEIC photos sent as files lose their location and camera details, JPEG also its capture time. Tracking parameters such as utm_source, fbclid or YouTube's si are removed from links you send or open. With link previews off, links you send don't get a preview card, so no preview is fetched for them.",
            zh: "应用切换器里会用模糊的遮罩代替聊天内容，不论是否设置了密码锁。聊天和联系人不会提供给 Siri 建议或分享面板，重启应用后也会从聚焦搜索中移除。以文件形式发送的 JPEG 和 HEIC 照片会去掉位置和相机信息，JPEG 还会去掉拍摄时间。你发送或打开的链接中的 utm_source、fbclid、YouTube 的 si 等跟踪参数会被移除。关闭链接预览后，你发送的链接不会生成预览卡片，也不会为它们抓取预览。"
        )
    }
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
    public var speedBoostFooter: String {
        self.text(
            "Moves files in bigger parts, more at a time, than Telegram's iOS app does. That puts more load on Telegram's servers, so turn it up only when you need it.",
            zh: "比 Telegram 官方 iOS 应用用更大的分块、更多的并发传输文件。这会给 Telegram 的服务器带来更多负载，需要时再开启。"
        )
    }
    public var aboutHeader: String { self.text("About", zh: "关于") }
    public var sourceCode: String { self.text("Source Code", zh: "源代码") }
    public var aboutFooter: String {
        self.text(
            "Lumigram is an unofficial app built on the Telegram API. It is free software under the GNU GPL.",
            zh: "Lumigram 是基于 Telegram API 的非官方应用，以 GNU GPL 发布的自由软件。"
        )
    }
}
