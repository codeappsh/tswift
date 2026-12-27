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
    /// Holds the nodes that no file has, and the list of files.
    private let memory: ProgramMemory

    init(options: CompilerOptions, files: [ProgramFile], copies: [String: ProgramFile], diagnostics: [Diagnostic], memory: ProgramMemory) {
        self.options = options
        self.files = files
        self.diagnostics = diagnostics
        self.memory = memory
        let nodes = files.map { $0.source.node.asSourceFile }
        sourceFiles = memory.use { Slice(nodes) }
        byNode = Dictionary(uniqueKeysWithValues: zip(nodes, files))
        let copies = copies.map { (Text($0), $1.source.node.asSourceFile) }
        byName = Dictionary(nodes.map { ($0.fileName, $0) } + copies, uniquingKeysWith: { first, _ in first })
    }

    subscript(_ file: SourceFileNode) -> ProgramFile { byNode[file].unsafelyUnwrapped }

    func isSourceFileDefaultLibrary(_ file: SourceFileNode) -> Bool { self[file].isLibrary }
    func fileExists(_ name: Text) -> Bool { byName[name] != nil }
    func getSourceFileForResolvedModule(_ module: ResolvedModule?) -> SourceFileNode { module.flatMap { byName[$0.fileName] } ?? .none }

    func getResolvedModule(_ file: SourceFileNode, _ name: Text, _ mode: ModuleKind) -> ResolvedModule? {
        self[file].modules[ProgramFile.ResolutionKey(name: name, mode: mode)]
    }

    private func format(_ file: SourceFileNode) -> ModuleFormat { self[file].format(options) }

    func getEmitModuleFormatOfFile(_ file: SourceFileNode) -> ModuleKind { format(file).emitted }
    func getImpliedNodeFormatForEmit(_ file: SourceFileNode) -> ModuleKind { format(file).impliedForEmit }
    func getEmitSyntaxForUsageLocation(_ file: SourceFileNode, _ usage: Node) -> ModuleKind { format(file).emittedSyntax(at: usage) }
    func getModeForUsageLocation(_ file: SourceFileNode, _ usage: Node) -> ModuleKind { format(file).resolutionMode(at: usage) }
    func getDefaultResolutionModeForFile(_ file: SourceFileNode) -> ModuleKind { format(file).defaultResolutionMode }

    func getSourceFileMetaData(_ file: SourceFileNode) -> SourceFileMetaData { self[file].metaData }
    func getJSXRuntimeImportSpecifier(_ file: SourceFileNode) -> Node { self[file].jsxRuntimeImport }
    func getImportHelpersImportSpecifier(_ file: SourceFileNode) -> Node { self[file].importHelpersImport }
}
