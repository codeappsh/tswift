/// Paths that go into a file while it is being edited, where the shortest one that works is best.
extension ImportPathWriter {
    /// Nothing if only a path into `node_modules` would lead there.
    func editingPath(to path: String) -> String? {
        let places = places(of: path).map(\.path)
        if let existing = existingImport(of: places) { return existing }
        var (packageName, relative): (String?, String?)
        for place in places {
            if Path.isInPackages(place), let name = self.packageName(of: place), !Path.isInPackages(name) { packageName = packageName ?? name }
            let local = shortestPath(to: place)
            if Path.isInPackages(local) { continue }
            if !Path.isRelative(local), !Path.isAbsolute(local) { return local }
            relative = relative ?? local
        }
        return packageName ?? relative
    }

    private func shortestPath(to path: String) -> String {
        let relative = relativePath(to: path)
        guard let other = pathFromPackageImports(to: path) ?? pathFromOptions(to: path) else { return relative }
        return other.hasPrefix("..") || Self.depth(relative) < Self.depth(other) ? relative : other
    }

    private static func depth(_ path: String) -> Int { Path.partCount(path) - (path.hasPrefix("./") ? 1 : 0) }

    /// The name to import a file of a package by, with the ending that the importing file uses.
    func name(of entry: PackageEntryPoint, _ ending: ImportEnding) -> String {
        if entry.ending == .fixed { return entry.name }
        let fileExtension = Text(entry.name).knownExtension
        let isDeclaration = Text(entry.name).isDeclarationFile
        let isSource = [FileExtension.ts, FileExtension.tsx, FileExtension.mts, FileExtension.cts].contains(fileExtension)
        guard isDeclaration || isSource else { return entry.name }
        let bare = String(entry.name.dropLast(fileExtension.count))
        if ending == .typeScript, isSource { return entry.name }
        let canDrop = entry.ending == .free && (isSource || fileExtension == FileExtension.dts)
        guard canDrop, ending == .minimal || ending == .index else { return bare + javaScriptExtension(for: entry.name) }
        return ending == .minimal && bare.hasSuffix("/index") ? String(bare.dropLast(6)) : bare
    }
}
