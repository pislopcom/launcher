import SwiftUI
import Carbon.HIToolbox
import UniformTypeIdentifiers

/// A key of your own and what it does. Works in every app.
struct Shortcut: Codable, Identifiable, Equatable {
    var id = UUID()
    /// "terminal", "brave" (asks for the profile), "brave:<profile folder>", "path:<app, folder or file>", "url:<address>", or the id of a command
    var what: String
    var key: Hotkey?
    static let usual = [Shortcut(what: "terminal", key: Hotkey(kVK_Return, optionKey))]
        + (BrowserSource.brave.installed ? [Shortcut(what: "brave", key: Hotkey(kVK_ANSI_W, optionKey))] : [])

    private var value: String { String(what[what.index(after: what.firstIndex(of: ":") ?? what.startIndex)...]) }
    var path: String? { what.hasPrefix("path:") ? value : nil }
    var url: String? { what.hasPrefix("url:") ? value : nil }

    var name: String {
        if what == "terminal" { return "New Terminal Window" }
        if what == "brave" { return "New Brave Window, choosing the profile" }
        if what.hasPrefix("brave:") { return "New Brave Window: \(Brave.profiles().first { $0.folder == value }?.name ?? value)" }
        if let path { return path.hasSuffix(".app") ? ((path as NSString).lastPathComponent as NSString).deletingPathExtension : tilde(path) }
        if let url { return url.isEmpty ? "Web address" : url }
        return value
    }
    var icon: Icon {
        if what == "terminal" { return .symbol("terminal") }
        if what.hasPrefix("brave") || url != nil { return .symbol("globe") }
        return path.map { .file($0) } ?? .symbol("command")
    }
    /// Runs in the background.
    func run() -> String? {
        if what == "terminal" { return TerminalApp.current.open() }
        if what == "brave" { Brave.choose(); return nil }
        if what.hasPrefix("brave:") { return Brave.newWindow(value) }
        if let path { return Open.file(path) }
        if let url { return Open.link(url.contains(":") ? url : "https://" + url) }
        return Commands.read().first { $0.id == what }.map { Hub.open($0) } ?? "That command is gone."
    }
}

extension Prefs {
    /// What else the key is used for. The first one in this order gets it.
    func clash(_ k: Hotkey?, except: UUID? = nil, exceptTyping: Bool = false, exceptSwitch: Bool = false, exceptStrip: Bool = false) -> String? {
        guard let k else { return nil }
        if k == hotkey || k == hotkey2 { return "opening Launcher" }
        if !exceptTyping && k == typingKey && k != Self.none { return "typing mode" }
        if let s = shortcuts.first(where: { $0.key == k && $0.id != except }) { return s.name }
        if !exceptSwitch && k == switchKey && k != Self.none { return "switching windows" }
        if browseKeys.contains(where: { $0.key == k }) { return Self.browsing }
        if !exceptStrip && browse && k == stripKey && k != Self.none { return "the window icons" }
        if layoutKeysOn, let l = Layout.allCases.first(where: { layoutKeys[$0.rawValue] == k }) { return "\(l.rawValue) (Place Windows)" }
        return nil
    }
}

struct ShortcutsPage: View {
    @ObservedObject var prefs: Prefs
    private let commands = Commands.read().filter { $0.id.hasPrefix("command:") && !["command:New Terminal Window", "command:New Brave Window…"].contains($0.id) }
    private let profiles = Brave.profiles()
    var body: some View {
        Section {
            if prefs.typingMode { Text("Shortcuts with ⌥ and a character are paused.").foregroundStyle(.secondary) }
            ForEach($prefs.shortcuts) { $s in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        image(s.icon).frame(width: 20)
                        if s.url != nil {
                            TextField("Address", text: Binding(get: { s.url ?? "" }, set: { s.what = "url:" + $0 }), prompt: Text("example.com")).labelsHidden().textFieldStyle(.roundedBorder)
                        }
                        Menu(s.url != nil ? "Change" : s.name) { choices { s.what = $0 } }.fixedSize(horizontal: s.url != nil, vertical: false).accessibilityLabel("What \(s.name) does")
                        Spacer(minLength: 8)
                        Recorder(key: $s.key, clears: true)
                        Button { let id = s.id; prefs.shortcuts.removeAll { $0.id == id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove").accessibilityLabel("Remove \(s.name)")
                    }
                    if let c = prefs.clash(s.key, except: s.id) { Label("Also used for \(c)", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary) }
                    else if let k = s.key, prefs.refused.contains(k) { Label("macOS refused this key", systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary) }
                }
            }
            HStack {
                Menu("Add") { choices { prefs.shortcuts.append(Shortcut(what: $0, key: nil)) } }.fixedSize()
                Spacer()
                Button("Use Standard List") { prefs.shortcuts = Shortcut.usual }
            }
        } footer: {
            Text("Click what a shortcut does to change it, or its keys to press new ones. They work in every app and win over it: ⌥↩ no longer reaches programs in a terminal, for example. The keys for going through windows and for placing them are on their own pages.").foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func image(_ i: Icon) -> some View {
        switch i {
        case .symbol(let s): Image(systemName: s).foregroundStyle(.secondary)
        case .file(let p): Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable().frame(width: 18, height: 18)
        }
    }
    @ViewBuilder private func choices(_ pick: @escaping (String) -> Void) -> some View {
        Button("New Terminal Window") { pick("terminal") }
        if BrowserSource.brave.installed { Menu("New Brave Window") {
            Button("Choose the Profile Each Time") { pick("brave") }
            Divider()
            ForEach(profiles, id: \.folder) { p in Button(p.name) { pick("brave:" + p.folder) } }
        } }
        Divider()
        Button("Open App…") { choose("/Applications", apps: true, pick) }
        Button("Open Folder or File…") { choose(NSHomeDirectory(), apps: false, pick) }
        Button("Open Web Address") { pick("url:") }
        Menu("Command") { ForEach(commands, id: \.id) { c in Button(c.title) { pick(c.id) } } }
    }
    private func choose(_ start: String, apps: Bool, _ pick: (String) -> Void) {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: start); p.canChooseDirectories = !apps
        if apps { p.allowedContentTypes = [.application] }
        if p.runModal() == .OK, let u = p.url { pick("path:" + u.path) }
    }
}
