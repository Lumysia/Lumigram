# Working on Lumigram

Lumigram is Telegram for iOS plus a small set of our own features. Upstream (TelegramMessenger/Telegram-iOS) moves
fast, so every change is written to survive the next upstream release with as few conflicts as possible. Read the
root `CLAUDE.md` for how Telegram's code is built and organised.

- Feature code lives in modules under `Lumigram/`, never inside `submodules/`. Three layers, because a change to a
  module rebuilds everything that imports it:
  - `LumigramBase` has no dependencies and almost never changes: where settings are stored (`LumigramDefaults`) and
    the few values `TelegramCore` reads (`LumigramSpeedBoost`). It is the only one of ours `TelegramCore` may import.
  - `LumigramText` has no dependencies: every text a user sees, one table per language.
  - `LumigramCore` depends only on `LumigramBase` and `LumigramText`: the settings store `LumigramSettings` (one
    UserDefaults key per setting, in the app group; nothing in Postbox), its keys and small pure helpers.
    Telegram's UI modules and the notification service import it, so it changes only when a setting is added.
  - `LumigramUI` holds everything that needs Telegram's modules; only `TelegramUI` and `PeerInfoScreen` import it.
  - `LumigramPGP` is the OpenPGP core (Rust) with its Swift wrapper, and the encryption keys and rules in plain
    Swift. It depends on `LumigramBase` and `LumigramCore` and nothing of Telegram's; `LumigramUI` and the
    notification service import it.
- A change inside Telegram's code is a hook of one to five lines that calls into our modules, marked
  `// MARK: Lumigram` (or `# MARK: Lumigram` in BUILD files). `git grep "MARK: Lumigram"` lists every hook.
- Following Telegram comes before features. A feature that needs bigger hooks, several hooks across Telegram's
  modules, or `LumigramUI` imported by another Telegram module isn't worth carrying.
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
