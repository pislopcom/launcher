import Foundation

enum Shell {
    /// Apps started from Finder don't get the terminal's PATH.
    static let path = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    static func find(_ tool: String) -> String? {
        path.map { "\($0)/\(tool)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    /// Runs a program without a shell, so nothing in the arguments is interpreted. Stops it after `timeout` seconds.
    static func run(_ tool: String, _ args: [String], timeout: Double = 10) -> (ok: Bool, out: Data, err: String) {
        guard let exe = tool.hasPrefix("/") ? tool : find(tool) else { return (false, Data(), "\(tool) is not installed.") }
        let p = Process(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = out; p.standardError = err; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (false, Data(), error.localizedDescription) }
        let stop = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
        // Read both at once: a full pipe would block the program.
        var errData = Data()
        let g = DispatchGroup()
        DispatchQueue.global().async(group: g) { errData = err.fileHandleForReading.readDataToEndOfFile() }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        g.wait(); p.waitUntilExit(); stop.cancel()
        return (p.terminationStatus == 0, data, String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

func tilde(_ p: String) -> String { (p as NSString).abbreviatingWithTildeInPath }

/// Runs `work` for every element at the same time and keeps the order.
func parallel<A, B>(_ list: [A], _ work: (A) -> B) -> [B] {
    var out = [B?](repeating: nil, count: list.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: list.count) { i in
        let r = work(list[i])
        lock.lock(); out[i] = r; lock.unlock()
    }
    return out.map { $0! }
}

let supportFolder: URL = {
    let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Launcher")
    try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    return f
}()
