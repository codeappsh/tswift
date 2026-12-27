/// Names from the `exports` and `imports` of a `package.json`, which are read backwards.
struct PackageEntry {
    let folder: String
    let isImport: Bool
    let conditions: [String]
    let prefersTypeScript: Bool
}

extension ImportPathWriter {
    func pathFromPackageImports(to path: String) -> String? {
        guard options.resolvePackageJsonImports != .false, let package = packages.scope(of: directory),
              let imports = package.imports?.members else { return nil }
        let endings = endings(for: mode)
        let prefersTypeScript = endings.firstIndex(of: .typeScript).map { $0 < endings.firstIndex(of: .javaScript) ?? -1 } ?? false
        let entry = PackageEntry(folder: package.directory, isImport: true, conditions: program.resolver.conditions(for: mode),
                                 prefersTypeScript: prefersTypeScript)
        let allowsSlash = [.nodeNext, .bundler].contains(options.getModuleResolutionKind())
        for (name, target) in imports where name.hasPrefix("#") && name != "#" && name != "#/" && (allowsSlash || !name.hasPrefix("#/")) {
            if let found = match(target, name, Kind(name), path, entry) { return found }
        }
        return nil
    }

    func name(of path: String, in exports: JSONValue, _ package: String, _ entry: PackageEntry) -> String? {
        if exports.hasConditions == false {
            for (place, target) in exports.members ?? [] {
                let name = String(Path.join("/" + package, place).dropFirst())
                if let found = match(target, name, Kind(place), path, entry) { return found }
            }
        }
        return match(exports, package, .exact, path, entry)
    }

    /// What a key stands for.
    private enum Kind {
        case exact, folder, pattern

        init(_ key: String) { self = key.hasSuffix("/") ? .folder : key.contains("*") ? .pattern : .exact }
    }

    private func match(_ target: JSONValue, _ name: String, _ kind: Kind, _ path: String, _ entry: PackageEntry) -> String? {
        switch target {
        case .string(let place): return match(place: place, name, kind, path, entry)
        case .array(let targets): return targets.lazy.compactMap { match($0, name, kind, path, entry) }.first
        case .object(let members):
            let allowed = members.lazy.filter { ModuleSearch.holds($0.name, entry.conditions) }
            return allowed.compactMap { match($0.value, name, kind, path, entry) }.first
        default: return nil
        }
    }

    private func match(place: String, _ name: String, _ kind: Kind, _ path: String, _ entry: PackageEntry) -> String? {
        let files = Files(path, entry, self)
        switch kind {
        case .exact:
            let place = place.hasSuffix("/") ? nil : Path.join(entry.folder, place)
            return place != nil && [path, files.compiled, files.output, files.declarations].contains(place) ? name : nil
        case .folder:
            let folder = Path.join(entry.folder, place)
            if let rest = files.inPackage.lazy.compactMap({ Path.relative($0, below: folder) }).first {
                return Path.joined(name, "\(place)/\(rest)")
            }
            if let rest = files.output.flatMap({ Path.relative($0, below: folder) }) { return Path.joined(name, rest) }
            guard let declarations = files.declarations, let rest = Path.relative(declarations, below: folder) else { return nil }
            return Path.joined(name, Path.withoutKnownExtension(rest) + javaScriptExtension(for: declarations))
        case .pattern:
            guard let pattern = PathPattern(Path.join(entry.folder, place)) else { return nil }
            if let star = (files.inPackage + [files.output].compactMap(\.self)).lazy.compactMap({ Self.star(of: pattern, $0) }).first {
                return name.replacingStar(with: star)
            }
            guard let declarations = files.declarations, let star = Self.star(of: pattern, declarations) else { return nil }
            return Path.withoutKnownExtension(name.replacingStar(with: star)) + javaScriptExtension(for: declarations)
        }
    }

    private static func star(of pattern: PathPattern, _ path: String) -> Substring? { pattern.hasStar ? pattern.match(path) : nil }

    /// The files that a target may name to mean the one that is wanted.
    private struct Files {
        /// Next to the source.
        var compiled: String?
        /// Where the options say. Only a package's own files are compiled.
        var output: String?
        var declarations: String?
        /// The ones that are in the package as it is, with the best first.
        var inPackage: [String]

        init(_ path: String, _ entry: PackageEntry, _ writer: ImportPathWriter) {
            let isTypeScript = Text(path).hasExtension(among: FileExtension.typeScript)
            if isTypeScript { compiled = Path.withoutKnownExtension(path) + writer.javaScriptExtension(for: path) }
            if entry.isImport { (output, declarations) = writer.program.outputPaths.files(for: path) }
            let isSource = entry.prefersTypeScript && isTypeScript && !Text(path).isDeclarationFile
            inPackage = (isSource ? [path, compiled] : [compiled, path]).compactMap(\.self)
        }
    }
}
