import AppKit
import Carbon.HIToolbox

private final class KeyPanel: NSPanel {
    var command: (NSEvent) -> Bool = { _ in false }, pick: (NSEvent) -> Bool = { _ in false }
    override func sendEvent(_ e: NSEvent) { if e.type != .keyDown || !pick(e) { super.sendEvent(e) } }
    override var canBecomeKey: Bool { true }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { command(e) || super.performKeyEquivalent(with: e) }
}
private final class Row: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 1), xRadius: 8, yRadius: 8).fill()
    }
    override var isEmphasized: Bool { get { false } set {} }
}
private final class Cell: NSTableCellView {
    let icon = NSImageView(), name = NSTextField(labelWithString: ""), sub = NSTextField(labelWithString: ""), tag_ = NSTextField(labelWithString: "")
    override init(frame: NSRect) {
        super.init(frame: frame)
        name.font = .systemFont(ofSize: 15); name.lineBreakMode = .byTruncatingTail
        sub.font = .systemFont(ofSize: 11.5); sub.textColor = .secondaryLabelColor; sub.lineBreakMode = .byTruncatingMiddle
        tag_.font = .systemFont(ofSize: 11.5); tag_.textColor = .secondaryLabelColor; tag_.alignment = .right
        icon.imageScaling = .scaleProportionallyUpOrDown; icon.contentTintColor = .secondaryLabelColor
        for v in [icon, name, sub, tag_] { addSubview(v) }
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height, right = ceil(tag_.intrinsicContentSize.width) + 4
        icon.frame = NSRect(x: 20, y: (h - 28) / 2, width: 28, height: 28)
        tag_.frame = NSRect(x: w - 20 - right, y: (h - 15) / 2, width: right, height: 15)
        if tag_.font!.pointSize > 12 { tag_.frame = NSRect(x: w - 20 - right, y: (h - 20) / 2, width: right, height: 20) }
        let text = w - 60 - 30 - right
        name.frame = NSRect(x: 60, y: sub.isHidden ? (h - 19) / 2 : h - 25, width: text, height: 19)
        sub.frame = NSRect(x: 60, y: 6, width: text, height: 15)
    }
}

/// The search panel. It takes the keys without making Launcher the active app, so the app you came from stays in front.
final class Panel: NSObject, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate, NSWindowDelegate {
    static let width: CGFloat = 800, rowHeight: CGFloat = 46, header: CGFloat = 62, bar: CGFloat = 32, footer: CGFloat = 28
    private let hub: Hub, window: KeyPanel, content = NSVisualEffectView()
    private let field = NSTextField(), glass = NSImageView(), table = NSTableView(), scroll = NSScrollView(), hint = NSTextField(labelWithString: "")
    private var chips: [(Kind?, NSButton)] = [], shown: [Item] = [], moved = false
    private(set) var scope: Kind?
    private var letters = WindowLetters(), picking: Int?       // in the window switcher: the keys held to choose by letter
    private var acting: Item?, queryBefore = ""       // showing what can be done with this item
    private var choice: (title: String, items: [Item])?        // showing a list to choose from
    private var inMenu: Bool { acting != nil || choice != nil }
    private var message: String?
    private var icons = NSCache<NSString, NSImage>()
    var openSettings: () -> Void = {}
    var isOpen: Bool { window.isVisible }
    var view: NSView { content }

    init(hub: Hub) {
        self.hub = hub
        window = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 400), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        window.level = .modalPanel
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = true; window.isReleasedWhenClosed = false; window.animationBehavior = .none
        window.delegate = self
        window.command = { [weak self] e in self?.command(e) ?? false }
        window.pick = { [weak self] e in self?.pick(Hotkey(e)) ?? false }
        content.material = .popover; content.state = .active; content.blendingMode = .behindWindow
        content.wantsLayer = true; content.layer?.cornerRadius = 14; content.layer?.cornerCurve = .continuous; content.layer?.masksToBounds = true; content.round(14)
        window.contentView = content

        field.font = .systemFont(ofSize: 24, weight: .light); field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.delegate = self; field.cell?.isScrollable = true; field.cell?.usesSingleLineMode = true
        field.setAccessibilityLabel("Search")
        glass.contentTintColor = .secondaryLabelColor
        let column = NSTableColumn(identifier: .init("c")); column.width = Self.width
        table.addTableColumn(column); table.headerView = nil; table.rowHeight = Self.rowHeight; table.style = .plain; table.backgroundColor = .clear; table.intercellSpacing = .zero
        table.dataSource = self; table.delegate = self; table.refusesFirstResponder = true; table.target = self; table.action = #selector(clicked)
        scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.automaticallyAdjustsContentInsets = false; scroll.scrollerStyle = .overlay
        hint.font = .systemFont(ofSize: 11.5); hint.textColor = .labelColor; hint.lineBreakMode = .byTruncatingTail
        for v in [glass, field, scroll, hint] as [NSView] { content.addSubview(v) }
        hub.changed = { [weak self] in self?.update(keep: true) }
        makeChips()
    }
    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.isBordered = false; b.font = .systemFont(ofSize: 11.5, weight: .medium); b.wantsLayer = true; b.layer?.cornerRadius = 6; b.refusesFirstResponder = true
        content.addSubview(b)
        return b
    }

    /// One button per kind that is switched on.
    func makeChips() {
        chips.forEach { $0.1.removeFromSuperview() }
        chips = ([nil] + Kind.allCases.filter { hub.prefs.place($0) != .off && $0.available }).map { k in
            (k, button(k?.rawValue ?? "All", #selector(chipClicked(_:))))
        }
        if let scope, hub.prefs.place(scope) == .off { self.scope = nil }
    }

    // MARK: Open and close

    func toggle() { if isOpen { close() } else { show() } }
    func show(message: String? = nil) {
        set(query: ""); picking = nil; scope = nil; acting = nil; choice = nil; moved = false; self.message = message
        icons.removeAllObjects()
        hub.refresh()
        update(keep: false)
        let s = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)?.visibleFrame ?? .zero
        window.setFrameTopLeftPoint(NSPoint(x: s.midX - Self.width / 2, y: s.maxY - s.height * 0.16))
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(field)
    }
    func close() { window.orderOut(nil) }

    /// Shows a list to choose from, with the search field to narrow it down.
    func choose(_ title: String, _ items: [Item]) { show(); list(title, items) }
    func list(_ title: String, _ items: [Item]) { choice = (title, items); update(keep: false) }
    /// ⌥↩
    func alternative() {
        guard let i = selected, !inMenu else { return }
        if picking != nil { run(i); return }        // ⌥ is still down from choosing
        if let w = i.window { perform { WindowManager.beside(w) } } else if i.isFolder, let p = i.path { learn(i); perform { TerminalApp.current.open(p) } }
    }

    /// ⌥S: the windows, the one used last first. With ⌥ still down a letter goes to its window; without it, typing searches. Again: one further.
    func pickWindow() {
        if isOpen && picking != nil { move(1); return }
        guard hub.prefs.place(.windows) != .off else { show(message: "Windows are off. Turn them on in Settings (⌘,), under What to Search."); return }
        show()
        startPicking(hub.prefs.switchKey.mods)
    }
    /// Selects the window used before the one you are in.
    func startPicking(_ mods: Int) {
        go(to: .windows)
        picking = mods
        update(keep: false)
        moved = true
        if shown.count > 1 { table.selectRowIndexes([1], byExtendingSelection: false); describe() }
    }
    private func letter(_ i: Item) -> Character? { i.window.flatMap { letters.of[$0.id] } }
    /// The window that these keys go to
    func target(_ k: Hotkey) -> Item? {
        guard let picking, !inMenu, k.mods == picking, let c = k.plain else { return nil }
        return (hub.items[.windows] ?? []).first { letter($0) == c }
    }
    /// True if the window switcher used the keys.
    func pick(_ k: Hotkey) -> Bool {
        guard isOpen, picking != nil, k.mods == picking, !inMenu else { return false }
        switch k.code {
        case kVK_UpArrow: move(-1)
        case kVK_DownArrow: move(1)
        case kVK_Escape: close()
        case kVK_Return: run(selected)
        default:
            guard let i = target(k) else { return false }
            run(i)
        }
        return true
    }
    func windowDidResignKey(_ n: Notification) { close() }

    // MARK: Results

    func set(query: String) { field.stringValue = query; field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0) }
    func controlTextDidChange(_ n: Notification) {
        message = nil; moved = false
        if field.stringValue == " " && scope == nil && !inMenu && hub.prefs.place(.files) != .off { scope = .files; field.stringValue = "" }      // as in Alfred
        update(keep: false)
    }
    func update(keep: Bool) {
        if keep && !isOpen { return }
        let old = keep && moved && shown.indices.contains(table.selectedRow) ? shown[table.selectedRow] : nil
        if let all = choice?.items ?? acting.map(hub.actions) {
            let q = Matcher.Query(field.stringValue)
            shown = q.words.isEmpty ? all : all.compactMap { a in Matcher.score(q, a).map { ($0, a) } }.sorted { $0.0 > $1.0 }.map(\.1)
        } else { shown = hub.search(field.stringValue, in: scope) }
        if picking != nil && !inMenu {
            letters.update((hub.items[.windows] ?? []).compactMap { i in i.window.map { ($0.id, $0.app.localizedName ?? "") } }, reserved: Set([hub.prefs.switchKey.plain].compactMap { $0 }))
            if field.stringValue.isEmpty { shown = Windows.sorted(shown) }
        }
        table.reloadData()
        let row = old.flatMap { o in shown.firstIndex { $0.id == o.id } ?? o.window.flatMap { w in shown.firstIndex { $0.window?.id == w.id } } } ?? 0      // a window's title can change
        if !shown.isEmpty { table.selectRowIndexes([row], byExtendingSelection: false); table.scrollRowToVisible(row) }
        layout()
        describe()
    }
    func layout() {
        let rows = CGFloat(min(shown.count, 9)), list = rows * Self.rowHeight + (rows > 0 ? 8 : 0), height = Self.header + Self.bar + list + Self.footer, w = Self.width
        let top = window.frame.maxY
        window.setFrame(NSRect(x: window.frame.minX, y: top - height, width: w, height: height), display: true)
        content.frame = NSRect(x: 0, y: 0, width: w, height: height)
        glass.frame = NSRect(x: 20, y: height - 45, width: 26, height: 26)
        field.frame = NSRect(x: 58, y: height - 48, width: w - 78, height: 32)
        scroll.frame = NSRect(x: 0, y: Self.footer, width: w, height: list)
        hint.frame = NSRect(x: 20, y: 7, width: w - 40, height: 15)
        var x: CGFloat = 14
        let need = chips.reduce(0) { $0 + ceil($1.1.attributedTitle.size().width) }, pad = min(16, max(4, (w - 28 - need) / CGFloat(chips.count)))
        for (k, b) in chips {
            let on = !inMenu && k == scope, bw = ceil(b.attributedTitle.size().width) + pad
            b.frame = NSRect(x: x, y: height - Self.header - 24, width: bw, height: 22)
            x += bw
            mark(b, on, dim: !on)
        }
    }
    private func mark(_ b: NSButton, _ on: Bool, dim: Bool) {
        b.contentTintColor = dim ? .secondaryLabelColor : .labelColor
        content.effectiveAppearance.performAsCurrentDrawingAppearance {
            b.layer?.backgroundColor = on ? NSColor.labelColor.withAlphaComponent(0.12).cgColor : nil
        }
        b.setAccessibilityValue(on ? "selected" : "")
    }
    private func describe() {
        glass.image = NSImage(systemSymbolName: inMenu ? "ellipsis.circle" : "magnifyingglass", accessibilityDescription: nil)
        field.placeholderString = choice?.title ?? acting.map { "What to do with “\($0.title.prefix(40))”" } ?? scope.map { "Search \($0.rawValue)" } ?? "Search apps, windows, tabs, folders…"
        if let message { hint.stringValue = message; hint.alphaValue = 1; return }
        hint.alphaValue = 0.8
        guard let i = selected else {
            hint.stringValue = !inMenu && scope.map { hub.items[$0] == nil } == true ? "Reading…" : "Nothing found"
            return
        }
        var keys = ["↩ " + (i.isHint ? "Allow" : choice != nil ? "Open" : inMenu ? "Do it" : i.kind == .commands ? "Run" : i.kind == .clipboard ? "Paste" : i.window != nil || i.kind == .tabs || i.kind == .rex ? "Go to it" : "Open")]
        if let picking, !inMenu {
            let held = Hotkey(kVK_ANSI_A, picking).text.dropLast()
            keys = ["\(held) and a letter  Go to that window", "Type  Search", "↩ Go to it"]
        } else if choice != nil { keys.append("⎋ Close") } else if inMenu { keys.append("← Back") } else if !i.isHint {
            if i.path != nil { keys.append("⌘↩ Show in Finder") }
            if i.window != nil { keys.append("⌥↩ Put beside") } else if i.isFolder { keys.append("⌥↩ Open in \(TerminalApp.choice(hub.prefs.terminal).rawValue)") }
            keys.append(i.isFolder ? "→ Look inside" : "→ Actions")
            if i.isFolder { keys.append("⌘K Actions") }
            keys.append("⇥ Next tab")
        }
        hint.stringValue = keys.joined(separator: "     ")
    }
    private var selected: Item? { shown.indices.contains(table.selectedRow) ? shown[table.selectedRow] : nil }

    func numberOfRows(in t: NSTableView) -> Int { shown.count }
    func tableView(_ t: NSTableView, rowViewForRow r: Int) -> NSTableRowView? { Row() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row r: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell"), cell = t.makeView(withIdentifier: id, owner: nil) as? Cell ?? { let c = Cell(); c.identifier = id; return c }()
        let i = shown[r], text = NSMutableAttributedString(string: i.title, attributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.labelColor])
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        let words = Browse.split(field.stringValue)?.filter ?? field.stringValue
        for m in Matcher.marks(words, i.title) { text.addAttribute(.font, value: NSFont.systemFont(ofSize: 15, weight: .semibold), range: m) }
        cell.name.attributedStringValue = text
        cell.sub.stringValue = i.subtitle; cell.sub.isHidden = i.subtitle.isEmpty
        let key = picking == nil || inMenu ? nil : letter(i)
        cell.tag_.font = key == nil ? .systemFont(ofSize: 11.5) : .systemFont(ofSize: 16, weight: .semibold); cell.tag_.textColor = key == nil ? .secondaryLabelColor : .labelColor
        cell.tag_.stringValue = key.map { $0.uppercased() } ?? [scope == nil ? i.tag : "", r < 9 ? "⌘\(r + 1)" : ""].filter { !$0.isEmpty }.joined(separator: "   ")
        cell.icon.image = image(i.icon)
        cell.needsLayout = true
        return cell
    }
    func tableViewSelectionDidChange(_ n: Notification) { describe() }
    private func image(_ i: Icon) -> NSImage? {
        switch i {
        case .symbol(let s): return NSImage(systemSymbolName: s, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 18, weight: .regular))
        case .file(let p):
            if let known = icons.object(forKey: p as NSString) { return known }
            let n = NSWorkspace.shared.icon(forFile: p)
            icons.setObject(n, forKey: p as NSString)
            return n
        }
    }

    // MARK: Keys

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        let text = field.stringValue, sel = textView.selectedRange(), atEnd = sel.length == 0 && sel.location == (text as NSString).length
        switch s {
        case #selector(NSResponder.moveUp(_:)): move(-1)
        case #selector(NSResponder.moveDown(_:)): move(1)
        case #selector(NSResponder.pageUp(_:)), #selector(NSResponder.scrollPageUp(_:)): move(-8, wrap: false)
        case #selector(NSResponder.pageDown(_:)), #selector(NSResponder.scrollPageDown(_:)): move(8, wrap: false)
        case #selector(NSResponder.insertNewline(_:)): run(selected)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):      // ⌥↩
            alternative()
        case #selector(NSResponder.cancelOperation(_:)): if inMenu { leaveActions() } else { close() }
        case #selector(NSResponder.insertTab(_:)): nextScope(1)
        case #selector(NSResponder.insertBacktab(_:)): nextScope(-1)
        case #selector(NSResponder.moveRight(_:)):
            guard atEnd, !inMenu, let i = selected, !i.isHint else { return false }
            if i.isFolder, let p = i.path { browse(p) } else { enterActions(i) }
        case #selector(NSResponder.moveLeft(_:)):
            if inMenu && text.isEmpty { leaveActions(); return true }
            guard atEnd, !inMenu, let (dir, filter) = Browse.split(text), filter.isEmpty, dir != "/" else { return false }
            browse((dir as NSString).deletingLastPathComponent)
        case #selector(NSResponder.deleteBackward(_:)):
            guard text.isEmpty else { return false }
            if inMenu { leaveActions() } else if scope != nil { go(to: nil) }
        default: return false
        }
        return true
    }
    private func command(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .option, .control, .shift])
        guard f == .command, let c = e.charactersIgnoringModifiers else { return false }
        if e.keyCode == UInt16(kVK_Return) {
            guard let i = selected, let p = i.path else { return true }
            learn(i); perform { Hub.reveal(p) }; return true
        }
        if let n = Int(c), (1...9).contains(n) { if shown.indices.contains(n - 1) { run(shown[n - 1]) }; return true }
        switch c {
        case ",": close(); openSettings()
        case "k": if let i = selected, !inMenu, !i.isHint { enterActions(i) }
        case "c":       // the selected text, or else the path or link of the result
            guard field.currentEditor()?.selectedRange.length == 0, let i = selected else { return false }
            copyText(i.path ?? i.url ?? i.title); close()
        default: return false
        }
        return true
    }
    private func move(_ by: Int, wrap: Bool = true) {
        guard !shown.isEmpty else { return }
        let to = table.selectedRow + by, n = shown.count, row = wrap ? (to + n) % n : min(max(to, 0), n - 1)
        moved = true; message = nil
        table.selectRowIndexes([row], byExtendingSelection: false); table.scrollRowToVisible(row); describe()
    }
    /// "boo⇥" goes to Bookmarks. Otherwise the next tab, with the same query.
    private func nextScope(_ by: Int) {
        guard !inMenu else { return }
        let q = field.stringValue.lowercased()
        if by == 1, scope == nil {
            if q.count > 1, let k = chips.compactMap(\.0).first(where: { $0.rawValue.lowercased().hasPrefix(q) }) { set(query: ""); go(to: k); return }
        }
        let n = chips.count, at = chips.firstIndex { $0.0 == scope } ?? 0
        go(to: chips[(at + by + n) % n].0)
    }
    func go(to k: Kind?) {
        scope = k; picking = nil; acting = nil; choice = nil; moved = false; message = nil; update(keep: false)
    }
    @objc private func chipClicked(_ b: NSButton) { if let c = chips.first(where: { $0.1 === b }) { go(to: c.0) } }
    func browse(_ dir: String) {
        if scope != .files && scope != .folders { scope = nil }
        moved = false; set(query: Browse.query(dir)); update(keep: false)
    }
    func enterActions(_ i: Item) { acting = i; queryBefore = field.stringValue; moved = false; set(query: ""); update(keep: false) }
    private func leaveActions() { if choice != nil { close(); return }; acting = nil; moved = false; set(query: queryBefore); update(keep: false) }
    @objc private func clicked() { if shown.indices.contains(table.clickedRow) { run(shown[table.clickedRow]) } }

    private func learn(_ i: Item) { if !inMenu { hub.usage.add(i, query: field.stringValue.trimmingCharacters(in: .whitespaces).lowercased()) } }
    private func run(_ i: Item?) {
        guard let i else { return }
        learn(i)
        perform { Hub.open(i) }
    }
    /// Closes first, so that the window you were in has the keys again. Comes back with a message if it didn't work.
    func perform(_ work: @escaping () -> String?) {
        close()
        DispatchQueue.global(qos: .userInteractive).async {
            let error = work()
            DispatchQueue.main.async { if let error, !error.isEmpty { self.show(message: error) } }
        }
    }
}
