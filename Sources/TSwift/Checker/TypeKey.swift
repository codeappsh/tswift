/// A hash of the types, symbols and flags that together decide a type.
struct TypeKey: Hashable, Sendable {
    var value: UInt64 = 0xa076_1d64_78bd_642f

    static let none = TypeKey(value: 0)
    var isNone: Bool { value == 0 }

    @inline(__always) var low: UInt32 { UInt32(truncatingIfNeeded: value) }
    @inline(__always) var high: UInt32 { UInt32(truncatingIfNeeded: value >> 32) }

    @inline(__always)
    mutating func add(_ slot: UInt32) {
        value = TextHash.mix(value ^ UInt64(slot), 0xe703_7ed1_a0b4_28db)
    }

    @inline(__always) mutating func add(_ part: some SlotValue) { add(part.slot) }

    @inline(__always) mutating func add(_ part: some SlotValue & MapKey) { add(part.slot) }

    /// Long texts are not interned, so only their contents say whether they are the same.
    @inline(__always) mutating func add(_ text: Text) { add(text.raw & 1 == 0 ? text.raw : text.hash) }

    /// For two types and a few flags.
    init(_ first: Type, _ second: Type, _ flags: UInt64) {
        value = TextHash.mix(value ^ (UInt64(first.raw) << 32 | UInt64(second.raw)), 0xe703_7ed1_a0b4_28db ^ flags)
    }

    init(of name: StaticString) { self.init(); add(Text(name.description)) }
    init(value: UInt64 = 0xa076_1d64_78bd_642f) { self.value = value }

    mutating func add(_ part: some MapKey) {
        let bits = part.keyBits
        add(UInt32(truncatingIfNeeded: bits))
        add(UInt32(truncatingIfNeeded: bits >> 32))
    }

    mutating func add(_ part: LiteralValue) {
        let slots = part.slots
        add(slots.kind)
        add(slots.first)
        add(slots.second)
    }

    @inline(__always)
    mutating func add<Element: SlotValue>(_ list: Slice<Element>) {
        add(list.count.slot)
        for element in list { add(element.slot) }
    }
}
