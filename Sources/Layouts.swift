import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Puts a window in a part of its screen. Used by the commands, a window's actions and the shortcuts.
enum Layout: String, CaseIterable {
    case left = "Left Half", right = "Right Half", top = "Top Half", bottom = "Bottom Half"
    case topLeft = "Top Left", topRight = "Top Right", bottomLeft = "Bottom Left", bottomRight = "Bottom Right"
    case firstThird = "First Third", middleThird = "Middle Third", lastThird = "Last Third", firstTwo = "First Two Thirds", lastTwo = "Last Two Thirds"
    case maximize = "Maximize", almost = "Almost Maximize", center = "Center", restore = "Restore Window", next = "Next Display", full = "Full Screen", grid = "All Windows in a Grid"

    var symbol: String {
        switch self {
        case .left: "rectangle.lefthalf.filled"; case .right: "rectangle.righthalf.filled"; case .top: "rectangle.tophalf.filled"; case .bottom: "rectangle.bottomhalf.filled"
        case .topLeft: "rectangle.inset.topleft.filled"; case .topRight: "rectangle.inset.topright.filled"
        case .bottomLeft: "rectangle.inset.bottomleft.filled"; case .bottomRight: "rectangle.inset.bottomright.filled"
        case .firstThird, .firstTwo: "rectangle.leadingthird.inset.filled"; case .middleThird: "rectangle.center.inset.filled"; case .lastThird, .lastTwo: "rectangle.trailingthird.inset.filled"
        case .maximize: "rectangle.fill"; case .almost: "rectangle.inset.filled"; case .center: "rectangle.center.inset.filled"; case .restore: "arrow.uturn.backward"
        case .next: "rectangle.on.rectangle"; case .full: "arrow.up.left.and.arrow.down.right"; case .grid: "square.grid.2x2"
        }
    }
    /// The same keys as Rectangle, where it has them.
    var usual: Hotkey? {
        let m = controlKey | optionKey
        switch self {
        case .left: return Hotkey(kVK_LeftArrow, m); case .right: return Hotkey(kVK_RightArrow, m); case .top: return Hotkey(kVK_UpArrow, m); case .bottom: return Hotkey(kVK_DownArrow, m)
        case .topLeft: return Hotkey(kVK_ANSI_U, m); case .topRight: return Hotkey(kVK_ANSI_I, m); case .bottomLeft: return Hotkey(kVK_ANSI_J, m); case .bottomRight: return Hotkey(kVK_ANSI_K, m)
        case .firstThird: return Hotkey(kVK_ANSI_D, m); case .middleThird: return Hotkey(kVK_ANSI_F, m); case .lastThird: return Hotkey(kVK_ANSI_G, m)
        case .firstTwo: return Hotkey(kVK_ANSI_E, m); case .lastTwo: return Hotkey(kVK_ANSI_T, m)
        case .maximize: return Hotkey(kVK_Return, m); case .center: return Hotkey(kVK_ANSI_C, m); case .restore: return Hotkey(kVK_Delete, m)
        case .next: return Hotkey(kVK_RightArrow, m | cmdKey); case .almost, .full, .grid: return nil
        }
    }

    /// The part of the screen, from 0 to 1, y downwards. Several when pressing the keys again goes to the next one.
    private var parts: [CGRect] {
        func r(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect { CGRect(x: x, y: y, width: w, height: h) }
        let t = 1.0 / 3, sizes = [0.5, 2 * t, t]
        switch self {
        case .left: return sizes.map { r(0, 0, $0, 1) }; case .right: return sizes.map { r(1 - $0, 0, $0, 1) }
        case .top: return sizes.map { r(0, 0, 1, $0) }; case .bottom: return sizes.map { r(0, 1 - $0, 1, $0) }
        case .topLeft: return [r(0, 0, 0.5, 0.5)]; case .topRight: return [r(0.5, 0, 0.5, 0.5)]; case .bottomLeft: return [r(0, 0.5, 0.5, 0.5)]; case .bottomRight: return [r(0.5, 0.5, 0.5, 0.5)]
        case .firstThird: return [r(0, 0, t, 1)]; case .middleThird: return [r(t, 0, t, 1)]; case .lastThird: return [r(2 * t, 0, t, 1)]
        case .firstTwo: return [r(0, 0, 2 * t, 1)]; case .lastTwo: return [r(t, 0, 2 * t, 1)]
        case .maximize: return [r(0, 0, 1, 1)]; case .almost: return [r(0.05, 0.05, 0.9, 0.9)]
        default: return []
        }
    }

    /// Where the window goes, if the layout is a part of the screen.
    func frame(now: CGRect, screen: CGRect, gap: CGFloat, outer: CGFloat? = nil) -> CGRect? {
        let all = parts.map { Self.cut($0, screen, gap, outer ?? gap) }
        guard !all.isEmpty else { return nil }
        // Terminals only take whole lines and columns, so the size may be a little off.
        let at = all.firstIndex { abs($0.minX - now.minX) < 25 && abs($0.minY - now.minY) < 25 && abs($0.width - now.width) < 25 && abs($0.height - now.height) < 25 }
        return all[((at ?? -1) + 1) % all.count]
    }
    static func cut(_ p: CGRect, _ s: CGRect, _ gap: CGFloat, _ outer: CGFloat) -> CGRect {
        // Half a gap on each side of a window, and at the edge of the screen what is missing there.
        let area = s.insetBy(dx: outer - gap / 2, dy: outer - gap / 2)
        return CGRect(x: area.minX + p.minX * area.width, y: area.minY + p.minY * area.height, width: p.width * area.width, height: p.height * area.height)
            .insetBy(dx: gap / 2, dy: gap / 2).integral
    }
    static func cells(_ n: Int) -> [CGRect] {
        guard n > 0 else { return [] }
        let columns = Int(Double(n).squareRoot().rounded(.up)), rows = (n + columns - 1) / columns
        return (0..<n).map { i in
            let row = i / columns, inRow = row == rows - 1 ? n - row * columns : columns
            return CGRect(x: Double(i % columns) / Double(inRow), y: Double(row) / Double(rows), width: 1 / Double(inRow), height: 1 / Double(rows))
        }
    }
}

enum WindowManager {
    private static let queue = DispatchQueue(label: "layouts", qos: .userInteractive)
    private static var before: [CGWindowID: CGRect] = [:]      // where a window was before the first layout

    static func apply(_ l: Layout, to window: WindowRef? = nil) -> String? {
        guard Windows.allowed else { return "To move windows, allow Accessibility in Launcher’s settings (⌘,)." }
        let screens = Self.screens(), (gap, outer) = Prefs.gaps()
        return queue.sync {
            if l == .grid { return arrange(screens, gap, outer) }
            guard let w = window ?? Windows.current(), let now = frame(w) else { return "There is no window to move." }
            let here = screen(now, screens), id = Windows.number(w.window), s = screens[here]
            switch l {
            case .restore:
                guard let old = before.removeValue(forKey: id) else { return "That window hasn’t been moved by Launcher." }
                set(w, old)
            case .full:
                let on: Bool = Windows.get(w.window, "AXFullScreen") ?? false
                return AXUIElementSetAttributeValue(w.window, "AXFullScreen" as CFString, (!on) as CFBoolean) == .success ? nil : "That window has no full screen."
            case .center:
                keep(id, now); set(w, CGRect(x: s.midX - now.width / 2, y: s.midY - now.height / 2, width: now.width, height: now.height).integral)
            case .next:
                guard screens.count > 1 else { return "There is only one display." }
                let t = screens[(here + 1) % screens.count]
                keep(id, now)
                set(w, CGRect(x: t.minX + (now.minX - s.minX) / s.width * t.width, y: t.minY + (now.minY - s.minY) / s.height * t.height,
                              width: now.width / s.width * t.width, height: now.height / s.height * t.height).integral)
            default:
                if let to = l.frame(now: now, screen: s, gap: gap, outer: outer) { keep(id, now); set(w, to) }
            }
            return nil
        }
    }

    /// The window you were in on the left, the chosen one on the right.
    static func beside(_ other: WindowRef) -> String? {
        guard Windows.allowed else { return nil }
        let screens = Self.screens(), (gap, outer) = Prefs.gaps()
        return queue.sync {
            guard let w = Windows.current(), let now = frame(w), let then = frame(other), !CFEqual(w.window, other.window) else { return "Choose a window other than the one you are in." }
            let s = screens[screen(now, screens)]
            keep(Windows.number(w.window), now); keep(Windows.number(other.window), then)
            let error = Windows.show(other)
            set(w, Layout.cut(CGRect(x: 0, y: 0, width: 0.5, height: 1), s, gap, outer))
            set(other, Layout.cut(CGRect(x: 0.5, y: 0, width: 0.5, height: 1), s, gap, outer))
            return error
        }
    }

    /// All windows that can be seen on the screen of the current one, in a grid.
    private static func arrange(_ screens: [CGRect], _ gap: CGFloat, _ outer: CGFloat) -> String? {
        let here = Windows.current().flatMap(frame).map { screen($0, screens) } ?? 0
        let visible = Set((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        let list = Windows.read().compactMap(\.window).reduce(into: [WindowRef]()) { l, w in if !l.contains(where: { CFEqual($0.window, w.window) }) { l.append(w) } }
            .filter { visible.contains(Windows.number($0.window)) && (Windows.get($0.window, kAXMinimizedAttribute) as Bool?) != true }
            .compactMap { w in frame(w).map { (w, $0) } }.filter { screen($0.1, screens) == here }
        guard !list.isEmpty else { return "There are no windows to arrange." }
        for ((w, now), p) in zip(list, Layout.cells(list.count)) { keep(Windows.number(w.window), now); set(w, Layout.cut(p, screens[here], gap, outer)) }
        return nil
    }

    private static func keep(_ id: CGWindowID, _ f: CGRect) { if id != 0 && before[id] == nil { before[id] = f } }

    /// The usable part of each display, in Accessibility's coordinates: from the top left of the first one, y downwards.
    private static func screens() -> [CGRect] {
        func read() -> [CGRect] {
            let height = NSScreen.screens.first?.frame.maxY ?? 0
            return NSScreen.screens.map { let v = $0.free; return CGRect(x: v.minX, y: height - v.maxY, width: v.width, height: v.height) }
        }
        let s = Thread.isMainThread ? read() : DispatchQueue.main.sync(execute: read)
        return s.isEmpty ? [CGRect(x: 0, y: 0, width: 1440, height: 900)] : s
    }
    private static func screen(_ f: CGRect, _ all: [CGRect]) -> Int {
        func shared(_ s: CGRect) -> CGFloat { let i = s.intersection(f); return i.isNull ? 0 : i.width * i.height }
        return all.indices.max { shared(all[$0]) < shared(all[$1]) } ?? 0
    }
    static func frame(_ w: WindowRef) -> CGRect? {
        guard let p: AXValue = Windows.get(w.window, kAXPositionAttribute), let s: AXValue = Windows.get(w.window, kAXSizeAttribute) else { return nil }
        var at = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p, .cgPoint, &at), AXValueGetValue(s, .cgSize, &size) else { return nil }
        return CGRect(origin: at, size: size)
    }
    static func move(_ w: WindowRef, _ p: CGPoint) {
        var p = p
        if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(w.window, kAXPositionAttribute as CFString, v) }
    }
    static func set(_ w: WindowRef, _ f: CGRect) {
        // With this on, as some tools leave it, apps animate the move and end up in the wrong place.
        let slow = "AXEnhancedUserInterface" as CFString, was: Bool = Windows.get(w.root, slow as String) ?? false
        if was { AXUIElementSetAttributeValue(w.root, slow, kCFBooleanFalse) }
        var at = f.origin, size = f.size
        func resize() { if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(w.window, kAXSizeAttribute as CFString, v) } }
        // Size twice: macOS limits it to the display the window is on, which the move can change.
        resize()
        if let v = AXValueCreate(.cgPoint, &at) { AXUIElementSetAttributeValue(w.window, kAXPositionAttribute as CFString, v) }
        resize()
        if was { AXUIElementSetAttributeValue(w.root, slow, kCFBooleanTrue) }
    }
}

extension NSScreen {
    /// Where windows may go. macOS can go on keeping room for a Dock that hides itself, so then only the menu bar counts.
    var free: CGRect { Self.free(frame, visibleFrame, dockHides: Self.dockHides) }
    static func free(_ all: CGRect, _ visible: CGRect, dockHides: Bool) -> CGRect {
        dockHides ? CGRect(x: all.minX, y: all.minY, width: all.width, height: visible.maxY - all.minY) : visible
    }
    private static var dockHides: Bool {
        let dock = "com.apple.dock" as CFString
        CFPreferencesAppSynchronize(dock)
        return CFPreferencesGetAppBooleanValue("autohide" as CFString, dock, nil)
    }
}
