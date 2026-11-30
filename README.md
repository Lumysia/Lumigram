# Lumigram

Lumigram is an unofficial Telegram app for iPhone and iPad. It is Telegram's own iOS app with a short list of changes on top, so it looks and works like the Telegram you know. Your account and chats are the same, and you sign in with your usual phone number.

The changes are mostly about privacy. Lumigram doesn't send Telegram usage statistics, has no analytics from anyone else, and runs no servers of its own, so the people who make it receive nothing from your phone. It has no accounts and no purchases. Almost everything it adds can be switched on or off in one place, Settings > Lumigram.

Telegram's servers still handle your account, contacts and messages, as they do for every Telegram app, and Lumigram can't change that. What it removes is the extra usage reporting. The only third-party code that contacts its own servers is Google's reCAPTCHA check at sign-in, which Telegram asks for. The official app does the same.

## Privacy

These live under Privacy in Settings > Lumigram. They are all on by default except link previews.

| Option | Default | What it does |
|---|---|---|
| Hide Chats in App Switcher | On | A blurred cover replaces your chats in the app switcher, with or without a passcode. |
| Keep Chats Out of Siri and Spotlight | On | Chats and contacts aren't offered to Siri suggestions or the share sheet. Spotlight forgets them when the app restarts. |
| Remove Tracking from Links | On | Strips `utm_source`, `fbclid`, YouTube's `si` and similar parameters from links you send or open. Telegram's own links are left alone. |
| Remove Location from Photo Files | On | A JPEG or HEIC photo sent as a file loses its location and camera details. JPEG also loses its capture time. Videos are not touched. |
| Link Previews | Off | With previews off, links you send don't get a preview card, and nothing is fetched for them. |
| Ask Before Calling | On | Asks "Start a voice call?" or "Start a video call?" before dialing, so a stray tap doesn't ring someone. |
| Privacy Checkup | | A page listing who can see your phone number, last seen, profile photo, bio, birthday, forwards, calls, calls peer-to-peer and group invitations, next to the audience Lumigram suggests. A check mark means you're already there. Tapping a row opens Telegram's own setting to change it. |

One thing has no switch, because it is always off: Lumigram doesn't send Telegram app-usage events, network statistics, diagnostic logs, how long you read channel posts, or what music you listen to. The official app does send these.

## Encrypted messages

Lumigram can encrypt one-to-one chats and small groups with OpenPGP, so Telegram's servers carry messages they can't read. Nothing is encrypted until you turn it on in a chat; there is no setting to switch on first.

- The first time you turn encryption on in a chat, Lumigram creates a key for that Telegram account in the same step, the Ed25519 kind GnuPG makes. To use a key you already have, import it first under Your Key in Settings > Lumigram > Encrypted Messages, from a file or the clipboard; Lumigram asks for its passphrase once. If iCloud Keychain sync is on and this device has no key yet, the confirmation says to wait instead if you already use encrypted messages on another device, since that key may still be on its way.
- To start in a chat, open the person's profile, tap Encryption, then Turn On. Lumigram shows the name your key carries (only its primary user ID is shared) and, once you agree, sends your public key to the chat as an ordinary message. If they use Lumigram, your key shows up for them as an offer: they hold it and choose Turn On Encryption, or use their profile's Encryption screen, and their key comes back to you. Nothing is encrypted and no key is sent until each of you agrees. Someone on another app can import your key into any OpenPGP app and send theirs back. Bots work the same way when the bot itself sends its key in its chat. Saved Messages can be encrypted too, to your own key, with no key message.
- Once both keys are known you type as usual. The message field says Encrypted message, and messages you receive open in the chat with a small lock by the time, in the same colour as the time. A warning triangle in its place means a message decrypted but isn't signed with their key, or was signed by them for someone else and sent on to you. Encryption Info in the message menu says which.
- The first key someone sends is trusted. If a different key arrives later, Lumigram doesn't switch to it. It stops encrypting in that chat until you choose Use New Key or Keep Current Key. Key messages count in the order they were sent, not the order you scroll past them. Forget Their Key turns encryption off there, and the keys it knew are never trusted again on their own. To be sure a key is really theirs, compare the 60-digit code on the Encryption screen with the one on their phone, in person or on a call.
- Photos, videos, voice and round messages, files, stickers and GIFs are encrypted too, with their caption, and show up in the chat as usual. Other apps see a file named encrypted.pgp that GnuPG opens. Locations and contacts are sent as encrypted text; live locations can't be encrypted. To send one thing unencrypted anyway, long-press Send and choose Send Without Encrypting.
- A group of up to eleven people can be encrypted when everyone has shared a key in it: each member turns it on in the group's Encryption screen, which sends their key there. While someone has no key, nothing is sent and the screen lists who. Someone joining stops it the same way until they share theirs.
- Content that is already OpenPGP is left as it is: a pasted encrypted message is sent unchanged, a `.pgp`, `.gpg` or `.asc` file is sent as a file (and offers Decrypt when it's for you), a message encrypted for someone else says so, and a signed message shows a signature mark once the signature checks out. A public key pasted into a chat is never used on its own; Add This Key in its menu adds it after you confirm.
- Your key stays in the Keychain. Sync with iCloud Keychain (on by default) brings it to your other Apple devices on the same Apple ID; turning it off asks first, because it removes the key from your other devices too. Importing or creating a new key keeps the old one for reading older messages, and your next key message is signed with the old key, so your contacts' Lumigram switches to the new one without a warning. A second device with the same key works without anything to set up. Export Private Key asks for Face ID or your passcode and a new passphrase of at least 12 characters, and saves a file GnuPG can import.
- If your key expires or goes missing, encrypted chats stop sending and say why; nothing goes out unencrypted. Messages already sent to an expired key still open.

In an encrypted chat Lumigram also keeps your draft on the phone instead of Telegram's cloud, fetches no link previews while you type, encrypts replies typed into a notification (or tells you in a notification when it couldn't), and turns off quoting, translating and sharing selected text, since each of these would send the text to Telegram. Copying selected text puts it on this device's clipboard only, for two minutes.

What it can't do:

- The share extension and Siri can't encrypt, so they send nothing to an encrypted chat. Polls, dice, games and live locations can't be encrypted. Formatting and custom emoji are dropped, and a long message is sent in several parts.
- Media is decrypted when it arrives (up to 50 MB; larger files on tap) and kept on this device. Clearing Telegram's cache means it is decrypted again.
- Telegram still sees who you talk to, when, and how much.
- Lumigram's signatures name the recipients, so a message can't be passed on to someone else as if written to them. Someone with access to the chat could still resend an older message of theirs in the same chat, and GnuPG doesn't name recipients, so its messages can't say who they were written for.
- Notifications show the decrypted text, following iOS's Show Previews like any other chat (and only when Telegram's own message previews are on). Turn off Show Text in Notifications under Encrypted Messages to see "🔒 Encrypted message" instead.
- Telegram's search can't find encrypted messages. Search Encrypted Messages (off by default) keeps an encrypted index on this device of the messages it has decrypted; turning it off deletes the index.
- Telegram Desktop, the web and other apps show the encrypted text as a block of letters.
- Encrypted messages can't be edited, and a forwarded one stays readable only by the two of you.
- There is no forward secrecy. Anyone who gets your key later can read the old messages, and if you lose your key, they can't be read again. Export it or keep iCloud sync on.
- Logging out removes the list of keys you had from other people. Your own key stays in the Keychain so old messages open again when you log back in; remove it in Your Key first if you don't want that.
- Channels and large groups aren't encrypted, and it doesn't protect anything from someone holding your unlocked phone.

## Chats

| Option | Default |
|---|---|
| Seconds in Message Times | Off |
| Send with Return Key | Off |
| Deletion Animation | On |
| AI Button in Message Field | On (the button shows, as in Telegram) |
| Hide Reactions | Off |
| Swipe Up to Next Channel | On |
| Hide Bottom Bar in Channels | Off |
| Rear Camera for Video Messages | Off |

Under Chat List, Hide Stories (off) removes the stories bar from the chat list and the swipe to the story camera. It applies after the app restarts.

## Profiles

User Info (on) adds to a profile the user's ID, data center, whether you are mutual contacts, and a registration month. The month is an estimate your phone works out from the ID, because Telegram doesn't publish it.

## Notifications

| Option | Default |
|---|---|
| Silent Pinned Message Alerts | Off |
| Silent Mention and Reply Alerts | Off |

When on, these alerts still show but make no sound. Mentions and replies count even in muted chats.

## Speed

Upload and Download Speed is Off, Medium or Maximum, and starts at Off. It moves files in bigger parts, several at a time. That's harder on Telegram's servers, so turn it up when you need it.

## Also different

- Chats are translated on the device with Apple's Translation framework (iOS 18 or later), and voice messages are transcribed with Apple's speech recognition, without Premium. Where Apple doesn't support a language on the device, its speech recognition may use Apple's servers. Accounts with Premium keep Telegram's own translation and transcription.
- Its own name, intro and nine alternate app icons. The badge in the app follows the icon you pick.
- Passkeys use Lumigram's own domain, since the official one is reserved for Telegram's app. Whether Telegram's servers accept that for passkey sign-in hasn't been confirmed yet.
- Lumigram's own settings text is in English and Chinese. Other languages show it in English.

## What it doesn't do

Lumigram follows Telegram's rules for apps that use its API, so some popular features of other clients are missing on purpose:

- No ghost mode and no hiding that you read messages.
- It doesn't keep self-destructing media or let you save what's deleted.
- It doesn't remove sponsored messages.
- It doesn't unlock Premium features.

Most features that would need deep changes inside Telegram's code are also left out, because they make it harder to follow Telegram's releases. It doesn't try to match other clients feature for feature.

## Getting it

There is no public TestFlight or App Store listing yet, so there is nothing to download from either. You can build it yourself from this repository on a Mac with Xcode, using your own Telegram API id. The steps are in [docs/lumigram-development.md](docs/lumigram-development.md).

Lumigram follows Telegram's releases: one Lumigram version for each App Store version of Telegram, usually within a couple of days after Telegram publishes its source.

Bugs and questions go in [GitHub issues](https://github.com/Lumysia/Lumigram/issues).

## For developers

Build steps, how the changes replay onto each Telegram release, CI, and how to add a setting are in [docs/lumigram-development.md](docs/lumigram-development.md). The code Lumigram adds is in [Lumigram/](Lumigram/).

## License

Telegram for iOS is licensed under the GNU General Public License v2.0 or later, and so is Lumigram. See [LICENSE](LICENSE). Nearly all of the code is the Telegram developers' work. Bundled third-party libraries keep their own licenses.

The link cleaning rules (`Lumigram/LumigramUI/Sources/LumigramLinkRules.swift`) come from [ClearURLs](https://github.com/ClearURLs/Rules), licensed under the GNU LGPL v3. Its license text is in `Lumigram/LumigramUI/LICENSE-ClearURLs`. The LGPL v3 allows combining them with GPL v3 code, so a Lumigram build, which contains both, is distributed under the GPL v3 option of "v2 or later".
