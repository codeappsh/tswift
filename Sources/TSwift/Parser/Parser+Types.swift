extension Parser {
    mutating func parseType() -> Node {
        let saved = contextFlags
        // `yield` and `await` are ordinary names inside a type.
        setContext(.typeExcludesFlags, false)
        defer { contextFlags = saved }
        if isStartOfFunctionType() { return parseFunctionType() }
        let pos = nodePos
        let type = parseUnionType()
        if token == .extendsKeyword, !hasPrecedingLineBreak, !contextFlags.has(.disallowConditionalTypesContext) {
            return parseConditionalTypeRest(type, pos)
        }
        return type
    }

    private mutating func parseConditionalTypeRest(_ checkType: Node, _ pos: Int) -> Node {
        nextToken()
        // What follows `extends` cannot be a conditional type itself.
        let extendsType = withContext(.disallowConditionalTypesContext, true) { $0.parseType() }
        parseExpected(.questionToken)
        let trueType = withContext(.disallowConditionalTypesContext, false) { $0.parseType() }
        parseExpected(.colonToken)
        let falseType = withContext(.disallowConditionalTypesContext, false) { $0.parseType() }
        return finish(factory.makeConditionalTypeNode(checkType: checkType, extendsType: extendsType, trueType: trueType,
                                                      falseType: falseType), pos)
    }

    // MARK: Unions and intersections

    @inline(__always)
    private mutating func parseUnionType() -> Node {
        parseOperatorType(.barToken) { $0.parseIntersectionType() }
    }

    @inline(__always)
    private mutating func parseIntersectionType() -> Node {
        parseOperatorType(.ampersandToken) { $0.parseTypeOperatorOrHigher() }
    }

    @inline(__always)
    private mutating func parseOperatorType(_ kind: Kind, _ parsePart: (inout Parser) -> Node) -> Node {
        let pos = nodePos
        let hasLeadingOperator = parseOptional(kind)
        let first = hasLeadingOperator ? parseFunctionTypeToReport(kind, or: parsePart) : parsePart(&self)
        guard token == kind || hasLeadingOperator else { return first }
        let start = scratch.count
        scratch.push(first)
        while parseOptional(kind) {
            let part = parseFunctionTypeToReport(kind, or: parsePart)
            scratch.push(part)
        }
        let types = popList(start, pos: pos, end: nodePos)
        return finish(kind == .barToken ? factory.makeUnionTypeNode(types: types)
            : factory.makeIntersectionTypeNode(types: types), pos)
    }

    /// Function types need parentheses inside unions. Parse one without them, and say so.
    @inline(__always)
    private mutating func parseFunctionTypeToReport(_ kind: Kind, or parsePart: (inout Parser) -> Node) -> Node {
        guard isStartOfFunctionType() else { return parsePart(&self) }
        let type = parseFunctionType()
        let message: Message = switch (type.kind == .functionType, kind == .barToken) {
        case (true, true): .function_type_notation_must_be_parenthesized_when_used_in_a_union_type
        case (true, false): .function_type_notation_must_be_parenthesized_when_used_in_an_intersection_type
        case (false, true): .constructor_type_notation_must_be_parenthesized_when_used_in_a_union_type
        case (false, false): .constructor_type_notation_must_be_parenthesized_when_used_in_an_intersection_type
        }
        error(message, at: type.range)
        return type
    }

    // MARK: Operators

    mutating func parseTypeOperatorOrHigher() -> Node {
        switch token {
        case .keyOfKeyword, .uniqueKeyword, .readonlyKeyword, .inferKeyword:
            // Before a dot, these words are the start of a qualified name.
            if isNext(.dotToken) { break }
            let pos = nodePos
            let kind = token
            nextToken()
            if kind == .inferKeyword {
                return finish(factory.makeInferTypeNode(typeParameter: parseTypeParameterOfInferType()), pos)
            }
            return finish(factory.makeTypeOperatorNode(operatorKind: kind, type: parseTypeOperatorOrHigher()), pos)
        default: break
        }
        let saved = contextFlags
        setContext(.disallowConditionalTypesContext, false)
        let type = parsePostfixTypeOrHigher()
        contextFlags = saved
        return type
    }

    private mutating func parseTypeParameterOfInferType() -> Node {
        let pos = nodePos
        let name = parseIdentifier()
        let constraint = token == .extendsKeyword ? attempt { $0.parseConstraintOfInferType() } : .none
        return finish(factory.makeTypeParameterDeclaration(modifiers: .none, name: name, constraint: constraint,
                                                           expression: .none, defaultType: .none), pos)
    }

    private mutating func parseConstraintOfInferType() -> Node {
        nextToken()
        let constraint = withContext(.disallowConditionalTypesContext, true) { $0.parseType() }
        // Before a question mark, `extends` was the start of a conditional type.
        return contextFlags.has(.disallowConditionalTypesContext) || token != .questionToken ? constraint : .none
    }

    private mutating func parsePostfixTypeOrHigher() -> Node {
        let pos = nodePos
        var type = parseNonArrayType()
        while !hasPrecedingLineBreak {
            switch token {
            case .exclamationToken:
                nextToken()
                type = finish(factory.makeJSDocNonNullableType(type: type), pos)
            case .questionToken:
                // If a type follows, this is a conditional type.
                if lookAhead({
                    $0.nextToken()
                    return $0.isStartOfType()
                }) { return type }
                nextToken()
                type = finish(factory.makeJSDocNullableType(type: type), pos)
            case .openBracketToken:
                nextToken()
                if token != .closeBracketToken, isStartOfType() {
                    let index = parseType()
                    parseExpected(.closeBracketToken)
                    type = finish(factory.makeIndexedAccessTypeNode(objectType: type, indexType: index), pos)
                } else {
                    parseExpected(.closeBracketToken)
                    type = finish(factory.makeArrayTypeNode(elementType: type), pos)
                }
            default:
                return type
            }
        }
        return type
    }

    // MARK: Simple types

    private mutating func parseNonArrayType() -> Node {
        switch token {
        case .identifier: return parseTypeReference()
        case .anyKeyword, .unknownKeyword, .stringKeyword, .numberKeyword, .bigIntKeyword, .symbolKeyword, .booleanKeyword,
             .undefinedKeyword, .neverKeyword, .objectKeyword:
            // Before a dot, these words are the start of a qualified name.
            return mayPrecede(".") && isNext(.dotToken) ? parseTypeReference() : parseKeywordTypeNode()
        case .voidKeyword: return parseKeywordTypeNode()
        case .asteriskEqualsToken:
            // `*=` in a JSDoc type is `*` followed by `=`.
            _ = scanner.rescanAsteriskEquals()
            return parseJSDocAllType()
        case .asteriskToken: return parseJSDocAllType()
        case .questionQuestionToken:
            _ = scanner.rescanQuestion()
            return parseJSDocPrefixType()
        case .questionToken, .exclamationToken: return parseJSDocPrefixType()
        case .noSubstitutionTemplateLiteral, .stringLiteral, .numericLiteral, .bigIntLiteral, .trueKeyword, .falseKeyword,
             .nullKeyword:
            return parseLiteralType(isNegative: false)
        case .minusToken: return isNextNumericOrBigIntLiteral() ? parseLiteralType(isNegative: true) : parseTypeReference()
        case .thisKeyword: return parseThisType()
        case .typeOfKeyword: return isNext(.importKeyword) ? parseImportType() : parseTypeQuery()
        case .openBraceToken: return lookAhead { $0.scanStartOfMappedType() } ? parseMappedType() : parseTypeLiteral()
        case .openBracketToken: return parseTupleType()
        case .openParenToken: return parseParenthesizedType()
        case .importKeyword: return parseImportType()
        case .assertsKeyword: return isNextIdentifierOrKeywordOnSameLine() ? parseAssertsPredicate() : parseTypeReference()
        case .templateHead: return parseTemplateType()
        default: return parseTypeReference()
        }
    }

    mutating func parseKeywordTypeNode() -> Node {
        let pos = nodePos
        let node = factory.makeKeywordTypeNode(token)
        nextToken()
        return finish(node, pos)
    }

    private mutating func parseThisTypeNode() -> Node {
        let pos = nodePos
        nextToken()
        return finish(factory.makeThisTypeNode(), pos)
    }

    private mutating func parseThisType() -> Node {
        let this = parseThisTypeNode()
        guard token == .isKeyword, !hasPrecedingLineBreak else { return this }
        nextToken()
        let type = parseType()
        return finish(factory.makeTypePredicateNode(assertsModifier: .none, parameterName: this, type: type), this.pos)
    }

    private mutating func parseAssertsPredicate() -> Node {
        let pos = nodePos
        let asserts = parseExpectedToken(.assertsKeyword)
        let name = token == .thisKeyword ? parseThisTypeNode() : parseIdentifier()
        let type = parseOptional(.isKeyword) ? parseType() : .none
        return finish(factory.makeTypePredicateNode(assertsModifier: asserts, parameterName: name, type: type), pos)
    }

    private mutating func parseLiteralType(isNegative: Bool) -> Node {
        let pos = nodePos
        if isNegative { nextToken() }
        var expression = token.isKeyword ? parseKeywordExpression() : parseLiteralExpression()
        if isNegative {
            expression = finish(factory.makePrefixUnaryExpression(operatorKind: .minusToken, operand: expression), pos)
        }
        return finish(factory.makeLiteralTypeNode(literal: expression), pos)
    }

    private mutating func parseParenthesizedType() -> Node {
        let pos = nodePos
        parseExpected(.openParenToken)
        let type = parseType()
        parseExpected(.closeParenToken)
        return finish(factory.makeParenthesizedTypeNode(type: type), pos)
    }

    private mutating func parseTemplateType() -> Node {
        let pos = nodePos
        let head = parseTemplateHead(isTagged: false)
        let spans = parseTemplateSpans { parser in
            let start = parser.nodePos
            let type = parser.parseType()
            let literal = parser.parseLiteralOfTemplateSpan(isTagged: false)
            return (parser.finish(parser.factory.makeTemplateLiteralTypeSpan(type: type, literal: literal), start), literal)
        }
        return finish(factory.makeTemplateLiteralTypeNode(head: head, templateSpans: spans), pos)
    }

    // MARK: References

    @inline(__always)
    private mutating func parseTypeReference() -> Node {
        let pos = nodePos
        let name = parseEntityName(allowReservedWords: true, orReport: .type_expected)
        let typeArguments = parseTypeArgumentsOfReference()
        return finish(factory.makeTypeReferenceNode(typeName: name, typeArguments: typeArguments), pos)
    }

    @inline(__always)
    private mutating func parseTypeArgumentsOfReference() -> NodeList {
        guard token == .lessThanToken || token == .lessThanLessThanToken, !hasPrecedingLineBreak else { return .none }
        _ = scanner.rescanLessThan()
        return parseTypeArguments()
    }

    @inline(__always)
    mutating func parseTypeArguments() -> NodeList {
        token == .lessThanToken ? parseTypeArgumentList() : .none
    }

    private mutating func parseTypeArgumentList() -> NodeList {
        parseBracketedList(.typeArguments, .lessThanToken, .greaterThanToken) { $0.parseType() }
    }

    private mutating func parseTypeQuery() -> Node {
        let pos = nodePos
        parseExpected(.typeOfKeyword)
        let name = parseEntityName(allowReservedWords: true, allowPrivateName: true)
        // On the next line, `<` starts something else.
        let typeArguments = hasPrecedingLineBreak ? .none : parseTypeArguments()
        return finish(factory.makeTypeQueryNode(exprName: name, typeArguments: typeArguments), pos)
    }

    private mutating func parseImportType() -> Node {
        sourceFlags |= .possiblyContainsDynamicImport
        let pos = nodePos
        let isTypeOf = parseOptional(.typeOfKeyword)
        parseExpected(.importKeyword)
        parseExpected(.openParenToken)
        let argument = parseType()
        let attributes = parseOptional(.commaToken) ? parseAttributesOfImportType() : .none
        parseExpected(.closeParenToken)
        let qualifier = parseOptional(.dotToken) ? parseEntityName(allowReservedWords: true, orReport: .type_expected) : .none
        let typeArguments = parseTypeArgumentsOfReference()
        let result = finish(factory.makeImportTypeNode(isTypeOf: isTypeOf, argument: argument, attributes: attributes,
                                                       qualifier: qualifier, typeArguments: typeArguments), pos)
        if argument.kind == .literalType, argument.asLiteralTypeNode.literal.kind == .stringLiteral {
            dynamicImports.append(DynamicImport(node: result, specifier: argument.asLiteralTypeNode.literal))
        }
        return result
    }

    private mutating func parseAttributesOfImportType() -> Node {
        let openBracePosition = scanner.tokenStart
        parseExpected(.openBraceToken)
        let keyword = token
        if keyword == .withKeyword || keyword == .assertKeyword {
            reportAssertKeyword()
            nextToken()
        } else {
            errorExpected(.withKeyword)
        }
        parseExpected(.colonToken)
        let attributes = parseImportAttributes(keyword, skipKeyword: true)
        _ = parseOptional(.commaToken)
        parseCloseBrace(matching: openBracePosition)
        return attributes
    }

    // MARK: Tuples

    private mutating func parseTupleType() -> Node {
        let pos = nodePos
        let elements = parseBracketedList(.tupleElementTypes, .openBracketToken, .closeBracketToken) { $0.parseTupleElement() }
        return finish(factory.makeTupleTypeNode(elements: elements), pos)
    }

    private mutating func parseTupleElement() -> Node {
        guard token == .dotDotDotToken || token.isIdentifierOrKeyword, lookAhead({ $0.scanStartOfNamedTupleMember() }) else {
            return parseTupleElementType()
        }
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let dots = parseOptionalToken(.dotDotDotToken)
        let name = parseIdentifierName()
        let question = parseOptionalToken(.questionToken)
        parseExpected(.colonToken)
        let type = parseTupleElementType()
        return finish(factory.makeNamedTupleMember(dotDotDotToken: dots, name: name, questionToken: question, type: type), pos, jsDoc)
    }

    private mutating func scanStartOfNamedTupleMember() -> Bool {
        if token == .dotDotDotToken { nextToken() }
        guard token.isIdentifierOrKeyword else { return false }
        let next = nextToken()
        return next == .colonToken || next == .questionToken && nextToken() == .colonToken
    }

    private mutating func parseTupleElementType() -> Node {
        let pos = nodePos
        if parseOptional(.dotDotDotToken) { return finish(factory.makeRestTypeNode(type: parseType()), pos) }
        let type = parseType()
        guard type.kind == .jsDocNullableType, type.pos == type.asJSDocNullableType.type.pos else { return type }
        // In a tuple, `T?` is an optional element.
        let optional = factory.makeOptionalTypeNode(type: type.asJSDocNullableType.type)
        optional.flags = type.flags
        optional.range = type.range
        return optional
    }

    // MARK: Function types

    @inline(__always)
    private mutating func isStartOfFunctionType() -> Bool {
        switch token {
        case .lessThanToken, .newKeyword: true
        case .openParenToken: lookAhead { $0.scanStartOfFunctionType() }
        case .abstractKeyword: isNext(.newKeyword)
        default: false
        }
    }

    private mutating func scanStartOfFunctionType() -> Bool {
        nextToken()
        if token == .closeParenToken || token == .dotDotDotToken { return true }
        guard skipParameterStart() else { return false }
        switch token {
        case .colonToken, .commaToken, .questionToken, .equalsToken: return true
        case .closeParenToken: return nextToken() == .equalsGreaterThanToken
        default: return false
        }
    }

    private mutating func skipParameterStart() -> Bool {
        if token.isModifier { _ = parseModifiers() }
        _ = parseOptional(.dotDotDotToken)
        if isIdentifier() || token == .thisKeyword {
            nextToken()
            return true
        }
        guard token == .openBracketToken || token == .openBraceToken else { return false }
        // A pattern only if it parses without errors.
        let errorCount = scanner.diagnostics.items.count
        _ = parseIdentifierOrPattern()
        return errorCount == scanner.diagnostics.items.count
    }

    private mutating func parseFunctionType() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let modifiers = parseSingleModifier(.abstractKeyword)
        let isConstructor = parseOptional(.newKeyword)
        let typeParameters = parseTypeParameters()
        let parameters = parseParameters(.type)
        let type = parseReturnType(.equalsGreaterThanToken, isType: false)
        let node = isConstructor
            ? factory.makeConstructorTypeNode(modifiers: modifiers, typeParameters: typeParameters, parameters: parameters, type: type)
            : factory.makeFunctionTypeNode(typeParameters: typeParameters, parameters: parameters, type: type)
        return finish(node, pos, jsDoc)
    }

    // MARK: JSDoc types

    private mutating func parseJSDocAllType() -> Node {
        let pos = nodePos
        nextToken()
        return finish(factory.makeJSDocAllType(), pos)
    }

    /// `?T` or `!T`.
    private mutating func parseJSDocPrefixType() -> Node {
        let pos = nodePos
        let isNullable = token == .questionToken
        nextToken()
        let type = parseTypeOperatorOrHigher()
        return finish(isNullable ? factory.makeJSDocNullableType(type: type) : factory.makeJSDocNonNullableType(type: type), pos)
    }

    mutating func parseJSDocType() -> Node {
        scanner.state.jsDocAsteriskDepth += 1
        let pos = nodePos
        let hasDots = parseOptional(.dotDotDotToken)
        var type = parseTypeOrTypePredicate()
        scanner.state.jsDocAsteriskDepth -= 1
        if hasDots { type = finish(factory.makeJSDocVariadicType(type: type), pos) }
        guard token == .equalsToken else { return type }
        nextToken()
        return finish(factory.makeJSDocOptionalType(type: type), pos)
    }
}
