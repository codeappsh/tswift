extension Checker {
    /// Calls `visit` for each `yield` of a generator, from the outside in, until it returns true. Tells whether it did.
    @discardableResult
    func forEachYieldExpression(_ body: Node, _ visit: (Node) -> Bool) -> Bool {
        // A generator that is passed to a function is looked at again for every overload and every round of inference.
        // Finding its `yield`s takes a walk over all of it.
        var expressions = yieldExpressions[body]
        if expressions.isNone {
            expressions = .empty
            Self.addYieldExpressions(in: body, to: &expressions)
            yieldExpressions[body] = expressions
        }
        return expressions.some(visit)
    }

    private static func addYieldExpressions(in node: Node, to found: inout Slice<Node>) {
        switch node.kind {
        case .yieldExpression:
            found.append(node)
            if node.expression.exists { addYieldExpressions(in: node.expression, to: &found) }
        case .enumDeclaration, .interfaceDeclaration, .moduleDeclaration, .typeAliasDeclaration:
            // Local types have none.
            break
        default:
            if node.isFunctionLike {
                // The name of a method in an object is worked out by the function around it. Classes are not entered at all.
                if node.name.exists, node.name.kind == .computedPropertyName { addYieldExpressions(in: node.name.expression, to: &found) }
            } else if !isPartOfTypeNode(node) {
                node.forEachChild { child in
                    addYieldExpressions(in: child, to: &found)
                    return false
                }
            }
        }
    }
}
