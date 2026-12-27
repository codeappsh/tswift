/// Lists made from other lists.
extension Slice {
    /// This list a number of times over.
    func repeated(_ times: Int) -> Slice {
        var result = Slice(capacity: count * times)
        for _ in 0..<Swift.max(times, 0) { result.append(contentsOf: self) }
        return result
    }

    /// A copy with one element changed.
    func replacing(_ index: Int, with element: Element) -> Slice {
        let result = cloned()
        result[index] = element
        return result
    }

    func findLast(_ matches: (Element) -> Bool) -> Element {
        let index = findLastIndex(matches)
        return index < 0 ? Element(slot: 0) : self[index]
    }
}

extension Slice where Element: Equatable {
    /// The first of each element.
    func withoutRepeats() -> Slice {
        var result = Slice(capacity: count)
        for element in self where !result.contains(element) { result.append(element) }
        return result
    }
}

extension Slice where Element == Text {
    func sorted() -> Slice {
        let result = cloned()
        result.sort { $0.compare($1) }
        return result
    }

    /// Orders lists by their first difference, and then by length.
    func compare(_ other: Slice) -> Int {
        for index in 0..<Swift.min(count, other.count) {
            let order = self[index].compare(other[index])
            if order != 0 { return order }
        }
        return count - other.count
    }
}

/// The least and the greatest that `measure` finds, or zeros for an empty list.
func minAndMax<Element: SlotValue>(_ list: Slice<Element>, _ measure: (Element) -> Int) -> (Int, Int) {
    guard !list.isEmpty else { return (0, 0) }
    var (least, greatest) = (Int.max, Int.min)
    for element in list {
        let value = measure(element)
        least = min(least, value)
        greatest = max(greatest, value)
    }
    return (least, greatest)
}
