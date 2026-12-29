/// Finds what can come next in the path of an import: files, folders and packages.
///
/// Only the last part of the path is suggested, and what is typed of that part does not matter.
struct ModulePathSearch {
    enum Kind: Int { case folder, file, package }

    let resolver: ModuleResolver
    let file: ProgramFile
    let mode: ModuleKind
    /// The modules that are declared somewhere, such as `fs` or `*.css`.
    let declaredModules: [String]
    /// The extensions of the files that can be imported.
    let extensions: [String]
    let endings: [SpecifierEnding]

    /// What was found. A name that means several things is shown as the last of them.
    private(set) var found: [String: Kind] = [:]

    var options: CompilerOptions { resolver.options }
    var fileSystem: any FileSystem { resolver.fileSystem }
    var folder: String { Path.directory(of: file.path) }

    init(_ file: ProgramFile, _ resolver: ModuleResolver, mode: ModuleKind, declaredModules: [String]) {
        (self.file, self.resolver, self.mode, self.declaredModules) = (file, resolver, mode, declaredModules)
        let declared = declaredModules.filter { $0.hasPrefix("*.") && !$0.contains("/") }.map { String($0.dropFirst()) }
        let sources = SourceFileLookup(options: resolver.options, fileSystem: resolver.fileSystem).supported.joined().map(\.string)
        extensions = declared + sources + (resolver.options.getResolveJsonModule() ? [".json"] : [])
        endings = SpecifierEnding.allowed(in: file.source, file.format(resolver.options), resolver.options, mode: mode)
    }

    mutating func search(_ typed: String) {
        let isRelative = typed.hasPrefix("./") || typed.hasPrefix("../")
        guard isRelative || options.paths.isEmpty && Path.isAbsolute(typed) else { return searchPackages(typed) }
        for folder in foldersOfRoots { addFiles(at: typed, in: folder, except: file.path) }
    }

    /// The folder of the file, and those that the `rootDirs` option puts in the same place.
    private var foldersOfRoots: [String] {
        let roots = options.rootDirs.isNone ? [] : options.rootDirs.map { resolver.absolute($0) }
        let inRoot = roots.lazy.compactMap { root in folder == root ? "" : Path.relative(folder, below: root) }.first ?? ""
        var folders: [String] = []
        for root in roots.map({ Path.join($0, inRoot) }) + [folder] where !folders.contains(root) { folders.append(root) }
        return folders
    }

    mutating func add(_ name: String, _ kind: Kind) {
        if let known = found[name], known.rawValue >= kind.rawValue { return }
        found[name] = kind
    }

    // MARK: Files

    mutating func addFiles(at typed: String, in folder: String, except own: String? = nil) {
        let folder = Path.join(folder, Self.folder(of: typed))
        guard fileSystem.directoryExists(folder) else { return }
        for name in files(in: folder) where "\(folder)/\(name)" != own { add(self.name(ofFile: name), .file) }
        for name in fileSystem.entries(in: folder).folders where name != "@types" { add(name, .folder) }
    }

    /// The part of a path up to its last slash.
    static func folder(of path: String) -> String {
        path.lastIndex(of: "/").map { String(path[...$0]) } ?? ""
    }

    /// The files in a folder that can be imported.
    func files(in folder: String) -> [String] {
        fileSystem.entries(in: folder).files.filter { name in
            !name.hasPrefix(".") && !name.hasSuffix(".min.js") && extensions.contains { name.hasSuffix($0) && name.utf8.count > $0.utf8.count }
        }
    }

    /// How a file is called in an import. `isMapped` is for names that `package.json` turns into those of files, where
    /// nothing can be left out.
    func name(ofFile name: String, isMapped: Bool = false) -> String {
        if let declared = Self.fileDeclared(by: name) { return declared }
        let ending = isMapped ? endings.first { $0 != .minimal && $0 != .index } : endings.first
        let known = Text(name).knownExtension
        if ending == .tsExtension, known == FileExtension.ts || known == FileExtension.tsx || known == FileExtension.mts || known == FileExtension.cts {
            return name
        }
        let stem = String(name.dropLast(known.count))
        let isOptional = !known.isEmpty && known != FileExtension.json && !FileExtension.neverOptional.contains(known)
        if ending == .minimal || ending == .index, isOptional { return stem }
        let output = options.outputExtension(of: name)
        return output.isEmpty ? name : stem + output.string
    }

    /// `styles.css` for `styles.d.css.ts`.
    private static func fileDeclared(by name: String) -> String? {
        guard name.hasSuffix(".ts"), !name.hasSuffix(".d.ts"), let mark = name.firstRange(of: ".d.") else { return nil }
        return name[..<mark.lowerBound] + "." + name[mark.upperBound...].dropLast(3)
    }
}
