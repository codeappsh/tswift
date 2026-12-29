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
    /// What several threads check together. Their numbers in `shares` come after those of the files.
    private let parts: [SplitFile.Part]
    private let sharedTypes: SharedTypes?
    private var busyThreads: Int
    private var found: [[Diagnostic]]
    private var global: [[Diagnostic]]
    /// Nothing for files whose declarations nobody looked at.
    private var aboutDeclarations: [[Diagnostic]?]
    private let keepsCheckers: Bool
    /// Whether the texts of files without errors can go once they are checked.
    private let releasesTexts: Bool
    private var checkers: [(Checker, [Int])] = []
    /// How many threads do not have their checker yet. Making one takes a look at all files.
    private var startingThreads: Int
    /// Files that are done, whose trees can go when no more checkers are made.
    private var finishedLeaves: [SourceFile] = []
    /// Whether there are errors in files that are not checked now.
    private let hasOtherErrors: Bool

    private init(_ program: Program, _ files: [FileShares.File], parts: [SplitFile.Part], threads: Int, _ reporting: Reporting, hasOtherErrors: Bool, keepsCheckers: Bool, releasesTexts: Bool) {
        self.program = program
        self.reporting = reporting
        self.hasOtherErrors = hasOtherErrors
        self.keepsCheckers = keepsCheckers
        // Errors about declarations come last, and look at comments.
        self.releasesTexts = releasesTexts && !program.options.getEmitDeclarations()
        busyThreads = threads
        startingThreads = threads
        self.parts = parts
        sharedTypes = threads > 1 ? SharedTypes() : nil
        shares = FileShares(files, parts: Array(program.files.count..<program.files.count + parts.count), threads: threads)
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

    /// Files that are not checked can still have declarations that are wrong.
    private static func filesToCheck(_ program: Program, _ files: [Int]) -> [FileShares.File] {
        let hasDeclarations = program.options.getEmitDeclarations()
        var packages: [String: Int] = [:]
        return files.compactMap { index in
            let file = program.files[index]
            let isSkipped = FileChecker.isSkipped(file, program.options)
            if isSkipped, !hasDeclarations || file.source.isDeclarationFile { return nil }
            var share = FileShares.File(index: index, size: isSkipped ? 0 : file.source.node.end, isAtTop: file.isAtTop && !isSkipped)
            if file.source.isDeclarationFile, let folder = PackageName.directory(of: file.path) {
                share.package = packages[folder, default: packages.count]
                packages[folder] = share.package
            }
            return share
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
        var files = filesToCheck(program, files)
        if releasesTexts {
            LeafFiles.mark(program)
            for file in program.files where FileChecker.isSkipped(file, program.options) { file.source.releaseText() }
        }
        let parts = SplitFile.split(&files, of: program, threads: threads)
        let count = min(threads, max(files.count + parts.count, 1))
        let checker = ProgramChecker(program, files, parts: parts, threads: count, reporting, hasOtherErrors: hasOtherErrors,
                                     keepsCheckers: keepsCheckers, releasesTexts: releasesTexts)
        WorkerThreads.run(count) { checker.run($0) }
        return Result(global: Array(checker.global.joined()), files: checker.found, declarations: checker.aboutDeclarations,
                      checkers: checker.checkers)
    }

    private func run(_ thread: Int) {
        let checker = Checker(program)
        noteStart()
        checker.makesSuggestions = false
        if reporting == .likelyCauses {
            let diagnostics = checker.run { checker.getGlobalDiagnostics() }
            if !diagnostics.isEmpty {
                locked { global[thread] = diagnostics }
                return checker.close()
            }
        }
        checker.sharedTypes = sharedTypes
        // Every checker reports the same when it is made.
        checker.sharing.reportedElsewhere = false
        var checked: [Int] = []
        while let index = shares.next(for: thread) {
            guard let index = finishPart(index, checker) else { continue }
            let file = program.files[index]
            let diagnostics = checker.run { FileChecker(program: program, file: file, checker: checker).diagnostics }
            locked { found[index] = diagnostics }
            checked.append(index)
            if releasesTexts && diagnostics.isEmpty {
                file.source.releaseText()
                if file.source.isLeaf { releaseTree(of: file.source) }
            }
        }
        let diagnostics = checker.run { checker.getGlobalDiagnostics() }
        locked { global[thread] = diagnostics }
        if program.options.getEmitDeclarations() { checkDeclarationFiles(of: checked, checker) }
        if keepsCheckers { locked { checkers.append((checker, checked)) } } else { checker.close() }
    }

    /// Checks a part of a file, if this is the number of one.
    /// - Returns: The file to check, nothing if other parts of it are not done yet.
    private func finishPart(_ index: Int, _ checker: Checker) -> Int? {
        if index < program.files.count { return index }
        let part = parts[index - program.files.count]
        let source = program.files[part.fileIndex].source
        return checker.run {
            source.bindIfNeeded(checker.scanCache)
            let diagnostics = checker.diagnostics(ofPart: part.statements, of: source.node.asSourceFile)
            guard let all = part.whole.finishPart(diagnostics) else { return nil }
            checker.finish(source.node.asSourceFile, all)
            return part.fileIndex
        }
    }

    private func noteStart() {
        let leaves = locked {
            startingThreads -= 1
            if startingThreads > 0 { return [SourceFile]() }
            defer { finishedLeaves = [] }
            return finishedLeaves
        }
        for leaf in leaves { leaf.releaseTree() }
    }

    private func releaseTree(of leaf: SourceFile) {
        let isSafe = locked {
            if startingThreads > 0 { finishedLeaves.append(leaf) }
            return startingThreads == 0
        }
        if isSafe { leaf.releaseTree() }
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

    private func finish() {
        locked {
            busyThreads -= 1
            if busyThreads == 0 { pthread_cond_broadcast(&allChecked) }
        }
    }

    /// Waits for the other threads. False if any of them found an error.
    private func waitUntilAllIsRight() -> Bool {
        finish()
        return locked {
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
