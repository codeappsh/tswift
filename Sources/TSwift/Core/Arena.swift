/// A bump allocator over heap chunks. Everything a file owns is freed at once, with its chunks.
struct Arena: ~Copyable {
    private var cursor: UInt = 0
    private var limit: UInt = 0
    private var nextChunkBytes: UInt
    private(set) var chunks: [Chunk] = []

    init(expectedBytes: Int) {
        nextChunkBytes = UInt(max(expectedBytes, Int(Heap.pageBytes)))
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
        let chunk = ChunkPool.shared.take(atLeast: max(bytes, nextChunkBytes))
        chunks.append(chunk)
        nextChunkBytes = max(64 << 10, nextChunkBytes / 2)
        cursor = chunk.start &+ bytes
        limit = chunk.end
        return chunk.start
    }

    /// Ends allocation and hands the unused tail pages back.
    mutating func finish() -> [Chunk] {
        guard var last = chunks.popLast() else { return [] }
        let used = ((cursor + Heap.pageBytes - 1) & ~(Heap.pageBytes - 1)) - last.start
        if used < last.bytes {
            ChunkPool.shared.give([Chunk(start: last.start + used, bytes: last.bytes - used)])
            last.bytes = used
        }
        chunks.append(last)
        cursor = 0
        limit = 0
        defer { chunks = [] }
        return chunks
    }
}
