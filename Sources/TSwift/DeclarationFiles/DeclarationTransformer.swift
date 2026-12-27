/// Turns a source file into its declaration file: what other files can see of it, with every type written out.
///
/// So far this is for the errors that come up along the way. The new tree is complete except for references to
/// other files, but nothing prints it yet.
final class DeclarationTransformer {
    let context: EmitContext
    let compilerOptions: CompilerOptions
    let resolver: DeclarationResolver
    let state: DeclarationState
    let tracker: DeclarationTracker

    var needsDeclare = true
    var needsScopeFixMarker = false
    var resultHasScopeMarker = false
    var enclosingDeclaration: Node = .none
    var resultHasExternalModuleIndicator = false
    var suppressNewDiagnosticContexts = false
    var witnessedCjsExports = HandleSet<Text>.make()

    /// By statement, what it became. Statements are only put in place once it is clear which ones can be seen.
    var lateStatementReplacementMap = Map<Int, Node>.make()
    /// Functions that properties are assigned to, and the declarations of those properties.
    var expandoHosts = Map<Int, Node>.make()
    var expandoMembers = Map<Int, Slice<Node>>.make()
    /// Assignments to functions that could not be seen when they came up.
    var deferredExpandoAssignments = Map<Int, Slice<Node>>.make()

    var seenProperties: Set<ThisPropertyAssignmentKey> = []
    var thisPropertyAssignmentsCollected: Slice<Node> = .none

    var cjsExportAssignment: Node = .none
    var cjsExportMembers: Slice<Node> = .none
    /// The name in the `export =` that `module.exports = …` became.
    var cjsExportAssignmentName: Node = .none
    /// While the members of a class expression are written as those of a class declaration.
    var inClassExpressionDeclaration = false

    private(set) lazy var visitor = makeVisitor { $0.visit($1) }
    private(set) lazy var bindingNameVisitor = makeVisitor { $0.visitBindingName($1) }
    private(set) lazy var expressionVisitor = makeVisitor { $0.visitNestedExpression($1) }
    private(set) lazy var exportStrippingVisitor = makeVisitor { $0.stripExportModifiers($1) }
    private(set) lazy var thisPropertyVisitor = makeVisitor { $0.visitThisPropertyAssignments($1) }
    private(set) lazy var cjsExportAssignmentVisitor = makeVisitor { $0.visitCJSExportAssignments($1) }
    private(set) lazy var declareStrippingVisitor = makeVisitor { $0.stripDeclareModifiers($1) }

    private init(_ file: SourceFileNode, _ checker: Checker) {
        compilerOptions = checker.compilerOptions
        context = EmitContext()
        resolver = DeclarationResolver(checker, context)
        state = DeclarationState(
            file, isolatedDeclarations: compilerOptions.isolatedDeclarations.isTrue,
            stripInternal: compilerOptions.stripInternal.isTrue)
        tracker = DeclarationTracker(resolver, state)
    }

    /// The errors about the declaration file of a source file. Runs with the checker as the current one.
    static func diagnostics(of file: SourceFileNode, _ checker: Checker) -> [Diagnostic] {
        let transformer = DeclarationTransformer(file, checker)
        _ = transformer.visitSourceFile(file)
        return transformer.state.diagnostics
    }

    @inline(__always) var f: NodeFactory {
        _read { yield context.factory }
        _modify { yield &context.factory }
    }

    private func makeVisitor(_ visit: @escaping (DeclarationTransformer, Node) -> Node) -> NodeVisitor {
        NodeVisitor(context) { [unowned self] in visit(self, $0) }
    }

    private func visitSourceFile(_ file: SourceFileNode) -> Node {
        enclosingDeclaration = file.node
        resolver.precalculateDeclarationEmitVisibility(file)

        // Assignments to `module.exports` come first, because the other exports depend on them.
        _ = cjsExportAssignmentVisitor.visitNode(file.node)
        _ = expressionVisitor.visitNode(file.node)

        let visited = visitor.visitNodes(file.statements)
        var statements = appendCjsExports(transformAndReplaceLatePaintedStatements(visited))
        if isExternalOrCommonJSModule(file) {
            reportRepeatedModuleExports(file)
            if !resultHasExternalModuleIndicator || needsScopeFixMarker && !resultHasScopeMarker {
                statements = f.makeNodeList(statements.nodes.appending(createEmptyExports()))
            }
        }
        return f.makeSourceFile(statements: statements, endOfFileToken: file.endOfFileToken)
    }

    private func reportRepeatedModuleExports(_ file: SourceFileNode) {
        guard file.node.isInJavaScriptFile, file.symbol.exists else { return }
        let assignments = file.symbol.exports[SymbolName.exportEquals]
        guard assignments.exists, assignments.declarationList.count > 1 else { return }
        for assignment in assignments.declarationList {
            state.report(assignment, .multiple_module_exports_assignments_cannot_be_serialized_for_declaration_emit)
        }
    }

    // functions as both `visitDeclarationStatements` and `transformRoot`, utilitzing SyntaxList nodes
    func visit(_ node: Node) -> Node {
        if node.isNone {
            return .none
        }
        switch node.kind {
        case .sourceFile:
            return visitSourceFile(node.asSourceFile)
        // statements we keep but do something to
        case .functionDeclaration, .moduleDeclaration, .importEqualsDeclaration, .interfaceDeclaration, .classDeclaration, .jsTypeAliasDeclaration, .typeAliasDeclaration, .enumDeclaration, .variableStatement, .importDeclaration, .jsImportDeclaration, .exportDeclaration, .exportAssignment:
            return visitDeclarationStatements(node)
        // statements we elide
        case .breakStatement, .continueStatement, .debuggerStatement, .doStatement, .emptyStatement, .forInStatement, .forOfStatement, .forStatement, .ifStatement, .labeledStatement, .returnStatement, .switchStatement, .throwStatement, .tryStatement, .whileStatement, .withStatement, .notEmittedStatement, .block, .missingDeclaration, .expressionStatement:
            return .none
        // parts of things, things we just visit children of
        default:
            return visitDeclarationSubtree(node)
        }
    }

    /// Whether a node starts and ends on the same line in its file.
    func isOnOneLine(_ node: Node) -> Bool {
        let original = context.parseNode(node)
        guard original.exists else { return false }
        let file = original.sourceFile, start = Trivia.skip(file.source, original.pos)
        return !file.source.slice(start, original.end).contains(UInt8(ascii: "\n"))
    }
}

extension NodeFactory {
    mutating func makeVariableDeclarationList(declarations: NodeList, flags: NodeFlags) -> Node {
        let list = makeVariableDeclarationList(declarations: declarations)
        list.flags |= flags
        return list
    }
}
