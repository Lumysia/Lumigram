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

Lumigram can encrypt one-to-one chats and groups of up to 200 people with OpenPGP, so Telegram's servers carry messages they can't read. Each chat is in one of three states, shown the same way everywhere: Encrypted, Not encrypted, or Waiting for their key. The round lock button at the top of the chat, between its name and picture, shows which (closed, open, or an hourglass) and a tap switches it; holding it opens the chat's Privacy screen. Nothing is encrypted until you turn it on.

- The first time you turn encryption on in a chat, Lumigram creates a key for that Telegram account in the same step: the Ed25519 kind GnuPG makes, plus a post-quantum encryption key (ML-KEM-768 with X25519, RFC 9980). To use a key you already have, import it first under Your Key in Settings > Lumigram > Encrypted Messages, from a file or the clipboard; Lumigram asks for its passphrase once and adds the post-quantum part to it, keeping its fingerprint. If iCloud Keychain sync is on and this device has no key yet, the confirmation says to wait instead if you already use encrypted messages on another device, since that key may still be on its way.
- Tapping the lock in a chat where you don't have their key yet asks once whether to invite them: your public key goes to the chat as an ordinary message and the chat waits for theirs. When their key arrives it turns Encrypted by itself, since you already asked for it. If their key arrives without an invitation from you, the lock just becomes available. Someone on another app can import your key into any OpenPGP app and send theirs back. Bots work the same way when the bot itself sends its key in its chat. Saved Messages can be encrypted too, to your own key.
- Tapping the lock again turns encryption off: only what you send stops being encrypted. Their key and whether you verified it stay, their messages still open and show as theirs, and turning it back on takes one tap and sends nothing.
- Messages open in the chat with a small lock by the time, in the same colour as the time. A warning triangle means a message decrypted but isn't signed with their key (or with a key you trust, in strict mode), or was signed by them for someone else and sent on to you. Encryption Info in the message menu says which, whether it is post-quantum, and whom it was encrypted to. Key messages show as a short "🔑 Their key" or "🔑 Key shared"; what you can do with them is in their menu.
- Long-press Send for the opposite of the chat's state, for one message (photos and files from the attachment screen too): Send Encrypted where the chat isn't encrypted but you have their key, Send Without Encryption where it is. The choice is for that send only: a later message follows the chat's state again.
- A chat's Privacy screen (from its profile) has the same switch with a one-line status, Verify, and Advanced: Strict Mode, the keys, Send My Key Again, and Forget Their Key.
- A message is never split. When an encrypted text doesn't fit one Telegram message (post-quantum encryption makes them larger, and groups more so), it goes as one encrypted file that Lumigram shows as a normal text bubble; other apps see a file GnuPG opens.
- Photos, videos, voice and round messages, files, stickers and GIFs are encrypted too, with their caption, and show up in the chat as usual. Other apps see a file named encrypted.pgp. Locations and contacts are sent as encrypted text.
- Formatting, links and custom emoji are encrypted with the text and show as sent; GnuPG and other apps see the plain text, with each custom emoji as the emoji it stands for.
- When someone's key changes, Lumigram uses the new key right away, as Signal does, and their key message says "Their key changed", with Verify and Keep Previous Key in its menu; the lock at the top of the chat keeps a warning badge until you verify, trust or go back, even if that message disappears; a verified key that changed is no longer marked verified. A key their previous key vouched for as its successor (a new device of theirs, or Rotate My Key) takes over without a note; an ordinary signature on someone else's key doesn't count. Another copy of a key you have is merged with it, so a copy missing its post-quantum part or a revoked subkey can't take that away, and a copy that revokes the key ends its use ("Their key was revoked"). A key message the server dated or numbered wrongly can't keep a later one out. When a key takes over because the old one vouched for it, Encryption Info shows which key it replaced. A key you kept out never takes over on its own. Forget Their Key (under Advanced) turns encryption off there and deletes their key, and the keys it knew are never trusted again on their own.
- Strict Mode (per chat, on its Privacy screen; Settings has the default for new chats, off) encrypts only to keys you trusted: tap Trust, or verify. A new or changed key waits until then; in a group only that person is left out. Trust belongs to the person, so it counts in every chat with them.
- To be sure a key is really theirs, open Verify and compare the 60-digit code with the one on their phone (Compare Numbers), or use Scan QR Code: each phone shows the code as a QR code, and one scan is enough. Scanning marks their key verified and sends them a signed note with proof of the scan; their Lumigram then offers to verify yours with one tap, which a note without that proof can't do. From afar, Compare Emoji shows seven emoji on both phones (the exchange Matrix uses, run over a few quiet messages in the chat); when you both tap They Match, each key is marked verified.
- In a group, each member taps the same lock, which sends their key there; the group waits until someone else's key is known. Messages are encrypted to every member who shared a key; the others can't read them. The Privacy screen lists who can't, sending tells you when that changes, and Encryption Info on each message names who could read it. Lumigram reads the member list again before each send, so someone added by the server never gets messages without you seeing it. Groups whose whole member list Lumigram can't read (more than 200 people) and channels aren't encrypted, and nothing encrypted can be sent as the group or as a channel.
- Content that is already OpenPGP is left as it is: a pasted encrypted message is sent unchanged, a `.pgp`, `.gpg` or `.asc` file is sent as a file (and offers Decrypt when it's for you), a message encrypted for someone else says so, and a signed message shows a signature mark once the signature checks out. A public key pasted into a chat is never used on its own; Add This Key in its menu adds it after you confirm.
- Your key stays in the Keychain. Sync with iCloud Keychain (on by default) brings it to your other Apple devices on the same Apple ID; turning it off asks first, because it removes the key from your other devices too. A second device with the same key works without anything to set up. Rotate My Key makes a new key and keeps the old one for reading older messages; your next key message is signed with the old key, so contacts switch without a note. If the old key may have leaked, choose My Old Key Leaked: the new key isn't vouched for by the old one, so contacts see the change. That choice is stored with the key, so your other devices that sync it don't vouch either. Export Private Key asks for Face ID or your passcode and a new passphrase of at least 12 characters, and saves a file GnuPG can import.
- If your key expires or goes missing, encrypted chats stop sending and say why; nothing goes out unencrypted. Messages already sent to an expired key still open.

In an encrypted chat Lumigram also keeps your draft on the phone instead of Telegram's cloud, fetches no link previews while you type, encrypts replies typed into a notification (or tells you in a notification when it couldn't), and turns off quoting, translating and sharing selected text, since each of these would send the text to Telegram. Copying selected text puts it on this device's clipboard only, for two minutes.

What it can't do:

- Post-quantum protection needs everyone in the message to have a post-quantum key; with anyone on GnuPG 2.4 or another app without it, the message uses classic encryption, which today's computers can't break either. Signatures stay Ed25519.
- The share extension and Siri can't encrypt, so they send nothing to an encrypted chat. Polls, dice, games, live locations, and photos or videos with a timer can't be encrypted.
- Media is decrypted on its own when it is on or near the screen and fits the largest of Telegram's automatic download limits for photos, videos and files there (up to 50 MB); anything else is decrypted when you tap the file or choose Decrypt. Unless you choose Decrypt, a file may grow to 4 times its size when decompressed, 200 MB at most. Decrypted media is kept on this device until the message is deleted (checked at launch and when you return to the app). Clearing Telegram's cache means it is decrypted again.
- Telegram still sees who you talk to, when, and how much. In-chat search, @bot queries and @name lookups send what you type to Telegram too; AI Compose is off in encrypted chats.
- Each signature names the chat it was written in, so a message shown in another chat counts as re-sent. Rich layouts (headings, lists, tables) can't be encrypted: an encrypted chat sends them as text with its formatting, and nothing is uploaded before it is encrypted.
- With Keep Chats Out of Siri off, notification text, decrypted text included, is shared with Siri like any other chat's. With Telegram's debug logging on, the log records notification text.
- Lumigram's signatures name the recipients, so a message can't be passed on to someone else as if written to them. Someone with access to the chat could still resend an older message of theirs in the same chat, and GnuPG doesn't name recipients, so its messages can't say who they were written for.
- Notifications show the decrypted text, following iOS's Show Previews like any other chat (and only when Telegram's own message previews are on). Turn off Show Text in Notifications under Encrypted Messages to see "🔒 Encrypted message" instead. A long text sent as a file shows its text the same way; media says what it is ("🔒 Encrypted photo").
- Telegram's search can't find encrypted messages. Search Encrypted Messages (off by default) keeps an encrypted index on this device of the messages it has decrypted; turning it off deletes the index, and deleted messages leave it.
- Telegram Desktop, the web and other apps show the encrypted text as a block of letters.
- Messages can't be edited in a chat that encrypts (Edit isn't offered), nor can an encrypted message elsewhere, and a forwarded one stays readable only by those it was written to.
- There is no forward secrecy. Anyone who gets your key later can read the old messages; Rotate My Key from time to time limits that to the messages since. If you lose your key, they can't be read again. Export it or keep iCloud sync on.
- Logging out removes the list of keys you had from other people from this device; with sync on, your other devices bring it back when you sign in again. Your own key stays in the Keychain so old messages open again when you log back in; remove it in Your Key first if you don't want that.
- It doesn't protect anything from someone holding your unlocked phone.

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
| Forward Without Sender Names | Off (when on, a forward starts with names hidden; you can still show them before sending) |
| Original Date on Forwards | Off (when on, the "Forwarded from" header adds the date the message was first sent) |
| Jump to First Message | Off (when on, it's in the menu you get by holding the chat's picture at the top) |

A message's menu also has Forward to Saved Messages, which saves it there in one tap.

Under Chat List, Hide Stories (off) removes the stories bar from the chat list and the swipe to the story camera. It applies after the app restarts.

On-Device AI (on, and only shown where the device can run Apple Intelligence): long-press a chat with 10 or more unread messages for Summarize Unread, or a message for Suggest Replies. Apple's model runs on the phone, encrypted chats included, and nothing is sent anywhere.

Invisible Ink (per chat, on its Privacy screen, off) keeps the chat's messages, photos and videos blurred until you tap them.

## Profiles

User Info (on) adds to a profile the user's ID, data center, whether you are mutual contacts, and a registration month. The month is an estimate your phone works out from the ID, because Telegram doesn't publish it.

## Notifications

| Option | Default |
|---|---|
| Silent Pinned Message Alerts | Off |
| Silent Mention and Reply Alerts | Off |

When on, these alerts still show but make no sound. Mentions and replies count even in muted chats.

Hide Previews (per chat, on its Privacy screen, off): its notifications and its row in the chat list say only "New message".

## Speed

Upload and Download Speed is Off, Medium or Maximum, and starts at Off. It moves files in bigger parts, several at a time. That's harder on Telegram's servers, so turn it up when you need it.

## Also different

- Chats are translated on the device with Apple's Translation framework (iOS 18 or later), and voice messages are transcribed with Apple's speech recognition, without Premium. Where Apple doesn't support a language on the device, its speech recognition may use Apple's servers. Accounts with Premium keep Telegram's own translation and transcription.
- Its own name, intro and nine alternate app icons. The badge in the app follows the icon you pick.
- Passkeys use Lumigram's own domain, since the official one is reserved for Telegram's app. Whether Telegram's servers accept that for passkey sign-in hasn't been confirmed yet.
- Lumigram's own settings text is in English and Chinese. Other languages show it in English.
- Settings sync to your devices on the same Apple ID through iCloud (Sync Settings with iCloud, on), and encryption (keys, trust, each chat's state) through end-to-end encrypted iCloud Keychain; Send with Return, the search index and decrypted files stay on each device.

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

Encryption keeps no compatibility with data from earlier test builds: an older build's keys and chat settings may not read correctly. Settings > Lumigram > Reset Encryption deletes everything encryption keeps on the device for every signed-in account (your keys, including iCloud Keychain copies, contacts' keys, each chat's state, the search index and decrypted copies), and your other devices that sync encryption clear theirs too, so a tester can start clean.

## License

Telegram for iOS is licensed under the GNU General Public License v2.0 or later, and so is Lumigram. See [LICENSE](LICENSE). Nearly all of the code is the Telegram developers' work. Bundled third-party libraries keep their own licenses.

The link cleaning rules (`Lumigram/LumigramUI/Sources/LumigramLinkRules.swift`) come from [ClearURLs](https://github.com/ClearURLs/Rules), licensed under the GNU LGPL v3. Its license text is in `Lumigram/LumigramUI/LICENSE-ClearURLs`. The LGPL v3 allows combining them with GPL v3 code, so a Lumigram build, which contains both, is distributed under the GPL v3 option of "v2 or later".
