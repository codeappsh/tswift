/// Imports by the name of a package.
extension ImportPathWriter {
    private enum Attempt {
        /// The name that `exports` gives to the file.
        case exported(String)
        /// The package has `exports`, and the file is not among them.
        case hidden
        /// The file is what one gets for the name of the folder.
        case main
        case file(String)
    }

    /// Nothing if the importing file cannot reach the package, or the package hides the file.
    func packageName(of path: String) -> String? {
        guard let first = path.firstRange(of: "/node_modules/"), let package = PackageName.directory(of: path) else { return nil }
        let above = first.lowerBound == path.startIndex ? "/" : String(path[..<first.lowerBound])
        guard Path.contains(above, directory) else { return nil }
        let modules = String(path[..<first.upperBound])
        let endings = endings(for: .none)
        guard let target = importedPlace(of: path, in: package, below: modules, endings) else { return nil }
        guard case .place(let place) = target else { return target.name }
        return PackageName.ofTypes(String(place.dropFirst(modules.count)))
    }

    private enum Target {
        case name(String)
        case place(String)

        var name: String? { if case .name(let name) = self { name } else { nil } }
    }

    /// Looks at the folders from the package down to the file, as each may have a `package.json`.
    private func importedPlace(of path: String, in package: String, below modules: String, _ endings: [ImportEnding]) -> Target? {
        guard let relative = Path.relative(path, below: package), !package.hasSuffix("/node_modules") else {
            return .place(withEnding(path, of: path, endings))
        }
        var folder = package
        var file: String?
        for part in relative.split(separator: "/") {
            switch attempt(folder, of: package, String(folder.dropFirst(modules.count)), path, endings) {
            case .exported(let name): return .name(name)
            case .hidden: return nil
            case .main: return .place(folder)
            case .file(let found): file = file ?? found
            }
            folder += "/" + part
        }
        return file.map { .place(withEnding($0, of: $0, endings)) }
    }

    private func attempt(_ folder: String, of package: String, _ name: String, _ path: String, _ endings: [ImportEnding]) -> Attempt {
        guard let info = packages.info(in: folder) else {
            let isIndex = ["index.d.ts", "index.js", "index.ts", "index.tsx"].contains(Path.relative(path, below: package))
            return isIndex ? .main : .file(path)
        }
        if options.resolvePackageJsonExports != .false, let exports = info.exports {
            let conditions = program.resolver.conditions(for: exportMode(of: path))
            let entry = PackageEntry(folder: folder, isImport: false, conditions: conditions, prefersTypeScript: false)
            return self.name(of: path, in: exports, PackageName.ofTypes(name), entry).map { .exported($0) } ?? .hidden
        }
        var file = path
        var isUnreachable = false
        if let table = info.versionPaths {
            let reversed = ReversedPaths(table, in: folder)
            let found = Path.relative(path, below: folder).flatMap { self.name(in: reversed, for: $0, of: path, endings) }
            if let found { file = Path.join(folder, found) } else { isUnreachable = true }
        }
        let main = info.typings ?? info.types ?? info.main ?? "index.js"
        if main.isEmpty || isUnreachable && info.versionPaths?.best(for: main) != nil { return .file(file) }
        return isMain(file, of: folder, main, info) ? .main : .file(file)
    }

    /// Some extensions fix how a file can be imported.
    private func exportMode(of path: String) -> ModuleKind {
        let path = Text(path)
        if path.hasExtension(among: [FileExtension.cjs, FileExtension.cts, FileExtension.dcts]) { return .commonJS }
        return path.hasExtension(among: [FileExtension.mjs, FileExtension.mts, FileExtension.dmts]) ? .esNext : mode
    }

    private func isMain(_ file: String, of folder: String, _ main: String, _ info: PackageInfo) -> Bool {
        let place = Path.join(folder, main)
        let bare = Path.withoutKnownExtension(file)
        if !main.hasSuffix("/"), Path.withoutKnownExtension(place) == bare { return true }
        return info.type != "module" && !Text(file).hasExtension(among: FileExtension.neverOptional)
            && Path.directory(of: file) == place && Path.fileName(of: bare) == "index"
    }
}
