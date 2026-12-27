func needsScopeMarker(_ result: Node) -> Bool {
    return !isAnyImportOrReExport(result) && !(result.kind == .exportAssignment) && !hasSyntacticModifier(result, .export) && !isAmbientModule(result)
}

func canHaveLiteralInitializer(_ resolver: DeclarationResolver, _ node: Node) -> Bool {
    switch node.kind {
    case .propertyDeclaration, .propertySignature:
        return resolver.getEffectiveDeclarationFlags(node, .private).isEmpty
    case .parameter, .variableDeclaration:
        return true
    default:
        break
    }
    return false
}

func canProduceDiagnostics(_ node: Node) -> Bool {
    return node.kind == .variableDeclaration || node.kind == .propertyDeclaration || node.kind == .propertySignature || node.kind == .bindingElement || node.kind == .setAccessor || node.kind == .getAccessor || node.kind == .constructSignature || node.kind == .callSignature || node.kind == .methodDeclaration || node.kind == .methodSignature || node.kind == .functionDeclaration || node.kind == .parameter || node.kind == .typeParameter || node.kind == .expressionWithTypeArguments || (node.kind == .typeReference && node.parent.kind == .heritageClause && !(node.parent.parent.kind == .classExpression)) || node.kind == .importEqualsDeclaration || node.kind == .typeAliasDeclaration || node.kind == .jsTypeAliasDeclaration || node.kind == .constructor || node.kind == .indexSignature || node.kind == .propertyAccessExpression || node.kind == .elementAccessExpression || node.kind == .binaryExpression || node.kind == .callExpression
}

func canReuseModifierNodes(_ nodes: Slice<Node>) -> Bool {
    for node in nodes {
        if isModifier(node) && node.flags.has(.reparsed) {
            return false
        }
    }
    return true
}

func isDeclarationAndNotVisible(_ context: EmitContext, _ resolver: DeclarationResolver, _ node: Node) -> Bool {
    var node = node
    node = context.parseNode(node)
    switch node.kind {
    case .functionDeclaration, .moduleDeclaration, .interfaceDeclaration, .classDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .enumDeclaration:
        return !resolver.isDeclarationVisible(node)
    // The following should be doing their own visibility checks based on filtering their members
    case .variableDeclaration:
        return !getBindingNameVisible(resolver, node)
    case .importEqualsDeclaration, .importDeclaration, .jsImportDeclaration, .exportDeclaration, .exportAssignment:
        return false
    case .classStaticBlockDeclaration:
        return true
    default:
        break
    }
    return false
}

func getBindingNameVisible(_ resolver: DeclarationResolver, _ elem: Node) -> Bool {
    if elem.kind == .omittedExpression {
        return false
    }
    // TODO: parseArrayBindingElement _never_ parses out an OmittedExpression anymore, instead producing a nameless binding element
    // Audit if OmittedExpression should be removed
    if elem.name.isNone {
        return false
    }
    if isBindingPattern(elem.name) {
        // If any child binding pattern element has been marked visible (usually by collect linked aliases), then this is visible
        for elem in elem.name.elements.nodes {
            if getBindingNameVisible(resolver, elem) {
                return true
            }
        }
        return false
    } else {
        return resolver.isDeclarationVisible(elem)
    }
}

func isEnclosingDeclaration(_ node: Node) -> Bool {
    return node.kind == .sourceFile || node.kind == .typeAliasDeclaration || node.kind == .jsTypeAliasDeclaration || node.kind == .moduleDeclaration || node.kind == .classDeclaration || node.kind == .interfaceDeclaration || node.isFunctionLike || node.kind == .indexSignature || node.kind == .mappedType || node.kind == .variableDeclaration
}

func isAlwaysType(_ node: Node) -> Bool {
    if node.kind == .interfaceDeclaration {
        return true
    }
    return false
}

func maskModifierFlags(_ node: Node, _ modifierMask: ModifierFlags, _ modifierAdditions: ModifierFlags) -> ModifierFlags {
    var flags = (node.combinedModifierFlags & modifierMask) | modifierAdditions
    if flags.has(.default) && (!flags.has(.export)) {
        // A non-exported default is a nonsequitor - we usually try to remove all export modifiers
        // from statements in ambient declarations; but a default export must retain its export modifier to be syntactically valid
        flags = flags ^ .export
    }
    if flags.has(.default) && flags.has(.ambient) {
        flags = flags ^ .ambient  // `declare` is never required alongside `default` (and would be an error if printed)
    }
    return flags
}

func unwrapParenthesizedExpression(_ o: Node) -> Node {
    var o = o
    while o.kind == .parenthesizedExpression {
        o = o.expression
    }
    return o
}

func isPrivateMethodTypeParameter(_ resolver: DeclarationResolver, _ node: TypeParameterDeclaration) -> Bool {
    return node.node.parent.kind == .methodDeclaration && !resolver.getEffectiveDeclarationFlags(node.node.parent, .private).isEmpty
}

// Returns true if expando properties should be emitted for this function.
// Properties are emitted if any overload in the symbol has a body (implementation).
func shouldEmitFunctionProperties(_ input: FunctionDeclaration) -> Bool {
    if input.body.exists {
        return true
    }
    return !input.symbol.declarationList.every({ decl in !(decl.kind == .functionDeclaration) || decl.asFunctionDeclaration.body.isNone })
}

func isScopeMarker(_ node: Node) -> Bool {
    return node.kind == .exportAssignment || node.kind == .exportDeclaration
}

func hasScopeMarker(_ statements: NodeList) -> Bool {
    if statements.isNone {
        return false
    }
    return statements.nodes.some(isScopeMarker)
}

func isAnyImportOrReExport(_ node: Node) -> Bool {
    switch node.kind {
    case .importDeclaration, .importEqualsDeclaration, .jsImportDeclaration, .exportDeclaration: true
    default: false
    }
}

/// Whether a statement at the top of a file makes it a module.
func isExternalModuleIndicator(_ node: Node) -> Bool {
    isAnyImportOrReExport(node) || node.kind == .exportAssignment || hasSyntacticModifier(node, .export)
}

func isVarUsing(_ node: Node) -> Bool { node.combinedFlags & .blockScoped == .using }
func isVarAwaitUsing(_ node: Node) -> Bool { node.combinedFlags & .blockScoped == .awaitUsing }

/// Literals and keywords, which can be repeated in place of a name for them.
func isSimpleInlineableExpression(_ node: Node) -> Bool {
    node.isStringLiteralLike || node.kind == .numericLiteral || node.kind.isKeyword
}

func isNonContextualKeyword(_ text: Text) -> Bool {
    let kind = WellKnown.kind(of: text)
    return kind.isKeyword && !kind.isBetween(.firstContextualKeyword, .lastContextualKeyword)
}
