import AppKit
import CoreServices

/// 2*(3+4)^2, 15% of 80, sqrt(2)
enum Calculator {
    static func result(_ s: String) -> String? {
        // Something to work out, not just a number
        guard s.contains(where: \.isNumber), s.dropFirst().contains(where: { "+-*/^%×÷(".contains($0) }) || s.contains("pi") else { return nil }
        var p = Parser(Array(s.lowercased().replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "% of ", with: "%*").filter { $0 != " " && $0 != "," }))
        guard let v = p.sum(), p.i == p.s.count, v.isFinite else { return nil }
        return format(v)
    }
    static func format(_ v: Double, digits: Int = 12) -> String? {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.numberStyle = .decimal; f.usesGroupingSeparator = false
        f.usesSignificantDigits = true; f.maximumSignificantDigits = digits
        return abs(v) >= 1e15 || (v != 0 && abs(v) < 1e-9) ? "\(v)" : f.string(from: v as NSNumber)
    }
    private struct Parser {
        let s: [Character]; var i = 0, depth = 0
        init(_ s: [Character]) { self.s = s }
        mutating func take(_ c: Character) -> Bool { if i < s.count && s[i] == c { i += 1; return true }; return false }
        mutating func sum() -> Double? {
            depth += 1; defer { depth -= 1 }
            guard depth < 60, var v = product() else { return nil }
            while true {
                if take("+") { guard let r = product() else { return nil }; v += r }
                else if take("-") { guard let r = product() else { return nil }; v -= r }
                else { return v }
            }
        }
        mutating func product() -> Double? {
            guard var v = signed() else { return nil }
            while true {
                if take("*") { guard let r = signed() else { return nil }; v *= r }
                else if take("/") { guard let r = signed() else { return nil }; v /= r }
                else { return v }
            }
        }
        mutating func signed() -> Double? {
            depth += 1; defer { depth -= 1 }
            guard depth < 60 else { return nil }
            if take("-") { return signed().map { -$0 } }
            guard let b = value() else { return nil }
            if take("^") { return signed().map { pow(b, $0) } }      // before minus, and from the right: -2^2 = -4
            return b
        }
        mutating func value() -> Double? {
            var v: Double?
            if take("(") { v = sum(); guard take(")") else { return nil } }
            else if i < s.count, s[i].isLetter {
                var name = ""
                while i < s.count, s[i].isLetter { name.append(s[i]); i += 1 }
                if name == "pi" { v = .pi } else if name == "e" { v = M_E } else {
                    let f: [String: (Double) -> Double] = ["sqrt": sqrt, "sin": sin, "cos": cos, "tan": tan, "ln": log, "log": log10, "abs": abs, "round": { $0.rounded() }]
                    guard let f = f[name], take("("), let x = sum(), take(")") else { return nil }
                    v = f(x)
                }
            } else {
                var n = ""
                while i < s.count, s[i].isASCII, s[i].isNumber || s[i] == "." { n.append(s[i]); i += 1 }
                v = Double(n)
            }
            while v != nil, take("%") { v! /= 100 }
            return v
        }
    }
}

struct Engine: Codable, Identifiable, Equatable {
    var id = UUID(), name: String, keyword: String, url: String
    static let usual = [Engine(name: "Brave Search", keyword: "b", url: "https://search.brave.com/search?q={query}"), Engine(name: "Google", keyword: "g", url: "https://www.google.com/search?q={query}"),
        Engine(name: "Wikipedia", keyword: "w", url: "https://en.wikipedia.org/w/index.php?search={query}"), Engine(name: "YouTube", keyword: "yt", url: "https://www.youtube.com/results?search_query={query}"),
        Engine(name: "GitHub", keyword: "gh", url: "https://github.com/search?q={query}"), Engine(name: "Maps", keyword: "maps", url: "https://maps.apple.com/?q={query}")]
    func link(_ q: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return url.replacingOccurrences(of: "{query}", with: q.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
    }
    func item(_ q: String, in browser: Browser) -> Item {
        browser.item("web:\(id)", q.isEmpty ? "Search \(name)…" : "Search \(name) for “\(q)”", "magnifyingglass", link(q))
    }
}

enum Definition {
    static func item(_ word: String) -> Item? {
        guard !word.isEmpty, let d = DCSCopyTextDefinition(nil, word as CFString, CFRange(location: 0, length: (word as NSString).length))?.takeRetainedValue() as String? else { return nil }
        let link = "dict://" + (word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "")
        return Item(.commands, id: "define", title: word, subtitle: String(d.replacingOccurrences(of: "\n", with: " ").prefix(300)), icon: .symbol("character.book.closed"), url: link, tag: "Dictionary")
    }
}

enum Commands {
    static func typing(_ on: Bool) -> Item {
        Item(.commands, id: "typingMode", title: on ? "Turn Off Typing Mode" : "Turn On Typing Mode", words: "option alt special characters accents", icon: .symbol("keyboard")) {
            DispatchQueue.main.async { Prefs.shared.typingMode = !on }; return nil
        }
    }
    static func read(typingMode: Bool = Prefs.isTyping) -> [Item] {
        func c(_ name: String, _ symbol: String, _ words: String = "", _ action: @escaping () -> String?) -> Item {
            Item(.commands, id: "command:" + name, title: name, subtitle: "", words: words, icon: .symbol(symbol), action: action)
        }
        func script(_ s: String) -> String? {
            let r = Shell.run("/usr/bin/osascript", ["-e", s], timeout: 60)
            return r.ok ? nil : r.err
        }
        let system = [
            c("New Terminal Window", "terminal", "rex shell") { TerminalApp.current.open() },
            c("New Brave Window…", "globe", "browser profile") { Brave.choose(); return nil },
            c("Lock Screen", "lock", "system") {
                guard let lib = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_LAZY), let f = dlsym(lib, "SACLockScreenImmediate") else { return "macOS didn’t lock the screen." }
                _ = unsafeBitCast(f, to: (@convention(c) () -> Int32).self)()
                return nil
            },
            c("Sleep", "moon.zzz", "system") { let r = Shell.run("/usr/bin/pmset", ["sleepnow"]); return r.ok ? nil : r.err },
            c("Turn Display Off", "display", "system sleep") { let r = Shell.run("/usr/bin/pmset", ["displaysleepnow"]); return r.ok ? nil : r.err },
            c("Start Screen Saver", "sparkles.tv", "system") { Open.app("com.apple.ScreenSaver.Engine") },
            c("Switch Light or Dark", "circle.lefthalf.filled", "system appearance theme mode") { script("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode") },
            // macOS asks before it does these three.
            c("Restart…", "arrow.clockwise", "system reboot") { script("tell application \"loginwindow\" to «event aevtrrst»") },
            c("Shut Down…", "power", "system") { script("tell application \"loginwindow\" to «event aevtrsdn»") },
            c("Log Out…", "rectangle.portrait.and.arrow.right", "system") { script("tell application \"loginwindow\" to «event aevtlogo»") },
            c("Empty Trash…", "trash", "system") {
                let yes = DispatchQueue.main.sync { () -> Bool in
                    let a = NSAlert()
                    a.messageText = "Empty the Trash?"; a.informativeText = "What is in it can’t be brought back."
                    a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Empty Trash").hasDestructiveAction = true
                    NSApp.activate(ignoringOtherApps: true)
                    return a.runModal() == .alertSecondButtonReturn
                }
                return yes ? script("tell application \"Finder\" to empty trash") : nil
            }]
        let layouts = Layout.allCases.map { l in
            Item(.commands, id: "layout:" + l.rawValue, title: l.rawValue, subtitle: l == .grid ? "Every window on this display" : "The window you are in", words: "window arrange", icon: .symbol(l.symbol)) { WindowManager.apply(l) }
        }
        let quit = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }.map { a in
            Item(.commands, id: "quit:\(a.bundleIdentifier ?? "")", title: "Quit \(a.localizedName ?? "")", icon: .file(a.bundleURL?.path ?? ""), weight: -40) { a.terminate() ? nil : "It didn’t quit." }
        }
        return [typing(typingMode)] + layouts + system.filter { $0.id != "command:New Brave Window…" || BrowserSource.brave.installed } + quit
    }
}

/// Texts copied while Launcher runs. Only in memory, and only if switched on.
final class Clipboard {
    private(set) var items: [Item] = []
    private var timer: Timer?, seen = 0
    var changed: () -> Void = {}
    /// Password managers mark what they copy with these.
    private static let secret = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword"].map { NSPasteboard.PasteboardType($0) }

    func set(on: Bool) {
        guard on != (timer != nil) else { return }
        timer?.invalidate(); timer = nil; items = []
        guard on else { return }
        seen = NSPasteboard.general.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in self?.look() }
        timer?.tolerance = 0.3
    }
    private func look() {
        let b = NSPasteboard.general
        guard b.changeCount != seen else { return }
        seen = b.changeCount
        guard let types = b.types, !types.contains(where: Self.secret.contains), let s = b.string(forType: .string) else { return }
        add(s, from: NSWorkspace.shared.frontmostApplication?.localizedName ?? "")
    }
    func add(_ s: String, from app: String) {
        let line = s.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        guard !line.isEmpty, s.utf8.count < 1_000_000 else { return }
        let lines = s.reduce(1) { $1.isNewline ? $0 + 1 : $0 }
        items.removeAll { $0.id == "clip:" + s }
        items.insert(Item(.clipboard, id: "clip:" + s, title: String(line.prefix(200)), subtitle: app + (lines > 1 ? " · \(lines) lines" : ""), words: String(s.prefix(2000)), icon: .symbol("doc.on.clipboard")) {
            copyText(s); return Clipboard.paste()
        }, at: 0)
        if items.count > 200 { items.removeLast() }
        changed()
    }
    /// Presses ⌘V in the app you were in. Without Accessibility the text is only copied.
    private static func paste() -> String? {
        guard Windows.allowed else { return "Copied. To paste it right away, allow Accessibility in Launcher’s settings (⌘,)." }
        usleep(80_000)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: down)
            e?.flags = .maskCommand; e?.post(tap: .cghidEventTap)
        }
        return nil
    }
}
func copyText(_ s: String) {
    let work = { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string); return }
    if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
}
