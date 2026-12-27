/// Creates nodes in one file's arena. Children get their parent set as the parent is made.
struct NodeFactory: ~Copyable {
    var arena: Arena
    var nodeCount = 0
    var textCount = 0

    init(expectedBytes: Int) { arena = Arena(expectedBytes: expectedBytes) }

    @inline(__always)
    mutating func allocate(_ kind: Kind, slots: Int, packed: UInt16) -> Node {
        let address = arena.allocate(slots &* 4)
        let header = UnsafeMutableRawPointer(bitPattern: address).unsafelyUnwrapped
        header.storeBytes(of: UInt64(kind.raw) | UInt64(packed) << 16, as: UInt64.self)
        header.storeBytes(of: .max, toByteOffset: 8, as: UInt64.self)
        header.storeBytes(of: 0, toByteOffset: 16, as: UInt32.self)
        nodeCount &+= 1
        return Node(raw: Heap.handle(address))
    }

    @inline(__always)
    mutating func makeList(_ nodes: UnsafePointer<Node>, _ count: Int, pos: Int, end: Int, flags: UInt32 = 0) -> NodeList {
        let address = arena.allocate((NodeList.headerSlots &+ count) &* 4)
        let slots = UnsafeMutablePointer<UInt32>(bitPattern: address).unsafelyUnwrapped
        slots[0] = UInt32(truncatingIfNeeded: pos)
        slots[1] = UInt32(truncatingIfNeeded: end)
        slots[2] = UInt32(truncatingIfNeeded: count)
        slots[3] = flags
        for index in 0..<count { slots[NodeList.headerSlots &+ index] = nodes[index].raw }
        return NodeList(raw: Heap.handle(address))
    }

    mutating func makeList(_ nodes: [Node], pos: Int = -1, end: Int = -1, flags: UInt32 = 0) -> NodeList {
        nodes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return makeEmptyList(pos: pos, end: end, flags: flags) }
            return makeList(base, buffer.count, pos: pos, end: end, flags: flags)
        }
    }

    mutating func makeEmptyList(pos: Int, end: Int, flags: UInt32 = 0) -> NodeList {
        var unused = Node.none
        return makeList(&unused, 0, pos: pos, end: end, flags: flags)
    }

    mutating func makeModifierList(_ nodes: [Node], pos: Int = -1, end: Int = -1) -> NodeList {
        let flags = nodes.reduce(ModifierFlags.none) { $0 | ModifierFlags(modifier: $1.kind) }
        return makeList(nodes, pos: pos, end: end, flags: flags.raw)
    }
}
