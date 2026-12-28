/// A bump allocator over heap chunks. Everything a file owns is freed at once, with its chunks.
///
/// Files share chunks end to end: an arena starts in what the one before it left over. Giving every
/// file its own pages doubled the memory, because the average file fills less than one.
struct Arena: ~Copyable {
    private var start: UInt
    private var cursor: UInt
    private var limit: UInt
    private var full: [Chunk] = []
    /// What maps left behind. Nothing until the first one does.
    private var spare: SpareStorage?
    /// Whether this goes on in spare storage, which is part of a chunk that is known already.
    private var isInSpare = false

    init(in chunk: Chunk = .none) {
        start = chunk.start
        cursor = chunk.start
        limit = chunk.end
    }

    /// Returns the address of `bytes` fresh bytes, 4-byte aligned. The contents are undefined.
    @inline(__always)
    mutating func allocate(_ bytes: Int) -> UInt {
        let start = cursor
        let end = start &+ UInt(bitPattern: bytes)
        if _slowPath(end > limit) { return allocateFromNewChunk(UInt(bitPattern: bytes)) }
        cursor = end
        return start
    }

    @inline(__always)
    mutating func allocate8(_ bytes: Int) -> UInt {
        let start = allocate(bytes &+ 4)
        return (start &+ 7) & ~7
    }

    @inline(never)
    private mutating func allocateFromNewChunk(_ bytes: UInt) -> UInt {
        if limit > start, !isInSpare { full.append(Chunk(start: start, end: limit)) }
        let reused = spare?.takeLarge(atLeast: bytes)
        isInSpare = reused != nil
        let chunk = reused ?? ChunkPool.shared.take(atLeast: bytes)
        start = chunk.start
        cursor = chunk.start &+ bytes
        limit = chunk.end
        return chunk.start
    }

    /// Takes back the last thing that was allocated. Does nothing if something else came after it.
    @inline(__always)
    mutating func giveBack(from first: UInt, to end: UInt) {
        if end == cursor && first >= start { cursor = first }
    }

    // MARK: Storage of maps

    /// Like `allocate`, but looks first at what other maps left behind.
    mutating func allocateStorage(slots: Int) -> UInt32 {
        let reused = spare?.take(slots: slots) ?? 0
        return reused != 0 ? reused : Heap.handle(allocate(slots &* 4))
    }

    /// Takes back storage that nothing refers to any more. It has to come from this arena.
    mutating func reuse(_ handle: UInt32, slots: Int) {
        if spare == nil { spare = SpareStorage() }
        spare?.add(handle, slots: slots)
    }

    /// Ends allocation. Returns what was used, and what the next arena can start in.
    mutating func finish() -> (used: [Chunk], left: Chunk) {
        if isInSpare { (start, cursor, limit) = (0, 0, 0) }
        if cursor > start { full.append(Chunk(start: start, end: cursor)) }
        let result = (full, Chunk(start: cursor, end: limit))
        self = Arena()
        return result
    }
}
