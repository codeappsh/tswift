extension Scanner {
    @inline(__always)
    private mutating func take(_ count: Int, _ kind: Kind) {
        state.pos &+= count
        state.token = kind
    }

    /// Moves to the next token.
    @discardableResult
    mutating func scan() -> Kind {
        state.fullStart = state.pos
        state.flags = .none
        while true {
            state.tokenStart = state.pos
            let first = byte(state.pos)
            switch Char(first) {
            case " ", "\t", "\u{0B}", "\u{0C}":
                if _slowPath(!skipsTrivia) { return scanWhiteSpaceTrivia() }
                state.pos &+= 1
                // Most often a single space; long runs are indentation, handled after the line break.
                continue
            case "\n", "\r":
                state.flags |= .precedingLineBreak
                if _slowPath(!skipsTrivia) { return scanNewLineTrivia() }
                state.pos &+= 1
                skipBlankASCII()
                continue
            case "a"..."z", "A"..."Z", "_", "$":
                scanASCIIIdentifier()
                state.token = WellKnown.kind(of: state.valueText)
            case "(": take(1, .openParenToken)
            case ")": take(1, .closeParenToken)
            case ",": take(1, .commaToken)
            case ";": take(1, .semicolonToken)
            case ":": take(1, .colonToken)
            case "[": take(1, .openBracketToken)
            case "]": take(1, .closeBracketToken)
            case "{": take(1, .openBraceToken)
            case "}": take(1, .closeBraceToken)
            case "~": take(1, .tildeToken)
            case "@": take(1, .atToken)
            case ".": scanDot()
            case "\"", "'":
                scanString(jsxAttribute: false)
                state.token = .stringLiteral
            case "`": state.token = scanTemplate(reportsInvalidEscapes: false)
            case "=":
                if char(1) == "=", skipConflictMarker() { if skipsTrivia { continue } else { break } }
                if char(1) == "=" {
                    if char(2) == "=" { take(3, .equalsEqualsEqualsToken) } else { take(2, .equalsEqualsToken) }
                } else if char(1) == ">" {
                    take(2, .equalsGreaterThanToken)
                } else {
                    take(1, .equalsToken)
                }
            case "/":
                if char(1) == "/" {
                    scanLineComment()
                    if skipsTrivia { continue }
                } else if char(1) == "*" {
                    scanBlockComment()
                    if skipsTrivia { continue }
                } else if char(1) == "=" {
                    take(2, .slashEqualsToken)
                } else {
                    take(1, .slashToken)
                }
            case "0"..."9": state.token = scanNumericLiteral()
            case "<":
                if char(1) == "<", skipConflictMarker() { if skipsTrivia { continue } else { break } }
                scanLessThan()
            case ">":
                if char(1) == ">", skipConflictMarker() { if skipsTrivia { continue } else { break } }
                take(1, .greaterThanToken)
            case "|":
                if char(1) == "|", skipConflictMarker() { if skipsTrivia { continue } else { break } }
                if char(1) == "|" {
                    if char(2) == "=" { take(3, .barBarEqualsToken) } else { take(2, .barBarToken) }
                } else if char(1) == "=" {
                    take(2, .barEqualsToken)
                } else {
                    take(1, .barToken)
                }
            case "&":
                if char(1) == "&" {
                    if char(2) == "=" { take(3, .ampersandAmpersandEqualsToken) } else { take(2, .ampersandAmpersandToken) }
                } else if char(1) == "=" {
                    take(2, .ampersandEqualsToken)
                } else {
                    take(1, .ampersandToken)
                }
            case "!":
                if char(1) == "=" {
                    if char(2) == "=" { take(3, .exclamationEqualsEqualsToken) } else { take(2, .exclamationEqualsToken) }
                } else {
                    take(1, .exclamationToken)
                }
            case "?": scanQuestion()
            case "*":
                if char(1) == "=" {
                    take(2, .asteriskEqualsToken)
                } else if char(1) == "*" {
                    if char(2) == "=" { take(3, .asteriskAsteriskEqualsToken) } else { take(2, .asteriskAsteriskToken) }
                } else {
                    take(1, .asteriskToken)
                    if state.jsDocAsteriskDepth != 0, !state.flags.has(.precedingJSDocLeadingAsterisks),
                       state.flags.has(.precedingLineBreak) {
                        state.flags |= .precedingJSDocLeadingAsterisks
                        continue
                    }
                }
            case "+":
                if char(1) == "=" { take(2, .plusEqualsToken) }
                else if char(1) == "+" { take(2, .plusPlusToken) }
                else { take(1, .plusToken) }
            case "-":
                if char(1) == "=" { take(2, .minusEqualsToken) }
                else if char(1) == "-" { take(2, .minusMinusToken) }
                else { take(1, .minusToken) }
            case "%":
                if char(1) == "=" { take(2, .percentEqualsToken) } else { take(1, .percentToken) }
            case "^":
                if char(1) == "=" { take(2, .caretEqualsToken) } else { take(1, .caretToken) }
            case "\\":
                if scanIdentifier() { state.token = WellKnown.kind(of: state.valueText) } else { scanInvalidCharacter() }
            case "#":
                if scanHash() { continue }
            default:
                if scanOther() { continue }
            }
            return state.token
        }
    }

    /// Skips spaces and line breaks, 16 at a time.
    @inline(__always)
    private mutating func skipBlankASCII() {
        while true {
            let block = loadBlock(address(state.pos))
            // Space, or tab through carriage return.
            let blank = equal(block, 0x20) | lessThan(block &- ByteBlock(repeating: 9), 5)
            let count = firstSet(~blank)
            state.pos &+= count
            if count < 16 { return }
        }
    }

    private mutating func scanWhiteSpaceTrivia() -> Kind {
        state.pos += 1
        while decoded().char.isWhiteSpaceSingleLine { state.pos += decoded().size }
        state.token = .whitespaceTrivia
        return .whitespaceTrivia
    }

    private mutating func scanNewLineTrivia() -> Kind {
        state.pos += char() == "\r" && char(1) == "\n" ? 2 : 1
        state.token = .newLineTrivia
        return .newLineTrivia
    }

    @inline(__always)
    private mutating func scanDot() {
        if char(1).isDigit {
            state.token = scanNumber()
        } else if char(1) == ".", char(2) == "." {
            take(3, .dotDotDotToken)
        } else {
            take(1, .dotToken)
        }
    }

    @inline(__always)
    private mutating func scanLessThan() {
        if char(1) == "<" {
            if char(2) == "=" { take(3, .lessThanLessThanEqualsToken) } else { take(2, .lessThanLessThanToken) }
        } else if char(1) == "=" {
            take(2, .lessThanEqualsToken)
        } else if languageVariant == .jsx, char(1) == "/", char(2) != "*" {
            take(2, .lessThanSlashToken)
        } else {
            take(1, .lessThanToken)
        }
    }

    @inline(__always)
    private mutating func scanQuestion() {
        if char(1) == ".", !char(2).isDigit {
            take(2, .questionDotToken)
        } else if char(1) == "?" {
            if char(2) == "=" { take(3, .questionQuestionEqualsToken) } else { take(2, .questionQuestionToken) }
        } else {
            take(1, .questionToken)
        }
    }

    /// `#name`, or a `#!` line. Returns true if what it found was trivia.
    private mutating func scanHash() -> Bool {
        if char(1) == "!" {
            if state.pos == 0 {
                state.pos = Trivia.skipShebang(address(0), length)
                return true
            }
            error(.x_can_only_be_used_at_the_start_of_a_file, at: state.pos, 2)
            take(2, .unknown)
            return false
        }
        if !scanIdentifier(prefix: 1) {
            error(.invalid_character, at: state.pos - 1, 1)
            setValue([UInt8(ascii: "#")])
        }
        state.token = .privateIdentifier
        return false
    }

    /// The end of the text, non-ASCII characters and stray control characters.
    /// Returns true if what it found was trivia.
    @inline(never)
    private mutating func scanOther() -> Bool {
        if state.pos >= end {
            state.token = .endOfFile
            return false
        }
        if scanIdentifier() {
            state.token = WellKnown.kind(of: state.valueText)
            return false
        }
        let current = decoded()
        if current.char == .invalid {
            error(.file_appears_to_be_binary, at: 0, 0)
            state.pos = length
            state.token = .nonTextFileMarkerTrivia
            return false
        }
        if current.char.isWhiteSpaceSingleLine {
            state.pos += current.size
            if current.char.value == 0x85 || skipsTrivia { return true }
            while decoded().char.isWhiteSpaceSingleLine { state.pos += decoded().size }
            state.token = .whitespaceTrivia
            return false
        }
        if current.char.isLineBreak {
            state.flags |= .precedingLineBreak
            state.pos += current.size
            return true
        }
        scanInvalidCharacter()
        return false
    }

    private mutating func scanInvalidCharacter() {
        let size = decoded().size
        error(.invalid_character, at: state.pos, size)
        take(size, .unknown)
    }

    // MARK: Comments

    private mutating func scanLineComment() {
        var pos = state.pos &+ 2
        while true {
            let block = loadBlock(address(pos))
            let stop = equal(block, 0x0A) | equal(block, 0x0D) | equal(block, 0) | ~lessThan(block, 0x80)
            let count = firstSet(stop)
            pos &+= count
            if count == 16 { continue }
            if pos >= length { break }
            let current = decoded(at: pos)
            if current.char.isLineBreak { break }
            pos &+= current.size
        }
        state.pos = min(pos, length)
        readDirective(state.tokenStart, state.pos, multiline: false)
        state.token = .singleLineCommentTrivia
    }

    private mutating func scanBlockComment() {
        var pos = state.pos &+ 2
        let isJSDoc = byte(pos) == 0x2A && byte(pos &+ 1) != 0x2F
        var isClosed = false
        var lastLineStart = state.tokenStart
        while true {
            let block = loadBlock(address(pos))
            let stop = equal(block, 0x2A) | equal(block, 0x0A) | equal(block, 0x0D) | equal(block, 0) | ~lessThan(block, 0x80)
            let count = firstSet(stop)
            pos &+= count
            if count == 16 { continue }
            if pos >= length { pos = length; break }
            let found = byte(pos)
            if found == 0x2A {
                pos &+= 1
                if byte(pos) == 0x2F { pos &+= 1; isClosed = true; break }
            } else if found < 0x80 {
                pos &+= 1
                if found != 0 { lastLineStart = pos; state.flags |= .precedingLineBreak }
            } else {
                let current = decoded(at: pos)
                pos &+= current.size
                if current.char.isLineBreak { lastLineStart = pos; state.flags |= .precedingLineBreak }
            }
        }
        state.pos = pos
        if isJSDoc { noteJSDoc(state.tokenStart, pos) }
        readDirective(lastLineStart, pos, multiline: true)
        if !isClosed {
            error(.asterisk_Slash_expected)
            if !skipsTrivia { state.flags |= .unterminated }
        }
        state.token = .multiLineCommentTrivia
    }

    /// Records that a JSDoc comment came before the token, and whether it has tags the checker wants.
    private mutating func noteJSDoc(_ start: Int, _ end: Int) {
        state.flags |= .precedingJSDocComment
        let wanted: TokenFlags = .precedingJSDocWithDeprecated | .precedingJSDocWithSeeOrLink
        var pos = start
        while pos < end, state.flags & wanted != wanted {
            let count = firstSet(equal(loadBlock(address(pos)), UInt8(ascii: "@")))
            pos &+= count
            if count == 16 { continue }
            pos &+= 1
            if pos >= end { return }
            if hasTag("deprecated", at: pos, end) { state.flags |= .precedingJSDocWithDeprecated }
            if hasTag("see", at: pos, end) || hasTag("link", at: pos, end)
                || hasTag("linkcode", at: pos, end) || hasTag("linkplain", at: pos, end) {
                state.flags |= .precedingJSDocWithSeeOrLink
            }
        }
    }

    private func hasTag(_ name: StaticString, at pos: Int, _ end: Int) -> Bool {
        let after = pos + name.utf8CodeUnitCount
        guard after <= end, starts(at: pos, with: name) else { return false }
        if after == end { return true }
        switch Char(byte(after)) {
        case " ", "\t", "\n", "\r", "}", "*": return true
        default: return false
        }
    }

    /// Skips a merge conflict marker if there is one here, and reports it.
    private mutating func skipConflictMarker() -> Bool {
        guard Trivia.isConflictMarker(address(0), length, state.pos) else { return false }
        error(.merge_conflict_marker_encountered, at: state.pos, Trivia.conflictMarkerLength)
        state.pos = Trivia.skipConflictMarker(address(0), length, state.pos)
        state.token = .conflictMarkerTrivia
        return true
    }
}
