/// What the transformer and the tracker both change while they work on one file.
final class DeclarationState {
    let file: SourceFileNode
    let isolatedDeclarations: Bool
    let stripInternal: Bool

    /// Statements that turned out to be needed after they were passed over.
    var lateMarkedStatements: Slice<Node> = .none
    var diagnostics: [Diagnostic] = []
    var diagnosticContext = AccessibilityContext.none
    /// What an error names, if it is not the node itself.
    var errorNameNode: Node = .none

    init(_ file: SourceFileNode, isolatedDeclarations: Bool, stripInternal: Bool) {
        self.file = file
        self.isolatedDeclarations = isolatedDeclarations
        self.stripInternal = stripInternal
    }

    func report(_ node: Node, _ message: Message, _ arguments: [LiteralValue] = []) {
        diagnostics.append(newDiagnosticForNode(node, message, arguments))
    }
}

/// How to tell that a symbol cannot be named, which depends on what it is needed for.
enum AccessibilityContext {
    case none
    /// For the type of a declaration, or what else is behind its name.
    case declaration(Node)
    /// For the name of a declaration.
    case name(Node)
    case custom(AccessibilityProblem)

    func problem(for result: SymbolAccessibilityResult) -> AccessibilityProblem? {
        switch self {
        case .none: fatalError("Diagnostic emitted without context")
        case .declaration(let node): AccessibilityProblem(ofDeclaration: node, result)
        case .name(let node): AccessibilityProblem(ofName: node, result)
        case .custom(let problem): problem
        }
    }
}
