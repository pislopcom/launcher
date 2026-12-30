import AppKit
import Carbon.HIToolbox

/// The window switcher
private func checkSwitcher(_ expect: (Bool, String) -> Void) {
    var l = WindowLetters()
    l.update([(9, "Brave Browser"), (3, "Rex"), (5, "Brave Browser"), (7, "Safari"), (0, "Lost")], reserved: ["s"])
    expect(l.of == [3: "r", 5: "b", 7: "a", 9: "f"], "windows get a letter of their app, further ones a key on the home row \(l.of)")
    l.update([(9, "Brave Browser"), (3, "Rex"), (12, "Brave Browser"), (13, "Finder")], reserved: ["s"])
    expect(l.of[9] == "f" && l.of[3] == "r" && l.of[13] == "i" && l.of[12] == "j", "a window keeps its letter, and new ones take what is free \(l.of)")
    l.update((1...40).map { (UInt32($0), "Zed") }, reserved: [])
    expect(l.of.count == 26 && Set(l.of.values).count == 26, "with more windows than letters each letter is used once")

    let items = [exampleWindow(1, "A", "X", .symbol("star")), exampleWindow(2, "B", "X", .symbol("star")), exampleWindow(3, "C", "X", .symbol("star")), exampleWindow(4, "D", "X", .symbol("star"))]
    // Both windows of an app came forward, though only 2 was used.
    expect(Windows.sorted(items, order: [2: 0, 1: 1, 3: 2, 4: 3], recent: [1, 3, 2]).map(\.title) == ["B", "C", "A", "D"], "the window used last comes first, not the one next in front")
    expect(Windows.sorted(items, order: [4: 0, 1: 1, 2: 2, 3: 3], recent: []).map(\.title) == ["D", "A", "B", "C"], "those not used yet are front to back")

    let hub = Hub(usage: Usage(file: nil), prefs: examplePrefs([:])), panel = Panel(hub: hub)
    hub.items[.windows] = items
    expect(panel.target(Hotkey(kVK_ANSI_F, optionKey)) == nil, "letters do nothing outside the switcher")
    panel.startPicking(optionKey)
    let keys = [kVK_ANSI_A, kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_H, kVK_ANSI_J, kVK_ANSI_K, kVK_ANSI_L]
    let there = keys.compactMap { panel.target(Hotkey($0, optionKey)) }
    expect(there.count >= 3 && Set(there.map(\.title)).count == there.count, "with the key held, letters go to windows")
    expect(keys.allSatisfy { panel.target(Hotkey($0, 0)) == nil && panel.target(Hotkey($0, optionKey | shiftKey)) == nil } && panel.target(Hotkey(kVK_ANSI_S, optionKey)) == nil, "letters alone search, and the key of the switcher stays free")
    panel.go(to: nil)
    expect(keys.allSatisfy { panel.target(Hotkey($0, optionKey)) == nil }, "leaving the switcher ends it")

    let p = examplePrefs([:])
    expect(p.clash(p.switchKey, exceptSwitch: true) == nil && p.clash(p.switchKey) == "switching windows", "⌥S is free for the switcher")
    p.shortcuts.append(Shortcut(what: "terminal", key: p.switchKey))
    expect(p.clash(p.switchKey) == "New Terminal Window", "your own shortcut wins over the switcher")

}

private func checkTyping(_ expect: (Bool, String) -> Void) {
    let suite = UUID().uuidString, d = UserDefaults(suiteName: suite)!
    defer { d.removePersistentDomain(forName: suite) }
    let p = Prefs(d), usual = Hotkey(kVK_ANSI_O, controlKey | optionKey)
    expect(!p.typingMode && p.typingKey == usual && p.clash(usual) == "typing mode", "⌃⌥O is free for typing mode at first")
    p.windowKeys["left"] = usual
    expect(p.typingKey == Prefs.none, "a key for going through windows can take ⌃⌥O")
    p.windowKeys["left"] = nil
    let l = Layout.allCases[0].rawValue
    p.layoutKeys[l] = usual
    expect(Prefs(d).typingKey == Prefs.none && p.clash(usual) == "\(l) (Place Windows)", "an existing window shortcut keeps ⌃⌥O")
    p.shortcuts.append(Shortcut(what: "terminal", key: usual))
    expect(p.clash(usual) == "New Terminal Window", "your own shortcut wins over a window shortcut")
    p.layoutKeys = Prefs.usualKeys
    expect(Prefs(d).typingKey == Prefs.none, "an existing shortcut of your own keeps ⌃⌥O")
    p.typingKey = usual
    expect(p.clash(usual) == "typing mode", "a key chosen for typing mode comes before your own shortcuts")
    p.hotkey = usual
    expect(p.clash(usual) == "opening Launcher", "opening Launcher comes first")

    p.hotkey = Hotkey(kVK_ANSI_A, optionKey); p.hotkey2 = Hotkey(kVK_ANSI_B, optionKey | shiftKey)
    p.typingKey = Hotkey(kVK_ANSI_C, optionKey)
    let keep = [p.hotkey, p.hotkey2, p.typingKey]
    let chars = [kVK_ANSI_H, kVK_ANSI_W, kVK_ANSI_E, kVK_ANSI_1, kVK_ANSI_0, kVK_ANSI_Minus, kVK_ANSI_Grave, kVK_ANSI_Period, kVK_ANSI_Keypad9, kVK_ANSI_KeypadPlus, kVK_ISO_Section]
    let other = [kVK_Space, kVK_Return, kVK_Tab, kVK_Escape, kVK_Delete, kVK_ForwardDelete, kVK_LeftArrow, kVK_UpArrow, kVK_F1, kVK_F5, kVK_ANSI_KeypadEnter, kVK_ANSI_KeypadClear]
    for m in [optionKey, optionKey | shiftKey] {
        let stay = keep + other.map { Hotkey($0, m) } + [Hotkey(kVK_ANSI_H, 0), Hotkey(kVK_RightArrow, 0), Hotkey(kVK_ANSI_H, m | controlKey), Hotkey(kVK_ANSI_H, m | cmdKey)]
        let keys = stay + chars.map { Hotkey($0, m) }
        let list = (keys + keep).enumerated().map { ($1, $0) }
        let active = Hotkeys.active(list, typing: true, keep: keep)
        expect(active.map { $0.0 } == stay && active.map { $0.1 } == Array(stay.indices), "typing mode keeps opening, toggle and non-character shortcuts in order (\(m))")
        expect(Hotkeys.active(list, typing: false, keep: keep).map { $0.0 } == keys, "turning typing mode off restores all keys (\(m))")
    }
    let hub = Hub(usage: Usage(file: nil), prefs: p)
    hub.items[.commands] = Commands.read(typingMode: false).filter { $0.id == "typingMode" }; hub.updateTyping()
    expect(["option", "alt", "special characters", "accents"].allSatisfy { hub.search($0, in: .commands).first?.title == "Turn On Typing Mode" }, "find typing mode by what it does")
    p.typingMode = true; hub.updateTyping()
    expect(hub.items[.commands]?.map { $0.title } == ["Turn Off Typing Mode"], "only the command to turn typing mode off remains")
    let q = Prefs(d)
    expect(q.typingMode && [q.hotkey, q.hotkey2, q.typingKey] == keep && q.shortcuts == p.shortcuts && q.layoutKeys == p.layoutKeys, "typing mode and all shortcut choices survive a restart")
    q.typingMode = false; q.typingKey = Prefs.none
    expect(!Prefs(d).typingMode && Prefs(d).typingKey == Prefs.none, "typing mode stays off and its shortcut stays removed")
}

func checkKeys(_ expect: (Bool, String) -> Void) {
    checkSwitcher(expect)
    checkTyping(expect)
    let keys = WindowKey.all.map { Hotkey($0.key, $0.shift ? optionKey | shiftKey : optionKey) }
    expect(Set(keys.map(\.text)).count == keys.count && Set(WindowKey.all.map(\.id)).count == keys.count, "no key for going through windows is used twice")
    let mine = [Shortcut(what: "url:example.com", key: Hotkey(1, optionKey)), Shortcut(what: "path:/Applications/Safari.app", key: nil), Shortcut(what: "command:Lock Screen", key: nil)]
    expect((try? JSONDecoder().decode([Shortcut].self, from: JSONEncoder().encode(mine))) == mine && mine.map(\.name) == ["example.com", "Safari", "Lock Screen"], "your own shortcuts are kept, with their names")
    let taken = Set([Hotkey(kVK_Space, optionKey).text, Hotkey(kVK_Space, cmdKey).text] + keys.map(\.text))
    expect(Shortcut.usual.allSatisfy { !taken.contains($0.key!.text) }, "the standard ones leave Launcher's own keys alone")
    let ids = Set(Commands.read(typingMode: false).map(\.id)); expect(ids.contains("command:New Terminal Window") && ids.contains("command:New Brave Window…") == BrowserSource.brave.installed, "they are commands as well")
    expect(WindowKey.all.allSatisfy { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: nil) != nil }, "their symbols exist")
    // The key filter, with made-up key presses. Without Accessibility nothing is really intercepted.
    if !KeyTap.isOn {
        var ran = 0
        KeyTap.set([(Hotkey(kVK_Tab, cmdKey), { ran += 1 })])
        func press(_ k: Int, _ f: CGEventFlags, _ type: CGEventType = .keyDown, repeatKey: Bool = false) -> Bool {
            guard let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(k), keyDown: type == .keyDown) else { return false }
            e.flags = f
            if repeatKey { e.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
            return KeyTap.take(type, e)
        }
        let taken = [press(kVK_Tab, .maskCommand), press(kVK_Tab, .maskCommand, .keyUp), press(kVK_Tab, []), press(kVK_Tab, [.maskCommand, .maskShift]), press(kVK_ANSI_A, []), press(kVK_ANSI_A, [], .keyUp)]
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect(taken == [true, true, false, false, false, false] && ran == 1, "only chosen keys are taken from macOS")
        let h = kVK_ANSI_H, key = Hotkey(h, optionKey)
        KeyTap.set([(key, {})])
        let down = press(h, .maskAlternate)
        KeyTap.set([])
        expect(down && press(h, .maskAlternate, repeatKey: true) && press(h, [], .keyUp), "a swallowed key stays swallowed until released")
        let passed = !press(h, .maskAlternate)
        KeyTap.set([(key, {})])
        expect(passed && !press(h, .maskAlternate, repeatKey: true) && !press(h, [], .keyUp) && press(h, .maskAlternate) && press(h, [], .keyUp), "a character held while shortcuts return keeps its repeats and key-up")
        KeyTap.set(whileOpen: [(Hotkey(kVK_ANSI_L, cmdKey), { ran += 10 })])
        KeyTap.set([(Hotkey(kVK_Tab, cmdKey), {})]); ran = 0
        func both(_ k: Int) -> Bool { let d = press(k, .maskCommand); return press(k, .maskCommand, .keyUp) && d }
        let before = both(kVK_ANSI_L), tab = both(kVK_Tab), during = both(kVK_ANSI_L), other = both(kVK_ANSI_C)
        _ = press(kVK_Command, [], .flagsChanged)
        let after = both(kVK_ANSI_L)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect(!before && tab && during && !other && !after && ran == 10, "⌘L is only taken from ⌘Tab until ⌘ is let go")
        KeyTap.set(whileOpen: []); KeyTap.set(nil)
    }
}
