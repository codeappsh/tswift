import Darwin

/// A stretch of the heap, on 4-byte boundaries.
struct Chunk {
    static let none = Chunk(start: 0, end: 0)

    var start: UInt
    var end: UInt
    var bytes: UInt { end &- start }
}

/// Hands out chunks of the heap to threads and takes them back when a file is dropped.
final class ChunkPool: @unchecked Sendable {
    static let shared = ChunkPool()

    /// Large enough that threads rarely come back for more. Untouched pages take no memory.
    private static let preferredBytes: UInt = 1 << 20
    /// Reusing smaller pieces than this would scatter a file all over the heap.
    private static let smallestReused: UInt = 64 << 10

    private var lock = os_unfair_lock_s()
    private var next: UInt
    /// Sorted by address. No two touch.
    private var free: [Chunk] = []

    private init() {
        let wanted = UnsafeMutableRawPointer(bitPattern: Heap.base)
        let mapped = mmap(wanted, Int(Heap.reservedBytes), PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(mapped == wanted, "TSwift could not reserve its address range")
        mprotect(mapped, Int(Heap.pageBytes), PROT_READ)
        if let image = HeapImage.adopted {
            image.map()
            next = Heap.base + image.end
        } else {
            WellKnown.writeRecords()
            SlotTable.write()
            next = Heap.base + SlotTable.end
        }
    }

    /// Where the part of the heap that nobody used yet starts, in bytes from the start of the heap.
    var end: UInt {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        return next - Heap.base
    }

    func take(atLeast bytes: UInt) -> Chunk {
        let needed = max(bytes, Self.smallestReused)
        let wanted = max(bytes, Self.preferredBytes)
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        if let index = free.lastIndex(where: { $0.bytes >= needed }) {
            let chunk = Chunk(start: free[index].start, end: min(free[index].start + wanted, free[index].end))
            if chunk.end == free[index].end { free.remove(at: index) } else { free[index].start = chunk.end }
            return chunk
        }
        precondition(next + wanted <= Heap.base + Heap.reservedBytes, "TSwift ran out of address space")
        defer { next += wanted }
        return Chunk(start: next, end: next + wanted)
    }

    /// Returns used chunks. The system may reclaim their whole pages right away.
    func give(_ chunks: [Chunk]) {
        let page = Heap.pageBytes
        for chunk in chunks {
            let start = (chunk.start + page - 1) & ~(page - 1)
            let end = chunk.end & ~(page - 1)
            if end > start { madvise(UnsafeMutableRawPointer(bitPattern: start), Int(end - start), MADV_FREE) }
        }
        os_unfair_lock_lock(&lock)
        for chunk in chunks where chunk.bytes > 0 { insert(chunk) }
        os_unfair_lock_unlock(&lock)
    }

    private func insert(_ chunk: Chunk) {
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
        case (true, false): free[low - 1].end = chunk.end
        case (false, true): free[low].start = chunk.start
        case (false, false): free.insert(chunk, at: low)
        }
    }
}
