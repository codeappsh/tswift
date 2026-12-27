extension Kind {
    @inline(__always) var isKeyword: Bool { isBetween(.firstKeyword, .lastKeyword) }
    @inline(__always) var isReservedWord: Bool { isBetween(.firstReservedWord, .lastReservedWord) }
    @inline(__always) var isAssignmentOperator: Bool { isBetween(.firstAssignment, .lastAssignment) }
    @inline(__always) var isPunctuation: Bool { isBetween(.firstPunctuation, .lastPunctuation) }
    /// Identifiers and every keyword come last among the tokens.
    @inline(__always) var isIdentifierOrKeyword: Bool { self >= .identifier }

    @inline(__always) var isModifier: Bool {
        switch self {
        case .abstractKeyword, .accessorKeyword, .asyncKeyword, .constKeyword, .declareKeyword, .defaultKeyword,
             .exportKeyword, .inKeyword, .publicKeyword, .privateKeyword, .protectedKeyword, .readonlyKeyword,
             .staticKeyword, .outKeyword, .overrideKeyword: true
        default: false
        }
    }

    /// Modifiers that can only start a class member.
    @inline(__always) var isClassMemberModifier: Bool {
        switch self {
        case .publicKeyword, .privateKeyword, .protectedKeyword, .readonlyKeyword, .overrideKeyword,
             .staticKeyword, .accessorKeyword: true
        default: false
        }
    }

    /// How the token is written, for tokens that are always written the same way.
    var text: String {
        if isKeyword { return WellKnown.keywords.first { $0.1 == self }?.0.description ?? "" }
        return Self.punctuation.first { $0.1 == self }?.0 ?? ""
    }

    private static let punctuation: [(String, Kind)] = [
        ("{", .openBraceToken), ("}", .closeBraceToken), ("(", .openParenToken), (")", .closeParenToken),
        ("[", .openBracketToken), ("]", .closeBracketToken), (".", .dotToken), ("...", .dotDotDotToken),
        (";", .semicolonToken), (",", .commaToken), ("<", .lessThanToken), (">", .greaterThanToken),
        ("<=", .lessThanEqualsToken), (">=", .greaterThanEqualsToken), ("==", .equalsEqualsToken),
        ("!=", .exclamationEqualsToken), ("===", .equalsEqualsEqualsToken), ("!==", .exclamationEqualsEqualsToken),
        ("=>", .equalsGreaterThanToken), ("+", .plusToken), ("-", .minusToken), ("**", .asteriskAsteriskToken),
        ("*", .asteriskToken), ("/", .slashToken), ("%", .percentToken), ("++", .plusPlusToken),
        ("--", .minusMinusToken), ("<<", .lessThanLessThanToken), ("</", .lessThanSlashToken),
        (">>", .greaterThanGreaterThanToken), (">>>", .greaterThanGreaterThanGreaterThanToken),
        ("&", .ampersandToken), ("|", .barToken), ("^", .caretToken), ("!", .exclamationToken), ("~", .tildeToken),
        ("&&", .ampersandAmpersandToken), ("||", .barBarToken), ("?", .questionToken), ("??", .questionQuestionToken),
        ("?.", .questionDotToken), (":", .colonToken), ("=", .equalsToken), ("+=", .plusEqualsToken),
        ("-=", .minusEqualsToken), ("*=", .asteriskEqualsToken), ("**=", .asteriskAsteriskEqualsToken),
        ("/=", .slashEqualsToken), ("%=", .percentEqualsToken), ("<<=", .lessThanLessThanEqualsToken),
        (">>=", .greaterThanGreaterThanEqualsToken), (">>>=", .greaterThanGreaterThanGreaterThanEqualsToken),
        ("&=", .ampersandEqualsToken), ("|=", .barEqualsToken), ("^=", .caretEqualsToken),
        ("||=", .barBarEqualsToken), ("&&=", .ampersandAmpersandEqualsToken), ("??=", .questionQuestionEqualsToken),
        ("@", .atToken), ("#", .hashToken), ("`", .backtickToken),
    ]
}
