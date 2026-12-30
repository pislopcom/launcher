import SwiftUI

/// Icons of running apps, drawn once and kept. macOS loads the image of an app only when it is drawn and sometimes has nothing yet, which would leave an empty place.
final class AppIcons: ObservableObject {
    static let shared = AppIcons()
    private var done: [String: NSImage] = [:], paths: [pid_t: String] = [:], tries: [String: Int] = [:]

    /// Main thread only
    func image(_ pid: pid_t, path known: String? = nil) -> NSImage {
        let path = known ?? paths[pid] ?? NSRunningApplication(processIdentifier: pid)?.bundleURL?.path ?? ""
        if !path.isEmpty && known == nil { paths[pid] = path }
        if let i = done[path] { return i }
        let source = path.isEmpty ? NSRunningApplication(processIdentifier: pid)?.icon : NSWorkspace.shared.icon(forFile: path)
        if let i = source.flatMap(Self.drawn) { if !path.isEmpty { done[path] = i }; return i }
        // Not there yet: ask again in a moment.
        if tries[path, default: 0] < 20 {
            tries[path, default: 0] += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.objectWillChange.send() }
        }
        return NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) ?? NSImage()
    }
    /// A picture of its own, or nil if there is nothing to see in it
    static func drawn(_ i: NSImage) -> NSImage? {
        let n = 128
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        i.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        guard stride(from: 4, to: n, by: 8).contains(where: { x in stride(from: 4, to: n, by: 8).contains { rep.colorAt(x: x, y: $0)?.alphaComponent ?? 0 > 0.1 } }) else { return nil }
        let out = NSImage(size: NSSize(width: n / 2, height: n / 2))
        out.addRepresentation(rep)
        return out
    }
}

/// The icon of a window's app, with a dot in the color of its Brave profile.
struct WindowIcon: View {
    let pid: pid_t, size: CGFloat, tint: UInt32?, path: String?
    @ObservedObject private var icons = AppIcons.shared
    init(pid: pid_t, size: CGFloat, tint: UInt32?, path: String? = nil) { self.pid = pid; self.size = size; self.tint = tint; self.path = path }
    var body: some View {
        Image(nsImage: icons.image(pid, path: path)).resizable().interpolation(.high).frame(width: size, height: size).overlay(alignment: .bottomTrailing) {
            if let tint {
                let d = (size * 0.3).rounded() + 3, line = max(1, size / 32)
                Circle().fill(Color(.sRGB, red: Double(tint >> 16 & 255) / 255, green: Double(tint >> 8 & 255) / 255, blue: Double(tint & 255) / 255))
                    .overlay(Circle().strokeBorder(.black.opacity(0.75), lineWidth: line)).frame(width: d, height: d).offset(x: size * 0.12, y: size * 0.12)
            }
        }
    }
}
