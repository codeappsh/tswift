/// A package that can be imported, and where it is.
struct PackagePlace: Hashable, Sendable {
    let name: String
    /// The folder of the package without links. Nothing if there are only types for it.
    let folder: String?
    /// The folder in `@types`.
    let typesFolder: String?
    /// Whether every file of it counts, and not only the main one.
    let searchesFolder: Bool
}

/// The packages that the files in a folder can import. They have to be installed, and either be listed in a `package.json`
/// or be in use already.
struct PackageScope {
    let places: [PackagePlace]

    init(folder: String, _ used: UsedPackages, _ resolver: ModuleResolver) {
        let folders = Self.ancestors(of: folder)
        var allowed: Set<String>?
        for folder in folders {
            guard let info = resolver.packages.info(in: folder) else { continue }
            allowed = (allowed ?? []).union((info.requiredPackages).map(PackageName.ofTypes))
        }
        allowed?.formUnion(used.names)
        var (places, hidden) = ([PackagePlace](), Set<String>())
        for modules in folders.map({ Path.join($0, "node_modules") }) where resolver.fileSystem.directoryExists(modules) {
            let installed = Self.names(in: modules, resolver.fileSystem)
            for name in (allowed ?? installed).subtracting(hidden).sorted() {
                func real(_ name: String) -> String? {
                    let folder = "\(modules)/\(name)"
                    return resolver.fileSystem.directoryExists(folder) ? resolver.fileSystem.realPath(folder) : nil
                }
                let (folder, types) = (real(name), real("@types/" + PackageName.mangled(name)))
                if folder == nil, types == nil { continue }
                places.append(PackagePlace(name: name, folder: folder, typesFolder: types,
                                           searchesFolder: used.withPaths.contains(name) || Self.known.contains(name)))
            }
            hidden.formUnion(installed)
        }
        self.places = places
    }

    private static func ancestors(of folder: String) -> [String] {
        var folders = [folder]
        while let last = folders.last, last != "/", !last.isEmpty { folders.append(Path.directory(of: last)) }
        return folders
    }

    private static func names(in modules: String, _ fileSystem: any FileSystem) -> Set<String> {
        var names: Set<String> = []
        for name in fileSystem.entries(in: modules).folders where !name.hasPrefix(".") {
            guard name.hasPrefix("@") else {
                names.insert(name)
                continue
            }
            for inner in fileSystem.entries(in: "\(modules)/\(name)").folders { names.insert(PackageName.ofTypes("\(name)/\(inner)")) }
        }
        return names
    }

    /// Packages whose files are usually imported one by one. The list is Microsoft's.
    private static let known: Set<String> = [
        "@material-ui/core", "@material-ui/icons", "@sap/cds", "@testing-library/react-native", "ajv", "asap",
        "async", "aws-sdk", "braintree-web", "core-js", "core-js-pure", "crypto-js", "cypress-mochawesome-reporter",
        "dd-trace", "dumi", "dva", "egg-mock", "electron-log", "es-abstract", "es6-promise", "eslint-config-taro",
        "expo", "expo-router", "flow-remove-types", "gatsby", "glamor", "gluegun", "graphology-indices",
        "graphology-traversal", "graphology-utils", "jest-expo", "lodash", "lodash-es", "moment", "mz", "next",
        "pdfjs-dist", "protobufjs", "react-app-polyfill", "react-dev-utils", "react-devtools-inline", "recast",
        "semver", "stylelint-config-html", "umi", "web3-provider-engine", "webpack",
    ]
}

/// The packages that the project's own files import already.
struct UsedPackages: Equatable {
    private(set) var names: Set<String> = []
    /// Those of which files are imported by their path, without `exports` to say that they can.
    private(set) var withPaths: Set<String> = []

    init(_ program: Program) {
        var unresolved: Set<String> = []
        for file in program.files where !file.isLibrary && !file.isFromPackage && !Path.isInPackages(file.path) {
            for specifier in file.source.imports {
                let name = specifier.text.string
                if name.isEmpty || Path.isRelative(name) || Path.isAbsolute(name) || isSourcePhaseImport(specifier.parent) { continue }
                let mode = file.format(program.options).resolutionMode(at: specifier)
                let module = file.module(for: ProgramFile.ResolutionKey(name: specifier.text, mode: mode))
                if let module, module.isResolved { add(module, name, program.resolver) } else { unresolved.insert(name) }
            }
        }
        names.formUnion(program.options.types.map(\.string).filter { $0 != "*" }.map(PackageName.ofTypes))
        if unresolved.isEmpty { return }
        for file in program.files where file.source.ambientModuleNames.contains(where: unresolved.contains) {
            if let package = PackageName.directory(of: file.path) { names.insert(Self.name(ofFolder: package)) }
        }
    }

    private mutating func add(_ module: ResolvedModule, _ specifier: String, _ resolver: ModuleResolver) {
        guard module.isExternalLibrary else { return }
        let info = resolver.packageScope(of: module.fileName.string)
        let folder = PackageName.directory(of: module.fileName.string).map(Self.name)
        let known = module.packageName.isEmpty ? info?.name : module.packageName.string
        guard let name = (known.map(PackageName.ofTypes)) ?? folder else { return }
        names.insert(name)
        if !PackageName.split(specifier).rest.isEmpty, info?.exports == nil { withPaths.insert(name) }
    }

    private static func name(ofFolder folder: String) -> String {
        PackageName.ofTypes(Path.startOfPackage(folder).map { String(folder[$0...]) } ?? folder)
    }
}
