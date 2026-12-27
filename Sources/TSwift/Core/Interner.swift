import Darwin

/// The process-wide table of interned text, split into shards so parser threads rarely meet.
final class InternTable: @unchecked Sendable {
    static let shared = InternTable()

    private static let shardBits: UInt32 = 6
    private let shards: UnsafeMutablePointer<Shard>

    private init() {
        let count = 1 << Self.shardBits
        shards = .allocate(capacity: count)
        _ = ChunkPool.shared
        if let image = HeapImage.adopted {
            for index in 0..<count { (shards + index).initialize(to: Shard(in: image.texts, index)) }
            return
        }
        for index in 0..<count { (shards + index).initialize(to: Shard()) }
        for index in 0..<WellKnown.keywordCount { insert(WellKnown.text(index)) }
        for name in SymbolName.all { insert(name) }
    }

    private func insert(_ text: Text) {
        shards[Int(text.hash >> (32 - Self.shardBits))].insert(text)
    }

    /// `start` must have at least 16 readable bytes and `hash` must come from `TextHash`.
    func intern(_ start: UInt, _ count: Int, _ hash: UInt32) -> Text {
        let shard = shards + Int(hash >> (32 - Self.shardBits))
        os_unfair_lock_lock(&shard.pointee.lock)
        defer { os_unfair_lock_unlock(&shard.pointee.lock) }
        return shard.pointee.intern(start, count, hash)
    }

    // MARK: Saving

    /// Every shard has its number of places and where they start, in entries of 8 bytes. Then come the places.
    ///
    /// Leaves out texts from `end` on, which are not in the part of the heap that is saved.
    func saved(upTo end: UInt32) -> [UInt64] {
        let count = 1 << Int(Self.shardBits)
        var table = [UInt64](repeating: 0, count: count * 2)
        for index in 0..<count {
            os_unfair_lock_lock(&shards[index].lock)
            defer { os_unfair_lock_unlock(&shards[index].lock) }
            let places = shards[index].places(upTo: end)
            (table[index * 2], table[index * 2 + 1]) = (UInt64(places.count), UInt64(table.count))
            table += places
        }
        return table
    }

    private struct Shard: ~Copyable {
        var lock = os_unfair_lock_s()
        private var arena = Arena()
        private var slots: UnsafeMutablePointer<UInt64>
        private var mask = 1023
        private var used = 0

        init(in table: UnsafeRawPointer, _ index: Int) {
            let entries = table.assumingMemoryBound(to: UInt64.self)
            let count = Int(entries[index * 2])
            slots = .allocate(capacity: count)
            slots.initialize(from: entries + Int(entries[index * 2 + 1]), count: count)
            mask = count - 1
            for index in 0..<count where slots[index] != 0 { used += 1 }
        }

        /// A table with only the texts before `end`, at most half full.
        func places(upTo end: UInt32) -> [UInt64] {
            let kept = (0...mask).lazy.map { [slots] in slots[$0] }.filter { $0 != 0 && UInt32(truncatingIfNeeded: $0 >> 32) < end }
            var places = [UInt64](repeating: 0, count: 1024)
            while places.count < kept.count * 2 { places = [UInt64](repeating: 0, count: places.count * 2) }
            for entry in kept {
                var index = Int(UInt32(truncatingIfNeeded: entry)) & (places.count - 1)
                while places[index] != 0 { index = (index &+ 1) & (places.count - 1) }
                places[index] = entry
            }
            return places
        }

        init() {
            slots = .allocate(capacity: 1024)
            slots.initialize(repeating: 0, count: 1024)
        }

        mutating func intern(_ start: UInt, _ count: Int, _ hash: UInt32) -> Text {
            var index = Int(hash) & mask
            while slots[index] != 0 {
                let text = Text(raw: UInt32(truncatingIfNeeded: slots[index] >> 32))
                if UInt32(truncatingIfNeeded: slots[index]) == hash, text.count == count,
                   bytesEqual(text.start, start, count) { return text }
                index = (index &+ 1) & mask
            }
            let text = makeText(start, count, hash, in: &arena)
            fill(index, text, hash)
            return text
        }

        mutating func insert(_ text: Text) {
            var index = Int(text.hash) & mask
            while slots[index] != 0 { index = (index &+ 1) & mask }
            fill(index, text, text.hash)
        }

        private mutating func fill(_ index: Int, _ text: Text, _ hash: UInt32) {
            slots[index] = UInt64(text.raw) << 32 | UInt64(hash)
            used += 1
            if used * 4 > mask * 3 { grow() }
        }

        private mutating func grow() {
            let old = slots
            let oldCount = mask + 1
            mask = oldCount * 2 - 1
            slots = .allocate(capacity: oldCount * 2)
            slots.initialize(repeating: 0, count: oldCount * 2)
            for position in 0..<oldCount where old[position] != 0 {
                var index = Int(UInt32(truncatingIfNeeded: old[position])) & mask
                while slots[index] != 0 { index = (index &+ 1) & mask }
                slots[index] = old[position]
            }
            old.deallocate()
        }
    }
}

/// Writes a text record. Always leaves at least 16 readable bytes after the start.
func makeText(_ start: UInt, _ count: Int, _ hash: UInt32, in arena: inout Arena) -> Text {
    let address = arena.allocate8(8 + max((count + 8) & ~7, 16))
    let record = UnsafeMutableRawPointer(bitPattern: address).unsafelyUnwrapped
    let body = record + 8
    (body + max((count + 8) & ~7, 16) - 8).storeBytes(of: 0, as: UInt64.self)
    if count < 16 { body.storeBytes(of: 0, as: UInt64.self) }
    record.storeBytes(of: UInt32(truncatingIfNeeded: count), as: UInt32.self)
    record.storeBytes(of: hash, toByteOffset: 4, as: UInt32.self)
    memcpy(body, UnsafeRawPointer(bitPattern: start), count)
    return Text(raw: Heap.handle(address))
}

/// A thread's own window on the intern table. Most names in a file repeat, so nearly every lookup
/// ends here without touching shared memory.
///
/// Copies share the same slots; the worker that made the cache frees it.
struct TextCache {
    private static let size = 4096
    private let slots: UnsafeMutablePointer<UInt64>
    /// Where this thread's next file puts its nodes, and its long texts.
    let spare: UnsafeMutablePointer<(nodes: Chunk, texts: Chunk, symbols: Chunk)>

    init() {
        slots = .allocate(capacity: Self.size)
        slots.initialize(repeating: 0, count: Self.size)
        spare = .allocate(capacity: 1)
        spare.initialize(to: (.none, .none, .none))
    }

    func deallocate() {
        ChunkPool.shared.give([spare.pointee.nodes, spare.pointee.texts, spare.pointee.symbols])
        spare.deallocate()
        slots.deallocate()
    }

    /// Interns up to 16 bytes, given zero padded.
    @inline(__always)
    func short(_ block: ByteBlock, _ count: Int, at start: UInt) -> Text {
        let hash = TextHash.short(block, count)
        let slot = slots + Int(hash & UInt32(Self.size - 1))
        let entry = slot.pointee
        if _fastPath(UInt32(truncatingIfNeeded: entry) == hash) {
            let text = Text(raw: UInt32(truncatingIfNeeded: entry >> 32))
            if _fastPath(text.count == count && sameBlock(loadBlock(text.start), block)) { return text }
        }
        return miss(slot, start, count, hash)
    }

    @inline(never)
    func long(_ start: UInt, _ count: Int) -> Text {
        let hash = TextHash.long(start, count)
        let slot = slots + Int(hash & UInt32(Self.size - 1))
        let entry = slot.pointee
        if UInt32(truncatingIfNeeded: entry) == hash {
            let text = Text(raw: UInt32(truncatingIfNeeded: entry >> 32))
            if text.count == count, bytesEqual(text.start, start, count) { return text }
        }
        return miss(slot, start, count, hash)
    }

    @inline(never)
    private func miss(_ slot: UnsafeMutablePointer<UInt64>, _ start: UInt, _ count: Int, _ hash: UInt32) -> Text {
        let text = InternTable.shared.intern(start, count, hash)
        slot.pointee = UInt64(text.raw) << 32 | UInt64(hash)
        return text
    }

    /// Interns any text up to the limit; longer text goes to the file's arena.
    /// The 16 bytes from `start` must be readable.
    @inline(__always)
    func text(_ start: UInt, _ count: Int, in arena: inout Arena) -> Text {
        if count == 0 { return .none }
        if count <= 16 { return short(keepPrefix(loadBlock(start), count), count, at: start) }
        if count <= Text.internLimit { return long(start, count) }
        return Text(raw: makeText(start, count, TextHash.long(start, count), in: &arena).raw | 1)
    }
}
