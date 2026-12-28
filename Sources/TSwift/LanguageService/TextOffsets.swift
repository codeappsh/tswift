/// Turns places in a text from bytes into UTF-16 units, and back.
struct TextOffsets {
    private let source: SourceText
    init(_ source: SourceText) { self.source = source }

    /// How many UTF-16 units the character has that starts with this byte. None for the bytes after the first.
    private static func units(_ byte: UInt8) -> Int { byte & 0xC0 == 0x80 ? 0 : byte >= 0xF0 ? 2 : 1 }

    func utf16(_ end: Int) -> Int {
        var count = 0
        for pos in 0..<min(end, source.count) { count += Self.units(source[pos]) }
        return count
    }

    func byte(at offset: Int) -> Int {
        var (pos, count) = (0, 0)
        while pos < source.count, count < offset || Self.units(source[pos]) == 0 {
            count += Self.units(source[pos])
            pos += 1
        }
        return pos
    }
}
