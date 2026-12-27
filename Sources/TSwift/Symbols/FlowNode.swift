/// A point in the control flow of a function, linked to the points that can come right before it.
///
/// Slots: flags, syntax node, antecedent. Labels have a list of antecedents in place of one, and
/// keep the end of that list where others keep the syntax node. Two kinds have more:
/// switch clauses `[clause start][clause end]`, and reduced labels `[antecedents]`.
struct FlowNode: Hashable, Sendable {
    var raw: UInt32

    static let none = FlowNode(raw: 0)

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }

    @inline(__always)
    static func make(_ flags: FlowFlags, _ node: Node = .none, _ antecedent: FlowNode = .none, extraSlots: Int = 0,
                     in arena: inout Arena) -> FlowNode {
        let handle = Heap.handle(arena.allocate((3 &+ extraSlots) &* 4))
        Heap.store(handle, 0, flags.raw)
        Heap.store(handle, 1, node.raw)
        Heap.store(handle, 2, antecedent.raw)
        return FlowNode(raw: handle)
    }

    @inline(__always) var flags: FlowFlags {
        get { FlowFlags(raw: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.raw) }
    }
    @inline(__always) var node: Node {
        get { Node(raw: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.raw) }
    }
    @inline(__always) var antecedent: FlowNode { FlowNode(raw: Heap.load(raw, 2)) }
    @inline(__always) var isUnreachable: Bool { flags.has(.unreachable) }

    /// Notes one more use as an antecedent: first `referenced`, then `shared`.
    @inline(__always) func markReferenced() {
        let flags = flags
        self.flags = flags | (flags.has(.referenced) ? .shared : .referenced)
    }

    // MARK: Labels

    @inline(__always) var antecedents: FlowList {
        get { FlowList(raw: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.raw) }
    }
    @inline(__always) private var lastAntecedent: FlowList {
        get { FlowList(raw: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.raw) }
    }

    /// Adds a way to reach this label, unless it is unreachable or already there.
    func add(_ flow: FlowNode, in arena: inout Arena) {
        let flags = flow.flags
        if flags.has(.unreachable) { return }
        // Something never referenced cannot be in the list, which spares long lists a search.
        if flags.has(.referenced), antecedents.contains(flow) { return }
        let item = FlowList.make(flow, .none, in: &arena)
        if antecedents.isNone { antecedents = item } else { lastAntecedent.next = item }
        lastAntecedent = item
        flow.markReferenced()
    }

    // MARK: Switch clauses (`node` is the switch statement) and reduced labels (`target` is the label)

    @inline(__always) var clauses: Range<Int> { Int(Heap.load(raw, 3))..<Int(Heap.load(raw, 4)) }

    func setClauses(_ range: Range<Int>) {
        Heap.store(raw, 3, UInt32(range.lowerBound))
        Heap.store(raw, 4, UInt32(range.upperBound))
    }

    @inline(__always) var target: FlowNode {
        get { FlowNode(raw: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.raw) }
    }
    @inline(__always) var reducedAntecedents: FlowList {
        get { FlowList(raw: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.raw) }
    }
}

/// A linked list of flow nodes: `[flow][next]`.
struct FlowList: Hashable, Sendable, Sequence {
    var raw: UInt32

    static let none = FlowList(raw: 0)

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }
    @inline(__always) var flow: FlowNode { FlowNode(raw: Heap.load(raw, 0)) }
    @inline(__always) var next: FlowList {
        get { FlowList(raw: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.raw) }
    }

    static func make(_ flow: FlowNode, _ next: FlowList, in arena: inout Arena) -> FlowList {
        let handle = Heap.handle(arena.allocate(8))
        Heap.store(handle, 0, flow.raw)
        Heap.store(handle, 1, next.raw)
        return FlowList(raw: handle)
    }

    func contains(_ flow: FlowNode) -> Bool {
        var list = self
        while list.exists {
            if list.flow == flow { return true }
            list = list.next
        }
        return false
    }

    /// A list of these items, then `tail`. Shares the tail.
    func followed(by tail: FlowList, in arena: inout Arena) -> FlowList {
        if isNone { return tail }
        return .make(flow, next.followed(by: tail, in: &arena), in: &arena)
    }

    struct Iterator: IteratorProtocol {
        var list: FlowList
        mutating func next() -> FlowNode? {
            if list.isNone { return nil }
            defer { list = list.next }
            return list.flow
        }
    }
    func makeIterator() -> Iterator { Iterator(list: self) }
}
