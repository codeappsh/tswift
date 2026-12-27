/// A file of a program, with what it refers to.
final class ProgramFile {
    struct ResolutionKey: Hashable {
        let name: Text
        let mode: ModuleKind
    }

    /// Another file this one brings in.
    struct Reference {
        let key: PathKey
        /// Which of the files of the program it is. Set when the loader gets to know of it.
        var number = -1
        /// The name of the library file, if it is one.
        var library: String?
        /// Whether a package takes the place of the library file.
        var isReplaced = false
        /// The package that the file is the entry of, if it was found that way.
        var package = PackageID()

        var path: String { key.path }

        init(path: String, library: String? = nil, isReplaced: Bool = false, package: PackageID = PackageID()) {
            (key, self.library, self.isReplaced, self.package) = (PathKey(path), library, isReplaced, package)
        }
    }

    let source: SourceFile
    let metaData: SourceFileMetaData
    let isLibrary: Bool
    /// In the order they have to come before this file.
    var references: [Reference] = []
    var modules: [ResolutionKey: ResolvedModule] = [:]
    var typeReferences: [ResolutionKey: ResolvedModule] = [:]
    /// What it refers to that is not there.
    var diagnostics: [Diagnostic] = []
    /// The import of the JSX runtime that a file has without writing it.
    var jsxRuntimeImport = Node.none
    /// The same for the functions that emitted code calls.
    var importHelpersImport = Node.none

    init(_ source: SourceFile, metaData: SourceFileMetaData, isLibrary: Bool) {
        self.source = source
        self.metaData = metaData
        self.isLibrary = isLibrary
    }

    func format(_ options: CompilerOptions) -> ModuleFormat {
        ModuleFormat(options: options, fileName: source.name, metaData: metaData)
    }
}

extension ProgramFile.ResolutionKey {
    static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.mode.raw == b.mode.raw }
    func hash(into hasher: inout Hasher) { hasher.combine(fastHash) }
    func _rawHashValue(seed: Int) -> Int { Int(truncatingIfNeeded: fastHash) ^ seed }
    private var fastHash: UInt64 { TextHash.mix(UInt64(name.hash) << 8 ^ UInt64(mode.raw), 0xe703_7ed1_a0b4_28db) }
}
