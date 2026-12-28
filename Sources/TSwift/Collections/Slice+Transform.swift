extension Slice {
    /// Lets others use the room of a list. It has to come from this checker, start where it was made, and nothing may
    /// refer to it any more.
    func discard() {
        if start > 1 { CurrentArena.reuseShort(start &- 1, slots: capacity &+ 1) }
    }

    /// Like `append`, for a list that nothing else refers to yet: what it outgrows is used again.
    @inline(__always)
    mutating func push(_ element: Element) {
        if _slowPath(count == capacity) {
            let outgrown = self
            append(element)
            outgrown.discard()
        } else {
            append(element)
        }
    }

    /// This list without the room it does not need, once it is complete. For the same kind of list as `push`.
    func trimmed() -> Slice {
        // The room of a long list is not used again, so a copy would only add to it.
        if capacity &- count < 2 || isEmpty || capacity &+ 1 >= Arena.shortSizes { return self }
        let exact = copied()
        discard()
        return exact
    }

    /// A copy with one more element and no room for others, for lists in records: those forget what room they had.
    func adding(_ element: Element) -> Slice {
        var result = Slice(capacity: count &+ 1)
        result.append(contentsOf: self)
        result.append(element)
        return result
    }
}

extension Slice {
    @inline(__always)
    func mapped<Result: SlotValue>(_ transform: (Element) -> Result) -> Slice<Result> {
        if isEmpty { return .none }
        var result = Slice<Result>(capacity: count)
        for element in self { result.append(transform(element)) }
        return result
    }

    @inline(__always)
    func mappedWithIndex<Result: SlotValue>(_ transform: (Element, Int) -> Result) -> Slice<Result> {
        if isEmpty { return .none }
        var result = Slice<Result>(capacity: count)
        for index in 0..<count { result.append(transform(self[index], index)) }
        return result
    }

    @inline(__always)
    func mappedNonNil<Result: Handle>(_ transform: (Element) -> Result) -> Slice<Result> {
        var result = Slice<Result>.none
        for element in self {
            let mapped = transform(element)
            if mapped.exists { result.append(mapped) }
        }
        return result
    }

    @inline(__always)
    func flatMapped<Result: SlotValue>(_ transform: (Element) -> Slice<Result>) -> Slice<Result> {
        var result = Slice<Result>.none
        for element in self { result.append(contentsOf: transform(element)) }
        return result
    }

    /// The elements that pass. This list itself if all do.
    @inline(__always)
    func filtered(_ test: (Element) -> Bool) -> Slice {
        for index in 0..<count where !test(self[index]) {
            var result = prefix(index).copied()
            for rest in (index &+ 1)..<Swift.max(count, index &+ 1) where test(self[rest]) { result.append(self[rest]) }
            return result
        }
        return self
    }

    func cloned() -> Slice { copied() }

    /// Closes the gap in place, and clears what is left over at the end.
    func deleting(_ from: Int, _ to: Int) -> Slice {
        if from == to { return self }
        for index in to..<count { self[from &+ index &- to] = self[index] }
        let kept = count &- (to &- from)
        dropFirst(kept).removeAll()
        return prefix(kept)
    }

    func inserting(_ element: Element, at index: Int) -> Slice {
        var result = self
        result.append(element)
        var position = result.count &- 1
        while position > index {
            result[position] = result[position &- 1]
            position &-= 1
        }
        result[index] = element
        return result
    }

    func appending(_ element: Element) -> Slice {
        var result = self
        result.append(element)
        return result
    }

    func appending(contentsOf other: Slice) -> Slice {
        var result = self
        result.append(contentsOf: other)
        return result
    }

    /// Both lists in one. A list that has nothing to add is returned as it is.
    func concatenated(with other: Slice) -> Slice {
        if other.isEmpty { return self }
        if isEmpty { return other }
        var result = Slice(capacity: count &+ other.count)
        result.append(contentsOf: self)
        result.append(contentsOf: other)
        return result
    }

    /// Sets every element to nothing.
    func removeAll() { elements.update(repeating: 0) }

    @discardableResult
    func copy(from other: Slice) -> Int {
        let count = Swift.min(count, other.count)
        Heap.pointer(start).copyMemory(from: Heap.pointer(other.start), byteCount: count &* 4)
        return count
    }

    func reverse() {
        var (low, high) = (0, count &- 1)
        while low < high {
            (self[low], self[high]) = (self[high], self[low])
            low &+= 1
            high &-= 1
        }
    }

    /// Sorts in place, keeping equal elements in order. Most lists here are short, and nearly sorted.
    @inline(__always)
    func sort(_ order: (Element, Element) -> Int) {
        if count > 24 {
            var elements = elements
            elements.sort { order(Element(slot: $0), Element(slot: $1)) < 0 }
            return
        }
        for index in 1..<Swift.max(count, 1) {
            let element = self[index]
            var position = index
            while position > 0, order(element, self[position &- 1]) < 0 {
                self[position] = self[position &- 1]
                position &-= 1
            }
            self[position] = element
        }
    }
}

extension Slice where Element: Equatable {
    func appendingIfUnique(_ element: Element) -> Slice { contains(element) ? self : appending(element) }

    /// This list itself if nothing changes.
    @inline(__always)
    func sameMapped(_ transform: (Element) -> Element) -> Slice {
        for index in 0..<count {
            let mapped = transform(self[index])
            if mapped == self[index] { continue }
            var result = Slice(capacity: count)
            result.append(contentsOf: prefix(index))
            result.append(mapped)
            for rest in (index &+ 1)..<Swift.max(count, index &+ 1) { result.append(transform(self[rest])) }
            return result
        }
        return self
    }
}
