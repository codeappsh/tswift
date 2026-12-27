/// Works out how one file would import another: `./other`, `package/file` or whatever the options allow.
///
/// Only runs when a type has to be named that a file does not import, so clear code matters more than speed here.
struct ImportPathWriter {
    let program: Program
    let importer: SourceFileNode
    /// The kind of import, if it is not the one the importing file has anyway.
    let requestedMode: ModuleKind
    /// Whether the import has to have an extension that Node understands.
    let needsExtension: Bool

    var options: CompilerOptions { program.options }
    var packages: PackageInfoCache { program.resolver.packages }
    var directory: String { Path.directory(of: importer.fileName.string) }
    var mode: ModuleKind { requestedMode == .none ? program.getDefaultResolutionModeForFile(importer) : requestedMode }

    /// In order: what the file imports already, the `paths` option, the name of a package, a relative path.
    func path(to file: SourceFileNode) -> String {
        let places = places(of: file.fileName.string)
        if let existing = existingImport(of: places) { return existing }
        let isInPackages = places.contains { Path.isInPackages($0) }
        var packageName: String?
        var relative: String?
        for place in places {
            let isPlaceInPackages = Path.isInPackages(place)
            let name = isPlaceInPackages ? self.packageName(of: place) : nil
            packageName = packageName ?? name
            guard let local = name == nil ? localPath(to: place) : pathFromOptions(to: place) else { continue }
            if !Path.isRelative(local), !Path.isAbsolute(local), !Path.isInPackages(local) { return local }
            // A relative path past the packages would only work on this computer. Going through
            // `node_modules` instead lets the caller notice that it cannot be published.
            if !isInPackages || isPlaceInPackages { relative = relative ?? local }
        }
        return packageName ?? relative ?? file.fileName.string
    }

    /// An import that is in the file and leads to one of the places.
    private func existingImport(of places: [String]) -> String? {
        for place in places {
            let place = Text(place)
            let existing = importer.imports.first { specifier in
                let mode = program.getModeForUsageLocation(importer, specifier)
                return program.getResolvedModule(importer, specifier.text, mode)?.fileName == place
            }
            guard let existing else { continue }
            let existingMode = program.getModeForUsageLocation(importer, existing)
            if existingMode == mode || existingMode == .none || mode == .none { return existing.text.string }
        }
        return nil
    }

    // MARK: Where a file is

    /// Every path of a file, through links and copies of its package, with the closest to the importing file first.
    private func places(of path: String) -> [String] {
        let targets = [path] + program.copies(of: path)
        let linked = program.linkedFolders.paths(to: targets, from: importer.fileName.string)
        let hidesInternals = !linked.isEmpty || !targets.allSatisfy(Path.isInternal)
        let places = Set(linked + targets.filter { !hidesInternals || !Path.isInternal($0) })
        return places.map { (path: $0, distance: distance(to: $0), depth: $0.utf8.count { $0 == UInt8(ascii: "/") }) }
            .sorted { ($0.distance, $0.depth, $0.path) < ($1.distance, $1.depth, $1.path) }
            .map(\.path)
    }

    /// How many folders one has to go up until the path is below.
    private func distance(to path: String) -> Int {
        var (folder, count) = (directory, 0)
        while folder != "/", !folder.isEmpty, Path.relative(path, below: folder) == nil {
            folder = Path.directory(of: folder)
            count += 1
        }
        return count
    }

    // MARK: Without a package

    private func localPath(to path: String) -> String? {
        let relative = relativePath(to: path)
        guard let other = pathFromPackageImports(to: path) ?? pathFromOptions(to: path) else { return relative }
        return Path.isRelative(other) || !leavesProject(path) ? relative : other
    }

    private func relativePath(to path: String) -> String {
        let endings = endings(for: mode)
        let relative = pathBetweenRoots(to: path) ?? Path.relative(path, from: directory)
        return withEnding(relative, of: path, endings)
    }

    /// The shortest path when the folders of `rootDirs` are taken for one.
    private func pathBetweenRoots(to path: String) -> String? {
        let roots = options.rootDirs.map { program.resolver.absolute($0) }
        func fromRoots(_ path: String) -> [String] { roots.compactMap { path == $0 ? "" : Path.relative(path, below: $0) } }
        let targets = fromRoots(path)
        let candidates = fromRoots(directory).flatMap { source in targets.map { Path.relative("/" + $0, from: "/" + source) } }
        // The first of several that are equally short.
        return candidates.min { Path.partCount($0) < Path.partCount($1) }
    }

    /// Whether the file is part of something else: another project, or another package.
    private func leavesProject(_ path: String) -> Bool {
        let configuration = options.configFilePath.string
        let project = configuration.isEmpty ? program.resolver.directory : Path.directory(of: configuration)
        if Path.contains(project, directory) != Path.contains(project, path) { return true }
        return packages.scope(of: directory)?.directory != packages.scope(of: Path.directory(of: path))?.directory
    }
}
