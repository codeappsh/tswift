/// How an escape sequence is read, and which problems are reported.
struct EscapeRules: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    static let string = bit(0)
    static let reportsErrors = bit(1)
    static let regularExpression = bit(2)
    static let annexB = bit(3)
    static let anyUnicodeMode = bit(4)
    static let atomEscape = bit(5)
    static let reportsInvalidEscapes = regularExpression | reportsErrors
    static let allowsBracedUnicode = string | anyUnicodeMode
}

extension Scanner {
    // MARK: Strings

    /// Scans a quoted string at the current position.
    @inline(__always)
    mutating func scanString(jsxAttribute: Bool) {
        let quote = byte(state.pos)
        if quote == 0x27 { state.flags |= .singleQuote }
        let start = state.pos &+ 1
        var pos = start
        while true {
            let block = loadBlock(address(pos))
            let stop = equal(block, quote) | equal(block, 0x5C) | equal(block, 0x0A) | equal(block, 0x0D) | equal(block, 0)
            let count = firstSet(stop)
            pos &+= count
            if count < 16 { break }
        }
        if _fastPath(byte(pos) == quote) {
            setValue(from: start, to: pos)
            state.pos = pos &+ 1
        } else {
            scanUnusualString(quote, start, pos, jsxAttribute: jsxAttribute)
        }
    }

    /// A string with escapes, line breaks, or no end. Everything before `reached` is plain.
    @inline(never)
    private mutating func scanUnusualString(_ quote: UInt8, _ start: Int, _ reached: Int, jsxAttribute: Bool) {
        var value: [UInt8] = []
        var pieceStart = start
        state.pos = reached
        while true {
            if state.pos >= end { reportUnterminatedString(); break }
            let current = byte(state.pos)
            if current == quote { break }
            if current == 0x5C, !jsxAttribute {
                value += bytes(pieceStart, state.pos)
                value += scanEscapeSequence(.string | .reportsErrors)
                pieceStart = state.pos
                continue
            }
            if current == 0x0A || current == 0x0D, !jsxAttribute { reportUnterminatedString(); break }
            state.pos += 1
        }
        value += bytes(pieceStart, state.pos)
        setValue(value)
        if !state.flags.has(.unterminated) { state.pos += 1 }
    }

    private mutating func reportUnterminatedString() {
        state.flags |= .unterminated
        error(.unterminated_string_literal)
    }

    // MARK: Templates

    /// Scans from a backtick or a closing brace to the next `${` or the closing backtick.
    mutating func scanTemplate(reportsInvalidEscapes: Bool) -> Kind {
        let isStart = byte(state.pos) == 0x60
        state.pos += 1
        let start = state.pos
        var pieceStart = start
        var value: [UInt8] = []
        var isPlain = true
        defer {
            if isPlain { setValue(from: start, to: pieceStart) } else { setValue(value) }
        }
        func finishPiece() {
            if isPlain, pieceStart == start { pieceStart = state.pos; return }
            value += bytes(pieceStart, state.pos)
        }
        func leavePlainText() {
            // Reached at an escape or carriage return: the value now differs from the source.
            value += bytes(pieceStart, state.pos)
            isPlain = false
        }
        while true {
            let block = loadBlock(address(state.pos))
            let stop = equal(block, 0x60) | equal(block, 0x24) | equal(block, 0x5C) | equal(block, 0x0D) | equal(block, 0)
            let count = firstSet(stop)
            state.pos &+= count
            if count == 16 { continue }
            if state.pos >= end {
                state.pos = end
                finishPiece()
                state.flags |= .unterminated
                error(.unterminated_template_literal)
                return isStart ? .noSubstitutionTemplateLiteral : .templateTail
            }
            switch Char(byte(state.pos)) {
            case "`":
                finishPiece()
                state.pos += 1
                return isStart ? .noSubstitutionTemplateLiteral : .templateTail
            case "$" where char(1) == "{":
                finishPiece()
                state.pos += 2
                return isStart ? .templateHead : .templateMiddle
            case "\\":
                leavePlainText()
                value += scanEscapeSequence(reportsInvalidEscapes ? .string | .reportsErrors : .string)
                pieceStart = state.pos
            case "\r":
                // Template values always use a plain line feed.
                leavePlainText()
                state.pos += char(1) == "\n" ? 2 : 1
                value.append(0x0A)
                pieceStart = state.pos
            default:
                state.pos += 1
            }
        }
    }

    // MARK: Escapes

    /// Scans an escape at a backslash and returns the bytes it stands for.
    mutating func scanEscapeSequence(_ rules: EscapeRules) -> [UInt8] {
        let start = state.pos
        state.pos += 1
        let first = char()
        if first.isEnd {
            error(.unexpected_end_of_text)
            return []
        }
        state.pos += 1
        switch first {
        case "0" where !char().isDigit: return [0]
        case "0"..."7": return scanOctalEscape(start, first, rules)
        case "8", "9": return invalidDecimalEscape(start, first, rules)
        case "b": return [0x08]
        case "t": return [0x09]
        case "n": return [0x0A]
        case "v": return [0x0B]
        case "f": return [0x0C]
        case "r": return [0x0D]
        case "'": return [0x27]
        case "\"": return [0x22]
        case "u": return scanUnicodeEscapeValue(start, rules)
        case "x": return scanHexEscape(start, rules)
        case "\r":
            if char() == "\n" { state.pos += 1 }
            return []
        case "\n": return []
        default: return scanOtherEscape(start, first, rules)
        }
    }

    private mutating func scanOctalEscape(_ start: Int, _ first: Char, _ rules: EscapeRules) -> [UInt8] {
        // \1, \17 and \177, but \4 and \47 only.
        if first <= "3", char().isOctalDigit { state.pos += 1 }
        if char().isOctalDigit { state.pos += 1 }
        state.flags |= .containsInvalidEscape
        guard rules.has(.reportsInvalidEscapes) else { return bytes(start, state.pos) }
        let code = Int32(string(start + 1, state.pos), radix: 8)!
        let hex = String(code, radix: 16)
        let isClassEscape = rules.has(.regularExpression) && !rules.has(.atomEscape) && first != "0"
        error(isClassEscape
            ? .octal_escape_sequences_and_backreferences_are_not_allowed_in_a_character_class_If_this_was_intended_as_an_escape_sequence_use_the_syntax_0_instead
            : .octal_escape_sequences_are_not_allowed_Use_the_syntax_0,
              at: start, state.pos - start, ["\\x" + (hex.count < 2 ? "0" + hex : hex)])
        return Char(code).utf8
    }

    private mutating func invalidDecimalEscape(_ start: Int, _ first: Char, _ rules: EscapeRules) -> [UInt8] {
        state.flags |= .containsInvalidEscape
        guard rules.has(.reportsInvalidEscapes) else { return bytes(start, state.pos) }
        if rules.has(.regularExpression), !rules.has(.atomEscape) {
            error(.decimal_escape_sequences_and_backreferences_are_not_allowed_in_a_character_class, at: start, state.pos - start)
        } else {
            error(.escape_sequence_0_is_not_allowed, at: start, state.pos - start, [string(start, state.pos)])
        }
        return first.utf8
    }

    private mutating func scanHexEscape(_ start: Int, _ rules: EscapeRules) -> [UInt8] {
        while state.pos < start + 4 {
            if !char().isHexDigit {
                state.flags |= .containsInvalidEscape
                if rules.has(.reportsInvalidEscapes) { error(.hexadecimal_digit_expected) }
                return bytes(start, state.pos)
            }
            state.pos += 1
        }
        state.flags |= .hexEscape
        return Char(Int32(string(start + 2, state.pos), radix: 16)!).utf8
    }

    private mutating func scanOtherEscape(_ start: Int, _ first: Char, _ rules: EscapeRules) -> [UInt8] {
        var escaped = first
        if !first.isASCII {
            state.pos -= 1
            let current = decoded()
            escaped = current.char
            state.pos += current.size
        }
        // A backslash before a line separator continues the line.
        if escaped.isLineBreak { return [] }
        if rules.has(.anyUnicodeMode)
            || (rules.has(.regularExpression) && !rules.has(.annexB) && escaped.isIdentifierPart) {
            error(.this_character_cannot_be_escaped_in_a_regular_expression, at: start, state.pos - start)
        }
        return escaped.utf8
    }

    /// `\uDDDD` or `\u{DDDDDD}`, joining surrogate pairs the way JavaScript strings do.
    private mutating func scanUnicodeEscapeValue(_ start: Int, _ rules: EscapeRules) -> [UInt8] {
        let isBraced = char() == "{"
        state.pos -= 2
        let reports = rules.has(.reportsInvalidEscapes)
        let code = scanUnicodeEscape(reportsErrors: reports)
        if isBraced, !rules.has(.allowsBracedUnicode) {
            state.flags |= .containsInvalidEscape
            if reports {
                error(.unicode_escape_sequences_are_only_available_when_the_Unicode_u_flag_or_the_Unicode_Sets_v_flag_is_set,
                      at: start, state.pos - start)
            }
        }
        if code.isEnd { return bytes(start, state.pos) }
        guard code.isHighSurrogate else { return code.utf8 }
        if !rules.has(.regularExpression) {
            if let combined = scanLowSurrogateEscape(after: code) { return combined.utf8 }
        } else if !isBraced, rules.has(.anyUnicodeMode), char() == "\\", char(1) == "u", char(2) != "{" {
            let saved = state.pos
            let next = scanUnicodeEscape(reportsErrors: reports)
            if next.isLowSurrogate { return Char(high: code, low: next).utf8 }
            state.pos = saved
        }
        return code.utf8
    }

    /// Scans a `\u` escape. Returns `.end` if it is not valid.
    mutating func scanUnicodeEscape(reportsErrors: Bool) -> Char {
        state.pos += 2
        let start = state.pos
        let isBraced = char() == "{"
        if isBraced { state.pos += 1 } else { state.flags |= .unicodeEscape }
        let digits = isBraced
            ? scanHexDigits(atLeast: 1, scanAll: true, allowsSeparators: false)
            : scanHexDigits(atLeast: 4, scanAll: false, allowsSeparators: false)
        if digits.isEmpty {
            state.flags |= .containsInvalidEscape
            if reportsErrors { error(.hexadecimal_digit_expected) }
            return .end
        }
        let value = Int32(digits, radix: 16) ?? .max
        guard isBraced else { return Char(value) }
        var isValid = true
        if value > 0x10FFFF {
            if reportsErrors {
                error(.an_extended_Unicode_escape_value_must_be_between_0x0_and_0x10FFFF_inclusive,
                      at: start + 1, state.pos - start - 1)
            }
            isValid = false
        }
        if state.pos >= end {
            if reportsErrors { error(.unexpected_end_of_text) }
            isValid = false
        } else if char() == "}" {
            state.pos += 1
        } else {
            if reportsErrors { error(.unterminated_Unicode_escape_sequence) }
            isValid = false
        }
        state.flags |= isValid ? .extendedUnicodeEscape : .containsInvalidEscape
        return isValid ? Char(value) : .end
    }

    /// Joins a low surrogate escape to the high one just scanned, or leaves the position alone.
    mutating func scanLowSurrogateEscape(after high: Char) -> Char? {
        guard char() == "\\", char(1) == "u" else { return nil }
        let saved = state
        let low = scanUnicodeEscape(reportsErrors: false)
        if low.isLowSurrogate { return Char(high: high, low: low) }
        state = saved
        return nil
    }

    func peekUnicodeEscape() -> Char {
        guard char(1) == "u" else { return .end }
        let isBraced = char(2) == "{"
        var pos = state.pos + (isBraced ? 3 : 2)
        let start = pos
        while pos < end, Char(byte(pos)).isHexDigit, isBraced || pos - start < 4 { pos += 1 }
        guard pos > start, isBraced || pos - start == 4 else { return .end }
        guard let value = Int32(string(start, pos), radix: 16), value <= 0x10FFFF else { return .end }
        if isBraced, pos >= end || byte(pos) != 0x7D { return .end }
        return Char(value)
    }
}
