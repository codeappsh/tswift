/// Reading the current token again in a different way, when only the parser knows which is right.
extension Scanner {
    mutating func rescanLessThan() -> Kind {
        if state.token == .lessThanLessThanToken {
            state.pos = state.tokenStart + 1
            state.token = .lessThanToken
        }
        return state.token
    }

    /// `>` is scanned alone so nested type arguments work; this joins `>>`, `>=` and so on.
    @inline(__always)
    mutating func rescanGreaterThan() -> Kind {
        if state.token == .greaterThanToken { joinGreaterThan() }
        return state.token
    }

    private mutating func joinGreaterThan() {
        state.pos = state.tokenStart + 1
        let (size, kind): (Int, Kind) = switch (char(), char(1), char(2)) {
        case (">", ">", "="): (3, .greaterThanGreaterThanGreaterThanEqualsToken)
        case (">", ">", _): (2, .greaterThanGreaterThanGreaterThanToken)
        case (">", "=", _): (2, .greaterThanGreaterThanEqualsToken)
        case (">", _, _): (1, .greaterThanGreaterThanToken)
        case ("=", _, _): (1, .greaterThanEqualsToken)
        default: (0, .greaterThanToken)
        }
        state.pos += size
        state.token = kind
    }

    mutating func rescanTemplate(isTagged: Bool) -> Kind {
        state.pos = state.tokenStart
        state.token = scanTemplate(reportsInvalidEscapes: !isTagged)
        return state.token
    }

    mutating func rescanAsteriskEquals() -> Kind {
        assert(state.token == .asteriskEqualsToken)
        state.pos = state.tokenStart + 1
        state.token = .equalsToken
        return state.token
    }

    mutating func rescanHash() -> Kind {
        if state.token == .privateIdentifier {
            state.pos = state.tokenStart + 1
            state.token = .hashToken
        }
        return state.token
    }

    mutating func rescanQuestion() -> Kind {
        assert(state.token == .questionQuestionToken)
        state.pos = state.tokenStart + 1
        state.token = .questionToken
        return state.token
    }
}
