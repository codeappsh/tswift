/// Hears which symbols the types in a declaration file need. Reports those that cannot be named there, and
/// remembers statements that have to be kept because of them.
final class DeclarationTracker: SymbolTracker {
    let resolver: DeclarationResolver
    let state: DeclarationState
    private(set) var fallbackStack: [Node] = []
    /// A class expression whose use of itself is only noted.
    var watchedClassSymbol: Symbol = .none
    var classSymbolTracked = false

    init(_ resolver: DeclarationResolver, _ state: DeclarationState) {
        self.resolver = resolver
        self.state = state
    }

    func pushErrorFallbackNode(_ node: Node) { fallbackStack.append(node) }
    func popErrorFallbackNode() { fallbackStack.removeLast() }
    var errorFallbackNode: Node { fallbackStack.last ?? .none }

    @discardableResult
    func trackSymbol(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Bool {
        if symbol.flags.has(.typeParameter) { return false }
        if watchedClassSymbol.exists && symbol == watchedClassSymbol {
            classSymbolTracked = true
            return false
        }
        return handleSymbolAccessibilityError(resolver.isSymbolAccessible(symbol, enclosingDeclaration, meaning, true))
    }

    /// True if an error was reported.
    @discardableResult
    func handleSymbolAccessibilityError(_ result: SymbolAccessibilityResult) -> Bool {
        switch result.accessibility {
        case .accessible:
            // These may have been passed over before. They get another chance.
            for statement in result.aliasesToMakeVisible {
                state.lateMarkedStatements = state.lateMarkedStatements.appendingIfUnique(statement)
            }
            return false
        case .notResolved:
            // The checker reports names that do not exist.
            return false
        case .notAccessible, .cannotBeNamed:
            guard let problem = state.diagnosticContext.problem(for: result) else { return false }
            var arguments: [LiteralValue] = [.string(result.errorSymbolName), .string(result.errorModuleName)]
            if problem.name.exists { arguments.insert(.string(getTextOfNode(problem.name)), at: 0) }
            state.report(result.errorNode.exists ? result.errorNode : problem.node, problem.message, arguments)
            return true
        }
    }
}
