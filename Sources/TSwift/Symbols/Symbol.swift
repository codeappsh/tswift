/// Something a program declares: a variable, a type, a member. All declarations that merge share one.
///
/// Slots: flags, check flags, name, declarations (two), value declaration, parent, members, exports,
/// export symbol.
struct Symbol: Hashable, Sendable {
    var raw: UInt32

    static let none = Symbol(raw: 0)
    static let slotCount = 10
    static let declarationSlot: UInt32 = 3

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }

    static func make(_ flags: SymbolFlags, _ name: Text, in arena: inout Arena) -> Symbol {
        let address = arena.allocate(slotCount &* 4)
        let slots = UnsafeMutableRawPointer(bitPattern: address).unsafelyUnwrapped
        slots.storeBytes(of: SIMD4(flags.raw, 0, name.raw, 0), as: SIMD4<UInt32>.self)
        slots.storeBytes(of: .zero, toByteOffset: 16, as: SIMD4<UInt32>.self)
        slots.storeBytes(of: 0, toByteOffset: 32, as: UInt64.self)
        return Symbol(raw: Heap.handle(address))
    }

    @inline(__always) private func slot(_ index: Int) -> UInt32 { Heap.load(raw, index) }
    @inline(__always) private func set(_ index: Int, _ value: UInt32) { Heap.store(raw, index, value) }

    @inline(__always) var flags: SymbolFlags {
        get { SymbolFlags(raw: slot(0)) }
        nonmutating set { set(0, newValue.raw) }
    }
    @inline(__always) var checkFlags: CheckFlags {
        get { CheckFlags(raw: slot(1)) }
        nonmutating set { set(1, newValue.raw) }
    }
    @inline(__always) var name: Text {
        get { Text(raw: slot(2)) }
        nonmutating set { set(2, newValue.raw) }
    }
    @inline(__always) var declarations: Declarations {
        get { Declarations(storage: slot(3), count: Int(slot(4))) }
        nonmutating set { set(3, newValue.storage); set(4, UInt32(truncatingIfNeeded: newValue.count)) }
    }
    @inline(__always) var valueDeclaration: Node {
        get { Node(raw: slot(5)) }
        nonmutating set { set(5, newValue.raw) }
    }
    @inline(__always) var parent: Symbol {
        get { Symbol(raw: slot(6)) }
        nonmutating set { set(6, newValue.raw) }
    }
    @inline(__always) var members: SymbolTable {
        get { SymbolTable(raw: slot(7)) }
        nonmutating set { set(7, newValue.raw) }
    }
    @inline(__always) var exports: SymbolTable {
        get { SymbolTable(raw: slot(8)) }
        nonmutating set { set(8, newValue.raw) }
    }
    /// For the local side of an exported declaration, the symbol other files see.
    @inline(__always) var exportSymbol: Symbol {
        get { Symbol(raw: slot(9)) }
        nonmutating set { set(9, newValue.raw) }
    }
}

/// The declarations of a symbol. Nearly all symbols have one, which takes no extra memory.
struct Declarations: Sequence {
    /// The only declaration, or the handle of an array of them.
    fileprivate(set) var storage: UInt32
    fileprivate(set) var count: Int

    @inline(__always) init(storage: UInt32, count: Int) { (self.storage, self.count) = (storage, count) }

    /// The array gets the room that `append` counts on.
    init(copying nodes: Slice<Node>) {
        (storage, count) = (nodes.isEmpty ? 0 : nodes[0].raw, nodes.count)
        if count < 2 { return }
        var capacity = 4
        while capacity < count { capacity *= 2 }
        storage = CurrentArena.allocate(slots: capacity)
        for index in 0..<count { Heap.store(storage, index, nodes[index].raw) }
    }

    @inline(__always) var isEmpty: Bool { count == 0 }
    @inline(__always) var first: Node { self[0] }

    @inline(__always) subscript(_ index: Int) -> Node {
        Node(raw: count <= 1 ? storage : Heap.load(storage, index))
    }

    func contains(_ node: Node) -> Bool {
        for index in 0..<count where self[index] == node { return true }
        return false
    }

    @inline(__always)
    mutating func append(_ node: Node, in arena: inout Arena) {
        if count == 0 { storage = node.raw } else { appendMore(node, in: &arena) }
        count &+= 1
    }

    /// The array has room for four, then doubles whenever it is full.
    private mutating func appendMore(_ node: Node, in arena: inout Arena) {
        if count == 1 || (count >= 4 && count & (count - 1) == 0) {
            let grown = Heap.handle(arena.allocate(Swift.max(4, count * 2) * 4))
            for index in 0..<count { Heap.store(grown, index, self[index].raw) }
            storage = grown
        }
        Heap.store(storage, count, node.raw)
    }

    struct Iterator: IteratorProtocol {
        let list: Declarations
        var index = 0
        @inline(__always) mutating func next() -> Node? {
            if index == list.count { return nil }
            defer { index &+= 1 }
            return list[index]
        }
    }
    @inline(__always) func makeIterator() -> Iterator { Iterator(list: self) }
}
