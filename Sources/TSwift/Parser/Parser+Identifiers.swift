extension Parser {
    @inline(__always)
    mutating func makeIdentifier(_ text: Text) -> Node {
        identifierCount &+= 1
        if _slowPath(text == WellKnown.await) { statementHasAwaitIdentifier = true }
        return factory.makeIdentifier(text: text)
    }

    mutating func makeMissingIdentifier() -> Node {
        finish(makeIdentifier(.none), nodePos, nodePos)
    }

    @inline(__always)
    mutating func parseIdentifier(orReport message: Message? = nil, privateMessage: Message? = nil) -> Node {
        parseIdentifier(if: isIdentifier(), orReport: message, privateMessage: privateMessage)
    }

    /// Any word, including the reserved ones.
    @inline(__always)
    mutating func parseIdentifierName(orReport message: Message? = nil) -> Node {
        parseIdentifier(if: token.isIdentifierOrKeyword, orReport: message)
    }

    @inline(__always)
    mutating func parseBindingIdentifier(privateMessage: Message? = nil) -> Node {
        let saved = statementHasAwaitIdentifier
        defer { statementHasAwaitIdentifier = saved }
        return parseIdentifier(if: isBindingIdentifier(), privateMessage: privateMessage)
    }

    @inline(__always)
    mutating func parseIdentifier(if isIdentifier: Bool, orReport message: Message? = nil,
                                  privateMessage: Message? = nil) -> Node {
        guard _fastPath(isIdentifier) else { return parseMissingIdentifier(message, privateMessage) }
        return parseCurrentIdentifier()
    }

    private mutating func parseCurrentIdentifier() -> Node {
        let pos = scanner.tokenFlags.has(.precedingJSDocLeadingAsterisks) ? scanner.tokenStart : nodePos
        let text = scanner.tokenValue()
        nextTokenWithoutCheck()
        return finish(makeIdentifier(text), pos)
    }

    @inline(never)
    private mutating func parseMissingIdentifier(_ message: Message?, _ privateMessage: Message?) -> Node {
        if token == .privateIdentifier {
            error(privateMessage ?? .private_identifiers_are_not_allowed_outside_class_bodies)
            return parseCurrentIdentifier()
        }
        // At the end of the file, report before the trailing space, not after it.
        let range = token == .endOfFile ? TextRange(nodePos, nodePos) : scanner.tokenRange
        if let message {
            error(message, at: range)
        } else if token.isReservedWord {
            error(.identifier_expected_0_is_a_reserved_word_that_cannot_be_used_here, at: range, scanner.tokenText().string)
        } else {
            error(.identifier_expected, at: range)
        }
        return makeMissingIdentifier()
    }

    mutating func parsePrivateIdentifier() -> Node {
        let pos = nodePos
        let text = scanner.tokenValue()
        nextToken()
        return finish(factory.makePrivateIdentifier(text: text), pos)
    }

    // MARK: Dotted names

    mutating func parseEntityName(allowReservedWords: Bool, allowPrivateName: Bool = false,
                                  orReport message: Message? = nil) -> Node {
        let pos = nodePos
        var entity = allowReservedWords ? parseIdentifierName(orReport: message) : parseIdentifier(orReport: message)
        while parseOptional(.dotToken) {
            // JSDoc's `Array.<T>`. The checker reports the gap this leaves before the type arguments.
            if token == .lessThanToken { break }
            let right = parseRightSideOfDot(allowIdentifierNames: allowReservedWords, allowPrivateIdentifiers: allowPrivateName)
            entity = finish(factory.makeQualifiedName(left: entity, right: right), pos)
        }
        return entity
    }

    mutating func parseRightSideOfDot(allowIdentifierNames: Bool, allowPrivateIdentifiers: Bool,
                                      allowEscapes: Bool = true) -> Node {
        // In `name.` followed by a new line with two words, such as `var x`, the first word starts
        // something else. Report the missing name right after the dot.
        if hasPrecedingLineBreak, token.isIdentifierOrKeyword, isNextIdentifierOrKeywordOnSameLine() {
            error(.identifier_expected, from: nodePos, to: nodePos)
            return makeMissingIdentifier()
        }
        if token == .privateIdentifier {
            let node = parsePrivateIdentifier()
            if allowPrivateIdentifiers { return node }
            error(.identifier_expected, from: nodePos, to: nodePos)
            return makeMissingIdentifier()
        }
        if allowIdentifierNames {
            if !allowEscapes, scanner.tokenFlags.has(.unicodeEscape | .extendedUnicodeEscape) {
                error(.unicode_escape_sequence_cannot_appear_here)
            }
            return parseIdentifierName()
        }
        let saved = statementHasAwaitIdentifier
        defer { statementHasAwaitIdentifier = saved }
        return parseIdentifier()
    }

    // MARK: Property names

    mutating func parsePropertyName() -> Node {
        if token == .stringLiteral || token == .numericLiteral || token == .bigIntLiteral { return parseLiteralExpression() }
        if token == .privateIdentifier { return parsePrivateIdentifier() }
        let saved = statementHasAwaitIdentifier
        defer { statementHasAwaitIdentifier = saved }
        return token == .openBracketToken ? parseComputedPropertyName() : parseIdentifierName()
    }

    private mutating func parseComputedPropertyName() -> Node {
        let pos = nodePos
        parseExpected(.openBracketToken)
        // The checker reports a comma expression, which the grammar does not allow here.
        let expression = parseExpressionAllowIn()
        parseExpected(.closeBracketToken)
        return finish(factory.makeComputedPropertyName(expression: expression), pos)
    }
}
