import AppKit
import ApplicationServices

struct WindowRef { let window: AXUIElement, root: AXUIElement, app: NSRunningApplication, id: CGWindowID }

/// Windows of other apps, through Accessibility. macOS has no other way to read their titles or to bring one window to the front.
enum Windows {
    static var allowed: Bool { AXIsProcessTrusted() }
    static func ask() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
    /// Apps whose windows can hold macOS's own tabs
    private static let tabbed: Set = ["com.apple.Terminal", "com.googlecode.iterm2", "com.apple.finder"]

    static func read() -> [Item] {
        guard allowed else {
            return [Item(.windows, id: "allow-windows", title: "Allow Launcher to see your windows", subtitle: "Opens System Settings: turn on Launcher under Accessibility", icon: .symbol("macwindow.badge.plus"), isHint: true) {
                DispatchQueue.main.async { ask() }; return nil
            }]
        }
        let me = getpid(), apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited && $0.processIdentifier != me && !$0.isTerminated }
        // Every window, front to back. Without titles, but it tells which app has windows, and in what order.
        var order: [CGWindowID: Int] = [:], ofApp: [pid_t: Set<CGWindowID>] = [:]
        for (i, w) in (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).enumerated() {
            guard w[kCGWindowLayer as String] as? Int == 0, let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t,
                  let b = w[kCGWindowBounds as String] as? [String: Double], b["Width"] ?? 0 > 80, b["Height"] ?? 0 > 60 else { continue }
            order[id] = i + (w[kCGWindowIsOnscreen as String] as? Bool == true ? 0 : 100_000)
            ofApp[pid, default: []].insert(id)
        }
        let found = parallel(apps.filter { ofApp[$0.processIdentifier] != nil }) { app in windows(of: app, known: ofApp[app.processIdentifier]!) }
        return found.flatMap { $0 }.sorted { order[$0.id] ?? .max < order[$1.id] ?? .max }.flatMap(\.items)
    }

    /// The one in front, then the others by when they were last used. Those not used since Launcher started: front to back.
    static func sorted(_ items: [Item]) -> [Item] {
        var order: [CGWindowID: Int] = [:]
        for (i, w) in (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).enumerated() { if let n = w[kCGWindowNumber as String] as? CGWindowID { order[n] = i } }
        return sorted(items, order: order, recent: WindowStack.shared.recent)
    }
    /// macOS brings all windows of an app forward together, so `order` alone would not tell which one was used before.
    static func sorted(_ items: [Item], order: [CGWindowID: Int], recent: [CGWindowID]) -> [Item] {
        let front = items.compactMap { $0.window?.id }.filter { order[$0] != nil }.min { order[$0]! < order[$1]! }
        func rank(_ i: Item) -> (Int, Int) {
            guard let id = i.window?.id else { return (2, .max) }
            if id == front { return (0, 0) }
            return recent.lastIndex(of: id).map { (1, -$0) } ?? (2, order[id] ?? .max)
        }
        return items.enumerated().map { ($0.offset, $0.element, rank($0.element)) }.sorted { ($0.2.0, $0.2.1, $0.0) < ($1.2.0, $1.2.1, $1.0) }.map(\.1)
    }

    private static func windows(of app: NSRunningApplication, known: Set<CGWindowID>) -> [(id: CGWindowID, items: [Item])] {
        let pid = app.processIdentifier, root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.4)       // an app that hangs must not hold up the rest
        var seen: Set<CGWindowID> = [], out: [(CGWindowID, [Item])] = []
        func add(_ w: AXUIElement) {
            let id = number(w)
            guard id == 0 || seen.insert(id).inserted else { return }
            let sub: String = get(w, kAXSubroleAttribute) ?? ""
            guard sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole || (sub.isEmpty == false && sub != kAXUnknownSubrole && sub != kAXFloatingWindowSubrole && sub != kAXSystemFloatingWindowSubrole) else { return }
            let name = app.localizedName ?? "", title: String = get(w, kAXTitleAttribute) ?? ""
            let small: Bool = get(w, kAXMinimizedAttribute) ?? false
            let icon = Icon.file(app.bundleURL?.path ?? ""), ref = WindowRef(window: w, root: root, app: app, id: id)
            var items = [Item(.windows, id: "window:\(pid):\(id):\(title)", title: title.isEmpty ? name : title, subtitle: name + (small ? " · minimized" : ""), icon: icon, window: ref) { show(ref) }]
            if tabbed.contains(app.bundleIdentifier ?? ""), let group = (get(w, kAXChildrenAttribute) as [AXUIElement]?)?.first(where: { get($0, kAXRoleAttribute) == kAXTabGroupRole as String }) {
                let tabs = (get(group, kAXTabsAttribute) as [AXUIElement]?) ?? []
                for (i, t) in tabs.enumerated() where (get(t, kAXValueAttribute) as Int?) != 1 {     // the one in front is the window itself
                    let label: String = get(t, kAXTitleAttribute) ?? ""
                    items.append(Item(.windows, id: "window:\(pid):\(id):tab\(i)", title: label.isEmpty ? "Tab \(i + 1)" : label, subtitle: "\(name) · tab \(i + 1)", icon: icon) {
                        AXUIElementPerformAction(t, kAXPressAction as CFString)
                        return show(ref)
                    })
                }
            }
            out.append((id, items))
        }
        for w in (get(root, kAXWindowsAttribute) as [AXUIElement]?) ?? [] { add(w) }
        if !known.isSubset(of: seen) { for w in elsewhere(pid) { add(w) } }
        return out
    }

    /// All windows of an app, also minimized ones and those in other Spaces
    static func refs(of app: NSRunningApplication) -> [WindowRef] {
        let known = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w -> CGWindowID? in
            guard w[kCGWindowLayer as String] as? Int == 0, w[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier, let b = w[kCGWindowBounds as String] as? [String: Double], b["Width"] ?? 0 > 80, b["Height"] ?? 0 > 60 else { return nil }
            return w[kCGWindowNumber as String] as? CGWindowID
        }
        return windows(of: app, known: Set(known)).compactMap { $0.items.first?.window }
    }

    // The two functions below are not documented by Apple, but window switchers have used them for years. If they go away, only windows in other Spaces are missed.
    private typealias Number = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private typealias FromToken = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    private static let anywhere = UnsafeMutableRawPointer(bitPattern: -2)
    private static let numberOf = dlsym(anywhere, "_AXUIElementGetWindow").map { unsafeBitCast($0, to: Number.self) }
    private static let fromToken = dlsym(anywhere, "_AXUIElementCreateWithRemoteToken").map { unsafeBitCast($0, to: FromToken.self) }
    static func number(_ w: AXUIElement) -> CGWindowID {
        var n: CGWindowID = 0
        return numberOf?(w, &n) == .success ? n : 0
    }
    /// The normal list only has the current Space. Windows in others are found by trying the app's first element numbers, for at most 60 ms.
    private static func elsewhere(_ pid: pid_t) -> [AXUIElement] {
        guard let fromToken else { return [] }
        let end = DispatchTime.now() + .milliseconds(60)
        var out: [AXUIElement] = [], token = Data(count: 20)
        withUnsafeBytes(of: pid) { token.replaceSubrange(0..<4, with: $0) }
        withUnsafeBytes(of: Int32(0x636f636f)) { token.replaceSubrange(8..<12, with: $0) }
        for i in UInt64(0)..<1000 {
            if DispatchTime.now() > end { break }
            withUnsafeBytes(of: i) { token.replaceSubrange(12..<20, with: $0) }
            if let e = fromToken(token as CFData)?.takeRetainedValue(), get(e, kAXRoleAttribute) == kAXWindowRole as String { out.append(e) }
        }
        return out
    }

    static func get<T>(_ e: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v as? T : nil
    }

    /// Also true if the app is too busy to answer.
    static func exists(_ w: AXUIElement) -> Bool {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(w, kAXRoleAttribute as CFString, &v) != .invalidUIElement
    }

    // Swift leaves this one out, because its list holds plain numbers instead of objects.
    private typealias List = @convention(c) (UInt32, CGWindowID) -> Unmanaged<CFArray>?
    private static let list = dlsym(anywhere, "CGWindowListCreate").map { unsafeBitCast($0, to: List.self) }
    /// The numbers of what is on the screen, front to back. Far quicker than the list with descriptions. nil if macOS doesn't say
    static func onScreen() -> [CGWindowID]? {
        let what: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let a = list?(what.rawValue, kCGNullWindowID)?.takeRetainedValue() else { return nil }
        return (0..<CFArrayGetCount(a)).map { CGWindowID(truncatingIfNeeded: UInt(bitPattern: CFArrayGetValueAtIndex(a, $0))) }
    }

    /// Brings a window to the front, wherever it is.
    static func show(_ r: WindowRef) -> String? {
        let (w, root, app) = (r.window, r.root, r.app)
        if (get(w, kAXMinimizedAttribute) as Bool?) == true { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse) }
        if app.isHidden { app.unhide() }
        let raised = AXUIElementPerformAction(w, kAXRaiseAction as CFString)
        if raised == .invalidUIElement { return "That window is closed." }
        AXUIElementSetAttributeValue(w, kAXMainAttribute as CFString, kCFBooleanTrue)
        if AXUIElementSetAttributeValue(root, kAXFrontmostAttribute as CFString, kCFBooleanTrue) != .success { app.activate() }
        return nil
    }

    /// The window you were in. Launcher's panel doesn't make Launcher the active app, so this works while it is open.
    static func current() -> WindowRef? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        guard let w: AXUIElement = get(root, kAXFocusedWindowAttribute) ?? get(root, kAXMainWindowAttribute) else { return nil }
        return WindowRef(window: w, root: root, app: app, id: number(w))
    }

    static func press(menu: String, entry: String, in pid: pid_t) -> Bool {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 1)
        func child(_ e: AXUIElement, _ title: String) -> AXUIElement? {
            ((get(e, kAXChildrenAttribute) as [AXUIElement]?) ?? []).first { get($0, kAXTitleAttribute) == title }
        }
        guard let barRef: AXUIElement = get(root, kAXMenuBarAttribute), let top = child(barRef, menu),
              let list = (get(top, kAXChildrenAttribute) as [AXUIElement]?)?.first, let item = child(list, entry) else { return false }
        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }
}
