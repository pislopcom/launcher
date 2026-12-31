# AGENTS.md

This file provides guidance to coding agents working with code in this repository.

Launcher is a macOS search panel (like Alfred) that also switches and places windows. `README.md` says what it does, which keys it has and why; read it first.

## Commands
- `scripts/build.sh` builds, runs the checks, then **quits the running app, replaces the one in `~/Applications`** and starts it again if it was running. If a check fails, nothing is installed.
- `scripts/build.sh --no-install` stops after the checks and leaves `build/Launcher.app`. Delete it when done, or macOS may open that copy at login.
- Quick loop without a bundle:
  ```sh
  mkdir -p build/dev && swiftc -O -wmo -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -lsqlite3 -o build/dev/Launcher
  build/dev/Launcher --check | grep -v '^ok'
  ```
- `--check` runs all checks; there is no way to run a single one. `--measure` prints how much is indexed and how long searches take. `--render <existing folder>` saves the panel and every settings page in light and dark.

There is no Xcode project, Swift package, linter or XCTest. Only the Command Line Tools are needed, so `@State` can't be used: its macro comes with Xcode. Use `@StateObject` with a small class.

## How it fits together
**Search.** Everything that can be found is an `Item` of a `Kind` (`Item.swift`, with the matcher). `Hub` holds the items per kind in memory, reads each source in the background when the panel opens, and answers queries
synchronously on the main thread, so a search has to stay at a few milliseconds. `FolderIndex` is the exception: it reads once and then follows FSEvents. `Panel` shows the results; an item's `action` runs in the background after the panel
has closed and returns an error text or nil. With an error the panel opens again and shows it.
To add a source: a case in `Kind`, which the compiler then follows through its switches, and a `read` in `Hub.refresh`. The buttons and the settings come from `Kind.allCases`.

**The panel never makes Launcher the active app.** That is why `Windows.current()` is still the window the user was in while the panel is open. Don't activate the app when showing the panel.

**Window switcher** (`Panel.startPicking`, letters in `Switcher.swift`): while it is open, `setKeys` gives every shortcut to `Panel.pick` first, so ⌥H goes to the window with that letter and not to the one on the left.

**⌘Tab** (`CommandTab.swift`) gets its windows from `WindowStack.choices`, which also keeps the order of use (`recent`). From ⌘Tab until ⌘ is let go, `KeyTap` takes the keys in `whileOpen` too.

**Going through windows** (`WindowStack.swift`) has its keys in `WindowKeys.swift` (`Prefs.browseKeys`). It must never move or resize a window. `WindowRows` has the rules of the rows, with checks. `Strip` shows the icons, and calls `look` each second. That compares only the window numbers, which is cheap, and reads everything when they changed. Keep it that way.

`Layouts.swift` places single windows on request. Nothing is ever arranged by itself: keep it that way.

**Settings** are all in `Prefs` (`Hub.swift`), stored in UserDefaults. Its `changed` and `keysChanged` are connected in `main.swift`.
**Shortcuts** are registered in one place, `setKeys` in `main.swift`; of two with the same keys the first in the list wins. `Hotkeys` uses Carbon and needs no permission; `KeyTap` intercepts keys and only runs with "Override macOS shortcuts" on.

## Checks
- They are in `Checks.swift` and `KeyChecks.swift`. Add one for each change in behavior.
- A program started from a terminal has the terminal's permissions. To see what the installed app may read, run `open -n -g -W --stdout <file> ~/Applications/Launcher.app --args --measure`: 0 bookmarks means no Full Disk Access.
- `--check` starts from the run loop, not from a block on the main queue: inside one, nested main-queue work never runs.
- Windows of other apps, dragging with the mouse, and taking keys from macOS can only be tested by hand.
- After a change to the panel or settings, look at the pictures from `--render`. The black selection in the sidebar is a flaw of the pictures.

## Keep it this way
- Private windows of Brave are never listed. Copied texts are never written to disk, and `KeyTap` never keeps or logs a key.
- Nothing is sent anywhere, except a web search the user chooses.
- One running copy, and one `Launcher.app` on the Mac.
- Permissions belong to the "Launcher Local Signing" certificate in the login keychain. Don't delete or replace it, or the user has to allow everything again.
- `Crowsnest.pages` in `Apps.swift` repeats the names in `Sources/Hub.swift` of Crowsnest.
- No GitHub Actions, CI, or builds on push.

## Linux
`linux/` is a separate program in Rust for Sway: only the list of windows. `linux/README.md` says what it does.
- `linux/scripts/build.sh --no-install` builds and runs the checks. `cargo test <name>` runs one.
- `windows.rs` has the same rules for the order and the letters as `WindowStack.swift` and `Switcher.swift`, with the same checks: change both. `sway.rs` reads Sway's tree, `apps.rs` the names of apps,
  and `main.rs` handles one event after the other, in one place.
- It must stay fast: nothing but noting the window in use happens until its key is pressed. It never moves windows or changes workspaces, and shows no icons in the bar: the owner tried that and found it slow.
- It draws nothing itself: fuzzel does. No interface toolkit, and no new crate without asking the owner.
- Try it in a Sway of its own (`WLR_BACKENDS=headless`, with another `XDG_RUNTIME_DIR`), not in the session in use.
- The keys are in `sway.conf`. Escape must always leave the mode `launcher`, also when Launcher isn't running.

## Changes
- The version is `CFBundleShortVersionString` in `scripts/build.sh`, and for Linux `version` in `linux/Cargo.toml`. They are independent. Raise it for anything a user would notice.
- Update `README.md` when behavior changes.
