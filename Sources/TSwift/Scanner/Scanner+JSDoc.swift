extension Scanner {
    /// Besides the usual JSDoc tokens, returns runs of comment text as one token.
    @discardableResult
    mutating func scanJSDocCommentText(inBackticks: Bool) -> Kind {
        state.fullStart = state.pos
        state.flags = .none
        if state.pos >= length {
            state.token = .endOfFile
            return state.token
        }
        state.tokenStart = state.pos
        while state.pos < length {
            let current = decoded()
            if current.char.isLineBreak || current.char == "`" { break }
            if !inBackticks {
                if current.char == "{" { break }
                // Elsewhere, @ starts a tag only after a space and before a name.
                if current.char == "@",
                   decodeLast(before: address(state.pos), start: address(0)).char.isWhiteSpaceSingleLine,
                   decoded(at: state.pos + current.size).char.isIdentifierStart { break }
            }
            state.pos += current.size
        }
        if state.pos == state.tokenStart { return scanJSDocToken() }
        setValue(from: state.tokenStart, to: state.pos)
        state.token = .jsDocCommentTextToken
        return state.token
    }

    /// Whether a tag can follow the `@` just scanned. Space counts, so unfinished tags get completions.
    func canFollowJSDocAt() -> Bool {
        if state.pos >= length { return true }
        let next = decoded().char
        return next.isIdentifierStart || next.isWhiteSpaceSingleLine || next.isLineBreak
    }

    @discardableResult
    mutating func scanJSDocToken() -> Kind {
        state.fullStart = state.pos
        state.flags = .none
        if state.pos >= length {
            state.token = .endOfFile
            return state.token
        }
        state.tokenStart = state.pos
        let current = decoded()
        state.pos += current.size
        state.token = switch current.char {
        case "\t", "\u{0B}", "\u{0C}", " ": .whitespaceTrivia
        case "\r", "\n": .newLineTrivia
        case "@": .atToken
        case "*": .asteriskToken
        case "{": .openBraceToken
        case "}": .closeBraceToken
        case "[": .openBracketToken
        case "]": .closeBracketToken
        case "(": .openParenToken
        case ")": .closeParenToken
        case "<": .lessThanToken
        case ">": .greaterThanToken
        case "=": .equalsToken
        case ",": .commaToken
        case ".": .dotToken
        case "`": .backtickToken
        case "#": .hashToken
        default: .unknown
        }
        switch state.token {
        case .whitespaceTrivia:
            while decoded().size > 0, decoded().char.isWhiteSpaceSingleLine { state.pos += decoded().size }
        case .newLineTrivia:
            if current.char == "\r", char() == "\n" { state.pos += 1 }
            state.flags |= .precedingLineBreak
        case .unknown:
            state.pos = state.tokenStart
            if scanIdentifier(style: .jsx) {
                state.token = WellKnown.kind(of: state.valueText)
            } else {
                state.pos = state.tokenStart + current.size
            }
        default: break
        }
        return state.token
    }
}
