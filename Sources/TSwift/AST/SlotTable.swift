/// Where nodes of each kind keep the fields that different kinds have in different places.
///
/// A `switch` over the kind becomes a jump that the processor often guesses wrong, as code goes from one kind of
/// node to the next. The table has a page of the heap to itself, whose address is a constant, so a look into it
/// takes one load. The `switch`es only fill it.
enum SlotTable {
    /// At least the number of kinds.
    private static let stride: UInt = 352
    private static let start = Heap.base + 2 * Heap.pageBytes
    static let end = 4 * Heap.pageBytes

    @inline(__always)
    static func slot(_ column: UInt, _ kind: Kind) -> Int {
        let address = start &+ column &* stride &+ UInt(kind.raw)
        return Int(UnsafePointer<UInt8>(bitPattern: address).unsafelyUnwrapped.pointee)
    }

    /// Called once, before anything else uses the heap.
    static func write() {
        precondition(Kind.count <= stride && UInt(Node.slotColumns.count) * stride <= Heap.base + end - start,
                     "The slot table is out of room")
        for (column, slot) in Node.slotColumns.enumerated() {
            let row = UnsafeMutablePointer<UInt8>(bitPattern: start + UInt(column) * stride)!
            for kind in 0..<Kind.count { row[kind] = UInt8(slot(Kind(raw: UInt16(kind)))) }
        }
    }
}
