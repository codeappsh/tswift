/// Symbols by name, in the order they were added. A handle to
/// `[count][capacity][entries][index][filter][filter]`.
///
/// Entries are pairs of name and symbol, and start right behind the header. Up to 16 are searched
/// in order. Names are interned, so that is a scan over integers. Larger tables get a hash index, of 16-bit numbers
/// as long as those are enough.
/// The filter has one of its 64 bits set for each name, which tells most names that are not in the table.
struct SymbolTable: Hashable, Sendable, Sequence {
    var raw: UInt32

    static let none = SymbolTable(raw: 0)
    private static let headerSlots = 6
    private static let firstCapacity = 2
    private static let scanLimit = 16

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }
    @inline(__always) var count: Int { Int(Heap.load(raw, 0)) }
    @inline(__always) var isEmpty: Bool { count == 0 }
    @inline(__always) private var capacity: Int { Int(Heap.load(raw, 1)) }
    @inline(__always) private var entries: UInt32 { Heap.load(raw, 2) }
    @inline(__always) private var index: UInt32 { Heap.load(raw, 3) }

    static func make(in arena: inout Arena) -> SymbolTable { make(room: firstCapacity, in: &arena) }

    /// - Parameter room: How many names fit before the table has to grow. At least one.
    static func make(room: Int, in arena: inout Arena) -> SymbolTable {
        let handle = arena.allocateShort(slots: headerSlots + room * 2)
        Heap.pointer(handle)
            .storeBytes(of: SIMD4(0, UInt32(room), handle &+ UInt32(headerSlots), 0), as: SIMD4<UInt32>.self)
        Heap.store(handle, 4, 0)
        Heap.store(handle, 5, 0)
        let table = SymbolTable(raw: handle)
        if room > scanLimit { table.makeIndex(in: &arena) }
        return table
    }

    @inline(__always) func name(at position: Int) -> Text { Text(raw: Heap.load(entries, position &* 2)) }
    @inline(__always) func symbol(at position: Int) -> Symbol { Symbol(raw: Heap.load(entries, position &* 2 &+ 1)) }

    // MARK: Filter

    @inline(__always)
    var filter: UInt64 { UInt64(Heap.load(raw, 4)) | UInt64(Heap.load(raw, 5)) << 32 }

    /// The one bit of a name in filters. Without it, the name is not in the table.
    @inline(__always)
    static func filterBit(_ name: Text) -> UInt64 { 1 &<< UInt64(truncatingIfNeeded: hash(name) &>> 19) }

    @inline(__always)
    private func addToFilter(_ name: Text) {
        let bit = Self.filterBit(name)
        Heap.store(raw, 4, Heap.load(raw, 4) | UInt32(truncatingIfNeeded: bit))
        Heap.store(raw, 5, Heap.load(raw, 5) | UInt32(truncatingIfNeeded: bit &>> 32))
    }

    // MARK: Entries

    /// The symbol with this name, or none. Also works on a table that does not exist.
    subscript(_ name: Text) -> Symbol {
        let position = position(of: name)
        return position < 0 ? .none : symbol(at: position)
    }

    /// The position of a name, or -1.
    func position(of name: Text) -> Int {
        if filter & Self.filterBit(name) == 0 { return -1 }
        let count = count
        if count > Self.scanLimit { return findInIndex(name) }
        let entries = entries
        for position in 0..<count where Text(raw: Heap.load(entries, position &* 2)) == name { return position }
        return -1
    }

    func set(_ name: Text, _ symbol: Symbol, in arena: inout Arena) {
        let position = position(of: name)
        if position >= 0 { Heap.store(entries, position * 2 + 1, symbol.raw) } else { add(name, symbol, in: &arena) }
    }

    /// Adds a name that is known not to be in the table.
    func add(_ name: Text, _ symbol: Symbol, in arena: inout Arena) {
        let count = count
        if count == capacity { grow(in: &arena) }
        Heap.store(entries, count &* 2, name.raw)
        Heap.store(entries, count &* 2 &+ 1, symbol.raw)
        Heap.store(raw, 0, UInt32(truncatingIfNeeded: count &+ 1))
        addToFilter(name)
        if index != 0 { insertInIndex(name, count) }
    }

    private func grow(in arena: inout Arena) {
        let (count, old, oldIndex, oldIndexSlots) = (count, entries, index, indexSlots)
        let capacity = Self.capacity(after: count)
        let grown = arena.allocateStorage(slots: capacity * 2)
        for slot in 0..<count * 2 { Heap.store(grown, slot, Heap.load(old, slot)) }
        Heap.store(raw, 1, UInt32(capacity))
        Heap.store(raw, 2, grown)
        arena.reuse(old, slots: count * 2)
        if oldIndex != 0 { arena.reuse(oldIndex, slots: oldIndexSlots) }
        if capacity > Self.scanLimit { makeIndex(in: &arena) }
    }

    /// Powers of two, and past the first few also those halfway in between. Most tables never fill the last step.
    private static func capacity(after capacity: Int) -> Int {
        let power = 1 << (Int.bitWidth - capacity.leadingZeroBitCount)
        return capacity >= scanLimit && capacity < power / 4 * 3 ? power / 4 * 3 : power
    }

    // MARK: Copies

    /// How many slots a copy takes.
    var slotCount: Int { Self.headerSlots + capacity * 2 + (index == 0 ? 0 : indexSlots) }

    /// Copies the parts as they are, one behind the other, which takes no hashing.
    func copied(to handle: UInt32) -> SymbolTable {
        let (capacity, count) = (capacity, count)
        let entries = handle &+ UInt32(Self.headerSlots)
        Heap.pointer(handle).copyMemory(from: Heap.pointer(raw), byteCount: Self.headerSlots * 4)
        Heap.pointer(entries).copyMemory(from: Heap.pointer(self.entries), byteCount: count * 8)
        Heap.store(handle, 2, entries)
        if index != 0 {
            let copy = entries &+ UInt32(capacity * 2)
            Heap.pointer(copy).copyMemory(from: Heap.pointer(index), byteCount: indexSlots * 4)
            Heap.store(handle, 3, copy)
        }
        return SymbolTable(raw: handle)
    }

    // MARK: Hash index: positions plus one, at least twice as many as there can be entries

    /// A power of two.
    @inline(__always) private var indexSize: Int { 1 &<< (Int.bitWidth &- (capacity &* 2 &- 1).leadingZeroBitCount) }
    @inline(__always) private var hasShortIndex: Bool { capacity < 1 << 16 }
    private var indexSlots: Int { hasShortIndex ? indexSize / 2 : indexSize }

    private func makeIndex(in arena: inout Arena) {
        let slots = indexSlots
        let handle = arena.allocateStorage(slots: slots)
        Heap.pointer(handle).initializeMemory(as: UInt32.self, repeating: 0, count: slots)
        Heap.store(raw, 3, handle)
        for position in 0..<count { insertInIndex(name(at: position), position) }
    }

    @inline(__always)
    private static func hash(_ name: Text) -> Int {
        let value = name.raw & 1 == 0 ? name.raw : name.hash
        return Int((value &* 0x9E37_79B1) >> 7)
    }

    private func insertInIndex(_ name: Text, _ position: Int) {
        if hasShortIndex { insert(name, UInt16(position + 1)) } else { insert(name, UInt32(position + 1)) }
    }

    private func findInIndex(_ name: Text) -> Int {
        hasShortIndex ? find(name, UInt16.self) : find(name, UInt32.self)
    }

    @inline(__always)
    private func insert<Number: FixedWidthInteger>(_ name: Text, _ number: Number) {
        let (index, mask) = (Heap.pointer(index).assumingMemoryBound(to: Number.self), indexSize &- 1)
        var place = Self.hash(name) & mask
        while index[place] != 0 { place = (place &+ 1) & mask }
        index[place] = number
    }

    @inline(__always)
    private func find<Number: FixedWidthInteger>(_ name: Text, _: Number.Type) -> Int {
        let (index, entries, mask) = (Heap.pointer(index).assumingMemoryBound(to: Number.self), entries, indexSize &- 1)
        var place = Self.hash(name) & mask
        while true {
            let position = Int(index[place]) &- 1
            if position < 0 || Text(raw: Heap.load(entries, position &* 2)) == name { return position }
            place = (place &+ 1) & mask
        }
    }

    struct Iterator: IteratorProtocol {
        let table: SymbolTable
        var position = 0
        mutating func next() -> (name: Text, symbol: Symbol)? {
            if position == table.count { return nil }
            defer { position += 1 }
            return (table.name(at: position), table.symbol(at: position))
        }
    }
    func makeIterator() -> Iterator { Iterator(table: self) }
}
