extension RegExpChecker {
    /// After a backslash outside a class.
    mutating func scanAtomEscape(_ s: inout Scanner) {
        if s.char() == "k" {
            s.state.pos += 1
            if s.char() == "<" {
                s.state.pos += 1
                scanGroupName(&s, isReference: true)
                expect(&s, ">")
            } else if isStrict || hasNamedGroups {
                s.error(.x_k_must_be_followed_by_a_capturing_group_name_enclosed_in_angle_brackets, at: s.state.pos - 2, 2)
            }
            return
        }
        if s.char() == "q", unicodeSetsMode {
            s.state.pos += 1
            s.error(.x_q_is_only_available_inside_character_class, at: s.state.pos - 2, 2)
            return
        }
        if !scanClassEscape(&s), !scanNumberReference(&s) { _ = scanCharacterEscape(&s, isAtom: true) }
    }

    private mutating func scanNumberReference(_ s: inout Scanner) -> Bool {
        guard s.char() >= "1", s.char() <= "9" else { return false }
        let start = s.state.pos
        let digits = scanDigits(&s)
        numberReferences.append((TextRange(start, s.state.pos), Int(digits) ?? .max))
        return true
    }

    mutating func scanGroupName(_ s: inout Scanner, isReference: Bool) {
        let start = s.state.pos
        s.state.tokenStart = start
        guard s.scanIdentifier(style: .regExpGroupName) else {
            return s.error(.expected_a_capturing_group_name, at: s.state.pos, 0)
        }
        let name = s.tokenValue().string
        let range = TextRange(start, s.state.pos)
        if isReference {
            nameReferences.append((range, name))
        } else if nameScopes.contains(where: { $0.contains(name) }) {
            s.error(.named_capturing_groups_with_the_same_name_must_be_mutually_exclusive_to_each_other, at: start, range.count)
        } else {
            // An earlier group of this name can only be in another alternative.
            if groupNames.contains(name), s.target >= .es2018, s.target < .es2025 {
                s.error(.duplicate_named_capturing_groups_are_only_available_when_targeting_0_or_later,
                        at: start, range.count, [ScriptTarget.es2025.name])
            }
            if !nameScopes.isEmpty { nameScopes[nameScopes.count - 1].insert(name) }
            groupNames.insert(name)
        }
    }

    /// An escape that stands for one character. Returns that character's bytes.
    func scanCharacterEscape(_ s: inout Scanner, isAtom: Bool) -> [UInt8] {
        let char = s.char()
        switch char {
        case .end:
            s.error(.undetermined_character_escape, at: s.state.pos - 1, 1)
            return [0x5C]
        case "c":
            s.state.pos += 1
            let letter = s.char()
            if letter.isASCIILetter {
                s.state.pos += 1
                return [UInt8(letter.value & 0x1F)]
            }
            if isStrict {
                s.error(.x_c_must_be_followed_by_an_ASCII_letter, at: s.state.pos - 2, 2)
            } else if isAtom {
                s.state.pos -= 1
                return [0x5C]
            }
            return letter.utf8
        case "^", "$", "/", "\\", ".", "*", "+", "?", "(", ")", "[", "]", "{", "}", "|":
            s.state.pos += 1
            return char.utf8
        default:
            s.state.pos -= 1
            var rules: EscapeRules = .regularExpression
            if annexB { rules |= .annexB }
            if anyUnicodeMode { rules |= .anyUnicodeMode }
            if isAtom { rules |= .atomEscape }
            return s.scanEscapeSequence(rules)
        }
    }

    /// `\d`, `\w`, `\p{...}` and the like. Returns false if the escape is something else.
    mutating func scanClassEscape(_ s: inout Scanner) -> Bool {
        let start = s.state.pos - 1
        let char = s.char()
        switch char {
        case "d", "D", "s", "S", "w", "W":
            s.state.pos += 1
            return true
        case "p", "P":
            s.state.pos += 1
            guard s.char() == "{" else {
                if isStrict {
                    s.error(.x_0_must_be_followed_by_a_Unicode_property_value_expression_enclosed_in_braces,
                            at: s.state.pos - 2, 2, [char.string])
                    return true
                }
                s.state.pos -= 1
                return false
            }
            s.state.pos += 1
            scanProperty(&s, isComplement: char == "P")
            expect(&s, "}")
            if !anyUnicodeMode {
                s.error(.unicode_property_value_expressions_are_only_available_when_the_Unicode_u_flag_or_the_Unicode_Sets_v_flag_is_set,
                        at: start, s.state.pos - start)
            }
            return true
        default: return false
        }
    }

    private mutating func scanProperty(_ s: inout Scanner, isComplement: Bool) {
        let (name, range) = scanWord(&s)
        if s.char() == "=" { return scanPropertyWithValue(&s, name, range) }
        if name.isEmpty {
            s.error(.expected_a_Unicode_property_name_or_value, at: range.pos, 0)
        } else if UnicodeProperties.ofStrings.contains(name) {
            if !unicodeSetsMode {
                s.error(.any_Unicode_property_that_would_possibly_match_more_than_a_single_character_is_only_available_when_the_Unicode_Sets_v_flag_is_set,
                        at: range.pos, range.count)
            } else if isComplement {
                reportStringsInComplement(&s, range.pos)
            } else {
                mayContainStrings = true
            }
        } else if !UnicodeProperties.generalCategories.contains(name), !UnicodeProperties.binary.contains(name) {
            s.error(.unknown_Unicode_property_name_or_value, at: range.pos, range.count)
            let known = [UnicodeProperties.generalCategories, UnicodeProperties.binary, UnicodeProperties.ofStrings]
            suggest(&s, name, among: known.joined(), range)
        }
    }

    private func scanPropertyWithValue(_ s: inout Scanner, _ name: String, _ range: TextRange) {
        let property = UnicodeProperties.withValues[name]
        if name.isEmpty {
            s.error(.expected_a_Unicode_property_name, at: range.pos, 0)
        } else if property == nil {
            s.error(.unknown_Unicode_property_name, at: range.pos, range.count)
            suggest(&s, name, among: UnicodeProperties.withValues.keys, range)
        }
        s.state.pos += 1
        let (value, valueRange) = scanWord(&s)
        if value.isEmpty {
            s.error(.expected_a_Unicode_property_value, at: valueRange.pos, 0)
        } else if let property, !UnicodeProperties.values(of: property).contains(value) {
            s.error(.unknown_Unicode_property_value, at: valueRange.pos, valueRange.count)
            suggest(&s, value, among: UnicodeProperties.values(of: property), valueRange)
        }
    }

    private func scanWord(_ s: inout Scanner) -> (String, TextRange) {
        let start = s.state.pos
        while s.state.pos < end, s.char().isWordCharacter { s.state.pos += 1 }
        return (s.string(start, s.state.pos), TextRange(start, s.state.pos))
    }

    func reportStringsInComplement(_ s: inout Scanner, _ start: Int) {
        s.error(.anything_that_would_possibly_match_more_than_a_single_character_is_invalid_inside_a_negated_character_class,
                at: start, s.state.pos - start)
    }
}
