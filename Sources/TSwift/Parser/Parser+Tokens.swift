extension Parser {
    @inline(__always) var token: Kind { scanner.state.token }
    /// Where the current token starts, including the space before it.
    @inline(__always) var nodePos: Int { scanner.state.fullStart }
    @inline(__always) var hasPrecedingLineBreak: Bool { scanner.hasPrecedingLineBreak }
    @inline(__always) var jsDocMark: JSDocMark { JSDocMark(flags: scanner.tokenFlags) }

    @inline(__always) @discardableResult
    mutating func nextToken() -> Kind {
        if scanner.tokenFlags.has(.unicodeEscape | .extendedUnicodeEscape) { checkKeywordEscape() }
        return scanner.scan()
    }

    @inline(never)
    private mutating func checkKeywordEscape() {
        if token.isKeyword { error(.keywords_cannot_contain_escape_characters) }
    }

    @inline(__always) @discardableResult
    mutating func nextTokenWithoutCheck() -> Kind { scanner.scan() }

    // MARK: Errors

    @discardableResult
    mutating func error(_ message: Message, _ arguments: String...) -> Diagnostic? {
        scanner.diagnostics.add(message, scanner.tokenStart, scanner.tokenEnd, arguments)
    }

    @discardableResult
    mutating func error(_ message: Message, at range: TextRange, _ arguments: String...) -> Diagnostic? {
        scanner.diagnostics.add(message, range.pos, range.end, arguments)
    }

    @discardableResult
    mutating func error(_ message: Message, from pos: Int, to end: Int, _ arguments: String...) -> Diagnostic? {
        scanner.diagnostics.add(message, pos, end, arguments)
    }

    @inline(never)
    mutating func errorExpected(_ kind: Kind) {
        error(.x_0_expected, kind.text)
    }

    // MARK: Expecting tokens

    @inline(__always)
    mutating func parseOptional(_ kind: Kind) -> Bool {
        guard token == kind else { return false }
        nextToken()
        return true
    }

    @inline(__always) @discardableResult
    mutating func parseExpected(_ kind: Kind) -> Bool {
        if _fastPath(token == kind) {
            nextToken()
            return true
        }
        errorExpected(kind)
        return false
    }

    mutating func parseExpectedWithoutAdvancing(_ kind: Kind) -> Bool {
        if token == kind { return true }
        errorExpected(kind)
        return false
    }

    @discardableResult
    mutating func parseExpected(_ kind: Kind, or message: Message, advancing: Bool = true) -> Bool {
        if token == kind {
            if advancing { nextToken() }
            return true
        }
        error(message)
        return false
    }

    mutating func parseExpectedMatchingBrackets(_ open: Kind, _ close: Kind, openParsed: Bool, openPosition: Int) {
        if token == close {
            nextToken()
            return
        }
        guard let last = error(.x_0_expected, close.text), openParsed else { return }
        last.related.append(Diagnostic(.the_parser_expected_to_find_a_1_to_match_the_0_token_here,
                                       TextRange(openPosition, openPosition), [open.text, close.text]))
    }

    mutating func parseTokenNode() -> Node {
        let pos = nodePos
        let kind = token
        nextToken()
        return finish(factory.makeToken(kind), pos)
    }

    @inline(__always)
    mutating func parseOptionalToken(_ kind: Kind) -> Node {
        token == kind ? parseTokenNode() : .none
    }

    mutating func parseExpectedToken(_ kind: Kind) -> Node {
        if token == kind { return parseTokenNode() }
        errorExpected(kind)
        return finish(factory.makeToken(kind), nodePos)
    }
}
