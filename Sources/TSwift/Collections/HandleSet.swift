/// A set in the heap that keeps the order things were added in. It is made when first added to.
struct HandleSet<Element: MapKey & Sendable>: SlotValue, Sendable {
    fileprivate var map: Map<Element, Bool>

    @inline(__always) init(slot: UInt32) { map = Map(slot: slot) }
    @inline(__always) var slot: UInt32 { map.slot }
    @inline(__always) static var none: HandleSet { HandleSet(slot: 0) }
    /// An empty set that copies share. Adding to a copy of `none` leaves the original empty.
    static func make() -> HandleSet { HandleSet(slot: Map<Element, Bool>.make().slot) }

    @inline(__always) var count: Int { map.count }
    @inline(__always) var isEmpty: Bool { map.isEmpty }
    @inline(__always) func contains(_ element: Element) -> Bool { map.has(element) }
    @inline(__always) func remove(_ element: Element) { map.remove(element) }

    /// Returns whether the element is new.
    @discardableResult
    mutating func insert(_ element: Element) -> Bool {
        if map.isNone { map = .make() }
        let before = map.count
        map[element] = true
        return map.count != before
    }

    @inline(__always) func removeAll() { map.removeAll() }
    /// Lets others use the storage of a set that nothing refers to any more.
    func discard() { map.discard() }
}

extension HandleSet: Sequence where Element: SlotValue {
    var keys: Slice<Element> { map.keys }

    struct Iterator: IteratorProtocol {
        fileprivate var entries: Map<Element, Bool>.Iterator
        mutating func next() -> Element? { entries.next()?.0 }
    }
    func makeIterator() -> Iterator { Iterator(entries: map.makeIterator()) }
}

extension HandleSet where Element == Text {
    /// A set that all threads read and none may change.
    static func shared(_ names: [String]) -> HandleSet {
        CurrentArena.shared {
            var set = HandleSet.make()
            for name in names { set.insert(Text(name)) }
            return set
        }
    }
}
