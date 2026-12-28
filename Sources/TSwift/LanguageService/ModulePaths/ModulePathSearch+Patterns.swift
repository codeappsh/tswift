/// Names that a table turns into paths: the `paths` option, and `exports` and `imports` of packages.
extension ModulePathSearch {
    enum Table { case options, exports, imports }

    /// Adds what the entries of a table offer after `typed`. True if one of them fits what is typed so far.
    @discardableResult
    mutating func addMapped(_ table: [(name: String, targets: [String])], _ typed: String, in folder: String, from kind: Table) -> Bool {
        var results: [(names: [(String, Kind)], fits: Bool)] = []
        var best: String?
        for entry in table where entry.name != "." && !entry.targets.isEmpty {
            var name = entry.name.hasPrefix("./") ? String(entry.name.dropFirst(2)) : entry.name
            if kind != .options, name.hasSuffix("/") { name += "*" }
            guard let pattern = PathPattern(name) else { continue }
            let fits = pattern.match(typed) != nil
            if fits, best.map({ Self.isMoreExact(name, $0) }) ?? true {
                // What a pattern that fits less well had to offer is out of reach.
                best = name
                results.removeAll { $0.fits }
            }
            if pattern.hasStar, let best, Self.isMoreExact(best, name) { continue }
            results.append((names(from: pattern, entry.targets, typed, in: folder, kind), fits))
        }
        for (name, kind) in results.flatMap(\.names) { add(name, kind) }
        return best != nil
    }

    /// Whether the part before the star is longer.
    private static func isMoreExact(_ a: String, _ b: String) -> Bool {
        func length(_ name: String) -> Int { name.utf8.firstIndex(of: UInt8(ascii: "*"))?.utf16Offset(in: name) ?? name.utf16.count }
        return length(a) > length(b)
    }

    private func names(from pattern: PathPattern, _ targets: [String], _ typed: String, in folder: String, _ kind: Table) -> [(String, Kind)] {
        let typedFolder = Self.folder(of: typed)
        func whole(_ name: Substring, _ kind: Kind) -> [(String, Kind)] {
            guard name.hasPrefix(typed) else { return [] }
            let name = name.hasSuffix("/") ? name.dropLast() : name
            return [(String(name.hasPrefix(typedFolder) ? name.dropFirst(typedFolder.count) : name), kind)]
        }
        if !pattern.hasStar { return whole(pattern.prefix, .file) }
        let isPastPrefix = typed.hasPrefix(pattern.prefix)
        if !isPastPrefix, !pattern.prefix.hasPrefix(typed) { return [] }
        if !isPastPrefix, pattern.prefix.hasSuffix("/"), pattern.suffix.isEmpty { return whole(pattern.prefix, .folder) }
        let rest = isPastPrefix ? String(typed.dropFirst(pattern.prefix.count)) : ""
        let start = typedFolder.hasPrefix(pattern.prefix) ? "" : String(pattern.prefix.dropFirst(typedFolder.count))
        return targets.flatMap { matches($0, rest, in: folder, kind) }.map { name, kind in
            (start + name + (kind == .file ? String(pattern.suffix) : ""), kind)
        }
    }

    // MARK: Files that a target fits

    private func matches(_ target: String, _ typed: String, in folder: String, _ kind: Table) -> [(String, Kind)] {
        guard let pattern = PathPattern(target), pattern.hasStar else { return [] }
        // A target like `lib/base-*` has a part of a name before its star.
        let start = Self.folder(of: String(pattern.prefix))
        let base = String(pattern.prefix.dropFirst(start.count))
        let typedFolder = Self.folder(of: typed)
        let place = Path.join(folder, start + (typedFolder.isEmpty ? "" : base + typedFolder))
        let prefix = typedFolder.isEmpty ? base : ""
        let isPlain = kind != .options && target.hasSuffix("/*")
        return ([place] + (kind == .imports ? sources(of: place) : [])).flatMap { place in
            pattern.suffix.isEmpty ? all(in: place, prefix, isPlain: isPlain) : below(place, prefix, String(pattern.suffix))
        }
    }

    private func all(in folder: String, _ prefix: String, isPlain: Bool) -> [(String, Kind)] {
        guard fileSystem.directoryExists(folder) else { return [] }
        let names = files(in: folder).filter { $0.hasPrefix(prefix) && $0 != prefix }
        return names.map { (name(ofFile: String($0.dropFirst(prefix.count)), isMapped: isPlain), .file) }
            + fileSystem.entries(in: folder).folders.filter { $0 != "node_modules" }.map { ($0, .folder) }
    }

    /// Goes through all folders below, as only those with a file that fits are worth a suggestion.
    private func below(_ folder: String, _ prefix: String, _ suffix: String) -> [(String, Kind)] {
        let suffixes = Self.suffixes(suffix)
        func match(_ path: String) -> Substring? {
            guard path.hasPrefix(prefix), let end = suffixes.first(where: { path.hasSuffix($0) && path.utf8.count > prefix.utf8.count + $0.utf8.count })
            else { return nil }
            return path.dropFirst(prefix.count).dropLast(end.count)
        }
        func contains(_ place: String, _ path: String, depth: Int) -> Bool {
            if files(in: place).contains(where: { match("\(path)/\($0)") != nil }) { return true }
            return depth > 0 && Self.visible(fileSystem.entries(in: place).folders).contains { contains("\(place)/\($0)", "\(path)/\($0)", depth: depth - 1) }
        }
        guard fileSystem.directoryExists(folder) else { return [] }
        let names = files(in: folder).compactMap { match($0) }.map { (name(ofFile: String($0)), Kind.file) }
        let folders = Self.visible(fileSystem.entries(in: folder).folders).filter { $0.hasPrefix(prefix) }
        return names + folders.flatMap { name -> [(String, Kind)] in
            // `*/index.js` has a folder for its star.
            let direct = files(in: "\(folder)/\(name)").compactMap { match("\(name)/\($0)") }.filter { !$0.contains("/") }
            if !direct.isEmpty { return direct.map { (String($0), .file) } }
            return contains("\(folder)/\(name)", name, depth: 8) ? [(String(name.dropFirst(prefix.count)), .folder)] : []
        }
    }

    private static func visible(_ folders: [String]) -> [String] {
        folders.filter { !$0.hasPrefix(".") && $0 != "node_modules" && $0 != "bower_components" && $0 != "jspm_packages" }
    }

    /// The end of a compiled file, and of the files it can come from.
    private static func suffixes(_ suffix: String) -> [String] {
        let known = Text("_" + suffix).knownExtension
        if known.isEmpty { return [suffix] }
        let stem = String(suffix.dropLast(known.count))
        let others: [Text] = switch known {
        case FileExtension.dmts, FileExtension.mts, FileExtension.mjs: [FileExtension.dmts, FileExtension.mts, FileExtension.mjs]
        case FileExtension.dcts, FileExtension.cts, FileExtension.cjs: [FileExtension.dcts, FileExtension.cts, FileExtension.cjs]
        case FileExtension.json: [Text(".d.json.ts")]
        default: [FileExtension.dts, FileExtension.tsx, FileExtension.ts, FileExtension.jsx, FileExtension.js]
        }
        return others.map { stem + $0.string } + [suffix]
    }

    /// The folders with the sources of a folder that the program writes to.
    private func sources(of folder: String) -> [String] {
        let configuration = options.configFilePath.string
        if options.rootDir.isEmpty, configuration.isEmpty { return [] }
        let root = options.rootDir.isEmpty ? Path.directory(of: configuration) : resolver.absolute(options.rootDir)
        return [options.outDir, options.declarationDir].filter { !$0.isEmpty }.compactMap { output in
            let output = resolver.absolute(output)
            return folder == output ? root : Path.relative(folder, below: output).map { Path.join(root, $0) }
        }
    }
}
