/// Property access, calls, and everything else that follows a primary expression.
extension Parser {
    mutating func parseLeftHandSideExpressionOrHigher() -> Node {
        let pos = nodePos
        let expression: Node
        if _slowPath(token == .importKeyword) {
            expression = parseImportExpression()
        } else if token == .superKeyword {
            expression = parseSuperExpression()
        } else {
            expression = parseMemberExpressionRest(pos, parsePrimaryExpression(), allowOptionalChain: true)
        }
        if token != .openParenToken, token != .questionDotToken { return expression }
        return parseCallExpressionRest(pos, expression)
    }

    private mutating func parseImportExpression() -> Node {
        let pos = nodePos
        if lookAhead({
            let next = $0.nextToken()
            return next == .openParenToken || next == .lessThanToken
        }) {
            sourceFlags |= .possiblyContainsDynamicImport
            return parseMemberExpressionRest(pos, parseKeywordExpression(), allowOptionalChain: true)
        }
        guard isNext(.dotToken) else {
            return parseMemberExpressionRest(pos, parsePrimaryExpression(), allowOptionalChain: true)
        }
        nextToken()
        nextToken()
        let isPhase = token == .deferKeyword || token == .sourceKeyword
        if isPhase, scanner.tokenFlags.has(.unicodeEscape | .extendedUnicodeEscape) {
            error(.keywords_cannot_contain_escape_characters)
        }
        let name = parseIdentifierName()
        let expression = finish(factory.makeMetaProperty(keywordToken: .importKeyword, name: name), pos)
        if !isPhase { sourceFlags |= .possiblyContainsImportMeta }
        else if token == .openParenToken || token == .lessThanToken { sourceFlags |= .possiblyContainsDynamicImport }
        return parseMemberExpressionRest(pos, expression, allowOptionalChain: true)
    }

    private mutating func parseSuperExpression() -> Node {
        let pos = nodePos
        var expression = parseKeywordExpression()
        if token == .lessThanToken {
            let start = nodePos
            let typeArguments = tryParseTypeArgumentsInExpression()
            if typeArguments.exists {
                if isStartOfTemplate {
                    // Take `super<T>`...`` as a tagged template whose tag is `super.` without a name.
                    error(.x_super_must_be_followed_by_an_argument_list_or_member_access)
                    let name = finish(makeIdentifier(.none), start, start)
                    let access = finish(factory.makePropertyAccessExpression(expression: expression, questionDotToken: .none,
                                                                             name: name), pos, start)
                    let tagged = parseTaggedTemplateRest(pos, access, .none, typeArguments)
                    return parseMemberExpressionRest(pos, tagged, allowOptionalChain: true)
                }
                error(.x_super_may_not_use_type_arguments, from: start, to: nodePos)
                expression = finish(factory.makeExpressionWithTypeArguments(expression: expression,
                                                                            typeArguments: typeArguments), pos)
            }
        }
        if token != .openParenToken, token != .dotToken, token != .openBracketToken {
            error(.x_super_must_be_followed_by_an_argument_list_or_member_access)
            let name = parseRightSideOfDot(allowIdentifierNames: true, allowPrivateIdentifiers: true)
            expression = finish(factory.makePropertyAccessExpression(expression: expression, questionDotToken: .none, name: name), pos)
        }
        return parseMemberExpressionRest(pos, expression, allowOptionalChain: true)
    }

    @inline(__always)
    private var isStartOfTemplate: Bool { token == .noSubstitutionTemplateLiteral || token == .templateHead }

    // MARK: Members

    mutating func parseMemberExpressionRest(_ pos: Int, _ start: Node, allowOptionalChain: Bool) -> Node {
        var expression = start
        while true {
            switch token {
            case .dotToken:
                nextToken()
                expression = parsePropertyAccessRest(pos, expression, .none)
            case .questionDotToken:
                guard allowOptionalChain, isStartOfOptionalAccess() else { return expression }
                let questionDot = parseTokenNode()
                if token.isIdentifierOrKeyword {
                    expression = parsePropertyAccessRest(pos, expression, questionDot)
                } else if parseOptional(.openBracketToken) {
                    expression = parseElementAccessRest(pos, expression, questionDot)
                } else {
                    expression = parseTaggedTemplateRest(pos, expression, questionDot, .none)
                }
            case .openBracketToken:
                // After a decorator, a bracket starts the computed name of the member.
                if contextFlags.has(.decoratorContext) { return expression }
                nextToken()
                expression = parseElementAccessRest(pos, expression, .none)
            case .noSubstitutionTemplateLiteral, .templateHead:
                if expression.kind == .expressionWithTypeArguments {
                    let original = expression.asExpressionWithTypeArguments
                    expression = parseTaggedTemplateRest(pos, original.expression, .none, original.typeArguments)
                } else {
                    expression = parseTaggedTemplateRest(pos, expression, .none, .none)
                }
            case .exclamationToken:
                if hasPrecedingLineBreak { return expression }
                nextToken()
                expression = finish(factory.makeNonNullExpression(expression: expression), pos)
                checkJSSyntax(expression)
            case .lessThanToken, .lessThanLessThanToken:
                let typeArguments = tryParseTypeArgumentsInExpression()
                if typeArguments.isNone { return expression }
                expression = finish(factory.makeExpressionWithTypeArguments(expression: expression,
                                                                            typeArguments: typeArguments), pos)
            default:
                return expression
            }
        }
    }

    private mutating func isStartOfOptionalAccess() -> Bool {
        lookAhead {
            $0.nextToken()
            return $0.token.isIdentifierOrKeyword || $0.token == .openBracketToken || $0.isStartOfTemplate
        }
    }

    @inline(__always)
    private mutating func parsePropertyAccessRest(_ pos: Int, _ expression: Node, _ questionDot: Node) -> Node {
        let name = parseRightSideOfDot(allowIdentifierNames: true, allowPrivateIdentifiers: true)
        let isChain = questionDot.exists || continuesOptionalChain(expression)
        let node = factory.makePropertyAccessExpression(expression: expression, questionDotToken: questionDot, name: name)
        if isChain {
            node.flags |= .optionalChain
            if name.kind == .privateIdentifier {
                error(.an_optional_chain_cannot_contain_private_identifiers, at: skipTrivia(name.range))
            }
        }
        if _slowPath(expression.kind == .expressionWithTypeArguments) {
            let list = expression.asExpressionWithTypeArguments.typeArguments
            if list.exists {
                error(.an_instantiation_expression_cannot_be_followed_by_a_property_access,
                      from: list.pos - 1, to: Trivia.skip(source, list.end) + 1)
            }
        }
        return finish(node, pos)
    }

    private mutating func parseElementAccessRest(_ pos: Int, _ expression: Node, _ questionDot: Node) -> Node {
        let argument: Node
        if token == .closeBracketToken {
            argument = makeMissingIdentifier()
            error(.an_element_access_expression_should_take_an_argument, from: nodePos, to: nodePos)
        } else {
            argument = parseExpressionAllowIn()
        }
        parseExpected(.closeBracketToken)
        let isChain = questionDot.exists || continuesOptionalChain(expression)
        let node = factory.makeElementAccessExpression(expression: expression, questionDotToken: questionDot,
                                                       argumentExpression: argument)
        if isChain { node.flags |= .optionalChain }
        return finish(node, pos)
    }

    /// Whether `node` is part of an optional chain, perhaps under `!` as in `a?.b!`. If so, marks
    /// the `!` expressions as part of it too.
    @inline(__always)
    private func continuesOptionalChain(_ node: Node) -> Bool {
        if node.flags.has(.optionalChain) { return true }
        return node.kind == .nonNullExpression && markOptionalChain(under: node)
    }

    private func markOptionalChain(under node: Node) -> Bool {
        var inner = node.asNonNullExpression.expression
        while inner.kind == .nonNullExpression, !inner.flags.has(.optionalChain) { inner = inner.asNonNullExpression.expression }
        guard inner.flags.has(.optionalChain) else { return false }
        var outer = node
        while outer.kind == .nonNullExpression {
            outer.flags |= .optionalChain
            outer = outer.asNonNullExpression.expression
        }
        return true
    }

    // MARK: Calls

    mutating func parseCallExpressionRest(_ pos: Int, _ start: Node) -> Node {
        var expression = start
        while true {
            expression = parseMemberExpressionRest(pos, expression, allowOptionalChain: true)
            var typeArguments = NodeList.none
            let questionDot = parseOptionalToken(.questionDotToken)
            if questionDot.exists {
                typeArguments = tryParseTypeArgumentsInExpression()
                if isStartOfTemplate {
                    expression = parseTaggedTemplateRest(pos, expression, questionDot, typeArguments)
                    continue
                }
            }
            if typeArguments.exists || token == .openParenToken {
                expression = parseCall(pos, expression, questionDot, typeArguments)
                continue
            }
            if questionDot.exists {
                error(.identifier_expected)
                let name = makeMissingIdentifier()
                let node = factory.makePropertyAccessExpression(expression: expression, questionDotToken: questionDot, name: name)
                node.flags |= .optionalChain
                expression = finish(node, pos)
            }
            return expression
        }
    }

    @inline(__always)
    private mutating func parseCall(_ pos: Int, _ callee: Node, _ questionDot: Node, _ explicit: NodeList) -> Node {
        var (callee, typeArguments) = (callee, explicit)
        // `f<T>` was parsed as an expression of its own; its type arguments belong to the call.
        if questionDot.isNone, callee.kind == .expressionWithTypeArguments {
            typeArguments = callee.asExpressionWithTypeArguments.typeArguments
            callee = callee.asExpressionWithTypeArguments.expression
        }
        let arguments = parseArguments()
        let isChain = questionDot.exists || continuesOptionalChain(callee)
        let node = factory.makeCallExpression(expression: callee, questionDotToken: questionDot,
                                              typeArguments: typeArguments, arguments: arguments)
        if isChain { node.flags |= .optionalChain }
        let result = finish(node, pos)
        checkJSSyntax(result)
        noteCommonJS(result)
        noteDynamicImport(result)
        return result
    }

    @inline(__always)
    mutating func parseArguments() -> NodeList {
        parseExpected(.openParenToken)
        let saved = contextFlags
        let result = parseDelimitedList(.argumentExpressions) {
            $0.setContext(.disallowInContext | .decoratorContext, false)
            let argument = $0.parseArgumentOrArrayElement()
            $0.contextFlags = saved
            return argument
        }
        parseExpected(.closeParenToken)
        return result
    }

    @inline(__always)
    mutating func parseArgumentOrArrayElement() -> Node {
        if token == .dotDotDotToken {
            let pos = nodePos
            nextToken()
            return finish(factory.makeSpreadElement(expression: parseAssignmentExpression()), pos)
        }
        if token == .commaToken { return finish(factory.makeOmittedExpression(), nodePos) }
        return parseAssignmentExpression()
    }

    // MARK: Type arguments

    /// In JavaScript `<` is always the operator.
    @inline(__always)
    mutating func tryParseTypeArgumentsInExpression() -> NodeList {
        guard token == .lessThanToken || token == .lessThanLessThanToken, !contextFlags.has(.javaScriptFile) else { return .none }
        return tryParseTypeArguments()
    }

    private mutating func tryParseTypeArguments() -> NodeList {
        let start = mark()
        if scanner.rescanLessThan() == .lessThanToken {
            nextToken()
            let list = parseDelimitedList(.typeArguments) { $0.parseType() }
            if scanner.rescanGreaterThan() == .greaterThanToken {
                nextToken()
                if canFollowTypeArguments() { return list }
            }
        }
        rewind(start)
        return .none
    }

    private mutating func canFollowTypeArguments() -> Bool {
        switch token {
        case .openParenToken, .noSubstitutionTemplateLiteral, .templateHead: true
        case .lessThanToken, .greaterThanToken, .plusToken, .minusToken: false
        // Otherwise only if what follows could not be the right side of a comparison.
        default: hasPrecedingLineBreak || isBinaryOperator() || !isStartOfExpression()
        }
    }

    // MARK: Templates

    private mutating func parseTaggedTemplateRest(_ pos: Int, _ tag: Node, _ questionDot: Node,
                                                  _ typeArguments: NodeList) -> Node {
        let template: Node
        if token == .noSubstitutionTemplateLiteral {
            _ = scanner.rescanTemplate(isTagged: true)
            template = parseLiteralExpression()
        } else {
            template = parseTemplateExpression(isTagged: true)
        }
        let isChain = questionDot.exists || tag.flags.has(.optionalChain)
        let node = factory.makeTaggedTemplateExpression(tag: tag, questionDotToken: questionDot,
                                                        typeArguments: typeArguments, template: template)
        if isChain { node.flags |= .optionalChain }
        let result = finish(node, pos)
        checkJSSyntax(result)
        return result
    }

    mutating func parseTemplateExpression(isTagged: Bool) -> Node {
        let pos = nodePos
        let head = parseTemplateHead(isTagged: isTagged)
        let spans = parseTemplateSpans { parser in
            let start = parser.nodePos
            let expression = parser.parseExpressionAllowIn()
            let literal = parser.parseLiteralOfTemplateSpan(isTagged: isTagged)
            return (parser.finish(parser.factory.makeTemplateSpan(expression: expression, literal: literal), start), literal)
        }
        return finish(factory.makeTemplateExpression(head: head, templateSpans: spans), pos)
    }

    /// Spans go on as long as the text after them is not the end of the template.
    @inline(__always)
    mutating func parseTemplateSpans(_ parseSpan: (inout Parser) -> (span: Node, literal: Node)) -> NodeList {
        let pos = nodePos
        let start = scratch.count
        while true {
            let (span, literal) = parseSpan(&self)
            scratch.push(span)
            if literal.kind != .templateMiddle { break }
        }
        return popList(start, pos: pos, end: nodePos)
    }

    mutating func parseTemplateHead(isTagged: Bool) -> Node {
        if !isTagged, scanner.tokenFlags.has(.isInvalid) { _ = scanner.rescanTemplate(isTagged: false) }
        let pos = nodePos
        let head = factory.makeTemplateHead(text: scanner.tokenValue(), rawText: rawTemplateText(closing: 2),
                                            templateFlags: scanner.tokenFlags)
        nextToken()
        return finish(head, pos)
    }

    mutating func parseLiteralOfTemplateSpan(isTagged: Bool) -> Node {
        guard token == .closeBraceToken else {
            errorExpected(.closeBraceToken)
            return finish(factory.makeTemplateTail(text: .none, rawText: .none, templateFlags: .none), nodePos)
        }
        _ = scanner.rescanTemplate(isTagged: isTagged)
        let pos = nodePos
        let isMiddle = token == .templateMiddle
        let (text, raw, flags) = (scanner.tokenValue(), rawTemplateText(closing: isMiddle ? 2 : 1), scanner.tokenFlags)
        let literal = isMiddle ? factory.makeTemplateMiddle(text: text, rawText: raw, templateFlags: flags)
            : factory.makeTemplateTail(text: text, rawText: raw, templateFlags: flags)
        nextToken()
        return finish(literal, pos)
    }

    /// The text as written, without the opening character and the `closing` last ones.
    private mutating func rawTemplateText(closing: Int) -> Text {
        let closing = scanner.tokenFlags.has(.unterminated) ? 0 : closing
        return scanner.text(scanner.tokenStart + 1, scanner.tokenEnd - closing)
    }
}
