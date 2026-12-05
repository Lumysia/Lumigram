# Working on Lumigram

Lumigram is Telegram for iOS plus a small set of our own features. Upstream (TelegramMessenger/Telegram-iOS) moves
fast, so every change is written to survive the next upstream release with as few conflicts as possible. Read the
root `CLAUDE.md` for how Telegram's code is built and organised.

- Feature code lives in modules under `Lumigram/`, never inside `submodules/`. Bazel recompiles every Swift module
  above one whose `.swiftmodule` changed, whether it imports it or not, and almost any edit (a new declaration, even
  a private one) changes it. So Telegram's modules see only three small modules of ours that rarely change, and
  everything else is reached through them:
  - `LumigramBase` has no dependencies and almost never changes: where settings are stored (`LumigramDefaults`) and
    what `TelegramCore` reads (`LumigramSpeedBoost`, `LumigramEncryptedChats`). It is the only one of ours
    `TelegramCore` may import; a change to it rebuilds nearly all of Telegram.
  - `LumigramHooks` depends only on `LumigramBase`: every function Telegram's other modules call, in plain types,
    the settings store `LumigramSettings` (one UserDefaults key per setting, in the app group; nothing in Postbox)
    with the keys Telegram's code reads, and slots (`LumigramImplementation`, `LumigramEncryption`) that our code
    fills. About two hundred of Telegram's modules rebuild when it changes.
  - `LumigramUIHooks` is the same for `TelegramUI` and `PeerInfoScreen`, in Telegram's types
    (`LumigramUIImplementation`).
  - `LumigramText` (every text a user sees, one table per language), `LumigramCore` (settings keys, sync, backups,
    on-device AI: everything without Telegram's modules; it re-exports `LumigramHooks`), `LumigramPGP` (the OpenPGP
    core in Rust, its Swift wrapper, the encryption keys and rules) and `LumigramUI` (everything that needs
    Telegram's modules) are imported by none of Telegram's modules except the notification service. `LumigramUI`
    is linked into TelegramUIFramework (`Telegram/BUILD`), and each of `LumigramCore` and `LumigramUI` fills its
    slots from an Objective-C `+load` (`Registration/*.m`) when the framework loads, in the app and in every
    extension. A change to them rebuilds only our modules and the framework link.
- A setting Telegram's code reads gets its key in `LumigramHooks`; every other key is in `LumigramCore`. A new hook is
  a function in `LumigramHooks` or `LumigramUIHooks` calling a slot, the implementation in `LumigramCore` or
  `LumigramUI` with the same name, and a line in its `lumigramRegister…` function. A slot's default traps in a debug
  build and otherwise does what keeps a chat private (or what Telegram does when nothing is at stake); never put
  logic that changes often into the hook modules.
- A change inside Telegram's code is a hook of one to five lines that calls into our modules, marked
  `// MARK: Lumigram` (or `# MARK: Lumigram` in BUILD files). `git grep "MARK: Lumigram"` lists every hook.
- Following Telegram comes before features. A feature that needs bigger hooks, several hooks across Telegram's
  modules, or one of Telegram's modules importing more of ours than the hook modules isn't worth carrying.
  - One exception, made deliberately and only once: encrypted messages (`LumigramPGP`, see
    `docs/lumigram-development.md`) hook about twenty places across TelegramCore, TelegramUI, the chat components,
    the chat list, the profile and the notification service, because private messaging that is easy to use is what
    sets Lumigram apart. It is not a precedent. Each of its hooks is still one line calling one function of ours, and none touches
    Postbox.
- No Postbox schema changes, and nothing restored that upstream deleted.
- A fix Telegram already shipped after our base is copied line for line, without a mark, which would conflict with
  the same line once the base catches up; the commit body says "Backport of upstream <sha>".
- A new setting is a `LumigramSettings.Key` plus a row (a toggle or a choice) in `LumigramUI`'s section list, and an
  entry in `LumigramSettings.sync` unless it only makes sense on one device. Every option does something; no
  placeholders.
- Text a user sees is a `LumigramStrings.Key` with its text in every language table of `LumigramText` (how: "Interface
  text" in `docs/lumigram-development.md`).
- Telegram's API terms apply: no ghost mode or read-state tampering, nothing that keeps self-destructing or deleted
  content, sponsored messages stay, no Telegram logo, no "Telegram" in the app name.
- One feature per commit, Conventional Commits, English. Before pushing, check every changed call site against the
  real upstream signatures: CI is the only compiler and a full build takes over an hour.
- Comments only for a reason the code can't show.
