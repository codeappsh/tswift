// Gets the leftmost expression of an expression, e.g. `a` in `a.b`, `a[b]`, `a++`, `a+b`, `a?b:c`, `a as B`, etc.
func getLeftmostExpression(_ node: Node, _ stopAtCallExpressions: Bool) -> Node {
    var node = node
    while true {
        switch node.kind {
        case .postfixUnaryExpression:
            node = node.asPostfixUnaryExpression.operand
            continue
        case .binaryExpression:
            node = node.asBinaryExpression.left
            continue
        case .conditionalExpression:
            node = node.asConditionalExpression.condition
            continue
        case .taggedTemplateExpression:
            node = node.asTaggedTemplateExpression.tag
            continue
        case .callExpression:
            if stopAtCallExpressions {
                return node
            }
            fallthrough
        case .asExpression, .elementAccessExpression, .propertyAccessExpression, .nonNullExpression, .partiallyEmittedExpression, .satisfiesExpression:
            node = node.expression
            continue
        default:
            break
        }
        return node
    }
}
