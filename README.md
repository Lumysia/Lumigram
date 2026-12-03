# Lumigram

Lumigram is an unofficial Telegram app for iPhone and iPad. It is Telegram's own iOS app with a short list of changes on top, so it looks and works like the Telegram you know, with the same account and chats.

Most of the changes are about privacy. Lumigram sends no usage statistics, has no analytics and runs no servers of its own, so the people who make it receive nothing from your phone. Telegram's servers still handle your account and messages, as they do for every Telegram app. Everything Lumigram adds lives in Settings > Lumigram, and nearly all of it can be switched off.

## Privacy

On by default:

- Your chats are blurred in the app switcher.
- Chats and contacts stay out of Siri suggestions, Spotlight and the share sheet.
- Tracking parameters such as `utm_source` and `fbclid` are removed from links you send or open.
- Photos sent as files lose their location and camera details.
- Calls ask before they ring someone.

Link previews for links you send are off by default. Telegram's usage events, network statistics, diagnostic logs, read-time tracking and News activity reports (opens, views, reading time) are always off, with no switch. The one exception is News's "Don't show posts from…": it is your own choice, so it is sent (without any timing) for Telegram to apply it. Likes, Not Interested, interests and read marks in News go out as ordinary requests, as in the official app.

Privacy Checkup shows who can see your phone number, last seen, photo, bio and more, plus how long an unused account is kept before Telegram deletes it, each next to a suggested setting, and opens Telegram's own setting for each.

## Encrypted messages

Lumigram can encrypt a chat end to end with OpenPGP, so Telegram's servers carry messages they can't read. It works in one-to-one chats, groups of up to 200 people, bots and Saved Messages.

- Tap the round lock at the top of a chat. If you don't have their key yet, Lumigram sends yours, and the chat turns encrypted when theirs arrives. Your own key is created the first time, or you can import one you already have.
- Encrypted messages show a small lock by the time. Photos, videos, voice messages, files and stickers are encrypted too, and formatting and custom emoji arrive as sent.
- Hold Send to send a single message the other way: encrypted in a chat that isn't, or unencrypted in one that is.
- To make sure a key is really theirs, open Verify and scan their QR code, or compare emoji when you're apart.
- Keys include post-quantum encryption (ML-KEM-768 with X25519), and messages stay readable in GnuPG and other OpenPGP apps.
- Your key syncs to your other Apple devices through iCloud Keychain and can be exported.

Telegram still sees who you talk to and when. Encrypted messages can't be edited, and there is no forward secrecy, so keep your key safe. Everything else, including the limits, is in [docs/encryption.md](docs/encryption.md).

## Each chat's Privacy screen

Open it from the chat's profile, or by holding the lock.

- **Encryption**, with Verify and Strict Mode.
- **Invisible Ink** keeps messages, photos and videos blurred until you tap them.
- **Hide Previews** makes notifications and the chat list say only "New message".

## More

- **On-Device AI**, where Apple Intelligence is available: Summarize Unread for a chat with 10 or more unread messages, and Suggest Replies on a message. Apple's model runs on the phone and nothing is sent anywhere.
- **Translation** on the device with Apple's Translation framework, without Premium.
- **Forward to Saved Messages** in every message's menu.
- **User Info** on profiles: ID, data center, mutual contact, and an estimated registration month.
- **Nine app icons**, and Lumigram's own screens in every language Telegram offers.
- **Settings sync** to your other Apple devices through iCloud.
- **Encrypted backup** of your accounts, settings and encryption state to Saved Messages or Files, by hand or weekly. Only your own key opens it, and the key is never inside.

Switches in Settings > Lumigram, off unless marked:

- **Chats:** Seconds in Message Times, Send with Return Key, Deletion Animation (on), AI Button in Message Field (on), Hide Reactions, Swipe Up to Next Channel (on), Hide Bottom Bar in Channels, Rear Camera for Video Messages, Forward Without Sender Names, Original Date on Forwards, Jump to First Message (in the menu under the chat's picture), Hide Stories.
- **Notifications:** Silent Pinned Message Alerts, Silent Mention and Reply Alerts. The alerts still show, just without sound.
- **Speed:** Upload and Download Speed (Off, Medium or Maximum) moves files in bigger parts, several at a time. It's harder on Telegram's servers, so turn it up only when you need it.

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
