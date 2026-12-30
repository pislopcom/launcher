import SwiftUI
import Carbon.HIToolbox

/// For the pictures and checks. No action uses the stand-in window.
func exampleWindow(_ id: UInt32, _ title: String, _ app: String, _ icon: Icon) -> Item {
    let root = AXUIElementCreateApplication(getpid())
    return Item(.windows, id: String(id), title: title, subtitle: app, icon: icon, window: WindowRef(window: root, root: root, app: .current, id: id))
}
func examplePrefs(_ values: [String: Any]) -> Prefs {
    let d = UserDefaults(suiteName: UUID().uuidString)!
    d.setVolatileDomain(values, forName: UserDefaults.argumentDomain)
    return Prefs(d)
}

let exampleBrowsers = Browsers(apps: [.init(id: Brave.bundle, name: "Brave"), .init(id: "com.apple.Safari", name: "Safari")],
    profiles: [Brave.bundle: [.init(folder: "Default", name: "Home"), .init(folder: "Profile 2", name: "Work")]])

/// Development aid: `Launcher --render DIR` saves the panel and the settings in light and dark, with made-up results.
func render(to dir: String) -> Never {
    func wait(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func save(_ v: NSView, _ name: String) {
        let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }
    let hub = Hub(usage: Usage(file: nil)), home = NSHomeDirectory(), brave = Icon.file("/Applications/Brave Browser.app")
    hub.items = [.apps: Apps.read(), .commands: Commands.read(), .settings: SettingsPanes.read(), .crowsnest: Crowsnest.read(),
        .windows: [Item(.windows, id: "1", title: "Release notes – Brave", subtitle: "Brave Browser", icon: brave), Item(.windows, id: "2", title: "main.swift — launcher", subtitle: "Zed · minimized", icon: .file("/Applications/Zed.app"))],
        .rex: [Item(.rex, id: "3", title: "Build the app", subtitle: "claude · ~/Projects/app · tab 1", icon: .symbol("terminal"))],
        .tabs: [Item(.tabs, id: "4", title: "Swift.org – Documentation", subtitle: "swift.org/documentation", icon: .symbol("globe"), url: "https://swift.org/documentation")],
        .folders: [Item(.folders, id: "5", title: "Documents", subtitle: "~", icon: .file(home + "/Documents"), path: home + "/Documents", isFolder: true)]]
    let prefs = examplePrefs(["searchBrowser": Brave.bundle, "searchProfile": "Profile 2"])
    prefs.browsers = exampleBrowsers
    let sample = Hub(usage: Usage(file: nil), prefs: prefs)
    sample.items[.windows] = [exampleWindow(1, "Release notes – Brave", "Brave Browser", .symbol("globe")),
        exampleWindow(2, "main.swift — launcher", "Zed", .symbol("chevron.left.forwardslash.chevron.right"))]
    for (theme, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
        NSApp.appearance = NSAppearance(named: look)
        // The blur isn't part of a picture, so the panel stands on a plain colour here.
        func panel(_ name: String, hub: Hub = hub, _ set: (Panel) -> Void) {
            let p = Panel(hub: hub)
            p.view.layer?.backgroundColor = look == .aqua ? NSColor(white: 0.95, alpha: 1).cgColor : NSColor(white: 0.17, alpha: 1).cgColor
            set(p); wait(0.2); save(p.view, "\(name)-\(theme)")
        }
        panel("Open") { $0.update(keep: false) }
        panel("Search") { $0.set(query: "la"); $0.update(keep: false) }
        panel("Sum") { $0.set(query: "15% of 80"); $0.update(keep: false) }
        panel("Scope") { $0.set(query: "key"); $0.go(to: .settings) }
        panel("Browse") { $0.browse("/System/Library") }
        panel("Actions") { $0.enterActions(hub.items[.folders]![0]) }
        panel("Web actions", hub: sample) { $0.enterActions(Engine.usual[1].item("swift", in: prefs.browser)) }
        panel("Profiles") { p in p.list("New Brave window: which profile?", ["Home", "Work", "Test"].map { Item(.commands, id: $0, title: $0, subtitle: "New Brave window", icon: brave, tag: "") }) }
        panel("Switcher", hub: sample) { $0.startPicking(optionKey) }
        func settings(_ s: Section_, _ name: String, _ height: CGFloat = 560, _ prefs: Prefs = .shared) {
            let v = NSHostingView(rootView: SettingsView(section: s, prefs: prefs, height: height, forget: {}).background(Color(nsColor: .windowBackgroundColor)))
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: height), styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = v; wait(0.4); save(v, "Settings \(name)-\(theme)")
        }
        func view<V: View>(_ v: V, _ name: String, _ size: NSSize) {
            let v = NSHostingView(rootView: v.background(Color(nsColor: .windowBackgroundColor))), w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = v; wait(0.3); save(v, "\(name)-\(theme)")
        }
        let setup = Setup(); setup.missing = [.disk]; setup.reopen = true
        view(SetupView(setup: setup), "Permissions", Setup.size); view(DragCard(back: {}), "Drag card", Setup.card)
        let pids = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.prefix(5).map(\.processIdentifier)
        let browser = NSRunningApplication.runningApplications(withBundleIdentifier: Brave.bundle).first?.processIdentifier
        let icons = WindowStack.State(rows: [Array(pids.prefix(3)), Array(pids.dropFirst(3))].map { $0.map { .init(id: UInt32($0), pid: $0, name: "", tint: $0 == browser ? 0xff26a69a : nil, away: $0 == pids.first ? true : nil) } }, current: pids.dropFirst().first.map(UInt32.init))
        view(StripIcons(state: icons, keys: ["1", "2", "3", "4", nil]), "Window icons", NSSize(width: 200, height: 56))
        let tab = CommandTab.Model(), apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.prefix(6), root = AXUIElementCreateApplication(getpid())
        tab.all = apps.enumerated().map { i, a in .init(ref: WindowRef(window: root, root: root, app: a, id: UInt32(i + 1)), number: i < 5 ? i + 1 : nil, tint: a.processIdentifier == browser ? 0xfff3b2be : nil) }
        tab.at = 1; tab.titles = [2: "A title that is long enough to show where it is cut off, as with many pages in a browser"]
        view(CommandTabView(model: tab, chosen: { _ in }), "Command Tab", NSSize(width: 560, height: 180))
        let pinned = examplePrefs(["pins": ["app:com.apple.finder", "brave:Default", "brave:Profile 3"]])
        settings(.browse, "Fixed places", 1500, pinned)
        for s in Section_.allCases { settings(s, s.rawValue, 560, s == .web || s == .shortcuts ? prefs : .shared) }
        settings(.general, "General, all", 1000, prefs)
        settings(.windows, "Place Windows, all", 1200, prefs)
        let typing = examplePrefs(["typingMode": true])
        settings(.browse, "Typing mode", 560, typing)
        settings(.shortcuts, "Shortcuts while typing", 560, typing)
    }
    exit(0)
}
