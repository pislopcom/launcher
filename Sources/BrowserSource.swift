import AppKit
import SQLite3

enum BrowserSource: String, CaseIterable {
    case brave = "com.brave.Browser", chrome = "com.google.Chrome", safari = "com.apple.Safari"

    var name: String { switch self { case .brave: "Brave"; case .chrome: "Chrome"; case .safari: "Safari" } }
    var application: URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rawValue) { return url }
        let app = self == .brave ? "Brave Browser" : self == .chrome ? "Google Chrome" : "Safari"
        let url = URL(fileURLWithPath: "/Applications/\(app).app")
        return Bundle(url: url)?.bundleIdentifier == rawValue ? url : nil
    }
    var installed: Bool { application != nil }
    static var installed: [Self] { allCases.filter(\.installed) }
    var data: String {
        let library = NSHomeDirectory() + "/Library/"
        switch self {
        case .brave: return library + "Application Support/BraveSoftware/Brave-Browser"
        case .chrome: return library + "Application Support/Google/Chrome"
        case .safari: return library + "Safari"
        }
    }
    private var prefix: String { self == .brave ? "" : rawValue + ":" }
    private var suffix: String { self == .brave ? "" : " · " + name }

    // MARK: Tabs

    func permission(ask: Bool) -> OSStatus {
        let target = NSAppleEventDescriptor(bundleIdentifier: rawValue)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
    }
    func allow(_ status: OSStatus) -> String? {
        if status == OSStatus(errAEEventNotPermitted) { return Open.link("x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Automation") }
        _ = permission(ask: true); return nil
    }
    private func script(_ code: String, _ args: [String] = []) -> (ok: Bool, out: Data, err: String) {
        Shell.run("/usr/bin/osascript", ["-l", "JavaScript", "-e", "const b = Application('\(rawValue)'), safari = \(self == .safari);\n" + code, "--"] + args, timeout: 5)
    }
    static func safariTab(_ item: Item) -> Bool { item.id.hasPrefix(safari.prefix) }
    static func tabs(_ previous: [Item], prefs: Prefs) -> [Item] {
        parallel(installed.filter(prefs.readsTabs)) { b in
            b.tabs(prefs) ?? previous.filter { $0.tag == b.name + " tab" }
        }.flatMap { $0 }
    }
    private func tabs(_ prefs: Prefs) -> [Item]? {
        guard prefs.readsTabs(self) else { return [] }
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty else { return [] }
        let p = permission(ask: false)
        guard p == noErr else {
            return [Item(.tabs, id: prefix + "allow-tabs", title: "Allow Launcher to see your \(name) tabs", subtitle: "macOS asks whether Launcher may control \(name)", icon: .symbol("hand.raised"), isHint: true) { prefs.readsTabs(self) ? allow(p) : nil }]
        }
        guard prefs.readsTabs(self) else { return [] }
        let r = script(Self.listTabs)
        guard r.ok, let rows = try? JSONSerialization.jsonObject(with: r.out) as? [[String: Any]] else { return nil }
        return parseTabs(rows, prefs: prefs)
    }
    // Ask for whole columns, and only after checking the window.
    static let listTabs = """
        const rows = [];
        for (const w of b.windows()) {
          if (!safari && w.mode() !== 'normal') continue;
          const u = w.tabs.url();
          rows.push({w:String(w.id()), i:safari ? u.map((_,i)=>String(i)) : w.tabs.id().map(String),
                     t:safari ? w.tabs.name() : w.tabs.title(), u:u});
        }
        JSON.stringify(rows)
        """
    func parseTabs(_ rows: [[String: Any]], prefs: Prefs) -> [Item] {
        rows.flatMap { row -> [Item] in
            guard let window = row["w"] as? String, let ids = row["i"] as? [String], let titles = row["t"] as? [Any],
                  let urls = row["u"] as? [Any], ids.count == titles.count, ids.count == urls.count else { return [] }
            return ids.indices.compactMap { k in
                let tab = ids[k], url = urls[k] as? String ?? "", title = titles[k] as? String ?? ""
                guard !url.contains("\0"), !url.isEmpty || !title.isEmpty else { return nil }
                let id = self == .safari ? window + ":" + tab : tab
                return Item(.tabs, id: prefix + "tab:" + id, title: title.isEmpty ? short(url) : title, subtitle: short(url) + suffix,
                            words: url, icon: .symbol("globe"), url: url, tag: name + " tab") { prefs.readsTabs(self) ? show(window, tab, url) : nil }
            }
        }
    }
    static let selectTab = """
        function run(a) {
          for (const w of b.windows()) {
            if (safari) {
              if (String(w.id()) !== a[0]) continue;
              const urls = w.tabs.url(), n = Number(a[1]);
              if ((urls[n] || '') !== a[2] || n >= urls.length) continue;
              w.currentTab = w.tabs[n];
              if (w.miniaturized()) w.miniaturized = false;
            } else {
              if (w.mode() !== 'normal') continue;
              const n = w.tabs.id().map(String).indexOf(a[1]);
              if (n < 0) continue;
              w.activeTabIndex = n + 1;
              if (w.minimized()) w.minimized = false;
            }
            w.index = 1; b.activate(); return 'ok';
          }
          return 'gone';
        }
        """
    private func show(_ window: String, _ tab: String, _ url: String) -> String? {
        let r = script(Self.selectTab, [window, tab, self == .safari ? url : ""])
        guard r.ok else { return "\(name) didn’t switch to the tab. \(r.err)" }
        return String(decoding: r.out, as: UTF8.self).contains("ok") ? nil : "That tab is closed or has moved."
    }

    // MARK: Profiles

    typealias Profile = Brave.Profile
    static func validFolder(_ s: String) -> Bool { !s.isEmpty && s != "." && s != ".." && !s.contains("/") && !s.contains("\0") }
    func profiles(recentFirst: Bool = false) -> [Profile] {
        guard self != .safari, let d = FileManager.default.contents(atPath: data + "/Local State") else { return [] }
        return Self.parseProfiles(d, recentFirst: recentFirst)
    }
    static func parseProfiles(_ d: Data, recentFirst: Bool) -> [Profile] {
        guard let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let all = (j["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] else { return [] }
        let list = all.filter { validFolder($0.key) }.map { p in
            // The color it was given. The one of the window's frame is a darker shade of it, too dark for a dot.
            let color = (p.value["profile_color_seed"] ?? p.value["profile_highlight_color"]) as? Int
            return Profile(folder: p.key, name: p.value["name"] as? String ?? p.key, tint: color.map { UInt32(truncatingIfNeeded: $0) })
        }.sorted { $0.folder < $1.folder }
        func used(_ p: Profile) -> Double { all[p.folder]?["active_time"] as? Double ?? 0 }
        return recentFirst ? list.sorted { used($0) > used($1) } : list
    }
    private func short(_ u: String) -> String {
        guard let s = u.range(of: "://") else { return String(u.prefix(120)) }
        let rest = u[s.upperBound...].prefix(120)
        return String(rest.hasPrefix("www.") ? rest.dropFirst(4) : rest).trimmingCharacters(in: ["/"])
    }

    // MARK: Bookmarks and history

    private var stores: [Profile] { self == .safari ? [Profile(folder: "", name: "")] : profiles() }
    private func path(_ kind: Kind, _ p: Profile) -> String {
        if self == .safari { return data + (kind == .history ? "/History.db" : "/Bookmarks.plist") }
        return data + "/" + p.folder + (kind == .history ? "/History" : "/Bookmarks")
    }
    var refused: Bool {
        if self != .safari && Access.refused(data + "/Local State") { return true }
        return stores.contains { Access.refused(path(.bookmarks, $0)) || Access.refused(path(.history, $0)) }
    }
    static func stamp(_ kind: Kind) -> String {
        installed.map { b in
            b.rawValue + b.stores.map { p in
                let file = b.path(kind, p)
                return p.folder + p.name + (kind == .history ? [file, file + "-wal"] : [file]).map {
                    let date = (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date
                    return String(date?.timeIntervalSince1970 ?? 0)
                }.joined(separator: ":")
            }.joined()
        }.joined()
    }
    static func bookmarks() -> [Item] {
        installed.flatMap { b -> [Item] in
            let all = b.stores
            return all.flatMap { p in
                FileManager.default.contents(atPath: b.path(.bookmarks, p)).map { b.parseBookmarks($0, p, showProfile: all.count > 1) } ?? []
            }
        }
    }
    func parseBookmarks(_ d: Data, _ p: Profile, showProfile: Bool) -> [Item] {
        var out: [Item] = []
        func walk(_ n: [String: Any], _ folders: [String]) {
            let safari = self == .safari
            if let url = n[safari ? "URLString" : "url"] as? String {
                guard Browser.web(url) else { return }
                let title = (safari ? (n["URIDictionary"] as? [String: Any])?["title"] : n["name"]) as? String ?? ""
                let place = folders + (showProfile ? [p.name] : [])
                out.append(Item(.bookmarks, id: prefix + "bookmark:\(p.folder):\(url)", title: title.isEmpty ? short(url) : title,
                                subtitle: ([short(url)] + place).joined(separator: " · ") + suffix, words: ([url] + place).joined(separator: " "),
                                icon: .symbol("bookmark"), url: url) { Browser(id: rawValue, profile: p.folder).open(url, title) })
            } else {
                for case let c as [String: Any] in n[safari ? "Children" : "children"] as? [Any] ?? [] {
                    let folder = c[safari ? "Title" : "name"] as? String ?? ""
                    walk(c, c[safari ? "Children" : "children"] != nil && !folder.isEmpty ? folders + [folder] : folders)
                }
            }
        }
        if self == .safari {
            if let root = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] { walk(root, []) }
        } else if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let roots = j["roots"] as? [String: Any] {
            for r in ["bookmark_bar", "other", "synced"] { if let n = roots[r] as? [String: Any] { walk(n, []) } }
        }
        return out
    }

    typealias Visit = (date: Date, item: Item)
    static func history() -> [Item] {
        installed.flatMap { b -> [Visit] in
            let all = b.stores
            return all.flatMap { b.history(b.path(.history, $0), $0, showProfile: all.count > 1) }
        }.sorted { $0.date > $1.date }.map(\.item)
    }
    /// Read committed visits (including the write-ahead log) without a copy on disk.
    func history(_ file: String, _ p: Profile, showProfile: Bool) -> [Visit] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(file, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        if let visits = visits(db, p, showProfile: showProfile) { return visits }
        // Chromium can keep an exclusive lock. Read a snapshot in memory in that case.
        guard sqlite3_errcode(db) == SQLITE_BUSY, var data = try? Data(contentsOf: URL(fileURLWithPath: file)) else { return [] }
        return data.withUnsafeMutableBytes { bytes in
            var copy: OpaquePointer?
            defer { sqlite3_close(copy) }
            let size = Int64(bytes.count)
            guard sqlite3_open(":memory:", &copy) == SQLITE_OK,
                  sqlite3_deserialize(copy, "main", bytes.bindMemory(to: UInt8.self).baseAddress, size, size, UInt32(SQLITE_DESERIALIZE_READONLY)) == SQLITE_OK else { return [] }
            return visits(copy, p, showProfile: showProfile) ?? []
        }
    }
    private func visits(_ db: OpaquePointer?, _ p: Profile, showProfile: Bool) -> [Visit]? {
        var s: OpaquePointer?
        defer { sqlite3_finalize(s) }
        // SQLite takes the title from the row with the latest visit.
        let sql = self == .safari ? """
            SELECT i.url, v.title, i.visit_count, max(v.visit_time)
            FROM history_items i JOIN history_visits v ON v.history_item = i.id
            GROUP BY i.id ORDER BY 4 DESC LIMIT 5000
            """ : "SELECT url, title, visit_count, last_visit_time FROM urls WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT 5000"
        guard sqlite3_exec(db, "PRAGMA temp_store=MEMORY", nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK else { return nil }
        var out: [Visit] = []
        while true {
            let status = sqlite3_step(s)
            if status == SQLITE_DONE { return out }
            guard status == SQLITE_ROW else { return nil }
            guard let u = sqlite3_column_text(s, 0) else { continue }
            let url = String(cString: u), title = sqlite3_column_text(s, 1).map { String(cString: $0) } ?? ""
            guard Browser.web(url), url.utf8.count == sqlite3_column_bytes(s, 0) else { continue }
            let time = sqlite3_column_double(s, 3)
            let date = self == .safari ? Date(timeIntervalSinceReferenceDate: time) : Date(timeIntervalSince1970: time / 1e6 - 11644473600)
            let item = Item(.history, id: prefix + "history:\(p.folder):\(url)", title: title.isEmpty ? short(url) : title,
                            subtitle: short(url) + (showProfile ? " · \(p.name)" : "") + suffix, words: url, icon: .symbol("clock.arrow.circlepath"),
                            url: url, weight: min(Int(sqlite3_column_int(s, 2)), 40)) { Browser(id: rawValue, profile: p.folder).open(url, title) }
            out.append((date, item))
        }
    }
}
