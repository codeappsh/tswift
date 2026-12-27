struct ParseFlags: FlagSet {
    var raw: UInt8
    static var none: Self { Self(raw: 0) }
    static var yield: Self { bit(0) }
    static var await: Self { bit(1) }
    /// Inside a type, where functions have no bodies.
    static var type: Self { bit(2) }
    static var ignoreMissingOpenBrace: Self { bit(4) }

    @inline(__always) init(raw: UInt8) { self.raw = raw }

    @inline(__always)
    init(isGenerator: Bool, isAsync: Bool) { raw = (isGenerator ? 1 : 0) | (isAsync ? 2 : 0) }
}

extension Parser {
    mutating func parseFunctionDeclaration(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        parseExpected(.functionKeyword)
        let asterisk = parseOptionalToken(.asteriskToken)
        // The checker reports a function that may not be named `await`.
        let needsName = !modifiers.modifierFlags.has(.default) || isBindingIdentifier()
        let name = needsName ? parseBindingIdentifier() : .none
        let flags = ParseFlags(isGenerator: asterisk.exists, isAsync: modifiers.modifierFlags.has(.async))
        let typeParameters = parseTypeParameters()
        let saved = contextFlags
        if modifiers.modifierFlags.has(.export) { setContext(.awaitContext, true) }
        let parameters = parseParameters(flags)
        let type = parseReturnType(.colonToken, isType: false)
        let body = parseFunctionBlockOrSemicolon(flags, orReport: .x_or_expected)
        contextFlags = saved
        let result = finish(factory.makeFunctionDeclaration(
            modifiers: modifiers, asteriskToken: asterisk, name: name, typeParameters: typeParameters,
            parameters: parameters, type: type, fullSignature: .none, body: body), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    // MARK: Bodies

    mutating func parseFunctionBlockOrSemicolon(_ flags: ParseFlags, orReport message: Message? = nil) -> Node {
        if token != .openBraceToken {
            if flags.has(.type) {
                parseTypeMemberSemicolon()
                return .none
            }
            if tryParseSemicolon() { return .none }
        }
        return parseFunctionBlock(flags, orReport: message)
    }

    mutating func parseFunctionBlock(_ flags: ParseFlags, orReport message: Message? = nil) -> Node {
        let (savedFlags, savedAwait) = (contextFlags, statementHasAwaitIdentifier)
        setContext(.yieldContext, flags.has(.yield))
        setContext(.awaitContext, flags.has(.await))
        // The function may be inside a decorator, but its body is not.
        setContext(.decoratorContext, false)
        let block = parseBlock(ignoreMissingOpenBrace: flags.has(.ignoreMissingOpenBrace), orReport: message)
        contextFlags = savedFlags
        statementHasAwaitIdentifier = savedAwait
        return block
    }

    // MARK: Type parameters

    @inline(__always)
    mutating func parseTypeParameters() -> NodeList {
        token == .lessThanToken ? parseTypeParameterList() : .none
    }

    private mutating func parseTypeParameterList() -> NodeList {
        parseBracketedList(.typeParameters, .lessThanToken, .greaterThanToken) { $0.parseTypeParameter() }
    }

    mutating func parseTypeParameter() -> Node {
        let pos = nodePos
        let modifiers = parseModifiers(permitConst: true)
        let name = parseIdentifier()
        var (constraint, expression) = (Node.none, Node.none)
        if parseOptional(.extendsKeyword) {
            // People write expressions here by mistake. Parse one to recover, and report it later. Not a
            // whole expression: in `<T extends "">`, the `>` must stay.
            if isStartOfType() || !isStartOfExpression() { constraint = parseType() }
            else { expression = parseUnaryExpressionOrHigher() }
        }
        let defaultType = parseOptional(.equalsToken) ? parseType() : .none
        return finish(factory.makeTypeParameterDeclaration(modifiers: modifiers, name: name, constraint: constraint,
                                                           expression: expression, defaultType: defaultType), pos)
    }

    // MARK: Parameters

    mutating func parseParameters(_ flags: ParseFlags) -> NodeList {
        guard parseExpected(.openParenToken) else { return makeMissingList() }
        let parameters = parseParameterList(flags, allowAmbiguity: true)
        parseExpected(.closeParenToken)
        return parameters
    }

    mutating func parseParameterList(_ flags: ParseFlags, allowAmbiguity: Bool) -> NodeList {
        let saved = contextFlags
        let inAwaitContext = saved.has(.awaitContext)
        setContext(.yieldContext, flags.has(.yield))
        setContext(.awaitContext, flags.has(.await))
        defer { contextFlags = saved }
        return parseDelimitedList(.parameters) {
            let parameter = $0.parseParameter(inOuterAwaitContext: inAwaitContext, allowAmbiguity: allowAmbiguity)
            if parameter.exists, !flags.has(.type) { $0.checkJSSyntax(parameter) }
            return parameter
        }
    }

    /// Returns nothing if ambiguity is not allowed and this may not be a parameter after all.
    mutating func parseParameter(inOuterAwaitContext: Bool = false, allowAmbiguity: Bool = true) -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        // Decorators see the await context around the function; the rest sees the function's own.
        let modifiers = withContext(.awaitContext, inOuterAwaitContext) { $0.parseModifiers(allowDecorators: true) }
        if token == .thisKeyword {
            let name = parseIdentifier(if: true)
            let type = parseTypeAnnotation()
            if modifiers.exists {
                error(.neither_decorators_nor_modifiers_may_be_applied_to_this_parameters, at: modifiers[0].range)
            }
            return finish(factory.makeParameterDeclaration(
                modifiers: modifiers, dotDotDotToken: .none, name: name, questionToken: .none, type: type,
                initializer: .none), pos, jsDoc)
        }
        let dots = parseOptionalToken(.dotDotDotToken)
        if !allowAmbiguity, !isParameterNameStart() { return .none }
        let name = parseNameOfParameter(hasModifiers: modifiers.exists)
        let question = parseOptionalToken(.questionToken)
        let type = parseTypeAnnotation()
        let initializer = parseInitializer()
        return finish(factory.makeParameterDeclaration(
            modifiers: modifiers, dotDotDotToken: dots, name: name, questionToken: question, type: type,
            initializer: initializer), pos, jsDoc)
    }

    /// Accepts `await` and `yield` even where they are not allowed: reporting their use later gives far
    /// better errors than deciding that this is no parameter list.
    private func isParameterNameStart() -> Bool {
        isBindingIdentifier() || token == .openBracketToken || token == .openBraceToken
    }

    private mutating func parseNameOfParameter(hasModifiers: Bool) -> Node {
        let name = parseIdentifierOrPattern(privateMessage: .private_identifiers_cannot_be_used_as_parameters)
        // `function f(static)` starts like a parameter but consumes nothing. Skip it, or this never ends.
        if name.pos == name.end, !hasModifiers, token.isModifier { nextToken() }
        return name
    }

    // MARK: Return types

    @inline(__always)
    mutating func parseReturnType(_ returnToken: Kind, isType: Bool) -> Node {
        guard shouldParseReturnType(returnToken, isType: isType) else { return .none }
        return withContext(.disallowConditionalTypesContext, false) { $0.parseTypeOrTypePredicate() }
    }

    private mutating func shouldParseReturnType(_ returnToken: Kind, isType: Bool) -> Bool {
        if returnToken == .equalsGreaterThanToken {
            parseExpected(returnToken)
            return true
        }
        if parseOptional(.colonToken) { return true }
        if isType, token == .equalsGreaterThanToken {
            // Easy to get wrong, so parse the type anyway.
            errorExpected(.colonToken)
            nextToken()
            return true
        }
        return false
    }

    mutating func parseTypeOrTypePredicate() -> Node {
        if isIdentifier(), mayPrecede("i") {
            let start = mark()
            let pos = nodePos
            let name = parseIdentifier()
            if token == .isKeyword, !hasPrecedingLineBreak {
                nextToken()
                let type = parseType()
                return finish(factory.makeTypePredicateNode(assertsModifier: .none, parameterName: name, type: type), pos)
            }
            rewind(start)
        }
        return parseType()
    }

    /// False if the next token surely does not start with the given character.
    @inline(__always)
    func mayPrecede(_ first: Unicode.Scalar) -> Bool {
        let byte = byteAfterToken()
        return byte == 0 || byte == UInt8(ascii: first) || byte == UInt8(ascii: "\\")
    }

    // MARK: Accessors

    mutating func parseAccessor(_ kind: Kind, _ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList,
                                _ flags: ParseFlags) -> Node {
        let name = parsePropertyName()
        // Type parameters, and the type of a setter, are errors the checker reports.
        let typeParameters = parseTypeParameters()
        let parameters = parseParameters(.none)
        let type = parseReturnType(.colonToken, isType: false)
        let body = parseFunctionBlockOrSemicolon(flags)
        let accessor = kind == .getAccessor
            ? factory.makeGetAccessorDeclaration(modifiers: modifiers, name: name, typeParameters: typeParameters,
                                                 parameters: parameters, type: type, fullSignature: .none, body: body)
            : factory.makeSetAccessorDeclaration(modifiers: modifiers, name: name, typeParameters: typeParameters,
                                                 parameters: parameters, type: type, fullSignature: .none, body: body)
        let result = finish(accessor, pos, jsDoc)
        if !flags.has(.type) { checkJSSyntax(result) }
        return result
    }
}
