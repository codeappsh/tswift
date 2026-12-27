import Darwin

/// Every syntax node, list and piece of text lives in one reserved address range.
///
/// A handle is a 32-bit count of 4-byte units from the start of that range. The start is a
/// compile-time constant, so following a handle costs the same as following a pointer while
/// taking half the space and needing no reference counting. Handle 0 means "nothing"; it points
/// at a read-only page of zeros, so reading a field of nothing gives nothing.
enum Heap {
    static let base: UInt = 0x1000_0000_0000
    static let reservedBytes: UInt = 16 << 30
    static let pageBytes: UInt = 16 << 10

    @inline(__always)
    static func pointer(_ handle: UInt32) -> UnsafeMutableRawPointer {
        UnsafeMutableRawPointer(bitPattern: base &+ (UInt(handle) << 2)).unsafelyUnwrapped
    }

    @inline(__always)
    static func handle(_ address: UInt) -> UInt32 {
        UInt32(truncatingIfNeeded: (address &- base) >> 2)
    }

    @inline(__always)
    static func load(_ handle: UInt32, _ slot: Int) -> UInt32 {
        pointer(handle).load(fromByteOffset: slot << 2, as: UInt32.self)
    }

    @inline(__always)
    static func store(_ handle: UInt32, _ slot: Int, _ value: UInt32) {
        pointer(handle).storeBytes(of: value, toByteOffset: slot << 2, as: UInt32.self)
    }
}

struct Chunk {
    var start: UInt
    var bytes: UInt
    var end: UInt { start &+ bytes }
}

/// Hands out page-aligned chunks of the heap to arenas and takes them back when a file is dropped.
final class ChunkPool: @unchecked Sendable {
    static let shared = ChunkPool()

    private var lock = os_unfair_lock_s()
    private var next: UInt
    private var free: [Chunk] = []

    private init() {
        let wanted = UnsafeMutableRawPointer(bitPattern: Heap.base)
        let mapped = mmap(wanted, Int(Heap.reservedBytes), PROT_READ | PROT_WRITE,
                          MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(mapped == wanted, "TSwift could not reserve its address range")
        mprotect(mapped, Int(Heap.pageBytes), PROT_READ)
        WellKnown.writeRecords()
        next = Heap.base + 2 * Heap.pageBytes
    }

    func take(atLeast bytes: UInt) -> Chunk {
        let size = (bytes + Heap.pageBytes - 1) & ~(Heap.pageBytes - 1)
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        if let index = free.lastIndex(where: { $0.bytes >= size }) {
            return takeFree(at: index, size: size)
        }
        precondition(next + size <= Heap.base + Heap.reservedBytes, "TSwift ran out of address space")
        defer { next += size }
        return Chunk(start: next, bytes: size)
    }

    private func takeFree(at index: Int, size: UInt) -> Chunk {
        let chunk = free[index]
        if chunk.bytes == size {
            free.swapAt(index, free.count - 1)
            free.removeLast()
        } else {
            free[index] = Chunk(start: chunk.start + size, bytes: chunk.bytes - size)
        }
        return Chunk(start: chunk.start, bytes: size)
    }

    /// Returns used chunks. The system may reclaim their pages right away.
    func give(_ chunks: [Chunk]) {
        for chunk in chunks {
            madvise(UnsafeMutableRawPointer(bitPattern: chunk.start), Int(chunk.bytes), MADV_FREE)
        }
        os_unfair_lock_lock(&lock)
        free.append(contentsOf: chunks)
        os_unfair_lock_unlock(&lock)
    }
}
