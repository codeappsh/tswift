extension Parser {
    // MARK: Lists

    /// Parses elements until the list ends and leaves them on the scratch stack, from the returned index.
    @inline(__always)
    mutating func parseElements(_ kind: ParsingContext, _ element: (inout Parser) -> Node) -> Int {
        let savedContexts = parsingContexts
        parsingContexts |= kind.bit
        let outerReparsed = isJavaScript ? takeReparseList() : []
        let start = scratch.count
        while !isListTerminator(kind) {
            if isListElement(kind, inErrorRecovery: false) {
                let node = element(&self)
                if _slowPath(!reparseList.isEmpty) {
                    pushReparsed(allowsDeclarations: kind == .sourceElements || kind == .blockStatements)
                }
                scratch.push(node)
                continue
            }
            if abortParsingListOrMoveToNextToken(kind) { break }
        }
        if isJavaScript { reparseList = outerReparsed + reparseList }
        parsingContexts = savedContexts
        return start
    }

    private mutating func takeReparseList() -> [Node] {
        defer { reparseList = [] }
        return reparseList
    }

    /// Adds declarations made from JSDoc before the statement they came with. Types and imports
    /// that this list cannot hold stay in the reparse list, for a list further out.
    @inline(never)
    private mutating func pushReparsed(allowsDeclarations: Bool) {
        var remaining: [Node] = []
        for node in reparseList {
            if !allowsDeclarations, node.kind == .jsTypeAliasDeclaration || node.kind == .jsImportDeclaration {
                remaining.append(node)
            } else {
                scratch.push(node)
            }
        }
        reparseList = remaining
    }

    /// Moves everything above `start` from the scratch stack to a list.
    @inline(__always)
    mutating func popList(_ start: Int, pos: Int, end: Int, flags: UInt32 = 0) -> NodeList {
        defer { scratch.count = start }
        return factory.makeList(scratch.base + start, scratch.count &- start, pos: pos, end: end, flags: flags)
    }

    @inline(__always)
    mutating func parseList(_ kind: ParsingContext, _ element: (inout Parser) -> Node) -> NodeList {
        let pos = nodePos
        let start = parseElements(kind, element)
        return popList(start, pos: pos, end: nodePos)
    }

    /// Parses a list with commas between its elements. Returns nothing if an element returned nothing.
    @inline(__always)
    mutating func parseDelimitedList(_ kind: ParsingContext, _ element: (inout Parser) -> Node) -> NodeList {
        let pos = nodePos
        let savedContexts = parsingContexts
        parsingContexts |= kind.bit
        let start = scratch.count
        while true {
            if isListElement(kind, inErrorRecovery: false) {
                let elementPos = nodePos
                let node = element(&self)
                if node.isNone {
                    parsingContexts = savedContexts
                    scratch.count = start
                    return .none
                }
                scratch.push(node)
                if parseOptional(.commaToken) { continue }
                if isListTerminator(kind) { break }
                recoverFromMissingComma(kind, elementPos)
                continue
            }
            if isListTerminator(kind) || abortParsingListOrMoveToNextToken(kind) { break }
        }
        parsingContexts = savedContexts
        return popList(start, pos: pos, end: nodePos)
    }

    @inline(never)
    private mutating func recoverFromMissingComma(_ kind: ParsingContext, _ elementPos: Int) {
        if token != .commaToken, kind == .enumMembers {
            error(.an_enum_member_name_must_be_followed_by_a_or)
        } else {
            parseExpected(.commaToken)
        }
        // People separate object members with semicolons. The error is already reported, so go on.
        if kind == .objectLiteralMembers || kind == .importAttributes, token == .semicolonToken, !hasPrecedingLineBreak {
            nextToken()
        }
        // Nothing was consumed: skip a token, or this would never end.
        if elementPos == nodePos { nextToken() }
    }

    /// Returns a missing list if the opening token is not there.
    @inline(__always)
    mutating func parseBracketedList(_ kind: ParsingContext, _ open: Kind, _ close: Kind,
                                     _ element: (inout Parser) -> Node) -> NodeList {
        guard parseExpected(open) else { return makeMissingList() }
        let result = parseDelimitedList(kind, element)
        parseExpected(close)
        return result
    }

    mutating func makeEmptyList() -> NodeList { factory.makeEmptyList(pos: nodePos, end: nodePos) }
    mutating func makeMissingList() -> NodeList {
        factory.makeEmptyList(pos: nodePos, end: nodePos, flags: NodeList.missingBit)
    }

    // MARK: Recovering from errors

    @inline(never)
    private mutating func abortParsingListOrMoveToNextToken(_ kind: ParsingContext) -> Bool {
        reportListError(kind)
        if isInSomeParsingContext() { return true }
        nextToken()
        return false
    }

    /// Whether the token starts or ends an element of this list or any list around it.
    private mutating func isInSomeParsingContext() -> Bool {
        assert(parsingContexts != 0)
        for index in 0..<ParsingContext.count where parsingContexts & (1 << index) != 0 {
            let kind = ParsingContext(index: index)
            if isListElement(kind, inErrorRecovery: true) || isListTerminator(kind) { return true }
        }
        return false
    }

    private mutating func reportListError(_ context: ParsingContext) {
        switch context {
        case .sourceElements:
            if token == .defaultKeyword { error(.x_0_expected, "export") } else { error(.declaration_or_statement_expected) }
        case .blockStatements: error(.declaration_or_statement_expected)
        case .switchClauses: error(.x_case_or_default_expected)
        case .switchClauseStatements: error(.statement_expected)
        case .restProperties, .typeMembers: error(.property_or_signature_expected)
        case .classMembers: error(.unexpected_token_A_constructor_method_accessor_or_property_was_expected)
        case .enumMembers: error(.enum_member_expected)
        case .heritageClauseElement: error(.expression_expected)
        case .variableDeclarations:
            if token.isKeyword { error(.x_0_is_not_allowed_as_a_variable_declaration_name, token.text) }
            else { error(.variable_declaration_expected) }
        case .objectBindingElements: error(.property_destructuring_pattern_expected)
        case .arrayBindingElements: error(.array_element_destructuring_pattern_expected)
        case .argumentExpressions: error(.argument_expression_expected)
        case .objectLiteralMembers: error(.property_assignment_expected)
        case .arrayLiteralMembers: error(.expression_or_comma_expected)
        case .jsDocParameters: error(.parameter_declaration_expected)
        case .parameters:
            if token.isKeyword { error(.x_0_is_not_allowed_as_a_parameter_name, token.text) }
            else { error(.parameter_declaration_expected) }
        case .typeParameters: error(.type_parameter_declaration_expected)
        case .typeArguments: error(.type_argument_expected)
        case .tupleElementTypes: error(.type_expected)
        case .heritageClauses: error(.unexpected_token_expected)
        case .importOrExportSpecifiers:
            if token == .fromKeyword { error(.x_0_expected, "}") } else { error(.identifier_expected) }
        case .jsxAttributes, .jsxChildren, .jsDocComment: error(.identifier_expected)
        case .importAttributes: error(.identifier_or_string_literal_expected)
        }
    }

    // MARK: What each list holds

    @inline(__always)
    private mutating func isListElement(_ kind: ParsingContext, inErrorRecovery: Bool) -> Bool {
        switch kind {
        case .sourceElements, .blockStatements, .switchClauseStatements:
            // While recovering, a semicolon says nothing about which list we are in.
            return !(token == .semicolonToken && inErrorRecovery) && isStartOfStatement()
        case .switchClauses:
            return token == .caseKeyword || token == .defaultKeyword
        case .typeMembers:
            return isTypeMemberStart()
        case .classMembers:
            return isClassMemberStart() || token == .semicolonToken && !inErrorRecovery
        case .enumMembers:
            return token == .openBracketToken || isLiteralPropertyName
        case .objectLiteralMembers:
            switch token {
            case .openBracketToken, .asteriskToken, .dotDotDotToken, .dotToken: return true
            default: return isLiteralPropertyName
            }
        case .restProperties:
            return isLiteralPropertyName
        case .objectBindingElements:
            return token == .openBracketToken || token == .dotDotDotToken || isLiteralPropertyName
        case .importAttributes:
            return isImportAttributeName
        case .heritageClauseElement:
            // `{ ... }` is an expression only if `,` or `{` follows; otherwise it is the class body.
            if token == .openBraceToken { return isValidHeritageClauseObjectLiteral() }
            let isStart = inErrorRecovery ? isIdentifier() : isStartOfLeftHandSideExpression()
            return isStart && !isHeritageClauseExtendsOrImplementsKeyword()
        case .variableDeclarations:
            return isBindingIdentifierOrPrivateIdentifierOrPattern()
        case .arrayBindingElements:
            return token == .commaToken || token == .dotDotDotToken || isBindingIdentifierOrPrivateIdentifierOrPattern()
        case .typeParameters:
            return token == .inKeyword || token == .constKeyword || isIdentifier()
        case .arrayLiteralMembers:
            if token == .commaToken || token == .dotToken { return true }
            return token == .dotDotDotToken || isStartOfExpression()
        case .argumentExpressions:
            return token == .dotDotDotToken || isStartOfExpression()
        case .parameters:
            return isStartOfParameter(isJSDocParameter: false)
        case .jsDocParameters:
            return isStartOfParameter(isJSDocParameter: true)
        case .typeArguments, .tupleElementTypes:
            return token == .commaToken || isStartOfType()
        case .heritageClauses:
            return token == .extendsKeyword || token == .implementsKeyword
        case .importOrExportSpecifiers:
            // In `import { from "mod"`, stopping here gives a better message.
            if token == .fromKeyword, lookAhead({ $0.nextToken() == .stringLiteral }) { return false }
            return token == .stringLiteral || token.isIdentifierOrKeyword
        case .jsxAttributes:
            return token.isIdentifierOrKeyword || token == .openBraceToken
        case .jsxChildren, .jsDocComment:
            return true
        }
    }

    @inline(__always)
    private mutating func isListTerminator(_ kind: ParsingContext) -> Bool {
        if token == .endOfFile { return true }
        // Tokens other than the closing one are here for better error recovery.
        switch kind {
        case .blockStatements, .switchClauses, .typeMembers, .classMembers, .enumMembers, .objectLiteralMembers,
             .objectBindingElements, .importOrExportSpecifiers, .importAttributes:
            return token == .closeBraceToken
        case .switchClauseStatements:
            return token == .closeBraceToken || token == .caseKeyword || token == .defaultKeyword
        case .heritageClauseElement:
            return token == .openBraceToken || token == .extendsKeyword || token == .implementsKeyword
        case .variableDeclarations:
            return canParseSemicolon() || token == .inKeyword || token == .ofKeyword || token == .equalsGreaterThanToken
        case .typeParameters:
            return token == .greaterThanToken || token == .openParenToken || token == .openBraceToken
                || token == .extendsKeyword || token == .implementsKeyword
        case .argumentExpressions:
            return token == .closeParenToken || token == .semicolonToken
        case .arrayLiteralMembers, .tupleElementTypes, .arrayBindingElements:
            return token == .closeBracketToken
        case .jsDocParameters, .parameters, .restProperties:
            return token == .closeParenToken || token == .closeBracketToken
        case .typeArguments:
            return token != .commaToken
        case .heritageClauses:
            return token == .openBraceToken || token == .closeBraceToken
        case .jsxAttributes:
            return token == .greaterThanToken || token == .slashToken
        case .jsxChildren:
            return token == .lessThanToken && lookAhead { $0.nextToken() == .slashToken }
        case .sourceElements, .jsDocComment:
            return false
        }
    }
}
