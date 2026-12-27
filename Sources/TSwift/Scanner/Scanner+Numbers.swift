extension Scanner {
    /// A number that starts with a digit.
    @inline(__always)
    mutating func scanNumericLiteral() -> Kind {
        // Nearly every number is a short run of decimal digits whose text is already in final form.
        let start = state.pos
        let block = loadBlock(address(start))
        let count = firstSet(~lessThan(block &- ByteBlock(repeating: 0x30), 10))
        let next = Char(byte(start &+ count))
        if _fastPath(count < 16 && (byte(start) != 0x30 || count == 1)
            && !next.isASCIILetter && next != "." && next != "_" && next != "$" && next != "\\" && next.isASCII) {
            state.pos = start &+ count
            setValue(from: start, to: state.pos)
            return .numericLiteral
        }
        return scanUnusualNumber()
    }

    @inline(never)
    private mutating func scanUnusualNumber() -> Kind {
        guard char() == "0" else { return scanNumber() }
        switch char(1) {
        case "x", "X":
            state.pos += 2
            var digits = scanHexDigits(atLeast: 1, scanAll: true, allowsSeparators: true)
            if digits.isEmpty { error(.hexadecimal_digit_expected); digits = "0" }
            state.flags |= .hexSpecifier
            return finishInteger("0x" + digits)
        case "b", "B":
            state.pos += 2
            var digits = scanDigits(below: 2)
            if digits.isEmpty { error(.binary_digit_expected); digits = "0" }
            state.flags |= .binarySpecifier
            return finishInteger("0b" + digits)
        case "o", "O":
            state.pos += 2
            var digits = scanDigits(below: 8)
            if digits.isEmpty { error(.octal_digit_expected); digits = "0" }
            state.flags |= .octalSpecifier
            return finishInteger("0o" + digits)
        default: return scanNumber()
        }
    }

    /// Checks for a bigint's `n` and sets the value in its final form.
    private mutating func finishInteger(_ text: String) -> Kind {
        if char() == "n" {
            state.pos += 1
            let value = state.flags.has(.binaryOrOctalSpecifier) ? NumberText.decimalBigInt(text) : text
            setValue(Array((value + "n").utf8))
            return .bigIntLiteral
        }
        setValue(Array(NumberText.canonical(text).utf8))
        return .numericLiteral
    }

    /// A decimal number, possibly with a fraction and exponent, or an old-style octal.
    mutating func scanNumber() -> Kind {
        var start = state.pos
        var fixedPart: String
        if char() == "0" {
            state.pos += 1
            if char() == "_" {
                state.flags |= .containsSeparator | .containsInvalidSeparator
                error(.numeric_separators_are_not_allowed_here, at: state.pos, 1)
                state.pos = start
                fixedPart = scanNumberFragment()
            } else {
                let digitsStart = state.pos
                while char().isDigit { state.pos += 1 }
                fixedPart = string(digitsStart, state.pos)
                if fixedPart.isEmpty {
                    fixedPart = "0"
                } else if fixedPart.contains(where: { $0 > "7" }) {
                    state.flags |= .containsLeadingZero
                } else {
                    let value = UInt64(fixedPart, radix: 8) ?? UInt64(Int64.max)
                    setValue(Array(String(value).utf8))
                    state.flags |= .octal
                    let hasMinus = state.token == .minusToken
                    if hasMinus { start -= 1 }
                    error(.octal_literals_are_not_allowed_Use_the_syntax_0, at: start, state.pos - start,
                          [(hasMinus ? "-" : "") + "0o" + String(value, radix: 8)])
                    return .numericLiteral
                }
            }
        } else {
            fixedPart = scanNumberFragment()
        }
        let fixedPartEnd = state.pos
        let text = scanFractionAndExponent(start, fixedPart)
        if state.flags.has(.containsLeadingZero) {
            error(.decimals_with_leading_zeros_are_not_allowed, at: start, state.pos - start)
            setValue(Array(NumberText.canonical(text).utf8))
            return .numericLiteral
        }
        let kind: Kind
        if fixedPartEnd == state.pos {
            kind = finishInteger(text)
        } else {
            setValue(Array(NumberText.canonical(text).utf8))
            kind = .numericLiteral
        }
        checkNoIdentifierFollows(start, fixedPartEnd, kind)
        return kind
    }

    /// Scans what may follow the whole digits and returns the number's text without separators.
    private mutating func scanFractionAndExponent(_ start: Int, _ fixedPart: String) -> String {
        var fraction = "", exponent = "", exponentSign = ""
        if char() == "." {
            state.pos += 1
            fraction = scanNumberFragment()
        }
        var end = state.pos
        if char() == "e" || char() == "E" {
            state.pos += 1
            state.flags |= .scientific
            if char() == "+" || char() == "-" { state.pos += 1 }
            let digitsStart = state.pos
            exponent = scanNumberFragment()
            if exponent.isEmpty {
                error(.digit_expected)
            } else {
                exponentSign = string(end, digitsStart)
                end = state.pos
            }
        }
        guard state.flags.has(.containsSeparator) else { return string(start, end) }
        return fixedPart + (fraction.isEmpty ? "" : "." + fraction) + exponentSign + exponent
    }

    private mutating func checkNoIdentifierFollows(_ start: Int, _ fixedPartEnd: Int, _ kind: Kind) {
        guard decoded().char.isIdentifierStart else { return }
        let nameStart = state.pos
        var name: [UInt8] = []
        scanIdentifierParts(.standard, into: &name)
        if kind != .bigIntLiteral, name.count == 1, Char(byte(nameStart)) == "n" {
            if state.flags.has(.scientific) {
                error(.a_bigint_literal_cannot_use_exponential_notation, at: start, state.pos - start)
                return
            }
            if fixedPartEnd < nameStart {
                error(.a_bigint_literal_must_be_an_integer, at: start, state.pos - start)
                return
            }
        }
        error(.an_identifier_or_keyword_cannot_immediately_follow_a_numeric_literal, at: nameStart, state.pos - nameStart)
        state.pos = nameStart
    }

    private mutating func scanNumberFragment() -> String {
        var digits: [UInt8] = []
        scanSeparated(marksInvalid: true) { $0.isDigit } take: { digits.append(UInt8($0.value)) }
        return String(decoding: digits, as: UTF8.self)
    }

    private mutating func scanDigits(below base: Int32) -> String {
        var digits: [UInt8] = []
        scanSeparated { $0.isDigit && $0.value - 0x30 < base } take: { digits.append(UInt8($0.value)) }
        return String(decoding: digits, as: UTF8.self)
    }

    /// Scans digits with `_` between them, reporting misplaced ones.
    private mutating func scanSeparated(marksInvalid: Bool = false, while accepts: (Char) -> Bool, take: (Char) -> Void) {
        var allowsSeparator = false
        var isAfterSeparator = false
        while true {
            let current = char()
            if accepts(current) {
                take(current)
                allowsSeparator = true
                isAfterSeparator = false
            } else if current == "_" {
                state.flags |= .containsSeparator
                if allowsSeparator {
                    allowsSeparator = false
                    isAfterSeparator = true
                } else {
                    if marksInvalid { state.flags |= .containsInvalidSeparator }
                    error(isAfterSeparator ? .multiple_consecutive_numeric_separators_are_not_permitted
                                           : .numeric_separators_are_not_allowed_here, at: state.pos, 1)
                }
            } else {
                break
            }
            state.pos += 1
        }
        if isAfterSeparator {
            if marksInvalid { state.flags |= .containsInvalidSeparator }
            error(.numeric_separators_are_not_allowed_here, at: state.pos - 1, 1)
        }
    }

    /// Lowercase hex digits without separators, or nothing if there are too few.
    mutating func scanHexDigits(atLeast minimum: Int, scanAll: Bool, allowsSeparators: Bool) -> String {
        var digits: [UInt8] = []
        if allowsSeparators {
            scanSeparated { $0.isHexDigit } take: { digits.append(UInt8($0.value)) }
        } else {
            while digits.count < minimum || scanAll, char().isHexDigit {
                digits.append(UInt8(char().value))
                state.pos += 1
            }
        }
        return digits.count < minimum ? "" : String(decoding: digits, as: UTF8.self).lowercased()
    }
}
