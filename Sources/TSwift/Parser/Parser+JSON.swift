extension Parser {
    /// A JSON file becomes one expression statement.
    mutating func parseJSON() -> Node {
        let pos = nodePos
        var values: [Node] = []
        while token != .endOfFile {
            let value = parseJSONValue()
            values.append(value)
            if values.count == 1, token != .endOfFile { error(.unexpected_token) }
        }
        var statements = NodeList.none
        if values.isEmpty {
            statements = makeEmptyList()
        } else {
            var value = values[0]
            if values.count > 1 {
                let elements = factory.makeList(values, pos: pos, end: nodePos)
                value = finish(factory.makeArrayLiteralExpression(elements: elements, multiLine: false), pos)
            }
            let statement = finish(factory.makeExpressionStatement(expression: value), pos)
            statements = factory.makeList([statement], pos: pos, end: nodePos)
        }
        let endOfFile = finish(factory.makeToken(.endOfFile), nodePos, source.count)
        return finish(factory.makeSourceFile(statements: statements, endOfFileToken: endOfFile), pos, source.count)
    }

    private mutating func parseJSONValue() -> Node {
        switch token {
        case .openBracketToken: return parseArrayLiteral()
        case .trueKeyword, .falseKeyword, .nullKeyword: return parseKeywordExpression()
        case .minusToken where lookAhead({ $0.nextToken() == .numericLiteral && $0.nextToken() != .colonToken }):
            return parsePrefixUnaryExpression()
        case .numericLiteral where !isNext(.colonToken), .stringLiteral where !isNext(.colonToken):
            return parseLiteralExpression()
        default: return parseObjectLiteral()
        }
    }

    // MARK: Checking

    mutating func validateJSON(_ root: Node) {
        let statements = root.asSourceFile.statements
        if !statements.isEmpty { validateValue(statements[0].asExpressionStatement.expression) }
    }

    private mutating func validateValue(_ value: Node) {
        switch value.kind {
        case .trueKeyword, .falseKeyword, .nullKeyword, .numericLiteral: return
        case .stringLiteral:
            requireDoubleQuotes(value)
            return
        case .prefixUnaryExpression:
            let unary = value.asPrefixUnaryExpression
            if unary.operatorKind == .minusToken, unary.operand.kind == .numericLiteral { return }
        case .objectLiteralExpression:
            for property in value.asObjectLiteralExpression.properties { validateProperty(property) }
            return
        case .arrayLiteralExpression:
            for element in value.asArrayLiteralExpression.elements { validateValue(element) }
            return
        default: break
        }
        report(.property_value_can_only_be_string_literal_numeric_literal_true_false_null_object_literal_or_array_literal, value)
    }

    private mutating func validateProperty(_ property: Node) {
        guard property.kind == .propertyAssignment else { return report(.property_assignment_expected, property) }
        requireDoubleQuotes(property.asPropertyAssignment.name)
        validateValue(property.asPropertyAssignment.initializer)
    }

    private mutating func requireDoubleQuotes(_ node: Node) {
        if node.kind == .stringLiteral, !node.asStringLiteral.tokenFlags.has(.singleQuote) { return }
        report(.string_literal_with_double_quotes_expected, node)
    }

    private mutating func report(_ message: Message, _ node: Node) {
        let range = node.isMissing ? node.range : skipTrivia(node.range)
        scanner.diagnostics.items.append(Diagnostic(message, range))
    }
}
