/// A set of bits with the operators the Go code uses, all inlined.
protocol FlagSet: Hashable, Sendable, SlotValue {
    associatedtype Raw: FixedWidthInteger & UnsignedInteger & Sendable
    var raw: Raw { get set }
    init(raw: Raw)
}

extension FlagSet {
    @inline(__always) static func | (a: Self, b: Self) -> Self { Self(raw: a.raw | b.raw) }
    @inline(__always) static func & (a: Self, b: Self) -> Self { Self(raw: a.raw & b.raw) }
    @inline(__always) static func ^ (a: Self, b: Self) -> Self { Self(raw: a.raw ^ b.raw) }
    @inline(__always) static prefix func ~ (a: Self) -> Self { Self(raw: ~a.raw) }
    @inline(__always) static func |= (a: inout Self, b: Self) { a.raw |= b.raw }
    @inline(__always) static func &= (a: inout Self, b: Self) { a.raw &= b.raw }
    @inline(__always) static func == (a: Self, b: Self) -> Bool { a.raw == b.raw }
    @inline(__always) static func bit(_ index: Int) -> Self { Self(raw: 1 << Raw(truncatingIfNeeded: index)) }
    /// True if any of the given bits are set.
    @inline(__always) func has(_ other: Self) -> Bool { raw & other.raw != 0 }
    @inline(__always) var isEmpty: Bool { raw == 0 }
}
