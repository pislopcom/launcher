import AppKit
import SQLite3
import Carbon.HIToolbox

private func checkBrowsers(_ expect: (Bool, String) -> Void) {
    let chrome = BrowserSource.chrome, safari = BrowserSource.safari
    let state = Data(#"{"profile":{"info_cache":{"Default":{"name":"One"},"Profile 2":{"name":"Two","active_time":5},"../skip":{}}}}"#.utf8)
    let profiles = BrowserSource.parseProfiles(state, recentFirst: true)
    expect(profiles.map(\.name) == ["Two", "One"], "Chromium profiles, most recent first, only folders here")
    let web = examplePrefs(["searchBrowser": chrome.rawValue, "chromeProfile": "Profile 2", "searchProfile": "Default"])
    expect(!web.safariTabs && BrowserSource.allCases.filter(web.readsTabs) == [.brave, .chrome], "Safari tabs are off until chosen")
    expect(examplePrefs(["safariTabs": true]).readsTabs(.safari), "Safari tabs can be included")
    web.browsers = exampleBrowsers
    web.browsers.apps.append(.init(id: chrome.rawValue, name: chrome.name))
    web.browsers.profiles[chrome.rawValue] = profiles
    let url = "https://example.org/?x='&a=$(test)"
    expect(web.browser.arguments(url) == ["-n", "-b", chrome.rawValue, "--args", "--profile-directory=Profile 2", url] && web.searchProfile == "Default", "Chrome gets its own profile and one literal URL")
    expect(Browser(id: safari.rawValue).arguments(url) == ["-b", safari.rawValue, "-u", url], "Safari gets one literal URL")
    let mock = """
        const safari = false, b = {windows:()=>[
          {mode:()=>'incognito', get tabs(){throw Error('private')}},
          {mode:()=>'normal', id:()=>1, tabs:{id:()=>[10,11], title:()=>['A',''], url:()=>['https://a.com/','https://b.com/x']}}
        ]};
        """
    let result = Shell.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", mock + BrowserSource.listTabs])
    let rows = (try? JSONSerialization.jsonObject(with: result.out) as? [[String: Any]]) ?? []
    let tabs = BrowserSource.brave.parseTabs(rows, prefs: web)
    expect(result.ok && tabs.map(\.title) == ["A", "b.com/x"] && tabs.first?.id == "tab:10", "no request for private tabs, Brave IDs and title fallback")
    expect(chrome.parseTabs(rows, prefs: web).first?.id != tabs.first?.id && chrome.parseTabs([["w": "1"]], prefs: web).isEmpty, "distinct Chrome tabs and incomplete answers")
    let windows = ["1", "2"].map { ["w": $0, "i": ["0"], "t": ["A ' \""], "u": [url]] as [String: Any] }
    let pages = safari.parseTabs(windows, prefs: web)
    expect(Set(pages.map(\.id)).count == 2 && pages.first?.url == url, "Safari tab numbers belong to a window")
    expect(pages.allSatisfy(BrowserSource.safariTab) && !tabs.contains(where: BrowserSource.safariTab), "only cached Safari tabs are removed when switched off")
    let safariMock = """
        const safari = true, w = {id:()=>1, miniaturized:()=>true, tabs:{url:()=>[url], 0:'chosen'}},
              b = {windows:()=>[w], activate:()=>{if(w.currentTab !== 'chosen' || w.miniaturized !== false) throw Error('wrong tab')}},
              url = "https://example.org/?x='&a=$(test)";
        """
    func select(_ address: String) -> String {
        let r = Shell.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", safariMock + BrowserSource.selectTab, "--", "1", "0", address])
        return String(decoding: r.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    expect(select(url) == "ok" && select(url + "x") == "gone", "Safari checks the literal address before switching")
    let plist: [String: Any] = ["Children": [["Title": "Dev", "Children": [
        ["URLString": url, "URIDictionary": ["title": "Guide"]], ["URLString": "javascript:skip"], ["URLString": "https://example.org/"]]]]]
    let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
    let p = Brave.Profile(folder: "", name: "")
    let bookmarks = safari.parseBookmarks(data, p, showProfile: false)
    expect(bookmarks.map(\.title) == ["Guide", "example.org"] && bookmarks.first?.subtitle.contains("Dev") == true, "Safari bookmark folders, titles and web addresses only")
    expect(safari.parseBookmarks(state, p, showProfile: false).isEmpty && chrome.parseBookmarks(data, p, showProfile: false).isEmpty, "unreadable bookmarks")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("launcher-check-\(UUID())").path
    defer { try? FileManager.default.removeItem(atPath: file) }
    expect(safari.history(file, p, showProfile: false).isEmpty, "missing history")
    var db: OpaquePointer?
    guard sqlite3_open(file, &db) == SQLITE_OK else { expect(false, "make test history"); return }
    defer { sqlite3_close(db) }
    sqlite3_exec(db, """
        PRAGMA journal_mode=WAL;
        CREATE TABLE history_items(id, url, visit_count);
        CREATE TABLE history_visits(history_item, title, visit_time);
        INSERT INTO history_items VALUES(1,'https://example.org/',7),(2,'file:///skip',1);
        INSERT INTO history_visits VALUES(1,'Old',0),(1,'Latest',42.5),(2,'Other',50);
        CREATE TABLE urls(url, title, visit_count, last_visit_time, hidden);
        INSERT INTO urls VALUES('https://example.org/','Page',3,11644473600000000,0),('https://example.org/hidden','Hidden',3,0,1);
        """, nil, nil, nil)
    let visits = safari.history(file, p, showProfile: false)
    expect(visits.map(\.item.title) == ["Latest"] && visits.first?.date.timeIntervalSince1970 == 978307242.5, "Safari visits since 2001, latest title, including the open log")
    let history = chrome.history(file, .init(folder: "Default", name: "One"), showProfile: true)
    expect(history.map(\.item.title) == ["Page"] && history.first?.date.timeIntervalSince1970 == 0, "Chromium time and hidden history")
    let locked = sqlite3_exec(db, "PRAGMA journal_mode=DELETE; BEGIN EXCLUSIVE", nil, nil, nil)
    expect(locked == SQLITE_OK && chrome.history(file, p, showProfile: false).first?.item.title == "Page", "locked Chromium history is read in memory")
    sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
    expect(TerminalApp.choice("", [.terminal, .rex]) == .rex && TerminalApp.choice("Ghostty", [.iterm, .terminal]) == .terminal, "default terminal and missing choice")
    expect(TerminalApp.allCases.allSatisfy { TerminalApp.choice($0.rawValue, TerminalApp.allCases) == $0 }, "installed terminal choices")
    let folder = "/tmp/-x ' \" $(test)\n&"
    expect([TerminalApp.terminal, .iterm, .ghostty].allSatisfy { $0.arguments(folder) == ["-b", $0.bundle, folder] } && TerminalApp.ghostty.arguments(nil) == ["-n", "-b", "com.mitchellh.ghostty"], "one literal folder argument or a new Ghostty instance")
    expect(Rex.arguments(folder)[1].hasPrefix("./-") && Rex.arguments(folder)[3] == folder, "a Rex label cannot be a flag")
}

private func checkUsage(_ file: URL, _ signal: Item, _ expect: (Bool, String) -> Void) {
    let address = "https://example.org/private"
    let ids = ["", "com.google.Chrome:", "com.apple.Safari:"].flatMap { prefix in
        ["bookmark:Default:", "history::", "tab:"].map { prefix + $0 + address }
    } + ["web:engine", "open"]
    let used = Dictionary(uniqueKeysWithValues: (ids + [signal.id]).map { ($0, ["count": 1, "last": 0]) })
    var chosen = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ("secret\($0.offset)", $0.element) })
    chosen["s"] = signal.id; chosen[address] = signal.id; chosen["orphan"] = "web:gone"
    try! JSONSerialization.data(withJSONObject: ["used": used, "chosen": chosen]).write(to: file)
    let cleaned = Usage(file: file)
    let contents = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    expect(cleaned.bonus("s").count == 1 && (contents["used"] as? [String: Any])?.count == 1 &&
        contents["chosen"] as? [String: String] == ["s": signal.id], "loading immediately removes browser IDs and queries from disk")
    func privateFile() -> Bool { (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600 }
    expect(privateFile(), "rewritten usage is private")
    cleaned.forget()
    let usage = Usage(file: file)
    for kind in [Kind.bookmarks, .history, .tabs] {
        usage.add(Item(kind, id: "private", title: "Private", icon: .symbol("star"), url: address), query: "secret")
    }
    usage.add(Engine.usual[0].item("secret", in: Browser()), query: "g secret")
    usage.add(Browser().item("open", "Open", "safari", address), query: address)
    expect(usage.bonus("secret").isEmpty && !FileManager.default.fileExists(atPath: file.path), "browser results, web searches and typed addresses leave no usage")
    usage.add(signal, query: address)
    expect(privateFile() && (Usage(file: file).bonus(address)[signal.id] ?? 0) <= 40, "new usage is private and omits addresses even for app results")
    usage.forget()
}

/// `Launcher --check`: everything that needs no permission. Uses its own temporary folder and changes no setting.
func runChecks() -> Never {
    var bad = 0
    func expect(_ ok: Bool, _ what: String) { print(ok ? "ok    \(what)" : "FAIL  \(what)"); if !ok { bad += 1 } }
    func item(_ t: String, _ sub: String = "", _ k: Kind = .apps, url: String? = nil) -> Item { Item(k, id: "\(k):\(t):\(url ?? "")", title: t, subtitle: sub, icon: .symbol("star"), url: url) }
    func best(_ q: String, _ names: [String]) -> [String] {
        names.compactMap { n in Matcher.score(Matcher.Query(q), item(n)).map { ($0, n) } }.sorted { $0.0 > $1.0 }.map(\.1)
    }
    expect(best("vsc", ["Visual Studio Code", "Discover", "Movscan"]).first == "Visual Studio Code", "initials")
    expect(best("code", ["Xcode", "Visual Studio Code", "Code Runner", "Code"]) == ["Code", "Code Runner", "Visual Studio Code", "Xcode"], "whole, start, word, inside, in that order")
    expect(best("cafe", ["Café Menu"]).count == 1 && best("CAFÉ", ["cafe"]).count == 1 && best("日本", ["東京 日本"]).count == 1, "accents and other scripts")
    expect(best("mb", ["myBook"]).count == 1 && best("xyz", ["Safari"]).isEmpty && best("s", ["Bus"]).isEmpty, "camel case, and no loose matches")
    expect(Matcher.score(Matcher.Query("launch projects"), item("launcher", "~/Projects")) != nil && Matcher.score(Matcher.Query("launch other"), item("launcher", "~/Projects")) == nil, "every word has to match")
    let slow = Date(); _ = best(String(repeating: "a ", count: 1) + String(repeating: "a", count: 40), [String(repeating: "a ", count: 100)])
    expect(Date().timeIntervalSince(slow) < 1, "odd input is quick")

    func close(_ q: String, _ t: String) -> Bool { Matcher.Typos(Matcher.Query(q))?.score(item(t)) != nil }
    expect(["safrai", "safri", "saffari", "safori", "safra"].allSatisfy { close($0, "Open Safari") }, "swapped, missing, extra and wrong letters, also in an unfinished word")
    expect(close("visaul stduio co", "Visual Studio Code") && close("calcluatr", "Calculator") && close("abcdxygh", "abcdefgh") && !close("calxluatz", "Calculator"), "each word gets an edit, long words get two")
    expect(!close("sfi", "Safari") && !close("safxrx", "Safari") && !close("safrai", "My-saf ari") && !close("safrai", "xsafari"), "short words, too many edits and matches across or inside words")
    expect(close("моксва", "Москва") && !close("моксива", "Москва") && !close("кот", "кит"), "edits count letters, not bytes")

    let sums = ["2+3*4": "14", "(1+2)^2": "9", "-2^2": "-4", "10/4": "2.5", "15% of 80": "12", "sqrt(16)+1": "5", "2^3^2": "512", "1,000*2": "2000", "0.1+0.2": "0.3", "2*pi": "6.28318530718"]
    for (q, r) in sums.sorted(by: { $0.key < $1.key }) { let got = Calculator.result(q); expect(got == r, "\(q) = \(r)\(got == r ? "" : ", not \(got ?? "nothing")")") }
    expect(["42", "hello", "2+", "1/0", "a-1", "2024-notes", "(", String(repeating: "(", count: 9999) + "1"].allSatisfy { Calculator.result($0) == nil }, "no result for what is not a sum")

    let conversions = ["10 km in miles": "6.21371192 miles", "72 f in c": "22.2222222 °C", "5 lb to kg": "2.26796185 kg", "1.5 gb in mb": "1500 mb",
        "-40°C to °F": "-40 °F", "32 degrees Fahrenheit in Celsius": "0 °C", "0 K to C": "-273.15 °C", "0 c in k": "273.15 K", "0 c in f": "32 °F", "1 inch in cm": "2.54 cm", "2 ft in inch": "24 inches", "12 in to feet": "1 foot",
        "2 litres to ml": "2000 ml", "1 hectare in square metres": "10000 square metres", "1 km² to ha": "100 ha", "36 km/h to m/s": "10 m/s",
        "2 days in hours": "48 hours", "1 GiB to MiB": "1024 MiB", "1 gibibyte to bytes": "1073741824 bytes", "8 bits to bytes": "1 byte",
        "1 kWh in kJ": "3600 kJ", "1 atm to Pa": "101325 Pa", "1 bar in kPa": "100 kPa"]
    for (q, r) in conversions.sorted(by: { $0.key < $1.key }) {
        let got = Conversion.result(q)
        expect(got == r, "\(q) = \(r)\(got == r ? "" : ", not \(got ?? "nothing")")")
    }
    expect(["10 km in kg", "3 usd to eur", "sign in to mail", "1 to 2", "2+3 km to m", "1 m in", "2 lb to kg extra", "15% of 80"].allSatisfy { Conversion.result($0) == nil }, "only a number and two compatible units give a conversion")

    func windows(_ ids: UInt32...) -> [WindowRows.Entry] { ids.map { .init(id: $0, pid: 1, name: "") } }
    func numbers(_ r: WindowRows) -> [[UInt32]] { r.rows.map { $0.map(\.id) } }
    var grid = WindowRows()
    grid.update(windows(3, 1, 2, 4), near: nil) { _ in false }
    expect(numbers(grid) == [[1, 2, 3, 4]], "windows start in one row, in the order they were opened")
    let line = grid.rows
    expect(WindowRows.next(.right, from: 4, in: line) == 1 && WindowRows.next(.left, from: 1, in: line) == 4 && WindowRows.next(.down, from: 1, in: line) == 2 && WindowRows.next(.up, from: 2, in: line) == 1, "one row: around, and up and down are back and on")
    expect(WindowRows.next(.right, from: 9, in: line) == 1 && WindowRows.next(.up, from: nil, in: line) == 4 && WindowRows.next(.up, from: nil, in: []) == nil, "from a window that isn't in the rows, and with none")
    let every: Set<UInt32> = [1, 2, 3, 4]
    expect(grid.move(4, .down, open: every) && numbers(grid) == [[1, 2, 3], [4]] && !grid.move(4, .down, open: every), "down makes a new row, but not for a window that is alone in the last one")
    expect(grid.move(2, .down, open: every) && numbers(grid) == [[1, 3], [4, 2]] && grid.move(4, .right, open: every) && numbers(grid) == [[1, 3], [2, 4]], "to a row that is there, and along it")
    expect(!grid.move(4, .right, open: every) && !grid.move(9, .up, open: every), "not past the end")
    expect(WindowRows.next(.down, from: 3, in: grid.rows) == 4 && WindowRows.next(.down, from: 4, in: grid.rows) == 3 && WindowRows.next(.right, from: 3, in: grid.rows) == 1, "down keeps the column, right stays in the row")
    grid.update(windows(1, 3, 4, 5), near: 3) { $0.id == 2 }
    expect(numbers(grid) == [[1, 3, 5], [2, 4]] && grid.shown([1, 3, 4, 5]).map { $0.map(\.id) } == [[1, 3, 5], [4]], "a new window joins the row in use, a hidden one keeps its place")
    expect(WindowRows.next(.down, from: 5, in: grid.shown([1, 3, 4, 5])) == 4 && !grid.move(4, .left, open: [1, 3, 4, 5]), "a shorter row, and windows that aren't shown are passed over")
    func with(_ away: UInt32...) -> [[WindowRows.Entry]] { grid.shown([1, 3, 4, 5]).map { $0.map { var e = $0; if away.contains(e.id) { e.away = true }; return e } } }
    expect(WindowRows.next(.right, from: 1, in: with(3)) == 5 && WindowRows.next(.down, from: 1, in: with(4)) == 3 && WindowRows.next(.right, from: 1, in: with(1, 3, 4, 5)) == nil, "minimized windows are shown, but passed over")
    var back = grid, small = windows(1, 3, 4, 5); small[1].away = true
    back.update(small, near: 1) { $0.id == 2 }
    expect(numbers(back) == numbers(grid) && back.rows[0][1].away == true, "a minimized window keeps its place")
    back.update(windows(1, 3, 4, 5), near: 1) { $0.id == 2 }
    expect(back == grid, "and has it when it comes back")
    grid.update(windows(1, 3, 5), near: 3) { _ in false }
    expect(numbers(grid) == [[1, 3, 5]], "a row without windows goes away")
    expect(grid.move(3, .up, open: [1, 3, 5]) && numbers(grid) == [[3], [1, 5]], "up makes a row above")

    expect(WindowStack.order(current: 1, recent: [4, 3, 2, 1, 9], front: [1, 2, 3], others: [4, 5], aside: [4]) == [1, 2, 3, 5, 4], "⌘Tab: the window in use, then by last use, minimized ones at the end")
    expect(WindowStack.order(current: nil, recent: [], front: [7, 6], others: [], aside: []) == [7, 6], "⌘Tab: front to back when nothing was used yet")
    expect(CommandTab.start(1, count: 3, inFirst: true) == 1 && CommandTab.start(1, count: 3, inFirst: false) == 0 && CommandTab.start(-1, count: 3, inFirst: true) == 2 && CommandTab.start(1, count: 1, inFirst: true) == 0, "⌘Tab starts at the window before, ⇧⌘Tab at the last")
    expect(CommandTabView.icon(5, in: 1400) == 64 && (1...40).allSatisfy { CGFloat($0) * (CommandTabView.icon($0, in: 1432) + 20) + 24 <= 1432.5 }, "the icons fit in one line")

    let desk = CGRect(x: 0, y: 0, width: 1512, height: 982), second = CGRect(x: 1512, y: 0, width: 1000, height: 800), large = CGRect(x: 0, y: 33, width: 1512, height: 949)
    expect(WindowStack.covered([desk, second], by: [desk, large]) == [desk], "a film with a full screen of its own covers its display only")
    expect(WindowStack.covered([desk], by: [large, desk]).isEmpty && WindowStack.covered([desk], by: []).isEmpty, "a maximized window doesn't, nor a film behind another window")

    func due(_ now: [UInt32]?, _ unsure: Bool = false, _ looks: Int = 1) -> Bool { WindowStack.isDue(now: now, seen: [1, 2], unsure: unsure, looks: looks) }
    expect(!due([1, 2]) && due([2, 1]) && due([1]) && due(nil) && due([1, 2], true) && due([1, 2], false, 10), "windows are read again only if something may be different")
    // Something can open between the two lists, so a few tries.
    expect((0..<5).contains { _ in Windows.onScreen() == (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])?.compactMap { $0[kCGWindowNumber as String] as? CGWindowID } }, "the quick list has the same windows as the full one")

    let two = [Brave.Profile(folder: "Default", name: "Home", tint: 1), Brave.Profile(folder: "Profile 3", name: "Work", tint: 2)]
    expect(["News - Brave - Work", "Brave - Brave – Work", "a - Brave Browser - Work", "x - Brave - Work (Private)"].map { Brave.profile(ofWindow: $0, two)?.tint } == [2, 2, 2, nil], "the profile of a Brave window")
    expect(["Work", "Work - Brave", "Home - Brave - Workshop", ""].allSatisfy { Brave.profile(ofWindow: $0, two) == nil }, "no profile from the title of a page")
    let red = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
    expect(AppIcons.drawn(red) != nil && AppIcons.drawn(NSImage(size: NSSize(width: 32, height: 32))) == nil, "an icon that macOS hasn't loaded yet isn't kept")

    func pin(_ id: String) -> Pin { Pin(id, profiles: two)! }
    let pins = [pin("app:rex"), pin("brave:Default"), pin("brave:Profile 3")]
    expect(Pin("x", profiles: two) == nil && Pin("app:", profiles: two) == nil && pins[2].name == "Brave – Work" && pins[2].tint == 2, "what a fixed place is for")
    let w = windows(1, 2, 3, 4), fixed = WindowRows.fixed(pins, [(w[3], "rex", nil), (w[0], "other", nil), (w[1], "rex", nil), (w[2], Brave.bundle, "Profile 3")])
    expect(fixed.map(\.id) == [2, .max - 1, 3] && fixed.map(\.pin) == [nil, "brave:Default", nil], "each fixed place has its window, the first one of several, or what to open")
    var led = WindowRows(); led.lead = 3; led.update(windows(1, 4), near: nil) { _ in false }
    func ids(_ o: Set<UInt32>) -> [[UInt32]] { led.shown(o, after: fixed).map { $0.map(\.id) } }
    expect(ids([1, 4]) == [[2, .max - 1, 3, 1, 4]], "fixed places come first")
    expect(WindowRows.next(.right, from: 2, in: led.shown([1, 4], after: fixed)) == 3 && WindowRows.next(.left, from: 3, in: led.shown([1, 4], after: fixed)) == 2, "one without a window is passed over")
    expect(led.move(1, .down, open: [1, 4]) && led.move(4, .down, open: [1, 4]) && ids([1, 4]) == [[2, .max - 1, 3], [1, 4]], "the first row stays for the fixed places alone")
    expect(!led.move(2, .down, open: [1, 4]) && led.move(4, .up, open: [1, 4]) && ids([1, 4]) == [[2, .max - 1, 3, 4], [1]] && !led.move(4, .up, open: [1, 4]), "fixed ones can't be moved, others go behind them")
    expect(WindowRows.next(.down, from: 3, in: led.shown([1, 4], after: fixed)) == 1 && WindowRows.next(.up, from: 1, in: led.shown([1, 4], after: fixed)) == 2, "up and down with fixed places")
    led.update([], near: nil) { _ in false }; expect(ids([]) == [[2, .max - 1, 3]], "they are there without any other window")

    let area = CGRect(x: 0, y: 0, width: 1000, height: 600), corner = StripPlace(CGRect(x: 700, y: 500, width: 200, height: 30), in: area), low = StripPlace(CGRect(x: -20, y: 10, width: 200, height: 30), in: area)
    expect(corner.frame(CGSize(width: 300, height: 60), in: area) == CGRect(x: 600, y: 470, width: 300, height: 60) && low.frame(CGSize(width: 300, height: 60), in: area) == CGRect(x: 0, y: 10, width: 300, height: 60), "dragged icons keep the corner near the edge, and stay on the display")
    expect(corner.frame(CGSize(width: 200, height: 30), in: CGRect(x: 0, y: 0, width: 500, height: 300)) == CGRect(x: 300, y: 270, width: 200, height: 30), "also on a smaller display")
    func inBar(_ x: CGFloat, _ h: CGFloat = 28) -> CGRect { let s = CGSize(width: 200, height: h); return StripPlace(CGRect(origin: CGPoint(x: x, y: 575 - h + 5), size: s), in: area).frame(s, in: area, bar: 32, notch: 420...580) }
    expect(inBar(700) == CGRect(x: 700, y: 570, width: 200, height: 28) && inBar(700, 56).maxY == 600, "in the menu bar they line up with it")
    expect(inBar(350).minX == 220 && inBar(450).minX == 580, "and stay beside the notch")

    let going = examplePrefs([:]), right = Hotkey(kVK_ANSI_L, optionKey), four = Hotkey(kVK_ANSI_4, optionKey)
    expect(going.browseKeys.first { $0.key == right }?.does == .go(.right) && going.browseKeys.first { $0.key == Hotkey(kVK_ANSI_K, optionKey | shiftKey) }?.does == .move(.up) && going.browseKeys.first { $0.key == four }?.does == .window(4) && going.browseKeys.count == 18, "the main key and a letter or number go through the windows")
    expect(examplePrefs(["browse": false]).browseKeys.isEmpty && going.clash(right) == Prefs.browsing && going.clash(going.stripKey, exceptStrip: true) == nil, "but not when switched off")
    expect(going.stripKeys.first == "1" && going.stripKeys.last == "0" && examplePrefs(["typingMode": true]).stripKeys.allSatisfy { $0 == nil }, "the icons show keys that work")

    let screen = CGRect(x: 0, y: 25, width: 1500, height: 900), away = CGRect(x: 300, y: 300, width: 400, height: 300)
    let a = Layout.left.frame(now: away, screen: screen, gap: 0)!, b = Layout.left.frame(now: a, screen: screen, gap: 0)!, c = Layout.left.frame(now: b, screen: screen, gap: 0)!
    expect(a == CGRect(x: 0, y: 25, width: 750, height: 900) && b.width == 1000 && c.width == 500 && Layout.left.frame(now: c, screen: screen, gap: 0) == a, "a half goes to two thirds, one third and back")
    let l = Layout.left.frame(now: away, screen: screen, gap: 10)!, r = Layout.right.frame(now: away, screen: screen, gap: 10)!
    expect(l.minX == 10 && r.minX - l.maxX == 10 && r.maxX == 1490 && l.minY == 35 && l.maxY == 915, "gaps are equal")
    expect(Layout.allCases.allSatisfy { x in x.frame(now: away, screen: screen, gap: 0).map(screen.contains) ?? true }, "layouts stay on the screen")
    let whole = CGRect(x: 0, y: 0, width: 1512, height: 982), above = CGRect(x: 0, y: 94, width: 1512, height: 855), beside = CGRect(x: -1200, y: 50, width: 1200, height: 800)
    expect(NSScreen.free(whole, above, dockHides: true) == CGRect(x: 0, y: 0, width: 1512, height: 949), "a hidden Dock takes no room, the menu bar does")
    expect(NSScreen.free(whole, above, dockHides: false) == above, "a Dock that stays keeps its room")
    expect(NSScreen.free(beside, beside.insetBy(dx: 60, dy: 0), dockHides: true) == beside, "a hidden Dock at the side of another display takes no room")
    expect((1...12).allSatisfy { n in let g = Layout.cells(n); return g.count == n && abs(g.reduce(0) { $0 + $1.width * $1.height } - 1) < 1e-9 }, "a grid fills the screen")
    expect(Set(Prefs.usualKeys.values.map(\.text)).count == Prefs.usualKeys.count, "no window shortcut is used twice")
    let symbols = Layout.allCases.map(\.symbol) + (Commands.read(typingMode: false) + Crowsnest.read() + SettingsPanes.read()).compactMap { if case .symbol(let s) = $0.icon { s } else { nil } }
    let missing = Set(symbols).filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
    expect(missing.isEmpty, "symbols exist \(missing)")
    expect(Hotkey(kVK_Space, optionKey).text == "⌥Space", "names of keys")

    checkBrowsers(expect)
    let marks = Data(#"{"roots":{"bookmark_bar":{"children":[{"name":"Dev","children":[{"name":"Docs","url":"https://docs.com/"}]},{"name":"Js","url":"javascript:alert(1)"}]},"other":{},"synced":{}}}"#.utf8)
    let read = BrowserSource.brave.parseBookmarks(marks, .init(folder: "Default", name: "Me"), showProfile: true)
    expect(read.map(\.title) == ["Docs"] && read[0].subtitle == "docs.com · Dev · Me", "bookmarks with their folder")
    expect(Engine.usual[0].link("a&b=c d/é") == "https://search.brave.com/search?q=a%26b%3Dc%20d%2F%C3%A9", "web search address")

    let web = examplePrefs(["searchBrowser": Brave.bundle, "searchProfile": "Profile 2"])
    web.browsers = exampleBrowsers
    let page = "https://example.com/?x=a&y=b", safariID = "com.apple.Safari"
    expect(examplePrefs([:]).browser.arguments(page) == ["-u", page] && exampleBrowsers.choice("gone", "Default") == Browser(), "default browser, also when the chosen one is gone")
    expect(exampleBrowsers.choice(safariID, "Default").arguments(page) == ["-b", safariID, "-u", page], "another browser gets the address alone")
    expect(web.browser.arguments(page) == ["-n", "-b", Brave.bundle, "--args", "--profile-directory=Profile 2", page], "Brave gets the saved folder and address as separate arguments")
    expect(exampleBrowsers.choice(Brave.bundle, "Work").arguments(page) == ["-b", Brave.bundle, "-u", page], "an unknown folder falls back to the last profile")
    expect(exampleBrowsers.choice(Brave.bundle, Browser.ask).profile == Browser.ask && web.browser.arguments("maps:here") == ["-u", "maps:here"], "ask each time and leave other schemes alone")
    let searches = Hub(usage: Usage(file: nil), prefs: web)
    func actions(_ i: Item) -> [String] { searches.actions(i).map(\.title) }
    let choices = ["Open", "Open in Brave", "Open in Brave: Home", "Open in Brave: Work", "Open in Safari", "Copy Link"]
    expect(searches.search("g swift", in: nil).first.map(actions) == choices && searches.search("example.com", in: nil).first.map(actions) == choices, "browser and profile actions for keywords and addresses")
    let maps = Engine(name: "Maps", keyword: "m", url: "maps:{query}").item("here", in: web.browser)
    expect(actions(maps) == ["Open", "Copy Link"] && actions(read[0]) == ["Open", "Copy Link"], "no browser actions for other schemes or bookmarks")
    web.browsers.profiles[Brave.bundle]?.removeLast()
    expect(actions(Engine.usual[0].item("swift", in: web.browser)) == ["Open", "Open in Brave", "Open in Safari", "Copy Link"], "no extra action for a single profile")

    let locked = FileManager.default.temporaryDirectory.appendingPathComponent("launcher-locked-\(UUID().uuidString)").path
    FileManager.default.createFile(atPath: locked, contents: Data()); let open = Access.refused(locked); chmod(locked, 0)
    expect(!open && Access.refused(locked) && !Access.refused(locked + "-gone"), "a file that can't be read isn't the same as none")
    try? FileManager.default.removeItem(atPath: locked)
    expect(Setup.spot(CGRect(x: 100, y: 50, width: 720, height: 600), height: 1000) == CGPoint(x: 294, y: 358), "the card lies at the lower right of System Settings")

    // The folder index, on a small tree
    let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("launcher-check-\(UUID().uuidString)").path.replacingOccurrences(of: "/var/", with: "/private/var/").replacingOccurrences(of: "/private/private", with: "/private")
    func make(_ p: String) { try! FileManager.default.createDirectory(atPath: root + "/" + p, withIntermediateDirectories: true) }
    func touch(_ p: String) { FileManager.default.createFile(atPath: root + "/" + p, contents: Data()) }
    ["a/deep", "a/node_modules/x", ".hidden/y", "rust/target/debug", "rust/src", "cache/z", "bare/objects", "bare/refs", "App.app/Contents", "out/in"].forEach(make)
    ["rust/Cargo.toml", "cache/CACHEDIR.TAG", "bare/HEAD", "a/b.pdf", "a/c.txt"].forEach(touch)
    let lock = NSLock(); var folders: Set<String> = [], files: Set<String> = []
    let index = FolderIndex { d, f in lock.lock(); folders = Set(d.map { String($0.path!.dropFirst(root.count + 1)) }); files = Set(f.map(\.title)); lock.unlock() }
    func wait(_ ok: () -> Bool) -> Bool {
        for _ in 0..<80 { lock.lock(); let y = ok(); lock.unlock(); if y { return true }; usleep(100_000) }
        return false
    }
    index.start(Scope(roots: [root], leftOut: [root + "/out"], endings: ["pdf"]))
    expect(wait { folders == ["a", "a/deep", "rust", "rust/src", "cache", "bare"] && files == ["b.pdf"] }, "useful folders and files of the chosen types \(folders.sorted()) \(files)")
    usleep(500_000)
    make("a/new/inner"); touch("a/new/d.pdf"); try! FileManager.default.removeItem(atPath: root + "/rust")
    expect(wait { folders == ["a", "a/deep", "a/new", "a/new/inner", "cache", "bare"] && files == ["b.pdf", "d.pdf"] }, "changes are noticed \(folders.sorted()) \(files)")
    try! FileManager.default.moveItem(atPath: root + "/a/new", toPath: root + "/a/moved")
    expect(wait { folders.contains("a/moved/inner") && !folders.contains("a/new/inner") }, "renames are noticed")
    let inside = Browse.items(root + "/a", filter: "")?.map(\.title)
    expect(inside == ["deep", "moved", "node_modules", "b.pdf", "c.txt"], "browsing shows everything, folders first")
    expect(Browse.split("~/Pro")?.filter == "Pro" && Browse.split("~")?.dir == NSHomeDirectory() && Browse.split("/usr/")?.dir == "/usr" && Browse.split("/")?.dir == "/" && Browse.split("notes") == nil && Browse.query(NSHomeDirectory()) == "~/", "paths in the search field")

    let file = URL(fileURLWithPath: root + "/usage.json"), safari = item("Safari"), signal = item("Signal")
    checkUsage(file, signal, expect)
    let usage = Usage(file: file)
    usage.add(signal, query: "s"); usage.add(item("Secret", "", .windows), query: "s")
    let again = Usage(file: file)
    expect(again.bonus("s")[signal.id] ?? 0 > 300 && (39...40).contains(again.bonus("x")[signal.id] ?? 0) && again.bonus("s").count == 1, "what you choose is remembered, windows are not")
    let hub = Hub(usage: again, prefs: examplePrefs([:]))
    let converted = hub.search("1.5 gb in mb", in: nil).first
    expect(converted?.id == "conversion" && converted?.title == "1500 mb" && converted?.action != nil && hub.search("1.5 gb in mb", in: .apps).isEmpty && hub.search("2+3", in: nil).first?.title == "5", "a conversion has a copy action in the main results and sums still work")
    hub.items = [.apps: [safari, signal], .tabs: [item("Docs", "", .tabs, url: "https://docs.com/")], .history: [item("Docs", "", .history, url: "https://docs.com"), item("Docs old", "", .history, url: "https://docs.com/old")]]
    expect(hub.search("s", in: nil).first?.title == "Signal", "and comes first")
    expect(hub.search("docs", in: nil).map(\.title) == ["Docs", "Docs old"], "a page is listed once")
    expect(hub.search("docs", in: .history).count == 2, "but its own tab has everything")
    expect(hub.search("zzqq nothing", in: nil).first?.tag == "Web", "web search when nothing is found")

    expect(hub.search("safrai", in: .apps).map(\.title) == ["Safari"] && hub.search("dcos", in: .history).count == 2, "typos in a tab, including history")
    let matches = hub.search("safrai", in: nil)
    expect(matches.first === safari && matches.dropFirst().first?.tag == "Web", "web searches follow a spelling suggestion")
    hub.items[.apps] = [safari, item("Browser", "safrai")]
    expect(hub.search("safrai", in: .apps).map(\.title) == ["Browser"] && hub.search("safri", in: .apps).map(\.title) == ["Safari"], "ordinary subtitle hits count, but spelling changes only apply to titles")
    hub.items[.apps] = [safari, item("Safrai X"), item("Safrai")]
    expect(hub.search("safrai", in: .apps).map(\.title) == ["Safrai", "Safrai X"], "ordinary hits keep their order and exclude spelling suggestions")
    let hint = Item(.apps, id: "hint", title: "Help", icon: .symbol("star"), isHint: true)
    hub.items[.apps] = [safari, hint]
    expect(hub.search("safrai", in: .apps).map(\.id) == ["hint"], "a tab hint counts as a hit")

    checkKeys(expect)

    let clip = Clipboard()
    clip.add("one\ntwo", from: "X"); clip.add("three", from: "X"); clip.add("one\ntwo", from: "X"); clip.add("  \n", from: "X")
    expect(clip.items.map(\.title) == ["one", "three"], "clipboard has each text once")
    try? FileManager.default.removeItem(atPath: root)
    fflush(stdout)
    print(bad == 0 ? "All passed" : "\(bad) failed")
    exit(bad == 0 ? 0 : 1)
}

/// `Launcher --measure`: reads what this Mac has and prints numbers and times, no names.
func measure() -> Never {
    func time<T>(_ name: String, _ f: () -> T, _ count: (T) -> Int) -> T {
        let t = DispatchTime.now(), r = f()
        print(String(format: "%@ %6d in %6.1f ms", name.padding(toLength: 12, withPad: " ", startingAt: 0), count(r), Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6))
        return r
    }
    let hub = Hub(usage: Usage(file: nil))
    hub.items[.apps] = time("Apps", Apps.read, \.count); hub.items[.settings] = time("Settings", SettingsPanes.read, \.count)
    hub.items[.rex] = time("Rex", Rex.read, \.count); hub.items[.windows] = time("Windows", Windows.read, \.count)
    hub.items[.tabs] = time("Tabs", { BrowserSource.tabs([], prefs: hub.prefs) }, { $0.filter { !$0.isHint }.count })
    hub.items[.bookmarks] = time("Bookmarks", BrowserSource.bookmarks, \.count); hub.items[.history] = time("History", BrowserSource.history, \.count)
    hub.items[.commands] = time("Commands", { Commands.read() }, \.count); hub.items[.crowsnest] = time("Crowsnest", Crowsnest.read, \.count)
    let done = DispatchSemaphore(value: 0); var last = Date(), folders: [Item] = [], files: [Item] = []; let lock = NSLock()
    let index = FolderIndex { d, f in lock.lock(); folders = d; files = f; last = Date(); lock.unlock(); done.signal() }
    let start = Date()
    index.start(Scope(roots: [NSHomeDirectory()], leftOut: [], endings: FileType.all[0].endings))
    while done.wait(timeout: .now() + 4) == .success {}
    lock.lock(); hub.items[.folders] = folders; hub.items[.files] = files; lock.unlock()
    print("Folders \(folders.count), documents \(files.count) in \(Int(last.timeIntervalSince(start) * 1000)) ms")
    for q in ["s", "pro", "launcher", "doc", "settings", "zzzz", "safrai"] { _ = time("“\(q)”", { hub.search(q, in: nil) }, \.count) }
    print("Memory \(Int(Double(footprint()) / 1e6)) MB")
    exit(0)
}
private func footprint() -> UInt64 {
    var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }
    return i.phys_footprint
}
