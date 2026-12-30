extension NodeBuilder {
    func indexInfoToIndexSignatureDeclaration(_ info: IndexInfo, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.indexInfoToIndexSignatureDeclarationHelper(info, .none))
    }

    func serializeReturnTypeForSignature(_ signatureDeclaration: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        let signature = impl.ch.getSignatureFromDeclaration(signatureDeclaration)
        let (_, cleanup) = impl.enterSignatureScope(signature)
        let result = impl.serializeReturnTypeForSignature(signature, true)
        cleanup()
        return exitContext(result)
    }

    func serializeTypeParametersForSignature(_ signatureDeclaration: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Slice<Node> {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        let symbol = impl.ch.getSymbolOfDeclaration(signatureDeclaration)
        let typeParams = symbolToTypeParameterDeclarations(symbol, enclosingDeclaration, flags, internalFlags, tracker)
        return exitContextSlice(typeParams)
    }

    func serializeTypeForDeclaration(_ declaration: Node, _ symbol: Symbol, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.serializeTypeForDeclaration(declaration, .none, symbol, true))
    }

    func serializeTypeForExpression(_ expr: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.serializeTypeForExpression(expr))
    }

    func signatureToSignatureDeclaration(_ signature: Signature, _ kind: Kind, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.signatureToSignatureDeclarationHelper(signature, kind, SignatureOptions()))
    }

    func symbolToEntityName(_ symbol: Symbol, _ meaning: SymbolFlags, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.symbolToName(symbol, meaning, false))
    }

    func symbolToExpression(_ symbol: Symbol, _ meaning: SymbolFlags, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.symbolToExpression(symbol, meaning))
    }

    func symbolToNode(_ symbol: Symbol, _ meaning: SymbolFlags, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.symbolToNode(symbol, meaning))
    }

    func symbolToParameterDeclaration(_ symbol: Symbol, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.symbolToParameterDeclaration(symbol, false))
    }

    func symbolToTypeParameterDeclarations(_ symbol: Symbol, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Slice<Node> {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContextSlice(impl.symbolToTypeParameterDeclarations(symbol))
    }

    func typeParameterToDeclaration(_ parameter: Type, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.typeParameterToDeclaration(parameter))
    }

    func typePredicateToTypePredicateNode(_ predicate: TypePredicate, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.typePredicateToTypePredicateNode(predicate))
    }

    func typeToTypeNode(_ typ: Type, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.typeToTypeNode(typ))
    }

    func tryJSTypeNodeToTypeNode(_ node: Node, _ enclosingDeclaration: Node, _ flags: NodeBuilderFlags, _ internalFlags: NodeBuilderInternalFlags, _ tracker: SymbolTracker?) -> Node {
        enterContext(enclosingDeclaration, flags, internalFlags, tracker)
        return exitContext(impl.tryJSTypeNodeToTypeNode(node))
    }
}
