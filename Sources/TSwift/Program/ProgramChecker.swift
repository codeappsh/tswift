import Darwin

/// Checks the files of a program on several threads, each with a checker of its own.
final class ProgramChecker: @unchecked Sendable {
    private let program: Program
    private var mutex = pthread_mutex_t()
    private var next = 0
    private var found: [[Diagnostic]]
    private var global: [[Diagnostic]]

    private init(_ program: Program, threads: Int) {
        self.program = program
        found = Array(repeating: [], count: program.files.count)
        global = Array(repeating: [], count: threads)
        pthread_mutex_init(&mutex, nil)
    }

    deinit { pthread_mutex_destroy(&mutex) }

    /// Everything that is wrong with a program, file by file, except for its syntax.
    static func check(_ program: Program, threads: Int = 1) -> [Diagnostic] {
        let checker = ProgramChecker(program, threads: threads)
        WorkerThreads.run(threads) { checker.run($0) }
        return Array(checker.global.joined()) + checker.found.joined()
    }

    private func run(_ thread: Int) {
        let checker = Checker(program)
        while let index = takeFile() {
            let file = program.files[index]
            let diagnostics = checker.run { FileChecker(program: program, file: file, checker: checker).diagnostics }
            locked { found[index] = diagnostics }
        }
        let diagnostics = checker.run { checker.getGlobalDiagnostics() }
        locked { global[thread] = diagnostics }
        if getenv("TSWIFT_COUNTS") != nil { fputs("types \(checker.typeCount) symbols \(checker.symbolCount) instantiations \(checker.totalInstantiationCount)\n", stderr) }
        checker.close()
    }

    private func locked<Result>(_ body: () -> Result) -> Result {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        return body()
    }

    private func takeFile() -> Int? {
        locked {
            guard next < program.files.count else { return nil }
            defer { next += 1 }
            return next
        }
    }
}
