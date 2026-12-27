/// Which expressions can tell the checker more about the type of something.
extension Node {
    /// Whether knowing that this is true or false narrows a type.
    var isNarrowing: Bool {
        switch kind {
        case .identifier, .thisKeyword: true
        case .propertyAccessExpression, .elementAccessExpression: containsNarrowableReference
        case .callExpression: hasNarrowableArgument
        case .parenthesizedExpression, .nonNullExpression, .typeOfExpression: expression.isNarrowing
        case .binaryExpression: isNarrowingBinary
        case .prefixUnaryExpression:
            asPrefixUnaryExpression.operatorKind == .exclamationToken && asPrefixUnaryExpression.operand.isNarrowing
        default: false
        }
    }

    private var containsNarrowableReference: Bool {
        isNarrowableReference || isOptionalChain && expression.containsNarrowableReference
    }

    var isNarrowableReference: Bool {
        switch kind {
        case .identifier, .thisKeyword, .superKeyword, .metaProperty: return true
        case .propertyAccessExpression: return asPropertyAccessExpression.expression.isNarrowableReference
        case .parenthesizedExpression, .nonNullExpression: return expression.isNarrowableReference
        case .elementAccessExpression:
            let argument = asElementAccessExpression.argumentExpression
            return argument.isStringOrNumericLiteralLike
                || argument.isEntityName() && asElementAccessExpression.expression.isNarrowableReference
        case .binaryExpression:
            let expression = asBinaryExpression
            return expression.operatorToken.kind == .commaToken && expression.right.isNarrowableReference
                || expression.operatorToken.kind.isAssignmentOperator && expression.left.isLeftHandSideExpression
        default: return false
        }
    }

    private var hasNarrowableArgument: Bool {
        let call = asCallExpression
        for argument in call.arguments where argument.containsNarrowableReference { return true }
        return call.expression.kind == .propertyAccessExpression
            && call.expression.asPropertyAccessExpression.expression.containsNarrowableReference
    }

    private var isNarrowingBinary: Bool {
        let expression = asBinaryExpression
        switch expression.operatorToken.kind {
        case .equalsToken, .barBarEqualsToken, .ampersandAmpersandEqualsToken, .questionQuestionEqualsToken:
            return expression.left.containsNarrowableReference
        case .equalsEqualsToken, .exclamationEqualsToken, .equalsEqualsEqualsToken, .exclamationEqualsEqualsToken:
            let (left, right) = (expression.left.skippingParentheses, expression.right.skippingParentheses)
            return left.isNarrowableOperand || right.isNarrowableOperand
                || right.isTypeOfTest(against: left) || left.isTypeOfTest(against: right)
                || right.isBooleanLiteral && left.isNarrowing || left.isBooleanLiteral && right.isNarrowing
        case .instanceOfKeyword: return expression.left.isNarrowableOperand
        case .inKeyword, .commaToken: return expression.right.isNarrowing
        default: return false
        }
    }

    private var isBooleanLiteral: Bool { kind == .trueKeyword || kind == .falseKeyword }

    /// `typeof a` compared with a string.
    private func isTypeOfTest(against other: Node) -> Bool {
        kind == .typeOfExpression && asTypeOfExpression.expression.isNarrowableOperand && other.isStringLiteralLike
    }

    var isNarrowableOperand: Bool {
        if kind == .parenthesizedExpression { return asParenthesizedExpression.expression.isNarrowableOperand }
        if kind == .binaryExpression {
            if asBinaryExpression.operatorToken.kind == .equalsToken { return asBinaryExpression.left.isNarrowableOperand }
            if asBinaryExpression.operatorToken.kind == .commaToken { return asBinaryExpression.right.isNarrowableOperand }
        }
        return containsNarrowableReference
    }
}
