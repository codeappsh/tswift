/// The words and strings of a program that is being saved.
struct SavedWords {
    private(set) var words: [UInt32] = []
    private(set) var strings: [UInt8] = []
    private var known: [String: (UInt32, UInt32)] = [:]

    mutating func add(_ word: UInt32) { words.append(word) }
    mutating func add(_ number: Int) { words.append(UInt32(number)) }
    mutating func add(_ number: UInt64) {
        words.append(UInt32(truncatingIfNeeded: number))
        words.append(UInt32(truncatingIfNeeded: number >> 32))
    }
    mutating func add(_ nodes: [Node]) { words += nodes.map(\.raw) }
    mutating func add(_ text: Text) { add(text.string) }

    /// Most strings come back many times, and are kept once.
    mutating func add(_ string: String) {
        if known[string] == nil {
            known[string] = (UInt32(strings.count), UInt32(string.utf8.count))
            strings += string.utf8
        }
        let (start, count) = known[string].unsafelyUnwrapped
        words.append(start)
        words.append(count)
    }

    mutating func add(_ package: PackageID) {
        for part in [package.name, package.version, package.file, package.peers] { add(part.string) }
    }

    mutating func add(_ condition: SavedCondition) {
        add(condition.rule.rawValue)
        add(condition.path)
        add(condition.stamp.kind)
        for number in [condition.stamp.changed, condition.stamp.size, condition.stamp.number, condition.contents] { add(number) }
    }

    /// Room for something of which the content is not known yet.
    mutating func reserve(_ count: Int) -> Int {
        defer { words.append(contentsOf: repeatElement(0, count: count)) }
        return words.count
    }

    /// Moves the last `count` words, which start at `first`, to where room was reserved for them.
    mutating func moveEnd(_ count: Int, from first: Int, to start: Int) {
        precondition(words.count - first == count, "A saved file does not have the words it should")
        for index in 0..<count { words[start + index] = words[first + index] }
        words.removeLast(count)
    }

    /// Space after the last string, as texts are read 16 bytes at a time.
    mutating func finish() { strings += [UInt8](repeating: 0, count: 64) }
}
