/// Assignments and calls that declare something in a JavaScript file.
enum JSDeclarationKind {
    case none
    case moduleExports, exportsProperty, thisProperty, property
    case definePropertyValue, definePropertyExports
}

extension Node {
    var jsDeclarationKind: JSDeclarationKind {
        switch kind {
        case .binaryExpression: asBinaryExpression.declarationKind
        case .callExpression where isInJavaScriptFile && isBindableDefinePropertyCall:
            asCallExpression.arguments[0].isExportsOrModuleExports ? .definePropertyExports : .definePropertyValue
        default: .none
        }
    }

    /// Whether this makes a JavaScript file a CommonJS module.
    var isCommonJSIndicator: Bool {
        switch jsDeclarationKind {
        case .moduleExports, .exportsProperty, .definePropertyExports: true
        default: isRequireCall
        }
    }

    var isRequireCall: Bool {
        kind == .callExpression && asCallExpression.expression.isIdentifier(named: "require")
            && asCallExpression.arguments.count == 1
    }

    /// `import(...)`, `import.defer(...)` or `import.source(...)`.
    var isImportCall: Bool {
        guard kind == .callExpression else { return false }
        let callee = asCallExpression.expression
        return callee.kind == .importKeyword || callee.isImportProperty(named: "defer") || callee.isImportProperty(named: "source")
    }

    func isImportProperty(named name: StaticString) -> Bool {
        kind == .metaProperty && asMetaProperty.keywordToken == .importKeyword && asMetaProperty.name.asIdentifier.text == name
    }

    var isExportsOrModuleExports: Bool { isIdentifier(named: "exports") || isModuleExports }

    /// `module.exports` or `module["exports"]`.
    var isModuleExports: Bool {
        guard isAccessExpression, expression.isIdentifier(named: "module") else { return false }
        let name = accessedName
        return name.exists && name.text == "exports"
    }

    /// The `b` in `a.b` and `a["b"]`, if it is known without running anything.
    var accessedName: Node {
        if kind == .propertyAccessExpression { return name.kind == .identifier ? name : .none }
        let argument = asElementAccessExpression.argumentExpression.skippingParentheses
        return argument.isStringOrNumericLiteralLike ? argument : .none
    }

    /// `a`, `a.b`, `a.b.c`. In JavaScript also `this.a` and `a["b"]`.
    func isEntityName(inJavaScript: Bool = false) -> Bool {
        switch kind {
        case .identifier: true
        case .thisKeyword: inJavaScript
        case .propertyAccessExpression: name.kind == .identifier && expression.isEntityName(inJavaScript: inJavaScript)
        case .elementAccessExpression:
            inJavaScript && argumentExpression.isStringOrNumericLiteralLike && expression.isEntityName(inJavaScript: true)
        default: false
        }
    }

    /// Like an entity name, with any mix of dots and brackets around literals.
    private var isBindableStaticName: Bool {
        if isEntityName() { return true }
        return switch kind {
        case .propertyAccessExpression: name.kind == .identifier && expression.isBindableStaticName
        case .elementAccessExpression: argumentExpression.isStringOrNumericLiteralLike && expression.isBindableStaticName
        default: false
        }
    }

    /// `Object.defineProperty(a.b, "name", ...)`.
    private var isBindableDefinePropertyCall: Bool {
        let (callee, arguments) = (asCallExpression.expression, asCallExpression.arguments)
        guard arguments.count == 3, callee.kind == .propertyAccessExpression else { return false }
        return callee.expression.isIdentifier(named: "Object") && callee.name.text == "defineProperty"
            && arguments[1].isStringOrNumericLiteralLike && arguments[0].isBindableStaticName
    }

    var isAssignment: Bool {
        kind == .binaryExpression && asBinaryExpression.operatorToken.kind.isAssignmentOperator
            && asBinaryExpression.left.isLeftHandSideExpression
    }

    /// The `c` in `a = b = c`.
    var rightMostAssigned: Node {
        var node = self
        while node.isAssignment { node = node.asBinaryExpression.right }
        return node
    }
}

extension BinaryExpression {
    fileprivate var declarationKind: JSDeclarationKind {
        guard operatorToken.kind == .equalsToken, left.isAccessExpression else { return .none }
        let isJavaScript = left.isInJavaScriptFile
        let target = left.expression
        if isJavaScript {
            if left.isModuleExports, !right.isIdentifier(named: "exports") { return .moduleExports }
            if target.isExportsOrModuleExports, left.accessedName.exists { return .exportsProperty }
            if target.kind == .thisKeyword { return .thisProperty }
        }
        guard target.isEntityName(inJavaScript: isJavaScript) else { return .none }
        return left.kind == .elementAccessExpression || left.name.kind == .identifier ? .property : .none
    }
}
