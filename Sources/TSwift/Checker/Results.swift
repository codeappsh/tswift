import Darwin

/// What one checker found out about nodes and symbols.
///
/// Trees and symbols are shared by all checkers, so results cannot go into them. Instead every
/// checker reserves a region as large as the heap, and keeps the results for a node or symbol at the
/// same offset the node has in the heap. Finding them takes one addition where a hash table would
/// take a search: measured on 4 million nodes, filling was 7 times and reading 5 times as fast.
/// The system adds memory page by page, only where something is written.
struct Results: ~Copyable {
    private let base: UInt

    init() {
        let region = mmap(nil, Int(Heap.reservedBytes), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(region != MAP_FAILED, "TSwift could not reserve memory for a checker")
        base = UInt(bitPattern: region)
    }

    deinit { munmap(UnsafeMutableRawPointer(bitPattern: base), Int(Heap.reservedBytes)) }

    @inline(__always) subscript(_ node: Node) -> NodeResults { NodeResults(start: base &+ UInt(node.raw) << 2) }
    @inline(__always) subscript(_ symbol: Symbol) -> SymbolResults { SymbolResults(start: base &+ UInt(symbol.raw) << 2) }

    @inline(__always)
    static func load(_ start: UInt, _ slot: Int) -> UInt32 {
        UnsafeRawPointer(bitPattern: start).unsafelyUnwrapped.load(fromByteOffset: slot << 2, as: UInt32.self)
    }

    @inline(__always)
    static func store(_ start: UInt, _ slot: Int, _ value: UInt32) {
        UnsafeMutableRawPointer(bitPattern: start).unsafelyUnwrapped.storeBytes(of: value, toByteOffset: slot << 2, as: UInt32.self)
    }
}
