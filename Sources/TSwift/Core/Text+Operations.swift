/// Making and taking apart text. Every result is a new piece of text, so this is not for hot paths.
extension Text {
    init(_ string: String) {
        var string = string
        self = string.withUTF8 { Text(copying: UnsafeRawBufferPointer($0)) }
    }

    init(number: Int) { self.init(String(number)) }

    init(copying bytes: UnsafeRawBufferPointer) {
        if bytes.isEmpty {
            self = .none
            return
        }
        // Hashing reads whole blocks, so the bytes need room behind them.
        self = withUnsafeTemporaryAllocation(byteCount: bytes.count + 32, alignment: 16) { room in
            room.copyMemory(from: bytes)
            room.storeBytes(of: SIMD32<UInt8>(), toByteOffset: bytes.count, as: SIMD32<UInt8>.self)
            let start = UInt(bitPattern: room.baseAddress)
            return InternTable.shared.intern(start, bytes.count, TextHash.of(start, bytes.count))
        }
    }

    static func + (a: Text, b: Text) -> Text {
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return withUnsafeTemporaryAllocation(byteCount: a.count + b.count, alignment: 1) { room in
            room.copyMemory(from: a.bytes)
            UnsafeMutableRawBufferPointer(rebasing: room[a.count...]).copyMemory(from: b.bytes)
            return Text(copying: UnsafeRawBufferPointer(room))
        }
    }
    static func += (a: inout Text, b: Text) { a = a + b }

    func slice(_ from: Int, _ to: Int) -> Text { Text(copying: UnsafeRawBufferPointer(rebasing: bytes[from..<to])) }
    func prefix(_ count: Int) -> Text { slice(0, count) }
    func dropFirst(_ count: Int) -> Text { slice(count, self.count) }

    func hasPrefix(_ prefix: Text) -> Bool { count >= prefix.count && bytesEqual(start, prefix.start, prefix.count) }
    func hasSuffix(_ suffix: Text) -> Bool {
        count >= suffix.count && bytesEqual(start &+ UInt(count - suffix.count), suffix.start, suffix.count)
    }
    func trimmingPrefix(_ prefix: Text) -> Text { hasPrefix(prefix) ? dropFirst(prefix.count) : self }
    func trimmingSuffix(_ suffix: Text) -> Text { hasSuffix(suffix) ? self.prefix(count - suffix.count) : self }

    /// Where `part` first occurs, or -1.
    func index(of part: Text) -> Int {
        var at = 0
        while at + part.count <= count {
            if bytesEqual(start &+ UInt(at), part.start, part.count) { return at }
            at += 1
        }
        return -1
    }
    func index(of byte: UInt8) -> Int { bytes.firstIndex(of: byte) ?? -1 }
    func index(of byte: Int) -> Int { index(of: UInt8(byte)) }
    func contains(_ part: Text) -> Bool { index(of: part) >= 0 }
    func contains(_ byte: UInt8) -> Bool { index(of: byte) >= 0 }

    /// Orders by bytes: negative, zero or positive.
    func compare(_ other: Text) -> Int {
        if self == other { return 0 }
        for index in 0..<Swift.min(count, other.count) where self[index] != other[index] {
            return Int(self[index]) - Int(other[index])
        }
        return count - other.count
    }

    static func < (a: Text, b: Text) -> Bool { a.compare(b) < 0 }
}

extension Slice<Text> {
    func joined(_ separator: Text) -> Text { Text(map(\.string).joined(separator: separator.string)) }
}

/// Text as a pattern in a `switch`.
func ~= (pattern: StaticString, text: Text) -> Bool { text == pattern }

extension Text {
    func equalsIgnoringCase(_ other: Text) -> Bool { string.lowercased() == other.string.lowercased() }
    var lowercased: Text { Text(string.lowercased()) }
    var uppercased: Text { Text(string.uppercased()) }
    func repeated(_ count: Int) -> Text { Text(String(repeating: string, count: count)) }

    /// The position of the last `part`, or -1.
    func lastIndex(of part: Text) -> Int {
        var at = count - part.count
        while at >= 0, !bytesEqual(start + UInt(at), part.start, part.count) { at -= 1 }
        return at
    }

    init(scalar: Int) { self.init(String(Unicode.Scalar(UInt32(scalar)).map(Character.init) ?? "\u{FFFD}")) }
}
