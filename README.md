<img src="docs/slop-seal.png" width="130" align="right" alt="PiSlop seal: 100% certified slop, open source">
<img src="docs/icon.png" width="128" alt="Launcher icon">

# Launcher

A fast search panel for the Mac, in the way of Alfred, that also switches and places windows. Press ⌘Space or ⌥Space.
For ⌘Space, first turn off Spotlight's shortcut in System Settings, under Keyboard.

`scripts/build.sh` builds and checks the app, moves it to `~/Applications`, and starts it on first install or if it was running.
Needs macOS 14 or later and only the Command Line Tools. `scripts/uninstall.sh` removes it.
Without a signing certificate, macOS forgets Launcher's permissions with each new build. `scripts/make-certificate.sh`, run once before
building, makes one in your login keychain that is only for signing code on this Mac.

On Linux with Sway, the window list of ⌥S is there too, as a program of its own: see [`linux/`](linux/README.md). The rest of this page is about the Mac.

| Tab | Finds |
|---|---|
| Apps | Installed apps |
| Windows | Open windows of every app, also in other Spaces, and tabs in Terminal, iTerm and Finder |
| Rex | Panes in the Rex terminal, by title, program, folder and session |
| Crowsnest | The pages of [Crowsnest](https://github.com/pislopcom/crowsnest) |
| Tabs, Bookmarks, History | Open tabs, bookmarks and history in Brave, Google Chrome and Safari. In Brave and Chrome, bookmarks and history open in their own profile |
| Folders, Files | By name, in the places and of the types you choose |
| Settings | Pages of System Settings, and the options in them |
| Commands | Arrange windows, lock, sleep, restart, empty the Trash, quit apps |
| Clipboard | Texts you copied. Off until you switch it on |

Settings (⌘,) has, for each of these: in the main results, only in its own tab, or off. What is off is not read. Only installed browsers are listed. Tabs for Rex and Crowsnest are only there if that app is installed.
Under General, choose where folders and new terminal windows open: Rex, Terminal, iTerm or Ghostty. It starts with Rex if installed, otherwise Terminal.
Ghostty may open a folder in a tab. A new window starts another copy of Ghostty.

## Keys
- **⌃⌥O** turns typing mode on or off. While it’s on, ⌥ and ⌥⇧ with a character key type characters such as å, ∂, ¡ and accents. ⌥Space, ⌥↩ and the keys for opening Launcher and switching typing mode still work.
  You can also search for “typing mode” or choose Typing Mode in the menu bar. It stays on until you turn it off, even after a restart. Change or remove the shortcut under General in Settings. If ⌃⌥O is already in use in Launcher, choose another key there.
- **↩** opens, **⌘1–9** opens that result, **⌘↩** shows in Finder, **⌥↩** opens a folder in your terminal or puts a window beside the current one, **⌘C** copies the path or link.
- **→** looks inside a folder, or lists everything you can do with the result; **←** goes back. **⌘K** lists the actions for folders too.
- **⇥** goes to the next tab. The start of a tab's name and then ⇥ goes straight there: `boo⇥`. Backspace returns.
- **Space** in an empty search goes to Files. `~/` or `/` browses from there, with everything in each folder.
- Convert units with `10 km in miles`, `72 f in c`, `5 lb to kg` or `1.5 gb in mb`. Temperatures are shown in °C, °F or K. Press ↩ to copy the result. Length, mass, temperature, volume, area, speed, time, data, energy and pressure work offline. A GB is 1,000 MB and a GiB is 1,024 MiB.
- Also: sums (`15% of 80`), `define word`, and web searches by keyword (`w`, `g`, `yt`, …; editable). When nothing is found, Launcher tries small spelling changes in titles (`safrai` for Safari) and offers web searches. For files, folders and history, spelling changes are tried only in their own tabs.
- Under Web Search in Settings, choose the browser for web searches and addresses you type. It starts with the default browser. For Brave and Chrome, use the last profile, choose one by name or have Launcher ask each time. Press **→** on a result to choose a browser or profile just this once.

## Switching windows
**⌥S** lists the open windows, the one used last first. Each has a letter.
- **Keep ⌥ down and press the letter** to go there: ⌥S B for Brave, ⌥S R for Rex. The first window of an app gets a letter of its name, further ones a key on the home row. A window keeps its letter until it closes.
- **Let go of ⌥ and type** to search the windows, then ↩.
- **⌥S ↩** goes back to the window before. ⌥S again, or ↑ ↓, goes through the list.

Change ⌥S in Settings, under General. In typing mode it is paused.

**⌘Tab** switches windows too, with "Override macOS shortcuts" on. Pressed quickly, it goes to the window before. Keep ⌘ down to see all windows as large icons, the one used last first, with the title of the selected one:
- **⇥**, **L** or **→** goes on, **⇧⇥**, **H** or **←** goes back. Letting go of ⌘ goes to the selected window.
- **1–9** goes straight to a window. The numbers are those of the small icons at the top right.
- **⎋** closes it. A click on an icon works as well.

Windows in other Spaces are included. Minimized ones and those of hidden apps come last.

## Going through windows
The windows of the current Space are in rows. They start in a single one, in the order they were opened:
- **⌥H J K L** goes left, down, up and right, and around at the ends. With a single row, ⌥K and ⌥J go back and on too.
- **⌥⇧H J K L** moves the current window among the icons: along its row, or to the row above or below. Past the first or last row it gets a new one. A new window goes to the end of the row in use.
- **⌥1–9** and **⌥0** go straight to one of the first ten.
- Small icons at the top right, below the menu bar, show the rows with the numbers. The current window is marked. Click an icon to go there. **⌥B**, or Window Icons in the menu bar, shows and hides them. They aren't shown over an app in full screen, also if it has a full screen of its own, such as VLC. Drag them by the dots at the left to put them elsewhere, also in the menu bar, where they cover what is below them. A double click there puts them back.

With several Brave profiles, a dot on the icon of a Brave window has the color of its profile, here and in ⌘Tab.

Under "Always first" in Settings, Browse Windows, choose apps and Brave profiles that always have the first numbers. While one has no window, its icon is dimmed, and its number or a click opens it; ⌥H J K L pass over it. With several windows of one, the one opened first has the place. The others are in the rows as usual.

Windows only come to the front. They are never moved or resized. Minimized windows and those of hidden apps stay in their place with a dimmed icon: their number or a click brings them back, and ⌥H J K L pass over them. All windows keep their place when Launcher starts again. Switch it off or change its keys in Settings, under Browse Windows. In typing mode the keys are paused.

## Your own shortcuts
Under Shortcuts in Settings: a key for an app, folder, file, web address, command, or a new terminal or Brave window. They work in every app. To begin with:
- **⌥↩** opens a new terminal window.
- **⌥W** opens a new Brave window, if Brave is installed, after you choose the profile. The one used last comes first, so ⌥W ↩ opens that one. A shortcut can also always open the same profile.

## Placing windows
One window at a time, only when you ask for it. Launcher never arranges windows by itself.
⌃⌥ with an arrow for halves (again for two thirds and one third), U I J K for corners, D F G for thirds, E T for two thirds, ↩ to maximize, C to center, ⌫ to restore,
⌃⌥⌘→ for the next display. The same as in Rectangle, and each can be changed. By name in the search as well, or with → on any window in the list.
“All Windows in a Grid” does it once for every window on the display. The gaps around placed windows are in Settings, under Place Windows.

## Override macOS shortcuts
In Settings, off at first. It takes keys that macOS keeps for itself, and makes ⌘Tab switch windows. While it is on, Launcher sees every key press first,
compares it with your shortcuts and forgets it (`Sources/KeyTap.swift`). It doesn't work while a password is typed.

## How it works
- Everything searchable is in memory. A search looks at all of it, in a few milliseconds. `Launcher --measure` prints counts and times.
- Folders are read once at the start; after that macOS reports which folder changed and only that one is read again. Hidden folders, `~/Library`, packages, `node_modules`,
  Cargo's `target`, `~/go/pkg`, bare git repositories, Python environments and folders marked as a cache (`CACHEDIR.TAG`) are left out.
- The rest is read again when the panel opens, and what was known before is shown until then. Nothing else runs in the background, except the clipboard watcher if it is on, and keeping track of which window is in use: macOS reports changes in the app in front, and while the window icons are shown Launcher also looks each second whether other windows are on the screen.
- **Windows** need Accessibility. Windows in other Spaces are found through two functions Apple doesn't document (`Sources/Windows.swift`).
- **Tabs** need permission to control each browser. Private windows in Brave and Chrome are left out. Safari tabs are off by default. Turn on **Include Safari tabs** under What to Search to list them. Safari doesn’t identify private windows, so their tabs may appear too.
- **Bookmarks and history** come from the browsers’ files. Launcher reads the newest 5,000 pages per profile in Brave and Chrome and 5,000 in Safari. It doesn’t distinguish Safari profiles. It reads history without saving a copy to disk.
  macOS protects these files, so Launcher needs Full Disk Access for them and for the names of the profiles. It offers this once, and in Settings under General: drag its icon into the list, switch it on and reopen Launcher.
- **Crowsnest** has no links to its pages, so Launcher presses its View menu. The names are listed in `Sources/Apps.swift`: update them when Crowsnest gets a new page.
- **Rex** is used through its command line tool. To switch sessions, it needs Remote Control turned on in its Settings, under General.
- To rank results such as apps, folders and commands, Launcher keeps counts, last-opened times and the queries you used to choose them in `~/Library/Application Support/Launcher/usage.json`. “Forget” in Settings deletes it. Launcher excludes bookmarks, history, tabs, web searches and typed addresses, and removes old entries for them when it loads the file. Copied texts are never written to disk.
- Nothing is sent anywhere, except a web search you choose.

## Checks
`Launcher --check` tests everything that needs no permission. `Launcher --render <dir>` saves pictures of the panel and settings in light and dark. Windows of other apps, dragging, and taking keys from macOS are only tested by hand. `scripts/build.sh --no-install` leaves the app in `build/`: delete it afterwards.

## Bugs and ideas
Open an issue. Pull requests are turned off.

## License
[MIT](LICENSE)

<p align="center"><a href="https://github.com/pislopcom"><img src="docs/pislop-banner.gif" width="468" height="60" alt="Welcome to PiSlop: free Mac apps, 100% open source, 100% slop"></a></p>
