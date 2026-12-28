import Darwin

/// Where a program's files come from. Paths are absolute, with `/` between their parts.
protocol FileSystem: AnyObject, Sendable {
    func fileExists(_ path: String) -> Bool
    func directoryExists(_ path: String) -> Bool
    func read(_ path: String) -> SourceText?
    /// The names of what is right inside a folder, in order.
    func entries(in path: String) -> FolderEntries
    /// The path without any symbolic links. The same path if there is nothing there.
    func realPath(_ path: String) -> String
    /// Which of these endings makes `stem` the path of a file. The first one, if there are several.
    func firstEnding(_ stem: String, _ endings: [String]) -> Int?
}

extension FileSystem {
    func firstEnding(_ stem: String, _ endings: [String]) -> Int? { endings.firstIndex { fileExists(stem + $0) } }
}

struct FolderEntries: Sendable {
    var files: [String] = []
    var folders: [String] = []
    /// Those of the folders that are links to one elsewhere.
    var links: Set<String> = []
}

/// Files that exist in memory only, in front of the files of another file system.
final class MemoryFileSystem: FileSystem {
    private let files: [String: String]
    /// The folders that hold the files, and the names of the folders in each.
    private let folders: [String: Set<String>]
    /// Where symbolic links lead.
    private let links: [String: String]
    private let fallback: (any FileSystem)?

    init(_ files: [String: String], links: [String: String] = [:], fallback: (any FileSystem)? = nil) {
        self.files = files
        self.links = links
        self.fallback = fallback
        folders = Self.folders(of: Array(files.keys) + Array(links.keys))
    }

    private static func folders(of paths: [String]) -> [String: Set<String>] {
        var folders: [String: Set<String>] = ["/": []]
        for path in paths {
            var parent = ""
            for name in path.split(separator: "/").dropLast() {
                folders[parent.isEmpty ? "/" : parent, default: []].insert(String(name))
                parent += "/\(name)"
                folders[parent, default: []].formUnion([])
            }
        }
        return folders
    }

    func realPath(_ path: String) -> String {
        if links.isEmpty { return path }
        var result = ""
        for part in path.split(separator: "/") {
            result += "/\(part)"
            // A link may lead to another one.
            var steps = 0
            while let target = links[result], steps < 16 { (result, steps) = (target, steps + 1) }
        }
        return result
    }

    func fileExists(_ path: String) -> Bool { files[realPath(path)] != nil || fallback?.fileExists(path) == true }
    func directoryExists(_ path: String) -> Bool { folders[realPath(path)] != nil || fallback?.directoryExists(path) == true }

    func read(_ path: String) -> SourceText? {
        files[realPath(path)].map(SourceText.init) ?? fallback?.read(path)
    }

    func entries(in path: String) -> FolderEntries {
        let path = realPath(path)
        let start = path == "/" ? "/" : path + "/"
        func inside(_ paths: some Sequence<String>) -> [String] {
            paths.filter { $0.hasPrefix(start) && !$0.dropFirst(start.count).contains("/") }.map { String($0.dropFirst(start.count)) }
        }
        let others = fallback?.entries(in: path) ?? FolderEntries()
        let linked = inside(links.keys)
        let linkedFolders = linked.filter { directoryExists(start + $0) }
        let linkedFiles = linked.filter { fileExists(start + $0) }
        return FolderEntries(files: Set(inside(files.keys) + linkedFiles + others.files).sorted(),
                             folders: (folders[path] ?? []).union(linkedFolders + others.folders).sorted(),
                             links: others.links.union(linkedFolders))
    }
}
