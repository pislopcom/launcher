# Launcher for Linux

The part of [Launcher](../README.md) that switches windows, for [Sway](https://swaywm.org). It doesn't work in GNOME or KDE.
You see an icon for each open window in the bar, with a number, and no workspaces: each new window gets the whole screen.
Launcher only does the keys and the order. [Waybar](https://github.com/Alexays/Waybar) shows the icons and
[fuzzel](https://codeberg.org/dnkl/fuzzel) the list.

This is an early version. Searching for apps, files and everything else is only in the Mac app.

## Install
Needs Rust, Sway, Waybar with several pictures in its `image` module (tested with 0.16), fuzzel and `pkill`. `scripts/build.sh` builds and checks it, puts it
in `~/.local`, and sets it to start with Sway. `scripts/uninstall.sh` removes it.

1. In your Sway config, after `set $mod`, take out your own shortcuts for the keys below and add
   `include ~/.local/share/pislop-launcher/sway.conf`
2. In Waybar's config, put `"image#windows"` in `modules-left` in place of `"sway/workspaces"`, and add:
   ```json
   "image#windows": { "multiple": true, "exec": "~/.local/bin/pislop-launcher --icons", "size": 26, "signal": 8 }
   ```
3. Copy `waybar.css` to Waybar's `style.css`. The numbers are light, for a dark bar.
4. `systemctl --user start pislop-launcher`, and reload Sway.

## Keys
With `$mod` as the key you use for Sway:

| Key | Does |
|---|---|
| `$mod` 1–9, 0 | Goes to one of the first ten windows |
| `$mod` H, L | Goes to the window before or after, and around at the ends |
| `$mod` J, K | Goes to the row below or above; with a single row, on and back |
| `$mod` ⇧ H J K L | Moves the icon of the window in use, also to a new row |
| `$mod` ⇥ | Goes to the window used before |
| `$mod` S | Lists the windows, the one used last first, each with a letter |
| `$mod` ⌃ ←, → | Puts the window beside the one used before |
| `$mod` ⌃ ↩ | Gives it the whole screen again |

In the list, keep `$mod` down and press a letter to go there, or `$mod` ↩ for the window used before. Or let go and type to search, then ↩.
A window keeps its letter until it closes. A click on an icon goes to its window.

## How it works
- Sway can't be without workspaces, so each new window gets one of its own that you never see. Dialogs and other floating windows stay where they open.
  At the first start, windows that share a workspace are taken apart. Those you put side by side stay so.
- When you close the window in use, the one used before comes to the front, first on the same screen.
- Windows in Sway's scratchpad are dimmed. H J K L pass over them, and their number shows them.
- Sway tells Launcher which of its keys was pressed; it sees no others. While Launcher isn't running, its keys do nothing.
- The order is kept in `$XDG_RUNTIME_DIR/pislop-launcher` until you log out. Titles of windows are only given to fuzzel, never stored, and nothing is sent anywhere.
- Scripts can use the same words as `sway.conf`: `swaymsg -t send_tick 'launcher window 3'`.
- The only crate it uses directly is `serde_json`.

Not there yet: the fixed places of “Always first”, and the colors of Brave profiles.
