/// Something a map can be keyed by. Slots are told apart exactly. Keys made of several parts are told
/// apart by a 64-bit hash, where Microsoft's checker trusts 128 bits.
protocol MapKey: Sendable {
    var keyBits: UInt64 { get }
}

extension MapKey where Self: SlotValue {
    @inline(__always) var keyBits: UInt64 { UInt64(slot) }
}

/// A hash table in the heap that keeps the order things were added in. Copies are the same map.
///
/// Slots: count, entries used, room, entries, index. An entry is a 64-bit key and a value. Small maps
/// are searched in order. Larger ones have an index: entry numbers plus one, in twice as many slots. The upper bits
/// of each say something about the key, so that hardly any entry is looked at in vain.
struct Map<Key: MapKey, Value: SlotValue>: Handle {
    var raw: UInt32
    private static var entrySlots: Int { 3 }
    private static var firstRoom: Int { 4 }
    private static var scanLimit: Int { 8 }
    /// The upper half of the key of an entry that was removed.
    private static var removed: UInt32 { .max }

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) static func make() -> Map { Map(raw: CurrentArena.allocateZeroed(slots: 5)) }

    @inline(__always) var count: Int { Int(Heap.load(raw, 0)) }
    @inline(__always) var isEmpty: Bool { count == 0 }
    @inline(__always) private var used: Int { Int(Heap.load(raw, 1)) }
    @inline(__always) private var room: Int { Int(Heap.load(raw, 2)) }
    @inline(__always) private var entries: UInt32 { Heap.load(raw, 3) }
    @inline(__always) private var index: UInt32 { Heap.load(raw, 4) }

    /// The value for a key, or nothing.
    @inline(__always)
    subscript(_ key: Key) -> Value {
        get { lookup(key).0 }
        nonmutating set { set(key.keyBits, newValue.slot) }
    }

    @inline(__always)
    func lookup(_ key: Key) -> (Value, Bool) {
        let position = find(key.keyBits)
        return position < 0 ? (Value(slot: 0), false) : (Value(slot: Heap.load(entries, position &* 3 &+ 2)), true)
    }

    @inline(__always) func has(_ key: Key) -> Bool { find(key.keyBits) >= 0 }

    func remove(_ key: Key) {
        let position = find(key.keyBits)
        if position < 0 { return }
        // What was added last can go without a trace. Most of what is removed is, as with keys that work as a stack.
        if position == used &- 1 {
            if index != 0 { removeFromIndex(position) }
            Heap.store(raw, 0, UInt32(truncatingIfNeeded: count &- 1))
            Heap.store(raw, 1, UInt32(truncatingIfNeeded: position))
            return
        }
        Heap.store(entries, position &* 3 &+ 1, Self.removed)
        Heap.store(entries, position &* 3 &+ 2, 0)
        Heap.store(raw, 0, UInt32(truncatingIfNeeded: count &- 1))
    }

    /// Keeps the room for what comes next.
    func removeAll() {
        let used = used
        if used == 0 { return }
        let hasGaps = used != count
        Heap.store(raw, 0, 0)
        Heap.store(raw, 1, 0)
        if index == 0 { return }
        // A map that was large once and is used for little is better cleared entry by entry. What was removed before
        // has lost its key, and would have to be searched for.
        if used &* 16 < indexSize, !hasGaps {
            for position in (0..<used).reversed() { removeFromIndex(position) }
        } else {
            Heap.pointer(index).initializeMemory(as: UInt32.self, repeating: 0, count: indexSize)
        }
    }

    // MARK: Entries

    @inline(__always)
    private func key(at position: Int) -> UInt64 {
        UInt64(Heap.load(entries, position &* 3)) | UInt64(Heap.load(entries, position &* 3 &+ 1)) << 32
    }

    @inline(__always)
    private func find(_ key: UInt64) -> Int {
        let used = used
        if used > Self.scanLimit { return findInIndex(key) }
        for position in 0..<used where self.key(at: position) == key { return position }
        return -1
    }

    @inline(never)
    private func set(_ key: UInt64, _ value: UInt32) {
        precondition(exists, "Assignment to a map that was never made")
        var position = find(key)
        if position < 0 {
            if used == room { grow() }
            position = used
            Heap.store(entries, position &* 3, UInt32(truncatingIfNeeded: key))
            Heap.store(entries, position &* 3 &+ 1, UInt32(truncatingIfNeeded: key >> 32))
            Heap.store(raw, 0, UInt32(truncatingIfNeeded: count &+ 1))
            Heap.store(raw, 1, UInt32(truncatingIfNeeded: position &+ 1))
            if index != 0 { insertInIndex(key, position) }
        }
        Heap.store(entries, position &* 3 &+ 2, value)
    }

    /// Lets others use the storage of a map that nothing refers to any more.
    func discard() {
        if isNone { return }
        CurrentArena.use {
            if room != 0 { $0.reuse(entries, slots: room &* Self.entrySlots) }
            if index != 0 { $0.reuse(index, slots: indexSize) }
            $0.reuseShort(raw, slots: 5)
        }
    }

    /// Moves to twice the room, and leaves out what was removed.
    private func grow() {
        let (oldUsed, old) = (used, self)
        let oldEntries = entries
        let newRoom = max(count &* 2, Self.firstRoom)
        precondition(newRoom < 1 << Self.numberBits, "A map has too many entries")
        let (oldRoom, oldIndex, oldIndexSize) = (room, index, index == 0 ? 0 : indexSize)
        let grown = CurrentArena.use { $0.allocateStorage(slots: newRoom &* Self.entrySlots) }
        var kept = 0
        for position in 0..<oldUsed where old.isLive(position) {
            for slot in 0..<3 { Heap.store(grown, kept &* 3 &+ slot, Heap.load(oldEntries, position &* 3 &+ slot)) }
            kept &+= 1
        }
        Heap.store(raw, 1, UInt32(truncatingIfNeeded: kept))
        Heap.store(raw, 2, UInt32(truncatingIfNeeded: newRoom))
        Heap.store(raw, 3, grown)
        Heap.store(raw, 4, 0)
        CurrentArena.use {
            if oldRoom > 0 { $0.reuse(oldEntries, slots: oldRoom &* Self.entrySlots) }
            if oldIndex != 0 { $0.reuse(oldIndex, slots: oldIndexSize) }
        }
        if newRoom <= Self.scanLimit { return }
        let index = CurrentArena.use { $0.allocateStorage(slots: indexSize) }
        Heap.pointer(index).initializeMemory(as: UInt32.self, repeating: 0, count: indexSize)
        Heap.store(raw, 4, index)
        for position in 0..<kept { insertInIndex(key(at: position), position) }
    }

    @inline(__always)
    private func isLive(_ position: Int) -> Bool { Heap.load(entries, position &* 3 &+ 1) != Self.removed }

    // MARK: Index

    /// A power of two, at least twice the room.
    @inline(__always) private var indexSize: Int { 1 &<< (Int.bitWidth &- (room &* 2 &- 1).leadingZeroBitCount) }

    private static var numberBits: UInt32 { 25 }

    /// Where the search for a key starts, before it is cut to the size of the index, and the bits that go with its number.
    @inline(__always)
    private static func hash(_ key: UInt64) -> (start: Int, tag: UInt32) {
        let mixed = key &* 0x9E37_79B9_7F4A_7C15
        return (Int(truncatingIfNeeded: mixed >> 32), UInt32(truncatingIfNeeded: mixed >> 57) &<< numberBits)
    }

    private func insertInIndex(_ key: UInt64, _ position: Int) {
        let (index, mask) = (index, indexSize &- 1)
        let (start, tag) = Self.hash(key)
        var slot = start & mask
        while Heap.load(index, slot) != 0 { slot = (slot &+ 1) & mask }
        Heap.store(index, slot, UInt32(truncatingIfNeeded: position &+ 1) | tag)
    }

    /// Only for the entry that was added last, as those after it may have been put further along because of it.
    private func removeFromIndex(_ position: Int) {
        let (index, mask) = (index, indexSize &- 1)
        var slot = Self.hash(key(at: position)).start & mask
        while true {
            if Int(Heap.load(index, slot) & (1 &<< Self.numberBits &- 1)) == position &+ 1 {
                Heap.store(index, slot, 0)
                return
            }
            slot = (slot &+ 1) & mask
        }
    }

    private func findInIndex(_ key: UInt64) -> Int {
        let (index, mask) = (index, indexSize &- 1)
        let (start, tag) = Self.hash(key)
        var slot = start & mask
        while true {
            let found = Heap.load(index, slot)
            if found == 0 { return -1 }
            let position = Int(found ^ tag) &- 1
            if position < 1 &<< Self.numberBits, self.key(at: position) == key { return position }
            slot = (slot &+ 1) & mask
        }
    }
}

extension Map {
    var values: Slice<Value> {
        var result = Slice<Value>(capacity: count)
        for position in 0..<used where isLive(position) {
            result.append(Value(slot: Heap.load(entries, position &* 3 &+ 2)))
        }
        return result
    }
}

/// Only maps keyed by single slots can say what their keys are.
extension Map: Sequence where Key: SlotValue {
    init(_ pairs: [(Key, Value)]) {
        self = .make()
        for (key, value) in pairs { self[key] = value }
    }

    struct Iterator: IteratorProtocol {
        fileprivate let map: Map
        fileprivate var position = 0
        mutating func next() -> (Key, Value)? {
            while position < map.used {
                defer { position &+= 1 }
                if map.isLive(position) {
                    return (Key(slot: Heap.load(map.entries, position &* 3)),
                            Value(slot: Heap.load(map.entries, position &* 3 &+ 2)))
                }
            }
            return nil
        }
    }
    func makeIterator() -> Iterator { Iterator(map: self) }

    var keys: Slice<Key> {
        var result = Slice<Key>(capacity: count)
        for (key, _) in self { result.append(key) }
        return result
    }
}

extension Node: MapKey {}
extension Symbol: MapKey {}
extension Type: MapKey {}
extension Int: MapKey {}

extension Text: MapKey {
    /// Long text is not interned, so two equal ones can have different handles. As a key it is.
    @inline(__always) var keyBits: UInt64 { raw & 1 == 0 ? UInt64(raw) : UInt64(interned.raw) }

    @inline(never)
    private var interned: Text { InternTable.shared.intern(start, count, hash) }
}

extension TypeKey: MapKey {
    @inline(__always) var keyBits: UInt64 { value }
}
extension FlowNode: MapKey {}
extension Signature: MapKey {}
extension IndexInfo: MapKey {}
extension SourceFileNode: MapKey {}
