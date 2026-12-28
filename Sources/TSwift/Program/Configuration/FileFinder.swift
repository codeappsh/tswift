/// Finds the files of a project by the patterns in its configuration file.
struct FileFinder {
    let fileSystem: any FileSystem
    let directory: String
    let options: CompilerOptions
    let include: [String]
    let exclude: [String]
    let threads: Int

    /// The extensions of files that are the same module, those that count more first.
    private var groups: [[Text]] { SourceFileLookup(options: options, fileSystem: fileSystem).supported }

    /// The files, by the pattern that matched, without those in `literal`.
    func find(except literal: Set<String>) -> [String] {
        let extensions = groups.joined().map(\.string) + (options.getResolveJsonModule() ? [".json"] : [])
        let results = FolderSearch(self, extensions).results(in: bases)
        let jsonPatterns = include.filter { $0.hasSuffix(".json") }.compactMap { GlobPattern($0, in: directory, for: .files) }
        var found: [String] = []
        var known: [String: Bool] = [:]
        var json: [String] = []
        // Most files have a name of their own, and then there is nothing to compare.
        var stems = Set(literal.map(stem))
        for path in results.joined() where !literal.contains(path) && known[path] == nil {
            if path.hasSuffix(".json") {
                // Has to be asked for by a pattern that says so.
                if jsonPatterns.contains(where: { $0.matches(path) }) {
                    json.append(path)
                    known[path] = true
                }
                continue
            }
            if !stems.insert(stem(of: path)).inserted {
                if hasBetterFile(than: path, { literal.contains($0) || known[$0] == true }) { continue }
                for worse in worseFiles(than: path) where known[worse] == true { known[worse] = false }
            }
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

    private func stem(of path: String) -> PathKey {
        let start = path.utf8.lastIndex(of: UInt8(ascii: "/")) ?? path.startIndex
        return PathKey(String(path[..<(path[start...].utf8.firstIndex(of: UInt8(ascii: ".")) ?? path.endIndex)]))
    }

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
}
