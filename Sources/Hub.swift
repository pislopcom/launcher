import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// The choices in Settings.
final class Prefs: ObservableObject {
    static let shared = Prefs()
    private let d: UserDefaults
    @Published var places: [Kind: Place] { didSet { d.set(Dictionary(uniqueKeysWithValues: places.map { ($0.key.rawValue, $0.value.rawValue) }), forKey: "places"); changed() } }
    @Published var types: Set<String> { didSet { d.set(types.sorted(), forKey: "types"); changed() } }
    @Published var everyType: Bool { didSet { d.set(everyType, forKey: "everyType"); changed() } }
    @Published var roots: [String] { didSet { d.set(roots, forKey: "roots"); changed() } }
    @Published var leftOut: [String] { didSet { d.set(leftOut, forKey: "leftOut"); changed() } }
    @Published var terminal: String { didSet { d.set(terminal, forKey: "terminal") } }
    @Published var chromeProfile: String { didSet { d.set(chromeProfile, forKey: "chromeProfile") } }
    @Published var searchBrowser: String { didSet { d.set(searchBrowser, forKey: "searchBrowser") } }
    @Published var searchProfile: String { didSet { d.set(searchProfile, forKey: "searchProfile") } }
    @Published var safariTabs: Bool { didSet { d.set(safariTabs, forKey: "safariTabs"); changed() } }
    // Tab reads run in the background. Consult the current setting even for queued work.
    func readsTabs(_ browser: BrowserSource) -> Bool { browser != .safari || d.bool(forKey: "safariTabs") }
    @Published var browsers = Browsers()
    var browser: Browser { browsers.choice(searchBrowser, searchBrowser == BrowserSource.chrome.rawValue ? chromeProfile : searchProfile) }
    @Published var engines: [Engine] { didSet { save(engines, "engines") } }
    @Published var hotkey: Hotkey { didSet { save(hotkey, "hotkey"); keysChanged() } }
    /// Opens Launcher too. `none` if removed.
    @Published var hotkey2: Hotkey { didSet { save(hotkey2, "hotkey2"); keysChanged() } }
    /// Opens the window switcher. `none` if removed.
    @Published var switchKey: Hotkey { didSet { save(switchKey, "switchKey"); keysChanged() } }
    /// Keys that go through the windows, and the icons that show them. `stripKey` shows or hides those; `none` if removed.
    @Published var browse: Bool { didSet { d.set(browse, forKey: "browse"); keysChanged() } }
    @Published var strip: Bool { didSet { d.set(strip, forKey: "strip"); keysChanged() } }
    /// Fixed places among the window icons, see `Pin`
    @Published var pins: [String] { didSet { d.set(pins, forKey: "pins"); WindowStack.shared.set(pins: pins) } }
    @Published var stripKey: Hotkey { didSet { save(stripKey, "stripKey"); keysChanged() } }
    @Published var typingMode: Bool { didSet { d.set(typingMode, forKey: "typingMode"); if oldValue != typingMode { typingChanged() } } }
    @Published private var savedTypingKey: Hotkey? { didSet { save(savedTypingKey, "typingKey"); keysChanged() } }
    /// An existing shortcut keeps ⌃⌥O unless the user expressly chooses it here.
    var typingKey: Hotkey {
        get {
            if let savedTypingKey { return savedTypingKey }
            let k = Hotkey(kVK_ANSI_O, controlKey | optionKey)
            return k == hotkey || k == hotkey2 || k == switchKey || shortcuts.contains { $0.key == k } || layoutKeys.values.contains(k) ||
                WindowKey.all.contains { windowKey($0) == k } ? Self.none : k
        }
        set { savedTypingKey = newValue }
    }
    @Published var shortcuts: [Shortcut] { didSet { save(shortcuts, "shortcuts"); keysChanged() } }
    @Published var layoutKeys: [String: Hotkey] { didSet { save(layoutKeys, "layoutKeys"); keysChanged() } }
    @Published var layoutKeysOn: Bool { didSet { d.set(layoutKeysOn, forKey: "layoutKeysOn"); keysChanged() } }
    @Published var gap: Double { didSet { d.set(gap, forKey: "gap") } }
    @Published var outerGap: Double { didSet { d.set(outerGap, forKey: "outerGap") } }
    @Published var gapsOn: Bool { didSet { d.set(gapsOn, forKey: "gapsOn") } }
    /// The key held for going through windows, in Carbon's numbers, and the shortcuts that differ from the standard ones
    @Published var windowMod: Int { didSet { d.set(windowMod, forKey: "windowMod"); keysChanged() } }
    @Published var windowKeys: [String: Hotkey] { didSet { save(windowKeys, "windowKeys"); keysChanged() } }
    @Published var override: Bool { didSet { d.set(override, forKey: "override"); keysChanged() } }
    @Published var switcher: Bool { didSet { d.set(switcher, forKey: "switcher"); keysChanged() } }
    @Published var menuBar: Bool { didSet { d.set(menuBar, forKey: "menuBar"); changed() } }
    @Published var refused: [Hotkey] = []
    var changed: () -> Void = {}, keysChanged: () -> Void = {}, typingChanged: () -> Void = {}

    static var isTyping: Bool { UserDefaults.standard.bool(forKey: "typingMode") }
    static let none = Hotkey(-1, 0)       // removed on purpose
    func windowKey(_ w: WindowKey) -> Hotkey? {
        let k = windowKeys[w.id] ?? Hotkey(w.key, windowMod | (w.shift ? shiftKey : 0))
        return k == Self.none ? nil : k
    }
    /// H J K L, with ⇧ to move the icon, or a number.
    var browseKeys: [(key: Hotkey, does: WindowKey.Does)] {
        browse ? WindowKey.all.compactMap { w in windowKey(w).map { ($0, w.does) } } : []
    }
    /// What the icons show, for the first ten windows. nil where the key does something else or nothing.
    var stripKeys: [String?] {
        let own = Set(browseKeys.compactMap { b -> Int? in
            guard case .window(let n) = b.does, clash(b.key) == Self.browsing, !(typingMode && b.key.typesWithOption) else { return nil }
            return n
        })
        return WindowKey.numbers.map { own.contains($0) ? WindowKey.name($0) : nil }
    }
    static let browsing = "going through windows"
    /// From any thread
    static func gaps() -> (CGFloat, CGFloat) {
        let d = UserDefaults.standard
        if d.object(forKey: "gapsOn") as? Bool == false { return (0, 0) }
        return (d.object(forKey: "gap") as? Double ?? 8, d.object(forKey: "outerGap") as? Double ?? 8)
    }

    static let usualKeys = Dictionary(uniqueKeysWithValues: Layout.allCases.compactMap { l in l.usual.map { (l.rawValue, $0) } })
    init(_ defaults: UserDefaults = .standard) {
        d = defaults
        func read<T: Decodable>(_ k: String) -> T? { defaults.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        let saved = d.dictionary(forKey: "places") as? [String: String] ?? [:]
        places = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, saved[$0.rawValue].flatMap(Place.init) ?? $0.atFirst) })
        types = Set(d.stringArray(forKey: "types") ?? ["Documents"])
        everyType = d.bool(forKey: "everyType")
        roots = d.stringArray(forKey: "roots") ?? [NSHomeDirectory()]
        leftOut = d.stringArray(forKey: "leftOut") ?? []
        terminal = d.string(forKey: "terminal") ?? ""
        chromeProfile = d.string(forKey: "chromeProfile") ?? ""
        searchBrowser = d.string(forKey: "searchBrowser") ?? ""
        searchProfile = d.string(forKey: "searchProfile") ?? ""
        safariTabs = d.bool(forKey: "safariTabs")
        engines = read("engines") ?? Engine.usual
        hotkey = read("hotkey") ?? Hotkey(kVK_Space, cmdKey)
        hotkey2 = read("hotkey2") ?? Hotkey(kVK_Space, optionKey)
        switchKey = read("switchKey") ?? Hotkey(kVK_ANSI_S, optionKey)
        browse = d.object(forKey: "browse") as? Bool ?? true
        strip = d.object(forKey: "strip") as? Bool ?? true
        pins = d.stringArray(forKey: "pins") ?? []
        stripKey = read("stripKey") ?? Hotkey(kVK_ANSI_B, optionKey)
        typingMode = d.bool(forKey: "typingMode")
        savedTypingKey = read("typingKey")
        shortcuts = read("shortcuts") ?? Shortcut.usual
        layoutKeys = read("layoutKeys") ?? Self.usualKeys
        layoutKeysOn = d.object(forKey: "layoutKeysOn") as? Bool ?? true
        gap = d.object(forKey: "gap") as? Double ?? 8
        outerGap = d.object(forKey: "outerGap") as? Double ?? 8
        gapsOn = d.object(forKey: "gapsOn") as? Bool ?? true
        windowMod = d.object(forKey: "windowMod") as? Int ?? optionKey
        windowKeys = read("windowKeys") ?? [:]
        override = d.bool(forKey: "override")
        switcher = d.object(forKey: "switcher") as? Bool ?? true
        menuBar = d.object(forKey: "menuBar") as? Bool ?? true
    }
    private func save<T: Encodable>(_ v: T, _ k: String) { d.set(try? JSONEncoder().encode(v), forKey: k) }

    func place(_ k: Kind) -> Place { places[k] ?? .off }
    var scope: Scope {
        let files = place(.files) != .off
        if !files && place(.folders) == .off { return Scope(roots: [], leftOut: [], endings: []) }
        return Scope(roots: roots, leftOut: Set(leftOut), endings: files ? (everyType ? nil : FileType.all.filter { types.contains($0.id) }.reduce(into: []) { $0.formUnion($1.endings) }) : [])
    }
}

/// Counts what is opened, so that it moves up, and which result was chosen for a query.
final class Usage {
    private struct Saved: Codable { var used: [String: Use] = [:], chosen: [String: String] = [:] }
    private struct Use: Codable { var count: Double, last: Date }
    private var saved = Saved()
    private let file: URL?
    init(file: URL?) {
        self.file = file
        guard let file, let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) else { return }
        saved.used = s.used.filter { !Self.browserID($0.key) }
        saved.chosen = s.chosen.filter { !Self.browserID($0.value) && Self.keepQuery($0.key) }
        if saved.used.count != s.used.count || saved.chosen.count != s.chosen.count { save() }
    }
    private static func browserID(_ id: String) -> Bool {
        id == "open" || ["web:", "bookmark:", "history:", "tab:", "search-profile:"].contains(where: id.hasPrefix)
            || BrowserSource.allCases.contains { id.hasPrefix($0.rawValue + ":") }
    }
    private static func keepQuery(_ q: String) -> Bool {
        !q.isEmpty && !q.contains("://") && !Browser.address(q)
    }
    private func save() {
        guard let file, let data = try? JSONEncoder().encode(saved) else { return }
        // mkstemp creates a private file in the same directory for atomic replacement.
        var path = Array((file.path + ".XXXXXX").utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { return }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            if rename(path, file.path) != 0 { unlink(path) }
        } catch { unlink(path) }
    }
    /// Halves every 30 days.
    private func worth(_ u: Use, _ now: Date) -> Double { u.count * pow(0.5, now.timeIntervalSince(u.last) / 2_592_000) }

    func add(_ i: Item, query: String, now: Date = Date()) {
        guard i.kind.lasts, !i.isHint, i.tag != "Web", !Self.browserID(i.id) else { return }
        saved.used[i.id] = Use(count: (saved.used[i.id].map { worth($0, now) } ?? 0) + 1, last: now)
        if Self.keepQuery(query) { saved.chosen[query] = i.id }
        if saved.used.count > 2000 { saved.used = saved.used.filter { worth($0.value, now) > 0.2 } }
        if saved.chosen.count > 3000 { saved.chosen = saved.chosen.filter { saved.used[$0.value] != nil } }
        save()
    }
    /// Points per item for this query.
    func bonus(_ query: String, now: Date = Date()) -> [String: Int] {
        var out = saved.used.mapValues { min(150, Int(40 * log2(1 + worth($0, now)))) }
        if let c = saved.chosen[query] { out[c, default: 0] += 300 }
        return out
    }
    func forget() { saved = Saved(); if let file { try? FileManager.default.removeItem(at: file) } }
}

/// Holds everything that can be found and answers queries. Main thread only.
final class Hub {
    let prefs: Prefs, usage: Usage, clipboard = Clipboard()
    var items: [Kind: [Item]] = [:]
    var changed: () -> Void = {}
    private var busy: Set<Kind> = [], stamps: [Kind: String] = [:], scope: Scope?
    private lazy var folders = FolderIndex { [weak self] folders, files in
        DispatchQueue.main.async {
            guard let self else { return }
            self.items[.folders] = self.prefs.place(.folders) == .off ? [] : folders
            self.items[.files] = self.prefs.place(.files) == .off ? [] : files
            self.changed()
        }
    }
    init(usage: Usage, prefs: Prefs = .shared) { self.usage = usage; self.prefs = prefs }
    func updateTyping() {
        // A read begun before the switch may have finished after it.
        if let i = items[.commands]?.firstIndex(where: { $0.id == "typingMode" }) {
            items[.commands]?[i] = Commands.typing(prefs.typingMode)
        }
        changed()
    }
    func refreshWindows() { read(.windows) { Windows.read() } }

    /// At the start and after a change in Settings.
    func configure() {
        for k in Kind.allCases where prefs.place(k) == .off { items[k] = nil; stamps[k] = nil }
        clipboard.set(on: prefs.place(.clipboard) != .off)
        clipboard.changed = { [weak self] in guard let self else { return }; self.items[.clipboard] = self.clipboard.items; self.changed() }
        if scope != prefs.scope { scope = prefs.scope; folders.start(prefs.scope) }
        refresh()
    }

    func refreshBrowsers() {
        DispatchQueue.global().async {
            let found = Browsers.read()
            DispatchQueue.main.async { self.prefs.browsers = found; self.changed() }
        }
    }

    /// Each time the panel opens. What was known before is shown until the answer is there.
    func refresh() {
        refreshBrowsers()
        refreshWindows()
        read(.rex) { Rex.read() }
        if !prefs.safariTabs { items[.tabs]?.removeAll(where: BrowserSource.safariTab) }
        let previous = items[.tabs] ?? []
        read(.tabs) { [prefs] in BrowserSource.tabs(previous, prefs: prefs) }
        read(.commands) { Commands.read() }
        read(.crowsnest) { Crowsnest.read() }
        read(.apps) { Apps.read().sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } }
        read(.settings, stamp: { "once" }) { SettingsPanes.read() }
        read(.bookmarks, stamp: { BrowserSource.stamp(.bookmarks) }) { BrowserSource.bookmarks() }
        read(.history, stamp: { BrowserSource.stamp(.history) }) { BrowserSource.history() }
    }
    /// With a stamp, only when that has changed. One read of a kind at a time.
    private func read(_ k: Kind, stamp: (() -> String)? = nil, _ work: @escaping () -> [Item]?) {
        guard prefs.place(k) != .off, !busy.contains(k) else { return }
        busy.insert(k)
        let old = stamps[k]
        DispatchQueue.global(qos: .userInitiated).async {
            let new = stamp?(), found = new != nil && new == old ? nil : work()
            DispatchQueue.main.async {
                self.busy.remove(k)
                guard let found, self.prefs.place(k) != .off else { return }
                self.items[k] = found; self.stamps[k] = new
                if k == .tabs && !self.prefs.safariTabs { self.items[k]?.removeAll(where: BrowserSource.safariTab) }
                if k == .commands { self.updateTyping() } else { self.changed() }
            }
        }
    }

    static let most = 200
    /// `scope` nil is the main results.
    func search(_ text: String, in scope: Kind?) -> [Item] {
        let query = text.trimmingCharacters(in: .whitespaces)
        if scope == nil || scope == .folders || scope == .files, let (dir, filter) = Browse.split(text) { return Array((Browse.items(dir, filter: filter) ?? []).prefix(2000)) }
        let kinds = scope.map { [$0] } ?? Kind.allCases.filter { prefs.place($0) == .everywhere }
        let bonus = usage.bonus(query.lowercased())
        if query.isEmpty {
            guard let scope else { return Array([Kind.windows, .rex, .tabs].filter(kinds.contains).flatMap { items[$0] ?? [] }.prefix(Self.most)) }
            let all = items[scope] ?? []
            guard scope.lasts else { return Array(all.prefix(Self.most)) }
            let used = all.filter { bonus[$0.id] != nil }.sorted { bonus[$0.id]! > bonus[$1.id]! }, first = Set(used.map(\.id))
            return Array((used + all.lazy.filter { !first.contains($0.id) }.prefix(Self.most)).prefix(Self.most))
        }
        let q = Matcher.Query(query)
        var hits: [(Int, Item)] = []
        for k in kinds {
            for i in items[k] ?? [] where !i.isHint || scope != nil {
                if let s = i.isHint ? 0 : Matcher.score(q, i) { hits.append((s + i.weight, i)) }
            }
        }
        let missed = hits.isEmpty
        if missed, let retry = Matcher.Typos(q) {
            for k in kinds where scope != nil || (k != .files && k != .folders && k != .history) {
                for i in items[k] ?? [] where !i.isHint {
                    if let s = retry.score(i) { hits.append((s + i.weight, i)) }
                }
            }
        }
        if !bonus.isEmpty { for n in hits.indices { if let b = bonus[hits[n].1.id] { hits[n].0 += b } } }
        hits.sort { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.title.utf8.count < $1.1.title.utf8.count }
        // A page that is open, a bookmark and in the history is listed once: the first of these.
        var rank: [String: Int] = [:]
        func order(_ i: Item) -> Int { i.kind == .tabs ? 0 : i.kind == .bookmarks ? 1 : 2 }
        let web: Set<Kind> = [.tabs, .bookmarks, .history]
        func address(_ i: Item) -> String { let u = i.url ?? ""; return u.hasSuffix("/") ? String(u.dropLast()) : u }
        if scope == nil {
            for (_, i) in hits.prefix(1000) where web.contains(i.kind) { rank[address(i)] = min(rank[address(i)] ?? 9, order(i)) }
        }
        var out: [Item] = []
        for (_, i) in hits.prefix(1000) {
            if scope == nil, web.contains(i.kind), rank[address(i)] != order(i) { continue }
            out.append(i)
            if out.count == Self.most { break }
        }
        return scope == nil ? extras(query) + out + (missed ? fallbacks(query) : []) : out
    }

    private func extras(_ q: String) -> [Item] {
        var out: [Item] = []
        if let r = Calculator.result(q) {
            out.append(Item(.commands, id: "calculator", title: r, subtitle: "\(q) — press ↩ to copy", icon: .symbol("equal.circle"), tag: "Calculator") { copyText(r); return nil })
        }
        if let r = Conversion.result(q) {
            out.append(Item(.commands, id: "conversion", title: r, subtitle: "\(q) — press ↩ to copy", icon: .symbol("arrow.left.arrow.right"), tag: "Conversion") { copyText(r); return nil })
        }
        if let space = q.firstIndex(of: " ") {
            let word = q[..<space].lowercased(), rest = q[space...].trimmingCharacters(in: .whitespaces)
            if word == "define", let d = Definition.item(rest) { out.append(d) }
            if let e = prefs.engines.first(where: { !$0.keyword.isEmpty && $0.keyword.lowercased() == word }) { out.append(e.item(rest, in: prefs.browser)) }
        }
        return out
    }
    private func fallbacks(_ q: String) -> [Item] {
        var out = prefs.engines.prefix(3).map { $0.item(q, in: prefs.browser) }
        if Browser.address(q) {
            out.insert(prefs.browser.item("open", "Open \(q)", "safari", Browser.web(q) ? q : "https://" + q), at: 0)
        }
        return out
    }

    // MARK: What can be done with an item

    static func open(_ i: Item) -> String? {
        if let a = i.action { return a() }
        if let p = i.path { return Open.file(p) }
        if let u = i.url { return Open.link(u) }
        return nil
    }
    static func reveal(_ p: String) -> String? { let r = Shell.run("/usr/bin/open", ["-R", p]); return r.ok ? nil : r.err }

    func actions(_ i: Item) -> [Item] {
        func a(_ name: String, _ symbol: String, _ sub: String = "", _ work: @escaping () -> String?) -> Item {
            Item(.commands, id: "action:" + name, title: name, subtitle: sub, icon: .symbol(symbol), tag: "", action: work)
        }
        if i.isHint { return [] }
        var out = [a(i.window != nil || i.kind == .tabs || i.kind == .rex ? "Go to It" : "Open", "arrow.up.forward.app") { Self.open(i) }]
        if let w = i.window {
            out.append(a("Put Beside the Current Window", "rectangle.split.2x1", "The one you are in goes left, this one right") { WindowManager.beside(w) })
            for l in Layout.allCases where l != .grid { out.append(a(l.rawValue, l.symbol) { Windows.show(w) ?? WindowManager.apply(l, to: w) }) }
            out.append(a("Minimize", "minus.rectangle") { AXUIElementSetAttributeValue(w.window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success ? nil : "That window can’t be minimized." })
            out.append(a("Close Window", "xmark.rectangle") {
                guard let b: AXUIElement = Windows.get(w.window, kAXCloseButtonAttribute), AXUIElementPerformAction(b, kAXPressAction as CFString) == .success else { return "That window can’t be closed." }
                return nil
            })
            out.append(a("Quit \(w.app.localizedName ?? "App")", "power") { w.app.terminate() ? nil : "It didn’t quit." })
        }
        if let p = i.path {
            out.append(a("Show in Finder", "folder") { Self.reveal(p) })
            let folder = i.isFolder ? p : (p as NSString).deletingLastPathComponent
            if i.kind != .apps { out.append(a("Open \(i.isFolder ? "" : "Its Folder ")in \(TerminalApp.choice(prefs.terminal).rawValue)", "terminal", tilde(folder)) { TerminalApp.current.open(folder) }) }
            out.append(a("Copy Path", "doc.on.doc", p) { copyText(p); return nil })
        }
        if i.tag == "Web", let u = i.url, Browser.web(u) {
            for app in prefs.browsers.apps {
                out.append(a("Open in " + app.name, "globe") { Browser(id: app.id).open(u, i.title) })
                if let profiles = prefs.browsers.profiles[app.id], profiles.count > 1 {
                    for p in profiles {
                        out.append(a("Open in \(app.name): " + p.name, "globe") { Browser(id: app.id, profile: p.folder).open(u, i.title) })
                    }
                }
            }
        }
        if let u = i.url { out.append(a("Copy Link", "link", u) { copyText(u); return nil }) }
        if i.path == nil && i.url == nil { out.append(a("Copy Title", "doc.on.doc", i.title) { copyText(i.title); return nil }) }
        return out
    }
}

enum Login {
    static var on: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() } }
    }
}
