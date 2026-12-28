import Darwin

/// What one checker found out about nodes and symbols.
///
/// Trees and symbols are shared by all checkers, so results cannot go into them. Instead every checker has a
/// directory with one entry for every 8 slots of the heap. It leads to a block with the results for whatever is at
/// that place in the heap. Finding them takes few trips to memory where a hash table would take a search. The system
/// adds the directory page by page, only where something is written.
///
/// Most blocks hold one or two results, so they only have room for those. They live in the heap. Their first slot is
/// a map with 4 bits for each of the 8 places: where in the block its result is, or 0 if there is none. A block with
/// `count` results takes the next power of two above that, or 9 slots if it has all 8.
///
/// Nodes and symbols are at least 5 and 10 slots long. What is asked for most has a slot of its own.
/// The rest is in records, found through one more slot.
struct Results: ~Copyable {
    fileprivate let base: UInt

    init() {
        let region = mmap(nil, Self.bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(region != MAP_FAILED, "TSwift could not reserve memory for a checker")
        base = UInt(bitPattern: region)
    }

    deinit { munmap(UnsafeMutableRawPointer(bitPattern: base), Self.bytes) }

    fileprivate static let blockShift: UInt32 = 3
    private static let bytes = Int(Heap.reservedBytes >> blockShift)
}

/// Where a checker keeps its results for one node or symbol.
struct ResultPlace {
    fileprivate let base: UInt
    fileprivate let handle: UInt32

    @inline(__always)
    subscript(_ slot: Int) -> UInt32 {
        get {
            let place = handle &+ UInt32(truncatingIfNeeded: slot)
            let block = entry(for: place).pointee
            let position = Self.position(of: place, in: Heap.load(block, 0))
            // The first slot of nothing is zero.
            return Heap.load(position == 0 ? 0 : block, position)
        }
        nonmutating set {
            let place = handle &+ UInt32(truncatingIfNeeded: slot)
            let entry = entry(for: place)
            let map = Heap.load(entry.pointee, 0)
            let position = Self.position(of: place, in: map)
            if position != 0 { return Heap.store(entry.pointee, position, newValue) }
            if newValue == 0 { return }
            let count = Self.count(map)
            // A block is full when all its slots, with the one for the map, are a power of two.
            if (count &+ 1) & count == 0 { entry.pointee = Self.grown(entry.pointee, slots: count &+ 1) }
            Heap.store(entry.pointee, count &+ 1, newValue)
            Heap.store(entry.pointee, 0, map | UInt32(truncatingIfNeeded: count &+ 1) &<< Self.shift(place))
        }
    }

    /// The first three results after the one in slot 0, for symbols. A checker knows them for nearly all symbols it
    /// makes, and nobody else can see those, so there they come right behind the symbol.
    @inline(__always)
    subscript(ofSymbol slot: Int) -> UInt32 {
        get { handle >= Heap.checkerSymbols ? Heap.load(handle, Symbol.slotCount &+ slot &- 1) : self[slot] }
        nonmutating set {
            if handle >= Heap.checkerSymbols { Heap.store(handle, Symbol.slotCount &+ slot &- 1, newValue) } else { self[slot] = newValue }
        }
    }
    static let slotsInSymbols = 3

    @inline(__always) var symbol: Symbol { Symbol(raw: handle) }

    /// Whether this is about a property that a checker made for a mapped type, union or intersection. It is not made
    /// from another symbol with a mapper, so the places for those two are free.
    @inline(__always)
    var isOfSyntheticProperty: Bool { symbol.checkFlags.has(.mapped | .synthetic) }

    @inline(__always)
    private func entry(for place: UInt32) -> UnsafeMutablePointer<UInt32> {
        UnsafeMutablePointer(bitPattern: base).unsafelyUnwrapped + Int(place >> Results.blockShift)
    }

    // MARK: Blocks

    /// By how much the map of a block is shifted to get to the bits of a place.
    @inline(__always)
    private static func shift(_ place: UInt32) -> UInt32 { (place & (1 &<< Results.blockShift &- 1)) &* 4 }

    @inline(__always)
    private static func position(of place: UInt32, in map: UInt32) -> Int { Int(map &>> shift(place) & 15) }

    /// How many of the 8 groups of 4 bits are not zero.
    @inline(__always)
    private static func count(_ map: UInt32) -> Int {
        let pairs = map | map &>> 2
        let lowest = (pairs | pairs &>> 1) & 0x1111_1111
        return Int((lowest &* 0x1111_1111) &>> 28)
    }

    @inline(never)
    private static func grown(_ block: UInt32, slots: Int) -> UInt32 {
        CurrentArena.use { arena in
            let grown = arena.allocateShort(slots: min(slots &* 2, 9))
            for slot in 0..<slots { Heap.store(grown, slot, Heap.load(block, slot)) }
            if block != 0 { arena.reuseShort(block, slots: slots) }
            return grown
        }
    }

    /// The record of one kind, out of those that `moreSlot` leads to. Each has two slots in front: the next one and
    /// its kind. Hardly any node or symbol has more than one.
    func record<Links: LinkRecord>(_ kind: Int, moreSlot: Int, creating: Bool) -> Links {
        let first = self[moreSlot]
        var record = first
        while record != 0 {
            if Heap.load(record, 1) == kind { return Links(raw: record &+ 2) }
            record = Heap.load(record, 0)
        }
        if !creating { return .none }
        record = CurrentArena.allocateZeroed(slots: Links.slotCount + 2)
        Heap.store(record, 0, first)
        Heap.store(record, 1, UInt32(truncatingIfNeeded: kind))
        self[moreSlot] = record
        return Links(raw: record &+ 2)
    }
}

/// A record of results. New ones are all zeros.
protocol LinkRecord: Handle {
    static var slotCount: Int { get }
}

/// One kind of result about nodes or symbols, kept in records that are made when first needed.
struct LinkStore<Key: Handle, Links: LinkRecord> {
    fileprivate let base: UInt
    fileprivate let kind: Int
    fileprivate let moreSlot: Int

    init(_ results: borrowing Results, kind: Int, moreSlot: Int) {
        (base, self.kind, self.moreSlot) = (results.base, kind, moreSlot)
    }

    @inline(__always)
    private func find(_ key: Key, creating: Bool) -> Links {
        ResultPlace(base: base, handle: key.raw).record(kind, moreSlot: moreSlot, creating: creating)
    }

    func get(_ key: Key) -> Links { find(key, creating: true) }
    /// The record if there is one, or nothing. Reading from nothing gives zeros.
    func tryGet(_ key: Key) -> Links { find(key, creating: false) }
    func has(_ key: Key) -> Bool { tryGet(key).exists }
}

/// Results that have slots of their own, seen as one kind of record.
protocol PlacedLinks {
    init(_ place: ResultPlace)
    var hasAny: Bool { get }
}

/// One kind of result about nodes or symbols that is kept right at their place.
struct PlacedStore<Key: Handle, Links: PlacedLinks> {
    fileprivate let base: UInt

    init(_ results: borrowing Results) { base = results.base }

    @inline(__always) func get(_ key: Key) -> Links { Links(ResultPlace(base: base, handle: key.raw)) }
    @inline(__always) func has(_ key: Key) -> Bool { get(key).hasAny }
}
