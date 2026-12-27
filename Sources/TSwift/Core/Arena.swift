/// A bump allocator over heap chunks. Everything a file owns is freed at once, with its chunks.
///
/// Files share chunks end to end: an arena starts in what the one before it left over. Giving every
/// file its own pages doubled the memory, because the average file fills less than one.
struct Arena: ~Copyable {
    private var start: UInt
    private var cursor: UInt
    private var limit: UInt
    private var full: [Chunk] = []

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
        if limit > start { full.append(Chunk(start: start, end: limit)) }
        let chunk = ChunkPool.shared.take(atLeast: bytes)
        start = chunk.start
        cursor = chunk.start &+ bytes
        limit = chunk.end
        return chunk.start
    }

    /// Ends allocation. Returns what was used, and what the next arena can start in.
    mutating func finish() -> (used: [Chunk], left: Chunk) {
        if cursor > start { full.append(Chunk(start: start, end: cursor)) }
        let result = (full, Chunk(start: cursor, end: limit))
        self = Arena()
        return result
    }
}
