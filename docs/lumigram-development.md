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
- `swiftgram/*` keeps the earlier Lumigram, which was based on Swiftgram.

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
their entitlements), put them with your certificates in a codesigning folder, then run:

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
TestFlight. Before the app, it compiles the libraries that changed since the newest build
(`.github/scripts/compile-check-targets.py`), so a compile error shows up within minutes.

To replay locally:

```
git remote add upstream https://github.com/TelegramMessenger/Telegram-iOS.git
git fetch upstream master tag release-X.Y
.github/scripts/replay-series.sh release-X.Y main
```

### Troubleshooting

If Xcode waits on "build-request.json not updated yet", cancel the build and start it again.

If the generated project fails with "Telegram_xcodeproj: no such package" after a restart, generate the project again.

## Encrypted messages

Encrypted one-to-one chats (people, bots, and Saved Messages to one's own key) are the one feature that hooks many places in Telegram's code (the exception is recorded
in [Lumigram/AGENTS.md](../Lumigram/AGENTS.md)). The pieces:

- `Lumigram/LumigramPGP/rust`: the OpenPGP core on [rPGP](https://github.com/rpgp/rpgp). `lib.rs` exposes two C
  functions that take and return JSON (`include/LumigramPGPCore.h`); `cert.rs` decides which signatures, subkeys and
  expiry dates of a key count, because rPGP leaves that policy to its caller; `ops.rs` has the operations and their
  input limits. Keys are v4 Ed25519/Cv25519 and messages SEIPDv1 with AES-256, which GnuPG 2.4 reads; v6 keys and
  messages are read too. `Sources/LumigramPGP.swift` is the Swift side.
- `LumigramCore/Sources/Encryption.swift`: what Telegram's modules call, in plain types. LumigramUI registers the
  decrypting closures at launch (`lumigramStartEncryption`). `EncryptionMarkGlyph.swift` draws the lock or warning
  before a decrypted message's time as an SF Symbol tinted with the time's colour, in room left in the date node's
  text; the time string itself keeps the emoji for VoiceOver.
- There is no switch for the whole feature: Turn On in a chat creates the account's key when it has none
  (`LumigramEncryptionRules.turnOnAction`). 480011 and 480181 had one; where it was off, chats encrypted then are
  moved to Send Unencrypted on first load (`LumigramRetiredSwitch`).
- `LumigramUI/Sources/LumigramEncryption*.swift`: `Rules` holds the decisions in plain values (when a chat
  encrypts, how key messages are trusted and ordered, how own keys are stored and picked); `Contacts` is the JSON file
  of contacts' keys per account in the app group; `Keychain` stores own secret keys, one item per key named
  `<account>:<fingerprint>`, never deleting one before its replacement is stored; the rest decrypts with an
  in-memory cache, transforms what is sent, and has the screens and the message menu.
- `LumigramBase/Sources/EncryptedChats.swift`: the chats where text may leave only encrypted, published by LumigramUI.
  TelegramCore reads it to keep drafts off the cloud and, in `enqueueMessages(transaction:…)` and the two standalone
  send functions, to refuse plain text (captions, share-sheet comments, Siri) and to hold media until the user agrees.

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
--release`. They round-trip with GnuPG in both directions (signed and unsigned, a passphrase-protected GnuPG key
imported, an exported key opened by GnuPG), and feed the core tampered, unprotected, oversized and randomly mutated
input, decompression bombs and packet floods, weak-hash signatures and keys, and messages re-encrypted to someone
they weren't written for. `.github/workflows/lumigram-pgp.yml` runs them with `cargo audit` on changes and weekly;
`rust/.cargo/audit.toml` lists the known advisories in rPGP's dependencies with the reason each doesn't apply.

The Swift decisions run on Linux too: `cd Lumigram && swift test` (Swift 6.2; `Package.swift` builds LumigramBase,
LumigramCore and the two plain-Swift files of LumigramUI, with `Tests/Shims` standing in for ImageIO). The same
workflow runs them.

Updating rPGP: change the version in `rust/Cargo.toml`, run `cargo update -p pgp`, run the tests, and commit
`Cargo.lock`. When MODULE.bazel moves to a new Rust version, change the `llvm-tools` version and checksums in
`crates.MODULE.bazel` to match.

## License

Telegram for iOS is licensed under the GNU General Public License v2.0 or later, and so is Lumigram. See [LICENSE](../LICENSE). Bundled third-party libraries keep their own licenses.

The link cleaning rules (`Lumigram/LumigramUI/Sources/LumigramLinkRules.swift`) come from [ClearURLs](https://github.com/ClearURLs/Rules), licensed under the GNU LGPL v3. Its license text is in `Lumigram/LumigramUI/LICENSE-ClearURLs`. The LGPL v3 allows combining them with GPL v3 code, so a Lumigram build, which contains both, is distributed under the GPL v3 option of "v2 or later".
