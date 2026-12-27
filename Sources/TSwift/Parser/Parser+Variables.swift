extension Parser {
    mutating func parseVariableStatement(_ pos: Int, _ jsDoc: JSDocMark, _ modifiers: NodeList) -> Node {
        let list = parseVariableDeclarationList(inForInitializer: false)
        parseSemicolon()
        let result = finish(factory.makeVariableStatement(modifiers: modifiers, declarationList: list), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    mutating func parseVariableDeclarationList(inForInitializer: Bool) -> Node {
        let pos = nodePos
        var flags = NodeFlags.none
        switch token {
        case .letKeyword: flags = .let
        case .constKeyword: flags = .const
        case .usingKeyword: flags = .using
        case .awaitKeyword where isAwaitUsingDeclaration():
            flags = .awaitUsing
            nextToken()
        default: break
        }
        nextToken()
        let declarations: NodeList
        // `for (let of X)` has no name; the checker reports the empty list.
        if token == .ofKeyword, lookAhead({
            $0.nextToken()
            return $0.isIdentifier() && $0.nextToken() == .closeParenToken
        }) {
            declarations = makeMissingList()
        } else {
            declarations = withContext(.disallowInContext, inForInitializer) {
                $0.parseDelimitedList(.variableDeclarations) { $0.parseVariableDeclaration(allowExclamation: !inForInitializer) }
            }
        }
        let list = factory.makeVariableDeclarationList(declarations: declarations)
        list.flags |= flags
        return finish(list, pos)
    }

    mutating func parseVariableDeclaration(allowExclamation: Bool) -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let name = parseIdentifierOrPattern(privateMessage: .private_identifiers_are_not_allowed_in_variable_declarations)
        var exclamation = Node.none
        if allowExclamation, token == .exclamationToken, name.kind == .identifier, !hasPrecedingLineBreak {
            exclamation = parseTokenNode()
        }
        let type = parseTypeAnnotation()
        let initializer = token != .inKeyword && token != .ofKeyword ? parseInitializer() : .none
        let result = finish(factory.makeVariableDeclaration(name: name, exclamationToken: exclamation, type: type,
                                                            initializer: initializer), pos, jsDoc)
        checkJSSyntax(result)
        return result
    }

    @inline(__always)
    mutating func parseInitializer() -> Node {
        parseOptional(.equalsToken) ? parseAssignmentExpression() : .none
    }

    @inline(__always)
    mutating func parseTypeAnnotation() -> Node {
        parseOptional(.colonToken) ? parseType() : .none
    }

    // MARK: Destructuring

    @inline(__always)
    mutating func parseIdentifierOrPattern(privateMessage: Message? = nil) -> Node {
        if token == .openBracketToken { return parseArrayBindingPattern() }
        if token == .openBraceToken { return parseObjectBindingPattern() }
        return parseBindingIdentifier(privateMessage: privateMessage)
    }

    private mutating func parseArrayBindingPattern() -> Node {
        let pos = nodePos
        parseExpected(.openBracketToken)
        let elements = withContext(.disallowInContext, false) {
            $0.parseDelimitedList(.arrayBindingElements) { $0.parseArrayBindingElement() }
        }
        parseExpected(.closeBracketToken)
        return finish(factory.makeBindingPattern(.arrayBindingPattern, elements: elements), pos)
    }

    private mutating func parseArrayBindingElement() -> Node {
        let pos = nodePos
        var (dots, name, initializer) = (Node.none, Node.none, Node.none)
        // A comma here means the element was left out, as in `[, x]`.
        if token != .commaToken {
            dots = parseOptionalToken(.dotDotDotToken)
            name = parseIdentifierOrPattern()
            initializer = parseInitializer()
        }
        return finish(factory.makeBindingElement(dotDotDotToken: dots, propertyName: .none, name: name,
                                                 initializer: initializer), pos)
    }

    private mutating func parseObjectBindingPattern() -> Node {
        let pos = nodePos
        parseExpected(.openBraceToken)
        let elements = withContext(.disallowInContext, false) {
            $0.parseDelimitedList(.objectBindingElements) { $0.parseObjectBindingElement() }
        }
        parseExpected(.closeBraceToken)
        return finish(factory.makeBindingPattern(.objectBindingPattern, elements: elements), pos)
    }

    private mutating func parseObjectBindingElement() -> Node {
        let pos = nodePos
        let dots = parseOptionalToken(.dotDotDotToken)
        let isShort = isBindingIdentifier()
        var propertyName = parsePropertyName()
        let name: Node
        if isShort, token != .colonToken {
            name = propertyName
            propertyName = .none
        } else {
            parseExpected(.colonToken)
            name = parseIdentifierOrPattern()
        }
        let initializer = parseInitializer()
        return finish(factory.makeBindingElement(dotDotDotToken: dots, propertyName: propertyName, name: name,
                                                 initializer: initializer), pos)
    }
}
