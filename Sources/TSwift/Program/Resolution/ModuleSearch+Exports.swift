/// The `exports` and `imports` of `package.json`.
extension ModuleSearch {
    /// Imports of the package by its own name, from within.
    mutating func searchOwnPackage() -> Found? {
        guard let package = resolver.packages.scope(of: directory), package.hasExports, let own = package.name else { return nil }
        guard name == own || name.hasPrefix(own + "/") else { return nil }
        let rest = name.dropFirst(own.count + 1)
        let place = rest.isEmpty ? "." : "./" + rest
        if options.getAllowJS(), !Path.isInPackages(directory) { return searchExports(of: package, kinds, place) }
        return searchExports(of: package, kinds.intersection(.typed), place)
            ?? searchExports(of: package, kinds.subtracting(.typed), place)
    }

    /// Names that start with `#`.
    mutating func searchImports() -> Found? {
        if name == "#" || name.hasPrefix("#/") && !features.contains(.rootImports) { return nil }
        guard let package = resolver.packages.scope(of: directory), let imports = package.imports?.members else { return nil }
        return Target(package: package, isImport: true, kinds: kinds).search(name, in: imports, &self)
    }

    mutating func searchExports(of package: PackageInfo, _ kinds: Kinds, _ place: String) -> Found? {
        guard let exports = package.exports, package.hasExports else { return nil }
        let target = Target(package: package, isImport: false, kinds: kinds)
        if place != "." {
            guard let members = exports.members, exports.hasConditions == false else { return nil }
            return target.search(place, in: members, &self)
        }
        switch exports {
        case .string, .array: return target.follow(exports, "", isPattern: false, &self)
        case .object:
            let main = exports.hasConditions == true ? exports : exports["."]
            return main.flatMap { target.follow($0, "", isPattern: false, &self) }
        default: return nil
        }
    }

    /// Whether a condition of `exports` holds, including those for certain versions of TypeScript.
    static func holds(_ condition: String, _ conditions: [String]) -> Bool {
        if condition == "default" || conditions.contains(condition) { return true }
        guard condition.hasPrefix("types@"), conditions.contains("types") else { return false }
        return VersionRange(String(condition.dropFirst(6)))?.contains(VersionRange.typeScript) ?? false
    }

    /// Where an entry of `exports` or `imports` leads.
    private struct Target {
        let package: PackageInfo
        let isImport: Bool
        let kinds: Kinds

        func search(_ name: String, in table: [(name: String, value: JSONValue)], _ search: inout ModuleSearch) -> Found? {
            if !name.hasSuffix("/"), !name.contains("*"), let exact = table.last(where: { $0.name == name }) {
                return follow(exact.value, "", isPattern: false, &search)
            }
            let patterns = table.filter { $0.name.hasSuffix("/") || $0.name.utf8.count { $0 == UInt8(ascii: "*") } == 1 }
            for (key, value) in patterns.sorted(by: { Self.isMoreExact($0.name, $1.name) }) {
                if key.contains("*") {
                    if let star = PathPattern(key)?.match(name) { return follow(value, String(star), isPattern: true, &search) }
                } else if name.hasPrefix(key) {
                    return follow(value, String(name.dropFirst(key.count)), isPattern: false, &search)
                }
            }
            return nil
        }

        /// By the length before the star, then by that of the whole.
        private static func isMoreExact(_ a: String, _ b: String) -> Bool {
            let lengths = [a, b].map { key in key.utf8.firstIndex(of: UInt8(ascii: "*")).map { key.utf8.distance(from: key.startIndex, to: $0) + 1 } }
            let (first, second) = (lengths[0] ?? a.utf8.count, lengths[1] ?? b.utf8.count)
            if first != second { return first > second }
            if lengths[0] == nil || lengths[1] == nil { return lengths[0] != nil }
            return a.utf8.count > b.utf8.count
        }

        /// `rest` is what the star or the end of the entry stands for.
        func follow(_ target: JSONValue, _ rest: String, isPattern: Bool, _ search: inout ModuleSearch) -> Found? {
            switch target {
            case .string(let path): return follow(path: path, rest, isPattern: isPattern, &search)
            case .array(let targets):
                for target in targets { if let found = follow(target, rest, isPattern: isPattern, &search) { return found } }
                return nil
            case .object(let members):
                for (condition, target) in members where ModuleSearch.holds(condition, search.conditions) {
                    if let found = follow(target, rest, isPattern: isPattern, &search) { return found }
                }
                return nil
            case .null: return .nothing
            default: return nil
            }
        }

        private func follow(path: String, _ rest: String, isPattern: Bool, _ search: inout ModuleSearch) -> Found? {
            if !isPattern, !rest.isEmpty, !path.hasSuffix("/") { return nil }
            let place = isPattern ? path.replacing("*", with: rest) : path + rest
            guard path.hasPrefix("./") else {
                return isImport && !path.hasPrefix("../") && !path.hasPrefix("/") ? follow(module: place, &search) : nil
            }
            // Targets have to stay in the package.
            let forbidden: Set<Substring> = ["..", ".", "node_modules"]
            let parts = path.dropFirst(2).split(separator: "/") + rest.split(separator: "/")
            if parts.contains(where: { forbidden.contains($0) }) { return nil }
            let candidate = Candidate(place, in: package.directory)
            let found = search.searchSource(of: candidate, rest, package, isImport: isImport)
                ?? search.searchConfiguredFile(candidate, kinds, pattern: path)
            return found.map { search.identified($0, package) }
        }

        /// `imports` can lead to another package.
        private func follow(module name: String, _ search: inout ModuleSearch) -> Found? {
            let saved = (search.name, search.directory)
            defer { (search.name, search.directory) = saved }
            (search.name, search.directory) = (name, package.directory)
            let module = search.findModule()
            guard module.isResolved else { return nil }
            return Found(path: module.fileName.string, fileExtension: module.fileExtension.string, package: module.package,
                         linkPath: module.linkName.string, usesTSExtension: module.usesTSExtension)
        }
    }

    // MARK: From output to source

    /// The program's own source file for a file it will write, which `exports` names.
    fileprivate mutating func searchSource(of candidate: Candidate, _ entry: String, _ package: PackageInfo, isImport: Bool) -> Found? {
        let outputs = [options.declarationDir, options.outDir].filter { !$0.isEmpty }.map { resolver.absolute($0) }
        let configuration = options.configFilePath.string
        guard !candidate.isDirectory, !isForConfiguration, !outputs.isEmpty, !Path.isInPackages(candidate.path),
              configuration.isEmpty || configuration.hasPrefix(package.directory == "/" ? "/" : package.directory + "/") else { return nil }
        guard !options.rootDir.isEmpty || !configuration.isEmpty else {
            let message: Message = isImport
                ? .the_project_root_is_ambiguous_but_is_required_to_resolve_import_map_entry_0_in_file_1_Supply_the_rootDir_compiler_option_to_disambiguate
                : .the_project_root_is_ambiguous_but_is_required_to_resolve_export_map_entry_0_in_file_1_Supply_the_rootDir_compiler_option_to_disambiguate
            problems.append(ResolutionProblem(message: message, arguments: [entry.isEmpty ? "." : entry, Path.join(package.directory, "package.json")]))
            return .nothing
        }
        let root = options.rootDir.isEmpty ? Path.directory(of: configuration) : resolver.absolute(options.rootDir)
        for output in outputs where candidate.path.hasPrefix(output + "/") {
            let path = Path.join(root, String(candidate.path.dropFirst(output.count + 1)))
            guard let (stem, fileExtension) = Self.splitExtension(path) else { continue }
            for source in Self.sourceExtensions(fileExtension) where kinds.include(source) && fileSystem.fileExists(stem + source) {
                if let found = searchConfiguredFile(Candidate(path: stem + source), kinds) { return found }
            }
        }
        return nil
    }

    /// The extensions of the files that are compiled to one with this extension.
    private static func sourceExtensions(_ fileExtension: String) -> [String] {
        switch fileExtension {
        case ".d.mts", ".mjs", ".mts": [".mts", ".mjs"]
        case ".d.cts", ".cjs", ".cts": [".cts", ".cjs"]
        case ".json": [".json"]
        case ".js", ".d.ts": [".tsx", ".ts", ".jsx", ".js"]
        default: []
        }
    }
}
