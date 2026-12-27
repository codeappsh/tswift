struct RegExpFlags: FlagSet {
    var raw: UInt8
    @inline(__always) init(raw: UInt8) { self.raw = raw }
    static let none = Self(raw: 0)
    static let hasIndices = bit(0), global = bit(1), ignoreCase = bit(2), multiline = bit(3)
    static let dotAll = bit(4), unicode = bit(5), unicodeSets = bit(6), sticky = bit(7)
    static let anyUnicodeMode = unicode | unicodeSets
    static let modifiers = ignoreCase | multiline | dotAll

    init?(_ char: Char) {
        switch char {
        case "d": self = .hasIndices
        case "g": self = .global
        case "i": self = .ignoreCase
        case "m": self = .multiline
        case "s": self = .dotAll
        case "u": self = .unicode
        case "v": self = .unicodeSets
        case "y": self = .sticky
        default: return nil
        }
    }

    /// The first target that has this flag, if it is newer than the others.
    var availableFrom: ScriptTarget? {
        switch self {
        case .hasIndices: .es2022
        case .dotAll: .es2018
        case .unicodeSets: .es2024
        default: nil
        }
    }
}

extension Scanner {
    /// Reads the slash just scanned as the start of a regular expression.
    mutating func rescanSlash(reportsErrors: Bool = false) -> Kind {
        guard state.token == .slashToken || state.token == .slashEqualsToken else { return state.token }
        let bodyStart = state.tokenStart + 1
        let body = findRegExpEnd(from: bodyStart)
        if state.flags.has(.unterminated) {
            state.pos = recoverRegExpEnd(from: bodyStart, to: body.end)
            error(.unterminated_regular_expression_literal, at: state.tokenStart, state.pos - state.tokenStart)
        } else {
            state.pos = body.end + 1
            let flags = scanRegExpFlags(reportsErrors: reportsErrors)
            if reportsErrors {
                checkRegExp(bodyStart, body.end, flags, hasNamedGroups: body.hasNamedGroups)
            }
        }
        setValue(from: state.tokenStart, to: state.pos)
        state.token = .regularExpressionLiteral
        return state.token
    }

    /// Finds the closing slash. Nested classes do not count here, even in Unicode Sets mode: the
    /// specification ends the literal first and looks inside it second.
    private mutating func findRegExpEnd(from start: Int) -> (end: Int, hasNamedGroups: Bool) {
        var pos = start
        var isEscaped = false, isInClass = false, hasNamedGroups = false
        while true {
            if pos >= end || Char(byte(pos)).isLineBreak {
                state.flags |= .unterminated
                break
            }
            let char = Char(byte(pos))
            if isEscaped { isEscaped = false }
            else if char == "/", !isInClass { break }
            else if char == "[" { isInClass = true }
            else if char == "\\" { isEscaped = true }
            else if char == "]" { isInClass = false }
            else if char == "(", !isInClass, starts(at: pos + 1, with: "?<"),
                    Char(byte(pos + 3)) != "=", Char(byte(pos + 3)) != "!" { hasNamedGroups = true }
            pos += 1
        }
        return (pos, hasNamedGroups)
    }

    /// Guesses where an unterminated literal was meant to end: at the first unbalanced bracket.
    private func recoverRegExpEnd(from start: Int, to limit: Int) -> Int {
        var pos = start
        var isEscaped = false, isInQuantifier = false
        var classDepth = 0, groupDepth = 0
        scan: while pos < limit {
            let char = Char(byte(pos))
            if isEscaped { isEscaped = false }
            else if char == "\\" { isEscaped = true }
            else if char == "[" { classDepth += 1 }
            else if char == "]", classDepth != 0 { classDepth -= 1 }
            else if classDepth == 0 {
                if char == "{" { isInQuantifier = true }
                else if char == "}", isInQuantifier { isInQuantifier = false }
                else if !isInQuantifier {
                    if char == "(" { groupDepth += 1 }
                    else if char == ")", groupDepth != 0 { groupDepth -= 1 }
                    else if char == ")" || char == "]" || char == "}" { break scan }
                }
            }
            pos += 1
        }
        while pos > start {
            let last = decodeLast(before: address(pos), start: address(0))
            guard last.char.isWhiteSpaceLike || last.char == ";" else { break }
            pos -= last.size
        }
        return pos
    }

    private mutating func scanRegExpFlags(reportsErrors: Bool) -> RegExpFlags {
        var flags = RegExpFlags.none
        while state.pos < end {
            let current = decoded()
            if current.char == .invalid || !current.char.isIdentifierPart { break }
            if reportsErrors { addRegExpFlag(current, to: &flags) }
            state.pos += current.size
        }
        return flags
    }

    private mutating func addRegExpFlag(_ current: Decoded, to flags: inout RegExpFlags) {
        guard let flag = RegExpFlags(current.char) else {
            return error(.unknown_regular_expression_flag, at: state.pos, current.size)
        }
        if flags.has(flag) {
            error(.duplicate_regular_expression_flag, at: state.pos, current.size)
        } else if (flags | flag) & .anyUnicodeMode == .anyUnicodeMode {
            error(.the_Unicode_u_flag_and_the_Unicode_Sets_v_flag_cannot_be_set_simultaneously, at: state.pos, current.size)
        } else {
            flags |= flag
            if let first = flag.availableFrom, target < first {
                error(.this_regular_expression_flag_is_only_available_when_targeting_0_or_later,
                      at: state.pos, current.size, [first.name])
            }
        }
    }

    private mutating func checkRegExp(_ start: Int, _ bodyEnd: Int, _ flags: RegExpFlags, hasNamedGroups: Bool) {
        // Plain patterns have nothing to get wrong, so skip setting up the full check.
        if !hasNamedGroups, isPlainPattern(start, bodyEnd) { return }
        let saved = state
        let savedEnd = end
        state.pos = start
        end = bodyEnd
        var checker = RegExpChecker(flags: flags, end: bodyEnd, hasNamedGroups: hasNamedGroups)
        checker.run(&self)
        end = savedEnd
        state = saved
    }

    private func isPlainPattern(_ start: Int, _ end: Int) -> Bool {
        for pos in start..<end {
            let char = Char(byte(pos))
            if !(char.isWordCharacter || char == " " || char == "-" || char == "^" || char == "$" || char == "." || char == ",") { return false }
        }
        return true
    }
}
