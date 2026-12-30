import AppKit

enum Brave {
    static let bundle = BrowserSource.brave.rawValue
    static func profiles(recentFirst: Bool = false) -> [Profile] { BrowserSource.brave.installed ? BrowserSource.brave.profiles(recentFirst: recentFirst) : [] }

    struct Profile { let folder: String, name: String, tint: UInt32?
        init(folder: String, name: String, tint: UInt32? = nil) { self.folder = folder; self.name = name; self.tint = tint }
    }
    /// The profile of a window. With several profiles, the title that Accessibility gives ends with "Brave" and the name of the profile.
    static func profile(ofWindow title: String, _ all: [Profile]) -> Profile? {
        guard let r = title.range(of: "Brave", options: .backwards) else { return nil }
        let marks = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—()"))
        var end = title[r.upperBound...].trimmingCharacters(in: marks)
        if end.hasPrefix("Browser") { end = end.dropFirst(7).trimmingCharacters(in: marks) }
        return all.first { $0.name.trimmingCharacters(in: marks) == end }
    }
    /// Opens the panel with the profiles.
    static var choose: () -> Void = {}

    /// The one used last comes first.
    static func profileItems() -> [Item] {
        profiles(recentFirst: true).map { p in
            Item(.commands, id: "brave-profile:" + p.folder, title: p.name, subtitle: "New Brave window", words: "", icon: .file("/Applications/Brave Browser.app"), tag: "") { newWindow(p.folder) }
        }
    }
    static func newWindow(_ folder: String) -> String? {
        guard BrowserSource.validFolder(folder) else { return "That profile is gone." }
        let r = Shell.run("/usr/bin/open", ["-n", "-b", bundle, "--args", "--profile-directory=\(folder)", "--new-window"])
        return r.ok ? nil : r.err
    }
}
