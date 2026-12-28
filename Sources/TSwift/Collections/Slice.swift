/// A window on a run of slots in the heap, that can grow. It behaves like a slice in Go, without
/// reference counting: copies share their elements, and adding to one may use the room behind it.
///
/// Every run has a header slot before its first element. A record stores a list as one handle to
/// that header, which then holds the count. Zero means no list, and one means an empty list.
struct Slice<Element: SlotValue>: SlotValue, Sendable {
    private(set) var start: UInt32
    private var length: UInt32
    /// How many elements fit, and in the top bit whether `start` comes right after the header.
    private var room: UInt32

    private static var headerBit: UInt32 { 1 << 31 }
    private static var emptyList: UInt32 { 1 }

    @inline(__always)
    private init(start: UInt32, count: Int, room: UInt32) {
        self.start = start
        length = UInt32(truncatingIfNeeded: count)
        self.room = room
    }

    /// A window on elements that belong to something else. Adding to it copies them.
    @inline(__always)
    init(sharing start: UInt32, count: Int) { self.init(start: start, count: count, room: UInt32(truncatingIfNeeded: count)) }

    @inline(__always) static var none: Slice { Slice(start: 0, count: 0, room: 0) }
    /// A list that is there, but has nothing in it.
    @inline(__always) static var empty: Slice { Slice(start: emptyList, count: 0, room: 0) }

    @inline(__always) var count: Int { Int(length) }
    @inline(__always) var capacity: Int { Int(room & ~Self.headerBit) }
    @inline(__always) var isEmpty: Bool { length == 0 }
    @inline(__always) var isNone: Bool { start == 0 }
    @inline(__always) var exists: Bool { start != 0 }

    @inline(__always)
    subscript(_ index: Int) -> Element {
        get {
            assert(index >= 0 && index < count, "Index out of range")
            return Element(slot: Heap.load(start, index))
        }
        nonmutating set {
            assert(index >= 0 && index < count, "Index out of range")
            Heap.store(start, index, newValue.slot)
        }
    }

    // MARK: Making lists

    /// An empty list with room for this many.
    init(capacity: Int) {
        if capacity <= 0 { self = .empty; return }
        let header = CurrentArena.allocateShort(slots: capacity &+ 1)
        Heap.store(header, 0, 0)
        self.init(start: header &+ 1, count: 0, room: UInt32(truncatingIfNeeded: capacity) | Self.headerBit)
    }

    init(zeros count: Int) {
        self.init(capacity: count)
        length = UInt32(truncatingIfNeeded: Swift.max(count, 0))
        elements.update(repeating: 0)
    }

    init(_ elements: some Collection<Element>) {
        self.init(capacity: elements.count)
        for element in elements { append(element) }
    }

    static func of(_ a: Element) -> Slice { filled(1) { $0[0] = a } }
    static func of(_ a: Element, _ b: Element) -> Slice { filled(2) { $0[0] = a; $0[1] = b } }
    static func of(_ a: Element, _ b: Element, _ c: Element) -> Slice {
        filled(3) { $0[0] = a; $0[1] = b; $0[2] = c }
    }
    static func of(_ a: Element, _ b: Element, _ c: Element, _ d: Element) -> Slice {
        filled(4) { $0[0] = a; $0[1] = b; $0[2] = c; $0[3] = d }
    }

    @inline(__always)
    private static func filled(_ count: Int, _ fill: (Slice) -> Void) -> Slice {
        var slice = Slice(capacity: count)
        slice.length = UInt32(truncatingIfNeeded: count)
        fill(slice)
        return slice
    }

    // MARK: Adding

    @inline(__always)
    mutating func append(_ element: Element) {
        if _slowPath(count == capacity) { grow(by: 1) }
        Heap.store(start, count, element.slot)
        length &+= 1
    }

    mutating func append(contentsOf other: Slice) {
        if other.isEmpty { return }
        if count &+ other.count > capacity { grow(by: other.count) }
        let target = Heap.pointer(start) + count &* 4
        target.copyMemory(from: Heap.pointer(other.start), byteCount: other.count &* 4)
        length &+= other.length
    }

    mutating func append(contentsOf other: some Sequence<Element>) {
        for element in other { append(element) }
    }

    @inline(never)
    private mutating func grow(by extra: Int) {
        var grown = Slice(capacity: Swift.max(count &+ extra, count &* 2, 4))
        Heap.pointer(grown.start).copyMemory(from: Heap.pointer(start), byteCount: count &* 4)
        grown.length = length
        self = grown
    }

    // MARK: Parts, which share their elements with the whole

    @inline(__always)
    func slice(_ from: Int, _ to: Int) -> Slice {
        assert(from >= 0 && from <= to && to <= capacity, "Range out of bounds")
        if from == 0 { return Slice(start: start, count: to, room: room) }
        // Past the header. An empty rest still counts as a list, wherever it starts.
        return Slice(start: start &+ UInt32(truncatingIfNeeded: from), count: to &- from,
                     room: UInt32(truncatingIfNeeded: capacity &- from))
    }
    @inline(__always) func prefix(_ count: Int) -> Slice { slice(0, count) }
    @inline(__always) func dropFirst(_ count: Int) -> Slice { slice(count, self.count) }
    @inline(__always) mutating func removeLast(_ n: Int = 1) { self = prefix(count &- n) }
    /// No elements, but the same room.
    @inline(__always) var emptied: Slice { slice(0, 0) }
    /// The same elements, with no room to grow into what comes after them.
    @inline(__always)
    func clipped() -> Slice { Slice(start: start, count: count, room: length | room & Self.headerBit) }
    @inline(__always) func clipped(_ from: Int, _ to: Int) -> Slice { slice(from, to).clipped() }

    /// The elements as raw slots.
    @inline(__always) var elements: UnsafeMutableBufferPointer<UInt32> {
        UnsafeMutableBufferPointer(start: Heap.pointer(start).assumingMemoryBound(to: UInt32.self), count: count)
    }

    // MARK: Lists in records

    @inline(__always)
    init(slot: UInt32) {
        let count = Heap.load(slot, 0)
        self.init(start: count == 0 ? slot : slot &+ 1, count: Int(count), room: count | Self.headerBit)
    }

    /// A handle to this list. What it refers to keeps its count, even if this grows later.
    var slot: UInt32 {
        if isEmpty { return isNone ? 0 : Self.emptyList }
        if room & Self.headerBit != 0 {
            let header = start &- 1
            let recorded = Heap.load(header, 0)
            if recorded == length { return header }
            if recorded == 0 {
                Heap.store(header, 0, length)
                return header
            }
        }
        return copied().slot
    }

    func copied() -> Slice {
        if isEmpty { return isNone ? .none : .empty }
        var copy = Slice(capacity: count)
        Heap.pointer(copy.start).copyMemory(from: Heap.pointer(start), byteCount: count &* 4)
        copy.length = length
        return copy
    }
}

extension Slice: RandomAccessCollection {
    @inline(__always) var startIndex: Int { 0 }
    @inline(__always) var endIndex: Int { count }

    struct Iterator: IteratorProtocol {
        fileprivate var cursor: UInt
        fileprivate let end: UInt
        @inline(__always) mutating func next() -> Element? {
            if cursor == end { return nil }
            defer { cursor &+= 4 }
            return Element(slot: UnsafeRawPointer(bitPattern: cursor).unsafelyUnwrapped.load(as: UInt32.self))
        }
    }

    @inline(__always)
    func makeIterator() -> Iterator {
        let start = UInt(bitPattern: Heap.pointer(start))
        return Iterator(cursor: start, end: start &+ UInt(length) &<< 2)
    }
}
