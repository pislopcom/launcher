import AppKit

enum Apps {
    static func read() -> [Item] {
        var paths = ["/System/Library/CoreServices/Finder.app"]
        func walk(_ dir: String, _ depth: Int) {
            for e in FolderIndex.read(dir) ?? [] where !e.name.hasPrefix(".") {
                let p = dir + "/" + e.name
                if e.name.hasSuffix(".app") { paths.append(p) } else if e.isFolder && depth > 0 && !FolderIndex.isPackage(e.name) { walk(p, depth - 1) }
            }
        }
        for d in ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications", "/System/Library/CoreServices/Applications"] { walk(d, 2) }
        // Safari and others are links into a protected folder, which display names see through.
        return paths.map { p in
            let name = ((p as NSString).lastPathComponent as NSString).deletingPathExtension
            return Item(.apps, id: p, title: name, subtitle: tilde((p as NSString).deletingLastPathComponent), icon: .file(p), path: p)
        }
    }
}

/// Pages of Crowsnest (github.com/pislopcom/crowsnest). It has no links to its pages, so its View menu is used, which needs Accessibility.
enum Crowsnest {
    static let bundle = "com.pislop.crowsnest"
    /// The same names as in `Page` in Crowsnest's Hub.swift, and symbols like the ones there.
    static let pages = [("Overview", "square.grid.2x2"), ("Network", "network"), ("Processor & Memory", "cpu"), ("Storage", "internaldrive"), ("Battery", "battery.75percent"),
        ("Stay Awake", "cup.and.saucer"), ("Agents", "sparkles"), ("Projects", "folder.badge.gearshape"), ("Containers", "shippingbox"), ("Ports", "powerplug"),
        ("Data Use", "arrow.up.arrow.down"), ("History", "chart.xyaxis.line")]

    static func read() -> [Item] {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) != nil else { return [] }
        return pages.map { name, symbol in
            Item(.crowsnest, id: "crowsnest:" + name, title: name, subtitle: "Crowsnest", icon: .symbol(symbol)) { show("View", name) }
        } + [Item(.crowsnest, id: "crowsnest:settings", title: "Crowsnest Settings", subtitle: "Crowsnest", icon: .symbol("gearshape")) { show("Crowsnest", "Settings…") }]
    }
    private static func show(_ menu: String, _ entry: String) -> String? {
        if let e = Open.app(bundle) { return e }
        guard Windows.allowed else { return "Crowsnest is open. To go to a page in it, allow Accessibility in Launcher’s settings (⌘,)." }
        for _ in 0..<20 {       // it may still be starting
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
               Windows.press(menu: menu, entry: entry, in: app.processIdentifier) { return nil }
            usleep(150_000)
        }
        return "Crowsnest has no page “\(entry)”."
    }
}

/// System Settings: its pages, and the options that each page lists for System Settings' own search.
enum SettingsPanes {
    static func read() -> [Item] {
        let dir = "/System/Library/ExtensionKit/Extensions"
        return (FolderIndex.read(dir) ?? []).filter { $0.name.hasSuffix(".appex") }.flatMap { e -> [Item] in
            guard let info = NSDictionary(contentsOfFile: "\(dir)/\(e.name)/Contents/Info.plist"),
                  let ext = info["EXAppExtensionAttributes"] as? [String: Any],
                  ext["EXExtensionPointIdentifier"] as? String == "com.apple.Settings.extension.ui",
                  let attributes = ext["SettingsExtensionAttributes"] as? [String: Any],
                  attributes["allowsXAppleSystemPreferencesURLScheme"] as? Bool == true,
                  let id = info["CFBundleIdentifier"] as? String, let bundle = Bundle(path: "\(dir)/\(e.name)"), !hidden.contains(id) else { return [] }
            let name = names[id] ?? localName(bundle) ?? info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? e.name
            let link = "x-apple.systempreferences:\(id)"
            var out = [Item(.settings, id: link, title: name, subtitle: "System Settings", icon: .symbol(symbols[id] ?? "gearshape"), url: link, weight: 40)]
            var seen: Set<String> = [name]
            if let file = attributes["searchTermsFileName"] as? String, let terms = searchTerms(bundle, file) {
                for (anchor, v) in terms.sorted(by: { $0.key < $1.key }) {
                    for s in (v as? [String: Any])?["localizableStrings"] as? [[String: Any]] ?? [] {
                        guard let title = s["title"] as? String, !title.isEmpty, seen.insert(title).inserted else { continue }
                        let to = link + "?" + (anchor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
                        out.append(Item(.settings, id: to + "#" + title, title: title, subtitle: "System Settings › \(name)", words: "\(name) \(s["index"] as? String ?? "")",
                                        icon: .symbol(symbols[id] ?? "gearshape"), url: to, weight: -30))
                    }
                }
            }
            return out
        }
    }
    private static func language(_ b: Bundle) -> [String] { Bundle.preferredLocalizations(from: b.localizations, forPreferences: Locale.preferredLanguages) + ["en"] }
    private static func localName(_ b: Bundle) -> String? {
        guard let f = b.path(forResource: "InfoPlist", ofType: "loctable"), let all = NSDictionary(contentsOfFile: f) else { return nil }
        for l in language(b) { if let n = (all[l] as? [String: Any])?["CFBundleDisplayName"] as? String { return n } }
        return nil
    }
    private static func searchTerms(_ b: Bundle, _ file: String) -> [String: Any]? {
        for l in language(b) {
            if let d = NSDictionary(contentsOfFile: b.bundlePath + "/Contents/Resources/\(l).lproj/\(file).searchTerms") as? [String: Any] { return d }
        }
        return nil
    }
    /// Pages that only show up in special cases
    private static let hidden: Set = ["com.apple.FollowUpSettings.FollowUpSettingsExtension", "com.apple.ClassKit-Settings.extension", "com.apple.Classroom-Settings.extension"]
    /// Where the extension's own name is not the one System Settings shows
    private static let names = ["com.apple.Battery-Settings.extension": "Battery", "com.apple.Desktop-Settings.extension": "Desktop & Dock",
        "com.apple.ControlCenter-Settings.extension": "Control Center", "com.apple.Lock-Screen-Settings.extension": "Lock Screen",
        "com.apple.LoginItems-Settings.extension": "Login Items & Extensions", "com.apple.settings.PrivacySecurity.extension": "Privacy & Security",
        "com.apple.Accessibility-Settings.extension": "Accessibility", "com.apple.Users-Groups-Settings.extension": "Users & Groups",
        "com.apple.wifi-settings-extension": "Wi-Fi", "com.apple.Internet-Accounts-Settings.extension": "Internet Accounts",
        "com.apple.AirDrop-Handoff-Settings.extension": "AirDrop & Handoff", "com.apple.Date-Time-Settings.extension": "Date & Time",
        "com.apple.Time-Machine-Settings.extension": "Time Machine", "com.apple.Software-Update-Settings.extension": "Software Update",
        "com.apple.systempreferences.GeneralSettings": "General", "com.apple.Focus-Settings.extension": "Focus", "com.apple.HeadphoneSettings": "Headphones",
        "com.apple.Coverage-Settings.extension": "AppleCare & Warranty", "com.apple.Mouse-Settings.extension": "Mouse", "com.apple.Trackpad-Settings.extension": "Trackpad",
        "com.apple.Network-Settings.extension": "Network", "com.apple.CD-DVD-Settings.extension": "CDs & DVDs"]
    private static let symbols = ["com.apple.Battery-Settings.extension": "battery.75percent", "com.apple.Desktop-Settings.extension": "dock.rectangle",
        "com.apple.ControlCenter-Settings.extension": "switch.2", "com.apple.Lock-Screen-Settings.extension": "lock", "com.apple.settings.PrivacySecurity.extension": "hand.raised",
        "com.apple.Accessibility-Settings.extension": "accessibility", "com.apple.Users-Groups-Settings.extension": "person.2", "com.apple.wifi-settings-extension": "wifi",
        "com.apple.Keyboard-Settings.extension": "keyboard", "com.apple.Displays-Settings.extension": "display", "com.apple.Sound-Settings.extension": "speaker.wave.2",
        "com.apple.Notifications-Settings.extension": "bell", "com.apple.Network-Settings.extension": "network", "com.apple.Date-Time-Settings.extension": "clock",
        "com.apple.Software-Update-Settings.extension": "arrow.triangle.2.circlepath", "com.apple.Wallpaper-Settings.extension": "photo", "com.apple.Focus-Settings.extension": "moon",
        "com.apple.Screen-Time-Settings.extension": "hourglass", "com.apple.settings.Storage": "internaldrive", "com.apple.Mouse-Settings.extension": "computermouse",
        "com.apple.Trackpad-Settings.extension": "rectangle.and.hand.point.up.left", "com.apple.Print-Scan-Settings.extension": "printer", "com.apple.Appearance-Settings.extension": "circle.lefthalf.filled",
        "com.apple.Touch-ID-Settings.extension": "touchid", "com.apple.Spotlight-Settings.extension": "magnifyingglass", "com.apple.Localization-Settings.extension": "globe"]
}

enum Open {
    /// Opens an app, or brings it to the front.
    static func app(_ bundle: String) -> String? {
        let r = Shell.run("/usr/bin/open", ["-b", bundle])
        return r.ok ? nil : r.err
    }
    static func link(_ s: String) -> String? {
        let r = Shell.run("/usr/bin/open", ["-u", s])
        return r.ok ? nil : r.err
    }
    static func file(_ p: String) -> String? {
        guard FileManager.default.fileExists(atPath: p) else { return "\(tilde(p)) is gone." }
        let r = Shell.run("/usr/bin/open", [p])
        return r.ok ? nil : r.err
    }
}
