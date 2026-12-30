import Foundation
import CoreServices

struct Entry { let name: String, isFolder: Bool }

struct FileType: Identifiable {
    let id: String, endings: Set<String>
    static let all = [
        FileType(id: "Documents", endings: ["pdf", "doc", "docx", "odt", "rtf", "pages", "xls", "xlsx", "ods", "csv", "numbers", "ppt", "pptx", "odp", "key", "epub", "mobi", "azw3", "djvu", "tex"]),
        FileType(id: "Text and code", endings: ["txt", "md", "org", "log", "json", "yaml", "yml", "toml", "xml", "html", "css", "js", "ts", "tsx", "jsx", "py", "rb", "rs", "go", "c", "h", "cpp", "hpp", "java", "kt", "swift", "sh", "fish", "lua", "sql", "odin", "zig", "ipynb"]),
        FileType(id: "Images", endings: ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp", "svg", "avif", "psd", "ai", "raw", "dng", "cr2", "nef", "arw", "blend", "ico"]),
        FileType(id: "Audio and video", endings: ["mp3", "m4a", "flac", "wav", "aiff", "ogg", "opus", "mp4", "m4v", "mov", "mkv", "avi", "webm"]),
        FileType(id: "Archives", endings: ["zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "dmg", "iso", "pkg"]),
        FileType(id: "Scripts", endings: ["scpt", "applescript", "workflow", "shortcut", "command"])]
}

/// What the index holds. `endings` nil means files of every type.
struct Scope: Equatable { var roots: [String], leftOut: Set<String>, endings: Set<String>? }

/// The names of all folders below the chosen ones, and of the files of the chosen types in them, kept in memory and up to date.
final class FolderIndex {
    private let queue = DispatchQueue(label: "folders", qos: .utility)
    private struct Inside: Equatable { var folders: [String] = [], files: [String] = [] }
    private var tree: [String: Inside] = [:]      // what is indexed directly in each folder
    private var scope = Scope(roots: [], leftOut: [], endings: [])
    private var roots: [String] = []
    private var stream: FSEventStreamRef?
    private let publish: (_ folders: [Item], _ files: [Item]) -> Void
    private static let home = NSHomeDirectory()
    /// macOS asks before an app reads these, and the read waits for the answer. So they come last.
    private static let asks = ["Desktop", "Documents", "Downloads"].map { "\(home)/\($0)" }
    private static let packages: Set<String> = ["app", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "bundle", "framework", "xcodeproj",
        "xcworkspace", "playground", "rtfd", "pages", "numbers", "key", "band", "logicx", "sparsebundle", "plugin", "appex", "xcassets", "lproj", "alfredpreferences"]

    init(publish: @escaping ([Item], [Item]) -> Void) { self.publish = publish }

    func start(_ new: Scope) {
        queue.async { [self] in
            scope = new
            let folders = new.roots.filter { !new.leftOut.contains($0) }
            if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) }
            stream = nil; tree = [:]
            roots = folders.filter { f in !folders.contains { f != $0 && f.hasPrefix($0 + "/") } }
            guard !roots.isEmpty else { send(); return }
            watch()
            for r in roots { walk(r, skipping: Set(Self.asks)) }
            send()
            for a in Self.asks where !roots.contains(a) && !scope.leftOut.contains(a) && tree[(a as NSString).deletingLastPathComponent] != nil {
                walk(a); send()
            }
        }
    }

    static func isPackage(_ name: String) -> Bool { packages.contains((name as NSString).pathExtension.lowercased()) }

    static func read(_ dir: String) -> [Entry]? {
        guard let d = opendir(dir) else { return nil }
        defer { closedir(d) }
        var out: [Entry] = []
        while let e = readdir(d) {
            let name = withUnsafePointer(to: &e.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(e.pointee.d_namlen) + 1) { String(cString: $0) } }
            if name == "." || name == ".." { continue }
            out.append(Entry(name: name, isFolder: e.pointee.d_type == DT_DIR))
        }
        return out
    }

    /// What in `dir` is worth finding. Not what is hidden, inside packages, or made by programs for themselves: caches, builds, dependencies, git's storage.
    private func useful(in dir: String) -> Inside {
        guard let all = Self.read(dir) else { return Inside() }
        let names = Set(all.map(\.name))
        if names.contains("CACHEDIR.TAG") || names.contains("pyvenv.cfg") || names.isSuperset(of: ["HEAD", "objects", "refs"]) { return Inside() }
        var out = Inside()
        for e in all where !e.name.hasPrefix(".") {
            if !e.isFolder || Self.isPackage(e.name) {
                if e.name.hasSuffix(".app") { continue }        // found as an app
                if let wanted = scope.endings, !wanted.contains((e.name as NSString).pathExtension.lowercased()) { continue }
                out.files.append(e.name)
            } else {
                if e.name == "node_modules" || e.name == "__pycache__" || (e.name == "target" && names.contains("Cargo.toml")) { continue }
                if (dir == Self.home && e.name == "Library") || (dir == Self.home + "/go" && e.name == "pkg") || scope.leftOut.contains(dir + "/" + e.name) { continue }
                out.folders.append(e.name)
            }
        }
        out.folders.sort(); out.files.sort()        // so that two reads can be compared
        return out
    }

    private func walk(_ top: String, skipping: Set<String> = []) {
        var todo = [top]
        while let dir = todo.popLast() {
            let inside = useful(in: dir)
            tree[dir] = inside
            for n in inside.folders where !skipping.contains(dir + "/" + n) { todo.append(dir + "/" + n) }
        }
    }
    private func forget(_ dir: String) {
        for n in tree.removeValue(forKey: dir)?.folders ?? [] { forget(dir + "/" + n) }
    }

    private func send() {
        var folders: [Item] = [], files: [Item] = []
        for (dir, inside) in tree {
            let parent = tilde(dir), down = -min((dir.utf8.lazy.filter { $0 == 47 }.count - 2) * 8, 80)
            for n in inside.folders {
                let p = dir + "/" + n
                folders.append(Item(.folders, id: p, title: n, subtitle: parent, icon: .file(p), path: p, weight: down, isFolder: true))
            }
            for n in inside.files {
                let p = dir + "/" + n
                files.append(Item(.files, id: p, title: n, subtitle: parent, icon: .file(p), path: p, weight: down))
            }
        }
        func order(_ a: Item, _ b: Item) -> Bool { a.weight != b.weight ? a.weight > b.weight : a.id < b.id }
        publish(folders.sorted(by: order), files.sorted(by: order))
    }

    /// macOS says which folders changed. Only those are read again.
    private func watch() {
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let changed: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            let me = Unmanaged<FolderIndex>.fromOpaque(info!).takeUnretainedValue()
            let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            me.update(list, everything: (0..<count).contains { flags[$0] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 })
        }
        guard let s = FSEventStreamCreate(nil, changed, &ctx, roots as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.5,
                                          UInt32(kFSEventStreamCreateFlagUseCFTypes)) else { return }
        FSEventStreamSetExclusionPaths(s, ["\(Self.home)/Library"] as CFArray)
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }
    private func update(_ paths: [String], everything: Bool) {
        if everything { start(scope); return }
        var different = false
        for p in Set(paths) {
            let dir = p.hasSuffix("/") && p.count > 1 ? String(p.dropLast()) : p
            guard let old = tree[dir] else { continue }     // not one that is indexed
            let new = useful(in: dir)
            if old == new { continue }
            different = true
            for n in Set(old.folders).subtracting(new.folders) { forget(dir + "/" + n) }
            tree[dir] = new
            for n in Set(new.folders).subtracting(old.folders) { walk(dir + "/" + n) }
        }
        if different { send() }
    }
}

/// Browsing: a query that begins with / or ~ is a folder and the start of a name in it.
enum Browse {
    static func split(_ query: String) -> (dir: String, filter: String)? {
        guard query.hasPrefix("/") || query == "~" || query.hasPrefix("~/") else { return nil }
        let q = query == "~" ? "~/" : query, slash = q.lastIndex(of: "/")!
        var dir = (String(q[...slash]) as NSString).expandingTildeInPath
        while dir.count > 1 && dir.hasSuffix("/") { dir.removeLast() }
        return (dir, String(q[q.index(after: slash)...]))
    }
    /// The query that shows a folder.
    static func query(_ dir: String) -> String { let t = tilde(dir); return t.hasSuffix("/") ? t : t + "/" }

    static func items(_ dir: String, filter: String) -> [Item]? {
        guard let all = FolderIndex.read(dir) else { return nil }
        let base = dir == "/" ? "/" : dir + "/"
        let shown = all.filter { filter.hasPrefix(".") || !$0.name.hasPrefix(".") }.map { e -> Item in
            var inside = e.isFolder && !FolderIndex.isPackage(e.name)
            if !e.isFolder, (try? FileManager.default.destinationOfSymbolicLink(atPath: base + e.name)) != nil {
                var d: ObjCBool = false
                inside = FileManager.default.fileExists(atPath: base + e.name, isDirectory: &d) && d.boolValue
            }
            return Item(e.isFolder || inside ? .folders : .files, id: base + e.name, title: e.name, subtitle: tilde(dir), words: "", icon: .file(base + e.name), path: base + e.name, isFolder: inside)
        }
        let sorted = shown.sorted { $0.isFolder != $1.isFolder ? $0.isFolder : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        if filter.isEmpty { return sorted }
        let q = Matcher.Query(filter)
        return sorted.enumerated().compactMap { i, x in Matcher.score(q, x).map { ($0 + (x.isFolder ? 20 : 0), i, x) } }
            .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 < $1.1 }.map(\.2)
    }
}
