/// Lets small values be in the lists and maps of the checker.
extension Kind: SlotValue {
    @inline(__always) init(slot: UInt32) { self = unsafeBitCast(UInt16(truncatingIfNeeded: slot), to: Kind.self) }
    @inline(__always) var slot: UInt32 { UInt32(unsafeBitCast(self, to: UInt16.self)) }
}

extension Ternary: SlotValue {
    @inline(__always) init(slot: UInt32) { raw = Int8(truncatingIfNeeded: slot) }
    @inline(__always) var slot: UInt32 { UInt32(UInt8(bitPattern: raw)) }
}
