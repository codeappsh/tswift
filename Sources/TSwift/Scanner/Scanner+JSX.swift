extension Scanner {
    mutating func rescanJSXToken(allowsMultilineText: Bool = true) -> Kind {
        state.pos = state.fullStart
        return scanJSXToken(allowsMultilineText: allowsMultilineText)
    }

    @discardableResult
    mutating func scanJSXToken(allowsMultilineText: Bool = true) -> Kind {
        state.fullStart = state.pos
        state.tokenStart = state.pos
        switch char() {
        case .end: state.token = .endOfFile
        case "<":
            let isClosing = char(1) == "/"
            state.pos += isClosing ? 2 : 1
            state.token = isClosing ? .lessThanSlashToken : .lessThanToken
        case "{":
            state.pos += 1
            state.token = .openBraceToken
        default: scanJSXText(allowsMultilineText)
        }
        return state.token
    }

    private mutating func scanJSXText(_ allowsMultilineText: Bool) {
        // Zero until something other than space is seen; -1 once a line break came first.
        var firstNonBlank = 0
        while true {
            let current = decoded()
            if current.size == 0 || current.char == "{" { break }
            if current.char == "<" {
                if Trivia.isConflictMarker(address(0), length, state.pos) {
                    error(.merge_conflict_marker_encountered, at: state.pos, Trivia.conflictMarkerLength)
                    state.pos = Trivia.skipConflictMarker(address(0), length, state.pos)
                    state.token = .conflictMarkerTrivia
                    return
                }
                break
            }
            if current.char == ">" {
                error(.unexpected_token_Did_you_mean_or_gt, at: state.pos, 1)
            } else if current.char == "}" {
                error(.unexpected_token_Did_you_mean_or_rbrace, at: state.pos, 1)
            }
            if current.char.isLineBreak, firstNonBlank == 0 {
                firstNonBlank = -1
            } else if !allowsMultilineText, current.char.isLineBreak, firstNonBlank > 0 {
                break
            } else if !current.char.isWhiteSpaceLike {
                firstNonBlank = state.pos
            }
            state.pos += current.size
        }
        setValue(from: state.fullStart, to: state.pos)
        state.token = firstNonBlank == -1 ? .jsxTextAllWhiteSpaces : .jsxText
    }

    /// Extends the current identifier or keyword with the dashes JSX names may have.
    @discardableResult
    mutating func scanJSXIdentifier() -> Kind {
        guard state.token != .privateIdentifier, state.token >= .identifier else { return state.token }
        let next = decoded().char
        if next == "-" || next == "\\" || next.isIdentifierPart {
            var name = Array(tokenValue().bytes)
            scanIdentifierParts(.jsx, into: &name)
            setValue(name)
            state.token = WellKnown.kind(of: state.valueText)
        }
        return state.token
    }

    @discardableResult
    mutating func scanJSXAttributeValue() -> Kind {
        state.fullStart = state.pos
        while decoded().size > 0, decoded().char.isWhiteSpaceLike { state.pos += decoded().size }
        state.tokenStart = state.pos
        guard char() == "\"" || char() == "'" else { return scan() }
        scanString(jsxAttribute: true)
        state.token = .stringLiteral
        return state.token
    }

    mutating func rescanJSXAttributeValue() -> Kind {
        state.pos = state.fullStart
        return scanJSXAttributeValue()
    }
}
