/// The search for the file of one module name.
///
/// Its steps return nothing if the search is to go on, and a result without a path if it is to stop there.
struct ModuleSearch {
    /// The kinds of files that will do.
    struct Kinds: OptionSet {
        let rawValue: UInt8
        static let typeScript = Kinds(rawValue: 1), javaScript = Kinds(rawValue: 2)
        static let declaration = Kinds(rawValue: 4), json = Kinds(rawValue: 8)
        /// What has types. Looked for everywhere before anything else.
        static let typed: Kinds = [.typeScript, .declaration]
    }

    /// The parts of `package.json` that are followed.
    struct Features: OptionSet {
        let rawValue: UInt8
        static let imports = Features(rawValue: 1), selfName = Features(rawValue: 2), exports = Features(rawValue: 4)
        /// Whether names in `imports` may start with `#/`.
        static let rootImports = Features(rawValue: 8)
        static let node16: Features = [.imports, .selfName, .exports]
        static let all: Features = [.node16, .rootImports]
    }

    struct Found {
        var path = ""
        var fileExtension = ""
        var package = PackageID()
        /// The path before following symbolic links, if there were any.
        var linkPath = ""
        /// Whether the name itself has the extension of a TypeScript file.
        var usesTSExtension = false

        /// Nothing, and nothing else is to be tried.
        static let nothing = Found()
        var isResolved: Bool { !path.isEmpty }
    }

    let resolver: ModuleResolver
    var name: String
    /// The folder of the file with the import.
    var directory: String
    var kinds: Kinds
    var features: Features = []
    var conditions: [String] = []
    /// ES modules have to write out extensions and `index.js`.
    var isESModule = false
    var isForConfiguration = false
    /// Whether the extension of what is looked for comes from a configuration file, not from the import.
    var hasConfiguredExtension = false
    var passedPackage = false
    var problems: [ResolutionProblem] = []

    var options: CompilerOptions { resolver.options }
    var fileSystem: any FileSystem { resolver.fileSystem }
    var isRelative: Bool { Self.isRelative(name) }

    static func isRelative(_ name: String) -> Bool {
        name == "." || name == ".." || name.hasPrefix("./") || name.hasPrefix("../") || name.hasPrefix("/")
    }

    init(_ name: String, in directory: String, mode: ModuleKind, forTypes: Bool, _ resolver: ModuleResolver) {
        (self.name, self.directory, self.resolver) = (name, directory, resolver)
        let options = resolver.options
        if forTypes {
            kinds = .declaration
        } else {
            kinds = options.noDtsResolution.isTrue ? [.typeScript, .javaScript] : [.typeScript, .javaScript, .declaration]
            if options.getResolveJsonModule() { kinds.insert(.json) }
        }
        switch options.getModuleResolutionKind() {
        case .node16: (features, isESModule) = (.node16, mode == .esNext)
        case .nodeNext: (features, isESModule) = (.all, mode == .esNext)
        default: features = Self.bundlerFeatures(options)
        }
        conditions = resolver.conditions(for: mode)
    }

    private static func bundlerFeatures(_ options: CompilerOptions) -> Features {
        var features = Features.all
        if options.resolvePackageJsonExports == .false { features.remove(.exports) }
        if options.resolvePackageJsonImports == .false { features.remove(.imports) }
        return features
    }

    // MARK: Modules

    mutating func findModule() -> ResolvedModule {
        var module = findModuleOnce()
        guard passedPackage, !isForConfiguration, features.contains(.exports), !kinds.isDisjoint(with: .typed), !isRelative,
              module.isResolved, module.isExternalLibrary, !Kinds.typed.include(module.fileExtension.string),
              conditions.contains("import") else { return module }
        // There may be types that the package does not export, which is worth telling about.
        features.remove(.exports)
        kinds.formIntersection(.typed)
        let saved = problems
        let other = findModuleOnce()
        if other.isResolved, other.isExternalLibrary { module.alternateResult = other.fileName }
        problems = saved
        return module
    }

    private mutating func findModuleOnce() -> ResolvedModule {
        if let found = searchConfiguredPlaces() { return followingLinks(found) }
        if isRelative {
            let found = search(Candidate(relative: name, in: directory), kinds)
            return module(found, isExternal: found?.path.contains("/node_modules/") == true)
        }
        if features.contains(.imports), name.hasPrefix("#"), let found = searchImports() { return followingLinks(found) }
        if features.contains(.selfName), let found = searchOwnPackage() { return followingLinks(found) }
        // Something like `node:fs`.
        if name.utf8.contains(UInt8(ascii: ":")) { return module(nil, isExternal: false) }
        if let found = searchPackages() ?? (kinds.contains(.declaration) ? searchTypeRoots() : nil) { return followingLinks(found) }
        return module(nil, isExternal: false)
    }

    private func followingLinks(_ found: Found) -> ResolvedModule {
        var found = found
        let isExternal = found.path.contains("/node_modules/")
        if isExternal, found.linkPath.isEmpty, !options.preserveSymlinks.isTrue, !isRelative { follow(&found) }
        return module(found, isExternal: isExternal)
    }

    private func follow(_ found: inout Found) {
        let path = fileSystem.realPath(found.path)
        // A path that is only written differently is no link.
        if path == found.path || path.lowercased() == found.path.lowercased() { return }
        (found.linkPath, found.path) = (found.path, path)
    }

    private func module(_ found: Found?, isExternal: Bool) -> ResolvedModule {
        var module = ResolvedModule()
        module.problems = problems
        guard let found else { return module }
        module.fileName = Text(found.path)
        module.linkName = Text(found.linkPath)
        module.fileExtension = Text(found.fileExtension)
        module.isExternalLibrary = isExternal
        module.usesTSExtension = found.usesTSExtension
        module.packageName = Text(found.package.name)
        module.package = found.package
        return module
    }

    // MARK: Packages with types

    /// Finds what `/// <reference types="…" />` or the `types` option names.
    mutating func findTypes(isAutomatic: Bool) -> ResolvedModule {
        let (roots, areConfigured) = resolver.typeRoots
        for root in roots where fileSystem.directoryExists(root) {
            if let found = search(typeRoot: root, forFiles: areConfigured) { return types(found) }
        }
        if areConfigured, isAutomatic { return types(nil) }
        return types(isRelative ? search(Candidate(relative: name, in: directory), .declaration) : searchPackages())
    }

    private func types(_ found: Found?) -> ResolvedModule {
        guard var found, found.isResolved else { return module(nil, isExternal: false) }
        let isExternal = found.path.contains("/node_modules/")
        if !options.preserveSymlinks.isTrue { follow(&found) }
        return module(found, isExternal: isExternal)
    }

    /// The folders of the `typeRoots` option also serve for imports.
    private mutating func searchTypeRoots() -> Found? {
        let (roots, areConfigured) = resolver.typeRoots
        guard areConfigured else { return nil }
        for root in roots where fileSystem.directoryExists(root) {
            if let found = search(typeRoot: root, forFiles: true) { return found }
        }
        return nil
    }

    private mutating func search(typeRoot root: String, forFiles: Bool) -> Found? {
        let candidate = Candidate(root.hasSuffix("/node_modules/@types") ? PackageName.mangled(name) : name, in: root)
        if forFiles, !candidate.isDirectory, var found = searchFile(candidate, .declaration) {
            identifyPackage(of: &found)
            return found
        }
        return searchDirectory(candidate, .declaration)
    }
}

/// Something that is wrong with how a program is set up, and shows when looking for a module.
struct ResolutionProblem: Hashable, @unchecked Sendable {
    let message: Message
    let arguments: [String]

    static func == (a: Self, b: Self) -> Bool { a.message.code == b.message.code && a.arguments == b.arguments }
    func hash(into hasher: inout Hasher) { hasher.combine(arguments) }
}

extension ModuleSearch.Kinds {
    func include(_ fileExtension: String) -> Bool {
        switch fileExtension {
        case ".js", ".jsx", ".mjs", ".cjs": contains(.javaScript)
        case ".ts", ".tsx", ".mts", ".cts": contains(.typeScript)
        case ".d.ts", ".d.mts", ".d.cts": contains(.declaration)
        case ".json": contains(.json)
        default: false
        }
    }
}
