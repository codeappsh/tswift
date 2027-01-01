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
    /// Short pieces that were given back, by their size: a handle to `shortSizes` slots with the first of each. The
    /// first slot of a piece leads to the next. As long as there are none, this is nothing, which reads as zeros.
    private var short: UInt32 = 0
    static let shortSizes = 32
    /// Whether this goes on in spare storage, which is part of a chunk that is known already.
    private var isInSpare = false
    private let isForSymbols: Bool

    /// - Parameter isForSymbols: Whether this is for the symbols of a checker, which have a part of the heap.
    init(in chunk: Chunk = .none, isForSymbols: Bool = false) {
        self.isForSymbols = isForSymbols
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
        let chunk = reused ?? ChunkPool.shared.take(atLeast: bytes, isForSymbols: isForSymbols)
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

    // MARK: Short pieces

    /// The handle of fresh slots with undefined contents, for what is often given back with `reuseShort`.
    @inline(__always)
    mutating func allocateShort(slots: Int) -> UInt32 {
        if slots < Self.shortSizes {
            let piece = Heap.load(short, slots)
            if piece != 0 {
                Heap.store(short, slots, Heap.load(piece, 0))
                return piece
            }
        }
        return Heap.handle(allocate(slots &* 4))
    }

    /// Takes back a piece of this arena that nothing refers to any more. Long ones only if they came last.
    @inline(__always)
    mutating func reuseShort(_ handle: UInt32, slots: Int) {
        if slots >= Self.shortSizes {
            let start = Heap.base &+ UInt(handle) &<< 2
            return giveBack(from: start, to: start &+ UInt(bitPattern: slots) &<< 2)
        }
        if short == 0 { makeShort() }
        Heap.store(handle, 0, Heap.load(short, slots))
        Heap.store(short, slots, handle)
    }

    @inline(never)
    private mutating func makeShort() {
        short = Heap.handle(allocate(Self.shortSizes &* 4))
        Heap.pointer(short).initializeMemory(as: UInt32.self, repeating: 0, count: Self.shortSizes)
    }

    // MARK: Storage of maps

    /// Like `allocate`, but looks first at what other maps left behind.
    mutating func allocateStorage(slots: Int) -> UInt32 {
        if slots < Self.shortSizes { return allocateShort(slots: slots) }
        let reused = spare?.take(slots: slots) ?? 0
        return reused != 0 ? reused : Heap.handle(allocate(slots &* 4))
    }

    /// Takes back storage that nothing refers to any more. It has to come from this arena.
    mutating func reuse(_ handle: UInt32, slots: Int) {
        if slots < Self.shortSizes { return reuseShort(handle, slots: slots) }
        if spare == nil { spare = SpareStorage() }
        spare?.add(handle, slots: slots)
    }

    /// Ends allocation. Returns what was used, and what the next arena can start in.
    mutating func finish() -> (used: [Chunk], left: Chunk) {
        if isInSpare { (start, cursor, limit) = (0, 0, 0) }
        if cursor > start { full.append(Chunk(start: start, end: cursor)) }
        let result = (full, Chunk(start: cursor, end: limit))
        self = Arena(isForSymbols: isForSymbols)
        return result
    }

    /// Ends allocation and gives back all of it, also what was not used of the last chunk: pages that were used before count as
    /// memory of this process for as long as somebody has them.
    mutating func giveBack() {
        if !isInSpare, limit > start { full.append(Chunk(start: start, end: limit)) }
        ChunkPool.shared.give(full)
        self = Arena(isForSymbols: isForSymbols)
    }
}
