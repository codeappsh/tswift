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
        var (roots, diagnostics) = roots(paths, resolver)
        let types = automaticTypes(resolver)
        roots += types.references
        diagnostics += types.diagnostics
        job.add(roots)
        WorkerThreads.run(threads) { _ in job.run() }
        let packages = options.deduplicatePackages == .false ? [:] : packages(roots, job.files)
        let (files, copies) = inOrder(roots, job.files, packages)
        let problems = Set(files.flatMap { Array($0.modules.values) + Array($0.typeReferences.values) }.flatMap(\.problems))
        diagnostics += problems.map { Diagnostic($0.message, TextRange(0, 0), $0.arguments) }
        diagnostics += OptionChecker.check(options, files, directory: directory)
        return Program(options: options, files: files, copies: copies, diagnostics: diagnostics, resolver: resolver, memory: memory)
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
                references.append(ProgramFile.Reference(path: resolved.fileName.string, package: resolved.package))
            } else {
                diagnostics.append(Diagnostic(.cannot_find_type_definition_file_for_0, TextRange(0, 0), [name]))
            }
        }
        return (references, diagnostics)
    }

    /// The package that each entry file of one is from.
    private func packages(_ roots: [ProgramFile.Reference], _ files: [String: ProgramFile]) -> [String: PackageID] {
        var packages: [String: PackageID] = [:]
        for reference in [roots, files.values.flatMap(\.references)].joined() where !reference.package.name.isEmpty {
            packages[reference.path] = reference.package
        }
        return packages
    }

    /// The libraries by their rank, then every other file after those it refers to.
    ///
    /// When a package is installed several times in one version, the first one stands for all: `copies` tells which.
    private func inOrder(
        _ roots: [ProgramFile.Reference], _ files: [String: ProgramFile], _ packages: [String: PackageID]
    ) -> (files: [ProgramFile], copies: [String: ProgramFile]) {
        var copies: [String: ProgramFile] = [:]
        var entries: [PackageID: ProgramFile] = [:]
        var libraries: [(priority: Int, file: ProgramFile)] = []
        var others: [ProgramFile] = []
        var seen: Set<String> = []
        func visit(_ reference: ProgramFile.Reference) {
            guard seen.insert(reference.path).inserted else { return }
            guard let file = files[reference.path] else { return }
            if let package = packages[reference.path] {
                if let first = entries[package] {
                    copies[reference.path] = first
                    return
                }
                entries[package] = file
            }
            file.references.forEach(visit)
            if let name = reference.library { libraries.append((StandardLibrary.priority(of: name), file)) } else { others.append(file) }
        }
        roots.forEach(visit)
        // Swift's sort keeps the order of equals.
        return (libraries.sorted { $0.priority < $1.priority }.map(\.file) + others, copies)
    }
}
