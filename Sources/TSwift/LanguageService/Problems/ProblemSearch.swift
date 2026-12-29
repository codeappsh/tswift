/// Finds what is wrong in one file, also while there are mistakes in its syntax.
struct ProblemSearch {
    let program: Program
    let file: ProgramFile
    let checker: Checker

    /// In the order of the file. The places are in bytes.
    func run() -> [Problem] {
        if FileChecker.isSkipped(file, program.options) { return syntaxErrors }
        let found = syntaxErrors + typeErrors + warnings
        return found.sorted { ($0.range.lowerBound, $0.range.upperBound) < ($1.range.lowerBound, $1.range.upperBound) }
    }

    private var syntaxErrors: [Problem] { errors(file.source.diagnostics + file.source.jsDiagnostics) }

    private var typeErrors: [Problem] { errors(FileChecker(program: program, file: file, checker: checker).diagnostics) }

    private func errors(_ diagnostics: [Diagnostic]) -> [Problem] {
        diagnostics.filter { $0.category == .error }.map { Problem($0, .error) }
    }

    /// What is unused or deprecated. TypeScript's other suggestions are ideas for rewriting code that is fine.
    private var warnings: [Problem] {
        checker.getSuggestionDiagnostics(file.source.node.asSourceFile)
            .filter { $0.message.reportsUnnecessary || $0.message.reportsDeprecated }
            .map { Problem($0, .warning) }
    }
}
