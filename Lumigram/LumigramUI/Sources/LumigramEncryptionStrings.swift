import Foundation

extension LumigramStrings {
    var encryptionHeader: String { self.text("Encrypted Messages", zh: "加密消息") }
    var encryptionFooter: String {
        self.text(
            "Messages in a one-to-one chat are encrypted with OpenPGP once you and the other person have exchanged keys, so only the two of you can read them; Telegram still sees who you talk to and when. Encryption starts in a chat only when you turn it on there (Encryption in their profile, or hold the key they sent), which sends your public key to that chat. If you don't have a key yet, that creates one, synced to your other Apple devices through iCloud Keychain unless you turn that off in Your Key; to use a key of your own, import it there first. Only typed text is encrypted: Lumigram asks before sending photos, files or voice messages unencrypted, and doesn't send captions. If you lose your key, encrypted messages can't be read again.",
            zh: "你和对方交换密钥后，一对一聊天里的消息会用 OpenPGP 加密，只有你们两人能读；Telegram 仍能看到你和谁、在什么时候聊天。只有你在某个聊天里打开加密（在对方资料页点“加密”，或长按对方发来的密钥），那个聊天才会加密，同时会把你的公钥发到那里。如果你还没有密钥，这一步会顺便创建一把，并通过 iCloud 钥匙串同步到你的其他 Apple 设备（可在“我的密钥”里关闭同步）；想用自己的密钥，请先在那里导入。只加密输入的文字：发送不加密的照片、文件或语音消息前，Lumigram 会先问你；附带的说明文字不会发出。密钥丢了，加密过的消息就再也读不了。"
        )
    }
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
    var syncOffConfirm: String {
        self.text(
            "Turning this off removes your key from iCloud Keychain, so your other devices lose it too. Export it first if they still need it.",
            zh: "关闭后，你的密钥会从 iCloud 钥匙串删除，其他设备上的也会一起消失。如果它们还要用，请先导出。"
        )
    }
    var turnOff: String { self.text("Turn Off", zh: "关闭") }
    var syncFailed: String {
        self.text("The key couldn't be moved, so nothing changed. Try again later.", zh: "密钥没能迁移，所以什么都没变。请稍后再试。")
    }
    var keyStatus: String { self.text("Status", zh: "状态") }
    var keyExpired: String { self.text("Expired: encrypted chats can't send", zh: "已过期：加密聊天无法发送") }
    var keyUnusable: String { self.text("Can't be used: encrypted chats can't send", zh: "无法使用：加密聊天无法发送") }
    var keyExpiredFooter: String {
        self.text(
            "Messages sent to this key still open. To send again, renew it in GnuPG and import it again, or create a new key.",
            zh: "发给这把密钥的消息仍能打开。要继续发送，请在 GnuPG 里续期后重新导入，或创建新的密钥。"
        )
    }
    func olderKeys(_ count: Int) -> String {
        self.text("Earlier keys: \(count), kept to read older messages", zh: "以前的密钥：\(count) 把，留着读以前的消息")
    }
    var createKeyFailed: String {
        self.text("Your key couldn't be created, so nothing changed. Try again.", zh: "没能创建密钥，所以什么都没变。请再试一次。")
    }
    var syncFooter: String {
        self.text(
            "Your other Apple devices signed in to the same Apple ID get the key, end-to-end encrypted by iCloud Keychain. Without sync, export the private key and import it on the other device.",
            zh: "登录同一 Apple 账户的其他 Apple 设备会通过 iCloud 钥匙串（端到端加密）拿到密钥。不同步的话，请导出私钥，再在另一台设备上导入。"
        )
    }
    var useOwnKeyHeader: String { self.text("Use Your Own Key", zh: "使用自己的密钥") }
    var importFromFile: String { self.text("Import from File…", zh: "从文件导入…") }
    var importFromClipboard: String { self.text("Paste from Clipboard", zh: "从剪贴板粘贴") }
    var importFooter: String {
        self.text(
            "An armored OpenPGP secret key with an encryption subkey, such as one exported from GnuPG. You enter its passphrase once; Lumigram then keeps the key unlocked in the Keychain so messages open without prompts. Using one key on two Telegram accounts shows they belong to the same person.",
            zh: "带加密子密钥的 OpenPGP 私钥（ASCII 格式），例如从 GnuPG 导出的密钥。密码只需输入一次，之后 Lumigram 把解锁后的密钥保存在钥匙串里，读消息不用再输密码。两个 Telegram 账户用同一把密钥，会暴露它们属于同一个人。"
        )
    }
    var removeKey: String { self.text("Remove Key…", zh: "移除密钥…") }
    var removeKeyConfirm: String {
        self.text(
            "Without this key, messages encrypted to it can't be read on this device again. Export the private key first if you might need it.",
            zh: "移除后，这台设备再也读不了用这把密钥加密的消息。如果以后可能还要用，请先导出私钥。"
        )
    }
    var remove: String { self.text("Remove", zh: "移除") }
    var exportFirst: String { self.text("Export First", zh: "先导出") }
    var replaceKeyConfirm: String {
        self.text(
            "This replaces your current key. Messages encrypted to the current key can't be read with the new one. Export the current key first if you might need it.",
            zh: "这会替换当前的密钥。用当前密钥加密的消息，新密钥读不了。如果以后可能还要用，请先导出当前密钥。"
        )
    }
    var replace: String { self.text("Replace", zh: "替换") }
    var passphraseForImport: String { self.text("Enter the key's passphrase.", zh: "请输入这把密钥的密码。") }
    var passphraseForExport: String {
        self.text("Choose a passphrase for the exported key. You need it to import the key elsewhere.", zh: "为导出的密钥设置密码。在别处导入时需要它。")
    }
    var passphrase: String { self.text("Passphrase", zh: "密码") }
    var passphraseAgain: String { self.text("Repeat passphrase", zh: "再次输入密码") }
    var passphrasesDiffer: String { self.text("The passphrases don't match.", zh: "两次输入的密码不一致。") }
    var passphraseTooShort: String {
        self.text("Use at least 12 characters: the file may sit in Files or mail for a long time.", zh: "请至少用 12 个字符：这个文件可能会在“文件”或邮件里放很久。")
    }
    var unlockToExport: String { self.text("Export your private encryption key", zh: "导出你的加密私钥") }
    func keyImported(_ userId: String) -> String {
        self.text(
            "Key imported. Chats where you turn encryption on get its public key, with the name “\(userId)”.",
            zh: "密钥已导入。你打开加密的聊天会收到它的公钥，名称是“\(userId)”。"
        )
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
    var encryptionOn: String { self.text("On", zh: "已开启") }
    var encryptionOnVerified: String { self.text("On · Verified", zh: "已开启 · 已验证") }
    var encryptionOff: String { self.text("Off", zh: "未开启") }
    var encryptionWaiting: String { self.text("Waiting for their key", zh: "等待对方的密钥") }
    var encryptionPausedShort: String { self.text("Paused: their key changed", zh: "已暂停：对方的密钥变了") }
    var encryptionOffered: String { self.text("Off · they sent their key", zh: "未开启 · 对方发来了公钥") }
    var encryptionLost: String { self.text("Paused: keys couldn't be read", zh: "已暂停：读不出密钥") }
    var encryptionNoOwnKey: String { self.text("Paused: check your key", zh: "已暂停：请查看你的密钥") }
    var encryptionStatus: String { self.text("Status", zh: "状态") }
    var turnOn: String { self.text("Turn On", zh: "打开") }
    var turnOnFooter: String {
        self.text(
            "Sends your public key to this chat as a message, and creates your key first if you don't have one yet. When the other person uses Lumigram, they can turn encryption on with it, which sends theirs; people using other apps can import it into any OpenPGP app.",
            zh: "会把你的公钥作为一条消息发到这个聊天；你还没有密钥的话，会先创建一把。对方用 Lumigram 的话，可以用它打开加密，同时回发自己的公钥；用其他应用的人可以把它导入任何 OpenPGP 应用。"
        )
    }
    func turnOnConfirm(_ userId: String) -> String {
        self.text(
            "Encrypt this chat? Lumigram sends your public key here as a message. Anyone who sees it sees your key's name: “\(userId)”.",
            zh: "加密这个聊天？Lumigram 会把你的公钥作为一条消息发到这里。看到它的人都会看到你密钥的名称：“\(userId)”。"
        )
    }
    func turnOnCreatesKey(_ userId: String, mayBeSyncing: Bool) -> String {
        let text = self.text(
            "Encrypt this chat? Lumigram creates your encryption key and sends its public key here as a message. Anyone who sees it sees your key's name: “\(userId)”. To use a key of your own, import it first in Lumigram settings > Encrypted Messages > Your Key.",
            zh: "加密这个聊天？Lumigram 会为你创建加密密钥，并把公钥作为一条消息发到这里。看到它的人都会看到你密钥的名称：“\(userId)”。想用自己的密钥，请先在 Lumigram 设置 > 加密消息 > 我的密钥 里导入。"
        )
        return mayBeSyncing ? text + "\n\n" + self.waitForSyncedKey : text
    }
    /// With iCloud Keychain sync on, the key may be on its way from another device.
    private var waitForSyncedKey: String {
        self.text(
            "If you already use encrypted messages on another device, cancel and wait for its key to arrive through iCloud Keychain, so you don't end up with two.",
            zh: "如果你已经在另一台设备上用加密消息，请取消，等那里的密钥通过 iCloud 钥匙串同步过来，免得有两把。"
        )
    }
    var turnOnOwnChatConfirm: String {
        self.text(
            "Encrypt Saved Messages? What you send here from now on is encrypted to your own key, so only your devices with that key can read it.",
            zh: "加密“收藏夹”？从现在起你发到这里的内容会用你自己的密钥加密，只有装着这把密钥的设备能读。"
        )
    }
    func turnOnOwnChatCreatesKey(mayBeSyncing: Bool) -> String {
        let text = self.text(
            "Encrypt Saved Messages? Lumigram creates your encryption key, and what you send here from now on is encrypted to it, so only your devices with that key can read it. To use a key of your own, import it first in Lumigram settings > Encrypted Messages > Your Key.",
            zh: "加密“收藏夹”？Lumigram 会为你创建加密密钥，从现在起你发到这里的内容都用它加密，只有装着这把密钥的设备能读。想用自己的密钥，请先在 Lumigram 设置 > 加密消息 > 我的密钥 里导入。"
        )
        return mayBeSyncing ? text + "\n\n" + self.waitForSyncedKey : text
    }
    var ownChatFooter: String {
        self.text(
            "Encrypts what you send to Saved Messages with your own key. Nothing is sent to anyone.",
            zh: "用你自己的密钥加密你发到“收藏夹”的内容，不会发给任何人。"
        )
    }
    var turnOnEncryption: String { self.text("Turn On Encryption…", zh: "打开加密…") }
    var sendKeyAgain: String { self.text("Send My Key Again", zh: "再次发送我的公钥") }
    var keyChangedHeader: String { self.text("Their Key Changed", zh: "对方的密钥变了") }
    var keyChangedFooter: String {
        self.text(
            "Someone may have taken over their account, or they set up a new device without moving their key. Ask them in person or on a call, then compare the new code.",
            zh: "可能有人盗用了对方的账户，也可能对方换了设备却没有迁移密钥。请当面或打电话问问对方，再核对新的安全码。"
        )
    }
    var keyChangedVerifiedFooter: String {
        self.text(
            "You had verified their previous key. Don't use the new key until you've compared codes with them again.",
            zh: "你验证过对方之前的密钥。在重新核对安全码之前，不要使用新的密钥。"
        )
    }
    var newFingerprint: String { self.text("New fingerprint", zh: "新指纹") }
    var useNewKey: String { self.text("Use New Key", zh: "使用新密钥") }
    var keepCurrentKey: String { self.text("Keep Current Key", zh: "保留当前密钥") }
    var keyRejectedHeader: String { self.text("A Key You Didn't Accept", zh: "你没有接受的密钥") }
    var keyRejectedFooter: String {
        self.text(
            "You kept this key out or forgot it before. Use it only after comparing codes with them in person or on a call.",
            zh: "你之前拒绝或删除过这把密钥。请先当面或打电话核对安全码，再决定是否使用。"
        )
    }
    var useThisKey: String { self.text("Use This Key", zh: "使用这把密钥") }
    var verifyHeader: String { self.text("Verify", zh: "验证") }
    var verifyFooter: String {
        self.text(
            "Compare this code with the one on their phone, in person or on a call. If they match, nobody is reading along.",
            zh: "当面或打电话时，和对方手机上的安全码核对一下。一致的话，就没有人在中间偷看。"
        )
    }
    var theirFingerprint: String { self.text("Their fingerprint", zh: "对方的指纹") }
    var yourFingerprint: String { self.text("Your fingerprint", zh: "我的指纹") }
    var markVerified: String { self.text("Mark as Verified", zh: "标记为已验证") }
    var unmarkVerified: String { self.text("Remove Verification", zh: "取消验证") }
    var sendUnencrypted: String { self.text("Send Unencrypted", zh: "发送时不加密") }
    var sendUnencryptedFooter: String {
        self.text("Messages you send here go out as plain text. Encrypted messages you receive still open.", zh: "你在这里发的消息会以明文发出。收到的加密消息照样能打开。")
    }
    var forgetTheirKey: String { self.text("Forget Their Key", zh: "删除对方的密钥") }
    var forgetFooter: String {
        self.text(
            "Turns encryption off here. Keys this chat used are never trusted again on their own: if one shows up, you decide.",
            zh: "会关闭这里的加密。这个聊天用过的密钥以后不会再自动信任：再出现时由你决定。"
        )
    }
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
    var keyInUse: String { self.text("🔑 Encryption key · in use", zh: "🔑 加密密钥 · 使用中") }
    var keyInUseVerified: String { self.text("🔑 Encryption key · verified", zh: "🔑 加密密钥 · 已验证") }
    var keyOffered: String {
        self.text("🔑 Their encryption key · hold to turn on encryption", zh: "🔑 对方的加密密钥 · 长按可打开加密")
    }
    var keyRejectedBubble: String {
        self.text("⚠️ An encryption key you didn't accept. Open their profile to check it.", zh: "⚠️ 你没有接受的加密密钥，请到资料页查看。")
    }
    var keyChangedBubble: String {
        self.text("⚠️ Their encryption key changed. Open their profile to check it.", zh: "⚠️ 对方的加密密钥变了，请到资料页查看。")
    }
    var oldKey: String { self.text("🔑 Earlier encryption key", zh: "🔑 以前的加密密钥") }
    var ownKeyBubble: String { self.text("🔑 Your encryption key", zh: "🔑 我的加密密钥") }
    var copyDecrypted: String { self.text("Copy Decrypted Text", zh: "复制解密后的文字") }
    var encryptionInfo: String { self.text("Encryption Info", zh: "加密信息") }
    var signedByPartner: String {
        self.text(
            "Decrypted. Signed with their key and written to you. (Someone with access to this chat could still resend an older message of theirs.)",
            zh: "已解密。用对方的密钥签名，写给的是你。（能进入这个聊天的人仍可能把对方以前的消息再发一次。）"
        )
    }
    var signedByPartnerUnaddressed: String {
        self.text(
            "Decrypted. Signed with their key, but their app doesn't say who it was written for, so it may be something they wrote to someone else.",
            zh: "已解密。用对方的密钥签了名，但对方的应用没有写明是写给谁的，所以也可能是对方写给别人的内容。"
        )
    }
    var readdressed: String {
        self.text(
            "Decrypted and signed with their key, but they wrote it for someone else. It was encrypted to you again by someone, so don't take it as written to you.",
            zh: "已解密，也是对方签名的，但对方是写给别人的。有人把它重新加密后发给了你，别当成是写给你的。"
        )
    }
    var signedByYou: String { self.text("Decrypted. Signed with your key.", zh: "已解密。用你的密钥签了名。") }
    var signedByNewKey: String {
        self.text("Decrypted, but signed with their new key, which you haven't accepted.", zh: "已解密，但签名用的是对方的新密钥，你还没有接受它。")
    }
    var notSigned: String {
        self.text("Decrypted, but not signed: anyone with their public key could have written it.", zh: "已解密，但没有签名：任何拿到对方公钥的人都可能写出这条消息。")
    }
    var signedByOther: String {
        self.text("Decrypted, but signed by a key that isn't theirs. It may have been forwarded from someone else.", zh: "已解密，但签名的密钥不是对方的。这条可能是从别人那里转来的。")
    }
    var badSignature: String { self.text("Decrypted, but the signature doesn't match. Don't trust it.", zh: "已解密，但签名对不上，别相信它。") }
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
    var theirKeyExpiredAlert: String {
        self.text(
            "Their key has expired, so nothing was sent. Ask them to send their renewed key.",
            zh: "对方的密钥过期了，所以没有发送。请对方发来续期后的密钥。"
        )
    }
    var ownKeyMissingAlert: String {
        self.text(
            "Your encryption key isn't on this device, so nothing was sent. Import it in Lumigram settings > Encrypted Messages > Your Key, or turn encryption on again in their profile to create a new one.",
            zh: "这台设备上没有你的加密密钥，所以没有发送。请在 Lumigram 设置 > 加密消息 > 我的密钥 里导入，或在对方资料页重新打开加密来创建一把新的。"
        )
    }
    var ownKeyExpiredAlert: String {
        self.text(
            "Your encryption key has expired, so nothing was sent. Renew it in GnuPG and import it again, or create a new key in Your Key.",
            zh: "你的加密密钥过期了，所以没有发送。请在 GnuPG 里续期后重新导入，或在“我的密钥”里创建新密钥。"
        )
    }
    var ownKeyUnusableAlert: String {
        self.text("Your encryption key can't be used any more, so nothing was sent. Check it in Your Key.", zh: "你的加密密钥不能再用了，所以没有发送。请在“我的密钥”里查看。")
    }
    var keysLostAlert: String {
        self.text(
            "Lumigram couldn't read the keys for this chat, so nothing was sent. Open their profile to set encryption up again, or turn on Send Unencrypted there.",
            zh: "Lumigram 读不出这个聊天的密钥，所以没有发送。请到对方资料页重新设置加密，或在那里打开“发送时不加密”。"
        )
    }
    var plainTextRefused: String {
        self.text(
            "Not sent. In an encrypted chat only the message field encrypts; captions and text sent from other places can't be encrypted yet. Type it as a message instead.",
            zh: "没有发送。加密聊天里只有输入框的文字会加密，说明文字和从其他地方发出的文字暂时还不能加密。请把它作为消息输入。"
        )
    }
    var mediaNotEncrypted: String {
        self.text(
            "Photos, files and voice messages aren't encrypted yet. Send this unencrypted?",
            zh: "照片、文件和语音消息暂时还不能加密。要不加密发送吗？"
        )
    }
    var mediaRefused: String {
        self.text(
            "Not sent: photos and files to an encrypted chat can only be sent from inside the chat, where Lumigram asks first.",
            zh: "没有发送：发到加密聊天的照片和文件只能在聊天里发送，Lumigram 会先问你。"
        )
    }
    var replyNotSent: String { self.text("Reply not sent", zh: "回复没有发出") }
    var encryptionPausedAlert: String {
        self.text(
            "Their encryption key changed, so nothing was sent. Check the new key in their profile, or turn on Send Unencrypted there.",
            zh: "对方的加密密钥变了，所以没有发送。请到对方资料页查看新密钥，或在那里打开“发送时不加密”。"
        )
    }
}
