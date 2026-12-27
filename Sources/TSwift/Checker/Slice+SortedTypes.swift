extension Slice where Element == Type {
    /// Merges the end of a list, which is in order by itself, into the part before, and leaves out what is twice.
    ///
    /// Unions keep their types in order, so putting them together never takes a full sort. Most often everything new
    /// comes after everything else, which takes one comparison to find out.
    @inline(__always)
    func mergingSortedEnd(from start: Int) -> Slice {
        if start == 0 || start == count { return self }
        if compareTypes(self[start &- 1], self[start]) < 0 { return self }
        return start == count &- 1 ? withLastInOrder() : merged(from: start)
    }

    /// Moves a single new type to its place, found by halves.
    @inline(never)
    private func withLastInOrder() -> Slice {
        let last = count &- 1
        let type = self[last]
        var (low, high) = (0, last)
        while low < high {
            let middle = (low &+ high) / 2
            let order = compareTypes(type, self[middle])
            if order == 0 { return prefix(last) }
            if order < 0 { high = middle } else { low = middle &+ 1 }
        }
        var position = last
        while position > low {
            self[position] = self[position &- 1]
            position &-= 1
        }
        self[low] = type
        return self
    }

    @inline(never)
    private func merged(from start: Int) -> Slice {
        // The part before is seldom needed in full: what is less than all that is new stays where it is.
        var first = start
        while first > 0, compareTypes(self[start], self[first &- 1]) < 0 { first &-= 1 }
        let old = slice(first, start).cloned(), new = slice(start, count).cloned()
        var (i, j, end) = (0, 0, first)
        func add(_ type: Type) {
            if end > 0, self[end &- 1] == type { return }
            self[end] = type
            end &+= 1
        }
        while i < old.count, j < new.count {
            // Of equal ones, the old one stays first.
            if compareTypes(new[j], old[i]) < 0 {
                add(new[j])
                j &+= 1
            } else {
                add(old[i])
                i &+= 1
            }
        }
        while i < old.count {
            add(old[i])
            i &+= 1
        }
        while j < new.count {
            add(new[j])
            j &+= 1
        }
        return prefix(end)
    }
}
