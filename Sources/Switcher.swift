import Foundation

/// A letter for each window, to jump to it from the switcher. The first window of an app gets a letter of its name, the others keys that are easy to reach.
/// A window keeps its letter until it closes, so that fingers can learn it.
struct WindowLetters {
    private(set) var of: [UInt32: Character] = [:]
    /// Home row first, then the rows above and below, on a QWERTY keyboard
    static let easy = Array("fjdklaghsrueiwoqptyvmcnxbz")

    mutating func update(_ windows: [(id: UInt32, app: String)], reserved: Set<Character>) {
        let open = Set(windows.map(\.id))
        of = of.filter { open.contains($0.key) && !reserved.contains($0.value) }
        var free = Set(Self.easy).subtracting(reserved).subtracting(of.values)
        var named = Set(windows.filter { of[$0.id] != nil }.map(\.app)), rest: [UInt32] = []
        func give(_ id: UInt32, _ from: [Character]) -> Bool {
            guard let c = from.first(where: free.contains) else { return false }
            of[id] = c; free.remove(c)
            return true
        }
        // By number, which is the order they were opened in: the order on the screen changes all the time.
        for w in windows.sorted(by: { $0.id < $1.id }) where w.id != 0 && of[w.id] == nil {
            if !named.insert(w.app).inserted || !give(w.id, Array(w.app.lowercased())) { rest.append(w.id) }
        }
        for id in rest { _ = give(id, Self.easy) }
    }
}
