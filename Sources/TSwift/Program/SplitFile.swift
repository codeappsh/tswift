import Synchronization

/// A declaration file that several threads check together, each some of its statements.
///
/// Files of tens of thousands of lines that a tool wrote can take longer than everything else that a thread has to
/// do. In Next.js, all others waited for one of them. What is wrong with a declaration does not depend on which others the
/// same checker has seen, as with whole files. Other files are not divided, as what is unused or out of reach in them can
/// only be told from all their statements.
final class SplitFile: Sendable {
    struct Part {
        let whole: SplitFile
        /// The number of the file in the program.
        let fileIndex: Int
        let statements: Range<Int>
    }

    private let parts: [Range<Int>]
    private let state: Mutex<(left: Int, found: [Diagnostic])>

    /// Takes the files that are better divided out of those to check.
    /// - Returns: Their parts.
    static func split(_ files: inout [FileShares.File], of program: Program, threads: Int) -> [Part] {
        if threads == 1 { return [] }
        let share = files.reduce(0) { $0 + $1.size } / threads
        var parts: [Part] = []
        files.removeAll { file in
            let isLibrary = program.files[file.index].isLibrary
            guard file.size * 100 > share * (isLibrary ? leastLibraryShare : leastShare),
                  let whole = SplitFile(program.files[file.index].source, into: min(threads, file.size * partsPerShare / max(share, 1) + 1))
            else { return false }
            parts += whole.parts.map { Part(whole: whole, fileIndex: file.index, statements: $0) }
            return true
        }
        return parts
    }

    /// How much longer a file must be to be divided than a hundredth of what each thread gets.
    private static let leastShare = 40
    /// Its files take as long as others of their length. Most of those that tools write take far longer.
    private static let leastLibraryShare = 100
    private static let partsPerShare = 8

    /// Nothing if it can't be divided.
    private init?(_ source: SourceFile, into count: Int) {
        guard count > 1, source.isDeclarationFile else { return nil }
        let statements = source.node.asSourceFile.statements.nodes
        // Only the first of the other statements is reported.
        guard statements.count > 1, statements.allSatisfy({ Self.isDeclaration($0.kind) }) else { return nil }
        let length = statements[statements.count - 1].end
        var parts: [Range<Int>] = []
        var start = 0
        for (index, statement) in statements.enumerated() where statement.end >= length * (parts.count + 1) / count {
            parts.append(start..<index + 1)
            start = index + 1
        }
        if parts.count < 2 { return nil }
        self.parts = parts
        state = Mutex((parts.count, []))
    }

    /// - Parameter diagnostics: What is wrong with one of the parts.
    /// - Returns: What is wrong with all of them if this was the last, nothing before.
    func finishPart(_ diagnostics: [Diagnostic]) -> [Diagnostic]? {
        state.withLock { state in
            state.found += diagnostics
            state.left -= 1
            return state.left == 0 ? state.found : nil
        }
    }

    private static func isDeclaration(_ kind: Kind) -> Bool {
        switch kind {
        case .interfaceDeclaration, .typeAliasDeclaration, .classDeclaration, .functionDeclaration, .variableStatement,
             .enumDeclaration, .moduleDeclaration, .importDeclaration, .importEqualsDeclaration, .exportDeclaration,
             .exportAssignment, .namespaceExportDeclaration: true
        default: false
        }
    }
}
