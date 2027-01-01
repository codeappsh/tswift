import Darwin
import Testing
@testable import TSwift

/// What macOS counts as memory of this process.
private func footprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) { info in
        info.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Int(info.phys_footprint)
}

private func fill(_ chunk: Chunk) {
    UnsafeMutableRawPointer(bitPattern: chunk.start)!.initializeMemory(as: UInt8.self, repeating: 1, count: Int(chunk.bytes))
}

@Suite(.serialized) struct MemoryTests {
    /// Large enough to stand out from what other tests do meanwhile.
    private let bytes: UInt = 512 << 20

    @Test func givenBackChunksNoLongerCount() {
        let chunk = ChunkPool.shared.take(atLeast: bytes)
        fill(chunk)
        let full = footprint()
        ChunkPool.shared.give([chunk])
        #expect(footprint() < full - Int(bytes) / 2)

        let again = ChunkPool.shared.take(atLeast: bytes)
        fill(again)
        #expect(footprint() > full - Int(bytes) / 2)
        ChunkPool.shared.give([again])
    }

    /// An arena that only needs a little takes a large chunk, and with it pages that count because they were used before.
    @Test func givenBackArenasLeaveNothingBehind() {
        let chunk = ChunkPool.shared.take(atLeast: bytes)
        fill(chunk)
        let full = footprint()
        ChunkPool.shared.give([chunk])
        for _ in 0..<(bytes >> 20) {
            var arena = Arena()
            _ = arena.allocate(16)
            arena.giveBack()
        }
        #expect(footprint() < full - Int(bytes) / 2)
    }

    @Test func clearedMapsWithGapsFindNothing() {
        var arena = Arena()
        withUnsafeMutablePointer(to: &arena) { arena in
            CurrentArena.with(arena) {
                let map = Map<Int, Int>.make()
                for key in 0..<2000 { map[key] = key + 1 }
                map.removeAll()
                for key in 0..<40 { map[key] = key + 1 }
                for key in 3..<20 { map.remove(key) }
                map.removeAll()
                #expect(map.isEmpty && !(0..<2000).contains { map.has($0) })
                map[7] = 9
                #expect(map[7] == 9 && map.count == 1)
            }
        }
        arena.giveBack()
    }
}
