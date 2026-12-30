import AppKit
import Carbon.HIToolbox

struct Hotkey: Codable, Hashable {
    var code: Int, mods: Int        // Carbon's numbers
    init(_ code: Int, _ mods: Int) { self.code = code; self.mods = mods }
    init(_ e: NSEvent) {
        let f = e.modifierFlags
        self.init(Int(e.keyCode), (f.contains(.command) ? cmdKey : 0) | (f.contains(.option) ? optionKey : 0) | (f.contains(.control) ? controlKey : 0) | (f.contains(.shift) ? shiftKey : 0))
    }
    /// Carbon puts the letters, digits and punctuation (including ISO §) on either side of Return.
    var typesWithOption: Bool {
        guard mods == optionKey || mods == (optionKey | shiftKey) else { return false }
        switch code {
        case kVK_ANSI_A...kVK_ANSI_P, kVK_ANSI_L...kVK_ANSI_Period, kVK_ANSI_Grave,
             kVK_ANSI_Keypad0...kVK_ANSI_Keypad7, kVK_ANSI_Keypad8, kVK_ANSI_Keypad9,
             kVK_ANSI_KeypadDecimal, kVK_ANSI_KeypadMultiply, kVK_ANSI_KeypadPlus,
             kVK_ANSI_KeypadDivide, kVK_ANSI_KeypadMinus, kVK_ANSI_KeypadEquals,
             kVK_JIS_KeypadComma, kVK_JIS_Yen, kVK_JIS_Underscore: return true
        default: return false
        }
    }
    var text: String {
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Delete: "⌫", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Tab: "⇥", kVK_Escape: "⎋"]
        return (mods & controlKey != 0 ? "⌃" : "") + (mods & optionKey != 0 ? "⌥" : "") + (mods & shiftKey != 0 ? "⇧" : "") + (mods & cmdKey != 0 ? "⌘" : "") + (named[code] ?? letter)
    }
    /// The letter on the key, whatever is held with it
    var plain: Character? { let l = letter.lowercased(); return l.count == 1 ? l.first : nil }
    /// What the key types on the current keyboard
    private var letter: String {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data
        var dead: UInt32 = 0, n = 0, chars = [UniChar](repeating: 0, count: 4)
        data.withUnsafeBytes { b in
            _ = UCKeyTranslate(b.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), UInt32(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &chars)
        }
        let s = String(utf16CodeUnits: chars, count: n).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return s.isEmpty ? "key \(code)" : s.uppercased()
    }
}

/// Shortcuts that work in every app. Carbon's are the only ones that need no permission.
enum Hotkeys {
    private static var refs: [EventHotKeyRef] = [], actions: [UInt32: () -> Void] = [:], installed = false

    /// Opening Launcher and switching typing mode always come first.
    static func active<T>(_ list: [(Hotkey, T)], typing: Bool, keep: [Hotkey]) -> [(Hotkey, T)] {
        var seen: Set<Hotkey> = []
        return list.filter { k, _ in seen.insert(k).inserted && (!typing || !k.typesWithOption || keep.contains(k)) }
    }

    /// Replaces all of them. Returns the ones macOS refused.
    @discardableResult static func set(_ list: [(Hotkey, () -> Void)]) -> [Hotkey] {
        if !installed {
            installed = true
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetEventDispatcherTarget(), { _, e, _ in
                var id = EventHotKeyID()
                GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                Hotkeys.actions[id.id]?()
                return noErr
            }, 1, &type, nil, nil)
        }
        refs.forEach { UnregisterEventHotKey($0) }; refs = []; actions = [:]
        var refused: [Hotkey] = []
        for (i, (k, action)) in list.enumerated() {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4C4E4348, id: UInt32(i + 1))
            if RegisterEventHotKey(UInt32(k.code), UInt32(k.mods), id, GetEventDispatcherTarget(), 0, &ref) == noErr, let ref { refs.append(ref); actions[id.id] = action } else { refused.append(k) }
        }
        return refused
    }
}
