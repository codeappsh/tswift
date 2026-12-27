extension Parser {
    /// A class declaration or expression.
    mutating func parseClass(_ kind: Kind, _ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let (savedFlags, savedAwait) = (contextFlags, statementHasAwaitIdentifier)
        parseExpected(.classKeyword)
        let name = parseNameOfClass()
        let typeParameters = parseTypeParameters()
        let isTopLevel = parsingContexts & ParsingContext.sourceElements.bit != 0
            && parsingContexts & (ParsingContext.blockStatements.bit | ParsingContext.switchClauseStatements.bit) == 0
        if isTopLevel, modifiers.modifierFlags.has(.export) { setContext(.awaitContext, true) }
        let heritage = parseHeritageClauses(isInterface: false)
        let members: NodeList
        if parseExpected(.openBraceToken) {
            members = parseList(.classMembers) { $0.parseClassElement() }
            parseExpected(.closeBraceToken)
        } else {
            members = makeMissingList()
        }
        contextFlags = savedFlags
        if modifiers.modifierFlags.has(.ambient) { statementHasAwaitIdentifier = savedAwait }
        let node = kind == .classDeclaration
            ? factory.makeClassDeclaration(modifiers: modifiers, name: name, typeParameters: typeParameters,
                                           heritageClauses: heritage, members: members)
            : factory.makeClassExpression(modifiers: modifiers, name: name, typeParameters: typeParameters,
                                          heritageClauses: heritage, members: members)
        let result = finish(node, pos, jsDoc)
        if contextFlags.has(.javaScriptFile) {
            checkJSSyntax(result)
            for clause in heritage where clause.asHeritageClause.token == .extendsKeyword {
                for type in clause.asHeritageClause.types { checkJSSyntax(type) }
            }
        }
        return result
    }

    private mutating func parseNameOfClass() -> Node {
        // `class implements X` has no name, but `class implements {` is named `implements`.
        let isImplementsClause = token == .implementsKeyword && lookAhead { $0.nextToken().isIdentifierOrKeyword }
        return isBindingIdentifier() && !isImplementsClause ? parseBindingIdentifier() : .none
    }

    // MARK: Heritage clauses

    mutating func parseHeritageClauses(isInterface: Bool) -> NodeList {
        guard token == .extendsKeyword || token == .implementsKeyword else { return .none }
        return parseList(.heritageClauses) { $0.parseHeritageClause(isInterface: isInterface) }
    }

    private mutating func parseHeritageClause(isInterface: Bool) -> Node {
        let pos = nodePos
        let kind = token
        nextToken()
        // An interface extends types; a class implements types but extends an expression.
        let holdsTypes = kind == (isInterface ? .extendsKeyword : .implementsKeyword)
        let types = parseDelimitedList(.heritageClauseElement) {
            holdsTypes ? $0.parseTypeHeritageClauseElement() : $0.parseExpressionWithTypeArguments()
        }
        let result = finish(factory.makeHeritageClause(token: kind, types: types), pos)
        checkJSSyntax(result)
        return result
    }

    private mutating func parseTypeHeritageClauseElement() -> Node {
        let pos = nodePos
        let element = parseExpressionWithTypeArguments()
        let expression = element.asExpressionWithTypeArguments.expression
        guard isDottedName(expression) else { return element }
        let name = makeEntityName(from: expression)
        return finish(factory.makeTypeReferenceNode(
            typeName: name, typeArguments: element.asExpressionWithTypeArguments.typeArguments), pos)
    }

    private func isDottedName(_ node: Node) -> Bool {
        if node.kind == .identifier { return node.isPresent }
        return node.kind == .propertyAccessExpression && !node.flags.has(.optionalChain)
            && node.asPropertyAccessExpression.name.isPresent && isDottedName(node.asPropertyAccessExpression.expression)
    }

    private mutating func makeEntityName(from node: Node) -> Node {
        if node.kind == .identifier { return node }
        let access = node.asPropertyAccessExpression
        let left = makeEntityName(from: access.expression)
        return finish(factory.makeQualifiedName(left: left, right: access.name), node.pos, node.end)
    }

    mutating func parseExpressionWithTypeArguments() -> Node {
        let pos = nodePos
        let expression = parseLeftHandSideExpressionOrHigher()
        if expression.kind == .expressionWithTypeArguments { return expression }
        let typeArguments = parseTypeArguments()
        return finish(factory.makeExpressionWithTypeArguments(expression: expression, typeArguments: typeArguments), pos)
    }

    // MARK: Members

    private mutating func parseClassElement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        if token == .semicolonToken {
            nextToken()
            return finish(factory.makeSemicolonClassElement(), pos, jsDoc)
        }
        let modifiers = parseModifiers(allowDecorators: true, permitConst: true, stopAtStaticBlock: true)
        if token == .staticKeyword, isNext(.openBraceToken) { return parseStaticBlock(pos, jsDoc, modifiers) }
        if parseContextualModifier(.getKeyword) { return parseAccessor(.getAccessor, pos, jsDoc, modifiers, .none) }
        if parseContextualModifier(.setKeyword) { return parseAccessor(.setAccessor, pos, jsDoc, modifiers, .none) }
        if isStartOfConstructor() { return parseConstructor(pos, jsDoc, modifiers) }
        // Before the names, because `[` can start an index signature or a computed name.
        if isIndexSignature() {
            let result = parseIndexSignature(pos, jsDoc, modifiers)
            checkJSSyntax(result)
            return result
        }
        if isLiteralPropertyName || token == .asteriskToken || token == .openBracketToken {
            return withAmbientContext(if: modifiers) { $0.parsePropertyOrMethod(pos, jsDoc, modifiers) }
        }
        // Only modifiers: take them as a property without a name.
        precondition(modifiers.exists, "A class member was expected here")
        error(.declaration_expected, from: nodePos, to: nodePos)
        let name = makeMissingIdentifier()
        return parseProperty(pos, jsDoc, modifiers, name, .none)
    }

    private mutating func parseStaticBlock(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        parseExpected(.staticKeyword)
        let saved = contextFlags
        setContext(.yieldContext, false)
        setContext(.awaitContext, true)
        let body = parseBlock()
        contextFlags = saved
        return finish(factory.makeClassStaticBlockDeclaration(modifiers: modifiers, body: body), pos, jsDoc)
    }

    private mutating func isStartOfConstructor() -> Bool {
        if token == .constructorKeyword { return true }
        return token == .stringLiteral && scanner.tokenValue() == "constructor" && isNext(.openParenToken)
    }

    private mutating func parseConstructor(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        nextToken()
        let typeParameters = parseTypeParameters()
        let parameters = parseParameters(.none)
        let type = parseReturnType(.colonToken, isType: false)
        let body = parseFunctionBlockOrSemicolon(.none, orReport: .x_or_expected)
        let result = finish(factory.makeConstructorDeclaration(
            modifiers: modifiers, typeParameters: typeParameters, parameters: parameters, type: type,
            fullSignature: .none, body: body), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    private mutating func parsePropertyOrMethod(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let asterisk = parseOptionalToken(.asteriskToken)
        let name = parsePropertyName()
        // The grammar does not allow a question mark on a method; the checker reports it.
        let question = parseOptionalToken(.questionToken)
        if asterisk.exists || token == .openParenToken || token == .lessThanToken {
            return parseMethod(pos, jsDoc, modifiers, asterisk, name, question, orReport: .x_or_expected)
        }
        return parseProperty(pos, jsDoc, modifiers, name, question)
    }

    mutating func parseMethod(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList, _ asterisk: Node,
                              _ name: Node, _ question: Node, orReport message: Message? = nil) -> Node {
        let flags = ParseFlags(isGenerator: asterisk.exists, isAsync: modifiers.modifierFlags.has(.async))
        let typeParameters = parseTypeParameters()
        let parameters = parseParameters(flags)
        let type = parseReturnType(.colonToken, isType: false)
        let body = parseFunctionBlockOrSemicolon(flags, orReport: message)
        let result = finish(factory.makeMethodDeclaration(
            modifiers: modifiers, asteriskToken: asterisk, name: name, postfixToken: question,
            typeParameters: typeParameters, parameters: parameters, type: type, fullSignature: .none, body: body), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    private mutating func parseProperty(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList, _ name: Node,
                                        _ question: Node) -> Node {
        var postfix = question
        if postfix.isNone, !hasPrecedingLineBreak { postfix = parseOptionalToken(.exclamationToken) }
        let type = parseTypeAnnotation()
        let initializer = withContext(.yieldContext | .awaitContext | .disallowInContext, false) { $0.parseInitializer() }
        parseSemicolonAfterProperty(name, type, initializer)
        let result = finish(factory.makePropertyDeclaration(modifiers: modifiers, name: name, postfixToken: postfix,
                                                            type: type, initializer: initializer), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    private mutating func parseSemicolonAfterProperty(_ name: Node, _ type: Node, _ initializer: Node) {
        if token == .atToken, !hasPrecedingLineBreak {
            error(.decorators_must_precede_the_name_and_all_keywords_of_property_declarations)
        } else if token == .openParenToken {
            error(.cannot_start_a_function_call_in_a_type_annotation)
            nextToken()
        } else if type.exists, !canParseSemicolon() {
            if initializer.exists { errorExpected(.semicolonToken) } else { error(.expected_for_property_initializer) }
        } else if !tryParseSemicolon() {
            if initializer.exists { errorExpected(.semicolonToken) } else { reportMissingSemicolon(after: name) }
        }
    }
}
