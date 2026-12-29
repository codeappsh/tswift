/// Checks a program, except for what an earlier run found out already.
struct CheckRun {
    /// All errors as they are written.
    let errors: [String]
    /// How many files were not checked again.
    private(set) var knownCount = 0
    /// What came out for each file. Nothing if later runs could not rely on it.
    private var files: [CheckedFile]?
    private var checkers: [(Checker, [Int])] = []

    /// Files are only checked once their syntax and the options are right, because one mistake there can cause many
    /// errors. With `keepsCheckers`, there is something to save afterwards.
    init(_ program: Program, _ earlier: SavedChecks?, threads: Int, keepsCheckers: Bool) {
        let syntaxErrors = program.files.flatMap { $0.source.diagnostics + $0.source.jsDiagnostics }
        let early = syntaxErrors.isEmpty ? program.diagnostics : syntaxErrors
        if !early.isEmpty {
            errors = ProjectTool.lines(early)
            return
        }

        var plan = CheckPlan(program, earlier)
        if !plan.undecided.isEmpty { Self.decide(&plan, program, threads) }
        let unknown = plan.known.indices.filter { plan.known[$0] == nil }
        knownCount = plan.known.count - unknown.count - plan.decidedCount
        let hasKnownErrors = plan.known.contains { $0?.errors.isEmpty == false }
        // With nothing to check, there is also nothing new to say about the program as a whole.
        let result = unknown.isEmpty ? nil : ProgramChecker.check(
            program, unknown, threads: threads, hasOtherErrors: hasKnownErrors, keepsCheckers: keepsCheckers, releasesTexts: true)
        let global = ProjectTool.lines(result?.global ?? [])
        // Writing down thousands of errors takes as long as checking some files.
        let errorCount = result?.files.reduce(0) { $0 + $1.count } ?? 0
        let files = WorkerThreads.map(program.files.count, threads: errorCount > 200 ? threads : 1) { [plan] number in
            plan.known[number] ?? Self.file(number, of: program, plan, result.unsafelyUnwrapped)
        }
        let hasErrors = !global.isEmpty || files.contains { !$0.errors.isEmpty }
        errors = global + files.flatMap(\.errors) + (hasErrors ? [] : files.flatMap { $0.declarationErrors ?? [] })
        // Some of the files may not have been checked then.
        self.files = global.isEmpty ? files : nil
        checkers = result?.checkers ?? []
    }

    private static func file(_ number: Int, of program: Program, _ plan: CheckPlan, _ result: ProgramChecker.Result) -> CheckedFile {
        CheckedFile(program.files[number], contents: plan.contents[number], errors: ProjectTool.lines(result.files[number]),
                    declarationErrors: result.declarations[number].map(ProjectTool.lines))
    }

    /// Finds out whether others can see what changed in some files, by checking those first.
    private static func decide(_ plan: inout CheckPlan, _ program: Program, _ threads: Int) {
        let result = ProgramChecker.check(program, plan.undecided, threads: threads, hasOtherErrors: true, keepsCheckers: true)
        defer { for (checker, _) in result.checkers { checker.close() } }
        if !result.global.isEmpty { return plan.forget() }
        var files: [Int: CheckedFile] = [:]
        for (checker, numbers) in result.checkers {
            for number in numbers {
                files[number] = file(number, of: program, plan, result)
                files[number]?.contents.returned = FunctionBodies(program.files[number].source).returned(checker)
            }
        }
        plan.decide(files)
    }

    /// What came out for each file, with all that later runs can use. Takes a while, and closes the checkers.
    mutating func filesForSaving(_ program: Program) -> [CheckedFile]? {
        let references = FileReferences(program)
        for number in program.files.indices where files?[number].contents.isUnknown == true {
            files?[number].contents = FileContents(of: program.files[number], references)
        }
        for (checker, numbers) in checkers {
            for number in numbers where files?[number].contents.returned == nil && !program.files[number].source.isLeaf {
                files?[number].contents.returned = FunctionBodies(program.files[number].source).returned(checker)
            }
            checker.close()
        }
        checkers = []
        return files
    }
}
