func isPrimitiveLiteralValue(_ node: Node, _ includeBigInt: Bool) -> Bool {
    switch node.kind {
    case .trueKeyword, .falseKeyword, .numericLiteral, .stringLiteral, .noSubstitutionTemplateLiteral:
        return true
    case .bigIntLiteral:
        return includeBigInt
    case .prefixUnaryExpression:
        if node.asPrefixUnaryExpression.operatorKind == .minusToken {
            return node.asPrefixUnaryExpression.operand.kind == .numericLiteral || (includeBigInt && node.asPrefixUnaryExpression.operand.kind == .bigIntLiteral)
        }
        if node.asPrefixUnaryExpression.operatorKind == .plusToken {
            return node.asPrefixUnaryExpression.operand.kind == .numericLiteral
        }
        return false
    default:
        return false
    }
}

func isVariableParameterOrProperty(_ node: Node) -> Bool {
    switch node.kind {
    case .variableDeclaration, .parameter, .propertySignature, .propertyDeclaration:
        return true
    default:
        return false
    }
}

func createModifiersFromModifierFlags(_ flags: ModifierFlags, _ createModifier: (Kind) -> Node) -> Slice<Node> {
    var result: Slice<Node> = .none
    if flags.has(.export) {
        result.append(createModifier(.exportKeyword))
    }
    if flags.has(.ambient) {
        result.append(createModifier(.declareKeyword))
    }
    if flags.has(.default) {
        result.append(createModifier(.defaultKeyword))
    }
    if flags.has(.const) {
        result.append(createModifier(.constKeyword))
    }
    if flags.has(.public) {
        result.append(createModifier(.publicKeyword))
    }
    if flags.has(.private) {
        result.append(createModifier(.privateKeyword))
    }
    if flags.has(.protected) {
        result.append(createModifier(.protectedKeyword))
    }
    if flags.has(.abstract) {
        result.append(createModifier(.abstractKeyword))
    }
    if flags.has(.static) {
        result.append(createModifier(.staticKeyword))
    }
    if flags.has(.override) {
        result.append(createModifier(.overrideKeyword))
    }
    if flags.has(.readonly) {
        result.append(createModifier(.readonlyKeyword))
    }
    if flags.has(.accessor) {
        result.append(createModifier(.accessorKeyword))
    }
    if flags.has(.async) {
        result.append(createModifier(.asyncKeyword))
    }
    if flags.has(.in) {
        result.append(createModifier(.inKeyword))
    }
    if flags.has(.out) {
        result.append(createModifier(.outKeyword))
    }
    return result
}

func modifiersToFlags(_ modifiers: Slice<Node>) -> ModifierFlags {
    var flags: ModifierFlags = .none
    for modifier in modifiers {
        flags |= modifierToFlag(modifier.kind)
    }
    return flags
}

func hasInferredType(_ node: Node) -> Bool {
    // Debug.type<HasInferredType>(node); // !!!
    switch node.kind {
    case .parameter, .propertySignature, .propertyDeclaration, .bindingElement, .propertyAccessExpression, .elementAccessExpression, .binaryExpression, .callExpression, .variableDeclaration, .exportAssignment, .propertyAssignment, .shorthandPropertyAssignment, .jsDocParameterTag, .jsDocPropertyTag:
        return true
    default:
        // assertType<never>(node); // !!!
        return false
    }
}

func isParseTreeNode(_ node: Node) -> Bool {
    return !node.flags.has(.synthesized)
}

func isImplicitlyExportedJSDocDeclaration(_ node: Node) -> Bool {
    if !(node.parent.kind == .sourceFile) || !isExternalOrCommonJSModule(node.parent.asSourceFile) {
        return false
    }
    if node.kind == .jsTypeAliasDeclaration {
        return true
    }
    // A reparsed ModuleDeclaration synthesized from a JSDoc @typedef/@callback
    // dotted name should also be treated as implicitly exported in modules.
    return node.kind == .moduleDeclaration && node.flags.has(.reparsed)
}

func isLateVisibilityPaintedStatement(_ node: Node) -> Bool {
    switch node.kind {
    case .importDeclaration, .jsImportDeclaration, .importEqualsDeclaration, .variableStatement, .classDeclaration, .functionDeclaration, .moduleDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .interfaceDeclaration, .enumDeclaration:
        return true
    default:
        return false
    }
}
