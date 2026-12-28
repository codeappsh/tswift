import Darwin

/// What one checker found out about nodes and symbols.
///
/// Trees and symbols are shared by all checkers, so results cannot go into them. Instead every checker has a
/// directory with one entry for every 8 slots of the heap. It leads to a block of 8 slots with the results for
/// whatever is at that place in the heap. Finding them takes two trips to memory where a hash table would take a
/// search. Few nodes have results, so blocks as large as pages were nearly empty and took twice the memory.
/// The system adds memory page by page, only where something is written.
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

    // MARK: Layout

    fileprivate static let blockShift: UInt32 = 3
    /// The blocks come after the directory. Block 0 stays empty, for all that has no results.
    fileprivate static let directoryBytes = Heap.reservedBytes >> blockShift
    private static let bytes = Int(directoryBytes + Heap.reservedBytes)
    /// The entry that counts the blocks. It is the last one for the first page of the heap, where nothing is. Not the
    /// first one, which is where results for nothing are looked for.
    fileprivate static let counter = ((Heap.pageBytes / 4) >> UInt(blockShift)) - 1
}

/// Where a checker keeps its results for one node or symbol.
struct ResultPlace {
    fileprivate let base: UInt
    fileprivate let handle: UInt32

    @inline(__always)
    subscript(_ slot: Int) -> UInt32 {
        get {
            let place = handle &+ UInt32(truncatingIfNeeded: slot)
            return Self.pointer(base &+ Results.directoryBytes)[Self.slot(place, inBlock: entry(for: place).pointee)]
        }
        nonmutating set {
            let place = handle &+ UInt32(truncatingIfNeeded: slot)
            let entry = entry(for: place)
            if entry.pointee == 0 {
                if newValue == 0 { return }
                addBlock(entry)
            }
            Self.pointer(base &+ Results.directoryBytes)[Self.slot(place, inBlock: entry.pointee)] = newValue
        }
    }

    @inline(__always)
    private static func pointer(_ address: UInt) -> UnsafeMutablePointer<UInt32> {
        UnsafeMutablePointer(bitPattern: address).unsafelyUnwrapped
    }

    @inline(__always)
    private func entry(for place: UInt32) -> UnsafeMutablePointer<UInt32> {
        Self.pointer(base) + Int(place >> Results.blockShift)
    }

    @inline(__always)
    private static func slot(_ place: UInt32, inBlock block: UInt32) -> Int {
        Int(block) &<< Int(Results.blockShift) | Int(place & (1 &<< Results.blockShift &- 1))
    }

    private func addBlock(_ entry: UnsafeMutablePointer<UInt32>) {
        let counter = Self.pointer(base) + Int(Results.counter)
        counter.pointee += 1
        entry.pointee = counter.pointee
    }

    /// The record at `index` of this place's extra records.
    func record<Links: LinkRecord>(_ index: Int, moreSlot: Int, moreCount: Int, creating: Bool) -> Links {
        if self[moreSlot] == 0 {
            if !creating { return .none }
            self[moreSlot] = CurrentArena.allocateZeroed(slots: moreCount)
        }
        let more = self[moreSlot]
        if Heap.load(more, index) == 0, creating {
            Heap.store(more, index, CurrentArena.allocateZeroed(slots: Links.slotCount))
        }
        return Links(raw: Heap.load(more, index))
    }
}

/// A record of results. New ones are all zeros.
protocol LinkRecord: Handle {
    static var slotCount: Int { get }
}

/// One kind of result about nodes or symbols, kept in records that are made when first needed.
struct LinkStore<Key: Handle, Links: LinkRecord> {
    fileprivate let base: UInt
    fileprivate let index: Int
    fileprivate let moreSlot: Int
    fileprivate let moreCount: Int

    init(_ results: borrowing Results, index: Int, moreSlot: Int, moreCount: Int) {
        (base, self.index, self.moreSlot, self.moreCount) = (results.base, index, moreSlot, moreCount)
    }

    @inline(__always)
    private func find(_ key: Key, creating: Bool) -> Links {
        ResultPlace(base: base, handle: key.raw).record(index, moreSlot: moreSlot, moreCount: moreCount, creating: creating)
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
