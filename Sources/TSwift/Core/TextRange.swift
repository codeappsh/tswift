struct TextRange: Hashable, Sendable {
    var pos: Int
    var end: Int
    @inline(__always) init(_ pos: Int, _ end: Int) { self.pos = pos; self.end = end }
    var count: Int { end - pos }
}
