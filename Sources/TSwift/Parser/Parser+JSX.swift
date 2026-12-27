extension Parser {
    /// An element or a fragment. `openingTag` is the tag of the element around it.
    ///
    /// `inExpression` tells how to go on after it: with ordinary code, or with more JSX text.
    mutating func parseJSX(inExpression: Bool, topInvalidPosition: Int = -1, openingTag: Node = .none,
                           mustBeUnary: Bool = false) -> Node {
        containsJSX = true
        let pos = nodePos
        let opening = parseJSXOpening(inExpression: inExpression)
        var result = opening
        if opening.kind == .jsxOpeningElement {
            result = parseJSXElementRest(pos, opening, openingTag, inExpression: inExpression)
        } else if opening.kind == .jsxOpeningFragment {
            let children = parseJSXChildren(opening)
            let closing = parseJSXClosingFragment(inExpression: inExpression)
            result = finish(factory.makeJsxFragment(openingFragment: opening, children: children, closingFragment: closing), pos)
        }
        guard !mustBeUnary, inExpression, token == .lessThanToken else { return result }
        // `<a></a><b></b>` has no element around both. Join the two with an invented comma, which
        // gives a better message than taking `<` as an operator.
        let badPosition = topInvalidPosition < 0 ? result.pos : topInvalidPosition
        let invalid = parseJSX(inExpression: true, topInvalidPosition: badPosition)
        let comma = factory.makeToken(.commaToken)
        comma.range = TextRange(invalid.pos, invalid.pos)
        error(.jSX_expressions_must_have_one_parent_element, from: Trivia.skip(source, badPosition), to: invalid.end)
        return finish(factory.makeBinaryExpression(modifiers: .none, left: result, type: .none, operatorToken: comma,
                                                   right: invalid), pos)
    }

    private mutating func parseJSXElementRest(_ pos: Int, _ opening: Node, _ openingTag: Node, inExpression: Bool) -> Node {
        let tagName = opening.asJsxOpeningElement.tagName
        var children = parseJSXChildren(opening)
        let closing: Node
        if hasStolenClosingTag(children.last, tagName) {
            (children, closing) = returnClosingTag(of: children)
        } else {
            closing = parseJSXClosingElement(tagName, inExpression: inExpression)
            let closingName = closing.asJsxClosingElement.tagName
            if !sameTagName(tagName, closingName) {
                if openingTag.kind == .jsxOpeningElement, sameTagName(closingName, openingTag.asJsxOpeningElement.tagName) {
                    // The closing tag belongs to the element around this one.
                    error(.jSX_element_0_has_no_corresponding_closing_tag, at: tagName.range, textOf(tagName))
                } else {
                    error(.expected_corresponding_JSX_closing_tag_for_0, at: closingName.range, textOf(tagName))
                }
            }
        }
        return finish(factory.makeJsxElement(openingElement: opening, children: children, closingElement: closing), pos)
    }

    /// Whether `child` was left open and took the closing tag that belongs to `tagName`.
    private func hasStolenClosingTag(_ child: Node, _ tagName: Node) -> Bool {
        guard child.exists, child.kind == .jsxElement else { return false }
        let closingName = child.asJsxElement.closingElement.asJsxClosingElement.tagName
        return !sameTagName(child.asJsxElement.openingElement.asJsxOpeningElement.tagName, closingName)
            && sameTagName(tagName, closingName)
    }

    /// Turns `<div>(<span>...</div>)` into `<div>(<span>...)</div>`.
    private mutating func returnClosingTag(of children: NodeList) -> (NodeList, Node) {
        let last = children.last.asJsxElement
        let end = last.children.end
        let missingName = finish(makeIdentifier(.none), end, end)
        let missingClosing = finish(factory.makeJsxClosingElement(tagName: missingName), end, end)
        let opening = last.openingElement
        let newLast = finish(factory.makeJsxElement(openingElement: opening, children: last.children,
                                                    closingElement: missingClosing), opening.pos, end)
        let list = factory.makeList(children.dropLast() + [newLast], pos: children.pos, end: newLast.end)
        return (list, last.closingElement)
    }

    private func sameTagName(_ a: Node, _ b: Node) -> Bool {
        guard a.kind == b.kind else { return false }
        switch a.kind {
        case .identifier: return a.asIdentifier.text == b.asIdentifier.text
        case .thisKeyword: return true
        case .jsxNamespacedName:
            let (a, b) = (a.asJsxNamespacedName, b.asJsxNamespacedName)
            return a.namespace.asIdentifier.text == b.namespace.asIdentifier.text && a.name.asIdentifier.text == b.name.asIdentifier.text
        case .propertyAccessExpression:
            let (a, b) = (a.asPropertyAccessExpression, b.asPropertyAccessExpression)
            return a.name.asIdentifier.text == b.name.asIdentifier.text && sameTagName(a.expression, b.expression)
        default: preconditionFailure("Not the name of a JSX element")
        }
    }

    // MARK: Children

    private mutating func parseJSXChildren(_ opening: Node) -> NodeList {
        let pos = nodePos
        let savedContexts = parsingContexts
        parsingContexts |= ParsingContext.jsxChildren.bit
        let start = scratch.count
        while true {
            let child = parseJSXChild(opening, scanner.rescanJSXToken())
            if child.isNone { break }
            scratch.push(child)
            if opening.kind == .jsxOpeningElement, hasStolenClosingTag(child, opening.asJsxOpeningElement.tagName) { break }
        }
        parsingContexts = savedContexts
        return popList(start, pos: pos, end: nodePos)
    }

    private mutating func parseJSXChild(_ opening: Node, _ kind: Kind) -> Node {
        switch kind {
        case .endOfFile:
            // Point at the tag that was never closed, not at the end of the file.
            if opening.kind == .jsxOpeningFragment {
                error(.jSX_fragment_has_no_corresponding_closing_tag, at: opening.range)
            } else {
                let name = opening.asJsxOpeningElement.tagName
                error(.jSX_element_0_has_no_corresponding_closing_tag, from: min(Trivia.skip(source, name.pos), name.end),
                      to: name.end, textOf(name))
            }
            return .none
        case .jsxText, .jsxTextAllWhiteSpaces: return parseJSXText()
        case .openBraceToken: return parseJSXExpression(inExpression: false)
        case .lessThanToken: return parseJSX(inExpression: false, openingTag: opening)
        default: return .none
        }
    }

    private mutating func parseJSXText() -> Node {
        let pos = nodePos
        let node = factory.makeJsxText(text: scanner.tokenValue(), containsOnlyTriviaWhiteSpaces: token == .jsxTextAllWhiteSpaces)
        scanner.scanJSXToken()
        return finish(node, pos)
    }

    private mutating func parseJSXExpression(inExpression: Bool) -> Node {
        let pos = nodePos
        guard parseExpected(.openBraceToken) else { return .none }
        var (dots, expression) = (Node.none, Node.none)
        if token != .closeBraceToken {
            if !inExpression { dots = parseOptionalToken(.dotDotDotToken) }
            // Commas are not allowed here; the checker reports them.
            expression = parseExpression()
        }
        if inExpression { parseExpected(.closeBraceToken) }
        else if parseExpectedWithoutAdvancing(.closeBraceToken) { scanner.scanJSXToken() }
        return finish(factory.makeJsxExpression(dotDotDotToken: dots, expression: expression), pos)
    }

    // MARK: Tags

    /// Steps over the `>` that ends a tag. What follows is JSX text unless the element ends here.
    private mutating func advancePastTag(toCode: Bool) {
        if toCode { nextToken() } else { scanner.scanJSXToken() }
    }

    private mutating func parseJSXOpening(inExpression: Bool) -> Node {
        let pos = nodePos
        parseExpected(.lessThanToken)
        if token == .greaterThanToken {
            scanner.scanJSXToken()
            return finish(factory.makeJsxOpeningFragment(), pos)
        }
        let name = parseJSXElementName()
        let typeArguments = contextFlags.has(.javaScriptFile) ? .none : parseTypeArguments()
        let attributesPos = nodePos
        let properties = parseList(.jsxAttributes) { $0.parseJSXAttribute() }
        let attributes = finish(factory.makeJsxAttributes(properties: properties), attributesPos)
        if token == .greaterThanToken {
            scanner.scanJSXToken()
            return finish(factory.makeJsxOpeningElement(tagName: name, typeArguments: typeArguments, attributes: attributes), pos)
        }
        parseExpected(.slashToken)
        if parseExpectedWithoutAdvancing(.greaterThanToken) { advancePastTag(toCode: inExpression) }
        return finish(factory.makeJsxSelfClosingElement(tagName: name, typeArguments: typeArguments, attributes: attributes), pos)
    }

    private mutating func parseJSXClosingElement(_ openName: Node, inExpression: Bool) -> Node {
        let pos = nodePos
        parseExpected(.lessThanSlashToken)
        let name = parseJSXElementName()
        if parseExpectedWithoutAdvancing(.greaterThanToken) {
            advancePastTag(toCode: inExpression || !sameTagName(openName, name))
        }
        return finish(factory.makeJsxClosingElement(tagName: name), pos)
    }

    private mutating func parseJSXClosingFragment(inExpression: Bool) -> Node {
        let pos = nodePos
        parseExpected(.lessThanSlashToken)
        if parseExpected(.greaterThanToken, or: .expected_corresponding_closing_tag_for_JSX_fragment, advancing: false) {
            advancePastTag(toCode: inExpression)
        }
        return finish(factory.makeJsxClosingFragment(), pos)
    }

    // MARK: Names

    private mutating func parseJSXElementName() -> Node {
        let pos = nodePos
        var name = parseJSXName(allowsThis: true)
        // `a:b.c` is not allowed. Leave the dot for the attributes to complain about.
        if name.kind == .jsxNamespacedName { return name }
        while parseOptional(.dotToken) {
            let right = parseRightSideOfDot(allowIdentifierNames: true, allowPrivateIdentifiers: false, allowEscapes: false)
            name = finish(factory.makePropertyAccessExpression(expression: name, questionDotToken: .none, name: right), pos)
        }
        return name
    }

    /// A name with dashes, perhaps with a namespace: `data-id` or `xlink:href`.
    private mutating func parseJSXName(allowsThis: Bool) -> Node {
        let pos = nodePos
        scanner.scanJSXIdentifier()
        let isThis = allowsThis && token == .thisKeyword
        let name = parseJSXIdentifier()
        if parseOptional(.colonToken) {
            scanner.scanJSXIdentifier()
            let local = parseJSXIdentifier()
            return finish(factory.makeJsxNamespacedName(namespace: name, name: local), pos)
        }
        return isThis ? finish(factory.makeKeywordExpression(.thisKeyword), pos) : name
    }

    private mutating func parseJSXIdentifier() -> Node {
        if token == .privateIdentifier {
            error(.identifier_expected)
            nextToken()
            return makeMissingIdentifier()
        }
        if scanner.tokenFlags.has(.unicodeEscape | .extendedUnicodeEscape) {
            error(.unicode_escape_sequence_cannot_appear_here)
        }
        return parseIdentifierName()
    }

    // MARK: Attributes

    private mutating func parseJSXAttribute() -> Node {
        let pos = nodePos
        if parseOptional(.openBraceToken) {
            parseExpected(.dotDotDotToken)
            let expression = parseExpression()
            parseExpected(.closeBraceToken)
            return finish(factory.makeJsxSpreadAttribute(expression: expression), pos)
        }
        let name = parseJSXName(allowsThis: false)
        let value = token == .equalsToken ? parseJSXAttributeValue() : .none
        return finish(factory.makeJsxAttribute(name: name, initializer: value), pos)
    }

    private mutating func parseJSXAttributeValue() -> Node {
        switch scanner.scanJSXAttributeValue() {
        case .stringLiteral: return parseLiteralExpression()
        case .openBraceToken: return parseJSXExpression(inExpression: true)
        case .lessThanToken: return parseJSX(inExpression: true, mustBeUnary: true)
        default:
            error(.x_or_JSX_element_expected)
            return .none
        }
    }
}
