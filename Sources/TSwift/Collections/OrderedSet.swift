/// A list without repeats, in the order things were added. A map joins it once it is long.
struct OrderedSet<Element: Handle & MapKey> {
    var values = Slice<Element>.none
    var valuesByKey = Map<Element, Bool>.none

    /// How long the list can get before looking through it is slower than a map.
    private static var scanLimit: Int { 16 }

    @inline(__always)
    func contains(_ value: Element) -> Bool {
        valuesByKey.isNone ? values.contains(value) : valuesByKey.has(value)
    }

    /// Adds a value that is known not to be in the list.
    @inline(__always)
    mutating func add(_ value: Element) {
        values.append(value)
        if valuesByKey.exists { valuesByKey[value] = true } else if values.count > Self.scanLimit { makeMap() }
    }

    private mutating func makeMap() {
        valuesByKey = .make()
        for value in values { valuesByKey[value] = true }
    }

    /// Puts a value that is not in the list where another one is.
    @discardableResult
    mutating func replace(_ old: Element, _ new: Element) -> Bool {
        guard contains(old) else { return false }
        values[values.index(of: old)] = new
        if valuesByKey.exists {
            valuesByKey.remove(old)
            valuesByKey[new] = true
        }
        return true
    }
}
