/// Nodes of the lists being parsed right now. Lists nest, so one growing stack serves them all and
/// each finished list is copied to the arena in one piece.
struct NodeStack: ~Copyable {
    private(set) var base: UnsafeMutablePointer<Node>
    private var capacity = 1024
    var count = 0

    init() { base = .allocate(capacity: capacity) }
    deinit { base.deallocate() }

    @inline(__always)
    mutating func push(_ node: Node) {
        if _slowPath(count == capacity) { grow() }
        base[count] = node
        count &+= 1
    }

    @inline(never)
    private mutating func grow() {
        let larger = UnsafeMutablePointer<Node>.allocate(capacity: capacity * 2)
        larger.moveInitialize(from: base, count: count)
        base.deallocate()
        base = larger
        capacity *= 2
    }
}
