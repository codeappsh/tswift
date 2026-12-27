/// What an error says, as it was before something nested came up.
struct SavedContext {
    let diagnosticContext: AccessibilityContext
    let errorNameNode: Node
    let suppressNewDiagnosticContexts: Bool
}

extension DeclarationTransformer {
    func setupDiagnosticContext(_ input: Node) -> SavedContext {
        let canProduceDiagnostic = canProduceDiagnostics(input)
        let saved = SavedContext(diagnosticContext: state.diagnosticContext, errorNameNode: state.errorNameNode, suppressNewDiagnosticContexts: suppressNewDiagnosticContexts)
        let shouldEnterSuppressNewDiagnosticsContextContext = (input.kind == .typeLiteral || input.kind == .mappedType) && !(input.parent.kind == .typeAliasDeclaration || input.parent.kind == .jsTypeAliasDeclaration)
        if canProduceDiagnostic && !suppressNewDiagnosticContexts {
            state.diagnosticContext = .declaration(input)
        }
        if shouldEnterSuppressNewDiagnosticsContextContext {
            suppressNewDiagnosticContexts = true
        }
        return saved
    }

    func restoreDiagnosticContext(_ saved: SavedContext) {
        state.diagnosticContext = saved.diagnosticContext
        state.errorNameNode = saved.errorNameNode
        suppressNewDiagnosticContexts = saved.suppressNewDiagnosticContexts
    }

    func checkName(_ node: Node) {
        let oldDiag = state.diagnosticContext
        if !suppressNewDiagnosticContexts {
            state.diagnosticContext = .name(node)
        }
        state.errorNameNode = node.name
        assert(hasDynamicName(node))  // Should only be called with dynamic names
        let entityName = node.name.expression
        checkEntityNameVisibility(entityName, enclosingDeclaration)
        if !suppressNewDiagnosticContexts {
            state.diagnosticContext = oldDiag
        }
        state.errorNameNode = .none
    }

    func checkEntityNameVisibility(_ entityName: Node, _ enclosingDeclaration: Node) {
        let visibilityResult = resolver.isEntityNameVisible(entityName, enclosingDeclaration)
        tracker.handleSymbolAccessibilityError(visibilityResult)
    }
}
