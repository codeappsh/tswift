/// Questions about expressions: optional chains, logical operators and assignment.
extension Kind {
    @inline(__always) var isLogicalAssignment: Bool {
        self == .ampersandAmpersandEqualsToken || self == .barBarEqualsToken || self == .questionQuestionEqualsToken
    }
    @inline(__always) var isLogicalOperator: Bool {
        self == .ampersandAmpersandToken || self == .barBarToken || self == .questionQuestionToken
    }
    @inline(__always) var isIncrementOrDecrement: Bool { self == .plusPlusToken || self == .minusMinusToken }
}

extension Node {
    @inline(__always) private var isNot: Bool {
        kind == .prefixUnaryExpression && asPrefixUnaryExpression.operatorKind == .exclamationToken
    }

    // MARK: Optional chains

    /// Part of `a?.b.c`, at or after the `?.`.
    @inline(__always) var isOptionalChain: Bool {
        guard flags.has(.optionalChain) else { return false }
        return switch kind {
        case .propertyAccessExpression, .elementAccessExpression, .callExpression, .nonNullExpression: true
        default: false
        }
    }

    /// The part with the `?.` itself.
    var isOptionalChainRoot: Bool { isOptionalChain && kind != .nonNullExpression && questionDotToken.exists }

    var isOutermostOptionalChain: Bool {
        !parent.isOptionalChain || parent.isOptionalChainRoot || parent.expression != self
    }

    var isExpressionOfOptionalChainRoot: Bool { parent.isOptionalChainRoot && parent.expression == self }

    // MARK: Logical operators

    var isNullishCoalesce: Bool {
        kind == .binaryExpression && asBinaryExpression.operatorToken.kind == .questionQuestionToken
    }

    /// `a && b`, `!(a || b)` and so on.
    var isLogicalExpression: Bool {
        var node = self
        while true {
            if node.kind == .parenthesizedExpression {
                node = node.asParenthesizedExpression.expression
            } else if node.isNot {
                node = node.asPrefixUnaryExpression.operand
            } else {
                return node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind.isLogicalOperator
            }
        }
    }

    var isLogicalAssignment: Bool {
        let node = skippingParentheses
        return node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind.isLogicalAssignment
    }

    private var isStatementCondition: Bool {
        switch parent.kind {
        case .ifStatement, .whileStatement, .doStatement: parent.expression == self
        case .forStatement: parent.asForStatement.condition == self
        case .conditionalExpression: parent.asConditionalExpression.condition == self
        default: false
        }
    }

    /// Whether nothing around this logical expression decides where true and false lead.
    var isTopLevelLogicalExpression: Bool {
        var node = self
        while node.parent.kind == .parenthesizedExpression || node.parent.isNot { node = node.parent }
        return !node.isStatementCondition && !node.parent.isLogicalExpression
            && !(node.parent.isOptionalChain && node.parent.expression == node)
    }

    // MARK: Assignment

    /// `[a, b] = c` or `{ a, b } = c`.
    var isDestructuringAssignment: Bool {
        guard kind == .binaryExpression, asBinaryExpression.operatorToken.kind == .equalsToken else { return false }
        let left = asBinaryExpression.left.kind
        return left == .objectLiteralExpression || left == .arrayLiteralExpression
    }

    /// Whether something assigns to this expression, directly or through a pattern.
    var isAssignmentTarget: Bool {
        var node = self
        while true {
            let parent = node.parent
            switch parent.kind {
            case .binaryExpression:
                return parent.asBinaryExpression.operatorToken.kind.isAssignmentOperator && parent.asBinaryExpression.left == node
            case .prefixUnaryExpression: return parent.asPrefixUnaryExpression.operatorKind.isIncrementOrDecrement
            case .postfixUnaryExpression: return parent.asPostfixUnaryExpression.operatorKind.isIncrementOrDecrement
            case .forInStatement, .forOfStatement: return parent.asForInOrOfStatement.initializer == node
            case .parenthesizedExpression, .arrayLiteralExpression, .spreadElement, .nonNullExpression: node = parent
            case .spreadAssignment: node = parent.parent
            case .shorthandPropertyAssignment:
                if parent.name != node { return false }
                node = parent.parent
            case .propertyAssignment:
                if parent.name == node { return false }
                node = parent.parent
            default: return false
            }
        }
    }

    // MARK: Functions

    /// `a`, `this.b`, `a.b.c`.
    var isDottedName: Bool {
        switch kind {
        case .identifier, .thisKeyword, .superKeyword, .metaProperty: true
        case .propertyAccessExpression, .parenthesizedExpression: expression.isDottedName
        default: false
        }
    }

    /// Whether this function is called where it stands: `(() => {})()`.
    var isImmediatelyInvoked: Bool {
        guard isFunctionExpressionOrArrow else { return false }
        var node = self
        while node.parent.kind == .parenthesizedExpression { node = node.parent }
        return node.parent.kind == .callExpression && node.parent.asCallExpression.expression == node
    }

    /// A method or accessor of an object literal or class expression.
    var isExpressionMember: Bool {
        guard kind == .methodDeclaration || kind == .getAccessor || kind == .setAccessor else { return false }
        return parent.kind == .objectLiteralExpression || parent.kind == .classExpression
    }

    var isPotentiallyExecutable: Bool {
        if kind == .variableStatement {
            let list = asVariableStatement.declarationList
            return list.combinedFlags.has(.blockScoped)
                || list.asVariableDeclarationList.declarations.contains { $0.initializer.exists }
        }
        return kind.isBetween(.firstStatement, .lastStatement)
            || kind == .classDeclaration || kind == .enumDeclaration || kind == .moduleDeclaration
    }

    /// Part of the `a.b` in `typeof a.b` used as a type.
    var isPartOfTypeQuery: Bool {
        var node = self
        while node.kind == .qualifiedName || node.kind == .identifier { node = node.parent }
        return node.kind == .typeQuery
    }

    /// The function, class member, module or file that decides what `this` means here.
    var thisContainer: Node {
        var node = parent
        while node.exists {
            switch node.kind {
            case .computedPropertyName: node = node.parent.parent
            case .decorator:
                if node.parent.kind == .parameter, node.parent.parent.isClassElement {
                    node = node.parent.parent
                } else if node.parent.isClassElement {
                    node = node.parent
                }
            case .arrowFunction, .functionDeclaration, .functionExpression, .moduleDeclaration, .classStaticBlockDeclaration,
                 .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .constructor, .getAccessor,
                 .setAccessor, .callSignature, .constructSignature, .indexSignature, .enumDeclaration, .sourceFile:
                return node
            default: break
            }
            node = node.parent
        }
        return .none
    }

    /// Whether `await` here is the file's own, not that of a function or class member.
    var isInTopLevelContext: Bool {
        // The name of a class or function is bound in the scope around it.
        let isOwnName = (parent.kind == .classDeclaration || parent.kind == .functionDeclaration) && parent.name == self
        return (isOwnName ? parent : self).thisContainer.kind == .sourceFile
    }
}
