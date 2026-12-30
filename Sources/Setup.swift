import SwiftUI

/// What macOS has to allow. No app can switch these on itself, so Launcher opens the right page and offers its icon to drag into the list there.
enum Access: CaseIterable {
    case windows, disk
    var title: String {
        switch self {
        case .disk: return "Full Disk Access"
        case .windows: if #available(macOS 27, *) { return "Device Control and Data Access" } else { return "Accessibility" }
        }
    }
    var why: String { self == .disk ? "To read browser profiles, bookmarks and history." : "To find, switch and arrange windows." }
    var symbol: String { self == .disk ? "internaldrive.fill" : "macwindow.on.rectangle" }
    var page: String { "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?" + (self == .disk ? "Privacy_AllFiles" : "Privacy_Accessibility") }
    /// Not on the main thread: reading may make macOS ask, and wait for the answer.
    var allowed: Bool { self == .disk ? !BrowserSource.installed.contains(where: \.refused) : Windows.allowed }
    /// There, but macOS doesn't let Launcher read it
    static func refused(_ path: String) -> Bool {
        let f = open(path, O_RDONLY)
        if f >= 0 { close(f); return false }
        return errno == EPERM || errno == EACCES
    }
}

final class Setup: NSObject, ObservableObject, NSWindowDelegate {
    static let shared = Setup()
    @Published var missing: Set<Access> = []
    /// Full Disk Access counts only after Launcher has been opened again.
    @Published var reopen = false
    static let size = NSSize(width: 560, height: 470), card = NSSize(width: 520, height: 136)
    private var window: NSWindow?, helper: NSPanel?, timer: Timer?, seen: CGRect?, waited = 0, reading = false

    func read(_ done: @escaping () -> Void = {}) {
        if reading { return }
        reading = true
        DispatchQueue.global().async {
            let m = Set(Access.allCases.filter { !$0.allowed })
            DispatchQueue.main.async { self.reading = false; if m != self.missing { self.missing = m }; done() }
        }
    }
    /// Once by itself, if the browsers’ files can't be read. After that from Settings.
    func offer() {
        read { if self.missing.contains(.disk), !UserDefaults.standard.bool(forKey: "diskAsked") { UserDefaults.standard.set(true, forKey: "diskAsked"); self.show() } }
    }
    func show() {
        hideHelper(); read()
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(setup: self)))
            w.styleMask = [.titled, .closable, .fullSizeContentView]; w.title = "Launcher Permissions"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.collectionBehavior = .moveToActiveSpace; w.isReleasedWhenClosed = false; w.animationBehavior = .none; w.delegate = self
            w.setContentSize(Self.size); w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
    func close() { window?.orderOut(nil) }

    func allow(_ a: Access) {
        if a == .disk { reopen = true }
        window?.orderOut(nil)
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.card), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = NSHostingView(rootView: DragCard(back: { [weak self] in self?.show() }))
        p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false; p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .ignoresCycle]
        hideHelper()
        helper = p; seen = nil; waited = 0
        DispatchQueue.global().async { _ = Open.link(a.page) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.follow(a) }
    }
    /// Keeps the card on System Settings. Comes back when that is closed or the access is there.
    private func follow(_ a: Access) {
        waited += 1
        if waited % 5 == 0 { read { if self.helper != nil && !self.missing.contains(a) { self.show() } } }
        guard let s = Self.systemSettings() else { if seen != nil || waited > 75 { show() }; return }
        if s == seen { return }
        seen = s
        helper?.setFrameOrigin(Self.spot(s, height: NSScreen.screens.first?.frame.maxY ?? 0))
        helper?.orderFrontRegardless()
    }
    private func hideHelper() { timer?.invalidate(); timer = nil; helper?.orderOut(nil); helper = nil }

    private static func systemSettings() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier else { return nil }
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } }
            .filter { $0.width > 400 && $0.height > 300 }.max { $0.width * $0.height < $1.width * $1.height }
    }
    /// At the lower right of the window, over the end of the list. `s` counts from the top of the first display, the result from its bottom.
    static func spot(_ s: CGRect, height: CGFloat) -> CGPoint { CGPoint(x: s.maxX - card.width - 6, y: height - s.maxY + 8) }

    /// Waits until this copy has put the windows back and ended.
    func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$1\"", "\(getpid())", Bundle.main.bundlePath]
        do { try p.run(); NSApp.terminate(nil) } catch { NSSound.beep() }
    }
}

struct SetupView: View {
    @ObservedObject var setup: Setup
    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: "/System/Applications/System Settings.app")).resizable().frame(width: 64, height: 64).padding(.top, 34)
            Text("Launcher works with macOS").font(.system(size: 25, weight: .bold)).padding(.top, 10)
            Text("Allow both in System Settings to use all of Launcher.").padding(.top, 5)
            VStack(spacing: 12) { ForEach(Access.allCases, id: \.self) { row($0) } }.padding(.top, 26)
            Spacer(minLength: 0)
            Text("Full Disk Access lets Launcher read all your files, including your browsers’ files. It sends nothing anywhere, except a web search you choose.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack {
                if setup.reopen && setup.missing.contains(.disk) { Text("Switched it on? Launcher has to open again.").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                if setup.reopen && setup.missing.contains(.disk) { Button("Reopen Launcher") { setup.restart() } }
                Button(setup.missing.isEmpty ? "Done" : "Not Now") { setup.close() }.keyboardShortcut(.cancelAction)
            }.padding(.top, 14)
        }
        .padding(.horizontal, 34).padding(.bottom, 18).frame(width: Setup.size.width, height: Setup.size.height)
    }
    private func row(_ a: Access) -> some View {
        HStack(spacing: 16) {
            Image(systemName: a.symbol).font(.system(size: 19)).foregroundStyle(.white).frame(width: 40, height: 40).background(RoundedRectangle(cornerRadius: 9).fill(.blue))
            VStack(alignment: .leading, spacing: 2) { Text(a.title).font(.headline); Text(a.why).foregroundStyle(.secondary) }
            Spacer()
            if setup.missing.contains(a) { Button("Allow") { setup.allow(a) }.buttonStyle(.borderedProminent).accessibilityLabel("Allow \(a.title)") }
            else { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
        }
        .padding(16).background(RoundedRectangle(cornerRadius: 18).fill(.primary.opacity(0.04))).overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.12)))
    }
}

/// Lies over System Settings, with the app to drag.
struct DragCard: View {
    let back: () -> Void
    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Drag **Launcher** into the list above, then switch it on").padding(.leading, 104)
                HStack(spacing: 14) {
                    Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 30).background(Circle().fill(.primary.opacity(0.1))) }
                        .buttonStyle(.plain).accessibilityLabel("Back")
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)).resizable().frame(width: 30, height: 30)
                        Text("Launcher").font(.system(size: 14, weight: .medium))
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 9).fill(.primary.opacity(0.05))).overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.18)))
                    .overlay(DragSource())
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(nsColor: .windowBackgroundColor))).overlay(RoundedRectangle(cornerRadius: 18).stroke(.primary.opacity(0.2)))
            .padding(.top, 20)
            ZStack {
                Image(systemName: "arrowshape.up.fill").font(.system(size: 46)).foregroundStyle(.white)
                Image(systemName: "arrowshape.up.fill").font(.system(size: 38)).foregroundStyle(.blue)
            }.padding(.leading, 66).accessibilityHidden(true)
        }.frame(width: Setup.card.width, height: Setup.card.height, alignment: .top)
    }
}

/// Gives the app itself to whatever it is dropped on, as Finder does.
private struct DragSource: NSViewRepresentable {
    final class Source: NSView, NSDraggingSource {
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) {}
        override func mouseDragged(with e: NSEvent) {
            let i = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL), at = convert(e.locationInWindow, from: nil)
            i.setDraggingFrame(NSRect(x: at.x - 20, y: at.y - 20, width: 40, height: 40), contents: NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
            beginDraggingSession(with: [i], event: e, source: self)
        }
        func draggingSession(_ s: NSDraggingSession, sourceOperationMaskFor c: NSDraggingContext) -> NSDragOperation { [.copy, .link, .generic] }
    }
    func makeNSView(context: Context) -> Source {
        let v = Source()
        v.setAccessibilityElement(true); v.setAccessibilityLabel("Launcher, drag into the list in System Settings")
        return v
    }
    func updateNSView(_ v: Source, context: Context) {}
}
