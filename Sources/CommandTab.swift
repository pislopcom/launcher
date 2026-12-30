import SwiftUI
import Carbon.HIToolbox

/// ⌘Tab: the windows as large icons in one line, the one used last first. Letting go of ⌘ goes to the selected one.
/// It only shows when ⌘ stays down for a moment. Main thread only.
final class CommandTab {
    final class Model: ObservableObject { @Published var all: [WindowStack.Choice] = []; @Published var at = 0; @Published var titles: [UInt32: String] = [:]; @Published var icon: CGFloat = 64 }
    private final class Clickable: NSHostingView<CommandTabView> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }
    private let model = Model(), window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    private lazy var view = Clickable(rootView: CommandTabView(model: model, chosen: { [weak self] i in self?.go(i) }))
    /// Number of the time it was opened, so that a late answer isn't taken for that of the next
    private var turn = 0, active = false, ready = false, waiting: [() -> Void] = [], watch: Timer?
    /// Windows that can't be seen now, such as those of other Spaces, from the last time they were read
    var others: () -> [WindowRef] = { [] }

    init() {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.state = .active; v.round(18)
        v.addSubview(view)
        window.contentView = v; window.level = .popUpMenu; window.isOpaque = false; window.backgroundColor = .clear; window.hidesOnDeactivate = false; window.becomesKeyOnlyIfNeeded = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; window.isReleasedWhenClosed = false; window.animationBehavior = .none
    }

    /// In use when it opens: the window before for ⌘Tab, the last one for ⇧⌘Tab.
    static func start(_ by: Int, count: Int, inFirst: Bool) -> Int { by > 0 ? (inFirst && count > 1 ? 1 : 0) : max(0, count - 1) }

    /// ⌘Tab again goes one further.
    func press(_ by: Int) {
        if active { move(by); return }
        turn += 1; active = true; ready = false; waiting = []
        let mine = turn, began = Date()
        WindowStack.shared.choices(others()) { [weak self] all, inFirst in
            guard let self, self.active, self.turn == mine else { return }
            guard !all.isEmpty else { self.end(); NSSound.beep(); return }
            self.model.titles = [:]; self.model.all = all; self.model.at = Self.start(by, count: all.count, inFirst: inFirst)
            self.ready = true
            let late = self.waiting; self.waiting = []
            late.forEach { $0() }
            guard self.active, self.turn == mine else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 0.15 - Date().timeIntervalSince(began))) { if self.active, self.turn == mine { self.show() } }
        }
        // While a password is typed, macOS doesn't tell that ⌘ was let go.
        watch = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in if !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) { self?.released() } }
    }
    /// What is pressed before the windows are known waits for them.
    private func then(_ work: @escaping () -> Void) { if active { if ready { work() } else { waiting.append(work) } } }
    func move(_ by: Int) { then { [self] in let n = model.all.count; model.at = ((model.at + by) % n + n) % n } }
    /// The numbers are those of the icons at the top right.
    func jump(_ n: Int) { then { [self] in if let i = model.all.firstIndex(where: { $0.number == n }) { go(i) } else { end(); WindowStack.shared.jump(n) } } }      // a fixed place without a window: opens it
    func released() { then { [self] in go(model.at) } }
    func cancel() { end() }

    private func go(_ i: Int) {
        guard active, model.all.indices.contains(i) else { return }
        let w = model.all[i]
        end()
        WindowStack.shared.open(w.ref)
    }
    private func end() { active = false; ready = false; waiting = []; watch?.invalidate(); watch = nil; window.orderOut(nil); KeyTap.endWhile() }
    private func show() {
        let mine = turn, all = model.all
        guard let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        model.icon = CommandTabView.icon(all.count, in: screen.width - 80)
        view.layoutSubtreeIfNeeded()
        let size = view.fittingSize
        view.frame = NSRect(origin: .zero, size: size)
        window.setFrame(NSRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(), width: size.width, height: size.height), display: true)
        window.orderFrontRegardless(); window.invalidateShadow()
        // Apps can be slow to answer, so the titles come after the icons.
        DispatchQueue.global(qos: .userInteractive).async {
            let titles = parallel(all) { Windows.get($0.ref.window, kAXTitleAttribute) as String? ?? "" }
            DispatchQueue.main.async { if self.active, self.turn == mine { self.model.titles = Dictionary(zip(all.map(\.ref.id), titles)) { a, _ in a } } }
        }
    }
    var keys: [(Hotkey, () -> Void)] {
        func k(_ code: Int, _ work: @escaping (CommandTab) -> Void) -> (Hotkey, () -> Void) { (Hotkey(code, cmdKey), { [weak self] in self.map(work) }) }
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]
        return [k(kVK_ANSI_L) { $0.move(1) }, k(kVK_RightArrow) { $0.move(1) }, k(kVK_ANSI_H) { $0.move(-1) }, k(kVK_LeftArrow) { $0.move(-1) }, k(kVK_Escape) { $0.cancel() }, k(kVK_Return) { $0.released() }]
            + digits.enumerated().map { i, c in k(c) { $0.jump(i + 1) } }
    }
}

struct CommandTabView: View {
    @ObservedObject var model: CommandTab.Model
    let chosen: (Int) -> Void
    /// As large as fits in one line
    static func icon(_ n: Int, in width: CGFloat) -> CGFloat { min(64, max(12, (width - 24) / CGFloat(max(1, n)) - 20)) }
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(Array(model.all.enumerated()), id: \.offset) { i, w in
                    Button { chosen(i) } label: {
                        VStack(spacing: 4) {
                            WindowIcon(pid: w.ref.app.processIdentifier, size: model.icon, tint: w.tint)
                            Text(w.number.flatMap { $0 < 10 ? "\($0)" : nil } ?? " ").font(.system(size: 13, weight: i == model.at ? .bold : .medium)).monospacedDigit()
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(i == model.at ? 0.2 : 0)))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(name(w))
                }
            }
            // Takes no part in the width, or the icons would shift with each title.
            Color.clear.frame(minWidth: 280, maxWidth: .infinity).frame(height: 20).overlay {
                if model.all.indices.contains(model.at) { Text(name(model.all[model.at])).font(.system(size: 14, weight: .medium)).lineLimit(1).truncationMode(.middle) }
            }
        }.padding(12).fixedSize()
    }
    private func name(_ w: WindowStack.Choice) -> String {
        let app = w.ref.app.localizedName ?? "", title = model.titles[w.ref.id] ?? ""
        return title.isEmpty || title == app ? app : "\(app) – \(title)"
    }
}
