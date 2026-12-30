import AppKit

/// A line of text at the bottom of the display for a moment. Clicks go through it.
final class Notice {
    private let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true), text = NSTextField(labelWithString: "")
    private var timer: Timer?
    init() {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.state = .active; v.round(12)
        text.font = .systemFont(ofSize: 16, weight: .medium); text.alignment = .center; text.lineBreakMode = .byTruncatingTail
        v.addSubview(text)
        window.contentView = v; window.level = .statusBar; window.ignoresMouseEvents = true; window.isOpaque = false; window.backgroundColor = .clear; window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]; window.isReleasedWhenClosed = false; window.animationBehavior = .none
    }
    func show(_ s: String) {
        text.stringValue = s
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? .zero, w = min(ceil(text.intrinsicContentSize.width) + 48, screen.width - 80)
        window.setFrame(NSRect(x: (screen.midX - w / 2).rounded(), y: screen.minY + 60, width: w, height: 44), display: true)
        text.frame = NSRect(x: 20, y: 12, width: w - 40, height: 20)
        window.orderFrontRegardless(); window.invalidateShadow()
        timer?.invalidate(); timer = Timer.scheduledTimer(withTimeInterval: 1.1, repeats: false) { [weak self] _ in self?.hide() }
    }
    func hide() { timer?.invalidate(); timer = nil; window.orderOut(nil) }
}

extension NSVisualEffectView {
    /// The blur is drawn behind the window, where the corner radius of a layer doesn't reach: it would leave square corners. A mask cuts it, and the shadow with it.
    func round(_ r: CGFloat) {
        let side = 2 * r + 1, i = NSImage(size: NSSize(width: side, height: side), flipped: false) { NSColor.black.setFill(); NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill(); return true }
        i.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r); i.resizingMode = .stretch
        maskImage = i
    }
}
