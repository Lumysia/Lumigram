import Foundation
import LumigramCore
import LumigramPGP

extension LumigramStrings {
    var encryptionHeader: String { self.text("Encrypted Messages", zh: "加密消息") }
    var encryptionFooter: String { self.text("Chats you turn on are readable only by you and them.", zh: "你打开加密的聊天，只有你和对方能读。") }
    var yourKey: String { self.text("Your Key", zh: "我的密钥") }
    var contactsKeys: String { self.text("Contacts' Keys", zh: "联系人的密钥") }

    // Your key
    var fingerprint: String { self.text("Fingerprint", zh: "指纹") }
    var keyName: String { self.text("Name", zh: "名称") }
    var keyAlgorithm: String { self.text("Type", zh: "类型") }
    var createKey: String { self.text("Create Key", zh: "创建密钥") }
    var sharePublicKey: String { self.text("Share Public Key", zh: "分享公钥") }
    var exportPrivateKey: String { self.text("Export Private Key…", zh: "导出私钥…") }
    var syncWithICloud: String { self.text("Sync with iCloud Keychain", zh: "通过 iCloud 钥匙串同步") }
    var syncOffConfirm: String { self.text("This also removes the key from your other devices.", zh: "其他设备上的这把密钥也会一起删除。") }
    var turnOff: String { self.text("Turn Off", zh: "关闭") }
    var syncFailed: String { self.text("Couldn't move the key. Try again later.", zh: "没能迁移密钥，请稍后再试。") }
    var keyStatus: String { self.text("Status", zh: "状态") }
    var keyExpired: String { self.text("Expired: encrypted chats can't send", zh: "已过期：加密聊天无法发送") }
    var keyUnusable: String { self.text("Can't be used: encrypted chats can't send", zh: "无法使用：加密聊天无法发送") }
    var keyExpiredFooter: String { self.text("Old messages still open. Create or import a new key to send.", zh: "旧消息仍能打开。要继续发送，请创建或导入新密钥。") }
    func olderKeys(_ count: Int) -> String {
        self.text("Earlier keys: \(count), kept to read older messages", zh: "以前的密钥：\(count) 把，留着读以前的消息")
    }
    var createKeyFailed: String { self.text("Couldn't create your key. Try again.", zh: "没能创建密钥，请再试一次。") }
    var syncFooter: String { self.text("Keeps your key and your chats' encryption on your other Apple devices.", zh: "让你的其他 Apple 设备也有这把密钥和各聊天的加密设置。") }
    var useOwnKeyHeader: String { self.text("Use Your Own Key", zh: "使用自己的密钥") }
    var importFromFile: String { self.text("Import from File…", zh: "从文件导入…") }
    var importFromClipboard: String { self.text("Paste from Clipboard", zh: "从剪贴板粘贴") }
    var importFooter: String { self.text("An OpenPGP secret key, such as one exported from GnuPG.", zh: "OpenPGP 私钥，例如从 GnuPG 导出的。") }
    var removeKey: String { self.text("Remove Key…", zh: "移除密钥…") }
    var removeKeyConfirm: String { self.text("Messages encrypted to this key can't be read here again.", zh: "用这把密钥加密的消息，在这台设备上就再也读不了。") }
    var remove: String { self.text("Remove", zh: "移除") }
    var exportFirst: String { self.text("Export First", zh: "先导出") }
    var replaceKeyConfirm: String { self.text("Use this key from now on? Your current key stays for older messages.", zh: "从现在起改用这把密钥？当前的密钥会留着读以前的消息。") }
    var replace: String { self.text("Replace", zh: "替换") }
    var passphraseForImport: String { self.text("Enter the key's passphrase.", zh: "请输入这把密钥的密码。") }
    var passphraseForExport: String { self.text("Choose a passphrase for the file.", zh: "为导出的文件设一个密码。") }
    var passphrase: String { self.text("Passphrase", zh: "密码") }
    var passphraseAgain: String { self.text("Repeat passphrase", zh: "再次输入密码") }
    var passphrasesDiffer: String { self.text("The passphrases don't match.", zh: "两次输入的密码不一致。") }
    var passphraseTooShort: String { self.text("Use at least 12 characters.", zh: "至少要 12 个字符。") }
    var unlockToExport: String { self.text("Export your private encryption key", zh: "导出你的加密私钥") }
    func keyImported(_ userId: String) -> String {
        self.text("Key imported: “\(userId)”.", zh: "已导入密钥：“\(userId)”。")
    }
    var cancel: String { self.text("Cancel", zh: "取消") }
    var ok: String { self.text("OK", zh: "好") }

    func importFailed(_ code: String) -> String {
        switch code {
        case "wrongPassphrase":
            return self.text("The passphrase is wrong.", zh: "密码不对。")
        case "notASecretKey", "malformed":
            return self.text("This isn't an OpenPGP secret key.", zh: "这不是 OpenPGP 私钥。")
        case "multipleKeys":
            return self.text("The file holds more than one key. Export just one.", zh: "文件里有不止一把密钥，请只导出一把。")
        case "noEncryptionKey":
            return self.text("This key has no usable encryption subkey.", zh: "这把密钥没有可用的加密子密钥。")
        case "noSigningKey":
            return self.text("This key can't sign messages.", zh: "这把密钥不能签名。")
        case "expired":
            return self.text("This key has expired.", zh: "这把密钥已过期。")
        case "revoked":
            return self.text("This key has been revoked.", zh: "这把密钥已被吊销。")
        case "weakHash":
            return self.text(
                "This key's signatures use SHA-1, which is no longer safe. Renew its expiry in GnuPG, which signs it again, then import it again.",
                zh: "这把密钥的签名用的是 SHA-1，已经不安全。请在 GnuPG 里给它续期（会重新签名），再重新导入。"
            )
        default:
            return self.text("The key couldn't be imported.", zh: "无法导入这把密钥。")
        }
    }

    // A chat's encryption
    var encryption: String { self.text("Encryption", zh: "加密") }
    var turnOn: String { self.text("Turn On", zh: "打开") }
    /// LumigramCore's texts, shared with Telegram's modules: the lock's three words.
    var core: LumigramEncryptionStrings { LumigramEncryptionStrings(languageCode: self.text("en", zh: "zh")) }
    var keyChangedToast: String { self.text("Their encryption key changed.", zh: "对方的加密密钥变了。") }
    var keyShared: String { self.text("🔑 Key shared", zh: "🔑 已分享密钥") }
    var theirKey: String { self.text("🔑 Their key", zh: "🔑 对方的密钥") }
    var theirKeyVerified: String { self.text("🔑 Their key · verified", zh: "🔑 对方的密钥 · 已验证") }
    var invite: String { self.text("Invite", zh: "邀请") }
    var inviteConfirm: String { self.text("Send your key to invite them to encrypt?", zh: "发送你的密钥，邀请对方加密？") }
    var createKeyAndInvite: String { self.text("Create your key and send it to invite them?", zh: "创建你的密钥并发送，邀请对方加密？") }
    var createKeyAndEncrypt: String { self.text("Create your key and encrypt this chat?", zh: "创建你的密钥并加密这个聊天？") }
    var createKeyForOwnChat: String { self.text("Create your key and encrypt Saved Messages?", zh: "创建你的密钥并加密“收藏夹”？") }
    /// With iCloud Keychain sync on, the key may be on its way from another device.
    var waitForSyncedKey: String { self.text("Using one on another device? Wait for it to sync.", zh: "在其他设备上用过？请等它同步过来。") }
    var encryptThisChat: String { self.text("Encrypt This Chat", zh: "加密这个聊天") }
    var advanced: String { self.text("Advanced", zh: "高级") }
    var keyDetails: String { self.text("Keys", zh: "密钥") }
    var forget: String { self.text("Forget", zh: "删除") }
    var forgetConfirm: String { self.text("Forget their key and turn encryption off here?", zh: "删除对方的密钥，并关闭这里的加密？") }
    var resetEncryption: String { self.text("Reset Encryption", zh: "重置加密") }
    var resetConfirm: String {
        self.text(
            "This deletes all keys and encryption data here and on your devices that sync with iCloud Keychain, and old encrypted messages won't open.",
            zh: "这会删除这台设备和通过 iCloud 钥匙串同步的设备上的所有密钥和加密数据，以前的加密消息将无法打开。"
        )
    }
    var reset: String { self.text("Reset", zh: "重置") }
    var resetIncomplete: String { self.text("Some keys couldn't be deleted. Unlock the phone and try again.", zh: "有些密钥没能删除，请解锁手机后再试。") }
    var pausedKeyChanged: String { self.text("their key changed", zh: "对方的密钥变了") }
    var pausedNotTrusted: String { self.text("trust their key to send", zh: "信任对方的密钥才能发送") }
    var pausedKeysUnreadable: String { self.text("keys couldn't be read", zh: "读不出密钥") }
    var pausedOwnKey: String { self.text("check your key", zh: "请查看你的密钥") }
    var pausedNoReaders: String { self.text("nobody here can read it yet", zh: "这里还没有人能读") }
    /// With iCloud Keychain sync on, the key may be on its way from another device.
    var sendKeyAgain: String { self.text("Send My Key Again", zh: "再次发送我的公钥") }
    var keyChangedHeader: String { self.text("Their Key Changed", zh: "对方的密钥变了") }
    var keyChangedFooter: String { self.text("Ask them in person or on a call whether they changed it: someone may have taken over their account.", zh: "当面或打电话问问对方是不是换了密钥：可能有人盗用了对方的账户。") }
    var keyChangedVerifiedFooter: String { self.text("You had verified their old key. Compare the new fingerprint with them before using it.", zh: "你验证过对方以前的密钥。用新的之前，先和对方对比新指纹。") }
    var newFingerprint: String { self.text("New fingerprint", zh: "新指纹") }
    var useNewKey: String { self.text("Use New Key", zh: "使用新密钥") }
    var keepCurrentKey: String { self.text("Keep Current Key", zh: "保留当前密钥") }
    var keyRejectedHeader: String { self.text("A Key You Didn't Accept", zh: "你没有接受的密钥") }
    var keyRejectedFooter: String { self.text("You turned this key down before. Compare the fingerprint with them first.", zh: "你之前拒绝过这把密钥，请先和对方对比指纹。") }
    var useThisKey: String { self.text("Use This Key", zh: "使用这把密钥") }
    var compareNumbers: String { self.text("Compare Numbers", zh: "对比数字") }
    var verifyFooter: String { self.text("Read them out in person or on a call; their phone shows the same.", zh: "当面或打电话念一遍，对方手机上是同一串数字。") }
    var theirFingerprint: String { self.text("Their fingerprint", zh: "对方的指纹") }
    var yourFingerprint: String { self.text("Your fingerprint", zh: "我的指纹") }
    var markVerified: String { self.text("Mark as Verified", zh: "标记为已验证") }
    var unmarkVerified: String { self.text("Remove Verification", zh: "取消验证") }
    var forgetTheirKey: String { self.text("Forget Their Key", zh: "删除对方的密钥") }
    var forgetFooter: String { self.text("Their keys won't be trusted again without asking you.", zh: "以后再遇到这些密钥，会先问你。") }
    var noContactsKeys: String {
        self.text("No keys yet. Open a chat's profile and turn encryption on.", zh: "还没有密钥。在聊天对象的资料页里打开加密。")
    }
    var verified: String { self.text("Verified", zh: "已验证") }
    var unverified: String { self.text("Not verified", zh: "未验证") }
    var keyChanged: String { self.text("Key changed", zh: "密钥变了") }

    // Key message, the bubble and the menu
    var keyMessageIntro: String {
        self.text(
            "🔑 My OpenPGP key for encrypted messages. Any OpenPGP app can use it.",
            zh: "🔑 我用于加密消息的 OpenPGP 公钥，任何 OpenPGP 应用都能使用。"
        )
    }
    var keyRejectedBubble: String { self.text("🔑 A key you didn't accept", zh: "🔑 你没有接受的密钥") }
    var keyChangedBubble: String { self.text("⚠️ Their key changed", zh: "⚠️ 对方的密钥变了") }
    var oldKey: String { self.text("🔑 Their earlier key", zh: "🔑 对方以前的密钥") }
    var copyDecrypted: String { self.text("Copy Decrypted Text", zh: "复制解密后的文字") }
    var encryptionInfo: String { self.text("Encryption Info", zh: "加密信息") }
    var signedByPartner: String { self.text("Signed by them, to you.", zh: "对方签名，发给你的。") }
    var signedByPartnerUnaddressed: String { self.text("Signed by them; it doesn't say who it was for.", zh: "对方签名，没写明发给谁。") }
    var readdressed: String { self.text("Signed by them, but written for someone else.", zh: "对方签名，但原本是写给别人的。") }
    var signedByYou: String { self.text("Signed by you.", zh: "你自己签名的。") }
    var signedByNewKey: String { self.text("Signed by their new key, which you haven't accepted.", zh: "用对方的新密钥签名，你还没接受。") }
    var notSigned: String { self.text("Not signed, so anyone could have written it.", zh: "没有签名，谁都可能写出这条。") }
    var signedByUntrusted: String { self.text("Signed by their key, which you haven't trusted yet.", zh: "用对方的密钥签名，你还没信任它。") }
    var signedByOther: String { self.text("Signed by a key you don't have for them.", zh: "签名用的不是你存的对方密钥。") }
    var signedByForwardAuthor: String { self.text("Forwarded, signed by the person it's from.", zh: "转发的消息，由原作者本人签名。") }
    var forwardUnchecked: String { self.text("Forwarded or copied, so who wrote it can't be checked.", zh: "转发或复制来的，无法核对是谁写的。") }
    var badSignature: String { self.text("The signature doesn't match. Don't trust it.", zh: "签名对不上，别相信它。") }
    func notDecrypted(_ code: String) -> String {
        switch code {
        case "notForUs":
            return self.text("Not encrypted to your key, so it can't be read here.", zh: "这条不是用你的密钥加密的，这里读不了。")
        case "integrityFailure":
            return self.text("This message was changed after it was encrypted, so it isn't shown.", zh: "这条消息加密后被改动过，所以不显示。")
        case "noKey":
            return self.text("You don't have a key on this device yet.", zh: "这台设备上还没有你的密钥。")
        case "tooLarge", "unsupported", "malformed":
            return self.text("This message is built in a way Lumigram doesn't open, so it isn't shown.", zh: "这条消息的结构 Lumigram 不支持打开，所以不显示。")
        default:
            return self.text("This message couldn't be decrypted.", zh: "这条消息无法解密。")
        }
    }
    var cantEncrypt: String {
        self.text("Couldn't encrypt the message, so nothing was sent.", zh: "无法加密这条消息，所以没有发送。")
    }
    var theirKeyExpiredAlert: String { self.text("Not sent: their key has expired or was revoked.", zh: "没有发送：对方的密钥已过期或已吊销。") }
    var ownKeyMissingAlert: String { self.text("Not sent: your key isn't on this device. Import it in Your Key, or turn encryption on again to create one.", zh: "没有发送：这台设备上没有你的密钥。请在“我的密钥”里导入，或重新打开加密来创建一把。") }
    var ownKeyExpiredAlert: String { self.text("Not sent: your key has expired. Replace it in Your Key.", zh: "没有发送：你的密钥过期了，请在“我的密钥”里更换。") }
    var ownKeyUnusableAlert: String { self.text("Not sent: your key can't be used. Check it in Your Key.", zh: "没有发送：你的密钥不能用了，请在“我的密钥”里查看。") }
    var keysLostAlert: String { self.text("Not sent: this chat's keys couldn't be read. Set encryption up again in their profile.", zh: "没有发送：读不出这个聊天的密钥，请在对方资料页重新设置加密。") }
    var replyNotSent: String { self.text("Reply not sent", zh: "回复没有发出") }
    var encryptionPausedAlert: String { self.text("Not sent: their key changed. Check it in their profile.", zh: "没有发送：对方的密钥变了，请到资料页查看。") }

    // Phase 2: media, groups, pass-through, notifications, search
    var encryptedForSomeoneElse: String { self.text("🔒 Encrypted for someone else", zh: "🔒 加密给别人的消息") }
    var membersWithoutKeysAlert: String { self.text("Not sent: no one here has shared a key yet.", zh: "没有发送：这里还没有人共享密钥。") }
    var groupUnavailableAlert: String { self.text("Not sent: this group's members aren't known yet, or it has too many.", zh: "没有发送：还不知道群成员，或群人数太多。") }
    var contentRefused: String { self.text("Not sent: this kind of message can't be encrypted.", zh: "没有发送：这类消息无法加密。") }
    var liveLocationRefused: String { self.text("Live locations can't be encrypted.", zh: "实时位置无法加密。") }
    var cantEncryptThis: String { self.text("This can't be encrypted. Long-press Send to send it without encrypting.", zh: "这个无法加密。长按发送键可以不加密发送。") }
    var fileTooLarge: String { self.text("Not sent: the file is too large.", zh: "没有发送：文件太大。") }
    var decryptFile: String { self.text("Decrypt", zh: "解密") }
    var decrypting: String { self.text("Decrypting…", zh: "正在解密…") }
    var addThisKey: String { self.text("Add This Key", zh: "添加这把密钥") }
    func addKeyConfirm(_ name: String) -> String {
        self.text("Use “\(name)” as their key?", zh: "把“\(name)”作为对方的密钥？")
    }
    var add: String { self.text("Add", zh: "添加") }
    var signedVerified: String { self.text("Signed by them.", zh: "对方签的名。") }
    var sendWithoutEncryptingConfirm: String { self.text("Send this one message unencrypted?", zh: "这一条不加密发送？") }
    var send: String { self.text("Send", zh: "发送") }
    var notificationText: String { self.text("Show Text in Notifications", zh: "通知里显示内容") }
    var searchIndex: String { self.text("Search Encrypted Messages", zh: "搜索加密消息") }
    var encryptionOptionsFooter: String { self.text("Search keeps an encrypted index on this device.", zh: "搜索会在这台设备上保存一份加密的索引。") }
    var searchEncrypted: String { self.text("Search Encrypted Messages", zh: "搜索加密消息") }
    var searchPlaceholder: String { self.text("Search", zh: "搜索") }
    var searchIsOff: String { self.text("Turn on search in Lumigram settings first.", zh: "请先在 Lumigram 设置里打开搜索。") }
    var searchNoResults: String { self.text("No results", zh: "没有结果") }
    var strictDefault: String { self.text("Strict Mode for New Chats", zh: "新聊天默认严格模式") }
    var strictMode: String { self.text("Strict Mode", zh: "严格模式") }
    var strictFooter: String { self.text("Only keys you trust get your messages.", zh: "只有你信任的密钥能收到你的消息。") }
    var trust: String { self.text("Trust", zh: "信任") }
    var notTrustedHeader: String { self.text("Not Trusted Yet", zh: "尚未信任") }
    var keepPreviousKey: String { self.text("Keep Previous Key", zh: "保留之前的密钥") }
    var verify: String { self.text("Verify", zh: "验证") }
    var tookOverFrom: String { self.text("Replaced Their Key", zh: "替换了对方的密钥") }
    var keyRevokedBubble: String { self.text("⚠️ Their key was revoked", zh: "⚠️ 对方的密钥已吊销") }
    var keySwitchedBubble: String { self.text("⚠️ Their key changed", zh: "⚠️ 对方的密钥变了") }
    var canReadHeader: String { self.text("Can Read", zh: "能读") }
    var cantReadHeader: String { self.text("Can't Read", zh: "读不到") }
    func cantReadToast(_ names: String) -> String { self.text("\(names) can't read this.", zh: "\(names) 读不到这条。") }
    func sharedKeyToast(_ names: String) -> String { self.text("\(names) shared a key.", zh: "\(names) 共享了密钥。") }
    func encryptedTo(_ names: String) -> String { self.text("Encrypted to \(names).", zh: "加密给：\(names)。") }
    func notEncryptedTo(_ names: String) -> String { self.text("Not to \(names).", zh: "没有加密给：\(names)。") }
    var you: String { self.text("you", zh: "你") }
    var youVerifiedThem: String { self.text("✅ You verified their key.", zh: "✅ 你验证了对方的密钥。") }
    var theyVerifiedYou: String { self.text("✅ They verified your key.", zh: "✅ 对方验证了你的密钥。") }
    var theyVerifiedYouAsk: String { self.text("✅ They verified your key. Verify theirs too?", zh: "✅ 对方验证了你的密钥。也验证对方的吗？") }
    var compareEmoji: String { self.text("Compare Emoji", zh: "对比 emoji") }
    var theyMatch: String { self.text("They Match", zh: "一致") }
    var theyDontMatch: String { self.text("They Don't Match", zh: "不一致") }
    var sasWaiting: String { self.text("Waiting for them…", zh: "等待对方…") }
    var sasCompare: String { self.text("Do they see the same emoji, in the same order?", zh: "对方看到的 emoji 和顺序一样吗？") }
    var sasWaitingForThem: String { self.text("Waiting for them to confirm…", zh: "等待对方确认…") }
    var sasRequested: String { self.text("🔐 Wants to compare emoji to verify keys", zh: "🔐 想对比 emoji 来验证密钥") }
    var sasStarted: String { self.text("🔐 You asked to compare emoji", zh: "🔐 你请求对比 emoji") }
    var sasRunning: String { self.text("🔐 Comparing emoji…", zh: "🔐 正在对比 emoji…") }
    var sasConfirmed: String { self.text("🔐 Emoji confirmed", zh: "🔐 已确认 emoji") }
    var sasStopped: String { self.text("🔐 Emoji comparison stopped", zh: "🔐 已停止对比 emoji") }
    var scanTellsThem: String { self.text("After a scan, they can verify you with one tap.", zh: "扫码后，对方点一下就能验证你。") }
    var scanQrCode: String { self.text("Scan QR Code", zh: "扫码核对") }
    var qrCode: String { self.text("QR Code", zh: "二维码") }
    var letThemScan: String { self.text("Let them scan this.", zh: "让对方扫这个。") }
    var scanTheirCode: String { self.text("Scan Their Code", zh: "扫对方的码") }
    var scanTheirQrCode: String { self.text("Scan the QR code on their phone.", zh: "扫对方手机上的二维码。") }
    var codesMatch: String { self.text("They match. Verified.", zh: "一致，已验证。") }
    var codesDiffer: String { self.text("They don't match. Don't mark it verified.", zh: "不一致，别标记为已验证。") }
    var rotateKey: String { self.text("Rotate My Key", zh: "更换我的密钥") }
    var rotateKeyLeaked: String { self.text("My Old Key Leaked", zh: "旧密钥泄露了") }
    var groupKeyConfirm: String { self.text("Send your key to this group to encrypt it?", zh: "把你的密钥发到这个群来加密？") }
    var notEncryptedYet: String { self.text("Not encrypted yet: waiting for their key.", zh: "还没有加密：在等对方的密钥。") }
    var rotateKeyConfirm: String { self.text("Make a new key? Older messages stay readable.", zh: "创建新密钥？旧消息仍然能读。") }
    var quantumSafe: String { self.text("Quantum-safe encryption.", zh: "抗量子加密。") }
    var sendEncrypted: String { self.text("Send Encrypted", zh: "加密发送") }
    var sentAsGroupRefused: String { self.text("Not sent: encrypted messages can't be sent as the group or a channel.", zh: "没有发送：不能以群或频道的身份发送加密消息。") }
    var groupTooLarge: String { self.text("Groups up to \(LumigramEncryptionRules.maxGroupMembers + 1) members can be encrypted.", zh: "最多 \(LumigramEncryptionRules.maxGroupMembers + 1) 人的群可以加密。") }
}
