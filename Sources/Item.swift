import AppKit

/// What can be searched. The order is that of the buttons in the panel.
enum Kind: String, CaseIterable {
    case apps = "Apps", windows = "Windows", rex = "Rex", crowsnest = "Crowsnest", tabs = "Tabs"
    case bookmarks = "Bookmarks", history = "History", folders = "Folders", files = "Files", settings = "Settings"
    case commands = "Commands", clipboard = "Clipboard"

    var one: String {
        switch self {
        case .apps: "App"; case .windows: "Window"; case .rex: "Rex pane"; case .crowsnest: "Crowsnest"; case .tabs: "Browser tab"
        case .bookmarks: "Bookmark"; case .history: "History"; case .folders: "Folder"; case .files: "File"; case .settings: "Setting"
        case .commands: "Command"; case .clipboard: "Clipboard"
        }
    }
    var about: String {
        switch self {
        case .apps: "Installed apps"
        case .windows: "Open windows of every app, and tabs in Terminal, iTerm and Finder"
        case .rex: "Panes in Rex, by title, program, folder and session"
        case .crowsnest: "Pages of Crowsnest"
        case .tabs: "Open tabs in your browsers"
        case .bookmarks: "Bookmarks in your browsers"
        case .history: "Pages visited, newest 5,000 per profile"
        case .folders: "Folders by name, in the places chosen under Files & Folders"
        case .files: "Files of the types chosen under Files & Folders"
        case .settings: "Pages and options in System Settings"
        case .commands: "Arrange windows, lock, sleep, quit apps and more"
        case .clipboard: "The last 200 texts you copied. Forgotten when Launcher quits; password managers are left out"
        }
    }
    /// False if it belongs to an app that isn't on this Mac. It is then left out everywhere.
    var available: Bool {
        func app(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil }
        switch self {
        case .rex: return Rex.isInstalled
        case .crowsnest: return app(Crowsnest.bundle)
        case .tabs, .bookmarks, .history: return !BrowserSource.installed.isEmpty
        default: return true
        }
    }
    /// Added to the score, so that of two equal matches the likelier one comes first.
    var weight: Int {
        switch self {
        case .apps: 80; case .windows: 60; case .rex: 50; case .tabs: 40; case .crowsnest: 30
        case .bookmarks: 20; case .settings: 10; case .commands: 10; case .folders: 0; case .files: -20; case .history: -80; case .clipboard: -80
        }
    }
    /// Which kinds can be remembered for ranking.
    var lasts: Bool { ![.windows, .rex, .tabs, .bookmarks, .history, .clipboard].contains(self) }
    var atFirst: Place { self == .clipboard ? .off : self == .files ? .own : .everywhere }
}

enum Place: String, CaseIterable { case everywhere = "Main results", own = "Own tab only", off = "Off" }

enum Icon { case file(String), symbol(String) }

final class Item {
    let id: String, kind: Kind, title: String, subtitle: String, icon: Icon
    let path: String?, url: String?, weight: Int
    /// Returns what went wrong, if anything. Runs in the background.
    let action: (() -> String?)?
    let isFolder: Bool, isHint: Bool, tag: String, window: WindowRef?
    // For the matcher: the title and the other words as lowercase bytes, where words begin in the title, and which letters occur.
    let key: [UInt8], starts: [Bool], alt: [UInt8], mask: UInt64

    init(_ kind: Kind, id: String, title: String, subtitle: String = "", words: String? = nil, icon: Icon, path: String? = nil, url: String? = nil,
         weight: Int = 0, isFolder: Bool = false, isHint: Bool = false, tag: String? = nil, window: WindowRef? = nil, action: (() -> String?)? = nil) {
        self.kind = kind; self.id = id; self.title = title; self.subtitle = subtitle; self.icon = icon
        self.path = path; self.url = url; self.action = action; self.isFolder = isFolder; self.isHint = isHint; self.tag = tag ?? kind.one; self.window = window
        self.weight = kind.weight + weight
        key = Matcher.fold(title)
        starts = Matcher.starts(title, key)
        alt = Matcher.fold(words ?? subtitle)
        mask = Matcher.mask(key) | Matcher.mask(alt)
    }
}

/// Every word of the query has to occur: in the title (at best at the start), as initials ("vsc" for Visual Studio Code), or in the other words.
enum Matcher {
    static func fold(_ s: String) -> [UInt8] {
        var out = Array(s.utf8), plain = true
        for i in out.indices {
            let b = out[i]
            if b >= 128 { plain = false; break }
            if b >= 65 && b <= 90 { out[i] = b + 32 }
        }
        return plain ? out : Array(s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf8)
    }
    @inline(__always) static func isWord(_ b: UInt8) -> Bool { (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b >= 128 }

    static func starts(_ s: String, _ key: [UInt8]) -> [Bool] {
        let raw = Array(s.utf8), same = raw.count == key.count
        return key.indices.map { i in
            guard isWord(key[i]) else { return false }
            if i == 0 || !isWord(key[i - 1]) { return true }
            return same && raw[i] >= 65 && raw[i] <= 90 && raw[i - 1] >= 97 && raw[i - 1] <= 122      // camelCase
        }
    }
    static func mask(_ b: [UInt8]) -> UInt64 {
        b.reduce(0) { m, c in c == 32 ? m : m | 1 << (c >= 97 && c <= 122 ? UInt64(c - 97) : c >= 48 && c <= 57 ? UInt64(c - 22) : UInt64(36 + c % 28)) }
    }

    struct Query {
        let words: [(bytes: [UInt8], mask: UInt64)], whole: [UInt8]
        init(_ s: String) {
            let f = Matcher.fold(s)
            words = f.split(separator: 32).map { (Array($0), Matcher.mask(Array($0))) }
            whole = Array(words.map(\.bytes).joined(separator: [32]))
        }
    }

    static func score(_ q: Query, _ item: Item) -> Int? {
        for w in q.words where w.mask & ~item.mask != 0 { return nil }
        var sum = 0
        for w in q.words {
            guard let s = title(w.bytes, item.key, item.starts) ?? other(w.bytes, item.alt) else { return nil }
            sum += s
        }
        var s = sum / max(q.words.count, 1)
        if q.words.count > 1, let whole = title(q.whole, item.key, item.starts) { s = max(s, whole) + 40 }
        return s - min(item.key.count, 60)
    }

    private static func title(_ w: [UInt8], _ key: [UInt8], _ starts: [Bool]) -> Int? {
        if w.count > key.count { return nil }
        var inside = false, from = 0
        while let i = find(w, key, from) {
            if i == 0 { return w.count == key.count ? 1000 : isWord(key[w.count]) ? 900 : 930 }
            if starts[i] { return 800 }
            inside = true; from = i + 1
        }
        var steps = 300
        if w.count > 1 && initials(w, 0, key, starts, 0, &steps) { return 700 }
        return inside && w.count > 1 ? 500 : nil
    }
    private static func other(_ w: [UInt8], _ alt: [UInt8]) -> Int? {
        var inside = false, from = 0
        while let i = find(w, alt, from) {
            if i == 0 || !isWord(alt[i - 1]) { return 300 }
            inside = true; from = i + 1
        }
        return inside && w.count > 2 ? 200 : nil
    }
    private static func find(_ w: [UInt8], _ s: [UInt8], _ from: Int) -> Int? {
        guard from + w.count <= s.count, !w.isEmpty else { return nil }
        return s.withUnsafeBytes { h in w.withUnsafeBytes { n in
            memmem(h.baseAddress! + from, h.count - from, n.baseAddress!, n.count).map { UnsafeRawPointer($0) - h.baseAddress! }
        } }
    }
    /// Each letter follows the one before it or begins a word. `steps` keeps odd input from taking long.
    private static func initials(_ w: [UInt8], _ i: Int, _ key: [UInt8], _ starts: [Bool], _ at: Int, _ steps: inout Int) -> Bool {
        if i == w.count { return true }
        steps -= 1
        if steps < 0 { return false }
        if i > 0 && at < key.count && key[at] == w[i] && initials(w, i + 1, key, starts, at + 1, &steps) { return true }
        var k = at
        while k < key.count {
            if starts[k] && key[k] == w[i] && initials(w, i + 1, key, starts, k + 1, &steps) { return true }
            k += 1
        }
        return false
    }

    /// Only after a miss. Read one folded letter at a time, so a UTF-8 letter costs one edit.
    struct Typos {
        struct Word {
            let bytes: [UInt8], mask: UInt64, edits: Int
        }
        let words: [Word]
        init?(_ q: Query) {
            words = q.words.map { w in
                let n = w.bytes.reduce(0) { $0 + ($1 & 0xc0 == 0x80 ? 0 : 1) }
                // Only the low 36 bits stand for single letters and digits.
                return Word(bytes: w.bytes, mask: w.mask & ((1 << 36) - 1), edits: n >= 8 ? 2 : n >= 4 ? 1 : 0)
            }
            if !words.contains(where: { $0.edits > 0 }) { return nil }
        }
        func score(_ item: Item) -> Int? {
            for w in words where (w.mask & ~item.mask).nonzeroBitCount > w.edits || w.bytes.count > item.key.count + 4 * w.edits { return nil }
            var cost = 0
            for w in words {
                var best = w.edits + 1
                for i in item.key.indices where item.starts[i] {
                    let n = Self.distance(w.bytes, 0, item.key, i, best - 1)
                    best = min(best, n)
                    if best == 0 { break }
                }
                guard best <= w.edits else { return nil }
                cost += best
            }
            return -100 * cost - min(item.key.count, 60)
        }
        // Pack a letter's bytes into an integer without making a string for each word.
        private static func letter(_ s: [UInt8], _ i: inout Int) -> UInt32 {
            guard i < s.count, isWord(s[i]) else { return 0 }
            var x = UInt32(s[i]); i += 1
            if x >= 128 {
                while i < s.count && s[i] & 0xc0 == 0x80 { x = x << 8 | UInt32(s[i]); i += 1 }
            }
            return x
        }
        // Skip the common prefix. Branch only at a mismatch, at most twice.
        private static func distance(_ q: [UInt8], _ from: Int, _ key: [UInt8], _ at: Int, _ left: Int) -> Int {
            var i = from, j = at
            while i < q.count {
                let a = i, b = j, x = letter(q, &i), y = letter(key, &j)
                if x == 0 { return 3 }
                if x == y { continue }
                guard left > 0 else { return 3 }
                var best = distance(q, i, key, j, left - 1)
                if best != 0 && y != 0 {
                    best = min(best, distance(q, i, key, b, left - 1), distance(q, a, key, j, left - 1))
                    if best != 0 && letter(q, &i) == y && letter(key, &j) == x {
                        best = min(best, distance(q, i, key, j, left - 1))
                    }
                }
                return 1 + best
            }
            return 0       // the rest of the title word hasn't been typed yet
        }
    }

    /// The parts of the title to print in bold.
    static func marks(_ query: String, _ title: String) -> [NSRange] {
        query.split(separator: " ").compactMap { w in
            title.range(of: String(w), options: [.caseInsensitive, .diacriticInsensitive]).map { NSRange($0, in: title) }
        }
    }
}
