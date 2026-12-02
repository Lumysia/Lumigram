// English
extension Table {
    static let en: [Key: String] = [
        // Settings page (rows are list rows next to a switch; headers are section headers; footers are one short sentence under a section)
        .chatsHeader: "Chats",
        // Switch: show seconds in the time on each message.
        .secondsInTimestamps: "Seconds in Message Times",
        .sendWithReturn: "Send with Return Key",
        // Switch: the animation when messages are deleted.
        .deletionEffect: "Deletion Animation",
        .hideReactions: "Hide Reactions",
        .nextChannelSwipe: "Swipe Up to Next Channel",
        .hideChannelBar: "Hide Bottom Bar in Channels",
        .roundVideoRearCamera: "Rear Camera for Video Messages",
        .forwardWithoutNames: "Forward Without Sender Names",
        .forwardDates: "Original Date on Forwards",
        // Message context menu item. {chat} is Telegram's own name for Saved Messages in this language.
        .forwardToSaved: "Forward to {chat}",
        .jumpToFirstMessage: "Jump to First Message",
        // Switch: Telegram's AI button inside the message input field.
        .aiButton: "AI Button in Message Field",
        // Section header.
        .chatListHeader: "Chat List",
        .hideStories: "Hide Stories",
        .appliesAfterRestart: "Applies after the app restarts.",
        .profilesHeader: "Profiles",
        .showUserInfo: "User Info",
        .showUserInfoFooter: "Adds ID, data center and an estimated sign-up month to profiles.",
        // Label for the numeric user ID on a profile; usually stays "ID".
        .userId: "ID",
        // Profile row label, followed by e.g. "DC 4".
        .dataCenter: "Data Center",
        // Profile row label, followed by an estimated month and year.
        .registered: "Registered",
        .mutualContact: "Mutual Contact",
        .notificationsHeader: "Notifications",
        .silentPinnedNotifications: "Silent Pinned Message Alerts",
        .silentMentionNotifications: "Silent Mention and Reply Alerts",
        .notificationsFooter: "These still arrive, just without sound.",
        .privacyHeader: "Privacy",
        .hideInAppSwitcher: "Hide Chats in App Switcher",
        .keepChatsOutOfSiri: "Keep Chats Out of Siri and Spotlight",
        .cleanLinks: "Remove Tracking from Links",
        .stripFileMetadata: "Remove Location from Photo Files",
        .privacyCheckup: "Privacy Checkup",
        // Keep the ✓ symbol.
        .privacyCheckupFooter: "✓ means it already matches the suggestion. Tap a row to change it.",
        // Row title in Privacy Checkup (Telegram's link preview setting).
        .linkPreviews: "Link Previews",
        // Switch.
        .confirmCalls: "Ask Before Calling",
        .confirmCall: "Start a voice call?",
        .confirmVideoCall: "Start a video call?",
        // Button that starts a call in the confirmation alert.
        .call: "Call",
        .speedBoostHeader: "Upload and Download Speed",
        // Option in "Upload and Download Speed".
        .speedOff: "Off",
        // Option.
        .speedMedium: "Medium",
        // Option.
        .speedMaximum: "Maximum",
        .speedBoostFooter: "Higher speeds put more load on Telegram's servers.",
        .settingsSync: "Sync Settings with iCloud",
        .settingsSyncFooter: "Keeps these settings the same on your devices with this Apple ID.",
        .aboutHeader: "About",
        .sourceCode: "Source Code",
        .aboutFooter: "An unofficial app built on the Telegram API, free software under the GNU GPL.",

        // Per-chat privacy screen (switch rows and footers)
        .invisibleInk: "Invisible Ink",
        .invisibleInkFooter: "Messages stay blurred until you tap them.",
        .hidePreviews: "Hide Previews",
        .hidePreviewsFooter: "Notifications and the chat list say only “New message”.",

        // On-device AI (Apple Intelligence): settings row, chat-list menu, summary sheet, reply suggestions
        .onDeviceAI: "On-Device AI",
        .onDeviceAIFooter: "Summaries and reply ideas from Apple Intelligence, made on this device.",
        // Sheet title for an AI summary of unread messages.
        .summary: "Summary",
        .summarizing: "Summarizing…",
        // Progress, e.g. "Summarizing… (2/3)".
        .summarizingStep: "Summarizing… ({step}/{steps})",
        .nothingToSummarize: "No unread messages on this device.",
        .aiNotReady: "Apple Intelligence isn't ready yet. Check that it's on in Settings and its model has finished downloading, then try again.",
        .aiNotReadyShort: "Apple Intelligence isn't ready yet",
        .aiUnsupportedLanguage: "Apple Intelligence doesn't support this language yet.",
        .aiBusy: "Apple Intelligence is busy. Try again in a moment.",
        .summaryDeclined: "Apple Intelligence wouldn't summarize these messages.",
        .summaryTimedOut: "This took too long. Try again later.",
        .summaryFailed: "Couldn't summarize this chat.",
        .summaryFooter: "Made on this device. It can be wrong.",
        // Button.
        .markAsRead: "Mark as Read",
        .suggestReplies: "Suggest Replies",
        // Shown while AI reply suggestions are generated.
        .writingReplies: "Writing…",
        .noReplies: "No suggestions",

        // Encrypted messages (OpenPGP): settings rows, Your Key screen, key import/export
        .encryptionHeader: "Encrypted Messages",
        .encryptionFooter: "Chats you turn on are readable only by you and them.",
        .yourKey: "Your Key",
        .contactsKeys: "Contacts' Keys",
        // OpenPGP key fingerprint.
        .fingerprint: "Fingerprint",
        // Row label: the name in the key (user ID).
        .keyName: "Name",
        .createKey: "Create Key",
        .sharePublicKey: "Share Public Key",
        .exportPrivateKey: "Export Private Key…",
        .syncWithICloud: "Sync with iCloud Keychain",
        .syncOffConfirm: "This also removes the key from your other devices.",
        // Button in a confirmation.
        .turnOff: "Turn Off",
        .syncFailed: "Couldn't move the key. Try again later.",
        // Row label.
        .keyStatus: "Status",
        .keyExpired: "Expired: encrypted chats can't send",
        .keyUnusable: "Can't be used: encrypted chats can't send",
        .keyExpiredFooter: "Old messages still open. Create or import a new key to send.",
        // Row text. Label-and-colon form so the number needs no plural agreement.
        .olderKeys: "Earlier keys: {count}, kept to read older messages",
        .createKeyFailed: "Couldn't create your key. Try again.",
        .syncFooter: "Keeps your key and your chats' encryption on your other Apple devices.",
        .useOwnKeyHeader: "Use Your Own Key",
        .importFromFile: "Import from File…",
        .importFromClipboard: "Paste from Clipboard",
        .importFooter: "An OpenPGP secret key, such as one exported from GnuPG.",
        .removeKey: "Remove Key…",
        .removeKeyConfirm: "Messages encrypted to this key can't be read here again.",
        // Destructive button.
        .remove: "Remove",
        .exportFirst: "Export First",
        .replaceKeyConfirm: "Use this key from now on? Your current key stays for older messages.",
        // Button.
        .replace: "Replace",
        .passphraseForImport: "Enter the key's passphrase.",
        .passphraseForExport: "Choose a passphrase for the file.",
        // Text field placeholder.
        .passphrase: "Passphrase",
        // Text field placeholder.
        .passphraseAgain: "Repeat passphrase",
        .passphrasesDiffer: "The passphrases don't match.",
        .passphraseTooShort: "Use at least 12 characters.",
        // Reason shown by Face ID / passcode prompt.
        .unlockToExport: "Export your private encryption key",
        // Alert; {name} is the key's user ID.
        .keyImported: "Key imported: “{name}”.",
        // Button, use Telegram's word for Cancel.
        .cancel: "Cancel",
        // Button, use Telegram's word for OK.
        .ok: "OK",
        // Alert after importing a secret key.
        .importWrongPassphrase: "The passphrase is wrong.",
        // Alert after importing a secret key.
        .importNotSecretKey: "This isn't an OpenPGP secret key.",
        // Alert after importing a secret key.
        .importMultipleKeys: "The file holds more than one key. Export just one.",
        // Alert after importing a secret key.
        .importNoEncryptionKey: "This key has no usable encryption subkey.",
        // Alert after importing a secret key.
        .importNoSigningKey: "This key can't sign messages.",
        // Alert after importing a secret key.
        .importExpired: "This key has expired.",
        // Alert after importing a secret key.
        .importRevoked: "This key has been revoked.",
        // Alert after importing a secret key.
        .importWeakHash: "This key's signatures use SHA-1, which is no longer safe. Renew its expiry in GnuPG, which signs it again, then import it again.",
        // Alert after importing a secret key.
        .importFailed: "The key couldn't be imported.",

        // Encrypted messages: a chat's Encryption screen in its profile, alerts and confirmations
        // Row/screen title in a chat profile, also used as alert title.
        .encryption: "Encryption",
        // Button.
        .turnOn: "Turn On",
        .keyChangedToast: "Their encryption key changed.",
        // Chat bubble text for my own key message; keep 🔑.
        .keyShared: "🔑 Key shared",
        // Chat bubble text for the partner's key message; keep 🔑.
        .theirKey: "🔑 Their key",
        .theirKeyVerified: "🔑 Their key · verified",
        // Button: sends my key to invite the partner to encrypt.
        .invite: "Invite",
        .inviteConfirm: "Send your key to invite them to encrypt?",
        .createKeyAndInvite: "Create your key and send it to invite them?",
        .createKeyAndEncrypt: "Create your key and encrypt this chat?",
        .createKeyForOwnChat: "Create your key and encrypt Saved Messages?",
        .waitForSyncedKey: "Using one on another device? Wait for it to sync.",
        .encryptThisChat: "Encrypt This Chat",
        // Collapsed section header.
        .advanced: "Advanced",
        // Row title opening the list of keys.
        .keyDetails: "Keys",
        // Destructive button: delete their key.
        .forget: "Forget",
        .forgetConfirm: "Forget their key and turn encryption off here?",
        .resetEncryption: "Reset Encryption",
        .resetConfirm: "This deletes all keys and encryption data here and on your devices that sync with iCloud Keychain, and old encrypted messages won't open.",
        // Destructive button.
        .reset: "Reset",
        .resetIncomplete: "Some keys couldn't be deleted. Unlock the phone and try again.",
        // Lowercase fragment shown after a person's name and " · " in a member list.
        .pausedNotTrusted: "trust their key to send",
        // Lowercase fragment after " · ".
        .pausedKeysUnreadable: "keys couldn't be read",
        // Lowercase fragment after " · ".
        .pausedOwnKey: "check your key",
        // Lowercase fragment after " · ".
        .pausedNoReaders: "nobody here can read it yet",
        .sendKeyAgain: "Send My Key Again",
        .keyChangedHeader: "Their Key Changed",
        .keyChangedFooter: "Ask them in person or on a call whether they changed it: someone may have taken over their account.",
        .keyChangedVerifiedFooter: "You had verified their old key. Compare the new fingerprint with them before using it.",
        .newFingerprint: "New fingerprint",
        .useNewKey: "Use New Key",
        .keepCurrentKey: "Keep Current Key",
        .keyRejectedHeader: "A Key You Didn't Accept",
        .keyRejectedFooter: "You turned this key down before. Compare the fingerprint with them first.",
        .useThisKey: "Use This Key",
        // Button / title.
        .compareNumbers: "Compare Numbers",
        .verifyFooter: "Read them out in person or on a call; their phone shows the same.",
        .theirFingerprint: "Their fingerprint",
        .yourFingerprint: "Your fingerprint",
        .markVerified: "Mark as Verified",
        .unmarkVerified: "Remove Verification",
        .forgetTheirKey: "Forget Their Key",
        .forgetFooter: "Their keys won't be trusted again without asking you.",
        .noContactsKeys: "No keys yet. Open a chat's profile and turn encryption on.",
        // Short status label.
        .verified: "Verified",
        // Short status label.
        .unverified: "Not verified",
        // Short status label next to a contact's key.
        .keyChanged: "Key changed",

        // Encrypted messages: bubbles in the chat, the message menu, Encryption Info lines
        // Sent inside a chat message to the other person together with my public key.
        .keyMessageIntro: "🔑 My OpenPGP key for encrypted messages. Any OpenPGP app can use it.",
        .keyRejectedBubble: "🔑 A key you didn't accept",
        .keyChangedBubble: "⚠️ Their key changed",
        // Chat bubble label; keep 🔑.
        .oldKey: "🔑 Their earlier key",
        // Message context menu item.
        .copyDecrypted: "Copy Decrypted Text",
        // Message context menu item and sheet title.
        .encryptionInfo: "Encryption Info",
        .signedByPartner: "Signed by them, to you.",
        .signedByPartnerUnaddressed: "Signed by them; it doesn't say who it was for.",
        // Signature status line in Encryption Info.
        .readdressed: "Signed by them, but written for someone else.",
        .signedByYou: "Signed by you.",
        .signedByNewKey: "Signed by their new key, which you haven't accepted.",
        .notSigned: "Not signed, so anyone could have written it.",
        .signedByUntrusted: "Signed by their key, which you haven't trusted yet.",
        .signedByOther: "Signed by a key you don't have for them.",
        .signedByForwardAuthor: "Forwarded, signed by the person it's from.",
        .forwardUnchecked: "Forwarded or copied, so who wrote it can't be checked.",
        .badSignature: "The signature doesn't match. Don't trust it.",
        // Shown in place of a message that could not be decrypted.
        .decryptNotForUs: "Not encrypted to your key, so it can't be read here.",
        // Shown in place of a message that could not be decrypted.
        .decryptChanged: "This message was changed after it was encrypted, so it isn't shown.",
        // Shown in place of a message that could not be decrypted.
        .decryptNoKey: "You don't have a key on this device yet.",
        // Shown in place of a message that could not be decrypted.
        .decryptUnsupported: "This message is built in a way Lumigram doesn't open, so it isn't shown.",
        // Shown in place of a message that could not be decrypted.
        .decryptFailed: "This message couldn't be decrypted.",
        .cantEncrypt: "Couldn't encrypt the message, so nothing was sent.",
        .theirKeyExpiredAlert: "Not sent: their key has expired or was revoked.",
        .ownKeyMissingAlert: "Not sent: your key isn't on this device. Import it in Your Key, or turn encryption on again to create one.",
        .ownKeyExpiredAlert: "Not sent: your key has expired. Replace it in Your Key.",
        .ownKeyUnusableAlert: "Not sent: your key can't be used. Check it in Your Key.",
        .keysLostAlert: "Not sent: this chat's keys couldn't be read. Set encryption up again in their profile.",
        // Notification-reply failure title.
        .replyNotSent: "Reply not sent",
        .encryptionPausedAlert: "Not sent: their key changed. Check it in their profile.",

        // Encrypted messages: groups, media, search, strict mode, verification (QR, emoji, numbers)
        .encryptedForSomeoneElse: "Encrypted for someone else",
        .membersWithoutKeysAlert: "Not sent: no one here has shared a key yet.",
        .groupUnavailableAlert: "Not sent: this group's members aren't known yet, or it has too many.",
        .contentRefused: "Not sent: this kind of message can't be encrypted.",
        .liveLocationRefused: "Live locations can't be encrypted.",
        .cantEncryptThis: "This can't be encrypted. Long-press Send to send it without encrypting.",
        .fileTooLarge: "Not sent: the file is too large.",
        // Button on an encrypted file bubble.
        .decryptFile: "Decrypt",
        .decrypting: "Decrypting…",
        .addThisKey: "Add This Key",
        // Alert; {name} is the key's user ID.
        .addKeyConfirm: "Use “{name}” as their key?",
        // Button.
        .add: "Add",
        .sendWithoutEncryptingConfirm: "Send this one message unencrypted?",
        // Button, use Telegram's word for Send.
        .send: "Send",
        .notificationText: "Show Text in Notifications",
        .encryptionOptionsFooter: "Search keeps an encrypted index on this device.",
        .searchEncrypted: "Search Encrypted Messages",
        // Search field placeholder, use Telegram's word.
        .searchPlaceholder: "Search",
        .searchIsOff: "Turn on search in Lumigram settings first.",
        .searchNoResults: "No results",
        .strictDefault: "Strict Mode for New Chats",
        .strictMode: "Strict Mode",
        .strictFooter: "Only keys you trust get your messages.",
        // Button.
        .trust: "Trust",
        .keepPreviousKey: "Keep Previous Key",
        // Button.
        .verify: "Verify",
        // Status line: their new key replaced their old one.
        .tookOverFrom: "Replaced Their Key",
        .keyRevokedBubble: "⚠️ Their key was revoked",
        // Section header: members who can read.
        .canReadHeader: "Can Read",
        // Section header: members who can't read.
        .cantReadHeader: "Can't Read",
        // Toast; {names} is one or more names.
        .cantReadToast: "{names} can't read this.",
        // Toast; {names} is one or more names.
        .sharedKeyToast: "{names} shared a key.",
        // Line in Encryption Info; {names} is a comma-separated list of names.
        .encryptedTo: "Encrypted to {names}.",
        // Follows the "Encrypted to" line; {names} list of people it was not encrypted to.
        .notEncryptedTo: "Not to {names}.",
        // Lowercase "you" used inside a comma-separated list of names (e.g. after "Encrypted to"). Use the form that fits in such a list.
        .you: "you",
        .youVerifiedThem: "✅ You verified their key.",
        .theyVerifiedYou: "✅ They verified your key.",
        .theyVerifiedYouAsk: "✅ They verified your key. Verify theirs too?",
        // Button / title.
        .compareEmoji: "Compare Emoji",
        // Button after comparing emoji.
        .theyMatch: "They Match",
        // Button.
        .theyDontMatch: "They Don't Match",
        .sasWaiting: "Waiting for them…",
        .sasCompare: "Do they see the same emoji, in the same order?",
        .sasWaitingForThem: "Waiting for them to confirm…",
        .sasRequested: "🔐 Wants to compare emoji to verify keys",
        .sasStarted: "🔐 You asked to compare emoji",
        .sasRunning: "🔐 Comparing emoji…",
        .sasConfirmed: "🔐 Emoji confirmed",
        .sasStopped: "🔐 Emoji comparison stopped",
        .scanTellsThem: "After a scan, they can verify you with one tap.",
        // Button: scan the other person's QR code to verify keys.
        .scanQrCode: "Scan QR Code",
        // Title.
        .qrCode: "QR Code",
        .letThemScan: "Let them scan this.",
        .scanTheirCode: "Scan Their Code",
        .scanTheirQrCode: "Scan the QR code on their phone.",
        .codesMatch: "They match. Verified.",
        .codesDiffer: "They don't match. Don't mark it verified.",
        // Button: make a new key.
        .rotateKey: "Rotate My Key",
        // Button: make a new key because the old one leaked.
        .rotateKeyLeaked: "My Old Key Leaked",
        .groupKeyConfirm: "Send your key to this group to encrypt it?",
        .notEncryptedYet: "Not encrypted yet: waiting for their key.",
        .rotateKeyConfirm: "Make a new key? Older messages stay readable.",
        // Footer line for a post-quantum (ML-KEM hybrid) key.
        .quantumSafe: "Quantum-safe encryption.",
        // Item in the long-press menu of the Send button.
        .sendEncrypted: "Send Encrypted",
        .sentAsGroupRefused: "Not sent: encrypted messages can't be sent as the group or a channel.",
        // Alert. {count} is a number around 200; prefer wording that needs no plural agreement with it.
        .groupTooLarge: "Groups up to {count} members can be encrypted.",

        // Texts Telegram's own screens show: chat list, notifications, reply previews, share sheet, lock button
        // Shown in chat list, notifications and reply previews in place of an encrypted message (no emoji, sentence case).
        .encryptedMessage: "Encrypted message",
        // Preview text for a message that carries a public key.
        .encryptionKey: "Encryption key",
        // File name shown in file lists for an encrypted file not decrypted yet.
        .encryptedFile: "Encrypted file",
        // Alert in the system share sheet when sharing into an encrypted chat.
        .shareNotEncrypted: "This chat is encrypted. Open Lumigram to send it encrypted.",
        // Button in that alert and long-press menu item of Send.
        .sendWithoutEncrypting: "Send Without Encryption",
        // Lowercase fragment shown after " · " or ", " in status lines (e.g. "Encrypted, their key changed").
        .theirKeyChanged: "their key changed",
        // State of the lock button and accessibility label.
        .lockEncrypted: "Encrypted",
        // State.
        .lockNotEncrypted: "Not encrypted",
        // State: waiting for the other person's key.
        .lockWaiting: "Waiting for their key",
        // Use Telegram's word for a photo message preview.
        .mediaPhoto: "Photo",
        // Telegram's word for video.
        .mediaVideo: "Video",
        // Telegram's word for a round video message.
        .mediaRound: "Video Message",
        // Telegram's word for a voice message.
        .mediaVoice: "Voice Message",
        // Telegram's word for an audio file / music.
        .mediaAudio: "Audio",
        // Telegram's word for sticker.
        .mediaSticker: "Sticker",
        // Telegram's word for a file.
        .mediaFile: "File",
        // Shown in notifications and chat list when previews are hidden.
        .newMessage: "New message",
        // Chat-list long-press menu item.
        .summarizeUnread: "Summarize Unread",

        // Emoji names for key verification, shown under the emoji (· separated)
        // Name of the emoji 🐶 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiDog: "Dog",
        // Name of the emoji 🐱 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiCat: "Cat",
        // Name of the emoji 🦁 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiLion: "Lion",
        // Name of the emoji 🐎 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiHorse: "Horse",
        // Name of the emoji 🦄 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiUnicorn: "Unicorn",
        // Name of the emoji 🐷 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPig: "Pig",
        // Name of the emoji 🐘 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiElephant: "Elephant",
        // Name of the emoji 🐰 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiRabbit: "Rabbit",
        // Name of the emoji 🐼 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPanda: "Panda",
        // Name of the emoji 🐓 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiRooster: "Rooster",
        // Name of the emoji 🐧 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPenguin: "Penguin",
        // Name of the emoji 🐢 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiTurtle: "Turtle",
        // Name of the emoji 🐟 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiFish: "Fish",
        // Name of the emoji 🐙 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiOctopus: "Octopus",
        // Name of the emoji 🦋 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiButterfly: "Butterfly",
        // Name of the emoji 🌷 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiFlower: "Flower",
        // Name of the emoji 🌳 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiTree: "Tree",
        // Name of the emoji 🌵 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiCactus: "Cactus",
        // Name of the emoji 🍄 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiMushroom: "Mushroom",
        // Name of the emoji 🌏 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiGlobe: "Globe",
        // Name of the emoji 🌙 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiMoon: "Moon",
        // Name of the emoji ☁️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiCloud: "Cloud",
        // Name of the emoji 🔥 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiFire: "Fire",
        // Name of the emoji 🍌 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiBanana: "Banana",
        // Name of the emoji 🍎 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiApple: "Apple",
        // Name of the emoji 🍓 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiStrawberry: "Strawberry",
        // Name of the emoji 🌽 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiCorn: "Corn",
        // Name of the emoji 🍕 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPizza: "Pizza",
        // Name of the emoji 🎂 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiCake: "Cake",
        // Name of the emoji ❤️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiHeart: "Heart",
        // Name of the emoji 😀 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiSmiley: "Smiley",
        // Name of the emoji 🤖 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiRobot: "Robot",
        // Name of the emoji 🎩 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiHat: "Hat",
        // Name of the emoji 👓 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiGlasses: "Glasses",
        // Name of the emoji 🔧 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiSpanner: "Spanner",
        // Name of the emoji 🎅 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiSanta: "Santa",
        // Name of the emoji 👍 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiThumbsUp: "Thumbs Up",
        // Name of the emoji ☂️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiUmbrella: "Umbrella",
        // Name of the emoji ⌛ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiHourglass: "Hourglass",
        // Name of the emoji ⏰ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiClock: "Clock",
        // Name of the emoji 🎁 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiGift: "Gift",
        // Name of the emoji 💡 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiLightBulb: "Light Bulb",
        // Name of the emoji 📕 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiBook: "Book",
        // Name of the emoji ✏️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPencil: "Pencil",
        // Name of the emoji 📎 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPaperclip: "Paperclip",
        // Name of the emoji ✂️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiScissors: "Scissors",
        // Name of the emoji 🔒 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiLock: "Lock",
        // Name of the emoji 🔑 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiKey: "Key",
        // Name of the emoji 🔨 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiHammer: "Hammer",
        // Name of the emoji ☎️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiTelephone: "Telephone",
        // Name of the emoji 🏁 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiFlag: "Flag",
        // Name of the emoji 🚂 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiTrain: "Train",
        // Name of the emoji 🚲 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiBicycle: "Bicycle",
        // Name of the emoji ✈️ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiAeroplane: "Aeroplane",
        // Name of the emoji 🚀 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiRocket: "Rocket",
        // Name of the emoji 🏆 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiTrophy: "Trophy",
        // Name of the emoji ⚽ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiBall: "Ball",
        // Name of the emoji 🎸 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiGuitar: "Guitar",
        // Name of the emoji 🎺 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiTrumpet: "Trumpet",
        // Name of the emoji 🔔 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiBell: "Bell",
        // Name of the emoji ⚓ in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiAnchor: "Anchor",
        // Name of the emoji 🎧 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiHeadphones: "Headphones",
        // Name of the emoji 📁 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiFolder: "Folder",
        // Name of the emoji 📌 in emoji verification (Matrix SAS). Short noun, title case where the language capitalizes nouns in labels.
        .emojiPin: "Pin",
        // Backup screen
        // Settings row and screen title: encrypted backup of accounts, settings and encryption state.
        .backup: "Backup",
        .backUpNow: "Back Up Now",
        .autoBackup: "Automatic Backup",
        // Row: where backups go; its value is Saved Messages or Files (Apple's Files app).
        .backupSaveTo: "Save To",
        // Apple's Files app, by the name iOS gives it in this language.
        .backupFiles: "Files",
        .lastBackup: "Last Backup",
        // Footer under the backup rows.
        .backupFooter: "Encrypted with your key, which is never in the backup.",
        .restore: "Restore",
        .restoreFromFile: "Restore from File",
        // Switch on the restore screen: restore Lumigram's own settings.
        .restoreSettings: "Lumigram Settings",
        // Footer on the restore screen: a restored sign-in must not stay in use on the old device.
        .restoreFooter: "Delete Lumigram on the old device first: Telegram signs out a session used on two devices.",
        .backupSaved: "Backup saved.",
        .backupFailed: "Couldn't make the backup.",
        .restored: "Restored.",
        .restoreCantOpen: "None of your keys on this device opens this backup.",
        // Face ID / passcode prompt reason.
        .unlockToRestore: "Unlock to restore the backup",
    ]
}
