import Darwin

/// Checks a whole project, for the command-line tool.
package struct ProjectTool {
    private let path: String
    private let threads: Int
    private let libraryDirectory: String
    private let savedPrograms: SavedPrograms?

    /// `path` is the project's folder or its configuration file.
    package init(path: String, threads: Int, libraryDirectory: String, usesSaved: Bool = false) {
        let absolute = Path.join(Self.currentDirectory, path)
        self.path = absolute.hasSuffix(".json") ? absolute : Path.join(absolute, "tsconfig.json")
        self.threads = threads > 0 ? threads : WorkerThreads.coreCount
        self.libraryDirectory = Path.join(Self.currentDirectory, libraryDirectory)
        savedPrograms = usesSaved ? .standard : nil
    }

    private static var currentDirectory: String {
        guard let path = getcwd(nil, 0) else { return "/" }
        defer { free(path) }
        return String(cString: path)
    }

    /// What came out of checking a project.
    package struct Report {
        /// The errors as `tsc --pretty false` writes them.
        package let errors: String
        /// How long each step took.
        package let times: String
        /// Saves the packages of the project for later runs, if there is something to save.
        package let save: () -> Void
    }

    package func check() -> Report? {
        var clock = StepClock()
        let started = UInt64(clock_gettime_nsec_np(CLOCK_REALTIME))
        let savedPath = savedPrograms?.path(for: path, libraryDirectory)
        let saved = savedPath.flatMap { savedPrograms?.open($0, threads: threads) }
        let fileSystem = DiskFileSystem()
        guard let configuration = ConfigurationReader.read(path, fileSystem) else { return nil }
        clock.finish("config")
        var options = configuration.options
        options.noEmit = .true
        var loader = ProgramLoader(
            options: options, fileSystem: fileSystem, directory: configuration.file.folder,
            libraryDirectory: libraryDirectory, threads: threads)
        loader.saved = saved
        loader.isForSaving = savedPrograms != nil && saved == nil
        let program = loader.load(configuration.fileNames)
        clock.finish("load")
        let extent = SavedWriter.Extent(started: started)
        let found = errors(in: program)
        clock.finish("check")
        let errors = text(of: configuration.diagnostics + found)
        // The process is about to end, which is the quickest way to give memory back.
        _ = Unmanaged.passRetained(program)
        let source = saved == nil ? "" : ", \(saved!.fileCount) saved"
        return Report(errors: errors, times: "\(program.files.count) files\(source), \(threads) threads: \(clock.summary)") {
            guard let savedPath, loader.isForSaving else { return }
            savedPrograms?.save(program, fileSystem, extent, at: savedPath)
        }
    }

    /// The files of the project, in the order they are checked.
    package func files() -> [String] {
        let fileSystem = DiskFileSystem()
        guard let configuration = ConfigurationReader.read(path, fileSystem) else { return [] }
        let loader = ProgramLoader(
            options: configuration.options, fileSystem: fileSystem, directory: configuration.file.folder,
            libraryDirectory: libraryDirectory, threads: threads)
        return loader.load(configuration.fileNames).files.map(\.path)
    }

    /// Files are only checked once their syntax and the options are right, because one mistake there can cause many errors.
    private func errors(in program: Program) -> [Diagnostic] {
        let syntaxErrors = syntaxErrors(program)
        if !syntaxErrors.isEmpty { return syntaxErrors }
        if !program.diagnostics.isEmpty { return program.diagnostics }
        return ProgramChecker.check(program, threads: threads)
    }

    private func syntaxErrors(_ program: Program) -> [Diagnostic] {
        program.files.flatMap { $0.source.diagnostics + $0.source.jsDiagnostics }
    }

    private func text(of diagnostics: [Diagnostic]) -> String {
        var seen: Set<String> = []
        return diagnostics.filter { $0.category == .error }.map(line).sorted().filter { seen.insert($0).inserted }.joined()
    }

    private func line(_ diagnostic: Diagnostic) -> String {
        let message = "error TS\(diagnostic.code): \(diagnostic.text)\n" + chain(diagnostic.chain, depth: 1)
        guard diagnostic.file.exists else { return message }
        let file = diagnostic.file.file
        let (line, column) = file.lineMap.position(diagnostic.range.pos, in: file.source)
        let name = Text(file.options.fileName).relative(toDirectory: Text(Self.currentDirectory)).string
        return "\(name.hasPrefix("./") ? String(name.dropFirst(2)) : name)(\(line + 1),\(column + 1)): \(message)"
    }

    private func chain(_ diagnostics: [Diagnostic], depth: Int) -> String {
        diagnostics.map { String(repeating: "  ", count: depth) + $0.text + "\n" + chain($0.chain, depth: depth + 1) }.joined()
    }
}

/// Times the steps of a longer job.
private struct StepClock {
    private var last = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    private(set) var summary = ""

    mutating func finish(_ step: String) {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        summary += "\(summary.isEmpty ? "" : ", ")\(step) \(Double((now - last) / 10_000) / 100) ms"
        last = now
    }
}
