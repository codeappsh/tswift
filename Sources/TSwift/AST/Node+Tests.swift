/// Small questions about a node.
extension Node {
    /// Whether the parser made this node up, because the source had nothing in its place.
    var isMissing: Bool { isNone || pos == end && pos >= 0 && kind != .endOfFile }
    var isPresent: Bool { !isMissing }

    var isStringLiteralLike: Bool { kind == .stringLiteral || kind == .noSubstitutionTemplateLiteral }
    var isStringOrNumericLiteralLike: Bool { isStringLiteralLike || kind == .numericLiteral }
    var isAccessExpression: Bool { kind == .propertyAccessExpression || kind == .elementAccessExpression }
    var isInJavaScriptFile: Bool { flags.has(.javaScriptFile) }

    func isIdentifier(named name: StaticString) -> Bool { kind == .identifier && asIdentifier.text == name }

    var skippingParentheses: Node {
        var node = self
        while node.kind == .parenthesizedExpression { node = node.asParenthesizedExpression.expression }
        return node
    }

    var isLeftHandSideExpression: Bool {
        var node = self
        while node.kind == .partiallyEmittedExpression { node = node.asPartiallyEmittedExpression.expression }
        switch node.kind {
        case .propertyAccessExpression, .elementAccessExpression, .newExpression, .callExpression, .jsxElement,
             .jsxSelfClosingElement, .jsxFragment, .taggedTemplateExpression, .arrayLiteralExpression,
             .parenthesizedExpression, .objectLiteralExpression, .classExpression, .functionExpression, .identifier,
             .privateIdentifier, .regularExpressionLiteral, .numericLiteral, .bigIntLiteral, .stringLiteral,
             .noSubstitutionTemplateLiteral, .templateExpression, .falseKeyword, .nullKeyword, .thisKeyword,
             .trueKeyword, .superKeyword, .nonNullExpression, .expressionWithTypeArguments, .metaProperty, .importKeyword:
            return true
        default:
            return false
        }
    }
}
