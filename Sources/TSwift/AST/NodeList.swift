/// A list of nodes: `[start][end][count][flags][nodes...]`, stored in one piece.
struct NodeList: Hashable, Sendable, Sequence {
    var raw: UInt32

    static let none = NodeList(raw: 0)
    static let headerSlots = 4
    /// Marks a list the parser made up because the source had none.
    static let missingBit: UInt32 = 1 << 31

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }
    @inline(__always) var count: Int { Int(Heap.load(raw, 2)) }
    @inline(__always) var isEmpty: Bool { count == 0 }
    @inline(__always) var isMissing: Bool { Heap.load(raw, 3) & Self.missingBit != 0 }
    @inline(__always) var flags: UInt32 { Heap.load(raw, 3) }
    @inline(__always) var modifierFlags: ModifierFlags { ModifierFlags(raw: Heap.load(raw, 3) & ~Self.missingBit) }

    @inline(__always) var pos: Int {
        get { Int(Int32(bitPattern: Heap.load(raw, 0))) }
        nonmutating set { Heap.store(raw, 0, UInt32(truncatingIfNeeded: newValue)) }
    }
    @inline(__always) var end: Int {
        get { Int(Int32(bitPattern: Heap.load(raw, 1))) }
        nonmutating set { Heap.store(raw, 1, UInt32(truncatingIfNeeded: newValue)) }
    }

    @inline(__always) subscript(_ index: Int) -> Node {
        get { Node(raw: Heap.load(raw, Self.headerSlots &+ index)) }
        nonmutating set { Heap.store(raw, Self.headerSlots &+ index, newValue.raw) }
    }

    var first: Node { isEmpty ? .none : self[0] }
    var last: Node { isEmpty ? .none : self[count - 1] }
    var hasTrailingComma: Bool { !isEmpty && last.end < end }

    struct Iterator: IteratorProtocol {
        var cursor: UInt
        let end: UInt
        @inline(__always) mutating func next() -> Node? {
            if cursor == end { return nil }
            defer { cursor &+= 4 }
            return Node(raw: UnsafeRawPointer(bitPattern: cursor).unsafelyUnwrapped.load(as: UInt32.self))
        }
    }

    @inline(__always) func makeIterator() -> Iterator {
        let start = UInt(bitPattern: Heap.pointer(raw)) &+ UInt(Self.headerSlots * 4)
        return Iterator(cursor: start, end: start &+ UInt(count) &* 4)
    }
}
