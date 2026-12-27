import Darwin

/// What one checker found out about nodes and symbols.
///
/// Trees and symbols are shared by all checkers, so results cannot go into them. Instead every
/// checker reserves a region as large as the heap, and keeps the results for a node or symbol at the
/// same offset the node has in the heap. Finding them takes one addition where a hash table would
/// take a search: measured on 4 million nodes, filling was 7 times and reading 5 times as fast.
/// The system adds memory page by page, only where something is written.
///
/// Nodes and symbols are at least 5 and 10 slots long. What is asked for most has a slot of its own.
/// The rest is in records, found through one more slot.
struct Results: ~Copyable {
    fileprivate let base: UInt

    init() {
        let region = mmap(nil, Int(Heap.reservedBytes), PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(region != MAP_FAILED, "TSwift could not reserve memory for a checker")
        base = UInt(bitPattern: region)
    }

    deinit { munmap(UnsafeMutableRawPointer(bitPattern: base), Int(Heap.reservedBytes)) }

    @inline(__always) func place(of handle: UInt32) -> ResultPlace { ResultPlace(start: base &+ UInt(handle) << 2) }
}

/// Where a checker keeps its results for one node or symbol.
struct ResultPlace {
    let start: UInt

    @inline(__always)
    subscript(_ slot: Int) -> UInt32 {
        get { UnsafeRawPointer(bitPattern: start).unsafelyUnwrapped.load(fromByteOffset: slot << 2, as: UInt32.self) }
        nonmutating set {
            UnsafeMutableRawPointer(bitPattern: start).unsafelyUnwrapped
                .storeBytes(of: newValue, toByteOffset: slot << 2, as: UInt32.self)
        }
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
        ResultPlace(start: base &+ UInt(key.raw) << 2).record(index, moreSlot: moreSlot, moreCount: moreCount, creating: creating)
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

    @inline(__always) func get(_ key: Key) -> Links { Links(ResultPlace(start: base &+ UInt(key.raw) << 2)) }
    @inline(__always) func has(_ key: Key) -> Bool { get(key).hasAny }
}
