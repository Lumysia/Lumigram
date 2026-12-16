# Lumigram for developers

Lumigram is [Telegram for iOS](https://github.com/TelegramMessenger/Telegram-iOS) plus a small patch series, kept small so it can follow every Telegram release. The code Lumigram adds is in `Lumigram/`; changes inside Telegram's own code are hooks of a few lines marked `// MARK: Lumigram`. How to add a setting and the rules for changes are in [Lumigram/AGENTS.md](../Lumigram/AGENTS.md). User-facing documentation is the [README](../README.md).

## Releases and branches

There is one Lumigram release per Telegram release on the App Store. Telegram publishes the source of each App Store
version as a `release-X.Y` tag, usually within a couple of days; `.github/workflows/lumigram-sync.yml` checks the
App Store daily, takes the newest tag at or below its version and replays `main` onto it with
`.github/scripts/replay-series.sh`. The result is `lumigram/X.Y`, which CI builds and uploads to TestFlight. Pushes
to `main` are built the same way, on the current release.

- `main` holds the Lumigram commits on the upstream release they were last rebased onto. Changes go here.
- `lumigram/X.Y` is upstream `release-X.Y` with the commits of `main` replayed on top. CI generates and
  force-pushes it; don't commit to it.
- `vX.Y-N` tags mark builds (Telegram's version X.Y, build number N); `vX.Y` marks the release build of X.Y.

The replay keeps each commit's author, committer and dates, so the same inputs give the same commit and nothing is
built twice. A replay that conflicts outside `.github/fork-owned-files` opens an issue labelled `sync-conflict`; to
fix it, rebase `main` onto the new release tag and force-push `main`.

The link cleaning rules are refreshed weekly from ClearURLs by `.github/workflows/lumigram-rules.yml`; a change lands on `main` and the next sync replays it onto the release.

## Building

Lumigram builds like Telegram for iOS: with Bazel, through `build-system/Make/Make.py`, on macOS with the Xcode
version in `versions.json`. `build-system/lumigram-configuration.json` is the configuration CI uses; the values in
`${...}` come from repository secrets.

### Before you start

1. [Get your own api_id](https://core.telegram.org/api/obtaining_api_id). Telegram's sample id only works for testing.
2. Telegram asks third-party apps not to use "Telegram" in their name and not to use its paper plane logo.
3. Read Telegram's [security guidelines](https://core.telegram.org/mtproto/security_guidelines).
4. If you publish an app built from this code, publish your source too (see License).

### Get the code

```
git clone --recursive -j8 https://github.com/Lumysia/Lumigram.git
```

### Configuration

Copy `build-system/template_minimal_development_configuration.json` and fill in your bundle id, api_id, api_hash and
team id. `app_name` sets the name shown on the home screen; it defaults to `Telegram`.

### Xcode project

```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    generateProject \
    --configurationPath=path/to/configuration.json \
    --xcodeManagedCodesigning
```

For a simulator-only build add `--disableProvisioningProfiles`; no code signing is needed then.

### IPA

Create provisioning profiles for the app and its extensions (`build-system/fake-codesigning/profiles` lists them and
their entitlements; the app's App ID also needs the iCloud capability, for settings sync), put them with your
certificates in a codesigning folder, then run:

```
python3 build-system/Make/Make.py \
    --cacheDir="$HOME/telegram-bazel-cache" \
    build \
    --configurationPath=path/to/configuration.json \
    --codesigningInformationPath=path/to/codesigning \
    --buildNumber=100001 \
    --configuration=release_arm64
```

`.github/workflows/lumigram-build.yml` does the same on GitHub's `xcode-27` runner and uploads the result to
TestFlight. It keeps Bazel's disk cache between runs, so a change inside `Lumigram/` compiles only our modules and
links the app again (the layers in [Lumigram/AGENTS.md](../Lumigram/AGENTS.md) keep it that way); after the build it
checks that every binary holding our hook modules also holds the code that registers their implementation
(`.github/scripts/check-registration.py`).

To replay locally:

```
git remote add upstream https://github.com/TelegramMessenger/Telegram-iOS.git
git fetch upstream master tag release-X.Y
.github/scripts/replay-series.sh release-X.Y main
```

### Troubleshooting

If Xcode waits on "build-request.json not updated yet", cancel the build and start it again.

If the generated project fails with "Telegram_xcodeproj: no such package" after a restart, generate the project again.

## Interface text

Telegram's own text comes from its server language packs, which know nothing of Lumigram's, so Lumigram carries its
own: `Lumigram/LumigramText` holds every text a user sees, in each language Telegram's iOS app offers in Settings >
Language. `LumigramStrings(presentationData.strings)` picks the table for the language Telegram shows (a custom
language pack's own code first, then the official language it is based on) and falls back to English for a text a
table lacks. Places without Telegram's strings, such as the notification service, use `LumigramStrings.app`, the
language the app showed last.

To add a text:

1. Add a case to `LumigramStrings.Key` in `Sources/Keys.swift`, under its screen. The case name is the text's
   stable id; don't reuse or rename one for a different meaning.
2. Add the English text to `Sources/Languages/en.swift`, with a comment saying where it appears when that isn't
   obvious, then the text in every other file in `Sources/Languages`. Use the word Telegram itself uses in that
   language for things it has names for (Chats, Saved Messages, Stories, Privacy and so on): Telegram's
   [translation platform](https://translations.telegram.org) shows its wording for each key.
3. Read it with `strings[.key]`. Values go in as named placeholders, `strings[.key, ["name": value]]` for
   "Use “{name}” as their key?"; every translation keeps the same placeholders. Write texts so a number needs no
   plural agreement ("Earlier keys: {count}").
4. Run `swift test` in `Lumigram/`: `LumigramTextTests` fails for a language that lacks a text or changes its
   placeholders.

A new language Telegram adds gets a case in `LumigramLanguage` (its Telegram code as the raw value) and a table file.

## On-device AI, Invisible Ink, Hide Previews

- On-Device AI uses only Foundation Models' `SystemLanguageModel` (`LumigramUI/Sources/LumigramOnDeviceAI.swift`),
  never `PrivateCloudComputeLanguageModel` or another `LanguageModel`, so nothing leaves the device. The setting shows
  where the device is eligible; the menu items only while the model is available. What is said to the model and how
  its answers are read (`LumigramCore/Sources/OnDeviceAI.swift`) is plain Swift with Linux tests: the newest unread
  messages (at most `maxSummaryMessages`) are summarized in chunks sized from `contextSize`, one request after another
  with a new session each, then merged. Every request ends in an answer or a `Failure` the user is told, within a time
  limit, and leaving the summary stops it. Text comes as the chat shows it, so
  encrypted chats are summarized from their decrypted text. Summarize Unread is one item in the chat list's menu
  (`lumigramSummarizeAction`), Suggest Replies one in the message menu (`lumigramMessageActions`). Telegram's own AI
  features are untouched.
- Per-chat switches are one setting each listing `account:chat` (`LumigramChatOption`), so the notification service
  reads them from the app group. Invisible Ink adds a spoiler over all text where the text bubble and the reply header
  lay it out, and `MediaSpoilerMessageAttribute` to photos and videos on the message the chat shows (never the stored
  one); turning it on rewrites the messages recently shown in that chat unchanged so they are drawn again. Hide
  Previews gives the chat list row no messages and "New message" while unread, makes the notification service drop the
  title and use Telegram's locked-app body (no text, media or sender avatar), and skips the in-app banner.

## Encrypted messages

Encrypted chats (people, bots, small groups, and Saved Messages to one's own key) are the one feature that hooks many places in Telegram's code (the exception is recorded
in [Lumigram/AGENTS.md](../Lumigram/AGENTS.md)). The pieces:

- `Lumigram/LumigramPGP/rust`: the OpenPGP core on [rPGP](https://github.com/rpgp/rpgp). `lib.rs` exposes two C
  functions that take and return JSON (`include/LumigramPGPCore.h`); `cert.rs` decides which signatures, subkeys and
  expiry dates of a key count, because rPGP leaves that policy to its caller; `ops.rs` has the operations and their
  input limits. Keys are v4 Ed25519/Cv25519 and messages SEIPDv1 with AES-256, which GnuPG 2.4 reads; v6 keys and
  messages are read too. `Sources/LumigramPGP.swift` is the Swift side.
- Post-quantum encryption (RFC 9980, rPGP's `pqc` feature): every own key also gets an ML-KEM-768+X25519 encryption
  subkey (algorithm 35, allowed on v4 keys), so the fingerprint stays. `ops::with_pq_subkey` derives it from the
  primary secret key with HKDF-SHA256 (salt: the fingerprint; info: `Lumigram RFC9980 ML-KEM-768+X25519 subkey v1`)
  and dates it and its binding at the key's creation, so every device holding a key derives the same subkey and
  iCloud Keychain copies never disagree. Keys are upgraded in place at launch (`LumigramOwnKeys.upgrade`), and the
  key message goes out again before the next message in each chat (`sentOwnKey` holds the fingerprint plus `+pq`).
  A message uses post-quantum keys only when every recipient has one, and then only those (one classic session key
  packet would make it classic); otherwise the classic subkeys, which GnuPG 2.4 reads. Signatures stay Ed25519.
- `LumigramHooks/Sources/Encryption.swift`: what Telegram's modules call, in plain types (the rest of the encryption
  surface is in `LumigramCore/Sources/Encryption.swift`). LumigramUI registers the decrypting closures at launch
  (`lumigramStart`). `LumigramHooks/Sources/EncryptionMarkGlyph.swift` draws the lock or warning
  before a decrypted message's time as an SF Symbol tinted with the time's colour, in room left in the date node's
  text; the time string itself keeps the emoji for VoiceOver.
- One state per chat (`LumigramChatLock`: Encrypted, Not encrypted, Waiting for their key), from the entry's
  `enabled` and whether their key is known (`LumigramEncryptionRules.lock`, `groupLock`). The lock is a round glass
  button in the chat's top bar, between the title and the avatar (`LumigramChatLockButton`): a bar button item with
  a section of its own that the chat puts inside its other right buttons (`updateRightNavigationButtons`), so the bar
  lays it out, tints it and hides it with the rest of its row during search. Telegram's chat-to-profile expansion
  takes the avatar out of the bar morph, and the morph used to close the gap, which put the lock in the avatar's
  place until the bar came back (Telegram never has a second item there). The morph now keeps the room of what the
  expansion took (`NavigationBarPlatterTransitionView.Side.vacantButtonIds`, set by `NavigationBarTransitionRenderer`).
  Its node changes in place when the lock
  does and takes the long press, which opens the chat's Privacy screen. Its tap and the Privacy screen's encryption switch
  both call `lumigramToggleEncryption`. Turning on creates the account's key when
  it has none (`turnOnAction`) and sends ours unless it went there already (`sentOwnKey`, `turnsOnWithoutSending`);
  turning off only clears `enabled`. Any change to an entry that changes how messages look redraws the messages
  shown for that person (`LumigramShownMessages`) and the lock (`LumigramEncryption.lockChanged`).
- No data from earlier test builds is read back: `LumigramPeerKey` decodes with no defaults, Keychain items are
  only `<account>:<fingerprint>` in the app group's access group. Reset Encryption in Settings deletes it all.
- `LumigramPGP/Sources/Keys`: `Rules` holds the decisions in plain values (when a chat or group encrypts, how key
  messages are trusted and ordered, how a key signed by the previous one takes over, how own keys are stored and
  picked); `Contacts` is the JSON file of contacts' keys per account in the app group; `Keychain` stores own secret
  keys in the app group's access group (so the notification service can read them, which iCloud Keychain syncs to
  the user's other devices), one item per key named `<account>:<fingerprint>`, never deleting one before its
  replacement is stored. `LumigramNotificationText.swift` is what the notification service calls.
- `LumigramUI/Sources/LumigramEncrypt*.swift`: decrypting with an in-memory cache, transforming what is sent, the
  screens and the message menu. `LumigramEncryptedSend` turns a held-back batch into encrypted messages,
  `LumigramEncryptedMedia` encrypts and shows media, `LumigramEncryptedGroups` watches group members,
  `LumigramEncryptionSearch` keeps the opt-in index, and `LumigramEncryptedPreview` gives the messages as the chat
  shows them to every place Telegram describes one in a line (`lumigramPreviewMessages`: the chat list row, the
  reply, forward and edit panels above the message field, the forward picker, the pinned message bar and a reply
  header in a bubble) and to the in-app banner, so Telegram's own text describes them. Lists of files (shared files,
  search results, downloads) get them through `lumigramListedMessage` in `ListMessageItem`, and the attachment menu
  doesn't offer encrypted files to send again (`lumigramResendable`). Every screen opens a message's media through
  `SharedAccountContext.openChatMessage`, so `lumigramOpenChatMessage` there opens it as the chat shows it, on its own
  (no gallery or playlist neighbours, which come from storage encrypted), and decrypts a file not decrypted yet first
  under Telegram's loading indicator; every share sheet starts in `makeShareScreen` and every hand-off to other apps in `presentExternalShare`, where
  `lumigramShared` hands Photos, Files and other apps the decrypted media (forwarding still goes by message id). None of them decrypts while it
  is laid out: they use the in-memory cache and decrypted media, decrypt the rest on a queue of its own and redraw the
  message with `LumigramEncryptedMedia.redisplay`. A chat that encrypts
  gets the secret chat's title lock (`isSecret` in `ChatListItem`). A forwarded message's signature is checked against
  the author its header names (`LumigramEncryption.Origin`, `forwardShowsLock`).
- `LumigramBase/Sources/EncryptedChats.swift`: the chats where content may leave only encrypted, published by
  LumigramUI. TelegramCore reads it to keep drafts off the cloud and, in `enqueueMessages(transaction:…)`, to hand
  anything that isn't already OpenPGP to `LumigramEncryptedChats.encrypt` instead of sending it. The two standalone
  send functions (share sheet, Siri) refuse it; the share sheet asks first (`LumigramShareConfirmation`) and sends
  that one share unencrypted only on Send Without Encryption.

Verifying from afar compares emoji (`rust/src/sas.rs`, `LumigramUI/Sources/LumigramSAS.swift`), after Matrix's
`m.sas.v1`: start, a commitment to the responder's ephemeral X25519 key over the start message, both keys, seven
emoji from HKDF over the shared secret bound to both fingerprints, both ephemeral keys and the transaction, then MACs
of each side's fingerprint after the user taps They Match. The messages are a marker line and one line of JSON,
encrypted in an encrypted chat and shown as short notes. Nothing is marked verified without the tap and a valid MAC.

Text is never split: `ops::encrypt` returns one armored message or `tooLarge`, and then the text goes through the
file path below as kind `text`, shown as a text bubble (up to 64 KB, else as a file). The input panel hands such a
text, and anything for a group, to TelegramCore as one piece with its formatting, which the guard holds back and passes to
`LumigramEncryptedSend` (fail closed: with no one registered it is refused). What `LumigramEncryptedSend` sends in
its place is recorded with `LumigramEncryptedChats.decide(.pass)` first, so the guard lets exactly those messages
through once and never hands them back; a refusal ends in an alert, never in another enqueue. The one-off choices
work the same way: Send Without Encryption decides the message field's pieces while the menu's send runs, and a
Send Encrypted text that becomes a file is decided `.encryptOnce`; media prepared later takes the choice at the
guard. A notification reply to an encrypted group is prepared by `LumigramEncryptedSend.notificationReply`, and
the app delegate waits for it before telling iOS the reply is done.

Formatting (bold, italic, underline, strikethrough, spoiler, code, pre, quotes, text links, mentions by id, dates and
custom emoji) rides in the signature too, as the notation `entities@lumigram.lumysia.net`, for a text, a long text
sent as a file and a caption alike (`LumigramPGP/Sources/Keys/LumigramTextEntities.swift`): a JSON array of
`[kind, offset, length, argument?]` counted in UTF-16 units, 64-bit ids as strings, at most 16 KB. Links, usernames
and hashtags aren't carried; the chat finds them again. Reading keeps only entries that fit the text and skips kinds
it doesn't know, and formatting shows only under the author's signature. `lumigramShownMessage` takes away whatever
entities the server attached to a message shown in place of its text and adds the signed ones, which the text bubble
then lays out (our own copy right after sending too). GnuPG reads the plain text, a custom emoji as its own emoji.

Media is one OpenPGP file per message, named `encrypted.pgp` with no thumbnail, so other clients show a file GnuPG
opens. The literal data is the original file; its name, kind and size ride in signed notations
(`filename@`, `media@` and `caption@lumigram.lumysia.net`), and the caption is encrypted with it. With Strip File Metadata on,
images lose their location and camera metadata before encryption, as plain uploads do. Decryption streams (`files.rs`): at most 512 KiB of
packets before the data, at most four signatures, decompressed output capped at 16 MiB plus 64 times the input (and
at `automaticMaxOutput`, four times the input up to 200 MB, without a tap), written to a `.partial` file that becomes the result only after the integrity and signature checks. The decrypted
file goes into the media box under an id derived from the original's, and `ChatHistoryEntriesForView` shows the
message with that media in place of the document. Stickers are drawn by a row of their own rather than a bubble,
and a row keeps its kind for as long as its id, so `ChatHistoryEntry.stableId` marks sticker media and the
decrypted sticker gets a new row; a bubble swaps its content nodes in place. Sending gives our own message the
server's id and the server's copy of the encrypted file, so the copy decrypted while it was sent moves to the sent
file's ids, or the sent file is decrypted at once (`LumigramEncryptionRules.sentCopy`). The kind the sender names is checked when the file is decrypted and kept; whether
it shows as more than a file follows the signer's trust each time it is shown. The stored details carry which reading made them (`LumigramMediaDetails.reading`): a plain file of no known type from an earlier reading is dropped and decrypted again, since a faulty type check once kept every kind as one. Nothing starts from there: `ChatHistoryListNode` passes the
messages on and two entries around the screen to `lumigramDecryptNearScreen`, which decrypts a file when it fits the most
generous of Telegram's automatic download limits (photo, video, file) on for that chat type, network and author, up
to 50 MB (`decryptsWithoutTap`), or once it is downloaded by hand; the rest waits for Decrypt. The decrypted copy is removed with the chat's encryption, the key or the account.

A group of up to 200 people encrypts to every member who shared a key and leaves out the others (strict mode: only
keys the user trusted). The member list is read again right before each send (one server page, which is why 200),
posting as the group or a channel is refused, and a toast says when who can read it changed; decrypting returns
the signature's Intended Recipient Fingerprints, so Encryption Info names whom each message went to. A contact's new
key takes over at once and their key message says so (`receiveKey(autoAccept:)`, `keepPreviousKey`), and the lock keeps a
badge while `replaced` is set; key messages are ordered by id only within one id space (`Key.space`), and another copy of a
stored key is merged with it (`mergePublic`), never swapped in; strict mode
(`LumigramPeerKey.strict`, per chat) leaves an untrusted key out until Trust or verification. Trust and verification
live on the person's entry, which groups share with the one-to-one chat. A key message whose primary user ID carries a certification by the sender's previous key with the notation
`rotation@lumigram.lumysia.net` naming it replaces it without a note, which is how a
second device's new key or a rotated key (Rotate My Key) arrives. Text that is already
OpenPGP (an armored message, a cleartext signature, a `.pgp`/`.gpg`/`.asc` file) is sent as it is; a pasted public
key is only offered, never taken as a contact's key.

Encryption state syncs between the user's devices through iCloud Keychain, which is end-to-end encrypted, while Your
Key's sync choice is on (`LumigramPGP/Sources/Keys/LumigramSyncKeychain.swift`). Each device writes only its own
synchronizable items, one per entry (`<account>:<peer>:<device>`, the entry without what describes the device only:
`lost`, a group's last readers), and merges the others' into its own at launch and on return to the app
(`LumigramEncryptionSync`). The store stamps each change with what this device decided (`LumigramPeerSync`): when
`enabled`, `strict` and `sentOwnKey` were last chosen, when a key was kept out or let back in, and which key this device
itself verified or trusted. The merge never makes a chat less safe: a key kept out stays out unless it was let in
later; the current key is the newest one not kept out, with copies of a key joined by `mergePublic`; verified and
trusted hold only while the current key is the one a device marked, and a mark taken over from another device isn't
passed on as this device's own; on/off choices go to the later one, and to on (encrypted, strict) at the same moment.
A device's own last copy brings back an entry it lost. Reset Encryption clears the device it is pressed on and deletes
every device's items in one step on the sync queue, leaving a `reset` item with its time. iCloud brings that item
to the other devices late, maybe after the user has chosen something there since. So each of them, once, before
merging anything, keeps only what was chosen after the reset (`LumigramEncryptionSync.afterReset`: those choices and
that chat's keys; trust and verification go), records the reset as taken in, and from then on ignores copies written
before it. Their own keys stay. The search index and decrypted media stay on each device.

Lumigram's other settings sync through iCloud key-value storage (`LumigramCore/Sources/SettingsSync.swift`), each as
its value and when it was chosen, the later choice winning, applied when iCloud says a value changed. Key-value
storage isn't end-to-end encrypted, so `LumigramSettings.sync` sends the settings that decide what encryption trusts
or shows through iCloud Keychain instead, and leaves out those that only make sense on one device. Only the
key-value storage entitlement is added (`lumigram_kvstore_fragment` in `Telegram/BUILD`), not the rest of iCloud.

The search index (`index.rs`) is a file of AES-256-GCM sealed records under a key kept in the Keychain on this
device only. It holds only messages this device decrypted and is deleted when search is turned off, the chat stops
encrypting or the key is removed. Entries of deleted messages are dropped at the next launch, like decrypted media.

Every incoming encrypted message is parsed automatically, so a malformed one must never crash the app. The Rust
crate builds with `panic=unwind` and catches panics at the C boundary. Telegram's own Rust libraries use
`panic=abort`, and every Rust static library carries std and a panic runtime under the same symbol names, so linked
side by side ours could end up with their abort runtime. Fat LTO leaves one object with everything but the C
functions internal; release builds already use it for all Rust (`Make.py`), and `lto.bzl` makes our library use it in
every configuration. `isolate.sh` handles the two std symbols rustc still leaves global with `panic=unwind`: the
personality routine becomes a weak definition shared with Telegram's Rust (an image may have only three personality
routines), and the other is renamed (it uses `llvm-nm` and `llvm-objcopy` from Rust's `llvm-tools`, fetched in `crates.MODULE.bazel`). The
build fails if anything else stays global or the panic runtime would come from outside.

Tests run on Linux with GnuPG installed: `cd Lumigram/LumigramPGP/rust && LUMIGRAM_PGP_REQUIRE_GPG=1 cargo test
--release`. They check that post-quantum and classic keys never mix and that GnuPG 2.4 falls back to the classic
subkey, encrypt to a 200-person group, test the text size boundary (Chinese, emoji, post-quantum recipients) and
damaged ML-KEM session keys, and round-trip messages and files with GnuPG in both directions (signed and unsigned, a
passphrase-protected GnuPG key imported, an exported key opened by GnuPG), decrypt a 768 MB file in bounded memory,
and feed the core tampered, unprotected, oversized and randomly mutated
input, decompression bombs and packet floods, weak-hash signatures and keys, and messages re-encrypted to someone
they weren't written for. `.github/workflows/lumigram-pgp.yml` runs them with `cargo audit` on changes and weekly;
`rust/.cargo/audit.toml` lists the known advisories in rPGP's dependencies with the reason each doesn't apply.

The Swift decisions run on Linux too: `cd Lumigram && swift test` (Swift 6.2; `Package.swift` builds LumigramBase,
LumigramText, LumigramHooks, LumigramCore and `LumigramPGP/Sources/Keys`, with `Tests/Shims` standing in for ImageIO). The same
workflow runs them.

Updating rPGP: change the version in `rust/Cargo.toml`, run `cargo update -p pgp`, run the tests, and commit
`Cargo.lock`. When MODULE.bazel moves to a new Rust version, change the `llvm-tools` version and checksums in
`crates.MODULE.bazel` to match.

## Backups

`LumigramUI/Sources/LumigramBackup.swift` writes one JSON document (`LumigramBackup.Contents`: per signed-in account
its Telegram session as `AccountBackupData`, its encryption entries as they sync, and `LumigramSettings.backup()`)
and encrypts it with `encryptFile` to the own keys of every account, signed by the current one. Own secret keys are
never in it. The file goes to the account's Saved Messages or to a folder chosen in Files (a security-scoped bookmark),
named `Lumigram Backup <UTC time>.pgp` (`LumigramCore/Sources/Backups.swift`), and each place keeps the newest three.
Automatic Backup runs when the app comes to the front and the last backup is a week old.

Restoring asks for Face ID or the passcode, then opens the file with any own key on the device and takes it only if
one of those keys signed it: anyone can encrypt to a public key, and a planted backup could sign in to someone else's
account or trust their keys. A session is restored as a new account record with the backup data, which Telegram's
`accountWithId` already turns into a signed-in account; accounts signed in here keep their session. Encryption
entries go through `LumigramEncryptionStore.merge` like another device's copies, so nothing becomes less safe, and
settings are applied as chosen now. The restored session is the same one as on the old device, and Telegram ends a
session used on two devices at once (`AUTH_KEY_DUPLICATED`), so the restore screen says to delete Lumigram there
first. Backups are never decrypted into a chat's media (`encryptedFile` skips them). No hooks in Telegram's code.

## License

Telegram for iOS is licensed under the GNU General Public License v2.0 or later, and so is Lumigram. See [LICENSE](../LICENSE). Bundled third-party libraries keep their own licenses.

The link cleaning rules (`Lumigram/LumigramUI/Sources/LumigramLinkRules.swift`) come from [ClearURLs](https://github.com/ClearURLs/Rules), licensed under the GNU LGPL v3. Its license text is in `Lumigram/LumigramUI/LICENSE-ClearURLs`. The LGPL v3 allows combining them with GPL v3 code, so a Lumigram build, which contains both, is distributed under the GPL v3 option of "v2 or later".
