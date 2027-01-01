import Darwin

/// The program and checker behind a session. After an edit, only the edited file is parsed again.
final class EditedProject {
    private let files: EditedFiles
    private let roots: [String]
    private var loader: ProgramLoader
    private(set) var program: Program
    private var checker: Checker?
    private var navigator: FileNavigator?
    /// Files that others add something to with `declare module`. Found out when it is needed.
    private var extended: Set<String>?
    /// Earlier versions of files that the checker still knows. They stay in memory for it.
    private var retired: [(file: ProgramFile, memory: ProgramMemory?)] = []
    private var retiredBytes = 0
    /// How much text of earlier versions may pile up until the checker starts anew. Each takes about fifty times its text, with what
    /// the checker knows about it. A large file gets room for a few versions more, as starting anew takes a while.
    private static func mostRetiredBytes(of text: Int) -> Int { max(1 << 20, min(text * 12, 4 << 20)) }
    /// Holds what belongs to a file that was edited but not to its tree. It has to stay for as long as the file does.
    private var memories: PathMap<ProgramMemory> = [:]
    /// The same for the files that came with each load.
    private var loadedMemories: [ProgramMemory] = []

    private let catalog: ExportCatalog

    convenience init?(_ configurationPath: String, libraryDirectory: String) {
        guard let configuration = ConfigurationReader.read(configurationPath, DiskFileSystem()) else { return nil }
        self.init(configuration, libraryDirectory: libraryDirectory)
    }

    init(_ configuration: Configuration, libraryDirectory: String) {
        files = EditedFiles(DiskFileSystem())
        var options = configuration.options
        options.noEmit = .true
        roots = configuration.fileNames
        loader = ProgramLoader(options: options, fileSystem: files, directory: configuration.file.folder,
                               libraryDirectory: libraryDirectory)
        program = loader.load(roots)
        loader.resolver = program.resolver
        loadedMemories = [program.memory]
        catalog = ExportCatalog(files, directory: configuration.file.folder)
        catalog.start(program, holding: loadedMemories)
    }

    deinit {
        catalog.stop()
        checker?.close()
    }

    func file(_ path: String) -> ProgramFile? { program.file(at: path) }

    // MARK: Editing

    /// Nothing as the text goes back to what is on disk.
    func setText(_ text: SourceText?, of path: String) {
        files.set(text, at: path)
        guard let old = file(path) else { return reload() }
        guard let text = text ?? files.read(path) else { return reload(without: path) }
        if text.isSame(as: old.source.source) { return }
        catalog.fileChanged(path)
        let memory = ProgramMemory()
        let new = load(old, text, memory)
        if new.refersToSame(as: old) {
            replace(old, with: new)
        } else {
            reload(without: path, with: new)
        }
        memories[path] = memory
    }

    /// Keeps the checker if nothing that it knows about other files depends on this one. A file only gets to see what is in
    /// another through an import, so that is the case until the checker has followed one to this file.
    private func replace(_ old: ProgramFile, with new: ProgramFile) {
        program = program.replacing(old, with: new)
        guard let checker else { return }
        retiredBytes += old.source.source.count
        let isKnown = checker.modulesUsedByOthers?.contains(old.source.node.asSourceFile) ?? true
        guard !isKnown, retiredBytes < Self.mostRetiredBytes(of: old.source.source.count),
              !sharesDeclarations(old), !sharesDeclarations(new) else { return forgetChecker() }
        retired.append((old, memories[new.path]))
        navigator = nil
        checker.replace(old, with: new, in: program)
    }

    /// Whether some of its declarations are part of other modules or known everywhere, or the other way round.
    private func sharesDeclarations(_ file: ProgramFile) -> Bool {
        if file.isGlobal || !file.augmented.isEmpty { return true }
        let extended = extended ?? Set(program.files.lazy.filter { !$0.isPartOfPackage }.flatMap(\.augmented))
        self.extended = extended
        return extended.contains(file.path)
    }

    private func load(_ old: ProgramFile, _ text: SourceText, _ memory: ProgramMemory) -> ProgramFile {
        let job = LoadingJob(loader, program.resolver, memory)
        let cache = TextCache()
        defer { cache.deallocate() }
        let library = old.isLibrary ? Path.fileName(of: old.path) : nil
        return job.load(ProgramFile.Reference(path: old.path, library: library), text, cache)
    }

    /// Follows all references again, as files may have come or gone. Only new files are read.
    private func reload(without path: String? = nil, with file: ProgramFile? = nil) {
        catalog.programChanged()
        forgetChecker()
        var known: PathMap<ProgramFile> = [:]
        for file in program.files + program.unusedFiles { known[file.path] = ProgramFile(copying: file) }
        if let path { known[path] = file }
        loader.known = known
        let open = files.paths.filter { path in !roots.contains { Path.join(loader.directory, $0) == path } }
        program = loader.load(roots + open)
        loader.known = [:]
        loadedMemories.append(program.memory)
    }

    private func forgetChecker() {
        checker?.close()
        (checker, navigator) = (nil, nil)
        (extended, retired, retiredBytes) = (nil, [], 0)
    }

    // MARK: Asking

    func waitForImports() { catalog.wait() }

    func edits(for fix: ImportFix, in file: ProgramFile) -> [TextEdit] {
        let checker = checker ?? makeChecker()
        return checker.run {
            ImportEditor.edits(for: fix, navigator(for: file, checker), isVerbatim: program.options.verbatimModuleSyntax.isTrue)
        }
    }

    func completions(in file: ProgramFile, at position: Int) -> CompletionList? {
        let checker = checker ?? makeChecker()
        return checker.run {
            file.source.bindIfNeeded(checker.scanCache)
            let navigator = navigator(for: file, checker)
            return CompletionSearch(program: program, checker: checker, navigator: navigator, position: position, catalog: catalog).run()
        }
    }

    func call(in file: ProgramFile, at position: Int) -> String? {
        let checker = checker ?? makeChecker()
        return checker.run {
            file.source.bindIfNeeded(checker.scanCache)
            return CallSearch(checker: checker, navigator: navigator(for: file, checker), position: position).run()
        }
    }

    func problems(in file: ProgramFile) -> [Problem] {
        let checker = checker ?? makeChecker()
        return checker.run { ProblemSearch(program: program, file: file, checker: checker).run() }
    }

    /// The places are in bytes of the texts that the project has.
    func definitions(in file: ProgramFile, at position: Int) -> DefinitionList? {
        let checker = checker ?? makeChecker()
        let found = checker.run {
            file.source.bindIfNeeded(checker.scanCache)
            return DefinitionSearch(program: program, checker: checker, navigator: navigator(for: file, checker), file: file, position: position).run()
        }
        guard var list = found else { return nil }
        list.places = list.places.map { original(of: $0) ?? $0 }
        return list
    }

    /// The text of a file, also of one that is not part of the project.
    func text(of path: String) -> SourceText? { program.file(at: path)?.source.source ?? files.read(path) }

    /// Declarations of a package that was built from code that is there too lead on to that code.
    private func original(of definition: Definition) -> Definition? {
        guard let source = file(definition.path)?.source, source.isDeclarationFile else { return nil }
        return DeclarationMap(for: definition.path, source.source, files)?.original(of: definition, files)
    }

    private func makeChecker() -> Checker {
        let checker = Checker(program)
        checker.modulesUsedByOthers = []
        self.checker = checker
        return checker
    }

    private func navigator(for file: ProgramFile, _ checker: Checker) -> FileNavigator {
        if let navigator, navigator.file === file.source { return navigator }
        let made = FileNavigator(file.source, cache: checker.scanCache)
        navigator = made
        return made
    }
}

extension ProgramFile {
    /// Whether another version of the file brings in the same files, and finds the same modules under the same names.
    fileprivate func refersToSame(as other: ProgramFile) -> Bool {
        references.map(\.key) == other.references.map(\.key) && modules.leadsToSame(as: other.modules)
    }
}

extension Program {
    /// The same program with a new version of one of its files, which refers to the same files as before.
    fileprivate func replacing(_ old: ProgramFile, with new: ProgramFile) -> Program {
        for (index, reference) in old.references.enumerated() { new.references[index].number = reference.number }
        new.isFromPackage = old.isFromPackage
        return Program(options: options, files: files.map { $0 === old ? new : $0 }, copies: copies.mapValues { $0 === old ? new : $0 },
                       diagnostics: diagnostics, resolver: resolver, memory: ProgramMemory())
    }
}

extension SourceText {
    fileprivate func isSame(as other: SourceText) -> Bool {
        count == other.count && memcmp(UnsafeRawPointer(bitPattern: start), UnsafeRawPointer(bitPattern: other.start), count) == 0
    }
}
