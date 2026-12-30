import SwiftUI
import AppKit
import Combine
import Carbon.HIToolbox
import UniformTypeIdentifiers

enum Section_: String, CaseIterable, Identifiable {
    case general = "General", search = "What to Search", files = "Files & Folders", web = "Web Search", shortcuts = "Shortcuts", browse = "Browse Windows", windows = "Place Windows"
    var id: String { rawValue }
    var symbol: String {
        switch self { case .general: "gearshape"; case .search: "checklist"; case .files: "folder"; case .web: "globe"; case .shortcuts: "command"; case .browse: "square.stack"; case .windows: "macwindow" }
    }
}

// Classes for what the views remember, because @State needs a macro that only comes with Xcode.
final class Chosen: ObservableObject { @Published var section: Section_?; init(_ s: Section_) { section = s } }
private final class Status: ObservableObject {
    @Published var login = Login.on
    @Published var windows = Windows.allowed
    static func permissions(_ prefs: Prefs) -> [BrowserSource: OSStatus] {
        Dictionary(uniqueKeysWithValues: BrowserSource.installed.filter(prefs.readsTabs).map { ($0, $0.permission(ask: false)) })
    }
    @Published var tabs: [BrowserSource: OSStatus] = [:]
    let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    func read(_ prefs: Prefs) {
        let l = Login.on, w = Windows.allowed, t = Self.permissions(prefs)
        if l != login { login = l }; if w != windows { windows = w }; if t != tabs { tabs = t }
    }
}
private final class Listening: ObservableObject { @Published var monitor: Any? }

struct SettingsView: View {
    @ObservedObject var prefs = Prefs.shared
    static let size = NSSize(width: 780, height: 560)
    @StateObject var chosen: Chosen
    let forget: () -> Void
    let height: CGFloat
    init(section: Section_ = .general, prefs: Prefs = .shared, height: CGFloat = Self.size.height, forget: @escaping () -> Void) {
        self.prefs = prefs; self.height = height
        _chosen = StateObject(wrappedValue: Chosen(section)); self.forget = forget
    }
    var body: some View {
        HStack(spacing: 0) {
            List(Section_.allCases, selection: $chosen.section) { s in Label(s.rawValue, systemImage: s.symbol).tag(s) }
                .listStyle(.sidebar).frame(width: 190)
            Divider()
            Form {
                switch chosen.section ?? .general {
                case .general: General(prefs: prefs, forget: forget)
                case .search: Places(prefs: prefs)
                case .files: Files(prefs: prefs)
                case .web: Web(prefs: prefs)
                case .shortcuts: ShortcutsPage(prefs: prefs)
                case .browse: BrowseWindows(prefs: prefs)
                case .windows: PlaceWindows(prefs: prefs)
                }
            }.formStyle(.grouped)
        }.frame(width: Self.size.width, height: height)
    }
}

private struct General: View {
    @ObservedObject var prefs: Prefs
    let forget: () -> Void
    @StateObject private var now = Status()
    @ObservedObject private var setup = Setup.shared
    var body: some View {
        Section {
            LabeledContent("Open Launcher with") { Recorder(key: Binding(get: { prefs.hotkey }, set: { if let k = $0 { prefs.hotkey = k } })) }
            LabeledContent("Or with") { Recorder(key: Binding(get: { prefs.hotkey2 == Prefs.none ? nil : prefs.hotkey2 }, set: { prefs.hotkey2 = $0 ?? Prefs.none }), clears: true) }
            if prefs.refused.contains(prefs.hotkey) || prefs.refused.contains(prefs.hotkey2) { Text("macOS refused this shortcut. Choose another.").foregroundStyle(.red) }
            LabeledContent { Recorder(key: Binding(get: { prefs.switchKey == Prefs.none ? nil : prefs.switchKey }, set: { prefs.switchKey = $0 ?? Prefs.none }), clears: true) } label: { Text("Switch windows with"); Text("Keep holding it and press a window’s letter, or let go and type to search") }
            if prefs.switchKey != Prefs.none {
                if let c = prefs.clash(prefs.switchKey, exceptSwitch: true) { Text("Also used for \(c)").foregroundStyle(.secondary) }
                else if prefs.refused.contains(prefs.switchKey) { Text("macOS refused this shortcut. Choose another.").foregroundStyle(.red) }
            }
            LabeledContent("Toggle typing mode") { Recorder(key: Binding(get: { prefs.typingKey == Prefs.none ? nil : prefs.typingKey }, set: { prefs.typingKey = $0 ?? Prefs.none }), clears: true) }
            if prefs.typingKey != Prefs.none {
                if let c = prefs.clash(prefs.typingKey, exceptTyping: true) { Text("Also used for \(c)").foregroundStyle(.secondary) }
                else if prefs.refused.contains(prefs.typingKey) { Text("macOS refused this shortcut. Choose another.").foregroundStyle(.red) }
            }
            let terminals = TerminalApp.installed
            Picker("Terminal", selection: Binding(get: { TerminalApp.choice(prefs.terminal, terminals) }, set: { prefs.terminal = $0.rawValue })) {
                ForEach(terminals, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Open at login", isOn: Binding(get: { now.login }, set: { Login.on = $0; now.read(prefs) }))
            Toggle("Show in the menu bar", isOn: $prefs.menuBar)
        }
        Section {
            Toggle(isOn: $prefs.override) { Text("Override macOS shortcuts"); Text("For keys macOS keeps for itself, such as ⌃← or ⌘Tab. Needs Accessibility") }
            Toggle(isOn: $prefs.switcher) { Text("⌘Tab switches windows instead of apps"); Text("Keep ⌘ down to see them, then ⇥ or L for the next, H for the one before, or a number") }.disabled(!prefs.override)
        } footer: { Text("While this is on, Launcher sees each key you press before other apps do, and takes only your shortcuts. It keeps nothing. macOS leaves it out while you type a password.").foregroundStyle(.secondary) }
        Section("Permissions") {
            LabeledContent {
                if now.windows { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button("Allow…") { Windows.ask() } }
            } label: { Text("Accessibility"); Text("To find, switch and arrange windows, and to go to pages in Crowsnest") }
            ForEach(BrowserSource.allCases.filter { prefs.readsTabs($0) && now.tabs[$0] != nil }, id: \.self) { b in
                let status = now.tabs[b] ?? OSStatus(procNotFound)
                LabeledContent {
                    if status == noErr { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    else if status == OSStatus(procNotFound) { Text("Open \(b.name) first").foregroundStyle(.secondary) }
                    else { Button("Allow…") { DispatchQueue.global().async { if prefs.readsTabs(b) { _ = b.allow(status) } } } }
                } label: { Text(b.name); Text("To list open tabs and switch to them") }
            }
            LabeledContent {
                if setup.missing.contains(.disk) { Button("Allow…") { setup.show() } } else { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } label: { Text("Full Disk Access"); Text("To read browser profiles, bookmarks and history") }
        }
        .onAppear { now.read(prefs) }
        .onReceive(now.clock) { _ in now.read(prefs); setup.read() }
        Section {
            LabeledContent { Button("Forget", action: forget) } label: { Text("What you opened"); Text("Kept on this Mac, so that what you use often comes first") }
        }
    }
}

private struct Places: View {
    @ObservedObject var prefs: Prefs
    var body: some View {
        Section {
            ForEach(Kind.allCases.filter(\.available), id: \.self) { k in
                Picker(selection: Binding(get: { prefs.place(k) }, set: { prefs.places[k] = $0 })) {
                    ForEach(Place.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                } label: { Text(k.rawValue); Text(k.about) }
                if k == .tabs && BrowserSource.safari.installed {
                    Toggle(isOn: $prefs.safariTabs) {
                        Text("Include Safari tabs")
                        Text("Safari doesn’t identify private windows, so their tabs may appear in results too.")
                    }.disabled(prefs.place(.tabs) == .off)
                }
            }
        } footer: { Text("“Own tab only” keeps something out of the main results. Press ⇥ to go through the tabs, or type the start of a tab’s name and then ⇥. What is off is not read at all.").foregroundStyle(.secondary) }
    }
}

private struct Files: View {
    @ObservedObject var prefs: Prefs
    var body: some View {
        Section {
            ForEach(FileType.all) { t in
                Toggle(t.id, isOn: Binding(get: { prefs.everyType || prefs.types.contains(t.id) }, set: { if $0 { prefs.types.insert(t.id) } else { prefs.types.remove(t.id) } })).disabled(prefs.everyType)
            }
            Toggle("Files of every type", isOn: $prefs.everyType)
        } header: { Text("File types") } footer: {
            Text(prefs.place(.files) == .off ? "Files are off under What to Search." : "Press the space bar in an empty search to search files.").foregroundStyle(.secondary)
        }
        FolderList(title: "Look in", list: $prefs.roots, note: "Hidden folders, ~/Library, and what programs make for themselves, such as node_modules, build output and caches, are always left out.")
        FolderList(title: "Leave out", list: $prefs.leftOut, note: "Neither these folders nor what is in them is found.")
    }
}
private struct FolderList: View {
    let title: String
    @Binding var list: [String]
    let note: String
    var body: some View {
        Section {
            ForEach(list, id: \.self) { f in
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: f)).resizable().frame(width: 18, height: 18)
                    Text(tilde(f)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { list.removeAll { $0 == f } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove").accessibilityLabel("Remove \(tilde(f))")
                }
            }
            Button("Add Folder…") {
                let p = NSOpenPanel()
                p.canChooseDirectories = true; p.canChooseFiles = false; p.allowsMultipleSelection = true
                if p.runModal() == .OK { for u in p.urls where !list.contains(u.path) { list.append(u.path) } }
            }
        } header: { Text(title) } footer: { Text(note).foregroundStyle(.secondary) }
    }
}

private struct Web: View {
    @ObservedObject var prefs: Prefs
    @ObservedObject private var setup = Setup.shared
    var body: some View {
        Section {
            Picker("Open searches in", selection: Binding(get: { prefs.browser.id }, set: { prefs.searchBrowser = $0 })) {
                Text("Default Browser").tag("")
                ForEach(prefs.browsers.apps, id: \.id) { Text($0.name).tag($0.id) }
            }
            if prefs.browser.chromium {
                Picker("Profile", selection: Binding(get: { prefs.browser.profile }, set: { if prefs.browser.id == Brave.bundle { prefs.searchProfile = $0 } else { prefs.chromeProfile = $0 } })) {
                    Text("Last Used").tag("")
                    Text("Ask Each Time").tag(Browser.ask)
                    ForEach(prefs.browsers.profiles[prefs.browser.id] ?? [], id: \.folder) { Text($0.name).tag($0.folder) }
                }
                if setup.missing.contains(.disk) && prefs.browsers.profiles[prefs.browser.id]?.isEmpty == true {
                    LabeledContent { Button("Allow…") { setup.show() } } label: { Text("Your profiles are missing"); Text("macOS doesn’t let Launcher read this browser’s files yet") }
                }
            }
        }
        Section {
            ForEach($prefs.engines) { $e in
                HStack {
                    TextField("Name", text: $e.name).frame(width: 110)
                    TextField("Keyword", text: $e.keyword).frame(width: 55)
                    TextField("Address", text: $e.url)
                    Button { prefs.engines.removeAll { $0.id == e.id } } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove").accessibilityLabel("Remove \(e.name)")
                }.labelsHidden().textFieldStyle(.roundedBorder)
            }
            HStack {
                Button("Add") { prefs.engines.append(Engine(name: "New", keyword: "", url: "https://example.com/?q={query}")) }
                Spacer()
                Button("Use Standard List") { prefs.engines = Engine.usual }
            }
        } header: { Text("Name, keyword and address") } footer: {
            Text("Type the keyword, a space and what to search for. {query} in the address stands for that. When nothing is found, the first three are offered.").foregroundStyle(.secondary)
        }
    }
}

private struct BrowseWindows: View {
    @ObservedObject var prefs: Prefs
    private let profiles = Brave.profiles()
    private func add(_ id: String) { if !prefs.pins.contains(id) { prefs.pins.append(id) } }
    @ViewBuilder private func row(_ i: Int, _ id: String) -> some View {
        let p = Pin(id, profiles: profiles), name = p?.name ?? id
        HStack {
            Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 18)
            WindowIcon(pid: 0, size: 18, tint: p?.tint, path: p?.path)
            Text(name)
            Spacer()
            Button { prefs.pins.swapAt(i, i - 1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).help("Move up").accessibilityLabel("Move \(name) up")
            Button { prefs.pins.swapAt(i, i + 1) } label: { Image(systemName: "chevron.down") }.disabled(i == prefs.pins.count - 1).help("Move down").accessibilityLabel("Move \(name) down")
            Button { prefs.pins.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }.help("Remove").accessibilityLabel("Remove \(name)")
        }.buttonStyle(.borderless)
    }
    var body: some View {
        Section {
            if prefs.typingMode { Text("Shortcuts with ⌥ and a character are paused.").foregroundStyle(.secondary) }
            Toggle(isOn: $prefs.browse) { Text("Go through windows with ⌥"); Text("H J K L for left, down, up and right, 1 to 9 and 0 for the first ten. With ⇧, H J K L move the window among the icons, also to a row of its own") }
        } footer: { Text("New windows go to the end of the row in use. Windows are only brought to the front, never moved or resized.").foregroundStyle(.secondary) }
        Section {
            Toggle(isOn: $prefs.strip) { Text("Show window icons"); Text("Above all windows. Click one to go there. Drag the dots at the left to move them, double-click to put them back") }
            LabeledContent("Show or hide them with") { Recorder(key: Binding(get: { prefs.stripKey == Prefs.none ? nil : prefs.stripKey }, set: { prefs.stripKey = $0 ?? Prefs.none }), clears: true) }
            if prefs.stripKey != Prefs.none {
                if let c = prefs.clash(prefs.stripKey, exceptStrip: true) { Text("Also used for \(c)").foregroundStyle(.secondary) }
                else if prefs.refused.contains(prefs.stripKey) { Text("macOS refused this shortcut. Choose another.").foregroundStyle(.red) }
            }
        }.disabled(!prefs.browse)
        Section {
            ForEach(Array(prefs.pins.enumerated()), id: \.element) { i, id in row(i, id) }
            HStack {
                Button("Add App…") {
                    let p = NSOpenPanel()
                    p.directoryURL = URL(fileURLWithPath: "/Applications"); p.allowedContentTypes = [.application]
                    if p.runModal() == .OK, let u = p.url, let id = Bundle(url: u)?.bundleIdentifier { add("app:" + id) }
                }
                let left = profiles.filter { !prefs.pins.contains("brave:" + $0.folder) }
                if !left.isEmpty { Menu("Add Brave Profile") { ForEach(left, id: \.folder) { p in Button(p.name) { add("brave:" + p.folder) } } }.fixedSize() }
            }
        } header: { Text("Always first") } footer: { Text("These keep their number, also while closed: then the icon is dimmed, and its number or a click opens it. H J K L pass over it.").foregroundStyle(.secondary) }.disabled(!prefs.browse)
        Section {
            MainKey(prefs: prefs)
            ForEach(WindowKey.all, id: \.id) { w in WindowKeyRow(prefs: prefs, item: w) }
            Button("Use Standard Shortcuts") { prefs.windowKeys = [:] }
        } header: { Text("Shortcuts") } footer: { Text("They win over the window shortcuts, and over the same keys in other apps.").foregroundStyle(.secondary) }.disabled(!prefs.browse)
    }
}

/// The key held for going through windows
private struct MainKey: View {
    @ObservedObject var prefs: Prefs
    private let mods = [("⌥", optionKey), ("⌃⌥", controlKey | optionKey), ("⌥⌘", optionKey | cmdKey), ("⌃⌥⌘", controlKey | optionKey | cmdKey)]
    var body: some View { Picker("Main key", selection: $prefs.windowMod) { ForEach(mods, id: \.1) { Text($0.0).tag($0.1) } } }
}
private struct WindowKeyRow: View {
    @ObservedObject var prefs: Prefs
    let item: WindowKey
    var body: some View {
        LabeledContent {
            HStack {
                if let k = prefs.windowKey(item), prefs.refused.contains(k) { Image(systemName: "exclamationmark.triangle").help("macOS refused this shortcut") }
                Recorder(key: Binding(get: { prefs.windowKey(item) }, set: { prefs.windowKeys[item.id] = $0 ?? Prefs.none }), clears: true)
            }
        } label: { Label(item.title, systemImage: item.symbol) }
    }
}

private struct PlaceWindows: View {
    @ObservedObject var prefs: Prefs
    var body: some View {
        Section {
            Toggle("Shortcuts for windows", isOn: $prefs.layoutKeysOn)
        } footer: { Text("Pressing a half again makes it two thirds, then one third. All of these also work from the search: type “left half”, or press → on a window. They need Accessibility.").foregroundStyle(.secondary) }
        Section {
            ForEach(Layout.allCases, id: \.self) { l in
                LabeledContent {
                    HStack {
                        if let k = prefs.layoutKeys[l.rawValue], prefs.refused.contains(k) { Image(systemName: "exclamationmark.triangle").help("macOS refused this shortcut") }
                        Recorder(key: Binding(get: { prefs.layoutKeys[l.rawValue] }, set: { prefs.layoutKeys[l.rawValue] = $0 }), clears: true)
                    }
                } label: { Label(l.rawValue, systemImage: l.symbol) }
            }.disabled(!prefs.layoutKeysOn)
            Button("Use Standard Shortcuts") { prefs.layoutKeys = Prefs.usualKeys }
        }
        Section {
            Toggle("Gaps", isOn: $prefs.gapsOn)
            size("Between windows", $prefs.gap); size("At the edges", $prefs.outerGap)
        } header: { Text("Gaps") } footer: { Text("Left free around windows that you place.").foregroundStyle(.secondary) }
    }
    private func size(_ name: String, _ v: Binding<Double>) -> some View {
        LabeledContent(name) { HStack { Slider(value: v, in: 0...40, step: 2).frame(width: 160); Text("\(Int(v.wrappedValue))").monospacedDigit().frame(width: 22, alignment: .trailing) } }.disabled(!prefs.gapsOn)
    }
}

/// Click, then press the keys.
struct Recorder: View {
    @Binding var key: Hotkey?
    var clears = false
    @StateObject private var on = Listening()
    var body: some View {
        HStack(spacing: 4) {
            Button { on.monitor == nil ? listen() : stop() } label: { Text(on.monitor != nil ? "Press keys…" : key?.text ?? "None").frame(minWidth: 80) }
            if clears && key != nil { Button { key = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove").accessibilityLabel("Remove the shortcut") }
        }.onDisappear(perform: stop)
    }
    private func listen() {
        KeyTap.set(capture: { k in key = k; stop() })
        Hotkeys.set([])         // or the shortcuts in use would run instead of arriving here
        on.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            let plain = e.modifierFlags.intersection([.command, .option, .control]).isEmpty
            if plain && e.keyCode != 53 && !(96...122).contains(e.keyCode) { NSSound.beep(); return nil }        // a single letter would be lost for typing
            if !(plain && e.keyCode == 53) { key = Hotkey(e) }
            stop()
            return nil
        }
    }
    private func stop() {
        guard let m = on.monitor else { return }
        NSEvent.removeMonitor(m); on.monitor = nil
        KeyTap.set(capture: nil)
        Prefs.shared.keysChanged()
    }
}
