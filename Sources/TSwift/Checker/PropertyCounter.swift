/// Counts how often each name comes up, in the order the names were first seen.
///
/// Every intersection type goes through one of these, with a few hundred names at a time. So it keeps its
/// memory from one use to the next, and starting over costs nothing: a place in the table only counts as
/// filled if it carries the number of the current round.
final class PropertyCounter {
    private struct Entry {
        var name: Text
        var count: Int32
    }
    private struct Place {
        var round: UInt32
        var entry: UInt32
    }

    private var entries: UnsafeMutableBufferPointer<Entry>
    private var places: UnsafeMutableBufferPointer<Place>
    private var round: UInt32 = 1
    private(set) var count = 0

    init() {
        entries = .allocate(capacity: 512)
        places = .allocate(capacity: 1024)
        places.initialize(repeating: Place(round: 0, entry: 0))
    }

    deinit {
        entries.deallocate()
        places.deallocate()
    }

    func name(at index: Int) -> Text { entries[index].name }
    func count(at index: Int) -> Int { Int(entries[index].count) }

    /// Returns whether this is the first time the name comes up.
    @discardableResult
    func add(_ name: Text) -> Bool {
        let key = name.keyBits
        var place = firstPlace(for: key)
        while places[place].round == round {
            let entry = Int(places[place].entry)
            if entries[entry].name.keyBits == key {
                entries[entry].count &+= 1
                return false
            }
            place = (place &+ 1) & (places.count &- 1)
        }
        places[place] = Place(round: round, entry: UInt32(count))
        entries.initializeElement(at: count, to: Entry(name: name, count: 1))
        count &+= 1
        if count == entries.count { grow() }
        return true
    }

    func reset() {
        count = 0
        round &+= 1
        if round == 0 {
            places.update(repeating: Place(round: 0, entry: 0))
            round = 1
        }
    }

    @inline(__always)
    private func firstPlace(for key: UInt64) -> Int {
        Int(truncatingIfNeeded: (key &* 0x9E37_79B9_7F4A_7C15) >> 32) & (places.count &- 1)
    }

    private func grow() {
        let old = entries
        defer { old.deallocate() }
        entries = .allocate(capacity: old.count * 2)
        _ = entries.initialize(fromContentsOf: old)
        places.deallocate()
        places = .allocate(capacity: entries.count * 2)
        places.initialize(repeating: Place(round: 0, entry: 0))
        for index in 0..<count {
            var place = firstPlace(for: entries[index].name.keyBits)
            while places[place].round == round { place = (place &+ 1) & (places.count &- 1) }
            places[place] = Place(round: round, entry: UInt32(index))
        }
    }
}
