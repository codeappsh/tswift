/// Finds the files of a project by the patterns in its configuration file.
struct FileFinder {
    let fileSystem: any FileSystem
    let directory: String
    let options: CompilerOptions
    let include: [String]
    let exclude: [String]

    /// The extensions of files that are the same module, those that count more first.
    private var groups: [[Text]] { SourceFileLookup(options: options, fileSystem: fileSystem).supported }

    /// The files, by the pattern that matched, without those in `literal`.
    func find(except literal: Set<String>) -> [String] {
        let extensions = groups.joined().map(\.string) + (options.getResolveJsonModule() ? [".json"] : [])
        var search = Search(self, extensions)
        for base in bases { search.visit(base) }
        let jsonPatterns = include.filter { $0.hasSuffix(".json") }.compactMap { GlobPattern($0, in: directory, for: .files) }
        var found: [String] = []
        var known: [String: Bool] = [:]
        var json: [String] = []
        for path in search.results.joined() where !literal.contains(path) && known[path] == nil {
            if path.hasSuffix(".json") {
                // Has to be asked for by a pattern that says so.
                if jsonPatterns.contains(where: { $0.matches(path) }) {
                    json.append(path)
                    known[path] = true
                }
                continue
            }
            if hasBetterFile(than: path, { literal.contains($0) || known[$0] == true }) { continue }
            for worse in worseFiles(than: path) where known[worse] == true { known[worse] = false }
            found.append(path)
            known[path] = true
        }
        return found.filter { known[$0] == true } + json
    }

    /// The folders to go through, none of them inside another.
    private var bases: [String] {
        var bases = [directory]
        for base in include.map({ GlobPattern.base(of: $0, in: directory) }).sorted() {
            if !bases.contains(where: { base == $0 || $0 == "/" || base.hasPrefix($0 + "/") }) { bases.append(base) }
        }
        return bases
    }

    // MARK: Files that differ by extension only

    private func siblings(of path: String) -> (group: [Text], own: Int, stem: String)? {
        let text = Text(path)
        let own = text.typeScriptExtension.isEmpty ? text.knownExtension : text.typeScriptExtension
        guard let group = groups.first(where: { $0.contains(own) }), let index = group.firstIndex(of: own) else { return nil }
        return (group, index, String(path.dropLast(own.count)))
    }

    private func hasBetterFile(than path: String, _ isKnown: (String) -> Bool) -> Bool {
        guard let (group, own, stem) = siblings(of: path) else { return false }
        let isScript = group[own] == FileExtension.js || group[own] == FileExtension.jsx
        // Scripts next to their declarations are both taken, which was once a mistake that is now relied on.
        return group[..<own].contains { isKnown(stem + $0.string) && !($0 == FileExtension.dts && isScript) }
    }

    private func worseFiles(than path: String) -> [String] {
        guard let (group, own, stem) = siblings(of: path) else { return [] }
        return group[(own + 1)...].map { stem + $0.string }
    }

    // MARK: Folders

    private struct Search {
        private let fileSystem: any FileSystem
        private let extensions: [String]
        private let includedFiles: [GlobPattern?]
        private let includedFolders: [GlobPattern]
        private let excluded: [GlobPattern]
        private var visited: Set<String> = []
        /// The files that each pattern was the first to match.
        private(set) var results: [[String]]

        init(_ finder: FileFinder, _ extensions: [String]) {
            fileSystem = finder.fileSystem
            self.extensions = extensions
            includedFiles = finder.include.map { GlobPattern($0, in: finder.directory, for: .files) }
            includedFolders = finder.include.compactMap { GlobPattern($0, in: finder.directory, for: .folders) }
            excluded = finder.exclude.compactMap { GlobPattern($0, in: finder.directory, for: .exclude) }
            results = Array(repeating: [], count: finder.include.count)
        }

        mutating func visit(_ folder: String) {
            // Links may lead back to a folder further up.
            guard visited.insert(fileSystem.realPath(folder)).inserted else { return }
            let start = folder == "/" ? "/" : folder + "/"
            let entries = fileSystem.entries(in: folder)
            for name in entries.files where extensions.contains(where: { name.hasSuffix($0) }) {
                let path = start + name
                if excluded.contains(where: { $0.matches(path) }) { continue }
                if let index = includedFiles.firstIndex(where: { $0?.matches(path) == true }) { results[index].append(path) }
            }
            for name in entries.folders {
                let path = start + name
                if excluded.contains(where: { $0.matches(path) }) { continue }
                if includedFolders.contains(where: { $0.matches(path, isStart: true) }) { visit(path) }
            }
        }
    }
}
