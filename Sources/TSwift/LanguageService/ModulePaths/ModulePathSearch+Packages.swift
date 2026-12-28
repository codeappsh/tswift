/// Names that do not start with a dot.
extension ModulePathSearch {
    mutating func searchPackages(_ typed: String) {
        if !options.paths.isEmpty {
            let table = options.paths.entries
            addMapped(table.map { ($0.pattern, $0.targets) }, typed, in: resolver.pathsDirectory, from: .options)
        }
        let typedFolder = Self.folder(of: typed)
        for name in declaredModules where name.hasPrefix(typed) && !name.contains("*") { add(String(name.dropFirst(typedFolder.count)), .package) }
        addTypes(typedFolder)
        let resolution = options.getModuleResolutionKind()
        guard options.needsExtensions || resolution == .bundler else { return }
        // Everything in `node_modules` would include what only other packages need.
        if typedFolder.isEmpty, addDependencies() { return }
        var isPastPackage = false
        for folder in foldersUpwards {
            if !typedFolder.isEmpty, options.resolvePackageJsonExports != .false {
                addPlaces(in: folder, typed, &isPastPackage)
            } else {
                addInstalled(in: folder, typed, &isPastPackage)
            }
        }
    }

    private var foldersUpwards: [String] {
        var folders = [folder]
        while let last = folders.last, last != "/", !last.isEmpty { folders.append(Path.directory(of: last)) }
        return folders.filter { !$0.isEmpty }
    }

    /// The packages that `package.json` files name. False if there are no new ones.
    private mutating func addDependencies() -> Bool {
        var isAny = false
        for folder in foldersUpwards {
            guard let package = resolver.packages.info(in: folder) else { continue }
            for name in package.dependencies + package.developmentDependencies where !name.hasPrefix("@types/") && found[name] == nil {
                add(name, .package)
                isAny = true
            }
        }
        return isAny
    }

    /// Packages in `@types`, which are imported by the name of the package they describe.
    private mutating func addTypes(_ typedFolder: String) {
        let roots = resolver.typeRoots.paths + foldersUpwards.map { Path.join($0, "node_modules/@types") }
        var seen: Set<String> = []
        for root in roots where seen.insert(root).inserted && fileSystem.directoryExists(root) {
            for folder in fileSystem.entries(in: root).folders {
                let name = PackageName.ofTypes("@types/" + folder)
                if !options.types.isEmpty, !options.types.contains(Text(name)) { continue }
                if typedFolder.isEmpty {
                    add(name, .package)
                } else if typedFolder.hasPrefix(name) {
                    let rest = typedFolder.dropFirst(name.count)
                    addFiles(at: String(rest.hasPrefix("/") ? rest.dropFirst() : rest), in: "\(root)/\(folder)")
                }
            }
        }
    }

    // MARK: Inside of packages

    /// What the `node_modules` of a folder has. The nearest `package.json` can also have names of its own that start with `#`.
    private mutating func addInstalled(in folder: String, _ typed: String, _ isPastPackage: inout Bool) {
        addFiles(ofPackageAt: typed, in: Path.join(folder, "node_modules"))
        addOwnNames(in: folder, typed, &isPastPackage)
    }

    private mutating func addOwnNames(in folder: String, _ typed: String, _ isPastPackage: inout Bool) {
        guard options.resolvePackageJsonImports != .false, !isPastPackage, let package = resolver.packages.info(in: folder) else { return }
        isPastPackage = true
        if let imports = package.imports?.members { addMapped(targets(of: imports), typed, in: folder, from: .imports) }
    }

    /// What the `exports` of a package offers, or else its files.
    private mutating func addPlaces(in folder: String, _ typed: String, _ isPastPackage: inout Bool) {
        if typed.hasPrefix("#") { return addOwnNames(in: folder, typed, &isPastPackage) }
        let (name, rest) = PackageName.split(typed)
        let directory = Path.join(folder, "node_modules/\(name)")
        if !name.hasPrefix("@") || name.contains("/"), let exports = resolver.packages.info(in: directory)?.exports {
            if let table = exports.members { addMapped(targets(of: table), rest, in: directory, from: .exports) }
            return
        }
        addInstalled(in: folder, typed, &isPastPackage)
    }

    private mutating func addFiles(ofPackageAt typed: String, in modules: String) {
        let folder = Path.join(modules, Self.folder(of: typed))
        // Another version of the types can be somewhere else in the package.
        if let package = resolver.packages.scope(of: folder), let paths = package.versionPaths, !paths.isEmpty {
            let place = folder == package.directory ? "" : (Path.relative(folder, below: package.directory) ?? "") + "/"
            if addMapped(paths.entries.map { ($0.pattern, $0.targets) }, place, in: package.directory, from: .options) { return }
        }
        addFiles(at: typed, in: modules)
    }

    /// Where the entries of `exports` or `imports` lead under the conditions that hold.
    private func targets(of table: [(name: String, value: JSONValue)]) -> [(String, [String])] {
        let conditions = resolver.conditions(for: mode)
        func target(_ value: JSONValue) -> String? {
            if let path = value.string { return path }
            return value.members?.first { ModuleSearch.holds($0.name, conditions) }.flatMap { target($0.value) }
        }
        return table.compactMap { name, value in
            target(value).map { (name, [name.hasSuffix("/") && $0.hasSuffix("/") ? $0 + "*" : $0]) }
        }
    }
}
