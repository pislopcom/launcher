import SwiftUI
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    let hub = Hub(usage: Usage(file: supportFolder.appendingPathComponent("usage.json")))
    lazy var panel = Panel(hub: hub)
    private var status: NSStatusItem?, settings: NSWindow?, waiting: Timer?
    private lazy var notice = Notice()
    private lazy var strip = Strip()
    private lazy var commandTab = CommandTab()

    func applicationDidFinishLaunching(_ n: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = menu()
        panel.openSettings = { [weak self] in self?.showSettings() }
        // Choices often change several at a time; apply them once.
        hub.prefs.changed = { [weak self] in
            guard let self else { return }
            NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(self.apply), object: nil)
            self.perform(#selector(self.apply), with: nil, afterDelay: 0.4)
        }
        hub.prefs.keysChanged = { [weak self] in DispatchQueue.main.async { self?.setKeys() } }
        hub.prefs.typingChanged = { [weak self] in
            guard let self else { return }
            self.setKeys(); self.showStatus(); self.hub.updateTyping()
            self.notice.show(self.hub.prefs.typingMode ? "Typing mode on: ⌥ types characters" : "Typing mode off")
        }
        WindowStack.shared.changed = { [weak self] s in self?.strip.update(s) }
        WindowStack.shared.stepped = { [weak self] t in if let self, !self.strip.isOn { self.notice.show(t) } }
        commandTab.others = { [weak self] in (self?.hub.items[.windows] ?? []).compactMap(\.window) }
        Browser.choose = { [weak self] title, items in DispatchQueue.main.async { self?.panel.choose(title, items) } }
        Brave.choose = { [weak self] in DispatchQueue.main.async { self?.panel.choose("New Brave window: which profile?", Brave.profileItems()) } }
        KeyTap.released = { [weak self] in self?.commandTab.released() }
        apply(); setKeys(); WindowStack.shared.set(pins: hub.prefs.pins); WindowStack.shared.start()
        _ = Login.on            // macOS opens the copy that last asked for this at login: make that the one in use.
        Setup.shared.offer()
        if !UserDefaults.standard.bool(forKey: "started") { UserDefaults.standard.set(true, forKey: "started"); showSettings() }
    }
    @objc private func apply() {
        hub.configure(); panel.makeChips(); panel.update(keep: true)
        if hub.prefs.menuBar, status == nil {
            let s = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength), m = NSMenu()
            for (t, a, k) in [("Search…", #selector(search), ""), ("Typing Mode", #selector(toggleTyping), ""), ("Window Icons", #selector(toggleStrip), ""), ("Settings…", #selector(showSettings), ","), ("Quit Launcher", #selector(quit), "q")] { m.addItem(withTitle: t, action: a, keyEquivalent: k).target = self }
            s.menu = m; status = s; showStatus(); showStrip()
        } else if !hub.prefs.menuBar, let s = status { NSStatusBar.system.removeStatusItem(s); status = nil }
    }
    private func showStatus() {
        let typing = hub.prefs.typingMode
        status?.menu?.item(withTitle: "Typing Mode")?.state = typing ? .on : .off
        status?.button?.image = NSImage(systemSymbolName: typing ? "keyboard" : "text.magnifyingglass", accessibilityDescription: typing ? "Launcher, typing mode" : "Launcher")
    }

    private func setKeys() {
        let opening = [hub.prefs.hotkey, hub.prefs.hotkey2].filter { $0 != Prefs.none }, typingKey = hub.prefs.typingKey
        var all: [(Hotkey, () -> Void)] = opening.map { ($0, { [weak self] in self?.panel.toggle() }) }
        // First come, first served: what comes earlier here wins. `Prefs.clash` tells the user in the same order.
        if typingKey != Prefs.none { all.append((typingKey, { [weak self] in self?.toggleTyping() })) }
        for s in hub.prefs.shortcuts { if let k = s.key { all.append((k, { [weak self] in
            // In the panel, ⌥↩ has a meaning of its own.
            if k == Hotkey(kVK_Return, optionKey), let p = self?.panel, p.isOpen { p.alternative(); return }
            DispatchQueue.global(qos: .userInteractive).async { if let e = s.run(), !e.isEmpty { DispatchQueue.main.async { self?.panel.show(message: e) } } }
        })) } }
        if hub.prefs.switchKey != Prefs.none { all.append((hub.prefs.switchKey, { [weak self] in self?.panel.pickWindow() })) }
        for b in hub.prefs.browseKeys { all.append((b.key, { switch b.does { case .go(let d): WindowStack.shared.step(d); case .move(let d): WindowStack.shared.move(d); case .window(let n): WindowStack.shared.jump(n) } })) }
        if hub.prefs.browse && hub.prefs.stripKey != Prefs.none { all.append((hub.prefs.stripKey, { [weak self] in self?.toggleStrip() })) }
        showStrip()
        if hub.prefs.layoutKeysOn {
            for l in Layout.allCases { if let k = hub.prefs.layoutKeys[l.rawValue] {
                all.append((k, { [weak self] in DispatchQueue.global(qos: .userInteractive).async {
                    let error = WindowManager.apply(l)
                    // The panel only for what you can do something about, not for "no window here".
                    if error != nil { DispatchQueue.main.async { if Windows.allowed { NSSound.beep() } else { self?.panel.show(message: error) } } }
                } }))
            } }
        }
        all = Hotkeys.active(all, typing: hub.prefs.typingMode, keep: opening + [typingKey])
        // In the window switcher a letter goes to its window, also if it is a shortcut elsewhere.
        all = all.map { k, action in (k, { [weak self] in if self?.panel.pick(k) != true { action() } }) }
        // Both ways: while a password field is in use only the first one works.
        hub.prefs.refused = Hotkeys.set(all)
        waiting?.invalidate(); waiting = nil
        guard hub.prefs.override else { KeyTap.set(nil); return }
        KeyTap.set(whileOpen: hub.prefs.switcher ? commandTab.keys : [])
        if hub.prefs.switcher {
            for (mods, by) in [(cmdKey, 1), (cmdKey | shiftKey, -1)] { all.append((Hotkey(kVK_Tab, mods), { [weak self] in self?.panel.close(); self?.hub.refreshWindows(); self?.commandTab.press(by) })) }
        }
        if !KeyTap.set(all) { waiting = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in if Windows.allowed { self?.setKeys() } } }
    }
    private func showStrip() {
        let p = hub.prefs, item = status?.menu?.item(withTitle: "Window Icons")
        strip.set(on: p.browse && p.strip, keys: p.stripKeys)
        item?.isHidden = !p.browse; item?.state = p.strip ? .on : .off
    }
    @objc private func toggleStrip() { hub.prefs.strip.toggle() }
    @objc private func toggleTyping() { hub.prefs.typingMode.toggle() }
    @objc private func search() { panel.show() }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func showSettings() {
        hub.refreshBrowsers(); Setup.shared.read()
        if settings == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(forget: { [weak self] in self?.hub.usage.forget() })))
            w.styleMask = [.titled, .closable]; w.title = "Launcher Settings"
            w.collectionBehavior = .moveToActiveSpace
            // The view has no size until it is drawn, so the window gets it here. Otherwise it is centered as a point and grows out of place.
            w.setContentSize(SettingsView.size)
            settings = w
            center(w)
            w.isReleasedWhenClosed = false
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in self?.settings = nil }
        }
        NSApp.activate(ignoringOtherApps: true)
        settings?.makeKeyAndOrderFront(nil)
    }
    /// In the middle of the display the pointer is on.
    private func center(_ w: NSWindow) {
        guard let s = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame else { return }
        w.setFrameOrigin(NSPoint(x: (s.midX - w.frame.width / 2).rounded(), y: (s.midY - w.frame.height / 2).rounded()))
    }
    /// Opening Launcher again, as from Finder
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { if !hasVisibleWindows { panel.show() }; return false }

    private func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let m = NSMenu(title: title), i = NSMenuItem()
            for (t, a, k) in items { m.addItem(withTitle: t, action: a, keyEquivalent: k) }
            i.submenu = m; bar.addItem(i)
        }
        add("Launcher", [("Quit Launcher", #selector(NSApplication.terminate(_:)), "q")])
        // Without this menu, ⌘V and the like do nothing in text fields.
        add("Edit", [("Undo", Selector(("undo:")), "z"), ("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }
}

func option(_ name: String) -> String? {
    let a = CommandLine.arguments
    guard let i = a.firstIndex(of: name), a.count > i + 1 else { return nil }
    return a[i + 1]
}

let app = NSApplication.shared
if let f = option("--render-app-icon") { try renderAppIcon(to: f); exit(0) }
if CommandLine.arguments.contains("--check") {
    // Accessibility only answers for an app that runs.
    app.setActivationPolicy(.accessory)
    RunLoop.main.perform { runChecks() }        // not from the main queue, which the checks themselves wait for
    app.run()
}
if CommandLine.arguments.contains("--measure") { measure() }
if let f = option("--render") { app.setActivationPolicy(.accessory); render(to: f) }

/// Held until the app ends, also after a crash. False if another copy has it.
func isOnlyCopy() -> Bool {
    let lock = open(supportFolder.appendingPathComponent("running.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    return lock < 0 || flock(lock, LOCK_EX | LOCK_NB) == 0 || errno != EWOULDBLOCK
}
if !isOnlyCopy() {
    // Opening the running copy again makes it show its panel.
    let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").first { $0 != .current }
    if let path = other?.bundleURL?.path { _ = Shell.run("/usr/bin/open", [path]) }
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.run()
