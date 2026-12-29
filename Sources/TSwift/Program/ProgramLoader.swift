/// Loads a program: its files, the files they refer to, and so on.
///
/// All files go through one job on several threads. What it finds depends on which thread is first,
/// so the order of the files is worked out afterwards by following the references again.
struct ProgramLoader {
    let options: CompilerOptions
    let fileSystem: any FileSystem
    /// Where the options come from, and where packages with types are looked for.
    var directory = "/"
    var libraryDirectory: String
    var threads = WorkerThreads.coreCount
    /// Library files that several programs share.
    var libraryCache: LibraryCache?
    /// Projects whose files are not loaded, but what was built from them.
    var references: ProjectReferences?
    /// Packages and libraries from an earlier run.
    var saved: SavedProgram?
    /// Whether the program is to be saved. It then also keeps files that no other ends up using.
    var isForSaving = false
    /// Files that are loaded already, for a program that changes while it is being edited.
    var known: PathMap<ProgramFile> = [:]
    /// Where modules are, if an earlier load looked for them with the same options.
    var resolver: ModuleResolver?

    func load(_ paths: [String]) -> Program {
        let memory = ProgramMemory()
        let resolver = resolver ?? ModuleResolver(options: options, fileSystem: fileSystem, directory: directory)
        let job = LoadingJob(self, resolver, memory)
        var (roots, diagnostics) = roots(paths, resolver)
        if !paths.isEmpty {
            let types = automaticTypes(resolver)
            roots += types.references
            diagnostics += types.diagnostics
        }
        job.add(&roots)
        WorkerThreads.run(threads) { _ in job.run() }
        var order = FileOrder(files: job.files, saved: saved, mergesPackages: options.deduplicatePackages != .false,
                              checksCasing: options.forceConsistentCasingInFileNames != .false)
        order.follow(roots)
        order.markTop { !FileChecker.isSkipped($0, options) }
        diagnostics += job.problems.map { Diagnostic($0.message, TextRange(0, 0), $0.arguments) }
        diagnostics += order.casingDiagnostics
        diagnostics += OptionChecker.check(options, order.files, roots: paths, directory: directory)
        diagnostics += references?.diagnostics ?? []
        let program = Program(options: options, files: order.files, copies: order.copies, diagnostics: diagnostics,
                              resolver: resolver, memory: memory, references: references)
        program.savedPackages = saved
        if isForSaving { program.unusedFiles = order.unusedFiles }
        return program
    }

    func library(_ name: String, _ resolver: ModuleResolver) -> ProgramFile.Reference {
        if options.libReplacement.isTrue, name != "lib.d.ts" {
            let package = StandardLibrary.replacement(for: name)
            let found = resolver.resolveModule(package, from: "\(directory)/__lib_node_modules_lookup_\(name)__.ts", mode: .commonJS)
            if found.isResolved { return ProgramFile.Reference(path: found.fileName.string, library: name, isReplaced: true) }
        }
        return ProgramFile.Reference(path: "\(libraryDirectory)/\(name)", library: name)
    }

    private func roots(_ paths: [String], _ resolver: ModuleResolver) -> (references: [ProgramFile.Reference], diagnostics: [Diagnostic]) {
        var references: [ProgramFile.Reference] = []
        var diagnostics: [Diagnostic] = []
        for path in paths {
            switch SourceFileLookup(options: options, fileSystem: fileSystem).find(Path.join(directory, path), named: path) {
            case .success(let found): references.append(ProgramFile.Reference(path: found))
            case .failure(let problem): diagnostics.append(Diagnostic(problem.message, TextRange(0, 0), problem.arguments))
            }
        }
        if paths.isEmpty || options.noLib.isTrue { return (references, diagnostics) }
        let libraries = options.hasLib ? options.lib.compactMap { StandardLibrary.fileName(for: $0.string) }
            : [StandardLibrary.defaultFileName(for: options)]
        return (references + libraries.map { library($0, resolver) }, diagnostics)
    }

    /// The packages that the `types` option names, which no file has to refer to.
    private func automaticTypes(_ resolver: ModuleResolver) -> (references: [ProgramFile.Reference], diagnostics: [Diagnostic]) {
        var references: [ProgramFile.Reference] = []
        var diagnostics: [Diagnostic] = []
        for name in resolver.automaticTypeNames {
            let resolved = resolver.resolveTypeReference(name, from: "\(directory)/__inferred type names__.ts", mode: .none, isAutomatic: true)
            if resolved.isResolved {
                references.append(ProgramFile.Reference(
                    path: resolved.fileName.string, package: resolved.package, isExternal: resolved.isExternalLibrary))
            } else {
                diagnostics.append(Diagnostic(.cannot_find_type_definition_file_for_0, TextRange(0, 0), [name]))
            }
        }
        return (references, diagnostics)
    }
}
