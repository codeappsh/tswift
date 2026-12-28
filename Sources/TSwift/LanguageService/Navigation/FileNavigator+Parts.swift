/// The tokens and nodes that another node is made of.
extension FileNavigator {
    /// Everything that comes after the last node in `parent`, or all its tokens if it has no nodes.
    private func tokensAfterLastChild(of parent: Node, _ last: Node) -> [Node] {
        tokens(from: last.exists ? last.end : parent.pos, to: parent.end, in: parent)
    }

    func firstToken(of node: Node) -> Node {
        if node.isToken { return .none }
        let first = children(of: node).first ?? .none
        if let token = tokens(from: node.pos, to: first.exists ? first.pos : node.end, in: node).first { return token }
        return first.isNone || first.isToken ? first : firstToken(of: first)
    }

    func lastChild(of node: Node) -> Node {
        let last = children(of: node).last ?? .none
        return tokensAfterLastChild(of: node, last).last ?? last
    }

    /// The token that ends a node. Nothing if the node is a token itself.
    func lastToken(of node: Node) -> Node {
        if node.isNone || node.isToken { return .none }
        let last = lastChild(of: node)
        return last.isNone || last.isToken ? last : lastToken(of: last)
    }

    /// The first node or token of a kind right below `parent`.
    func child(of parent: Node, _ kind: Kind) -> Node {
        var pos = parent.pos
        for child in children(of: parent) {
            if let token = tokens(from: pos, to: child.pos, in: parent).first(where: { $0.kind == kind }) { return token }
            if child.kind == kind { return child }
            pos = child.end
        }
        return tokens(from: pos, to: parent.end, in: parent).first { $0.kind == kind } ?? .none
    }

    func hasChild(_ parent: Node, _ kind: Kind) -> Bool { child(of: parent, kind).exists }

    /// Whether the last thing in a node is a token of this kind. A semicolon after it does not count.
    private func ends(_ node: Node, with kind: Kind) -> Bool {
        let last = children(of: node).last ?? .none
        let parts = (last.exists ? [last] : []) + tokensAfterLastChild(of: node, last)
        guard let end = parts.last else { return false }
        return end.kind == kind || end.kind == .semicolonToken && parts.count > 1 && parts[parts.count - 2].kind == kind
    }

    // MARK: Whether code is finished

    /// Whether what is typed at `pos` still goes into a node that starts before it.
    func isIn(_ node: Node, _ pos: Int) -> Bool { pos < node.end || !isFinished(node) }

    /// Whether a node has all it needs, such as its closing brace.
    func isFinished(_ node: Node) -> Bool {
        if node.isMissing { return false }
        switch node.kind {
        case .classDeclaration, .interfaceDeclaration, .enumDeclaration, .objectLiteralExpression, .objectBindingPattern,
             .typeLiteral, .block, .moduleBlock, .caseBlock, .namedImports, .namedExports:
            return ends(node, with: .closeBraceToken)
        case .arrayLiteralExpression, .arrayBindingPattern, .elementAccessExpression, .computedPropertyName, .tupleType:
            return ends(node, with: .closeBracketToken)
        case .newExpression where node.asNewExpression.arguments.isNone: return true
        case .newExpression, .callExpression, .parenthesizedExpression, .parenthesizedType:
            return ends(node, with: .closeParenToken)
        case .functionType, .constructorType: return isFinished(node.type)
        case .constructor, .getAccessor, .setAccessor, .functionDeclaration, .functionExpression, .methodDeclaration,
             .methodSignature, .constructSignature, .callSignature, .arrowFunction:
            if node.body.exists { return isFinished(node.body) }
            return node.type.exists ? isFinished(node.type) : hasChild(node, .closeParenToken)
        case .moduleDeclaration: return node.body.exists && isFinished(node.body)
        case .indexSignature: return node.type.exists ? isFinished(node.type) : hasChild(node, .closeBracketToken)
        case .templateSpan: return node.asTemplateSpan.literal.isPresent
        case .exportDeclaration, .importDeclaration: return node.moduleSpecifier.isPresent
        // Nothing ends them, so there can always be more.
        case .caseClause, .defaultClause: return false
        default: return isStatementOrOperationFinished(node)
        }
    }

    private func isStatementOrOperationFinished(_ node: Node) -> Bool {
        switch node.kind {
        case .catchClause: return isFinished(node.asCatchClause.block)
        case .ifStatement:
            let otherwise = node.asIfStatement.elseStatement
            return isFinished(otherwise.exists ? otherwise : node.asIfStatement.thenStatement)
        case .expressionStatement: return isFinished(node.expression) || hasChild(node, .semicolonToken)
        case .forStatement, .forInStatement, .forOfStatement, .whileStatement: return isFinished(node.statement)
        case .doStatement: return hasChild(node, .whileKeyword) ? ends(node, with: .closeParenToken) : isFinished(node.statement)
        case .typeQuery: return isFinished(node.asTypeQueryNode.exprName)
        case .typeOfExpression, .deleteExpression, .voidExpression, .yieldExpression, .spreadElement: return isFinished(node.expression)
        case .taggedTemplateExpression: return isFinished(node.asTaggedTemplateExpression.template)
        case .templateExpression: return isFinished(node.asTemplateExpression.templateSpans.last)
        case .prefixUnaryExpression: return isFinished(node.asPrefixUnaryExpression.operand)
        case .binaryExpression: return isFinished(node.asBinaryExpression.right)
        case .conditionalExpression: return isFinished(node.asConditionalExpression.whenFalse)
        default: return true
        }
    }
}
