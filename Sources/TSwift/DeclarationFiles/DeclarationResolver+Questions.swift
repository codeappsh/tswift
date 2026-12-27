extension DeclarationResolver {
    func isLateBound(_ node: Node) -> Bool {
        if node.isNone {
            return false
        }
        if !isParseTreeNode(node) {
            return false
        }
        let symbol = checker.getSymbolOfDeclaration(node)
        if symbol.isNone {
            return false
        }
        return symbol.checkFlags.has(.late)
    }

    func getEnumMemberValue(_ node: Node) -> EvaluationResult {
        if !isParseTreeNode(node) {
            return EvaluationResult()
        }
        checker.computeEnumMemberValues(node.parent)
        if !checker.enumMemberLinks.has(node) {
            return EvaluationResult()
        }
        return checker.enumMemberLinks.get(node).value
    }

    func isDeclarationVisible(_ node: Node) -> Bool {
        return checker.isDeclarationVisible(node)
    }

    func precalculateDeclarationEmitVisibility(_ file: SourceFileNode) {
        if checker.filesWithMarkedAliases.contains(file.node) {
            return
        }
        checker.filesWithMarkedAliases.insert(file.node)
        // import a = a.b.c statement to chain into exposing a statement in a sibling scope,
        // it could at least be pushed into scope entry -  then it wouldn't need to be recursive.
        _ = file.node.forEachChild(aliasMarkingVisitorWorker)
    }

    func aliasMarkingVisitorWorker(_ node: Node) -> Bool {
        switch node.kind {
        case .binaryExpression:
            if isCommonJSModuleExports(node) && node.asBinaryExpression.right.kind == .identifier {
                markLinkedAliases(node.asBinaryExpression.right)
            }
        case .exportAssignment:
            if node.expression.kind == .identifier {
                markLinkedAliases(node.expression)
            }
        case .exportSpecifier:
            markLinkedAliases(node.propertyNameOrName)
        default:
            break
        }
        return node.forEachChild(aliasMarkingVisitorWorker)
    }

    // Sets the isVisible link on statements the Identifier or ExportName node points at
    // Follows chains of import d = a.b.c
    func markLinkedAliases(_ node: Node) {
        var exportSymbol: Symbol = .none
        if node.kind != .stringLiteral && node.parent.exists && (node.parent.kind == .exportAssignment || isCommonJSModuleExports(node.parent)) {
            exportSymbol = checker.resolveName(node, node.text, .value | .type | .namespace | .alias, nil, false, false)
        } else if node.parent.kind == .exportSpecifier {
            exportSymbol = checker.getTargetOfExportSpecifier(node.parent, .value | .type | .namespace | .alias, false)
        }
        let visited = Map<Int, Bool>.make()  // guard against circular imports
        while exportSymbol.exists {
            let (_, seen) = visited.lookup(Int(exportSymbol.raw))
            if seen {
                break
            }
            visited[Int(exportSymbol.raw)] = true
            var nextSymbol: Symbol = .none
            for declaration in exportSymbol.declarationList {
                checker.declarationVisibility.get(declaration).isVisible = .true
                if isInternalModuleImportEqualsDeclaration(declaration) {
                    // Add the referenced top container visible
                    let internalModuleReference = declaration.asImportEqualsDeclaration.moduleReference
                    let firstIdentifier = getFirstIdentifier(internalModuleReference)
                    let importSymbol = checker.resolveName(declaration, firstIdentifier.text, .value | .type | .namespace | .alias, nil, false, false)
                    nextSymbol = importSymbol
                }
            }
            exportSymbol = nextSymbol
        }
    }

    func isEntityNameVisible(_ entityName: Node, _ enclosingDeclaration: Node) -> SymbolAccessibilityResult {
        return checker.isEntityNameVisible(entityName, enclosingDeclaration, true)
    }

    func isImplementationOfOverload(_ node: Node) -> Bool {
        if !isParseTreeNode(node) {
            return false
        }
        if node.body.isPresent {
            if node.kind == .getAccessor || node.kind == .setAccessor {
                return false  // Get or set accessors can never be overload implementations, but can have up to 2 signatures
            }
            let symbol = checker.getSymbolOfDeclaration(node)
            let signaturesOfSymbol = checker.getSignaturesOfSymbol(symbol)
            // If this function body corresponds to function with multiple signature, it is implementation of overload
            // e.g.: function foo(a: string): string;
            //       function foo(a: number): number;
            //       function foo(a: any) { // This is implementation of the overloads
            //           return a;
            //       }
            if signaturesOfSymbol.count > 1 {
                return true
            }
            // If there is single signature for the symbol, it is overload if that signature isn't coming from the node
            // e.g.: function foo(a: string): string;
            //       function foo(a: any) { // This is implementation of the overloads
            //           return a;
            //       }
            if signaturesOfSymbol.count == 1 {
                let signature = signaturesOfSymbol[0]
                if signature == checker.getSignatureOfFullSignatureType(node) {
                    return false
                }
                let declaration = signature.declaration
                if declaration != node && !declaration.flags.has(.jsDoc) {
                    return true
                }
            }
        }
        return false
    }

    func isImportRequiredByAugmentation(_ decl: ImportDeclaration) -> Bool {
        if !isParseTreeNode(decl.node) {
            return false
        }
        let file = decl.node.sourceFile
        if file.symbol.isNone {
            // script file
            return false
        }
        let importTarget = getExternalModuleFileFromDeclaration(decl.node)
        if importTarget.isNone {
            return false
        }
        if importTarget == file {
            return false
        }
        let exports = checker.getExportsOfModule(file.symbol)
        for s in exports.symbols {
            let merged = checker.getMergedSymbol(s)
            if merged != s {
                if !merged.declarationList.isEmpty {
                    for d in merged.declarationList {
                        let declFile = d.sourceFile
                        if declFile == importTarget {
                            return true
                        }
                    }
                }
            }
        }
        return false
    }

    func isDefinitelyReferenceToGlobalSymbolObject(_ node: Node) -> Bool {
        if !(node.kind == .propertyAccessExpression) || !(node.name.kind == .identifier) || !(node.expression.kind == .propertyAccessExpression) && !(node.expression.kind == .identifier) {
            return false
        }
        if node.expression.kind == .identifier {
            if node.expression.text != "Symbol" {
                return false
            }
            // Exactly `Symbol.something` and `Symbol` either does not resolve or definitely resolves to the global Symbol
            return checker.getResolvedSymbol(node.expression) == checker.getGlobalSymbol(Text("Symbol"), .value | .exportValue, nil)
        }
        if node.expression.expression.kind != .identifier || node.expression.expression.text != "globalThis" || node.expression.name.text != "Symbol" {
            return false
        }
        // Exactly `globalThis.Symbol.something` and `globalThis` resolves to the global `globalThis`
        return checker.getResolvedSymbol(node.expression.expression) == checker.globalThisSymbol
    }

    func requiresAddingImplicitUndefined(_ declaration: Node, _ symbol: Symbol, _ enclosingDeclaration: Node) -> Bool {
        if !isParseTreeNode(declaration) {
            return false
        }
        return checker.requiresAddingImplicitUndefined(declaration, symbol, enclosingDeclaration)
    }

    func isOptionalParameter(_ node: Node) -> Bool {
        return checker.isOptionalParameter(node)
    }

    func isLiteralConstDeclaration(_ node: Node) -> Bool {
        if !isParseTreeNode(node) {
            return false
        }
        if isDeclarationReadonly(node) || node.kind == .variableDeclaration && isVarConst(node) {
            let s = checker.getSymbolOfDeclaration(node)
            if s.isNone {
                return false
            }
            return isFreshLiteralType(checker.getTypeOfSymbol(s))
        }
        return false
    }

    func isExpandoFunctionDeclaration(_ node: Node) -> Bool {
        if !isParseTreeNode(node) {
            return false
        }
        // this is substantially different from strada, but so is expando property checking
        let props = getPropertiesOfContainerFunction(node)
        for p in props {
            if isExpandoPropertyDeclaration(p.valueDeclaration) {
                return true
            }
        }
        return false
    }

    func isSymbolAccessible(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags, _ shouldComputeAliasToMarkVisible: Bool) -> SymbolAccessibilityResult {
        return checker.isSymbolAccessible(symbol, enclosingDeclaration, meaning, shouldComputeAliasToMarkVisible)
    }

    func getExternalModuleFileFromDeclaration(_ declaration: Node) -> SourceFileNode {
        if !isParseTreeNode(declaration) {
            return .none
        }
        return checker.getExternalModuleFileFromDeclaration(declaration)
    }

    // IsNameResolvable returns `true` if the given `name` resolves to any symbol at `location`
    func isNameResolvable(_ location: Node, _ name: Text) -> Bool {
        let symbol = checker.resolveName(location, name, .value | .type | .namespace, nil, false, false)
        return symbol.exists
    }

    func getElementAccessExpressionName(_ expression: ElementAccessExpression) -> Text {
        if !isParseTreeNode(expression.node) {
            return Text.none
        }
        return checker.tryGetElementAccessExpressionName(expression).0
    }

    func getEffectiveDeclarationFlags(_ node: Node, _ flags: ModifierFlags) -> ModifierFlags {
        return checker.getEffectiveDeclarationFlags(node, flags)
    }

    func getPropertiesOfContainerFunction(_ node: Node) -> Slice<Symbol> {
        if node.isNone {
            return Slice<Symbol>.empty
        }
        let s = checker.getSymbolOfDeclaration(node)
        if s.isNone {
            return Slice<Symbol>.empty
        }
        return checker.getPropertiesOfType(checker.getTypeOfSymbol(s))
    }

    // IsThisPropertyAssignmentDeclarationRedundant reports whether a JS `this.<name> = ...` expando
    // assignment should be omitted from declaration emit because the member it would synthesize is
    // already provided by an `extends` base type. This mirrors the skip condition in the checker's
    // serializePropertySymbol: an inherited member is redundant when it is identical to the assigned
    // one (same readonly-ness, optionality and type). Inherited accessors and methods are always
    // treated as redundant here, since accessors merge oddly with value assignments (and run via the
    // accessor at runtime), and `this`-expando props carry the ReplaceableByMethod contract, so a
    // rebind such as `this.method = this.method.bind(this)` must not override the base method.
    //
    // Only `extends` base types are considered. Members coming from `implements` clauses are not
    // inherited, so the class must redeclare them, and they are always emitted.
    func isThisPropertyAssignmentDeclarationRedundant(_ node: Node) -> Bool {
        if node.isNone {
            return false
        }
        let s = checker.getSymbolOfDeclaration(node)
        if s.isNone || s.parent.isNone {
            return false
        }
        let parentType = checker.getDeclaredTypeOfSymbol(s.parent)
        if parentType.isNone {
            return false
        }
        for base in checker.getBaseTypes(parentType) {
            let baseProp = checker.getPropertyOfType(base, s.name)
            if baseProp.isNone {
                continue
            }
            if baseProp.flags.has(.accessor | .method | .function) {
                return true
            }
            if checker.isReadonlySymbol(baseProp) == checker.isReadonlySymbol(s) && (s.flags & .optional) == (baseProp.flags & .optional) && checker.isTypeIdenticalTo(checker.getTypeOfSymbol(s), checker.getTypeOfSymbol(baseProp)) {
                return true
            }
        }
        return false
    }
}

func isCommonJSModuleExports(_ node: Node) -> Bool {
    if node.kind == .binaryExpression && node.parent.kind == .expressionStatement && node.parent.parent.kind == .sourceFile && node.parent.parent.asSourceFile.commonJSModuleIndicator.exists {
        switch getAssignmentDeclarationKind(node) {
        case .moduleExports, .exportsProperty:
            return true
        default:
            break
        }
    }
    return false
}
