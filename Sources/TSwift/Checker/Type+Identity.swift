/// What sets types apart. There are millions of them, so the number and the kind of one share a slot.
extension Type {
    /// Goes up as types are made, though not by one. Decides the order of types that are otherwise equal, which is asked so
    /// often that taking the kind out of it would show.
    @inline(__always) var id: Int { Int(slot: idAndKind) }
    @inline(__always) var kind: TypeKind { TypeKind(slot: idAndKind & (1 << Self.kindBits - 1)) }

    /// `number` is how many types there are with this one.
    @inline(__always)
    func set(number: Int, _ kind: TypeKind) {
        // Whether it fits is looked at after each file, as one more branch in `newType` shows.
        idAndKind = UInt32(truncatingIfNeeded: number) << Self.kindBits | kind.slot
    }

    /// More than ten times what a checker makes for VS Code.
    static var highestNumber: Int { 1 << (31 - kindBits) - 1 }
    private static var kindBits: UInt32 { 5 }
}
