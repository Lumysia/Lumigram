import Foundation

extension LumigramStrings {
    var encryptionHeader: String { self.text("Encrypted Messages", zh: "加密消息") }
    var encryptedMessages: String { self.text("Encrypt One-to-One Chats", zh: "加密一对一聊天") }
    var encryptionFooter: String {
        self.text(
            "Messages in a one-to-one chat are encrypted with OpenPGP once you and the other person have exchanged keys, so only the two of you can read them; Telegram still sees who you talk to and when. Turning this on creates your key. Lumigram sends your public key in a chat when you turn encryption on there, or with your first encrypted message. Only text is encrypted: photos, files and voice messages are not. If you lose your key, encrypted messages can't be read again.",
            zh: "你和对方交换密钥后，一对一聊天里的消息会用 OpenPGP 加密，只有你们两人能读；Telegram 仍能看到你和谁、在什么时候聊天。打开后会为你创建密钥。你在某个聊天里打开加密时，或发出第一条加密消息时，Lumigram 会在那个聊天里发送你的公钥。只加密文字，照片、文件和语音消息不加密。密钥丢了，加密过的消息就再也读不了。"
        )
    }
    var yourKey: String { self.text("Your Key", zh: "我的密钥") }
    var contactsKeys: String { self.text("Contacts' Keys", zh: "联系人的密钥") }
    var noKeyYet: String { self.text("None", zh: "无") }

    // Your key
    var fingerprint: String { self.text("Fingerprint", zh: "指纹") }
    var keyName: String { self.text("Name", zh: "名称") }
    var keyAlgorithm: String { self.text("Type", zh: "类型") }
    var createKey: String { self.text("Create Key", zh: "创建密钥") }
    var sharePublicKey: String { self.text("Share Public Key", zh: "分享公钥") }
    var exportPrivateKey: String { self.text("Export Private Key…", zh: "导出私钥…") }
    var syncWithICloud: String { self.text("Sync with iCloud Keychain", zh: "通过 iCloud 钥匙串同步") }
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
    var unlockToExport: String { self.text("Export your private encryption key", zh: "导出你的加密私钥") }
    var keyImported: String { self.text("Key imported.", zh: "密钥已导入。") }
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
    var encryptionStatus: String { self.text("Status", zh: "状态") }
    var turnOn: String { self.text("Turn On", zh: "打开") }
    var turnOnFooter: String {
        self.text(
            "Sends your public key to this chat as a message. When the other person uses Lumigram with encrypted messages on, their app adds it and replies with theirs; people using other apps can import it into any OpenPGP app.",
            zh: "会把你的公钥作为一条消息发到这个聊天。对方用 Lumigram 并开着加密消息的话，会自动添加并回发他的公钥；用其他应用的人可以把它导入任何 OpenPGP 应用。"
        )
    }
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
    var keyChangedBubble: String {
        self.text("⚠️ Their encryption key changed. Open their profile to check it.", zh: "⚠️ 对方的加密密钥变了，请到资料页查看。")
    }
    var oldKey: String { self.text("🔑 Earlier encryption key", zh: "🔑 以前的加密密钥") }
    var ownKeyBubble: String { self.text("🔑 Your encryption key", zh: "🔑 我的加密密钥") }
    var copyDecrypted: String { self.text("Copy Decrypted Text", zh: "复制解密后的文字") }
    var encryptionInfo: String { self.text("Encryption Info", zh: "加密信息") }
    var signedByPartner: String {
        self.text("Decrypted. Signed with their key, so it really comes from them.", zh: "已解密。用对方的密钥签了名，确实是对方发的。")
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
        case "off":
            return self.text("Turn on Encrypted Messages in Lumigram settings to read it.", zh: "在 Lumigram 设置里打开加密消息才能读。")
        default:
            return self.text("This message couldn't be decrypted.", zh: "这条消息无法解密。")
        }
    }
    var cantEncrypt: String {
        self.text("Couldn't encrypt the message, so nothing was sent.", zh: "无法加密这条消息，所以没有发送。")
    }
    var encryptionPausedAlert: String {
        self.text(
            "Their encryption key changed, so nothing was sent. Check the new key in their profile, or turn on Send Unencrypted there.",
            zh: "对方的加密密钥变了，所以没有发送。请到对方资料页查看新密钥，或在那里打开“发送时不加密”。"
        )
    }
}
