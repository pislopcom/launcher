import AppKit
import Carbon.HIToolbox

enum Direction: String, CaseIterable {
    case left, down, up, right
    var sideways: Bool { self == .left || self == .right }
    var forward: Bool { self == .right || self == .down }
}

/// A key for going through the windows: held together with `Prefs.windowMod`.
struct WindowKey {
    enum Does: Equatable { case go(Direction), move(Direction), window(Int) }
    let id: String, title: String, symbol: String, key: Int, shift: Bool, does: Does
    /// The first ten windows have a number. The tenth is 0, as on the keyboard.
    static let numbers = 1...10
    static func name(_ n: Int) -> String { n == numbers.upperBound ? "0" : String(n) }

    static let all: [WindowKey] = {
        let letters: [Direction: Int] = [.left: kVK_ANSI_H, .down: kVK_ANSI_J, .up: kVK_ANSI_K, .right: kVK_ANSI_L]
        let digits = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0]
        return Direction.allCases.map { d in WindowKey(id: d.rawValue, title: "Go \(d.rawValue.capitalized)", symbol: "arrow.\(d.rawValue).circle", key: letters[d]!, shift: false, does: .go(d)) }
            + Direction.allCases.map { d in WindowKey(id: "move" + d.rawValue.capitalized, title: "Move Icon \(d.rawValue.capitalized)", symbol: "arrow.\(d.rawValue).square", key: letters[d]!, shift: true, does: .move(d)) }
            + numbers.map { n in WindowKey(id: "go:\(n)", title: "Go to Window \(name(n))", symbol: "\(name(n)).square", key: digits[n - 1], shift: false, does: .window(n)) }
    }()
}
