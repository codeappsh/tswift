import Synchronization

/// Finds the files that module names refer to. Used by several threads.
final class ModuleResolver: @unchecked Sendable {
    private struct Key: Hashable {
        let name: Text
        let directory: Text
        let mode: Int32
        var isAutomatic = false

        func hash(into hasher: inout Hasher) { hasher.combine(fastHash) }
        func _rawHashValue(seed: Int) -> Int { Int(truncatingIfNeeded: fastHash) ^ seed }
        private var fastHash: UInt64 { TextHash.mix(UInt64(name.hash) << 32 | UInt64(directory.hash), UInt64(mode.magnitude) ^ 0xe703_7ed1_a0b4_28db) }
    }

    let options: CompilerOptions
    let fileSystem: any FileSystem
    /// Where the program is run, which options are relative to if they do not come from a file.
    let directory: String
    let packages: PackageInfoCache
    /// The folders with packages of types, and whether they come from the options.
    let typeRoots: (paths: [String], areConfigured: Bool)

    private let importConditions: [String]
    private let requireConditions: [String]
    private let modules = Mutex<[Key: ResolvedModule]>([:])
    private let types = Mutex<[Key: ResolvedModule]>([:])

    init(options: CompilerOptions, fileSystem: any FileSystem, directory: String) {
        self.options = options
        self.fileSystem = fileSystem
        self.directory = directory
        packages = PackageInfoCache(fileSystem)
        typeRoots = Self.typeRoots(options, directory)
        let others = (options.noDtsResolution.isTrue ? [] : ["types"])
            + (options.getModuleResolutionKind() == .bundler ? [] : ["node"]) + options.customConditions.map(\.string)
        importConditions = ["import"] + others
        requireConditions = ["require"] + others
    }

    /// An option may have a path that is relative to the folder of the program.
    func absolute(_ path: Text) -> String { Path.join(directory, path.string) }

    var pathsDirectory: String { options.pathsBasePath.isEmpty ? directory : options.pathsBasePath.string }

    func conditions(for mode: ModuleKind) -> [String] {
        mode == .esNext || mode == .none && options.getModuleResolutionKind() == .bundler ? importConditions : requireConditions
    }

    func resolveModule(_ name: String, from file: String, mode: ModuleKind) -> ResolvedModule {
        resolveModule(Text(name), from: file, mode: mode)
    }

    func resolveModule(_ name: Text, from file: String, mode: ModuleKind) -> ResolvedModule {
        let directory = Path.directory(of: file)
        let key = Key(name: name, directory: Text(directory), mode: Int32(mode.raw))
        if let known = modules.withLock({ $0[key] }) { return known }
        var search = ModuleSearch(name.string, in: directory, mode: mode, forTypes: false, self)
        let module = search.findModule()
        modules.withLock { $0[key] = module }
        return module
    }

    func resolveTypeReference(_ name: String, from file: String, mode: ModuleKind, isAutomatic: Bool = false) -> ResolvedModule {
        let directory = Path.directory(of: file)
        let key = Key(name: Text(name), directory: Text(directory), mode: Int32(mode.raw), isAutomatic: isAutomatic)
        if let known = types.withLock({ $0[key] }) { return known }
        var search = ModuleSearch(name, in: directory, mode: mode, forTypes: true, self)
        let module = search.findTypes(isAutomatic: isAutomatic)
        types.withLock { $0[key] = module }
        return module
    }

    /// Gives back the memory of all answers, for a program that is complete. Whoever still asks gets the same ones.
    func forgetModules() {
        modules.withLock { $0 = [:] }
        types.withLock { $0 = [:] }
    }

    /// The nearest `package.json` above a file.
    func packageScope(of file: String) -> PackageInfo? { packages.scope(of: Path.directory(of: file)) }

    // MARK: Packages of types

    private static func typeRoots(_ options: CompilerOptions, _ directory: String) -> ([String], Bool) {
        if !options.typeRoots.isNone { return (options.typeRoots.map { Path.join(directory, $0.string) }, true) }
        var roots: [String] = []
        var folder = options.configFilePath.isEmpty ? directory : Path.directory(of: options.configFilePath.string)
        while true {
            roots.append(Path.join(folder, "node_modules/@types"))
            let parent = Path.directory(of: folder)
            if parent.isEmpty || parent == folder { return (roots, false) }
            folder = parent
        }
    }

    /// The packages that the `types` option names. A `*` stands for all in the type roots.
    var automaticTypeNames: [String] {
        let names = options.types.map(\.string)
        guard names.contains("*") else { return names }
        let all = typeRoots.paths.filter(fileSystem.directoryExists).flatMap { root in
            fileSystem.entries(in: root).folders.filter { !$0.hasPrefix(".") && packages.info(in: "\(root)/\($0)")?.hasNoTypes != true }
        }
        var seen: Set<String> = []
        return names.flatMap { $0 == "*" ? all : [$0] }.filter { seen.insert($0).inserted }
    }
}
