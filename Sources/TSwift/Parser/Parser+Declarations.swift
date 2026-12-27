extension Parser {
    mutating func parseDeclaration() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseModifiers(allowDecorators: true)
        return withAmbientContext(if: modifiers) { $0.parseDeclaration(pos, jsDoc, modifiers) }
    }

    private mutating func parseDeclaration(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        switch token {
        case .varKeyword, .letKeyword, .constKeyword, .usingKeyword: return parseVariableStatement(pos, jsDoc, modifiers)
        case .awaitKeyword:
            if isAwaitUsingDeclaration() { return parseVariableStatement(pos, jsDoc, modifiers) }
        case .functionKeyword: return parseFunctionDeclaration(pos, jsDoc, modifiers)
        case .classKeyword: return parseClass(.classDeclaration, pos, jsDoc, modifiers)
        case .interfaceKeyword: return parseInterface(pos, jsDoc, modifiers)
        case .typeKeyword: return parseTypeAlias(pos, jsDoc, modifiers)
        case .enumKeyword: return parseEnum(pos, jsDoc, modifiers)
        case .globalKeyword, .moduleKeyword, .namespaceKeyword: return parseModule(pos, jsDoc, modifiers)
        case .importKeyword: return parseImport(pos, jsDoc, modifiers)
        case .exportKeyword:
            nextToken()
            switch token {
            case .defaultKeyword, .equalsToken: return parseExportAssignment(pos, jsDoc, modifiers)
            case .asKeyword: return parseNamespaceExportDeclaration(pos, jsDoc, modifiers)
            default: return parseExportDeclaration(pos, jsDoc, modifiers)
            }
        default: break
        }
        // Modifiers or decorators with nothing after them.
        precondition(modifiers.exists, "A declaration was expected here")
        error(.declaration_expected, from: nodePos, to: nodePos)
        return finish(factory.makeMissingDeclaration(modifiers: modifiers), pos)
    }

    private mutating func parseInterface(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        parseExpected(.interfaceKeyword)
        let name = parseIdentifier()
        let typeParameters = parseTypeParameters()
        let heritage = parseHeritageClauses(isInterface: true)
        let members = parseObjectTypeMembers()
        let result = finish(factory.makeInterfaceDeclaration(modifiers: modifiers, name: name, typeParameters: typeParameters,
                                                             heritageClauses: heritage, members: members), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    private mutating func parseTypeAlias(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        parseExpected(.typeKeyword)
        if hasPrecedingLineBreak { error(.line_break_not_permitted_here) }
        let name = parseIdentifier()
        let typeParameters = parseTypeParameters()
        parseExpected(.equalsToken)
        let isIntrinsic = token == .intrinsicKeyword && !isNext(.dotToken)
        let type = isIntrinsic ? parseKeywordTypeNode() : parseType()
        parseSemicolon()
        let result = finish(factory.makeTypeAliasDeclaration(.typeAliasDeclaration, modifiers: modifiers, name: name,
                                                             typeParameters: typeParameters, type: type), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    // MARK: Enums

    private mutating func parseEnum(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let savedAwait = statementHasAwaitIdentifier
        parseExpected(.enumKeyword)
        let name = parseIdentifier()
        let members: NodeList
        if parseExpected(.openBraceToken) {
            members = withContext(.yieldContext | .awaitContext, false) {
                $0.parseDelimitedList(.enumMembers) { $0.parseEnumMember() }
            }
            parseExpected(.closeBraceToken)
        } else {
            members = makeMissingList()
        }
        let result = finish(factory.makeEnumDeclaration(modifiers: modifiers, name: name, members: members), pos, jsDoc)
        checkJSSyntax(result)
        statementHasAwaitIdentifier = savedAwait
        return result
    }

    private mutating func parseEnumMember() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let name = parsePropertyName()
        let initializer = withContext(.disallowInContext, false) { $0.parseInitializer() }
        return finish(factory.makeEnumMember(name: name, initializer: initializer), pos, jsDoc)
    }

    // MARK: Modules and namespaces

    private mutating func parseModule(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        if token == .globalKeyword { return parseAmbientModule(pos, jsDoc, modifiers) }
        if parseOptional(.namespaceKeyword) { return parseNamespace(pos, jsDoc, modifiers, isNested: false, .namespaceKeyword) }
        parseExpected(.moduleKeyword)
        if token == .stringLiteral { return parseAmbientModule(pos, jsDoc, modifiers) }
        return parseNamespace(pos, jsDoc, modifiers, isNested: false, .moduleKeyword)
    }

    /// `declare module "name" { }` or `declare global { }`.
    private mutating func parseAmbientModule(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let savedAwait = statementHasAwaitIdentifier
        let keyword: Kind = token == .globalKeyword ? .globalKeyword : .moduleKeyword
        let name = keyword == .globalKeyword ? parseIdentifier() : parseLiteralExpression()
        let attributes = keyword == .moduleKeyword && parseOptional(.withKeyword) ? parseTypeLiteral() : .none
        var body = Node.none
        if token == .openBraceToken { body = parseModuleBlock() } else { parseSemicolon() }
        let result = finish(factory.makeModuleDeclaration(modifiers: modifiers, keyword: keyword, name: name,
                                                          attributes: attributes, body: body), pos, jsDoc)
        statementHasAwaitIdentifier = savedAwait
        return result
    }

    private mutating func parseModuleBlock() -> Node {
        let pos = nodePos
        let statements: NodeList
        if parseExpected(.openBraceToken) {
            statements = parseList(.blockStatements) { $0.parseStatement() }
            parseExpected(.closeBraceToken)
        } else {
            statements = makeMissingList()
        }
        return finish(factory.makeModuleBlock(statements: statements), pos)
    }

    private mutating func parseNamespace(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList, isNested: Bool,
                                         _ keyword: Kind) -> Node {
        let savedAwait = statementHasAwaitIdentifier
        let name = isNested ? parseIdentifierName() : parseIdentifier()
        let body: Node
        if parseOptional(.dotToken) {
            // `namespace A.B { }` means `namespace A { export namespace B { } }`.
            let export = factory.makeToken(.exportKeyword)
            export.range = TextRange(nodePos, nodePos)
            export.flags = .reparsed
            let implied = factory.makeModifierList([export], pos: nodePos, end: nodePos)
            body = parseNamespace(nodePos, JSDocMark(flags: .none), implied, isNested: true, keyword)
        } else {
            body = parseModuleBlock()
        }
        let result = finish(factory.makeModuleDeclaration(modifiers: modifiers, keyword: keyword, name: name,
                                                          attributes: .none, body: body), pos, jsDoc)
        checkJSSyntax(result)
        statementHasAwaitIdentifier = savedAwait
        return result
    }
}
