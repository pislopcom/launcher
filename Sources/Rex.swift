import AppKit

enum TerminalApp: String, CaseIterable {
    case rex = "Rex", terminal = "Terminal", iterm = "iTerm", ghostty = "Ghostty"

    var bundle: String {
        switch self {
        case .rex: "com.superlogical.rex"
        case .terminal: "com.apple.Terminal"
        case .iterm: "com.googlecode.iterm2"
        case .ghostty: "com.mitchellh.ghostty"
        }
    }
    static var installed: [Self] {
        allCases.filter { app in
            if app == .rex { return Rex.isInstalled }
            if NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundle) != nil { return true }
            let dir = app == .terminal ? "/System/Applications/Utilities" : "/Applications"
            return Bundle(path: "\(dir)/\(app.rawValue).app")?.bundleIdentifier == app.bundle
        }
    }
    static func choice(_ saved: String, _ apps: [Self] = installed) -> Self {
        apps.first { $0.rawValue == saved } ?? (apps.contains(.rex) ? .rex : .terminal)
    }
    static var current: Self { choice(UserDefaults.standard.string(forKey: "terminal") ?? "") }

    func arguments(_ folder: String?) -> [String] {
        if self == .ghostty && folder == nil { return ["-n", "-b", bundle] }
        return ["-b", bundle, folder ?? NSHomeDirectory()]
    }
    func open(_ folder: String? = nil) -> String? {
        if self == .rex {
            if let folder { return Rex.new(in: folder) }
            return Rex.newWindow()
        }
        if self == .iterm && folder == nil {
            let r = Shell.run("/usr/bin/osascript", ["-e", """
                tell application id "com.googlecode.iterm2"
                    create window with default profile
                    activate
                end tell
                """])
            return r.ok ? nil : r.err
        }
        let r = Shell.run("/usr/bin/open", arguments(folder))
        return r.ok ? nil : r.err
    }
}

/// Panes in the Rex terminal on this Mac, through its command line tool.
enum Rex {
    static var isInstalled: Bool { Shell.find("rex") != nil }
    private static func run(_ a: [String]) -> (ok: Bool, out: [String: Any], err: String) {
        let r = Shell.run("rex", ["--autostart=false"] + a, timeout: 5)
        return (r.ok, (try? JSONSerialization.jsonObject(with: r.out)) as? [String: Any] ?? [:], r.err)
    }

    static func read() -> [Item] {
        guard Shell.find("rex") != nil else { return [] }
        // The quick terminal is a panel of its own, not a session to switch to.
        let sessions = (run(["ls", "--json"]).out["sessions"] as? [[String: Any]] ?? []).filter { $0["label"] as? String != "quick-terminal" }
        struct Pane { let session: String, name: String, window: String, tab: Int, block: String, label: String, isTerminal: Bool }
        let panes = parallel(sessions) { s -> [Pane] in
            guard let id = s["session_id"] as? String else { return [] }
            let windows = run(["session", "inspect", id, "--json"]).out["windows"] as? [[String: Any]] ?? []
            return windows.enumerated().flatMap { i, w in
                (w["layers"] as? [[String: Any]] ?? []).flatMap { $0["blocks"] as? [[String: Any]] ?? [] }.compactMap { b in
                    guard let window = w["window_id"] as? String, let block = b["block_id"] as? String else { return nil }
                    return Pane(session: id, name: s["label"] as? String ?? "", window: window, tab: i + 1, block: block, label: b["label"] as? String ?? "",
                                isTerminal: b["creator_name"] as? String == "com.superlogical.terminal")
                }
            }
        }.flatMap { $0 }
        return parallel(panes) { p in
            func ask(_ method: String) -> [String: Any] {
                p.isTerminal ? run(["do", "com.superlogical.terminal.\(method)", "-s", p.session, "-b", p.block, "--json"]).out : [:]
            }
            let front = ask("process")["foreground"] as? [String: Any], program = front?["name"] as? String ?? ""
            let folder = (front?["cwd"] as? String).map(tilde) ?? "", named = p.label.isEmpty || p.label == "shell" ? nil : p.label
            let title = named ?? (ask("title")["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (program.isEmpty ? "Pane" : program)
            return Item(.rex, id: p.block, title: title, subtitle: [program, folder, "\(p.name), tab \(p.tab)"].filter { !$0.isEmpty }.joined(separator: " · "), icon: .symbol("terminal")) {
                show(session: p.session, window: p.window, block: p.block)
            }
        }
    }

    private static func show(session: String, window: String, block: String) -> String? {
        let focus = run(["focus", "-s", session, block])
        guard focus.ok else { return focus.err }
        guard let app = app() else { return "The Rex app isn’t connected. Open it, then try again." }
        let select = run(["-C", app, "do", "session.select", "session_id=\(session)", "window_id=\(window)"])
        if select.ok { return Open.app("com.superlogical.rex") }
        return select.err.contains("Remote Control") ? remote : select.err
    }

    /// A window of the Rex app with a session of its own.
    static func newWindow() -> String? {
        // Not running: opening it gives a window.
        guard let app = app() else { return Open.app("com.superlogical.rex") }
        for action in ["client.window.new", "session.new"] {
            let r = run(["-C", app, "do", action])
            guard r.ok else { return r.err.contains("Remote Control") ? remote : r.err }
            usleep(150_000)     // the session goes to the window in front, which has to be the new one by then
        }
        return Open.app("com.superlogical.rex")
    }
    private static let remote = "To let Launcher use Rex, turn on Remote Control in Rex’s Settings, under General."

    /// The Rex app on this Mac, not one connected from another device
    private static func app() -> String? {
        (run(["client", "ls", "--json"]).out["clients"] as? [[String: Any]] ?? []).first {
            ($0["info"] as? [String: Any])?["kind"] as? String == "app" && ($0["principal"] as? [String: Any])?["transport"] as? String == "unix"
        }?["client_id"] as? String
    }

    static func arguments(_ folder: String) -> [String] {
        let label = (folder as NSString).lastPathComponent
        return ["new", label.hasPrefix("-") ? "./" + label : label, "--cwd", folder, "--json"]
    }
    static func new(in folder: String) -> String? {
        let new = run(arguments(folder))
        guard new.ok else { return new.err }
        let w = (new.out["initial_windows"] as? [[String: Any]])?.first ?? [:]
        guard let session = new.out["session_id"] as? String, let window = w["window_id"] as? String, let block = (w["block_ids"] as? [String])?.first else {
            return "Rex gave an answer Launcher doesn’t understand."
        }
        return show(session: session, window: window, block: block)
    }
}
