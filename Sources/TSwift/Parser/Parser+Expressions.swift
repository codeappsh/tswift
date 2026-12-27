extension Parser {
    /// One expression, or several with commas between them.
    @inline(__always)
    mutating func parseExpression() -> Node {
        let saved = contextFlags
        // A nested expression cannot be mistaken for the end of a decorator.
        setContext(.decoratorContext, false)
        let pos = nodePos
        var expression = parseAssignmentExpression()
        while token == .commaToken {
            let comma = parseTokenNode()
            let right = parseAssignmentExpression()
            expression = makeBinary(expression, comma, right, pos)
        }
        contextFlags = saved
        return expression
    }

    @inline(__always)
    mutating func parseExpressionAllowIn() -> Node {
        let saved = contextFlags
        setContext(.disallowInContext, false)
        let expression = parseExpression()
        contextFlags = saved
        return expression
    }

    /// `allowReturnType` is false in the middle part of `a ? b : c`, where a colon after a
    /// parameter list usually belongs to the conditional expression.
    mutating func parseAssignmentExpression(allowReturnType: Bool = true) -> Node {
        if token == .yieldKeyword, isYieldExpression() { return parseYieldExpression() }
        if token == .openParenToken || token == .lessThanToken || token == .asyncKeyword || token == .equalsGreaterThanToken {
            let arrow = tryParseArrowFunction(allowReturnType)
            if arrow.exists { return arrow }
        }
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let expression = parseBinaryExpression(.lowest)
        if token == .equalsGreaterThanToken, expression.kind == .identifier {
            return parseSimpleArrowFunction(pos, jsDoc, .none, expression, allowReturnType)
        }
        // Joins `> > =` to `>>=`.
        if scanner.rescanGreaterThan().isAssignmentOperator, expression.isLeftHandSideExpression {
            let operatorToken = parseTokenNode()
            let right = parseAssignmentExpression(allowReturnType: allowReturnType)
            return makeBinary(expression, operatorToken, right, pos)
        }
        return token == .questionToken ? parseConditionalRest(expression, pos, allowReturnType) : expression
    }

    private mutating func parseConditionalRest(_ condition: Node, _ pos: Int, _ allowReturnType: Bool) -> Node {
        let question = parseTokenNode()
        let whenTrue = withContext(.disallowInContext, false) { $0.parseAssignmentExpression(allowReturnType: false) }
        let colon = parseExpectedToken(.colonToken)
        let whenFalse = colon.isPresent ? parseAssignmentExpression(allowReturnType: allowReturnType) : makeMissingIdentifier()
        return finish(factory.makeConditionalExpression(condition: condition, questionToken: question, whenTrue: whenTrue,
                                                        colonToken: colon, whenFalse: whenFalse), pos)
    }

    // MARK: Yield

    private mutating func isYieldExpression() -> Bool {
        // Where `yield` is not allowed, `yield foo` can still only have been meant as one.
        contextFlags.has(.yieldContext) || isNextIdentifierOrLiteralOnSameLine()
    }

    private mutating func isNextIdentifierOrLiteralOnSameLine() -> Bool {
        lookAhead {
            $0.nextToken()
            return $0.isLiteralPropertyName && !$0.hasPrecedingLineBreak
        }
    }

    private mutating func parseYieldExpression() -> Node {
        let pos = nodePos
        nextToken()
        var (asterisk, expression) = (Node.none, Node.none)
        if !hasPrecedingLineBreak, token == .asteriskToken || isStartOfExpression() {
            asterisk = parseOptionalToken(.asteriskToken)
            expression = parseAssignmentExpression()
        }
        return finish(factory.makeYieldExpression(asteriskToken: asterisk, expression: expression), pos)
    }

    // MARK: Binary operators

    @inline(__always)
    mutating func makeBinary(_ left: Node, _ operatorToken: Node, _ right: Node, _ pos: Int) -> Node {
        let result = finish(factory.makeBinaryExpression(modifiers: .none, left: left, type: .none,
                                                         operatorToken: operatorToken, right: right), pos)
        noteCommonJS(result)
        return result
    }

    /// An expression whose operators all bind tighter than `precedence`.
    @inline(__always)
    mutating func parseBinaryExpression(_ precedence: Precedence) -> Node {
        let pos = nodePos
        let left = parseUnaryExpressionOrHigher()
        // `>` needs a second look, because it may be the start of a longer operator.
        if token != .greaterThanToken, Precedence(operator: token) <= precedence, token != .asteriskAsteriskToken { return left }
        return parseBinaryRest(precedence, left, pos)
    }

    /// Whether an operator takes the operand before it away from the operator before that. At the
    /// same level only `**` does.
    @inline(__always)
    private func binds(_ kind: Kind, _ level: Precedence, before other: Precedence) -> Bool {
        level > other || level == other && kind == .asteriskAsteriskToken
    }

    private mutating func parseBinaryRest(_ precedence: Precedence, _ left: Node, _ pos: Int) -> Node {
        var (left, lastOperand) = (left, left)
        while true {
            let kind = scanner.rescanGreaterThan()
            let level = Precedence(operator: kind)
            guard binds(kind, level, before: precedence) else { return left }
            if hasPrecedingLineBreak, scanner.tokenFlags.has(.unicodeEscape | .extendedUnicodeEscape), left.isPresent { return left }
            if kind == .inKeyword, contextFlags.has(.disallowInContext) { return left }
            if kind == .asKeyword || kind == .satisfiesKeyword {
                // On a new line, `as (Bar)` is a call to a function named `as`.
                if hasPrecedingLineBreak { return left }
                nextToken()
                left = parseAssertionRest(left, isSatisfies: kind == .satisfiesKeyword)
                if endsAfterAssertion(lastOperand) { return left }
            } else {
                let operatorToken = parseTokenNode()
                left = makeBinary(left, operatorToken, parseBinaryExpression(level), pos)
                lastOperand = left
            }
        }
    }

    private mutating func parseAssertionRest(_ left: Node, isSatisfies: Bool) -> Node {
        let type = parseType()
        let node = isSatisfies ? factory.makeSatisfiesExpression(expression: left, type: type)
            : factory.makeAsExpression(expression: left, type: type)
        let result = finish(node, left.pos)
        checkJSSyntax(result)
        return result
    }

    /// In `a + b as T * c`, removing `as T` would change the meaning of the rest, so the
    /// expression ends after `T`.
    private mutating func endsAfterAssertion(_ operand: Node) -> Bool {
        var last = Precedence(level: .max)
        var unaryOperator = Kind.unknown
        switch operand.kind {
        case .binaryExpression: last = Precedence(operator: operand.asBinaryExpression.operatorToken.kind)
        case .prefixUnaryExpression:
            let kind = operand.asPrefixUnaryExpression.operatorKind
            if kind != .plusPlusToken, kind != .minusMinusToken { unaryOperator = kind }
        case .deleteExpression: unaryOperator = .deleteKeyword
        case .typeOfExpression: unaryOperator = .typeOfKeyword
        case .voidExpression: unaryOperator = .voidKeyword
        case .awaitExpression: unaryOperator = .awaitKeyword
        case .typeAssertionExpression: unaryOperator = .lessThanToken
        default: break
        }
        let next = scanner.rescanGreaterThan()
        if next == .asteriskAsteriskToken, unaryOperator != .unknown { reportExponentiation(of: operand, unaryOperator) }
        return binds(next, Precedence(operator: next), before: last)
    }

    // MARK: Unary operators

    mutating func parseUnaryExpressionOrHigher() -> Node {
        if isUpdateExpression() {
            let pos = nodePos
            let expression = parseUpdateExpression()
            return token == .asteriskAsteriskToken ? parseBinaryRest(.exponentiation, expression, pos) : expression
        }
        let unaryOperator = token
        let expression = parseSimpleUnaryExpression()
        if token == .asteriskAsteriskToken { reportExponentiation(of: expression, unaryOperator) }
        return expression
    }

    private mutating func reportExponentiation(of node: Node, _ unaryOperator: Kind) {
        let range = skipTrivia(node.range)
        if node.kind == .typeAssertionExpression {
            error(.a_type_assertion_expression_is_not_allowed_in_the_left_hand_side_of_an_exponentiation_expression_Consider_enclosing_the_expression_in_parentheses, at: range)
        } else {
            error(.an_unary_expression_with_the_0_operator_is_not_allowed_in_the_left_hand_side_of_an_exponentiation_expression_Consider_enclosing_the_expression_in_parentheses, at: range, unaryOperator.text)
        }
    }

    @inline(__always)
    private func isUpdateExpression() -> Bool {
        switch token {
        case .plusToken, .minusToken, .tildeToken, .exclamationToken, .deleteKeyword, .typeOfKeyword, .voidKeyword,
             .awaitKeyword: false
        case .lessThanToken: isJSX
        default: true
        }
    }

    var isJSX: Bool { scanner.languageVariant == .jsx }

    @inline(__always)
    private mutating func parseUpdateExpression() -> Node {
        let pos = nodePos
        if token == .plusPlusToken || token == .minusMinusToken {
            let kind = token
            nextToken()
            let operand = parseLeftHandSideExpressionOrHigher()
            return finish(factory.makePrefixUnaryExpression(operatorKind: kind, operand: operand), pos)
        }
        if token == .lessThanToken, isJSX, lookAhead({
            let next = $0.nextToken()
            return next.isIdentifierOrKeyword || next == .greaterThanToken
        }) { return parseJSX(inExpression: true) }
        let expression = parseLeftHandSideExpressionOrHigher()
        if token == .plusPlusToken || token == .minusMinusToken, !hasPrecedingLineBreak {
            let kind = token
            nextToken()
            return finish(factory.makePostfixUnaryExpression(operand: expression, operatorKind: kind), pos)
        }
        return expression
    }

    mutating func parseSimpleUnaryExpression() -> Node {
        let pos = nodePos
        switch token {
        case .plusToken, .minusToken, .tildeToken, .exclamationToken: return parsePrefixUnaryExpression()
        case .deleteKeyword:
            nextToken()
            return finish(factory.makeDeleteExpression(expression: parseSimpleUnaryExpression()), pos)
        case .typeOfKeyword:
            nextToken()
            return finish(factory.makeTypeOfExpression(expression: parseSimpleUnaryExpression()), pos)
        case .voidKeyword:
            nextToken()
            return finish(factory.makeVoidExpression(expression: parseSimpleUnaryExpression()), pos)
        case .lessThanToken:
            // In a file with JSX, `+ <foo> bar` has no type assertion.
            return isJSX ? parseJSX(inExpression: true, mustBeUnary: true) : parseTypeAssertion()
        case .awaitKeyword where contextFlags.has(.awaitContext) || isNextIdentifierOrLiteralOnSameLine():
            nextToken()
            return finish(factory.makeAwaitExpression(expression: parseSimpleUnaryExpression()), pos)
        default:
            return parseUpdateExpression()
        }
    }

    mutating func parsePrefixUnaryExpression() -> Node {
        let pos = nodePos
        let kind = token
        nextToken()
        return finish(factory.makePrefixUnaryExpression(operatorKind: kind, operand: parseSimpleUnaryExpression()), pos)
    }

    private mutating func parseTypeAssertion() -> Node {
        let pos = nodePos
        parseExpected(.lessThanToken)
        let type = parseType()
        parseExpected(.greaterThanToken)
        let expression = parseSimpleUnaryExpression()
        return finish(factory.makeTypeAssertion(type: type, expression: expression), pos)
    }
}
