extension Parser {
    @inline(__always)
    mutating func parsePrimaryExpression() -> Node {
        token == .identifier ? parseIdentifier() : parseOtherPrimaryExpression()
    }

    private mutating func parseOtherPrimaryExpression() -> Node {
        switch token {
        case .noSubstitutionTemplateLiteral:
            if scanner.tokenFlags.has(.isInvalid) { _ = scanner.rescanTemplate(isTagged: false) }
            return parseLiteralExpression()
        case .numericLiteral, .bigIntLiteral, .stringLiteral: return parseLiteralExpression()
        case .thisKeyword, .superKeyword, .nullKeyword, .trueKeyword, .falseKeyword: return parseKeywordExpression()
        case .openParenToken: return parseParenthesizedExpression()
        case .openBracketToken: return parseArrayLiteral()
        case .openBraceToken: return parseObjectLiteral()
        case .asyncKeyword:
            // Arrow functions were tried before. What is left is `async function`, or a plain name.
            if lookAhead({ $0.nextToken() == .functionKeyword && !$0.hasPrecedingLineBreak }) { return parseFunctionExpression() }
        case .atToken: return parseDecoratedExpression()
        case .classKeyword: return parseClass(.classExpression, nodePos, jsDocMark, .none)
        case .functionKeyword: return parseFunctionExpression()
        case .newKeyword: return parseNewExpression()
        case .slashToken, .slashEqualsToken:
            if scanner.rescanSlash() == .regularExpressionLiteral { return parseLiteralExpression() }
        case .templateHead: return parseTemplateExpression(isTagged: false)
        case .privateIdentifier: return parsePrivateIdentifier()
        default: break
        }
        return parseIdentifier(orReport: .expression_expected)
    }

    mutating func parseKeywordExpression() -> Node {
        let pos = nodePos
        let node = factory.makeKeywordExpression(token)
        nextToken()
        return finish(node, pos)
    }

    mutating func parseLiteralExpression() -> Node {
        let pos = nodePos
        let (text, flags) = (scanner.tokenValue(), scanner.tokenFlags)
        let node = switch token {
        case .stringLiteral: factory.makeStringLiteral(text: text, tokenFlags: flags)
        case .numericLiteral: factory.makeNumericLiteral(text: text, tokenFlags: flags)
        case .bigIntLiteral: factory.makeBigIntLiteral(text: text, tokenFlags: flags)
        case .regularExpressionLiteral: factory.makeRegularExpressionLiteral(text: text, tokenFlags: flags)
        case .noSubstitutionTemplateLiteral: factory.makeNoSubstitutionTemplateLiteral(text: text, templateFlags: flags)
        default: preconditionFailure("A literal was expected here")
        }
        nextToken()
        return finish(node, pos)
    }

    private mutating func parseParenthesizedExpression() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.openParenToken)
        let expression = parseExpressionAllowIn()
        parseExpected(.closeParenToken)
        return finish(factory.makeParenthesizedExpression(expression: expression), pos, jsDoc)
    }

    // MARK: Arrays and objects

    mutating func parseArrayLiteral() -> Node {
        let (pos, openPosition) = (nodePos, scanner.tokenStart)
        let openParsed = parseExpected(.openBracketToken)
        let multiLine = hasPrecedingLineBreak
        let elements = parseDelimitedList(.arrayLiteralMembers) { $0.parseArgumentOrArrayElement() }
        parseExpectedMatchingBrackets(.openBracketToken, .closeBracketToken, openParsed: openParsed, openPosition: openPosition)
        return finish(factory.makeArrayLiteralExpression(elements: elements, multiLine: multiLine), pos)
    }

    mutating func parseObjectLiteral() -> Node {
        let (pos, openPosition) = (nodePos, scanner.tokenStart)
        let openParsed = parseExpected(.openBraceToken)
        let multiLine = hasPrecedingLineBreak
        let properties = parseDelimitedList(.objectLiteralMembers) { $0.parseObjectLiteralElement() }
        parseExpectedMatchingBrackets(.openBraceToken, .closeBraceToken, openParsed: openParsed, openPosition: openPosition)
        return finish(factory.makeObjectLiteralExpression(properties: properties, multiLine: multiLine), pos)
    }

    private mutating func parseObjectLiteralElement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        if parseOptional(.dotDotDotToken) {
            return finish(factory.makeSpreadAssignment(expression: parseAssignmentExpression()), pos, jsDoc)
        }
        let modifiers = parseModifiers(allowDecorators: true)
        if parseContextualModifier(.getKeyword) { return parseAccessor(.getAccessor, pos, jsDoc, modifiers, .none) }
        if parseContextualModifier(.setKeyword) { return parseAccessor(.setAccessor, pos, jsDoc, modifiers, .none) }
        let asterisk = parseOptionalToken(.asteriskToken)
        let isShort = isIdentifier()
        let name = parsePropertyName()
        // `?` and `!` are not allowed here; the checker reports them, and the modifiers too.
        var postfix = parseOptionalToken(.questionToken)
        if postfix.isNone { postfix = parseOptionalToken(.exclamationToken) }
        if asterisk.exists || token == .openParenToken || token == .lessThanToken {
            return parseMethod(pos, jsDoc, modifiers, asterisk, name, postfix)
        }
        let node: Node
        if isShort, token != .colonToken {
            // `{ a = 1 }` is only right when destructuring, which cannot be known yet.
            let equals = parseOptionalToken(.equalsToken)
            let initializer = equals.exists ? parseAssignmentAllowIn() : .none
            node = factory.makeShorthandPropertyAssignment(modifiers: modifiers, name: name, postfixToken: postfix, type: .none,
                                                           equalsToken: equals, objectAssignmentInitializer: initializer)
        } else {
            parseExpected(.colonToken)
            node = factory.makePropertyAssignment(modifiers: modifiers, name: name, postfixToken: postfix, type: .none,
                                                  initializer: parseAssignmentAllowIn())
        }
        return finish(node, pos, jsDoc)
    }

    @inline(__always)
    private mutating func parseAssignmentAllowIn() -> Node {
        withContext(.disallowInContext, false) { $0.parseAssignmentExpression() }
    }

    // MARK: Functions, classes and new

    private mutating func parseFunctionExpression() -> Node {
        let saved = contextFlags
        setContext(.decoratorContext, false)
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseModifiers()
        parseExpected(.functionKeyword)
        let asterisk = parseOptionalToken(.asteriskToken)
        let flags = ParseFlags(isGenerator: asterisk.exists, isAsync: modifiers.modifierFlags.has(.async))
        let outer = contextFlags
        if flags.has(.yield) { setContext(.yieldContext, true) }
        if flags.has(.await) { setContext(.awaitContext, true) }
        let name = isBindingIdentifier() ? parseBindingIdentifier() : .none
        contextFlags = outer
        let typeParameters = parseTypeParameters()
        let parameters = parseParameters(flags)
        let type = parseReturnType(.colonToken, isType: false)
        let body = parseFunctionBlock(flags)
        contextFlags = saved
        let result = finish(factory.makeFunctionExpression(
            modifiers: modifiers, asteriskToken: asterisk, name: name, typeParameters: typeParameters,
            parameters: parameters, type: type, fullSignature: .none, body: body), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    private mutating func parseDecoratedExpression() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseModifiers(allowDecorators: true)
        if token == .classKeyword { return parseClass(.classExpression, pos, jsDoc, modifiers) }
        error(.expression_expected, from: nodePos, to: nodePos)
        return makeMissingIdentifier()
    }

    private mutating func parseNewExpression() -> Node {
        let pos = nodePos
        parseExpected(.newKeyword)
        if parseOptional(.dotToken) {
            let name = parseIdentifierName()
            return finish(factory.makeMetaProperty(keywordToken: .newKeyword, name: name), pos)
        }
        let expressionPos = nodePos
        var expression = parseMemberExpressionRest(expressionPos, parsePrimaryExpression(), allowOptionalChain: false)
        var typeArguments = NodeList.none
        if expression.kind == .expressionWithTypeArguments {
            typeArguments = expression.asExpressionWithTypeArguments.typeArguments
            expression = expression.asExpressionWithTypeArguments.expression
        }
        if token == .questionDotToken {
            error(.invalid_optional_chain_from_new_expression_Did_you_mean_to_call_0, textOf(expression))
        }
        let arguments = token == .openParenToken ? parseArguments() : .none
        let result = finish(factory.makeNewExpression(expression: expression, typeArguments: typeArguments,
                                                      arguments: arguments), pos)
        checkJSSyntax(result)
        return result
    }

    /// The source text of a node, without the space before it.
    func textOf(_ node: Node) -> String {
        node.isMissing ? "" : scanner.string(Trivia.skip(source, node.pos), node.end)
    }
}
