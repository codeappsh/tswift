extension Checker {
    /// Looks for mistakes in a regular expression, which the parser skips over.
    func checkGrammarRegularExpressionLiteral(_ node: Node) {
        let sourceFile = node.sourceFile
        if hasParseDiagnostics(sourceFile) { return }
        var scanner = Scanner(source: sourceFile.source, variant: sourceFile.scriptKind.languageVariant,
                              target: languageVersion, cache: scanCache)
        scanner.state.pos = node.pos
        scanner.scan()
        scanner.rescanSlash(reportsErrors: true)
        var last: Diagnostic?
        for problem in scanner.diagnostics.items {
            problem.file = sourceFile
            // Spelling suggestions come right after what they are about.
            if problem.category == .message, let last, last.range == problem.range {
                last.addRelatedInfo(problem)
            } else if last?.pos != problem.pos {
                last = addDiagnostic(problem)
            }
        }
    }
}
