/// A list that belongs to one record and grows and shrinks where it is.
///
/// A record keeps a `Slice` as one handle, which has no place for the room behind it. Adding to a slice in a
/// record therefore copies it every time. That is fine for lists that are filled once, but not for stacks, or for
/// lists that grow to thousands. This keeps the room too. Copies of it are the same list.
struct OwnedList<Element: SlotValue>: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }

    @inline(__always) private var start: UInt32 { Heap.load(raw, 0) }
    @inline(__always) var count: Int { Int(Heap.load(raw, 1)) }
    @inline(__always) private var room: Int { Int(Heap.load(raw, 2)) }

    /// The elements, for as long as nothing is added or removed.
    @inline(__always) var elements: Slice<Element> { Slice(sharing: start, count: count) }

    @inline(__always)
    mutating func append(_ element: Element) {
        let count = count
        if _slowPath(count == room) { grow() }
        Heap.store(start, count, element.slot)
        Heap.store(raw, 1, UInt32(truncatingIfNeeded: count &+ 1))
    }

    @inline(__always)
    func removeLast() {
        assert(count > 0, "Nothing to remove")
        Heap.store(raw, 1, UInt32(truncatingIfNeeded: count &- 1))
    }

    /// Keeps the room.
    func removeAll() { if count > 0 { Heap.store(raw, 1, 0) } }

    @inline(never)
    private mutating func grow() {
        if raw == 0 { raw = CurrentArena.allocateZeroed(slots: 3) }
        let larger = max(room * 2, 4)
        let grown = CurrentArena.allocate(slots: larger)
        Heap.pointer(grown).copyMemory(from: Heap.pointer(start), byteCount: count &* 4)
        Heap.store(raw, 0, grown)
        Heap.store(raw, 2, UInt32(truncatingIfNeeded: larger))
    }
}
