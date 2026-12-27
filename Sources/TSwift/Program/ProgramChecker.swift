import Darwin

/// Checks the files of a program on several threads, each with a checker of its own.
final class ProgramChecker: @unchecked Sendable {
    /// How much to report. Compilers leave out what earlier errors can cause: everything in the files
    /// when a type that all programs need is missing, and declaration files when there is any error.
    enum Reporting { case everything, likelyCauses }

    private let program: Program
    private let reporting: Reporting
    private var mutex = pthread_mutex_t()
    private var allChecked = pthread_cond_t()
    private let shares: FileShares
    private var busyThreads: Int
    private var found: [[Diagnostic]]
    private var global: [[Diagnostic]]
    private var aboutDeclarations: [[Diagnostic]]

    private init(_ program: Program, threads: Int, _ reporting: Reporting) {
        self.program = program
        self.reporting = reporting
        busyThreads = threads
        shares = FileShares(Self.filesToCheck(program), threads: threads)
        found = Array(repeating: [], count: program.files.count)
        global = Array(repeating: [], count: threads)
        aboutDeclarations = found
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&allChecked, nil)
    }

    deinit {
        pthread_cond_destroy(&allChecked)
        pthread_mutex_destroy(&mutex)
    }

    /// Their numbers and lengths. Files that are not checked can still have declarations that are wrong.
    private static func filesToCheck(_ program: Program) -> [(index: Int, size: Int)] {
        let hasDeclarations = program.options.getEmitDeclarations()
        return program.files.enumerated().compactMap { index, file in
            let isSkipped = FileChecker.isSkipped(file, program.options)
            if isSkipped, !hasDeclarations || file.source.isDeclarationFile { return nil }
            return (index, isSkipped ? 0 : file.source.node.end)
        }
    }

    /// Everything that is wrong with a program, file by file, except for its syntax.
    static func check(
        _ program: Program, threads: Int = 1, reporting: Reporting = .likelyCauses
    ) -> [Diagnostic] {
        let threads = WorkerThreads.checkerCount(threads)
        let checker = ProgramChecker(program, threads: threads, reporting)
        WorkerThreads.run(threads) { checker.run($0) }
        return Array(checker.global.joined()) + checker.found.joined() + checker.aboutDeclarations.joined()
    }

    private func run(_ thread: Int) {
        let checker = Checker(program)
        checker.makesSuggestions = false
        if reporting == .likelyCauses {
            let diagnostics = checker.run { checker.getGlobalDiagnostics() }
            if !diagnostics.isEmpty {
                locked { global[thread] = diagnostics }
                return checker.close()
            }
        }
        var checked: [Int] = []
        while let index = shares.next(for: thread) {
            let file = program.files[index]
            let diagnostics = checker.run { FileChecker(program: program, file: file, checker: checker).diagnostics }
            locked { found[index] = diagnostics }
            checked.append(index)
        }
        let diagnostics = checker.run { checker.getGlobalDiagnostics() }
        locked { global[thread] = diagnostics }
        if program.options.getEmitDeclarations() { checkDeclarationFiles(of: checked, checker) }
        checker.close()
    }

    /// Stays with the checker that knows the types of these files already.
    private func checkDeclarationFiles(of indices: [Int], _ checker: Checker) {
        if reporting == .likelyCauses && !waitUntilAllIsRight() { return }
        for index in indices where OutputPaths.isEmitted(program.files[index], program.options) && !program.files[index].isJSON {
            let file = program.files[index].source.node.asSourceFile
            let diagnostics = checker.run { DeclarationTransformer.diagnostics(of: file, checker) }
            locked { aboutDeclarations[index] = diagnostics }
        }
    }

    /// Waits for the other threads. False if any of them found an error.
    private func waitUntilAllIsRight() -> Bool {
        locked {
            busyThreads -= 1
            if busyThreads == 0 { pthread_cond_broadcast(&allChecked) }
            while busyThreads > 0 { pthread_cond_wait(&allChecked, &mutex) }
            let others = program.diagnostics + program.files.flatMap { $0.source.diagnostics + $0.source.jsDiagnostics }
            return !(found + global + [others]).joined().contains { $0.category == .error }
        }
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        return body()
    }
}
