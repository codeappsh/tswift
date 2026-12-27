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

    func load(_ paths: [String]) -> Program {
        let memory = ProgramMemory()
        let resolver = ModuleResolver(options: options, fileSystem: fileSystem, directory: directory)
        let job = LoadingJob(self, resolver, memory)
        var (roots, diagnostics) = roots(paths)
        let types = automaticTypes(resolver)
        roots += types.references
        diagnostics += types.diagnostics
        job.add(roots)
        WorkerThreads.run(threads) { _ in job.run() }
        let files = inOrder(roots, job.files)
        diagnostics += files.flatMap(\.diagnostics)
        let problems = Set(files.flatMap { Array($0.modules.values) + Array($0.typeReferences.values) }.flatMap(\.problems))
        diagnostics += problems.map { Diagnostic($0.message, TextRange(0, 0), $0.arguments) }
        diagnostics += OptionChecker.check(options, files, directory: directory)
        return Program(options: options, files: files, diagnostics: diagnostics, memory: memory)
    }

    func library(_ name: String) -> ProgramFile.Reference {
        ProgramFile.Reference(path: "\(libraryDirectory)/\(name)", library: name)
    }

    private func roots(_ paths: [String]) -> (references: [ProgramFile.Reference], diagnostics: [Diagnostic]) {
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
        return (references + libraries.map(library), diagnostics)
    }

    /// The packages that the `types` option names, which no file has to refer to.
    private func automaticTypes(_ resolver: ModuleResolver) -> (references: [ProgramFile.Reference], diagnostics: [Diagnostic]) {
        var references: [ProgramFile.Reference] = []
        var diagnostics: [Diagnostic] = []
        for name in resolver.automaticTypeNames {
            let resolved = resolver.resolveTypeReference(name, from: "\(directory)/__inferred type names__.ts", mode: .none, isAutomatic: true)
            if resolved.isResolved {
                references.append(ProgramFile.Reference(path: resolved.fileName.string))
            } else {
                diagnostics.append(Diagnostic(.cannot_find_type_definition_file_for_0, TextRange(0, 0), [name]))
            }
        }
        return (references, diagnostics)
    }

    /// The libraries by their rank, then every other file after those it refers to.
    private func inOrder(_ roots: [ProgramFile.Reference], _ files: [String: ProgramFile]) -> [ProgramFile] {
        var libraries: [(priority: Int, file: ProgramFile)] = []
        var others: [ProgramFile] = []
        var seen: Set<String> = []
        func visit(_ reference: ProgramFile.Reference) {
            guard seen.insert(reference.path).inserted else { return }
            guard let file = files[reference.path] else { return }
            file.references.forEach(visit)
            if let name = reference.library { libraries.append((StandardLibrary.priority(of: name), file)) } else { others.append(file) }
        }
        roots.forEach(visit)
        // Swift's sort keeps the order of equals.
        return libraries.sorted { $0.priority < $1.priority }.map(\.file) + others
    }
}
