extension Slice {
    @inline(__always)
    func some(_ test: (Element) -> Bool) -> Bool {
        for element in self where test(element) { return true }
        return false
    }

    @inline(__always)
    func every(_ test: (Element) -> Bool) -> Bool {
        for element in self where !test(element) { return false }
        return true
    }

    @inline(__always)
    func findIndex(_ test: (Element) -> Bool) -> Int {
        for index in 0..<count where test(self[index]) { return index }
        return -1
    }

    @inline(__always)
    func findLastIndex(_ test: (Element) -> Bool) -> Int {
        var index = count &- 1
        while index >= 0, !test(self[index]) { index &-= 1 }
        return index
    }

    @inline(__always)
    func countWhere(_ test: (Element) -> Bool) -> Int {
        var total = 0
        for element in self where test(element) { total &+= 1 }
        return total
    }

    /// Orders two lists by their first difference, then by length.
    func compare(_ other: Slice, _ order: (Element, Element) -> Int) -> Int {
        for index in 0..<Swift.min(count, other.count) {
            let result = order(self[index], other[index])
            if result != 0 { return result }
        }
        return count &- other.count
    }

    /// Where an element equal to `target` is, or belongs, in a sorted list.
    @inline(__always)
    func binarySearch<Target>(_ target: Target, _ order: (Element, Target) -> Int) -> (Int, Bool) {
        var (low, high) = (0, count)
        while low < high {
            let middle = (low &+ high) &>> 1
            if order(self[middle], target) < 0 { low = middle &+ 1 } else { high = middle }
        }
        return (low, low < count && order(self[low], target) == 0)
    }
}

extension Slice where Element: Handle {
    @inline(__always)
    func find(_ test: (Element) -> Bool) -> Element {
        for element in self where test(element) { return element }
        return .none
    }

    @inline(__always)
    func firstNonNil<Result: Handle>(_ transform: (Element) -> Result) -> Result {
        for element in self {
            let result = transform(element)
            if result.exists { return result }
        }
        return .none
    }

    @inline(__always) var first: Element { isEmpty ? .none : self[0] }
    @inline(__always) var last: Element { isEmpty ? .none : self[count &- 1] }
    @inline(__always) func element(at index: Int) -> Element { index >= 0 && index < count ? self[index] : .none }
}

extension Slice where Element: Equatable {
    @inline(__always)
    func index(of element: Element) -> Int {
        for index in 0..<count where self[index] == element { return index }
        return -1
    }

    @inline(__always) func contains(_ element: Element) -> Bool { index(of: element) >= 0 }

    func elementsEqual(_ other: Slice) -> Bool {
        if count != other.count { return false }
        if start == other.start { return true }
        for index in 0..<count where self[index] != other[index] { return false }
        return true
    }
}

/// Whether two lists are one and the same.
@inline(__always)
func same<Element>(_ a: Slice<Element>, _ b: Slice<Element>) -> Bool {
    a.count == b.count && (a.isEmpty || a.start == b.start)
}
