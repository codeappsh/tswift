/// What to do at each node, before going into its children.
extension Binder {
    mutating func bind(_ node: Node) {
        if node.isNone { return }
        let kind = node.kind
        if kind == .identifier {
            node.asIdentifier.flowNode = flow.current
            if WellKnown.kind(of: node.asIdentifier.text) != .identifier { checkReservedName(node) }
        } else if kind <= .lastToken {
            bindToken(node)
        } else if kind.onlyHasChildren, flow.current != unreachable, !isInAssignmentPattern {
            bindChildrenNotingErrors(of: node) { $0.bindEachChild(node) }
        } else {
            bindDeclaration(node)
            let containerFlags = node.containerFlags
            bindChildrenNotingErrors(of: node) {
                if containerFlags.isEmpty { $0.bindChildren(node) } else { $0.bindContainer(node, containerFlags) }
            }
        }
        if _slowPath(node.flags.has(.thisNodeHasError)) {
            node.flags |= .thisNodeOrAnySubNodesHasError
            seenParseError = true
        }
    }

    /// Marks the node if there is a syntax error anywhere below it.
    @inline(__always)
    private mutating func bindChildrenNotingErrors(of node: Node, _ bindChildren: (inout Self) -> Void) {
        let saved = seenParseError
        seenParseError = false
        bindChildren(&self)
        if _slowPath(seenParseError) { node.flags |= .thisNodeOrAnySubNodesHasError }
        seenParseError = seenParseError || saved
    }

    mutating func bind(_ nodes: NodeList) {
        for node in nodes { bind(node) }
    }

    mutating func bindEachChild(_ node: Node) {
        node.forEachChild { bind($0); return false }
    }

    private mutating func bindToken(_ node: Node) {
        switch node.kind {
        case .thisKeyword:
            seenThis = true
            node.asKeywordExpression.flowNode = flow.current
        case .superKeyword: node.asKeywordExpression.flowNode = flow.current
        case .privateIdentifier: checkPrivateName(node)
        default: break
        }
    }

    private mutating func bindDeclaration(_ node: Node) {
        switch node.kind {
        case .qualifiedName:
            if flow.current.exists, node.isPartOfTypeQuery { node.asQualifiedName.flowNode = flow.current }
        case .metaProperty: node.asMetaProperty.flowNode = flow.current
        case .propertyAccessExpression, .elementAccessExpression:
            if flow.current.exists, node.isNarrowableReference { node.flowNode = flow.current }
        case .binaryExpression: bindAssignmentDeclaration(node); checkAssignedName(node)
        case .callExpression: if isJavaScript { bindJavaScriptCall(node) }

        case .catchClause: checkCatchClause(node)
        case .deleteExpression: checkDelete(node)
        case .postfixUnaryExpression: checkEvalOrArguments(node, node.asPostfixUnaryExpression.operand)
        case .prefixUnaryExpression:
            if node.asPrefixUnaryExpression.operatorKind.isIncrementOrDecrement {
                checkEvalOrArguments(node, node.asPrefixUnaryExpression.operand)
            }
        case .withStatement: errorOnFirstToken(.x_with_statements_are_not_allowed_in_strict_mode, node)
        case .labeledStatement: checkLabeledStatement(node)

        case .thisType: seenThis = true
        case .typeParameter: bindTypeParameter(node)
        case .parameter: bindParameter(node)
        case .variableDeclaration: bindVariable(node)
        case .bindingElement:
            node.asBindingElement.flowNode = flow.current
            bindVariable(node)

        case .propertyDeclaration, .propertySignature: bindProperty(node)
        case .propertyAssignment, .shorthandPropertyAssignment: bindMember(node, .property, .propertyExcludes)
        case .enumMember: bindMember(node, .enumMember, .enumMemberExcludes)
        case .callSignature, .constructSignature, .indexSignature: declareInContainer(node, .signature, .none)
        case .methodDeclaration, .methodSignature:
            let isInLiteral = node.kind == .methodDeclaration && node.parent.kind == .objectLiteralExpression
            bindMember(node, .method | node.optionalSymbolFlag, isInLiteral ? .value : .methodExcludes)
        case .constructor: declareInContainer(node, .constructor, .none)
        case .getAccessor: bindMember(node, .getAccessor, .getAccessorExcludes)
        case .setAccessor: bindMember(node, .setAccessor, .setAccessorExcludes)

        case .functionDeclaration: bindFunctionDeclaration(node)
        case .functionExpression, .arrowFunction: bindFunctionExpression(node)
        case .functionType, .constructorType: bindFunctionType(node)
        case .typeLiteral, .mappedType: declareAnonymous(node, .typeLiteral, SymbolName.type)
        case .objectLiteralExpression: declareAnonymous(node, .objectLiteral, SymbolName.object)
        case .classExpression, .classDeclaration: bindClass(node)
        case .interfaceDeclaration: declareInBlock(node, .interface, .interfaceExcludes)
        case .typeAliasDeclaration: declareInBlock(node, .typeAlias, .typeAliasExcludes)
        // At the top level these wait until it is known whether the file is a CommonJS module.
        case .jsTypeAliasDeclaration:
            if blockContainer.kind != .sourceFile { declareInBlock(node, .typeAlias, .typeAliasExcludes) }
        case .enumDeclaration:
            if node.isConstEnum { declareInBlock(node, .constEnum, .constEnumExcludes) }
            else { declareInBlock(node, .regularEnum, .regularEnumExcludes) }

        case .moduleDeclaration: bindModule(node)
        case .importEqualsDeclaration, .namespaceImport, .importSpecifier, .exportSpecifier:
            declareInContainer(node, .alias, .aliasExcludes)
        case .importClause: if node.asImportClause.name.exists { declareInContainer(node, .alias, .aliasExcludes) }
        case .namespaceExportDeclaration: bindNamespaceExport(node)
        case .exportDeclaration: bindExportDeclaration(node)
        case .exportAssignment: bindExportAssignment(node)
        case .sourceFile: bindSourceFileSymbol()

        case .jsxAttributes: declareAnonymous(node, .objectLiteral, SymbolName.jsxAttributes)
        case .jsxAttribute: declareInContainer(node, .property, .propertyExcludes)
        default: break
        }
    }
}

extension Kind {
    /// The binder has nothing to do at these nodes themselves. They are more than half of all nodes
    /// with children, so they skip the switches over all kinds.
    fileprivate var onlyHasChildren: Bool {
        switch self {
        case .typeReference, .unionType, .intersectionType, .arrayType, .tupleType, .namedTupleMember, .literalType,
             .parenthesizedType, .typeOperator, .typeQuery, .indexedAccessType, .conditionalType, .inferType, .restType,
             .optionalType, .typePredicate, .importType, .templateLiteralType, .templateLiteralTypeSpan,
             .heritageClause, .expressionWithTypeArguments, .variableDeclarationList, .namedImports, .namedExports,
             .templateExpression, .templateSpan, .asExpression, .awaitExpression, .newExpression, .typeOfExpression,
             .parenthesizedExpression, .computedPropertyName, .spreadAssignment,
             .jsxElement, .jsxOpeningElement, .jsxSelfClosingElement, .jsxClosingElement, .jsxFragment, .jsxExpression: true
        default: false
        }
    }
}

extension Node {
    fileprivate var optionalSymbolFlag: SymbolFlags { postfixToken.kind == .questionToken ? .optional : .none }
}

// MARK: Declarations

extension Binder {
    /// Async functions need helpers in older targets, so the file remembers that it has some.
    private mutating func noteAsync(_ node: Node) {
        if !isDeclarationFile, !node.flags.has(.ambient), node.isAsyncFunction { emitFlags |= .hasAsyncFunctions }
    }

    private mutating func bindProperty(_ node: Node) {
        let isAccessor = node.kind == .propertyDeclaration && node.hasModifier(.accessor)
        bindMember(node, (isAccessor ? .accessor : .property) | node.optionalSymbolFlag,
                   isAccessor ? .accessorExcludes : .propertyExcludes)
    }

    private mutating func bindMember(_ node: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) {
        noteAsync(node)
        if flow.current.exists, node.isExpressionMember { node.flowNode = flow.current }
        if node.hasDynamicName {
            declareAnonymous(node, flags, SymbolName.computed)
        } else {
            declareInContainer(node, flags, excludes)
        }
    }

    private mutating func bindFunctionDeclaration(_ node: Node) {
        noteAsync(node)
        if !node.flags.has(.ambient) { checkEvalOrArguments(node, node.asFunctionDeclaration.name) }
        declareInBlock(node, .function, .functionExcludes)
    }

    private mutating func bindFunctionExpression(_ node: Node) {
        noteAsync(node)
        node.flowNode = flow.current
        var name = SymbolName.function
        if node.kind == .functionExpression, node.asFunctionExpression.name.exists {
            if !node.flags.has(.ambient) { checkEvalOrArguments(node, node.asFunctionExpression.name) }
            name = node.asFunctionExpression.name.text
        }
        declareAnonymous(node, .function, name)
    }

    /// `(a) => b` as a type is bound like `{ (a): b }`, so the checker cannot tell them apart.
    private mutating func bindFunctionType(_ node: Node) {
        let signature = makeSymbol(.signature, declarationName(node))
        addDeclaration(node, to: signature, .signature)
        let literal = makeSymbol(.typeLiteral, SymbolName.type)
        addDeclaration(node, to: literal, .typeLiteral)
        members(of: literal).add(signature.name, signature, in: &arena)
    }

    private mutating func bindClass(_ node: Node) {
        let name = node.name
        if !node.flags.has(.ambient) { checkEvalOrArguments(node, name) }
        if node.kind == .classDeclaration {
            declareInBlock(node, .class, .classExcludes)
        } else {
            declareAnonymous(node, .class, name.exists ? name.text : SymbolName.class)
        }
        addPrototype(to: node.symbol)
    }

    /// Every class has a static `prototype`. A module merged with the class may not export another.
    private mutating func addPrototype(to symbol: Symbol) {
        let prototype = makeSymbol(.property | .prototype, SymbolName.prototype)
        let exports = exports(of: symbol)
        let existing = exports[SymbolName.prototype]
        if existing.exists, !existing.declarations.isEmpty {
            error(.duplicate_identifier_0, existing.declarations.first, ["prototype"])
        }
        exports.set(SymbolName.prototype, prototype, in: &arena)
        prototype.parent = symbol
    }

    private mutating func bindVariable(_ node: Node) {
        let name = node.name
        checkEvalOrArguments(node, name)
        if name.isNone || name.isBindingPattern { return }
        if isJavaScript, node.isInitializedToRequire {
            declareInContainer(node, .alias, .aliasExcludes)
        } else if node.isBlockOrCatchScoped {
            declareInBlock(node, .blockScopedVariable, .blockScopedVariableExcludes)
        } else {
            // `function f([a, a]) {}` repeats a parameter, which `var [a, a]` may do.
            let isParameter = node.rootDeclaration.kind == .parameter
            declareInContainer(node, .functionScopedVariable, isParameter ? .parameterExcludes : .functionScopedVariableExcludes)
        }
    }

    private mutating func bindParameter(_ node: Node) {
        let parameter = node.asParameterDeclaration
        if !node.flags.has(.ambient) { checkEvalOrArguments(node, parameter.name) }
        if parameter.name.isBindingPattern {
            declareAnonymous(node, .functionScopedVariable, patternParameterName(node))
        } else {
            declareInContainer(node, .functionScopedVariable, .parameterExcludes)
        }
        if node.isParameterProperty {
            let owner = node.parent.parent.symbol
            let flags: SymbolFlags = parameter.questionToken.exists ? .property | .optional : .property
            declare(node, in: members(of: owner), parent: owner, flags, .propertyExcludes)
        }
    }

    private mutating func bindTypeParameter(_ node: Node) {
        guard node.parent.kind == .inferType else {
            declareInContainer(node, .typeParameter, .typeParameterExcludes)
            return
        }
        // `infer T` belongs to the conditional type whose `extends` part it is in.
        var part = node.parent
        while part.exists, part.parent.kind != .conditionalType || part.parent.asConditionalTypeNode.extendsType != part {
            part = part.parent
        }
        if part.exists {
            declare(node, in: locals(of: part.parent), parent: .none, .typeParameter, .typeParameterExcludes)
        } else {
            declareAnonymous(node, .typeParameter, declarationName(node))
        }
    }
}
