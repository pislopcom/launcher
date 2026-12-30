import AppKit

struct Browsers {
    struct App { let id: String, name: String }
    var apps: [App] = [], profiles: [String: [Brave.Profile]] = [:]

    static func read() -> Browsers {
        var seen: Set<String> = ["com.pislop.launcher"]
        let urls = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!)
        let apps = (urls + BrowserSource.allCases.compactMap(\.application)).compactMap { url -> App? in
            guard let id = Bundle(url: url)?.bundleIdentifier, seen.insert(id).inserted else { return nil }
            return App(id: id, name: id == Brave.bundle ? "Brave" : url.deletingPathExtension().lastPathComponent)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var result = Browsers(apps: apps)
        for b in BrowserSource.allCases where b != .safari && seen.contains(b.rawValue) {
            result.profiles[b.rawValue] = b.profiles().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return result
    }

    func choice(_ browser: String, _ profile: String) -> Browser {
        guard apps.contains(where: { $0.id == browser }) else { return Browser() }
        return Browser(id: browser, profile: profile).checked(profiles[browser] ?? [])
    }
}

struct Browser: Equatable {
    var id = "", profile = ""
    static let ask = "/"      // never a folder name
    static var choose: (String, [Item]) -> Void = { _, _ in }

    var chromium: Bool { id == Brave.bundle || id == BrowserSource.chrome.rawValue }
    func checked(_ profiles: [Brave.Profile]) -> Browser {
        if chromium && (profile == Self.ask || profiles.contains { $0.folder == profile }) { return self }
        return Browser(id: id)
    }
    static func address(_ q: String) -> Bool {
        q.range(of: #"^(https?://\S+|([a-z0-9-]+\.)+[a-z]{2,}(/\S*)?)$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }
    static func web(_ url: String) -> Bool {
        guard !url.contains("\0") else { return false }
        let start = url.prefix(8).lowercased()
        return start.hasPrefix("https://") || start.hasPrefix("http://")
    }
    func item(_ id: String, _ title: String, _ symbol: String, _ url: String) -> Item {
        Item(.commands, id: id, title: title, icon: .symbol(symbol), url: url, tag: "Web") { open(url, title) }
    }
    func arguments(_ url: String) -> [String] {
        if id.isEmpty || !Self.web(url) { return ["-u", url] }
        if chromium && !profile.isEmpty && profile != Self.ask {
            return ["-n", "-b", id, "--args", "--profile-directory=" + profile, url]
        }
        return ["-b", id, "-u", url]
    }
    /// A browser or profile may have gone away while the panel was open.
    func open(_ url: String, _ title: String) -> String? {
        guard !url.contains("\0") else { return "Invalid address." }
        var target = self
        if !id.isEmpty && Self.web(url) {
            guard (BrowserSource(rawValue: id)?.application ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)) != nil else { return Open.link(url) }
            if chromium && !profile.isEmpty {
                guard let b = BrowserSource(rawValue: id) else { return nil }
                let profiles = b.profiles(recentFirst: true).filter { FileManager.default.fileExists(atPath: b.data + "/" + $0.folder) }
                if profile == Self.ask && !profiles.isEmpty {
                    Self.choose(title, profiles.map { p in
                        Item(.commands, id: "search-profile:" + p.folder, title: p.name, subtitle: title, icon: .symbol("globe"), tag: "") {
                            Browser(id: id, profile: p.folder).open(url, title)
                        }
                    })
                    return nil
                }
                target = checked(profiles)
            }
        }
        let r = Shell.run("/usr/bin/open", target.arguments(url))
        return r.ok ? nil : r.err
    }
}
