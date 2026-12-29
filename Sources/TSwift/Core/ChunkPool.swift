import Darwin
import Synchronization

/// A stretch of the heap, on 4-byte boundaries.
struct Chunk {
    static let none = Chunk(start: 0, end: 0)

    var start: UInt
    var end: UInt
    var bytes: UInt { end &- start }
}

/// Hands out chunks of the heap to threads and takes them back when a file is dropped.
final class ChunkPool: Sendable {
    static let shared = ChunkPool()

    /// Large enough that threads rarely come back for more. Untouched pages take no memory.
    private static let preferredBytes: UInt = 1 << 20
    /// Reusing smaller pieces than this would scatter a file all over the heap.
    private static let smallestReused: UInt = 64 << 10

    fileprivate struct State {
        /// Where the part that nobody used yet starts, and where all of it ends.
        var next: UInt
        let limit: UInt
        /// Sorted by address. No two touch.
        var free: [Chunk] = []
    }

    private static let symbolStart = Heap.base + UInt(Heap.checkerSymbols) * 4

    private let state: Mutex<State>
    private let retiredState = Mutex(State(next: 0, limit: 0))
    private let symbolState = Mutex(State(next: symbolStart, limit: Heap.base + Heap.reservedBytes))

    private init() {
        let wanted = UnsafeMutableRawPointer(bitPattern: Heap.base)
        let mapped = mmap(wanted, Int(Heap.reservedBytes), PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(mapped == wanted, "TSwift could not reserve its address range")
        mprotect(mapped, Int(Heap.pageBytes), PROT_READ)
        if let image = HeapImage.adopted {
            image.map()
            state = Mutex(State(next: Heap.base + image.end, limit: Self.symbolStart))
        } else {
            WellKnown.writeRecords()
            SlotTable.write()
            state = Mutex(State(next: Heap.base + SlotTable.end, limit: Self.symbolStart))
        }
    }

    /// Where the part of the heap that nobody used yet starts, in bytes from the start of the heap. Leaves out the
    /// symbols of checkers.
    var end: UInt { state.withLock { $0.next } - Heap.base }

    /// - Parameter isForSymbols: Whether the chunk is for the symbols of a checker.
    func take(atLeast bytes: UInt, isForSymbols: Bool = false) -> Chunk {
        let needed = max(bytes, Self.smallestReused)
        let wanted = max(bytes, Self.preferredBytes)
        let (chunk, isReused) = isForSymbols ? symbolState.withLock { $0.take(atLeast: needed, atMost: wanted) }
            : state.withLock { $0.take(atLeast: needed, atMost: wanted) }
        if isReused { Self.advise(chunk, MADV_FREE_REUSE) }
        return chunk
    }

    /// Returns used chunks. Their whole pages go back to the system, and no longer count as memory of this process.
    func give(_ chunks: [Chunk]) {
        for chunk in chunks { Self.advise(chunk, MADV_FREE_REUSABLE) }
        state.withLock { state in
            for chunk in chunks where chunk.bytes > 0 && chunk.start < Self.symbolStart { state.insert(chunk) }
        }
        symbolState.withLock { state in
            for chunk in chunks where chunk.bytes > 0 && chunk.start >= Self.symbolStart { state.insert(chunk) }
        }
    }

    /// Gives the pages of chunks back to the system for good. Nobody gets these addresses again, so that nothing new can be
    /// taken for what was there.
    func retire(_ chunks: [Chunk]) {
        let page = Heap.pageBytes
        for chunk in chunks where chunk.bytes > 0 {
            // A page that is shared with a neighbor goes when both are retired.
            let whole = retiredState.withLock { $0.insert(chunk) }
            Self.advise(Chunk(start: max(whole.start, chunk.start & ~(page - 1)), end: min(whole.end, (chunk.end + page - 1) & ~(page - 1))),
                        MADV_FREE_REUSABLE)
        }
    }

    private static func advise(_ chunk: Chunk, _ advice: Int32) {
        let page = Heap.pageBytes
        let start = (chunk.start + page - 1) & ~(page - 1)
        let end = chunk.end & ~(page - 1)
        if end > start { madvise(UnsafeMutableRawPointer(bitPattern: start), Int(end - start), advice) }
    }
}

extension ChunkPool.State {
    /// Returns a chunk, and whether it was used before.
    fileprivate mutating func take(atLeast needed: UInt, atMost wanted: UInt) -> (Chunk, Bool) {
        if let chunk = takeFree(atLeast: needed, atMost: wanted) { return (chunk, true) }
        precondition(next + wanted <= limit, "TSwift ran out of address space")
        defer { next += wanted }
        return (Chunk(start: next, end: next + wanted), false)
    }

    fileprivate mutating func takeFree(atLeast needed: UInt, atMost wanted: UInt) -> Chunk? {
        guard let index = free.lastIndex(where: { $0.bytes >= needed }) else { return nil }
        let chunk = Chunk(start: free[index].start, end: min(free[index].start + wanted, free[index].end))
        if chunk.end == free[index].end { free.remove(at: index) } else { free[index].start = chunk.end }
        return chunk
    }

    /// Returns the free stretch that it is now a part of.
    @discardableResult
    fileprivate mutating func insert(_ chunk: Chunk) -> Chunk {
        var (low, high) = (0, free.count)
        while low < high {
            let middle = (low + high) / 2
            if free[middle].start < chunk.start { low = middle + 1 } else { high = middle }
        }
        let joinsPrevious = low > 0 && free[low - 1].end == chunk.start
        let joinsNext = low < free.count && free[low].start == chunk.end
        switch (joinsPrevious, joinsNext) {
        case (true, true):
            free[low - 1].end = free[low].end
            free.remove(at: low)
            return free[low - 1]
        case (true, false):
            free[low - 1].end = chunk.end
            return free[low - 1]
        case (false, true): free[low].start = chunk.start
        case (false, false): free.insert(chunk, at: low)
        }
        return free[low]
    }
}
