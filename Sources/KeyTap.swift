import AppKit
import Carbon.HIToolbox

/// "Override macOS shortcuts": sees each key press before macOS does and takes the chosen ones. Runs only while that is switched on.
/// It compares the key with the list below and forgets it. Nothing is kept or written down.
enum KeyTap {
    private static let lock = NSLock()
    private static var actions: [Int: () -> Void] = [:], held: Set<Int64> = [], tap: CFMachPort?, loop: CFRunLoop?
    /// For the shortcut fields in Settings, so that they can also be given keys such as ⌘Tab
    private static var capture: ((Hotkey) -> Void)?
    /// Keys that count only from ⌘Tab until ⌘ is let go. Switched on here and not on the main thread, so that the next key can't slip through to an app.
    private static var whileOpen: [Int: () -> Void] = [:], isOpen = false
    static func set(whileOpen list: [(Hotkey, () -> Void)]) { lock.lock(); whileOpen = Dictionary(list.map { (code($0.0.code, $0.0.mods), $0.1) }) { a, _ in a }; lock.unlock() }
    static func endWhile() { lock.lock(); isOpen = false; lock.unlock() }
    static var released: () -> Void = {}        // ⌘ was let go
    static var isOn: Bool { lock.lock(); defer { lock.unlock() }; return tap != nil }

    private static func code(_ key: Int, _ mods: Int) -> Int { mods << 16 | key }
    private static func mods(_ f: CGEventFlags) -> Int {
        (f.contains(.maskCommand) ? cmdKey : 0) | (f.contains(.maskAlternate) ? optionKey : 0) | (f.contains(.maskControl) ? controlKey : 0) | (f.contains(.maskShift) ? shiftKey : 0)
    }
    static func set(capture c: ((Hotkey) -> Void)?) { lock.lock(); capture = c; lock.unlock() }
    /// nil switches it off. False if macOS doesn't allow it.
    @discardableResult static func set(_ list: [(Hotkey, () -> Void)]?) -> Bool {
        lock.lock()
        actions = [:]
        for (k, a) in list ?? [] where actions[code(k.code, k.mods)] == nil { actions[code(k.code, k.mods)] = a }
        let running = tap != nil
        lock.unlock()
        if list == nil { stop(); return true }
        return running || start()
    }
    private static func start() -> Bool {
        let wanted = [CGEventType.keyDown, .keyUp, .flagsChanged].reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        guard Windows.allowed, let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: wanted, callback: { _, type, e, _ in
            KeyTap.take(type, e) ? nil : Unmanaged.passUnretained(e)
        }, userInfo: nil) else { return false }
        lock.lock(); tap = t; lock.unlock()
        // A thread of its own: typing must never wait for the rest of Launcher.
        let thread = Thread {
            lock.lock(); loop = CFRunLoopGetCurrent(); lock.unlock()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            CFRunLoopRun()
        }
        thread.qualityOfService = .userInteractive; thread.name = "keys"; thread.start()
        return true
    }
    private static func stop() {
        lock.lock(); let t = tap, l = loop; tap = nil; loop = nil; held = []; lock.unlock()
        if let t { CGEvent.tapEnable(tap: t, enable: false); CFMachPortInvalidate(t) }
        if let l { CFRunLoopStop(l) }
    }
    /// True if the key is taken and nothing else should see it.
    static func take(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock(); let t = tap; lock.unlock()
            if let t { CGEvent.tapEnable(tap: t, enable: true) }
            return false
        }
        let key = e.getIntegerValueField(.keyboardEventKeycode)
        if type == .flagsChanged { if (key == 55 || key == 54) && !e.flags.contains(.maskCommand) { endWhile(); DispatchQueue.main.async { released() } }; return false }
        lock.lock(); defer { lock.unlock() }
        if type == .keyUp { return held.remove(key) != nil }
        // A change of shortcuts must leave repeats and the key-up with whoever got the key-down.
        let m = mods(e.flags), passing = isOpen ? whileOpen[code(Int(key), m)] : nil
        if e.getIntegerValueField(.keyboardEventAutorepeat) != 0 {
            guard held.contains(key) else { return false }
            if capture == nil, let a = passing ?? (key == kVK_Tab ? actions[code(Int(key), m)] : nil) { DispatchQueue.main.async(execute: a) }
            return true
        }
        held.remove(key)
        if let c = capture, m & ~shiftKey != 0 { held.insert(key); DispatchQueue.main.async { c(Hotkey(Int(key), m)) }; return true }
        guard capture == nil, let a = passing ?? actions[code(Int(key), m)] else { return false }
        if key == kVK_Tab, m & cmdKey != 0, !whileOpen.isEmpty { isOpen = true }
        held.insert(key)
        DispatchQueue.main.async(execute: a)
        return true
    }
}
