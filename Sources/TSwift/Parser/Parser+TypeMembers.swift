extension Parser {
    mutating func parseTypeLiteral() -> Node {
        let pos = nodePos
        return finish(factory.makeTypeLiteralNode(members: parseObjectTypeMembers()), pos)
    }

    mutating func parseObjectTypeMembers() -> NodeList {
        guard parseExpected(.openBraceToken) else { return makeMissingList() }
        let members = parseList(.typeMembers) { $0.parseTypeMember() }
        parseExpected(.closeBraceToken)
        return members
    }

    @inline(__always)
    mutating func parseTypeMemberSemicolon() {
        // A comma can end a member too, on the same line or the next.
        if !parseOptional(.commaToken) { parseSemicolon() }
    }

    private mutating func parseTypeMember() -> Node {
        if token == .openParenToken || token == .lessThanToken { return parseSignatureMember(.callSignature) }
        if token == .newKeyword, lookAhead({
            let next = $0.nextToken()
            return next == .openParenToken || next == .lessThanToken
        }) { return parseSignatureMember(.constructSignature) }
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseModifiers()
        if parseContextualModifier(.getKeyword) { return parseAccessor(.getAccessor, pos, jsDoc, modifiers, .type) }
        if parseContextualModifier(.setKeyword) { return parseAccessor(.setAccessor, pos, jsDoc, modifiers, .type) }
        if isIndexSignature() { return parseIndexSignature(pos, jsDoc, modifiers) }
        return parsePropertyOrMethodSignature(pos, jsDoc, modifiers)
    }

    private mutating func parseSignatureMember(_ kind: Kind) -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        if kind == .constructSignature { parseExpected(.newKeyword) }
        let typeParameters = parseTypeParameters()
        let parameters = parseParameters(.type)
        let type = parseReturnType(.colonToken, isType: true)
        parseTypeMemberSemicolon()
        let node = kind == .callSignature
            ? factory.makeCallSignatureDeclaration(typeParameters: typeParameters, parameters: parameters, type: type)
            : factory.makeConstructSignatureDeclaration(typeParameters: typeParameters, parameters: parameters, type: type)
        return finish(node, pos, jsDoc)
    }

    private mutating func parsePropertyOrMethodSignature(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let name = parsePropertyName()
        let question = parseOptionalToken(.questionToken)
        let node: Node
        if token == .openParenToken || token == .lessThanToken {
            let typeParameters = parseTypeParameters()
            let parameters = parseParameters(.type)
            let type = parseReturnType(.colonToken, isType: true)
            node = factory.makeMethodSignatureDeclaration(modifiers: modifiers, name: name, postfixToken: question,
                                                          typeParameters: typeParameters, parameters: parameters, type: type)
        } else {
            let type = parseTypeAnnotation()
            // A value is not allowed here. It is parsed so the checker can report it.
            let initializer = parseInitializer()
            node = factory.makePropertySignatureDeclaration(modifiers: modifiers, name: name, postfixToken: question,
                                                            type: type, initializer: initializer)
        }
        parseTypeMemberSemicolon()
        return finish(node, pos, jsDoc)
    }

    // MARK: Index signatures

    @inline(__always)
    mutating func isIndexSignature() -> Bool {
        token == .openBracketToken && lookAhead { $0.scanStartOfIndexSignature() }
    }

    /// Only `[name:` is right, but anything that cannot be a computed name is taken as well.
    private mutating func scanStartOfIndexSignature() -> Bool {
        nextToken()
        if token == .dotDotDotToken || token == .closeBracketToken { return true }
        if token.isModifier {
            nextToken()
            if isIdentifier() { return true }
        } else {
            guard isIdentifier() else { return false }
            nextToken()
        }
        if token == .colonToken || token == .commaToken { return true }
        guard token == .questionToken else { return false }
        let next = nextToken()
        return next == .colonToken || next == .commaToken || next == .closeBracketToken
    }

    mutating func parseIndexSignature(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let parameters = parseBracketedList(.parameters, .openBracketToken, .closeBracketToken) { $0.parseParameter() }
        let type = parseTypeAnnotation()
        parseTypeMemberSemicolon()
        return finish(factory.makeIndexSignatureDeclaration(modifiers: modifiers, parameters: parameters, type: type), pos, jsDoc)
    }

    // MARK: Mapped types

    mutating func scanStartOfMappedType() -> Bool {
        nextToken()
        if token == .plusToken || token == .minusToken { return nextToken() == .readonlyKeyword }
        if token == .readonlyKeyword { nextToken() }
        guard token == .openBracketToken else { return false }
        nextToken()
        return isIdentifier() && nextToken() == .inKeyword
    }

    mutating func parseMappedType() -> Node {
        let pos = nodePos
        parseExpected(.openBraceToken)
        let readonly = parseMappedTypeModifier(.readonlyKeyword)
        parseExpected(.openBracketToken)
        let typeParameter = parseMappedTypeParameter()
        let nameType = parseOptional(.asKeyword) ? parseType() : .none
        parseExpected(.closeBracketToken)
        let question = parseMappedTypeModifier(.questionToken)
        let type = parseTypeAnnotation()
        parseSemicolon()
        let members = parseList(.typeMembers) { $0.parseTypeMember() }
        parseExpected(.closeBraceToken)
        return finish(factory.makeMappedTypeNode(readonlyToken: readonly, typeParameter: typeParameter, nameType: nameType,
                                                 questionToken: question, type: type, members: members), pos)
    }

    /// `readonly` or `?`, with an optional `+` or `-` before it. Returns the sign if there is one.
    private mutating func parseMappedTypeModifier(_ kind: Kind) -> Node {
        guard token == kind || token == .plusToken || token == .minusToken else { return .none }
        let result = parseTokenNode()
        if result.kind != kind { parseExpected(kind) }
        return result
    }

    private mutating func parseMappedTypeParameter() -> Node {
        let pos = nodePos
        let name = parseIdentifierName()
        parseExpected(.inKeyword)
        let type = parseType()
        return finish(factory.makeTypeParameterDeclaration(modifiers: .none, name: name, constraint: type, expression: .none,
                                                           defaultType: .none), pos)
    }
}
