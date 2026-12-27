/// Checks the inside of a regular expression literal and reports mistakes through the scanner.
///
/// Follows the grammar in ECMA-262, including the looser rules of Annex B when neither `u` nor
/// `v` is set. The scanner is passed along rather than stored, so it is never copied.
struct RegExpChecker {
    let end: Int
    let anyUnicodeMode: Bool
    let unicodeSetsMode: Bool
    let hasNamedGroups: Bool
    let annexB = true
    var isStrict: Bool { anyUnicodeMode || !annexB }

    /// Whether what was just read in a Unicode Sets class could match more than one character.
    var mayContainStrings = false
    var groupCount = 0
    /// Every named group so far.
    var groupNames: Set<String> = []
    /// Names visible in each enclosing alternative; groups there may not share a name.
    var nameScopes: [Set<String>] = []
    var nameReferences: [(range: TextRange, name: String)] = []
    var numberReferences: [(range: TextRange, value: Int)] = []
    /// Without `u` or `v`, a character outside the basic plane counts as two. This is the second.
    var pendingLowSurrogate: Char?

    init(flags: RegExpFlags, end: Int, hasNamedGroups: Bool) {
        self.end = end
        self.hasNamedGroups = hasNamedGroups
        anyUnicodeMode = flags.has(.anyUnicodeMode)
        unicodeSetsMode = flags.has(.unicodeSets)
    }

    mutating func run(_ s: inout Scanner) {
        scanDisjunction(&s, inGroup: false)
        for reference in nameReferences where !groupNames.contains(reference.name) {
            s.error(.there_is_no_capturing_group_named_0_in_this_regular_expression,
                    at: reference.range.pos, reference.range.count, [reference.name])
            suggest(&s, reference.name, among: groupNames, reference.range)
        }
        for reference in numberReferences where reference.value > groupCount {
            if groupCount > 0 {
                s.error(.this_backreference_refers_to_a_group_that_does_not_exist_There_are_only_0_capturing_groups_in_this_regular_expression,
                        at: reference.range.pos, reference.range.count, [String(groupCount)])
            } else {
                s.error(.this_backreference_refers_to_a_group_that_does_not_exist_There_are_no_capturing_groups_in_this_regular_expression,
                        at: reference.range.pos, reference.range.count)
            }
        }
    }

    func suggest(_ s: inout Scanner, _ name: String, among names: some Sequence<String>, _ range: TextRange) {
        guard let suggestion = spellingSuggestion(for: name, among: names) else { return }
        s.error(.did_you_mean_0, at: range.pos, range.count, [suggestion])
    }

    // MARK: Structure

    private mutating func scanDisjunction(_ s: inout Scanner, inGroup: Bool) {
        // Only one alternative is chosen at run time, so their names are joined, and then belong to
        // the alternative around this group.
        var names: Set<String> = []
        while true {
            nameScopes.append([])
            scanAlternative(&s, inGroup: inGroup)
            names.formUnion(nameScopes.removeLast())
            if s.char() != "|" { break }
            s.state.pos += 1
        }
        if inGroup, !nameScopes.isEmpty { nameScopes[nameScopes.count - 1].formUnion(names) }
    }

    private mutating func scanAlternative(_ s: inout Scanner, inGroup: Bool) {
        var canRepeat = false
        while s.state.pos < end {
            let start = s.state.pos
            let char = s.char()
            switch char {
            case "^", "$":
                s.state.pos += 1
                canRepeat = false
            case "\\":
                s.state.pos += 1
                if s.char() == "b" || s.char() == "B" {
                    s.state.pos += 1
                    canRepeat = false
                } else {
                    scanAtomEscape(&s)
                    canRepeat = true
                }
            case "(":
                s.state.pos += 1
                canRepeat = scanGroupStart(&s)
                scanDisjunction(&s, inGroup: true)
                expect(&s, ")")
            case "{":
                if scanBraces(&s, start) { finishQuantifier(&s, start, &canRepeat) } else { canRepeat = true }
            case "*", "+", "?":
                finishQuantifier(&s, start, &canRepeat)
            case ".":
                s.state.pos += 1
                canRepeat = true
            case "[":
                s.state.pos += 1
                if unicodeSetsMode {
                    scanClassSetExpression(&s)
                } else {
                    scanClassRanges(&s)
                    pendingLowSurrogate = nil
                }
                expect(&s, "]")
                canRepeat = true
            case ")" where inGroup, "/", "|":
                return
            case ")", "]", "}":
                if isStrict || char == ")" { unexpected(&s, char, at: s.state.pos) }
                s.state.pos += 1
                canRepeat = true
            default:
                _ = scanSourceCharacter(&s)
                canRepeat = true
            }
        }
    }

    /// Reads what follows `(`. Returns whether the group may be repeated.
    private mutating func scanGroupStart(_ s: inout Scanner) -> Bool {
        guard s.char() == "?" else {
            groupCount += 1
            return true
        }
        s.state.pos += 1
        let start = s.state.pos
        switch s.char() {
        case "=", "!":
            s.state.pos += 1
            return !isStrict
        case "<":
            s.state.pos += 1
            if s.char() == "=" || s.char() == "!" {
                s.state.pos += 1
                return false
            }
            scanGroupName(&s, isReference: false)
            expect(&s, ">")
            if s.target < .es2018 {
                s.error(.named_capturing_groups_are_only_available_when_targeting_ES2018_or_later, at: start, s.state.pos - start)
            }
            groupCount += 1
            return true
        default:
            scanModifiers(&s, start)
            expect(&s, ":")
            return true
        }
    }

    private func scanModifiers(_ s: inout Scanner, _ start: Int) {
        let set = scanModifierFlags(&s, .none)
        if s.char() == "-" {
            s.state.pos += 1
            _ = scanModifierFlags(&s, set)
            if s.state.pos == start + 1 {
                s.error(.subpattern_flags_must_be_present_when_there_is_a_minus_sign, at: start, s.state.pos - start)
            }
        }
        if s.state.pos != start, s.target < .es2025 {
            s.error(.regular_expression_pattern_modifiers_are_only_available_when_targeting_0_or_later,
                    at: start, s.state.pos - start, [ScriptTarget.es2025.name])
        }
    }

    private func scanModifierFlags(_ s: inout Scanner, _ existing: RegExpFlags) -> RegExpFlags {
        var flags = existing
        while s.state.pos < end {
            let current = s.decoded()
            if current.char == .invalid || !current.char.isIdentifierPart { break }
            if let flag = RegExpFlags(current.char) {
                if flags.has(flag) {
                    s.error(.duplicate_regular_expression_flag, at: s.state.pos, current.size)
                } else if !flag.has(.modifiers) {
                    s.error(.this_regular_expression_flag_cannot_be_toggled_within_a_subpattern, at: s.state.pos, current.size)
                } else {
                    flags |= flag
                }
            } else {
                s.error(.unknown_regular_expression_flag, at: s.state.pos, current.size)
            }
            s.state.pos += current.size
        }
        return flags
    }

    // MARK: Quantifiers

    /// Reads `{1,2` up to its closing brace. Returns false if it is not a quantifier after all.
    private func scanBraces(_ s: inout Scanner, _ start: Int) -> Bool {
        s.state.pos += 1
        let digitsStart = s.state.pos
        let minimum = scanDigits(&s)
        if minimum.isEmpty, !isStrict { return false }
        if s.char() == "," {
            s.state.pos += 1
            let maximum = scanDigits(&s)
            if minimum.isEmpty {
                guard !maximum.isEmpty || s.char() == "}" else {
                    unexpected(&s, "{", at: start)
                    return false
                }
                s.error(.incomplete_quantifier_Digit_expected, at: digitsStart, 0)
            } else if !maximum.isEmpty, isGreater(minimum, maximum), isStrict || s.char() == "}" {
                s.error(.numbers_out_of_order_in_quantifier, at: digitsStart, s.state.pos - digitsStart)
            }
        } else if minimum.isEmpty {
            unexpected(&s, "{", at: start)
            return false
        }
        if s.char() != "}" {
            guard isStrict else { return false }
            s.error(.x_0_expected, at: s.state.pos, 0, ["}"])
            s.state.pos -= 1
        }
        return true
    }

    /// Reads the last character of a quantifier and an optional `?`.
    private func finishQuantifier(_ s: inout Scanner, _ start: Int, _ canRepeat: inout Bool) {
        s.state.pos += 1
        if s.char() == "?" { s.state.pos += 1 }
        if !canRepeat { s.error(.there_is_nothing_available_for_repetition, at: start, s.state.pos - start) }
        canRepeat = false
    }

    /// Compares digit strings of any length.
    private func isGreater(_ a: String, _ b: String) -> Bool {
        let (a, b) = (a.drop { $0 == "0" }, b.drop { $0 == "0" })
        return a.count != b.count ? a.count > b.count : a > b
    }

    func scanDigits(_ s: inout Scanner) -> String {
        let start = s.state.pos
        while s.state.pos < end, s.char().isDigit { s.state.pos += 1 }
        return s.string(start, s.state.pos)
    }

    // MARK: Helpers

    func expect(_ s: inout Scanner, _ char: Char) {
        if s.char() == char { s.state.pos += 1 } else { s.error(.x_0_expected, at: s.state.pos, 0, [char.string]) }
    }

    func unexpected(_ s: inout Scanner, _ char: Char, at pos: Int) {
        s.error(.unexpected_0_Did_you_mean_to_escape_it_with_backslash, at: pos, 1, [char.string])
    }

    /// Reads one ordinary character and returns its bytes.
    mutating func scanSourceCharacter(_ s: inout Scanner) -> [UInt8] {
        guard s.state.pos < end else { return [] }
        let current = s.decoded()
        if let low = pendingLowSurrogate, !anyUnicodeMode {
            pendingLowSurrogate = nil
            s.state.pos += current.size
            return low.utf8
        }
        if current.char == .invalid, current.size == 1 {
            s.state.pos += 1
            return anyUnicodeMode ? [] : Char(s.byte(s.state.pos - 1)).utf8
        }
        if !anyUnicodeMode, current.char.value > 0xFFFF {
            // The first half does not move forward; reading the second half does.
            let pair = current.char.surrogatePair
            pendingLowSurrogate = pair.low
            return pair.high.utf8
        }
        s.state.pos += current.size
        return current.char.utf8
    }
}
