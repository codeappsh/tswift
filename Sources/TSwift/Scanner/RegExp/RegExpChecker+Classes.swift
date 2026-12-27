/// Character classes: the simple form, and the set operations that the `v` flag adds.
extension RegExpChecker {
    private func isClassEnd(_ s: borrowing Scanner) -> Bool { s.char() == "]" || s.state.pos >= end }

    mutating func scanClassRanges(_ s: inout Scanner) {
        pendingLowSurrogate = nil
        if s.char() == "^" { s.state.pos += 1 }
        while s.state.pos < end {
            if isClassEnd(s) { return }
            let firstStart = s.state.pos
            let first = scanClassAtom(&s)
            guard s.char() == "-" else { continue }
            s.state.pos += 1
            if isClassEnd(s) { return }
            if first.isEmpty, isStrict { reportClassAsBound(&s, firstStart, s.state.pos - 1) }
            let lastStart = s.state.pos
            let last = scanClassAtom(&s)
            if last.isEmpty, isStrict {
                reportClassAsBound(&s, lastStart, s.state.pos)
                continue
            }
            if first.isEmpty { continue }
            checkOrder(&s, first, last, firstStart)
        }
    }

    private func reportClassAsBound(_ s: inout Scanner, _ start: Int, _ end: Int) {
        s.error(.a_character_class_range_must_not_be_bounded_by_another_character_class, at: start, end - start)
    }

    private func checkOrder(_ s: inout Scanner, _ first: [UInt8], _ last: [UInt8], _ start: Int) {
        let (a, b) = (decodeStringValue(first), decodeStringValue(last))
        if a.size == first.count, b.size == last.count, a.char > b.char {
            s.error(.range_out_of_order_in_character_class, at: start, s.state.pos - start)
        }
    }

    private mutating func scanClassAtom(_ s: inout Scanner) -> [UInt8] {
        guard s.char() == "\\" else { return scanSourceCharacter(&s) }
        s.state.pos += 1
        switch s.char() {
        case "b":
            s.state.pos += 1
            return [0x08]
        case "-":
            s.state.pos += 1
            return [0x2D]
        default:
            return scanClassEscape(&s) ? [] : scanCharacterEscape(&s, isAtom: false)
        }
    }

    // MARK: Unicode Sets

    private enum Operation { case intersection, subtraction }

    private func isDoubled(_ s: borrowing Scanner, _ char: Char) -> Bool {
        s.char() == char && s.state.pos + 1 < end && s.char(1) == char
    }

    mutating func scanClassSetExpression(_ s: inout Scanner) {
        let isComplement = s.char() == "^"
        if isComplement { s.state.pos += 1 }
        var containsStrings = false
        if isClassEnd(s) { return }
        var start = s.state.pos
        var operand: [UInt8] = []
        if isDoubled(s, "-") || isDoubled(s, "&") {
            s.error(.expected_a_class_set_operand, at: s.state.pos, 0)
            mayContainStrings = false
        } else {
            operand = scanClassSetOperand(&s)
        }
        if isDoubled(s, "-") {
            if isComplement, mayContainStrings { reportStringsInComplement(&s, start) }
            containsStrings = mayContainStrings
            scanSetOperands(&s, .subtraction)
            mayContainStrings = !isComplement && containsStrings
            return
        }
        if isDoubled(s, "&") {
            scanSetOperands(&s, .intersection)
            if isComplement, mayContainStrings { reportStringsInComplement(&s, start) }
            mayContainStrings = !isComplement && mayContainStrings
            return
        }
        if s.char() != "-", s.char() != "&" {
            if isComplement, mayContainStrings { reportStringsInComplement(&s, start) }
            containsStrings = mayContainStrings
        }
        while s.state.pos < end {
            if s.char() == "-" {
                s.state.pos += 1
                if isClassEnd(s) { break }
                if s.char() == "-" {
                    s.state.pos += 1
                    reportMixedOperators(&s, 2)
                    start = s.state.pos - 2
                    operand = s.bytes(start, s.state.pos)
                    continue
                }
                scanRangeEnd(&s, start, operand, isComplement, &containsStrings)
            } else if isDoubled(s, "&") {
                start = s.state.pos
                s.state.pos += 2
                reportMixedOperators(&s, 2)
                if s.char() == "&" {
                    unexpected(&s, "&", at: s.state.pos)
                    s.state.pos += 1
                }
                operand = s.bytes(start, s.state.pos)
                continue
            }
            if isClassEnd(s) { break }
            start = s.state.pos
            if isDoubled(s, "-") || isDoubled(s, "&") {
                s.state.pos += 2
                reportMixedOperators(&s, 2)
                operand = s.bytes(start, s.state.pos)
            } else {
                operand = scanClassSetOperand(&s)
                if isComplement, mayContainStrings { reportStringsInComplement(&s, start) }
                containsStrings = containsStrings || mayContainStrings
            }
        }
        mayContainStrings = !isComplement && containsStrings
    }

    /// The part of `a-z` after the dash.
    private mutating func scanRangeEnd(_ s: inout Scanner, _ start: Int, _ first: [UInt8],
                                       _ isComplement: Bool, _ containsStrings: inout Bool) {
        if first.isEmpty { reportClassAsBound(&s, start, s.state.pos - 1) }
        let lastStart = s.state.pos
        let last = scanClassSetOperand(&s)
        if isComplement, mayContainStrings { reportStringsInComplement(&s, lastStart) }
        containsStrings = containsStrings || mayContainStrings
        if last.isEmpty {
            reportClassAsBound(&s, lastStart, s.state.pos)
        } else if !first.isEmpty {
            checkOrder(&s, first, last, start)
        }
    }

    /// Reports the operator that ends at the current position.
    private func reportMixedOperators(_ s: inout Scanner, _ length: Int) {
        s.error(.operators_must_not_be_mixed_within_a_character_class_Wrap_it_in_a_nested_class_instead,
                at: s.state.pos - length, length)
    }

    private mutating func scanSetOperands(_ s: inout Scanner, _ operation: Operation) {
        var containsStrings = mayContainStrings
        while s.state.pos < end, !isClassEnd(s) {
            scanSetOperator(&s, operation)
            if isClassEnd(s) {
                s.error(.expected_a_class_set_operand, at: s.state.pos, 0)
                break
            }
            _ = scanClassSetOperand(&s)
            if operation == .intersection { containsStrings = containsStrings && mayContainStrings }
        }
        mayContainStrings = containsStrings
    }

    private func scanSetOperator(_ s: inout Scanner, _ operation: Operation) {
        switch s.char() {
        case "-":
            s.state.pos += 1
            if s.char() == "-" {
                s.state.pos += 1
                if operation != .subtraction { reportMixedOperators(&s, 2) }
            } else {
                reportMixedOperators(&s, 1)
            }
        case "&":
            s.state.pos += 1
            if s.char() == "&" {
                s.state.pos += 1
                if operation != .intersection { reportMixedOperators(&s, 2) }
                if s.char() == "&" {
                    unexpected(&s, "&", at: s.state.pos)
                    s.state.pos += 1
                }
            } else {
                unexpected(&s, "&", at: s.state.pos - 1)
            }
        default:
            s.error(.x_0_expected, at: s.state.pos, 0, [operation == .subtraction ? "--" : "&&"])
        }
    }

    /// Returns the operand's bytes if it is a single character, or nothing for a class.
    private mutating func scanClassSetOperand(_ s: inout Scanner) -> [UInt8] {
        mayContainStrings = false
        if s.char() == "[" {
            s.state.pos += 1
            scanClassSetExpression(&s)
            expect(&s, "]")
            return []
        }
        if s.char() == "\\" {
            s.state.pos += 1
            if scanClassEscape(&s) { return [] }
            if s.char() == "q" {
                s.state.pos += 1
                guard s.char() == "{" else {
                    s.error(.x_q_must_be_followed_by_string_alternatives_enclosed_in_braces, at: s.state.pos - 2, 2)
                    return [UInt8(ascii: "q")]
                }
                s.state.pos += 1
                scanStringAlternatives(&s)
                expect(&s, "}")
                return []
            }
            s.state.pos -= 1
        }
        return scanClassSetCharacter(&s)
    }

    /// Inside `\q{abc|d}`.
    private mutating func scanStringAlternatives(_ s: inout Scanner) {
        var count = 0
        while s.state.pos < end {
            let char = s.char()
            if char == "}" || char == "|" {
                if count != 1 { mayContainStrings = true }
                if char == "}" { return }
                s.state.pos += 1
                count = 0
            } else {
                _ = scanClassSetCharacter(&s)
                count += 1
            }
        }
    }

    private mutating func scanClassSetCharacter(_ s: inout Scanner) -> [UInt8] {
        let char = s.char()
        if char == "\\" {
            s.state.pos += 1
            let escaped = s.char()
            switch escaped {
            case "b":
                s.state.pos += 1
                return [0x08]
            case "&", "-", "!", "#", "%", ",", ":", ";", "<", "=", ">", "@", "`", "~":
                s.state.pos += 1
                return escaped.utf8
            default:
                return scanCharacterEscape(&s, isAtom: false)
            }
        }
        if isDoubled(s, char) {
            switch char {
            case "&", "!", "#", "%", "*", "+", ",", ".", ":", ";", "<", "=", ">", "?", "@", "`", "~":
                s.error(.a_character_class_must_not_contain_a_reserved_double_punctuator_Did_you_mean_to_escape_it_with_backslash, at: s.state.pos, 2)
                s.state.pos += 2
                return s.bytes(s.state.pos - 2, s.state.pos)
            default: break
            }
        }
        switch char {
        case "/", "(", ")", "[", "]", "{", "}", "-", "|":
            unexpected(&s, char, at: s.state.pos)
            s.state.pos += 1
            return char.utf8
        default:
            return scanSourceCharacter(&s)
        }
    }
}
