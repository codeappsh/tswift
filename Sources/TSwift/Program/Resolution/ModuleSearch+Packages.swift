/// Packages in `node_modules`.
extension ModuleSearch {
    /// Looks for types in all folders upwards first, then for JavaScript.
    mutating func searchPackages() -> Found? {
        for kinds in [kinds.intersection(.typed), kinds.subtracting(.typed)] where !kinds.isEmpty {
            if let found = searchPackages(kinds) { return found }
        }
        return nil
    }

    private mutating func searchPackages(_ kinds: Kinds) -> Found? {
        var directory = directory
        while true {
            if Path.fileName(of: directory) != "node_modules", let found = searchPackages(in: directory, kinds) { return found }
            let parent = Path.directory(of: directory)
            if parent.isEmpty || parent == directory { return nil }
            directory = parent
        }
    }

    private mutating func searchPackages(in directory: String, _ kinds: Kinds) -> Found? {
        let modules = Path.join(directory, "node_modules")
        guard fileSystem.directoryExists(modules) else { return nil }
        if let found = searchPackage(name, in: modules, kinds) { return found }
        let types = modules + "/@types"
        guard kinds.contains(.declaration), fileSystem.directoryExists(types) else { return nil }
        return searchPackage(PackageName.mangled(name), in: types, .declaration)
    }

    private mutating func searchPackage(_ name: String, in modules: String, _ kinds: Kinds) -> Found? {
        let candidate = Candidate(name, in: modules)
        let (packageName, rest) = PackageName.split(name)
        let directory = Path.join(modules, packageName)
        var package = resolver.packages.info(in: candidate.path)
        // There may be a `package.json` further inside, as in `node_modules/foo/bar/package.json`.
        if !rest.isEmpty {
            let root = resolver.packages.info(in: directory)
            if let inner = package, !features.contains(.exports) || root?.exports == nil {
                if let found = searchFile(candidate, kinds) { return found }
                if let found = searchDirectory(candidate.path, kinds, inner) { return identified(found, inner) }
            }
            package = root
        }
        if let package {
            passedPackage = true
            if features.contains(.exports), package.hasExports {
                return searchExports(of: package, kinds, rest.isEmpty ? "." : Self.exportName(rest))
            }
            if !rest.isEmpty, let paths = package.versionPaths,
               let found = search(paths, for: rest, in: directory, kinds, { $0.searchPlace($1, $2, package, isMain: rest.isEmpty) }) {
                return found
            }
        }
        return searchPlace(candidate, kinds, package, isMain: rest.isEmpty)
    }

    /// `./` before a path, without a doubled slash.
    static func exportName(_ rest: String) -> String { rest.hasPrefix("/") ? rest : "./" + rest }

    private mutating func searchPlace(_ candidate: Candidate, _ kinds: Kinds, _ package: PackageInfo?, isMain: Bool) -> Found? {
        if !isMain || !isESModule, let found = searchFile(candidate, kinds) { return identified(found, package) }
        if let found = searchDirectory(candidate.path, kinds, package) { return identified(found, package) }
        // A package without `main` and `exports` still has its index in ES modules.
        guard isMain, isESModule, let package, package.exports?.isNull ?? true else { return nil }
        return searchFile(Candidate("index.js", in: candidate.path), kinds).map { identified($0, package) }
    }

    // MARK: Identity

    /// Finds out which package a file belongs to.
    func identifyPackage(of found: inout Found) {
        guard let directory = PackageName.directory(of: found.path) else { return }
        found.package = identity(resolver.packages.info(in: directory), found.path)
    }

    func identified(_ found: Found, _ package: PackageInfo?) -> Found {
        var found = found
        found.package = identity(package, found.path)
        return found
    }

    private func identity(_ package: PackageInfo?, _ path: String) -> PackageID {
        guard let package, let name = package.name, let version = package.version else { return PackageID() }
        let file = path.hasPrefix(package.directory + "/") ? String(path.dropFirst(package.directory.count + 1)) : ""
        return PackageID(name: name, version: version, file: file, peers: peers(of: package))
    }

    private func peers(of package: PackageInfo) -> String {
        if package.peerDependencies.isEmpty { return "" }
        guard let modules = fileSystem.realPath(package.directory).lastRange(of: "/node_modules/") else { return "" }
        let folder = fileSystem.realPath(package.directory)[..<modules.upperBound]
        return package.peerDependencies.map { name in
            resolver.packages.info(in: "\(folder)\(name)").map { "+\(name)@\($0.version ?? "")" } ?? ""
        }.joined()
    }
}
