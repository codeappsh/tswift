/// The symbolic links that lead to folders with files of a program, as package managers make them.
struct LinkedFolders: Sendable {
    /// By the real path of the folder.
    private var links: [String: Set<String>] = [:]

    init(_ files: [ProgramFile], _ resolver: ModuleResolver) {
        for file in files {
            for module in [file.modules, file.typeReferences].joined().lazy.map(\.value) where !module.linkName.isEmpty {
                add(module.linkName.string, module.fileName.string)
            }
        }
        // Packages that are only mentioned can still be named.
        let sources = files.filter { !$0.isLibrary && !Path.isInPackages($0.path) && !$0.source.node.asSourceFile.isDeclarationFile }
        for folder in Set(sources.map(\.metaData.packageJsonDirectory)) where !folder.isEmpty {
            for name in resolver.packages.info(in: folder.string)?.dependencies ?? [] { addPackage(name, folder.string, resolver.fileSystem) }
        }
    }

    /// Other paths to the files. Nothing for a file in the same package, which should not import itself by name.
    func paths(to targets: [String], from importer: String) -> [String] {
        guard !links.isEmpty, let first = targets.first else { return [] }
        var paths: [String] = []
        var folder = Path.directory(of: first)
        while true {
            if let links = links[folder] {
                if Path.contains(folder, importer) { return paths }
                for rest in targets.compactMap({ Path.relative($0, below: folder) }) { paths += links.map { "\($0)/\(rest)" } }
            }
            if folder == "/" || folder.isEmpty { return paths }
            folder = Path.directory(of: folder)
        }
    }

    /// Whether some package leads to a file through a link.
    func isInPackage(_ path: String) -> Bool {
        var folder = Path.directory(of: path)
        while folder != "/", !folder.isEmpty {
            if links[folder]?.contains(where: Path.isInPackages) == true { return true }
            folder = Path.directory(of: folder)
        }
        return false
    }

    private mutating func addPackage(_ name: String, _ directory: String, _ fileSystem: any FileSystem) {
        var folder = directory
        while true {
            let link = Path.join(folder, "node_modules/\(name)")
            if fileSystem.directoryExists(link) {
                let real = fileSystem.realPath(link)
                if real != link { add(link + "/package.json", real + "/package.json") }
                return
            }
            if folder == "/" || folder.isEmpty { return }
            folder = Path.directory(of: folder)
        }
    }

    /// Finds the folder that is linked by going up from a file while the names are the same.
    private mutating func add(_ link: String, _ real: String) {
        var (folder, realFolder) = (link, real)
        while Path.fileName(of: folder) == Path.fileName(of: realFolder) {
            let (parent, realParent) = (Path.directory(of: folder), Path.directory(of: realFolder))
            if parent == "/" || realParent == "/" || Self.holdsPackages(parent) || Self.holdsPackages(realParent) { break }
            (folder, realFolder) = (parent, realParent)
        }
        if folder != link, !Path.isInternal(folder) { links[realFolder, default: []].insert(folder) }
    }

    private static func holdsPackages(_ folder: String) -> Bool {
        let name = Path.fileName(of: folder)
        return name == "node_modules" || name.hasPrefix("@")
    }
}
