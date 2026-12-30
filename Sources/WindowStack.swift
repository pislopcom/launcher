import SwiftUI

/// The windows in rows, as the user arranged them. Knows nothing about macOS, so it can be tested.
/// Minimized windows and those of hidden apps are `away`: shown, but passed over. Windows of other Spaces keep their place, and what is `shown` leaves them out.
struct WindowRows: Codable, Equatable {
    struct Entry: Codable, Equatable { let id: UInt32, pid: pid_t, name: String; var tint: UInt32?
        /// For a fixed place whose window isn't here: what to open, and its icon
        var pin: String?, path: String?
        /// Minimized, or of a hidden app
        var away: Bool?
        var isHere: Bool { pin == nil && away != true }
    }
    var rows: [[Entry]] = []
    /// How many fixed places the first row starts with. They aren't in `rows`, but the first row stays for them.
    var lead = 0
    enum CodingKeys: CodingKey { case rows }

    func shown(_ open: Set<UInt32>, after fixed: [Entry] = []) -> [[Entry]] {
        var out = rows.map { $0.filter { open.contains($0.id) } }
        if !fixed.isEmpty { if out.isEmpty { out = [[]] }; out[0] = fixed + out[0] }
        return out.filter { !$0.isEmpty }
    }
    private mutating func tidy() {
        rows = rows.enumerated().filter { !$0.element.isEmpty || ($0.offset == 0 && lead > 0) }.map(\.element)
        if rows.isEmpty && lead > 0 { rows = [[]] }
    }
    /// For each fixed place the window that was opened first of those that fit. No window is in two places.
    static func fixed(_ pins: [Pin], _ open: [(entry: Entry, bundle: String, profile: String?)]) -> [Entry] {
        var left = open.sorted { $0.entry.id < $1.entry.id }
        return pins.enumerated().map { n, p in
            if let i = left.firstIndex(where: { $0.bundle == p.bundle && (p.profile == nil || $0.profile == p.profile) }) { return left.remove(at: i).entry }
            return Entry(id: .max - UInt32(n), pid: 0, name: p.name, tint: p.tint, pin: p.id, path: p.path)
        }
    }

    /// New windows go to the end of the row in use, in the order they were opened.
    mutating func update(_ open: [Entry], near: UInt32?, exists: (Entry) -> Bool) {
        let now = Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0) })
        let row = near.flatMap { n in rows.firstIndex { $0.contains { $0.id == n } } } ?? (near != nil && lead > 0 ? 0 : rows.count - 1)
        rows = rows.map { $0.compactMap { e in now[e.id] ?? (exists(e) ? e : nil) } }
        let known = Set(rows.joined().map(\.id)), new = open.filter { !known.contains($0.id) }.sorted { $0.id < $1.id }
        if !new.isEmpty { if rows.isEmpty { rows = [new] } else { rows[row] += new } }
        tidy()
    }
    /// Goes around at the ends. Up and down keep the column as far as the row has it; with a single row they are back and on.
    static func next(_ d: Direction, from: UInt32?, in rows: [[Entry]]) -> UInt32? {
        // Fixed places without a window are passed over, and so are windows that are away.
        let all = rows.joined().filter(\.isHere).map(\.id), by = d.forward ? 1 : -1
        guard let y = rows.firstIndex(where: { $0.contains { $0.id == from } }), let x = rows[y].firstIndex(where: { $0.id == from }) else { return d.forward ? all.first : all.last }
        let filled = rows.indices.filter { rows[$0].contains(where: \.isHere) }
        if d.sideways || filled.count == 1 {
            let n = rows[y].count
            return (1...n).lazy.map { rows[y][((x + by * $0) % n + n) % n] }.first(where: \.isHere)?.id
        }
        guard let i = filled.firstIndex(of: y) else { return all.first }
        let to = rows[filled[(i + by + filled.count) % filled.count]]
        return to.indices.filter { to[$0].isHere }.min { abs($0 - x) < abs($1 - x) }.map { to[$0].id }
    }
    /// Changes places within the row, or goes to the row above or below, which can be a new one. False if there is nowhere to go.
    mutating func move(_ id: UInt32, _ d: Direction, open: Set<UInt32>) -> Bool {
        guard let y = rows.firstIndex(where: { $0.contains { $0.id == id } }), let x = rows[y].firstIndex(where: { $0.id == id }), open.contains(id) else { return false }
        func near(_ all: [Int]) -> Int? { d.forward ? all.first : all.last }
        if d.sideways {
            guard let to = near(rows[y].indices.filter { (d.forward ? $0 > x : $0 < x) && open.contains(rows[y][$0].id) }) else { return false }
            rows[y].swapAt(x, to); return true
        }
        let column = rows[y][..<x].filter { open.contains($0.id) }.count + (y == 0 ? lead : 0)
        if let to = near(rows.indices.filter { r in (d.forward ? r > y : r < y) && ((r == 0 && lead > 0) || rows[r].contains { open.contains($0.id) }) }) {
            let e = rows[y].remove(at: x), seen = rows[to].indices.filter { open.contains(rows[to][$0].id) }
            let at = max(0, column - (to == 0 ? lead : 0))
            rows[to].insert(e, at: at < seen.count ? seen[at] : rows[to].count)
        } else {
            guard y == 0 && lead > 0 ? d.forward : rows[y].contains(where: { $0.id != id && open.contains($0.id) }) else { return false }     // alone in the outer row
            let e = rows[y].remove(at: x)
            rows.insert([e], at: d.forward ? y + 1 : y)
        }
        tidy()
        return true
    }
}

/// A fixed place at the start of the first row: an app, or a profile of Brave.
struct Pin: Equatable {
    let id: String, bundle: String, profile: String?, name: String, path: String?, tint: UInt32?
    /// `app:` and a bundle identifier, or `brave:` and the folder of a profile
    init?(_ id: String, profiles: [Brave.Profile] = Brave.profiles()) {
        self.id = id
        let value = String(id.drop { $0 != ":" }.dropFirst())
        guard !value.isEmpty else { return nil }
        if id.hasPrefix("brave:") {
            let p = profiles.first { $0.folder == value }
            bundle = Brave.bundle; profile = value; tint = p?.tint
            path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)?.path
            name = "Brave – \(p?.name ?? value)"
        } else if id.hasPrefix("app:") {
            bundle = value; profile = nil; tint = nil
            path = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)?.path
            name = path.map { (($0 as NSString).lastPathComponent as NSString).deletingPathExtension } ?? value
        } else { return nil }
    }
}

/// Goes through the open windows of the current Space, one key press at a time. Only brings windows to the front: it never moves or resizes one.
final class WindowStack {
    static let shared = WindowStack()
    typealias Entry = WindowRows.Entry
    struct State: Equatable {
        var rows: [[Entry]] = [], current: UInt32?
        /// Displays whose front window covers them whole, also the menu bar: a film or a game that has a full screen of its own, such as VLC's
        var covered: [CGRect] = []
        var windows: [Entry] { Array(rows.joined()) }
    }
    /// `windows` are front to back. A large window leaves the menu bar free, so it doesn't count.
    static func covered(_ displays: [CGRect], by windows: [CGRect]) -> [CGRect] {
        displays.filter { d in windows.first { !$0.intersection(d).isEmpty }.map { $0.insetBy(dx: -1, dy: -1).contains(d) } ?? false }
    }
    private static func displays() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &n) == .success else { return [] }
        return ids.prefix(Int(n)).map(CGDisplayBounds)
    }

    // All of this belongs to the queue.
    private let queue = DispatchQueue(label: "stack", qos: .userInteractive)
    private var refs: [UInt32: WindowRef] = [:], misses: [UInt32: Int] = [:], last: (id: UInt32, at: Date)?, sent = State()
    private lazy var rows = UserDefaults.standard.data(forKey: "rows").flatMap { try? JSONDecoder().decode(WindowRows.self, from: $0) } ?? WindowRows()
    private var pins: [Pin] = [], opening: [String: Date] = [:], profiles: [UInt32: Brave.Profile] = [:], several = true, asked: [UInt32: Int] = [:], front: [UInt32] = [], watched: pid_t?, observer: AXObserver?
    /// What is in the fixed places, and the numbers of those windows
    private var fixed: [Entry] = [], taken: Set<UInt32> = []
    /// What was on the screen at the last reading, and how often `look` ran since
    private var seen: [UInt32]?, looks = 0
    /// Windows that are minimized or of a hidden app, and what was on the screen and hidden when they were read
    private var away: Set<UInt32> = [], awayFor: (seen: Set<UInt32>, hidden: Set<pid_t>)?
    private let lock = NSLock()
    private var used: [UInt32] = []
    /// Windows in the order they were used, the last one at the end. From any thread
    var recent: [UInt32] { lock.lock(); defer { lock.unlock() }; return used }
    /// On the main thread
    var changed: (State) -> Void = { _ in }, stepped: (String) -> Void = { _ in }

    func refresh() { queue.async { self.publish(self.read()) } }
    /// Each second while the icons are shown: reads the windows only if something may be different.
    func look() {
        queue.async { [self] in
            looks += 1
            if Self.isDue(now: Windows.onScreen(), seen: seen, unsure: unsure, looks: looks) { publish(read()) }
        }
    }
    /// The tenth time in any case, for what the numbers don't tell, such as a minimized window that was closed.
    static func isDue(now: [UInt32]?, seen: [UInt32]?, unsure: Bool, looks: Int) -> Bool { now == nil || now != seen || unsure || looks >= 10 }
    /// A new window hasn't said yet what it is, or which profile it has.
    private var unsure: Bool {
        misses.values.contains { $0 < 5 } || refs.values.contains { $0.app.bundleIdentifier == Brave.bundle && profiles[$0.id] == nil && asked[$0.id, default: 0] < 10 }
    }

    /// Follows which window is in use, also while no icons are shown: ⌘Tab and ⌥S go by it.
    func start() {
        for n in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.follow() }
        }
        follow()
    }
    private func follow() { queue.async { self.watch(); self.publish(self.read()) } }
    /// Only the app in front can change its window in use.
    private func watch(again: Bool = true) {
        guard Windows.allowed, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid(), pid != watched else { return }
        observer = nil; watched = nil
        var o: AXObserver?
        let heard: AXObserverCallback = { _, _, _, info in Unmanaged<WindowStack>.fromOpaque(info!).takeUnretainedValue().refresh() }
        guard AXObserverCreate(pid, heard, &o) == .success, let o else { return }
        let root = AXUIElementCreateApplication(pid), me = Unmanaged.passUnretained(self).toOpaque()
        AXUIElementSetMessagingTimeout(root, 0.3)
        guard AXObserverAddNotification(o, root, kAXFocusedWindowChangedNotification as CFString, me) == .success else {
            // Still starting
            if again { queue.asyncAfter(deadline: .now() + 1.5) { self.watch(again: false); self.publish(self.read()) } }
            return
        }
        for n in [kAXWindowCreatedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification] { AXObserverAddNotification(o, root, n as CFString, me) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observer = o; watched = pid
    }
    /// The color of a Brave window's profile, which never changes. Asked a few times, as a new window has no title yet.
    private func tint(_ r: WindowRef) -> UInt32? { profile(r).flatMap { several ? $0.tint : nil } }
    private func profile(_ r: WindowRef) -> Brave.Profile? {
        guard r.app.bundleIdentifier == Brave.bundle else { return nil }
        if let p = profiles[r.id] { return p }
        guard asked[r.id, default: 0] < 10, let title: String = Windows.get(r.window, kAXTitleAttribute) else { return nil }
        asked[r.id, default: 0] += 1
        let all = Brave.profiles()
        several = all.count > 1
        let p = several ? Brave.profile(ofWindow: title, all) : all.first       // a single one isn't in the title
        profiles[r.id] = p
        return p
    }
    func set(pins ids: [String]) { queue.async { let all = Brave.profiles(); self.pins = ids.compactMap { Pin($0, profiles: all) }; self.publish(self.read()) } }
    /// Its window may be minimized or in another Space. If there is none, opens one.
    private func open(_ pin: Pin) {
        // Pressed again while the app starts
        if let t = opening[pin.id], Date().timeIntervalSince(t) < 3 { return }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: pin.bundle) {
            if let w = Windows.refs(of: app).first(where: { pin.profile == nil || profile($0)?.folder == pin.profile }) { open(w); return }
        }
        opening[pin.id] = Date()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = pin.profile.map(Brave.newWindow) ?? { let r = Shell.run("/usr/bin/open", ["-b", pin.bundle]); return r.ok ? nil : r.err }()
            if r != nil { DispatchQueue.main.async { NSSound.beep() } }
            for t in [1.0, 2, 4] { self.queue.asyncAfter(deadline: .now() + t) { self.publish(self.read()) } }
        }
    }
    private func touch(_ id: UInt32) {
        lock.lock(); defer { lock.unlock() }
        if used.last == id { return }
        used.removeAll { $0 == id }; used.append(id)
        if used.count > 300 { used.removeFirst(100) }
    }

    struct Choice { let ref: WindowRef, number: Int?; var tint: UInt32? }
    /// The one in use, then the others by when they were used, then front to back. `aside` are minimized ones and those of hidden apps: at the end.
    static func order(current: UInt32?, recent: [UInt32], front: [UInt32], others: [UInt32], aside: Set<UInt32>) -> [UInt32] {
        let there = Set(front + others)
        var seen = Set<UInt32>()
        return ([current].compactMap { $0 } + recent.reversed().filter { !aside.contains($0) } + (front + others).filter { !aside.contains($0) } + others).filter { there.contains($0) && seen.insert($0).inserted }
    }
    /// For ⌘Tab: the windows of this Space, and `others` that are still open. Answers on the main thread; true if the first one is in use.
    func choices(_ others: [WindowRef], _ done: @escaping ([Choice], Bool) -> Void) {
        queue.async { [self] in
            let now = read(), numbers = now.windows.map(\.id)
            publish(now)
            var refs = refs.filter { numbers.contains($0.key) }, aside = away
            let more = others.filter { $0.id != 0 && refs[$0.id] == nil && !$0.app.isTerminated }
            if !more.isEmpty {
                let open = Set((CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
                for w in more where open.contains(w.id) {
                    refs[w.id] = w
                    if w.app.isHidden || (Windows.get(w.window, kAXMinimizedAttribute) as Bool?) == true { aside.insert(w.id) }
                }
            }
            let ids = Self.order(current: now.current, recent: recent, front: front.filter(numbers.contains), others: numbers.filter(away.contains) + more.map(\.id).filter { refs[$0] != nil }, aside: aside)
            let all = ids.map { id in Choice(ref: refs[id]!, number: numbers.firstIndex(of: id).map { $0 + 1 }, tint: tint(refs[id]!)) }
            DispatchQueue.main.async { done(all, now.current != nil && ids.first == now.current) }
        }
    }
    func open(_ ref: WindowRef) {
        queue.async { [self] in
            last = (ref.id, Date()); touch(ref.id)
            let error = Windows.show(ref)
            if error != nil { last = nil; DispatchQueue.main.async { NSSound.beep() } }
            publish(read())
        }
    }
    func step(_ d: Direction) { go { WindowRows.next(d, from: $0.current, in: $0.rows) } }
    /// Changes only where the window in use is among the icons.
    func move(_ d: Direction) {
        queue.async { [self] in
            let now = read(), open = Set(now.windows.map(\.id))
            guard let id = now.current, rows.move(id, d, open: open.subtracting(taken)) else { DispatchQueue.main.async { NSSound.beep() }; return }
            save()
            let next = State(rows: rows.shown(open.subtracting(taken), after: fixed), current: id, covered: now.covered)
            publish(next)
            let y = next.rows.firstIndex { $0.contains { $0.id == id } } ?? 0, x = next.rows[y].firstIndex { $0.id == id } ?? 0
            DispatchQueue.main.async { self.stepped("Row \(y + 1), window \(x + 1)") }
        }
    }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(rows), forKey: "rows") }
    /// The nth from the top left, starting with 1
    func jump(_ n: Int) { go { let all = $0.windows; return all.indices.contains(n - 1) ? all[n - 1].id : nil } }
    func show(_ id: UInt32) { go { $0.windows.contains { $0.id == id } ? id : nil } }

    private func go(_ choose: @escaping (State) -> UInt32?) {
        queue.async { [self] in
            let now = read()
            if let id = choose(now), let p = now.windows.first(where: { $0.id == id })?.pin, let pin = pins.first(where: { $0.id == p }) { open(pin); return }
            guard let id = choose(now), let ref = refs[id], let i = now.windows.firstIndex(where: { $0.id == id }) else { DispatchQueue.main.async { NSSound.beep() }; return }
            // An app takes a moment to come forward. Until then the next key press goes on from here.
            last = (id, Date()); touch(id)
            publish(State(rows: now.rows, current: id, covered: now.covered))
            if Windows.show(ref) != nil { refs[id] = nil; last = nil; publish(read()); return }
            let title: String = Windows.get(ref.window, kAXTitleAttribute) ?? "", text = "\(i + 1) of \(now.windows.count)   \((title.isEmpty ? now.windows[i].name : title).prefix(60))"
            DispatchQueue.main.async { self.stepped(text) }
        }
    }
    private func publish(_ s: State) {
        guard s != sent else { return }
        sent = s
        DispatchQueue.main.async { self.changed(s) }
    }

    /// Finds the windows that are minimized or of a hidden app. Asks each app that has a window out of sight, so only when something changed.
    private func readAway(_ owners: [UInt32: pid_t], late: Bool) {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() && !$0.isTerminated }
        let now = (seen: Set(seen ?? []), hidden: Set(apps.filter(\.isHidden).map(\.processIdentifier)))
        if !late, seen != nil, let was = awayFor, was == now { return }
        awayFor = now
        var out: [pid_t: Set<UInt32>] = [:]
        for w in CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard w[kCGWindowLayer as String] as? Int == 0, let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t, owners[id] == nil,
                  let b = w[kCGWindowBounds as String] as? [String: Double], b["Width"] ?? 0 > 80, b["Height"] ?? 0 > 60 else { continue }
            out[pid, default: []].insert(id)
        }
        var found: Set<UInt32> = []
        for app in apps {
            let pid = app.processIdentifier
            guard let ids = out[pid] else { continue }
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.3)
            // Too busy to answer: as before
            guard let all: [AXUIElement] = Windows.get(root, kAXWindowsAttribute) else { found.formUnion(away.filter { ids.contains($0) && refs[$0]?.app.processIdentifier == pid }); continue }
            for w in all {
                let id = Windows.number(w), sub: String = Windows.get(w, kAXSubroleAttribute) ?? ""
                // The others are in another Space.
                guard ids.contains(id), sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole, app.isHidden || (Windows.get(w, kAXMinimizedAttribute) as Bool?) == true else { continue }
                found.insert(id); refs[id] = WindowRef(window: w, root: root, app: app, id: id)
            }
        }
        away = found
    }

    /// Asks macOS for the list, which is quick, and an app only about windows that are new.
    private func read() -> State {
        guard Windows.allowed else { return State() }
        let late = looks >= 10
        seen = Windows.onScreen(); looks = 0        // before the rest, so that a change in the meantime is noticed
        let me = getpid()
        var owners: [UInt32: pid_t] = [:]
        front = []
        var frames: [CGRect] = []
        for w in CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] {
            guard w[kCGWindowLayer as String] as? Int == 0, let id = w[kCGWindowNumber as String] as? CGWindowID, let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  w[kCGWindowAlpha as String] as? Double ?? 1 > 0, let b = w[kCGWindowBounds as String] as? [String: Double], b["Width"] ?? 0 > 80, b["Height"] ?? 0 > 60 else { continue }
            owners[id] = pid; front.append(id)
            frames.append(CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0))
        }
        let covered = Self.covered(Self.displays(), by: frames)
        readAway(owners, late: late)
        away = away.filter { owners[$0] == nil && refs[$0]?.app.isTerminated == false }
        refs = refs.filter { away.contains($0.key) || owners[$0.key] == $0.value.app.processIdentifier }
        misses = misses.filter { owners[$0.key] != nil }
        // Some windows say what they are only after a moment, and others are none that a user would know. So ask a few times.
        for pid in Set(owners.filter { refs[$0.key] == nil && misses[$0.key] ?? 0 < 5 }.values) {
            guard let app = NSRunningApplication(processIdentifier: pid) else { continue }
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.3)
            for w in (Windows.get(root, kAXWindowsAttribute) as [AXUIElement]?) ?? [] {
                let id = Windows.number(w), sub: String = Windows.get(w, kAXSubroleAttribute) ?? ""
                if owners[id] == pid, sub == kAXStandardWindowSubrole || sub == kAXDialogSubrole { refs[id] = WindowRef(window: w, root: root, app: app, id: id) }
            }
            for (id, p) in owners where p == pid && refs[id] == nil { misses[id, default: 0] += 1 }
        }
        let open = refs.keys.sorted().map { Entry(id: $0, pid: refs[$0]!.app.processIdentifier, name: refs[$0]!.app.localizedName ?? "", tint: tint(refs[$0]!), away: away.contains($0) ? true : nil) }
        fixed = WindowRows.fixed(pins, open.map { ($0, refs[$0.id]!.app.bundleIdentifier ?? "", profile(refs[$0.id]!)?.folder) })
        taken = Set(fixed.map(\.id))
        rows.lead = fixed.count
        let was = rows, kept = Set(rows.rows.joined().map(\.id))
        var numbers: Set<UInt32> = []       // of windows anywhere, only read when one is out of sight
        if !kept.isSubset(of: refs.keys) { numbers = Set((CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in (w[kCGWindowNumber as String] as? CGWindowID).flatMap { kept.contains($0) ? $0 : nil } }) }
        // A new window often has the focus already, so its row is that of the one before.
        rows.update(open.filter { !taken.contains($0.id) }, near: sent.current) { e in !taken.contains(e.id) && numbers.contains(e.id) && NSRunningApplication(processIdentifier: e.pid)?.localizedName == e.name }
        if rows != was { save() }
        let all = rows.shown(Set(open.map(\.id)).subtracting(taken), after: fixed)
        if let l = last, Date().timeIntervalSince(l.at) < 0.6, refs[l.id] != nil { return State(rows: all, current: l.id, covered: covered) }
        let current = focused().flatMap { away.contains($0) ? nil : $0 }
        if let current, refs[current] != nil { touch(current) }
        return State(rows: all, current: current, covered: covered)
    }
    private func focused() -> UInt32? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier, pid != getpid() else { return nil }
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.3)
        guard let w: AXUIElement = Windows.get(root, kAXFocusedWindowAttribute) ?? Windows.get(root, kAXMainWindowAttribute) else { return nil }
        return Windows.number(w)
    }
}

/// Where the icons were dragged to: the corner nearest to that of the display, so that they grow away from the edge.
struct StripPlace: Codable, Equatable {
    var right: Bool, top: Bool, x: CGFloat, y: CGFloat
    init(_ f: CGRect, in screen: CGRect) {
        right = f.midX > screen.midX; top = f.midY > screen.midY
        x = right ? f.maxX : f.minX; y = top ? f.maxY : f.minY
    }
    /// Always entirely on the display. In the menu bar, `bar` high, it lines up with it and stays beside the notch.
    func frame(_ size: CGSize, in screen: CGRect, bar: CGFloat = 0, notch: ClosedRange<CGFloat>? = nil) -> CGRect {
        let ox = right ? x - size.width : x, oy = top ? y - size.height : y
        var f = CGRect(x: max(screen.minX, min(ox, screen.maxX - size.width)), y: max(screen.minY, min(oy, screen.maxY - size.height)), width: size.width, height: size.height)
        guard bar > 0, f.maxY > screen.maxY - bar + 4 else { return f }
        f.origin.y = screen.maxY - size.height - max(0, ((bar - size.height) / 2).rounded())
        if let notch, f.minX < notch.upperBound, f.maxX > notch.lowerBound {
            let before = notch.lowerBound - size.width, after = notch.upperBound
            let fits = [before, after].filter { $0 >= screen.minX && $0 + size.width <= screen.maxX }
            if let to = fits.min(by: { abs($0 - f.minX) < abs($1 - f.minX) }) { f.origin.x = to }
        }
        return f
    }
    func frame(_ size: CGSize, on s: NSScreen) -> CGRect {
        let l = s.auxiliaryTopLeftArea, r = s.auxiliaryTopRightArea
        var f = s.visibleFrame         // the Dock keeps its room, the menu bar doesn't
        let bar = s.frame.maxY - f.maxY
        f.size.height += bar
        return frame(size, in: f, bar: bar, notch: l.flatMap { l in r.flatMap { $0.minX > l.maxX ? l.maxX...$0.minX : nil } })
    }
}

/// Follows the mouse while it is dragged. Works without making Launcher the active app.
private struct Grip: NSViewRepresentable {
    final class Handle: NSView {
        private var from: NSPoint?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with e: NSEvent) {
            if e.clickCount == 2 { from = nil; Strip.moved(nil, true); return }
            guard let w = window else { return }
            let m = NSEvent.mouseLocation
            from = NSPoint(x: m.x - w.frame.minX, y: m.y - w.frame.minY)
        }
        override func mouseDragged(with e: NSEvent) { drag(false) }
        override func mouseUp(with e: NSEvent) { drag(true); from = nil }
        private func drag(_ done: Bool) {
            guard let from, let w = window else { return }
            let m = NSEvent.mouseLocation, to = NSPoint(x: m.x - from.x, y: m.y - from.y)
            if done || to != w.frame.origin { Strip.moved(CGRect(origin: to, size: w.frame.size), done) }
        }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ v: Handle, context: Context) {}
}

/// The icons of the open windows with their keys, below the menu bar at the right. Above all windows, and never takes the focus. Can be dragged elsewhere.
final class Strip {
    private final class Model: ObservableObject { @Published var state = WindowStack.State(); @Published var keys: [String?] = [] }
    private final class Clickable: NSHostingView<StripView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
    private struct StripView: View {
        @ObservedObject var model: Model
        var body: some View { StripIcons(state: model.state, keys: model.keys) }
    }
    private let model = Model(), window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private lazy var view = Clickable(rootView: StripView(model: model))
    private var timer: Timer?, token: NSObjectProtocol?
    private var spot = UserDefaults.standard.data(forKey: "stripPlace").flatMap { try? JSONDecoder().decode(StripPlace.self, from: $0) }
    /// The grip was dragged, and let go if true. nil: back to where it is at first
    fileprivate static var moved: (CGRect?, Bool) -> Void = { _, _ in }
    var isOn: Bool { timer != nil }

    init() {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.state = .active; v.round(8)
        v.addSubview(view)
        Self.moved = { [weak self] f, done in
            guard let self else { return }
            // The display the mouse is on takes it.
            if let f, let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) { self.spot = StripPlace(StripPlace(f, in: s.frame).frame(f.size, on: s), in: s.frame) } else if f == nil { self.spot = nil }
            self.place()
            if done { UserDefaults.standard.set(self.spot.flatMap { try? JSONEncoder().encode($0) }, forKey: "stripPlace") }
        }
        window.contentView = v; window.level = .statusBar; window.isOpaque = false; window.backgroundColor = .clear; window.hidesOnDeactivate = false; window.becomesKeyOnlyIfNeeded = true
        // Not over an app in full screen, such as a film. `covered` is for those that don't use the full screen of macOS.
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]; window.isReleasedWhenClosed = false; window.animationBehavior = .none
    }
    func set(on: Bool, keys: [String?]) {
        model.keys = keys
        guard on != isOn else { place(); return }
        if on {
            token = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.place() }
            // `WindowStack` hears of changes in the app in front. Windows of the others can open and close as well.
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in WindowStack.shared.look() }
            timer?.tolerance = 0.3
            WindowStack.shared.refresh(); place()
        } else {
            timer?.invalidate(); timer = nil
            token.map(NotificationCenter.default.removeObserver); token = nil
            window.orderOut(nil)
        }
    }
    func update(_ s: WindowStack.State) { model.state = s; place() }
    private func place() {
        guard isOn, !model.state.windows.isEmpty, let main = NSScreen.screens.first else { window.orderOut(nil); return }
        let screen = main.visibleFrame
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        // Its corner is on the edge of the display at most, so look a little around it.
        let on = spot.flatMap { spot in NSScreen.screens.first { $0.frame.insetBy(dx: 1, dy: 1).contains(CGPoint(x: spot.x + (spot.right ? -4 : 4), y: spot.y + (spot.top ? -4 : 4))) } } ?? main
        let id = on.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        if let id, model.state.covered.contains(CGDisplayBounds(id)) { window.orderOut(nil); return }
        view.frame = NSRect(origin: .zero, size: size)
        if let spot {
            window.setFrame(spot.frame(size, on: on), display: true)
        } else { window.setFrame(NSRect(x: screen.maxX - size.width - 6, y: screen.maxY - size.height - 4, width: size.width, height: size.height), display: true) }
        if !window.isVisible { window.orderFrontRegardless() }
        window.invalidateShadow()
    }
}

struct StripIcons: View {
    let state: WindowStack.State, keys: [String?]
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in HStack(spacing: 3) { ForEach(0..<2, id: \.self) { _ in Circle().fill(Color.secondary).frame(width: 2, height: 2) } } } }
                .frame(width: 14).frame(maxHeight: .infinity).overlay(Grip()).help("Drag to move. Double-click to put it back at the top right").accessibilityLabel("Move the window icons")
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(state.rows.enumerated()), id: \.offset) { y, row in
                    let before = state.rows[..<y].reduce(0) { $0 + $1.count }
                    HStack(spacing: 2) { ForEach(Array(row.enumerated()), id: \.element.id) { x, w in icon(w, before + x) } }
                }
            }
        }.padding(3).fixedSize()
    }
    private func label(_ w: WindowRows.Entry) -> String { w.pin != nil ? "Open \(w.name)" : w.away == true ? "Show \(w.name)" : w.name }
    private func icon(_ w: WindowRows.Entry, _ i: Int) -> some View {
        let on = w.id == state.current
        return Button { WindowStack.shared.show(w.id) } label: {
            HStack(spacing: 3) {
                // Empty without a key, so that the columns stay in line.
                Text(keys.indices.contains(i) ? keys[i] ?? " " : " ").font(.system(size: 11, weight: on ? .bold : .medium)).monospacedDigit().frame(width: 9)
                WindowIcon(pid: w.pid, size: 16, tint: w.tint, path: w.path).opacity(w.isHere ? 1 : 0.4)
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(on ? 0.2 : 0)))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label(w)).accessibilityLabel(label(w))
    }
}
