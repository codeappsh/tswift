extension Checker {
    /// What is wrong with some statements of a declaration file.
    func diagnostics(ofPart statements: Range<Int>, of file: SourceFileNode) -> [Diagnostic] {
        checkedFile = file
        for index in statements { checkSourceElement(file.statements.nodes[index]) }
        checkDeferredNodes(file)
        produceDeferredDiagnostics()
        return diagnostics.diagnostics(in: file)
    }

    /// Checks what is left of a file once all its statements are checked.
    /// - Parameter found: What was wrong with those.
    func finish(_ file: SourceFileNode, _ found: [Diagnostic]) {
        for diagnostic in found { diagnostics.add(diagnostic) }
        fileCheckedInParts = file
    }
}
