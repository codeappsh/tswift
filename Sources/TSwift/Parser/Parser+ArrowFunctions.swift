/// Telling `(a, b) => c` from `(a, b)`. Looks a few tokens ahead first; if that does not settle it,
/// parses an arrow function and goes back if it turns out not to be one.
extension Parser {
    private enum Answer { case yes, no, maybe }

    mutating func tryParseArrowFunction(_ allowReturnType: Bool) -> Node {
        let start = mark()
        // A lone `=>` was most likely meant as an arrow function.
        let answer = token == .equalsGreaterThanToken ? .yes : scanStartOfArrowFunction()
        rewind(start)
        switch answer {
        case .yes: return parseArrowFunction(allowAmbiguity: true, allowReturnType: true)
        case .maybe:
            let position = scanner.tokenStart
            if !notParenthesizedArrow.isEmpty, notParenthesizedArrow.contains(position) { break }
            let arrow = parseArrowFunction(allowAmbiguity: false, allowReturnType: allowReturnType)
            if arrow.exists { return arrow }
            notParenthesizedArrow.insert(position)
            rewind(start)
        case .no: break
        }
        return token == .asyncKeyword ? tryParseAsyncSimpleArrowFunction(allowReturnType) : .none
    }

    private mutating func scanStartOfArrowFunction() -> Answer {
        if token == .asyncKeyword {
            nextToken()
            if hasPrecedingLineBreak || token != .openParenToken && token != .lessThanToken { return .no }
        }
        if token == .openParenToken { return scanStartOfParameters() }
        nextToken()
        guard isIdentifier() || token == .constKeyword else { return .no }
        guard isJSX else { return .maybe }
        // `<T,>`, `<T =` and `<T extends U` are type parameters; `<T>` is an element.
        _ = parseOptional(.constKeyword)
        switch nextToken() {
        case .commaToken, .equalsToken: return .yes
        case .extendsKeyword:
            let next = nextToken()
            return next == .equalsToken || next == .greaterThanToken || next == .slashToken ? .no : .yes
        default: return .no
        }
    }

    private mutating func scanStartOfParameters() -> Answer {
        let first = nextToken()
        switch first {
        case .closeParenToken:
            // `() {` is no arrow function, but was probably meant as one.
            let next = nextToken()
            return next == .equalsGreaterThanToken || next == .colonToken || next == .openBraceToken ? .yes : .no
        case .openBracketToken, .openBraceToken: return .maybe
        case .dotDotDotToken: return .yes
        default: break
        }
        // `(public x` is not allowed, but reads best as a parameter in the error message.
        if first.isModifier, first != .asyncKeyword, lookAhead({
            $0.nextToken()
            return $0.isIdentifier()
        }) {
            return nextToken() == .asKeyword ? .no : .yes
        }
        guard isIdentifier() || first == .thisKeyword else { return .no }
        switch nextToken() {
        case .colonToken: return .yes
        case .questionToken:
            let next = nextToken()
            return next == .colonToken || next == .commaToken || next == .equalsToken || next == .closeParenToken ? .yes : .no
        case .commaToken, .equalsToken, .closeParenToken: return .maybe
        default: return .no
        }
    }

    // MARK: Parsing

    /// With `allowAmbiguity` off, returns nothing as soon as this cannot be an arrow function.
    private mutating func parseArrowFunction(allowAmbiguity: Bool, allowReturnType: Bool) -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseSingleModifier(.asyncKeyword)
        let flags = ParseFlags(isGenerator: false, isAsync: modifiers.exists)
        let typeParameters = parseTypeParameters()
        let parameters: NodeList
        if parseExpected(.openParenToken) {
            parameters = parseParameterList(flags, allowAmbiguity: allowAmbiguity)
            if parameters.isNone { return .none }
            if !parseExpected(.closeParenToken), !allowAmbiguity { return .none }
        } else {
            guard allowAmbiguity else { return .none }
            parameters = makeMissingList()
        }
        let hasReturnColon = token == .colonToken
        let type = parseReturnType(.colonToken, isType: false)
        if !allowAmbiguity {
            // Without an arrow or a brace this was something else, such as `a ? (b) : c`.
            if type.exists, hasBlockingError(type) { return .none }
            if token != .equalsGreaterThanToken, token != .openBraceToken { return .none }
        }
        let last = token
        let arrow = parseExpectedToken(.equalsGreaterThanToken)
        let body = last == .equalsGreaterThanToken || last == .openBraceToken
            ? parseArrowFunctionBody(isAsync: modifiers.exists, allowReturnType) : parseIdentifier()
        // In `a ? (b) : c => d : e` the first colon starts a return type only if a second one follows.
        if !allowReturnType, hasReturnColon, token != .colonToken { return .none }
        let result = finish(factory.makeArrowFunction(
            modifiers: modifiers, typeParameters: typeParameters, parameters: parameters, type: type,
            fullSignature: .none, equalsGreaterThanToken: arrow, body: body), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    mutating func parseSingleModifier(_ kind: Kind) -> NodeList {
        guard token == kind else { return .none }
        let modifier = parseTokenNode()
        return factory.makeModifierList([modifier], pos: modifier.pos, end: modifier.end)
    }

    private func hasBlockingError(_ type: Node) -> Bool {
        switch type.kind {
        case .typeReference: type.asTypeReferenceNode.typeName.isMissing
        case .functionType: type.asFunctionTypeNode.parameters.isMissing || hasBlockingError(type.asFunctionTypeNode.type)
        case .constructorType: type.asConstructorTypeNode.parameters.isMissing || hasBlockingError(type.asConstructorTypeNode.type)
        case .parenthesizedType: hasBlockingError(type.asParenthesizedTypeNode.type)
        default: false
        }
    }

    private mutating func parseArrowFunctionBody(isAsync: Bool, _ allowReturnType: Bool) -> Node {
        var flags = ParseFlags(isGenerator: false, isAsync: isAsync)
        if token == .openBraceToken { return parseFunctionBlock(flags) }
        if token != .semicolonToken, token != .functionKeyword, token != .classKeyword, token != .identifier,
           isStartOfStatement(), !isStartOfExpressionStatement() {
            // A plain statement after the arrow: most likely the opening brace is missing. Parsing a
            // block keeps its closing brace from ending something further out.
            flags |= .ignoreMissingOpenBrace
            return parseFunctionBlock(flags)
        }
        let saved = contextFlags
        setContext(.awaitContext, isAsync)
        setContext(.yieldContext, false)
        let body = parseAssignmentExpression(allowReturnType: allowReturnType)
        contextFlags = saved
        return body
    }

    private mutating func isStartOfExpressionStatement() -> Bool {
        token != .openBraceToken && token != .atToken && isStartOfExpression()
    }

    // MARK: Without parentheses

    private mutating func tryParseAsyncSimpleArrowFunction(_ allowReturnType: Bool) -> Node {
        guard lookAhead({
            $0.nextToken()
            // `async =>` is an arrow function whose parameter is named `async`.
            if $0.hasPrecedingLineBreak || $0.token == .equalsGreaterThanToken || !$0.isIdentifier() { return false }
            return $0.nextTokenWithoutCheck() == .equalsGreaterThanToken && !$0.hasPrecedingLineBreak
        }) else { return .none }
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseSingleModifier(.asyncKeyword)
        let parameter = parseBinaryExpression(.lowest)
        return parseSimpleArrowFunction(pos, jsDoc, modifiers, parameter, allowReturnType)
    }

    mutating func parseSimpleArrowFunction(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList, _ name: Node,
                                           _ allowReturnType: Bool) -> Node {
        let parameter = finish(factory.makeParameterDeclaration(
            modifiers: .none, dotDotDotToken: .none, name: name, questionToken: .none, type: .none, initializer: .none), name.pos)
        let parameters = factory.makeList([parameter], pos: parameter.pos, end: parameter.end)
        let arrow = parseExpectedToken(.equalsGreaterThanToken)
        let body = parseArrowFunctionBody(isAsync: modifiers.exists, allowReturnType)
        return finish(factory.makeArrowFunction(
            modifiers: modifiers, typeParameters: .none, parameters: parameters, type: .none, fullSignature: .none,
            equalsGreaterThanToken: arrow, body: body), pos, jsDoc)
    }
}
