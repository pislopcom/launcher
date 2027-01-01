<img src="../docs/slop-seal.png" width="130" align="right" alt="PiSlop seal: 100% certified slop, open source">
<img src="../docs/icon.png" width="128" alt="Launcher icon">

# Launcher for Linux

The window list of [Launcher](../README.md), for [Sway](https://swaywm.org). It doesn't work in GNOME or KDE.
`$mod` S lists the windows of all workspaces, the one used last first. [fuzzel](https://codeberg.org/dnkl/fuzzel) shows the list, so it looks like the rest of your menus.
Your workspaces and windows stay where they are.

This is an early version. Searching for apps, files and everything else is only in the Mac app.

## Install
Needs Rust, Sway and fuzzel. `scripts/build.sh` builds and checks it, puts it in `~/.local`, and sets it to start with Sway. `scripts/uninstall.sh` removes it.

1. In your Sway config, after `set $mod`, add `include ~/.local/share/pislop-launcher/sway.conf`. If you use `$mod` S for something else, take that out.
2. `systemctl --user start pislop-launcher`, and reload Sway.

## Keys
`$mod` S opens the list. Each window has a letter: the first one of an app gets a letter of its name, further ones a key on the home row. A window keeps it until it closes.
- **Keep `$mod` down and press the letter** to go there.
- **Let go and type** to search the windows, then ↩. ↑ ↓ go through the list.
- **`$mod` S ↩** goes to the window used before.
- **⎋**, or `$mod` S again, closes it.

Windows in the scratchpad come last.

## How it works
- Sway tells Launcher which window gets the focus, and when `$mod` S was pressed; it sees no other keys. Between those it does nothing.
- Titles of windows are only given to fuzzel, never stored, and nothing is sent anywhere.
- The only crate it uses directly is `serde_json`.

<p align="center"><a href="https://github.com/pislopcom"><img src="../docs/pislop-banner.gif" width="468" height="60" alt="Welcome to PiSlop: free Mac apps, 100% open source, 100% slop"></a></p>
