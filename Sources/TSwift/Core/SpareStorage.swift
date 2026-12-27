/// Memory inside an arena that a map moved out of when it grew, for whatever comes next.
///
/// Growing by doubling leaves as much behind as a map takes in the end. A tenth of all memory was like that on
/// large projects. Small pieces wait for the next map that grows to the same size. An arena goes on in large ones
/// as if they were new chunks.
struct SpareStorage {
    private static let largeSlots = 1024
    /// The first piece of every small size, by `sizeClass`. The first slot of a piece leads to the next.
    private var small = [UInt32](repeating: 0, count: 20)
    private var large: [Chunk] = []

    /// Maps ask for powers of two and three times those. Nothing for other sizes, which are rare.
    @inline(__always)
    private static func sizeClass(_ slots: Int) -> Int? {
        let zeros = slots.trailingZeroBitCount
        let odd = slots >> zeros
        if odd == 1 { return zeros * 2 }
        return odd == 3 ? zeros * 2 + 1 : nil
    }

    mutating func add(_ handle: UInt32, slots: Int) {
        if slots >= Self.largeSlots {
            let start = Heap.base + UInt(handle) << 2
            large.append(Chunk(start: start, end: start + UInt(slots) << 2))
        } else if let size = Self.sizeClass(slots) {
            Heap.store(handle, 0, small[size])
            small[size] = handle
        }
    }

    /// A piece of exactly this size with undefined contents, or 0.
    mutating func take(slots: Int) -> UInt32 {
        guard slots < Self.largeSlots, let size = Self.sizeClass(slots) else { return 0 }
        let handle = small[size]
        if handle != 0 { small[size] = Heap.load(handle, 0) }
        return handle
    }

    mutating func takeLarge(atLeast bytes: UInt) -> Chunk? {
        guard let index = large.lastIndex(where: { $0.bytes >= bytes }) else { return nil }
        return large.remove(at: index)
    }
}
