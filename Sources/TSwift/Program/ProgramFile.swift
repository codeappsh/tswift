/// A file of a program, with what it refers to.
final class ProgramFile {
    struct ResolutionKey: Hashable {
        let name: Text
        let mode: ModuleKind
    }

    /// Another file this one brings in.
    ///
    /// There are as many as imports in the project, so they are kept small.
    struct Reference {
        private(set) var key: PathKey
        private var shortNumber: Int32 = -1
        private var libraryName = Text.none
        /// Whether a package takes the place of the library file.
        var isReplaced = false
        /// The package that the file is the entry of, if it was found that way.
        var package = PackageID()
        /// Whether it was found in the folder of a package, even if a link leads to somewhere else from there.
        var isExternal = false

        var path: String { key.path }
        /// Which of the files of the program it is. Set when the loader gets to know of it.
        var number: Int {
            get { Int(shortNumber) }
            set { shortNumber = Int32(newValue) }
        }
        /// The name of the library file, if it is one.
        var library: String? { libraryName.isNone ? nil : libraryName.string }

        init(path: String, library: String? = nil, isReplaced: Bool = false, package: PackageID = PackageID(),
             isExternal: Bool = false) {
            (key, libraryName, self.isReplaced) = (PathKey(path), library.map { Text($0) } ?? .none, isReplaced)
            (self.package, self.isExternal) = (package, isExternal)
        }

        mutating func refer(to key: PathKey, number: Int) {
            self.key = key
            self.number = number
        }

        /// Another file stands for this one.
        mutating func redirect(to path: String) { key = PathKey(path) }
    }

    let source: SourceFile
    let metaData: SourceFileMetaData
    let isLibrary: Bool
    /// In the order they have to come before this file.
    var references: [Reference] = []
    private var ownModules = ModuleTable()
    private var ownTypeReferences = ModuleTable()
    /// Where the file comes from, if an earlier run left it.
    let saved: SavedFile?
    /// What it refers to that is not there.
    var diagnostics: [Diagnostic] = []
    /// Whether the project only gets to the file through packages. Its code is then not the project's to compile.
    var isFromPackage = true
    /// Whether it imports most of the program, or is imported by a file that does. See `FileShares`.
    var isAtTop = false
    /// Whether another file refers to it.
    var isUsed = false
    /// Modules that it names without bringing them into the program.
    var unfollowed: [Text] = []
    /// The first file that refers to this one. Only known while a program is loaded, for its errors.
    unowned var importer: ProgramFile?
    /// The import of the JSX runtime that a file has without writing it.
    var jsxRuntimeImport = Node.none
    /// The same for the functions that emitted code calls.
    var importHelpersImport = Node.none

    init(_ source: SourceFile, metaData: SourceFileMetaData, isLibrary: Bool) {
        self.source = source
        self.metaData = metaData
        self.isLibrary = isLibrary
        saved = nil
    }

    /// The same file for another program, where its place among the others is not known yet.
    ///
    /// Threads may still be busy with the program it is from, so that one keeps its own.
    init(copying other: ProgramFile) {
        (source, metaData, isLibrary, saved) = (other.source, other.metaData, other.isLibrary, other.saved)
        (references, ownModules, ownTypeReferences) = (other.references, other.ownModules, other.ownTypeReferences)
        diagnostics = other.diagnostics
        (jsxRuntimeImport, importHelpersImport) = (other.jsxRuntimeImport, other.importHelpersImport)
    }

    init(_ saved: SavedFile) {
        source = SourceFile(saved)
        metaData = saved.metaData
        isLibrary = saved.library != nil
        self.saved = saved
        FileTable.restore(source)
    }

    var modules: ModuleTable { saved?.modules ?? ownModules }
    var typeReferences: ModuleTable { saved?.typeReferences ?? ownTypeReferences }

    /// Called once, when all it refers to is known.
    func refer(to references: [Reference], modules: ModuleTable, typeReferences: ModuleTable) {
        // A copy, as a list that grew has room for more.
        self.references = references.map(\.self)
        (ownModules, ownTypeReferences) = (modules, typeReferences)
    }

    func module(for key: ResolutionKey) -> ResolvedModule? { saved == nil ? ownModules[key] : saved?.module(key) }

    func format(_ options: CompilerOptions) -> ModuleFormat {
        ModuleFormat(options: options, fileName: source.name, metaData: metaData)
    }
}

extension ProgramFile.ResolutionKey {
    static func == (a: Self, b: Self) -> Bool { a.name == b.name && a.mode.raw == b.mode.raw }
    func hash(into hasher: inout Hasher) { hasher.combine(fastHash) }
    func _rawHashValue(seed: Int) -> Int { Int(truncatingIfNeeded: fastHash) ^ seed }
    var fastHash: UInt64 { TextHash.mix(UInt64(name.hash) << 8 ^ UInt64(mode.raw), 0xe703_7ed1_a0b4_28db) }
}
