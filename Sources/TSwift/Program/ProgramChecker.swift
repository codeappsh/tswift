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
    /// Nothing for files whose declarations nobody looked at.
    private var aboutDeclarations: [[Diagnostic]?]
    private let keepsCheckers: Bool
    /// Whether the texts of files without errors can go once they are checked.
    private let releasesTexts: Bool
    private var checkers: [(Checker, [Int])] = []
    /// Whether there are errors in files that are not checked now.
    private let hasOtherErrors: Bool

    private init(_ program: Program, _ files: [(index: Int, size: Int)], threads: Int, _ reporting: Reporting, hasOtherErrors: Bool, keepsCheckers: Bool, releasesTexts: Bool) {
        self.program = program
        self.reporting = reporting
        self.hasOtherErrors = hasOtherErrors
        self.keepsCheckers = keepsCheckers
        // Errors about declarations come last, and look at comments.
        self.releasesTexts = releasesTexts && !program.options.getEmitDeclarations()
        busyThreads = threads
        shares = FileShares(files, threads: threads)
        found = Array(repeating: [], count: program.files.count)
        global = Array(repeating: [], count: threads)
        aboutDeclarations = Array(repeating: nil, count: program.files.count)
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&allChecked, nil)
    }

    deinit {
        pthread_cond_destroy(&allChecked)
        pthread_mutex_destroy(&mutex)
    }

    /// Their numbers and lengths. Files that are not checked can still have declarations that are wrong.
    private static func filesToCheck(_ program: Program, _ files: [Int]) -> [(index: Int, size: Int)] {
        let hasDeclarations = program.options.getEmitDeclarations()
        return files.compactMap { index in
            let file = program.files[index]
            let isSkipped = FileChecker.isSkipped(file, program.options)
            if isSkipped, !hasDeclarations || file.source.isDeclarationFile { return nil }
            return (index, isSkipped ? 0 : file.source.node.end)
        }
    }

    /// Everything that is wrong with a program, file by file, except for its syntax.
    static func check(
        _ program: Program, threads: Int = 1, reporting: Reporting = .likelyCauses
    ) -> [Diagnostic] {
        let result = check(program, Array(program.files.indices), threads: threads, reporting: reporting)
        return result.global + result.files.joined() + result.declarations.lazy.compactMap(\.self).joined()
    }

    /// What is wrong with some files of a program, by their numbers, and with the program as a whole.
    struct Result {
        let global: [Diagnostic]
        let files: [[Diagnostic]]
        /// Nothing for files whose declarations nobody looked at, because there are other errors.
        let declarations: [[Diagnostic]?]
        /// Every checker with the files it checked, if they were to be kept. Nobody else closes them.
        let checkers: [(Checker, [Int])]
    }

    static func check(
        _ program: Program, _ files: [Int], threads: Int, reporting: Reporting = .likelyCauses, hasOtherErrors: Bool = false,
        keepsCheckers: Bool = false, releasesTexts: Bool = false
    ) -> Result {
        let files = filesToCheck(program, files)
        if releasesTexts {
            for file in program.files where FileChecker.isSkipped(file, program.options) { file.source.releaseText() }
        }
        // Every checker takes some time to get going.
        let threads = min(WorkerThreads.checkerCount(threads, textSize: files.reduce(0) { $0 + $1.size }), max(files.count, 1))
        let checker = ProgramChecker(program, files, threads: threads, reporting, hasOtherErrors: hasOtherErrors,
                                     keepsCheckers: keepsCheckers, releasesTexts: releasesTexts)
        WorkerThreads.run(threads) { checker.run($0) }
        return Result(global: Array(checker.global.joined()), files: checker.found, declarations: checker.aboutDeclarations,
                      checkers: checker.checkers)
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
            if releasesTexts && diagnostics.isEmpty { file.source.releaseText() }
        }
        let diagnostics = checker.run { checker.getGlobalDiagnostics() }
        locked { global[thread] = diagnostics }
        if program.options.getEmitDeclarations() { checkDeclarationFiles(of: checked, checker) }
        if keepsCheckers { locked { checkers.append((checker, checked)) } } else { checker.close() }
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
            return !hasOtherErrors && !(found + global + [others]).joined().contains { $0.category == .error }
        }
    }

    private func locked<Value>(_ body: () -> Value) -> Value {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        return body()
    }
}
