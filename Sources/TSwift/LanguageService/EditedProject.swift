import Darwin

/// The program and checker behind a session. After an edit, only the edited file is parsed again.
final class EditedProject {
    private let files: EditedFiles
    private let roots: [String]
    private var loader: ProgramLoader
    private(set) var program: Program
    private var checker: Checker?
    private var navigator: FileNavigator?
    /// Holds what belongs to a file that was edited but not to its tree. It has to stay for as long as the file does.
    private var memories: PathMap<ProgramMemory> = [:]
    /// The same for the files that came with each load.
    private var loadedMemories: [ProgramMemory] = []

    private let catalog: ExportCatalog

    init?(_ configurationPath: String, libraryDirectory: String) {
        files = EditedFiles(DiskFileSystem())
        guard let configuration = ConfigurationReader.read(configurationPath, files) else { return nil }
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
        forgetChecker()
        if new.refersToSame(as: old) {
            program = program.replacing(old, with: new)
        } else {
            reload(without: path, with: new)
        }
        memories[path] = memory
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
        for file in program.files + program.unusedFiles {
            file.forgetPlace()
            known[file.path] = file
        }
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

    private func makeChecker() -> Checker {
        let checker = Checker(program)
        checker.makesSuggestions = false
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
        references.map(\.key) == other.references.map(\.key) && modules.mapValues(\.fileName) == other.modules.mapValues(\.fileName)
    }

    /// Where a file is among others is worked out again for each program.
    fileprivate func forgetPlace() { (importer, isFromPackage) = (nil, true) }
}

extension Program {
    /// The same program with a new version of one of its files, which refers to the same files as before.
    fileprivate func replacing(_ old: ProgramFile, with new: ProgramFile) -> Program {
        for (index, reference) in old.references.enumerated() { new.references[index].number = reference.number }
        (new.importer, new.isFromPackage) = (old.importer, old.isFromPackage)
        for file in files where file.importer === old { file.importer = new }
        return Program(options: options, files: files.map { $0 === old ? new : $0 }, copies: copies, diagnostics: diagnostics,
                       resolver: resolver, memory: ProgramMemory())
    }
}

extension SourceText {
    fileprivate func isSame(as other: SourceText) -> Bool {
        count == other.count && memcmp(UnsafeRawPointer(bitPattern: start), UnsafeRawPointer(bitPattern: other.start), count) == 0
    }
}
