/// Types by the ids of the types they were made from: a growing hash table in the heap.
///
/// Slots: count, size, entries. An entry is a 64-bit key hash and a type. Two different keys with the
/// same 64 bits are treated as equal, as Microsoft's checker does with 128 bits.
struct TypeCache: Handle {
    var raw: UInt32
    private static let firstSize = 4
    private static let entrySlots = 3

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var count: Int { Int(Heap.load(raw, 0)) }
    @inline(__always) private var size: Int { Int(Heap.load(raw, 1)) }
    @inline(__always) private var entries: UInt32 { Heap.load(raw, 2) }

    static func make(in arena: inout Arena) -> TypeCache {
        let cache = TypeCache(raw: Heap.handle(arena.allocate(12)))
        cache.reserve(firstSize, in: &arena)
        Heap.store(cache.raw, 0, 0)
        return cache
    }

    subscript(_ key: TypeKey) -> Type {
        if isNone { return .none }
        return Type(raw: Heap.load(entries, position(of: key) &+ 2))
    }

    func set(_ key: TypeKey, _ type: Type, in arena: inout Arena) {
        if (count &+ 1) &* 4 > size &* 3 { grow(in: &arena) }
        let position = position(of: key)
        if Heap.load(entries, position &+ 2) == 0 { Heap.store(raw, 0, UInt32(truncatingIfNeeded: count &+ 1)) }
        write(key, type.raw, at: position)
    }

    /// The first slot of the entry with this key, or of the free one where it belongs.
    @inline(__always)
    private func position(of key: TypeKey) -> Int {
        let (entries, mask) = (entries, size &- 1)
        var index = Int(truncatingIfNeeded: key.value) & mask
        while true {
            let position = index &* Self.entrySlots
            if Heap.load(entries, position &+ 2) == 0
                || Heap.load(entries, position) == key.low && Heap.load(entries, position &+ 1) == key.high { return position }
            index = (index &+ 1) & mask
        }
    }

    private func write(_ key: TypeKey, _ type: UInt32, at position: Int) {
        Heap.store(entries, position, key.low)
        Heap.store(entries, position &+ 1, key.high)
        Heap.store(entries, position &+ 2, type)
    }

    private func reserve(_ size: Int, in arena: inout Arena) {
        let bytes = size &* Self.entrySlots &* 4
        let handle = Heap.handle(arena.allocate(bytes))
        Heap.pointer(handle).initializeMemory(as: UInt8.self, repeating: 0, count: bytes)
        Heap.store(raw, 1, UInt32(truncatingIfNeeded: size))
        Heap.store(raw, 2, handle)
    }

    private func grow(in arena: inout Arena) {
        let (oldSize, old) = (size, entries)
        reserve(oldSize &* 2, in: &arena)
        for index in 0..<oldSize {
            let slot = index &* Self.entrySlots
            let type = Heap.load(old, slot &+ 2)
            if type == 0 { continue }
            let key = TypeKey(value: UInt64(Heap.load(old, slot &+ 1)) << 32 | UInt64(Heap.load(old, slot)))
            write(key, type, at: position(of: key))
        }
    }
}

/// A hash of the types, symbols and flags that together decide a type.
struct TypeKey: Hashable {
    var value: UInt64 = 0xa076_1d64_78bd_642f

    @inline(__always) var low: UInt32 { UInt32(truncatingIfNeeded: value) }
    @inline(__always) var high: UInt32 { UInt32(truncatingIfNeeded: value >> 32) }

    @inline(__always)
    mutating func add(_ slot: UInt32) {
        value = TextHash.mix(value ^ UInt64(slot), 0xe703_7ed1_a0b4_28db)
    }

    @inline(__always)
    mutating func add<Element: SlotValue>(_ list: Slice<Element>) {
        add(list.count.slot)
        for element in list { add(element.slot) }
    }
}
