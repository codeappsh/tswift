/// The files being checked, how they refer to each other, and the options.
final class Program: @unchecked Sendable {
    let options: CompilerOptions
    let sourceFiles: Slice<SourceFileNode>
    /// The files of the standard library.
    let libraryFiles: Set<SourceFileNode>
    /// Per file, what each module name in it refers to.
    let resolutions: [SourceFileNode: [Text: ResolvedModule]]
    private let byName: [Text: SourceFileNode]

    init(options: CompilerOptions, sourceFiles: Slice<SourceFileNode>, libraryFiles: Set<SourceFileNode>,
         resolutions: [SourceFileNode: [Text: ResolvedModule]]) {
        self.options = options
        self.sourceFiles = sourceFiles
        self.libraryFiles = libraryFiles
        self.resolutions = resolutions
        byName = Dictionary(sourceFiles.map { ($0.fileName, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func isSourceFileDefaultLibrary(_ file: SourceFileNode) -> Bool { libraryFiles.contains(file) }
    func fileExists(_ name: Text) -> Bool { byName[name] != nil }
    func getSourceFileForResolvedModule(_ module: ResolvedModule?) -> SourceFileNode { module.flatMap { byName[$0.fileName] } ?? .none }
    func getResolvedModule(_ file: SourceFileNode, _ name: Text, _ mode: ModuleKind) -> ResolvedModule? { resolutions[file]?[name] }

    func getEmitModuleFormatOfFile(_ file: SourceFileNode) -> ModuleKind { options.getEmitModuleKind() }
    func getImpliedNodeFormatForEmit(_ file: SourceFileNode) -> ModuleKind { .none }
    func getEmitSyntaxForUsageLocation(_ file: SourceFileNode, _ usage: Node) -> ModuleKind { .none }
    func getModeForUsageLocation(_ file: SourceFileNode, _ usage: Node) -> ModuleKind { .none }
    func getDefaultResolutionModeForFile(_ file: SourceFileNode) -> ModuleKind { .none }

    func getSourceFileMetaData(_ file: SourceFileNode) -> SourceFileMetaData { SourceFileMetaData() }
    /// The import of the JSX runtime that a file has without writing it.
    func getJSXRuntimeImportSpecifier(_ file: SourceFileNode) -> Node { .none }
    /// The same for the functions that emitted code calls.
    func getImportHelpersImportSpecifier(_ file: SourceFileNode) -> Node { .none }
}
