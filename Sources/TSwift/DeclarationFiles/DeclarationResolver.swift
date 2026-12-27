/// What the transformer has to ask the checker.
final class DeclarationResolver {
    unowned let checker: Checker
    let context: EmitContext
    let nodeBuilder: NodeBuilder

    init(_ checker: Checker, _ context: EmitContext) {
        self.checker = checker
        self.context = context
        nodeBuilder = NodeBuilder(checker, context)
    }

    @inline(__always) var f: NodeFactory {
        _read { yield context.factory }
        _modify { yield &context.factory }
    }

    // MARK: What names refer to

    func getReferencedValueDeclaration(_ name: Node) -> Node {
        isParseTreeNode(name) ? getReferencedValueDeclarationUnsafe(name) : .none
    }

    func getReferencedValueDeclarationUnsafe(_ name: Node) -> Node {
        var symbol = checker.getResolvedSymbolOrNil(name)
        if symbol.isNone { symbol = checker.resolveName(name, name.text, .exportValue | .value | .alias, nil, false, false) }
        return symbol.exists ? checker.getExportSymbolOfValueSymbolIfExported(symbol).valueDeclaration : .none
    }

    /// For `this.name` and `this[name]`.
    func getReferencedMemberValueDeclaration(_ node: Node) -> Node {
        if !isParseTreeNode(node) { return .none }
        var symbol = checker.getResolvedSymbolOrNil(node)
        if symbol.isNone, node.symbol.exists { symbol = checker.getMergedSymbol(node.symbol) }
        return symbol.exists ? checker.getExportSymbolOfValueSymbolIfExported(symbol).valueDeclaration : .none
    }
}

extension NodeBuilderFlags {
    static var forDeclarationFiles: Self {
        .multilineObjectLiterals | .writeClassExpressionAsTypeLiteral | .useTypeOfFunction | .useStructuralFallback
            | .allowEmptyTuple | .generateNamesForShadowedTypeParams | .noTruncation
    }
}

extension NodeBuilderInternalFlags {
    static var forDeclarationFiles: Self { .allowUnresolvedNames | .rewriteModuleSpecifiers }
}
