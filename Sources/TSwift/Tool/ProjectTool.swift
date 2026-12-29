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
        WorkerThreads.priority = QOS_CLASS_USER_INTERACTIVE
        self.libraryDirectory = Path.join(Self.currentDirectory, libraryDirectory)
        savedPrograms = usesSaved ? .standard : nil
    }

    /// Asked for once, as finding out opens the folder.
    static let currentDirectory: String = {
        guard let path = getcwd(nil, 0) else { return "/" }
        defer { free(path) }
        return String(cString: path)
    }()

    /// What came out of checking a project.
    package struct Report {
        /// The errors as `tsc --pretty false` writes them.
        package let errors: String
        /// How long each step took.
        package let times: String
        /// Saves what later runs can use. Nothing if there is nothing new.
        fileprivate let save: (() -> Void)?

        /// Saves what later runs can use. Unless `waits`, that goes on after this process has ended.
        package func save(waits: Bool) {
            guard let save else { return }
            if waits { save() } else { BackgroundCopy.run(save) }
        }
    }

    package func check() -> Report? {
        var clock = StepClock()
        let started = UInt64(clock_gettime_nsec_np(CLOCK_REALTIME))
        let savedPath = savedPrograms?.path(for: path, libraryDirectory)
        let checks = savedPath.flatMap { savedPrograms?.openChecks($0, directory: Self.currentDirectory, threads: threads) }
        if let known = checks?.report {
            clock.finish("compare")
            return Report(errors: known.errors, times: "\(known.fileCount) files, nothing changed: \(clock.summary)", save: nil)
        }
        let saved = savedPath.flatMap { savedPrograms?.open($0, threads: threads) }
        let fileSystem = DiskFileSystem()
        guard let configuration = ConfigurationReader.read(path, fileSystem, threads: threads) else { return nil }
        clock.finish("config")
        var options = configuration.options
        options.noEmit = .true
        var loader = ProgramLoader(
            options: options, fileSystem: fileSystem, directory: configuration.file.folder,
            libraryDirectory: libraryDirectory, threads: threads)
        loader.saved = saved
        loader.references = ProjectReferences.read(for: configuration, fileSystem, threads: threads)
        loader.isForSaving = savedPrograms != nil && saved == nil
        let program = loader.load(configuration.fileNames)
        program.resolver.forgetModules()
        clock.finish("load")
        let extent = SavedWriter.Extent(started: started)
        let run = CheckRun(program, checks, threads: threads, keepsCheckers: savedPrograms != nil)
        clock.finish("check")
        let errors = Self.text(of: Self.lines(configuration.diagnostics) + run.errors)
        // The process is about to end, which is the quickest way to give memory back.
        _ = Unmanaged.passRetained(program)
        let source = saved == nil ? "" : ", \(saved!.fileCount) saved"
        let known = run.knownCount == 0 ? "" : ", \(run.knownCount) known"
        let times = "\(program.files.count) files\(source)\(known), \(threads) threads: \(clock.summary)"
        guard let savedPath, let savedPrograms else { return Report(errors: errors, times: times, save: nil) }
        return Report(errors: errors, times: times) {
            var run = run
            if let files = run.filesForSaving(program) {
                SavedChecksWriter(program: program, fileSystem: fileSystem, started: started, directory: Self.currentDirectory, errors: errors)
                    .save(files, at: savedPrograms.checksPath(savedPath))
            }
            if loader.isForSaving { savedPrograms.save(program, fileSystem, extent, at: savedPath) }
        }
    }

    /// The files of the project, in the order they are checked.
    package func files() -> [String] {
        let fileSystem = DiskFileSystem()
        guard let configuration = ConfigurationReader.read(path, fileSystem, threads: threads) else { return [] }
        var loader = ProgramLoader(
            options: configuration.options, fileSystem: fileSystem, directory: configuration.file.folder,
            libraryDirectory: libraryDirectory, threads: threads)
        loader.references = ProjectReferences.read(for: configuration, fileSystem, threads: threads)
        return loader.load(configuration.fileNames).files.map(\.path)
    }

    // MARK: Text

    private static func text(of lines: [String]) -> String {
        var seen: Set<String> = []
        return lines.sorted().filter { seen.insert($0).inserted }.joined()
    }

    /// The errors as they are written, one for each.
    static func lines(_ diagnostics: [Diagnostic]) -> [String] {
        // Errors come file by file, and a file can have thousands.
        var (file, name) = (SourceFileNode.none, "")
        return diagnostics.filter { $0.category == .error }.map { diagnostic in
            if diagnostic.file != file { (file, name) = (diagnostic.file, Self.name(of: diagnostic.file)) }
            return line(diagnostic, in: name)
        }
    }

    private static func line(_ diagnostic: Diagnostic, in fileName: String) -> String {
        let message = "error TS\(diagnostic.code): \(diagnostic.text)\n" + chain(diagnostic.chain, depth: 1)
        guard diagnostic.file.exists else { return message }
        let file = diagnostic.file.file
        let (line, column) = file.lineMap.position(diagnostic.range.pos, in: file.source)
        return "\(fileName)(\(line + 1),\(column + 1)): \(message)"
    }

    /// The path of a file from where the tool runs.
    private static func name(of file: SourceFileNode) -> String {
        if file.isNone { return "" }
        let name = Text(file.file.options.fileName).relative(toDirectory: Text(currentDirectory)).string
        return name.hasPrefix("./") ? String(name.dropFirst(2)) : name
    }

    private static func chain(_ diagnostics: [Diagnostic], depth: Int) -> String {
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
