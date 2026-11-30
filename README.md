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

Lumigram can encrypt one-to-one chats with OpenPGP, so Telegram's servers carry messages they can't read. It is off until you turn on Encrypt One-to-One Chats under Encrypted Messages in Settings > Lumigram.

- Turning it on creates a key for that Telegram account, the Ed25519 kind GnuPG makes. To use a key you already have, open Your Key and import it from a file or the clipboard. Lumigram asks for its passphrase once.
- To start in a chat, open the person's profile, tap Encryption, then Turn On. That sends your public key to the chat as an ordinary message. If they use Lumigram with encrypted messages on, their app adds your key and sends theirs with their first encrypted message. Someone on another app can import your key into any OpenPGP app and send theirs back.
- Once both keys are known you type as usual. The message field says Encrypted message, and messages you receive open in the chat with 🔒 by the time. ⚠️ means a message decrypted but isn't signed with their key.
- The first key someone sends is trusted. If a different key arrives later, Lumigram doesn't switch to it. It stops encrypting in that chat until you look at the new key. To be sure a key is really theirs, compare the 60-digit code on the Encryption screen with the one on their phone, in person or on a call.
- Your key stays in the Keychain. Sync with iCloud Keychain (on) brings it to your other Apple devices on the same Apple ID. Export Private Key asks for Face ID or your passcode and a new passphrase, and saves a file GnuPG can import.

In an encrypted chat Lumigram also keeps your draft on the phone instead of Telegram's cloud, fetches no link previews while you type, encrypts replies typed into a notification, and turns off quoting part of a message, since each of these would send the text to Telegram.

What it can't do:

- Only text is encrypted. Photos, videos, files, voice messages and captions go out as usual. Formatting and custom emoji are dropped, and a long message is sent in several parts.
- Telegram still sees who you talk to, when, and how much.
- Telegram's search can't find encrypted messages, and notifications say "🔒 Encrypted message".
- Telegram Desktop, the web and other apps show the encrypted text as a block of letters.
- Encrypted messages can't be edited, and a forwarded one stays readable only by the two of you.
- There is no forward secrecy. Anyone who gets your key later can read the old messages, and if you lose your key, they can't be read again. Export it or keep iCloud sync on.
- Groups and channels aren't encrypted, and it doesn't protect anything from someone holding your unlocked phone.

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
| Video Messages Start with Rear Camera | Off |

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
