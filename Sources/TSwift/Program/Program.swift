import Synchronization

/// The files being checked, how they refer to each other, and the options.
final class Program: @unchecked Sendable {
    let options: CompilerOptions
    let sourceFiles: Slice<SourceFileNode>
    /// In the order they are checked: the standard library, then every file after what it refers to.
    let files: [ProgramFile]
    /// Problems with the program itself, such as files that are missing.
    let diagnostics: [Diagnostic]
    private let byNode: [SourceFileNode: ProgramFile]
    private let byName: [Text: SourceFileNode]
    /// The paths of files that others stand for.
    let copies: PathMap<ProgramFile>
    /// Files that were loaded and then left out, because another copy of their package stands for them.
    var unusedFiles: [ProgramFile] = []
    /// Where packages come from, if an earlier run left them.
    var savedPackages: SavedProgram?
    let resolver: ModuleResolver
    let references: ProjectReferences?
    private let links = Mutex<LinkedFolders?>(nil)
    let namesFromOptions = NamesFromOptions()
    /// Holds the nodes that no file has, and the list of files.
    let memory: ProgramMemory

    init(options: CompilerOptions, files: [ProgramFile], copies: PathMap<ProgramFile>, diagnostics: [Diagnostic],
         resolver: ModuleResolver, memory: ProgramMemory, references: ProjectReferences? = nil) {
        self.options = options
        self.files = files
        self.diagnostics = diagnostics
        self.resolver = resolver
        self.references = references
        self.memory = memory
        self.copies = copies
        let nodes = files.map { $0.source.node.asSourceFile }
        sourceFiles = memory.use { Slice(nodes) }
        byNode = Dictionary(uniqueKeysWithValues: zip(nodes, files))
        let copiesByName = copies.map { (Text($0.path), $1.source.node.asSourceFile) }
        byName = Dictionary(nodes.map { ($0.fileName, $0) } + copiesByName, uniquingKeysWith: { first, _ in first })
    }

    subscript(_ file: SourceFileNode) -> ProgramFile { byNode[file].unsafelyUnwrapped }

    /// Which of the files stands for each path.
    var numbers: PathMap<Int> {
        var numbers: PathMap<Int> = [:]
        numbers.reserveCapacity(files.count + copies.count)
        for (number, file) in files.enumerated() { numbers[file.path] = number }
        for (key, file) in copies { numbers[key] = numbers[file.path] }
        return numbers
    }

    func isSourceFileDefaultLibrary(_ file: SourceFileNode) -> Bool { self[file].isLibrary }
    func file(at path: String) -> ProgramFile? { byName[Text(path)].map { self[$0] } }
    func fileExists(_ name: Text) -> Bool { byName[name] != nil || resolver.fileSystem.fileExists(name.string) }
    func getSourceFileForResolvedModule(_ module: ResolvedModule?) -> SourceFileNode {
        guard let module else { return .none }
        if let output = references?.output(of: module.fileName.string) { return byName[Text(output)] ?? .none }
        return byName[module.fileName] ?? .none
    }

    func getResolvedModule(_ file: SourceFileNode, _ name: Text, _ mode: ModuleKind) -> ResolvedModule? {
        self[file].module(for: ProgramFile.ResolutionKey(name: name, mode: mode))
    }

    // MARK: For the paths in imports

    var linkedFolders: LinkedFolders {
        links.withLock { links in
            if let links { return links }
            let found = LinkedFolders(files, resolver)
            links = found
            return found
        }
    }

    var outputPaths: OutputPaths { OutputPaths(options, files, directory: resolver.directory) }

    /// Where else the package of a file is installed.
    func copies(of path: String) -> [String] { copies.filter { $1.path == path }.map(\.key.path) }

    // MARK: Module formats

    private func format(_ file: SourceFileNode) -> ModuleFormat { self[file].format(options(for: self[file])) }

    /// What was built from another project follows the options of that one.
    private func options(for file: ProgramFile) -> CompilerOptions { references?.origin(of: file.path)?.project.options ?? options }

    func getEmitModuleFormatOfFile(_ file: SourceFileNode) -> ModuleKind { format(file).emitted }
    func getImpliedNodeFormatForEmit(_ file: SourceFileNode) -> ModuleKind { format(file).impliedForEmit }
    func getEmitSyntaxForUsageLocation(_ file: SourceFileNode, _ usage: Node) -> ModuleKind { format(file).emittedSyntax(at: usage) }
    func getModeForUsageLocation(_ file: SourceFileNode, _ usage: Node) -> ModuleKind { format(file).resolutionMode(at: usage) }
    func getDefaultResolutionModeForFile(_ file: SourceFileNode) -> ModuleKind { format(file).defaultResolutionMode }

    func getSourceFileMetaData(_ file: SourceFileNode) -> SourceFileMetaData { self[file].metaData }
    func getJSXRuntimeImportSpecifier(_ file: SourceFileNode) -> Node { self[file].jsxRuntimeImport }
    func getImportHelpersImportSpecifier(_ file: SourceFileNode) -> Node { self[file].importHelpersImport }
}
