extension Parser {
    mutating func parseImport(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        parseExpected(.importKeyword)
        let afterImport = nodePos
        // Names here are always parsed as in an await context, so they never call for parsing again.
        let savedAwait = statementHasAwaitIdentifier
        let phaseCandidate: Kind = token == .deferKeyword || token == .sourceKeyword ? token : .unknown
        var name = isIdentifier() ? parseIdentifier() : .none
        var phase = Kind.unknown
        if name.exists, name.asIdentifier.text == "type", isTypeModifierOfImport() {
            phase = .typeKeyword
        } else if name.exists, phaseCandidate != .unknown, isPhaseModifierOfImport() {
            phase = phaseCandidate
        }
        if phase != .unknown { name = isIdentifier() ? parseIdentifier() : .none }

        if name.exists, token != .commaToken, token != .fromKeyword, phase == .unknown || phase == .typeKeyword {
            let result = parseImportEquals(pos, jsDoc, modifiers, name, isTypeOnly: phase == .typeKeyword)
            checkJSSyntax(result)
            statementHasAwaitIdentifier = savedAwait
            return result
        }
        let clause = tryParseImportClause(name, afterImport, phase)
        statementHasAwaitIdentifier = savedAwait
        let specifier = parseModuleSpecifier()
        let attributes = tryParseImportAttributes()
        parseSemicolon()
        let result = finish(factory.makeImportDeclaration(.importDeclaration, modifiers: modifiers, importClause: clause,
                                                          moduleSpecifier: specifier, attributes: attributes), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    /// Whether the `type` just parsed is a modifier, not the name being imported.
    private mutating func isTypeModifierOfImport() -> Bool {
        if token == .fromKeyword {
            guard isIdentifier(), lookAhead({
                let next = $0.nextToken()
                return next == .fromKeyword || next == .equalsToken
            }) else { return false }
        }
        return isIdentifier() || token == .asteriskToken || token == .openBraceToken
    }

    private mutating func isPhaseModifierOfImport() -> Bool {
        if token == .commaToken || token == .equalsToken { return false }
        return token != .fromKeyword || !isNext(.stringLiteral)
    }

    private mutating func parseImportEquals(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList, _ name: Node,
                                            isTypeOnly: Bool) -> Node {
        parseExpected(.equalsToken)
        let isRequire = token == .requireKeyword && isNext(.openParenToken)
        let reference = isRequire ? parseExternalModuleReference() : parseEntityName(allowReservedWords: false)
        parseSemicolon()
        return finish(factory.makeImportEqualsDeclaration(modifiers: modifiers, isTypeOnly: isTypeOnly, name: name,
                                                          moduleReference: reference), pos, jsDoc)
    }

    private mutating func parseExternalModuleReference() -> Node {
        let savedAwait = statementHasAwaitIdentifier
        let pos = nodePos
        parseExpected(.requireKeyword)
        parseExpected(.openParenToken)
        let expression = parseModuleSpecifier()
        parseExpected(.closeParenToken)
        let result = finish(factory.makeExternalModuleReference(expression: expression), pos)
        statementHasAwaitIdentifier = savedAwait
        return result
    }

    /// Takes any expression, though only a string is allowed. The checker reports the rest.
    mutating func parseModuleSpecifier() -> Node {
        token == .stringLiteral ? parseLiteralExpression() : parseExpression()
    }

    // MARK: Import clauses

    mutating func tryParseImportClause(_ name: Node, _ pos: Int, _ phase: Kind, inJSDoc: Bool = false) -> Node {
        if name.exists || token == .asteriskToken || token == .openBraceToken {
            let clause = parseImportClause(name, pos, phase, inJSDoc: inJSDoc)
            parseExpected(.fromKeyword)
            return clause
        }
        if phase == .deferKeyword || phase == .sourceKeyword {
            return finish(factory.makeImportClause(phaseModifier: phase, name: .none, namedBindings: .none), pos)
        }
        return .none
    }

    private mutating func parseImportClause(_ name: Node, _ pos: Int, _ phase: Kind, inJSDoc: Bool) -> Node {
        let savedAwait = statementHasAwaitIdentifier
        var bindings = Node.none
        if name.isNone || parseOptional(.commaToken) {
            if inJSDoc { scanner.state.jsDocAsteriskDepth += 1 }
            bindings = token == .asteriskToken ? parseNamespaceImport() : parseNamedImports()
            if inJSDoc { scanner.state.jsDocAsteriskDepth -= 1 }
        }
        let result = finish(factory.makeImportClause(phaseModifier: phase, name: name, namedBindings: bindings), pos)
        statementHasAwaitIdentifier = savedAwait
        return result
    }

    private mutating func parseNamespaceImport() -> Node {
        let pos = nodePos
        parseExpected(.asteriskToken)
        parseExpected(.asKeyword)
        let name = parseIdentifier()
        return finish(factory.makeNamespaceImport(name: name), pos)
    }

    private mutating func parseNamedImports() -> Node {
        let pos = nodePos
        let imports = parseBracketedList(.importOrExportSpecifiers, .openBraceToken, .closeBraceToken) {
            $0.parseImportSpecifier()
        }
        return finish(factory.makeNamedImports(elements: imports), pos)
    }

    private mutating func parseImportSpecifier() -> Node {
        let pos = nodePos
        var specifier = parseSpecifier(disallowKeywords: true)
        if specifier.name.kind != .identifier {
            error(.identifier_expected, at: skipTrivia(specifier.name.range))
            specifier.name = finish(makeIdentifier(.none), specifier.name.pos)
        }
        let result = finish(factory.makeImportSpecifier(isTypeOnly: specifier.isTypeOnly, propertyName: specifier.propertyName,
                                                        name: specifier.name), pos)
        checkJSSyntax(result)
        return result
    }

    // MARK: Specifiers

    private struct Specifier {
        var isTypeOnly = false
        var propertyName = Node.none
        var name = Node.none
        var isNameValid = true
    }

    private mutating func parseSpecifier(disallowKeywords: Bool) -> Specifier {
        var result = Specifier()
        var canHaveAs = true
        func parseName(_ parser: inout Parser) {
            result.isNameValid = !(disallowKeywords && parser.token.isKeyword && !parser.isIdentifier())
            result.name = parser.parseModuleExportName()
        }
        parseName(&self)
        if result.name.isIdentifier(named: "type") {
            // `type` may be a modifier or the name, most of all if `as` follows:
            //   { type }          name: type
            //   { type as }       type only, name: as
            //   { type as as }    name: as, propertyName: type
            //   { type as as as } type only, name: as, propertyName: as
            if token == .asKeyword {
                let firstAs = parseIdentifierName()
                if token == .asKeyword {
                    let secondAs = parseIdentifierName()
                    canHaveAs = false
                    if isImportAttributeName {
                        result.isTypeOnly = true
                        result.propertyName = firstAs
                        parseName(&self)
                    } else {
                        result.propertyName = result.name
                        result.name = secondAs
                    }
                } else if isImportAttributeName {
                    result.propertyName = result.name
                    canHaveAs = false
                    parseName(&self)
                } else {
                    result.isTypeOnly = true
                    result.name = firstAs
                }
            } else if isImportAttributeName {
                result.isTypeOnly = true
                parseName(&self)
            }
        }
        if canHaveAs, token == .asKeyword {
            result.propertyName = result.name
            nextToken()
            parseName(&self)
        }
        if !result.isNameValid { error(.identifier_expected, at: skipTrivia(result.name.range)) }
        return result
    }

    private mutating func parseModuleExportName() -> Node {
        token == .stringLiteral ? parseLiteralExpression() : parseIdentifierName()
    }

    // MARK: Attributes

    mutating func tryParseImportAttributes() -> Node {
        guard token == .withKeyword || token == .assertKeyword && !hasPrecedingLineBreak else { return .none }
        reportAssertKeyword()
        return parseImportAttributes(token)
    }

    mutating func reportAssertKeyword() {
        if token == .assertKeyword {
            error(.import_assertions_have_been_replaced_by_import_attributes_Use_with_instead_of_assert)
        }
    }

    mutating func parseImportAttributes(_ keyword: Kind, skipKeyword: Bool = false) -> Node {
        let pos = nodePos
        if !skipKeyword { parseExpected(keyword) }
        let openBracePosition = scanner.tokenStart
        guard parseExpected(.openBraceToken) else {
            return finish(factory.makeImportAttributes(token: keyword, attributes: makeEmptyList(), multiLine: false), pos)
        }
        let multiLine = hasPrecedingLineBreak
        let elements = parseDelimitedList(.importAttributes) { $0.parseImportAttribute() }
        parseCloseBrace(matching: openBracePosition)
        return finish(factory.makeImportAttributes(token: keyword, attributes: elements, multiLine: multiLine), pos)
    }

    /// Expects `}`. If it is missing, points the last error at the brace it should have closed.
    mutating func parseCloseBrace(matching openBracePosition: Int) {
        if parseExpected(.closeBraceToken) { return }
        guard let last = scanner.diagnostics.items.last, last.message.code == Message.x_0_expected.code else { return }
        last.related.append(Diagnostic(.the_parser_expected_to_find_a_1_to_match_the_0_token_here,
                                       TextRange(openBracePosition, openBracePosition), ["{", "}"]))
    }

    private mutating func parseImportAttribute() -> Node {
        let pos = nodePos
        var name = Node.none
        if token.isIdentifierOrKeyword { name = parseIdentifierName() }
        else if token == .stringLiteral { name = parseLiteralExpression() }
        if name.exists { parseExpected(.colonToken) } else { error(.identifier_or_string_literal_expected) }
        let value = parseAssignmentExpression()
        return finish(factory.makeImportAttribute(name: name, value: value), pos)
    }

    // MARK: Exports

    mutating func parseExportAssignment(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let (savedFlags, savedAwait) = (contextFlags, statementHasAwaitIdentifier)
        setContext(.awaitContext, true)
        let isExportEquals = parseOptional(.equalsToken)
        if !isExportEquals { parseExpected(.defaultKeyword) }
        let expression = parseAssignmentExpression()
        parseSemicolon()
        contextFlags = savedFlags
        statementHasAwaitIdentifier = savedAwait
        let result = finish(factory.makeExportAssignment(modifiers: modifiers, isExportEquals: isExportEquals, type: .none,
                                                         expression: expression), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    /// `export as namespace Name`.
    mutating func parseNamespaceExportDeclaration(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        parseExpected(.asKeyword)
        parseExpected(.namespaceKeyword)
        let savedAwait = statementHasAwaitIdentifier
        let name = parseIdentifier()
        statementHasAwaitIdentifier = savedAwait
        parseSemicolon()
        // Modifiers are not allowed here. They are kept so the checker can report them.
        return finish(factory.makeNamespaceExportDeclaration(modifiers: modifiers, name: name), pos, jsDoc)
    }

    mutating func parseExportDeclaration(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let (savedFlags, savedAwait) = (contextFlags, statementHasAwaitIdentifier)
        setContext(.awaitContext, true)
        var (clause, specifier, attributes) = (Node.none, Node.none, Node.none)
        let isTypeOnly = parseOptional(.typeKeyword)
        let namespaceExportPos = nodePos
        if parseOptional(.asteriskToken) {
            if parseOptional(.asKeyword) {
                let name = parseModuleExportName()
                clause = finish(factory.makeNamespaceExport(name: name), namespaceExportPos)
            }
            parseExpected(.fromKeyword)
            specifier = parseModuleSpecifier()
        } else {
            clause = parseNamedExports()
            // `from` is easily forgotten, or taken as a name when the clause was not closed. A string on
            // the same line shows that a module was meant.
            if token == .fromKeyword || token == .stringLiteral && !hasPrecedingLineBreak {
                parseExpected(.fromKeyword)
                specifier = parseModuleSpecifier()
            }
        }
        if specifier.exists, token == .withKeyword || token == .assertKeyword, !hasPrecedingLineBreak {
            reportAssertKeyword()
            attributes = parseImportAttributes(token)
        }
        parseSemicolon()
        contextFlags = savedFlags
        statementHasAwaitIdentifier = savedAwait
        let result = finish(factory.makeExportDeclaration(modifiers: modifiers, isTypeOnly: isTypeOnly, exportClause: clause,
                                                          moduleSpecifier: specifier, attributes: attributes), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    private mutating func parseNamedExports() -> Node {
        let pos = nodePos
        let exports = parseBracketedList(.importOrExportSpecifiers, .openBraceToken, .closeBraceToken) {
            $0.parseExportSpecifier()
        }
        return finish(factory.makeNamedExports(elements: exports), pos)
    }

    private mutating func parseExportSpecifier() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let specifier = parseSpecifier(disallowKeywords: false)
        let result = finish(factory.makeExportSpecifier(isTypeOnly: specifier.isTypeOnly, propertyName: specifier.propertyName,
                                                        name: specifier.name), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }
}
