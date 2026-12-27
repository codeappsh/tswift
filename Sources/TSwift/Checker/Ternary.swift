/// The outcome of comparing two types. `&` picks the lesser and `|` the greater of two, in the order
/// false, unknown, maybe, true.
///
/// Maybe is the result of a relation that depends on itself, and unknown that of a variance that does.
struct Ternary: Hashable, Sendable {
    var raw: Int8

    static let `false` = Ternary(raw: 0)
    static let unknown = Ternary(raw: 1)
    static let maybe = Ternary(raw: 3)
    static let `true` = Ternary(raw: -1)

    @inline(__always) static func & (a: Ternary, b: Ternary) -> Ternary { Ternary(raw: a.raw & b.raw) }
    @inline(__always) static func | (a: Ternary, b: Ternary) -> Ternary { Ternary(raw: a.raw | b.raw) }
    @inline(__always) static func &= (a: inout Ternary, b: Ternary) { a.raw &= b.raw }
    @inline(__always) static func |= (a: inout Ternary, b: Ternary) { a.raw |= b.raw }

    @inline(__always) var isEmpty: Bool { raw == 0 }
}
