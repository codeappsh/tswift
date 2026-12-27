/// Questions about declarations and their names.
extension Node {
    @inline(__always) var modifierFlags: ModifierFlags { modifiers.modifierFlags }
    @inline(__always) func hasModifier(_ flags: ModifierFlags) -> Bool { modifierFlags.has(flags) }

    var isClassLike: Bool { kind == .classDeclaration || kind == .classExpression }
    var isBindingPattern: Bool { kind == .objectBindingPattern || kind == .arrayBindingPattern }
    var isFunctionExpressionOrArrow: Bool { kind == .functionExpression || kind == .arrowFunction }

    var isFunctionLike: Bool {
        switch kind {
        case .methodSignature, .callSignature, .constructSignature, .indexSignature, .functionType, .constructorType,
             .functionDeclaration, .methodDeclaration, .constructor, .getAccessor, .setAccessor, .functionExpression,
             .arrowFunction: true
        default: false
        }
    }

    var isClassElement: Bool {
        switch kind {
        case .constructor, .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor, .indexSignature,
             .classStaticBlockDeclaration, .semicolonClassElement: true
        default: false
        }
    }

    var isDeclarationStatement: Bool {
        switch kind {
        case .functionDeclaration, .missingDeclaration, .classDeclaration, .interfaceDeclaration, .typeAliasDeclaration,
             .jsTypeAliasDeclaration, .enumDeclaration, .moduleDeclaration, .importDeclaration, .jsImportDeclaration,
             .importEqualsDeclaration, .exportDeclaration, .exportAssignment, .namespaceExportDeclaration: true
        default: false
        }
    }

    /// The nearest class around this node.
    var containingClass: Node {
        var node = parent
        while node.exists, !node.isClassLike { node = node.parent }
        return node
    }

    /// The variable or parameter a binding element is part of.
    var rootDeclaration: Node {
        var node = self
        while node.kind == .bindingElement { node = node.parent.parent }
        return node
    }

    // MARK: Modifiers and flags, with those of the whole variable statement

    var combinedModifierFlags: ModifierFlags {
        var flags = ModifierFlags.none
        visitDeclarationParts { flags |= $0.modifierFlags }
        return flags
    }

    var combinedFlags: NodeFlags {
        var flags = NodeFlags.none
        visitDeclarationParts { flags |= $0.flags }
        return flags
    }

    @inline(__always)
    private func visitDeclarationParts(_ visit: (Node) -> Void) {
        var node = rootDeclaration
        visit(node)
        if node.kind == .variableDeclaration { node = node.parent }
        if node.kind == .variableDeclarationList {
            visit(node)
            node = node.parent
        }
        if node.kind == .variableStatement { visit(node) }
    }

    var isStatic: Bool { isClassElement && hasModifier(.static) || kind == .classStaticBlockDeclaration }

    var isConstEnum: Bool { hasModifier(.const) }

    var isBlockOrCatchScoped: Bool {
        if combinedFlags.has(.blockScoped) { return true }
        let root = rootDeclaration
        return root.kind == .variableDeclaration && root.parent.kind == .catchClause
    }

    /// `constructor(private name: string)`.
    var isParameterProperty: Bool {
        kind == .parameter && hasModifier(.parameterPropertyModifier) && parent.kind == .constructor
    }

    var isAsyncFunction: Bool {
        switch kind {
        case .functionDeclaration, .functionExpression, .arrowFunction, .methodDeclaration:
            hasModifier(.async) && body.exists && asteriskToken.isNone
        default: false
        }
    }

    /// `const a = require("b")` in a JavaScript file.
    var isInitializedToRequire: Bool {
        guard isInJavaScriptFile else { return false }
        let variable = kind == .bindingElement ? parent.parent : self
        guard variable.kind == .variableDeclaration, variable.initializer.isRequireCall else { return false }
        return variable.initializer.arguments[0].isStringLiteralLike && variable.type.isNone
            && !variable.parent.parent.hasModifier(.export)
    }

    // MARK: Modules

    var isGlobalAugmentation: Bool { kind == .moduleDeclaration && asModuleDeclaration.keyword == .globalKeyword }

    /// `declare module "a"` or `declare global`.
    var isAmbientModule: Bool {
        kind == .moduleDeclaration && (asModuleDeclaration.name.kind == .stringLiteral || isGlobalAugmentation)
    }

    /// Whether an expression names something, so that exporting it makes an alias.
    var isAliasExpression: Bool { isEntityName() || kind == .classExpression }

    // MARK: Names

    var isSignedNumericLiteral: Bool {
        guard kind == .prefixUnaryExpression else { return false }
        let sign = asPrefixUnaryExpression.operatorKind
        return (sign == .plusToken || sign == .minusToken) && asPrefixUnaryExpression.operand.kind == .numericLiteral
    }

    /// The name of a declaration. For a function or class expression, the name it is assigned to.
    var declarationName: Node {
        let name = ownDeclarationName
        if name.exists { return name }
        return isFunctionExpressionOrArrow || kind == .classExpression ? assignedName : .none
    }

    private var ownDeclarationName: Node {
        switch kind {
        case .binaryExpression, .callExpression:
            switch jsDeclarationKind {
            case .property, .thisProperty, .exportsProperty:
                let left = asBinaryExpression.left
                let name = left.accessedName
                return name.exists ? name : left
            case .definePropertyValue, .definePropertyExports: return asCallExpression.arguments[1]
            case .none, .moduleExports: return .none
            }
        case .exportAssignment:
            let expression = asExportAssignment.expression
            return expression.kind == .identifier ? expression : .none
        default: return name
        }
    }

    private var assignedName: Node {
        switch parent.kind {
        case .propertyAssignment, .bindingElement: return parent.name
        case .variableDeclaration: return parent.name.kind == .identifier ? parent.name : .none
        case .binaryExpression where parent.asBinaryExpression.right == self:
            let left = parent.asBinaryExpression.left
            return switch left.kind {
            case .identifier: left
            case .propertyAccessExpression: left.name
            case .elementAccessExpression: left.accessedName
            default: .none
            }
        default: return .none
        }
    }

    /// Whether the name can only be known by running the program.
    var isDynamicName: Bool {
        let expression: Node
        switch kind {
        case .computedPropertyName: expression = asComputedPropertyName.expression
        case .elementAccessExpression: expression = asElementAccessExpression.argumentExpression.skippingParentheses
        default: return false
        }
        return !expression.isStringOrNumericLiteralLike && !expression.isSignedNumericLiteral
    }

    var hasDynamicName: Bool {
        let name = declarationName
        return name.exists && name.isDynamicName
    }

    /// Whether this identifier only names a member, so reserved words are fine.
    var isMemberName: Bool {
        switch parent.kind {
        case .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .getAccessor, .setAccessor,
             .enumMember, .propertyAssignment, .propertyAccessExpression: parent.name == self
        case .qualifiedName: parent.asQualifiedName.right == self
        case .bindingElement, .importSpecifier: parent.propertyName == self
        case .exportSpecifier, .jsxAttribute, .jsxSelfClosingElement, .jsxOpeningElement, .jsxClosingElement: true
        default: false
        }
    }
}
