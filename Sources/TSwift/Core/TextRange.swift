struct TextRange: Hashable, Sendable {
    var pos: Int
    var end: Int
    @inline(__always) init(_ pos: Int, _ end: Int) { self.pos = pos; self.end = end }
    var count: Int { end - pos }

    static let none = TextRange(0, 0)

    /// Whether a position is in the range or right at its end.
    @inline(__always) func containsInclusive(_ position: Int) -> Bool { pos <= position && position <= end }
    @inline(__always) func containedBy(_ other: TextRange) -> Bool { other.pos <= pos && end <= other.end }
}

/// Orders ranges by start, and then by end.
func compareTextRanges(_ a: TextRange, _ b: TextRange) -> Int {
    a.pos != b.pos ? a.pos - b.pos : a.end - b.end
}
