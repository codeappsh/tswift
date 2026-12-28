/// Every name that can be used at the cursor.
extension CompletionSearch {
    func collectNames() -> Outcome {
        group = .global
        keywords = isInFunctionBody ? .functionBody : .all
        allowsNewNames = newNamesAllowed
        let scope = scopeAroundCursor
        let meaning: SymbolFlags = (isTypeExpected ? .none : .value) | .type | .namespace | .alias
        // With nothing typed yet, there is no name whose use could tell.
        let isTyping = previousToken.exists && previousToken.kind == .identifier
        let needsValue = isTyping ? !isValidTypeOnlyAliasUseSite(previousToken) : !isTypeExpected
        for symbol in checker.getSymbolsInScope(scope, meaning) {
            let isOwn = checker.isArgumentsSymbol(symbol) || symbol.isDeclared(in: file)
            let isTypeOnly = needsValue && !symbol.flags.has(.value) && symbol.declarationList.some(isTypeOnlyImportDeclaration)
            // An `@import` in a comment cannot be made one for values.
            if isTypeOnly, isJavaScript { continue }
            add(symbol, isOwn ? .normal : .global, isTypeOnly ? .typeOnlyImport : [])
        }
        if scope.kind != .sourceFile { collectMembersOfThis(scope) }
        takesImports = true
        if isTypeExpected {
            keywords = contextToken.exists && isAssertionExpression(contextToken.parent) ? .assertion : .type
        }
        return .found
    }

    /// Members of `this` are suggested without having to type `this.` first.
    private func collectMembersOfThis(_ scope: Node) {
        let type = checker.tryGetThisTypeAtEx(scope, false, scope.parent.isClassLike ? scope : .none)
        guard type.exists, !isGlobalThis(type) else { return }
        for property in allProperties(of: type) { add(property, .classMember, .this) }
    }

    private func isGlobalThis(_ type: Type) -> Bool {
        ["self", "global", "globalThis"].contains { name in
            let symbol = checker.getGlobalSymbol(Text(name), .value, nil)
            return symbol.exists && checker.getTypeOfSymbolAtLocation(symbol, file.node) == type
        }
    }

    /// The innermost node whose names can be used at the cursor.
    private var scopeAroundCursor: Node {
        // Right after a word, its start counts: in `x => x|`, the cursor is outside of the function already.
        let pos = previousToken != contextToken ? navigator.start(of: previousToken) : position
        var scope = contextToken
        while scope.exists, !navigator.isIn(scope, pos) { scope = scope.parent }
        return scope.exists ? scope : file.node
    }

    private var isInFunctionBody: Bool {
        var (node, inner) = (contextToken, Node.none)
        while node.exists, !node.isClassLike {
            if inner.exists, isFunctionLikeDeclaration(node), node.body == inner { return true }
            (node, inner) = (node.parent, node)
        }
        return false
    }

    // MARK: Leaving out

    /// The parameter or variable that is being declared at the cursor. It cannot be used in there.
    var declarationAroundCursor: Node {
        guard contextToken.exists else { return .none }
        func closest(_ start: Node, _ isWanted: (Node) -> Bool) -> Node {
            var node = start
            while node.exists, !isFunctionBlock(node), !node.isArrowFunctionBody, !isBindingPattern(node) {
                if isWanted(node) { return node }
                node = node.parent
            }
            return .none
        }
        let parameter = closest(contextToken) {
            ($0.kind == .parameter || $0.kind == .typeParameter) && $0.parent.kind != .indexSignature
        }
        return parameter.exists ? parameter : closest(location) { $0.kind == .variableDeclaration }
    }

    /// Whether a name makes sense here. `declaration` is what is being declared.
    func fits(_ candidate: NameCandidate, declaring declaration: Node) -> Bool {
        let symbol = candidate.symbol
        if location.parent.exists, location.parent.kind == .exportAssignment { return true }
        if declaration.exists, isUnusable(symbol, in: declaration) { return false }
        let target = skipAlias(symbol, checker)
        // A global from `export as namespace` cannot be used in a module, which has to import it.
        if file.externalModuleIndicator.exists, program.options.allowUmdGlobalAccess != .true, symbol != target,
           candidate.rank == .global, symbol.parent.exists, isExternalModuleSymbol(symbol.parent) { return false }
        if location.isRightOfInternalImport { return meanings(of: symbol, target).has(.namespace) }
        return isTypeExpected ? isType(symbol) : meanings(of: symbol, target).has(.value)
    }

    private func meanings(of symbol: Symbol, _ target: Symbol) -> SymbolFlags {
        let flags = symbol.flags | target.combinedLocalAndExportSymbolFlags
        return symbol.flags.has(.alias) ? flags | checker.getSymbolFlags(symbol) : flags
    }

    /// Variables cannot be used in their own value, nor parameters in the defaults of those before them.
    private func isUnusable(_ symbol: Symbol, in declaration: Node) -> Bool {
        if declaration.kind == .variableDeclaration { return symbol.valueDeclaration == declaration }
        let own = symbol.valueDeclaration.exists ? symbol.valueDeclaration : symbol.declarationList.first
        guard own.exists, own.kind == declaration.kind, own.pos >= declaration.pos else { return false }
        if declaration.kind == .parameter { return own.pos < declaration.parent.parameters.end }
        if own == declaration, contextToken.kind == .extendsKeyword { return true }
        guard isInTypeParameterDefault, declaration.parent.kind != .inferType else { return false }
        let parameters = declaration.parent.typeParameters
        return parameters.exists && own.pos < parameters.end
    }

    private var isInTypeParameterDefault: Bool {
        var node = contextToken
        while node.parent.exists {
            if node.parent.kind == .typeParameter {
                return node.parent.asTypeParameterDeclaration.defaultType == node || node.kind == .equalsToken
            }
            node = node.parent
        }
        return false
    }
}

extension Symbol {
    func isDeclared(in file: SourceFileNode) -> Bool { declarationList.some { $0.sourceFile == file } }
}

extension Node {
    fileprivate var isArrowFunctionBody: Bool {
        parent.exists && parent.kind == .arrowFunction && (parent.body == self || kind == .equalsGreaterThanToken)
    }
}
