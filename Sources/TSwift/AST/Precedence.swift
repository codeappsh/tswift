/// How tightly a binary operator binds. Higher binds tighter; `none` is not a binary operator.
struct Precedence: Comparable {
    let level: Int8
    static let none = Precedence(level: -1)
    static let lowest = Precedence(level: 0)
    /// `??`, which shares its level with `||`.
    static let logicalOr = Precedence(level: 5)
    static let relational = Precedence(level: 11)
    static let exponentiation = Precedence(level: 15)

    @inline(__always) static func < (a: Self, b: Self) -> Bool { a.level < b.level }

    @inline(__always)
    init(level: Int8) { self.level = level }

    @inline(__always)
    init(operator kind: Kind) {
        level = switch kind {
        case .questionQuestionToken, .barBarToken: 5
        case .ampersandAmpersandToken: 6
        case .barToken: 7
        case .caretToken: 8
        case .ampersandToken: 9
        case .equalsEqualsToken, .exclamationEqualsToken, .equalsEqualsEqualsToken, .exclamationEqualsEqualsToken: 10
        case .lessThanToken, .greaterThanToken, .lessThanEqualsToken, .greaterThanEqualsToken,
             .instanceOfKeyword, .inKeyword, .asKeyword, .satisfiesKeyword: 11
        case .lessThanLessThanToken, .greaterThanGreaterThanToken, .greaterThanGreaterThanGreaterThanToken: 12
        case .plusToken, .minusToken: 13
        case .asteriskToken, .slashToken, .percentToken: 14
        case .asteriskAsteriskToken: 15
        default: -1
        }
    }
}
