/// One Unicode code point, or -1 past the end of the text. Written as `"a"` in comparisons.
struct Char: ExpressibleByUnicodeScalarLiteral, Equatable, Comparable {
    let value: Int32

    @inline(__always) init(_ value: Int32) { self.value = value }
    @inline(__always) init(_ byte: UInt8) { value = Int32(byte) }
    @inline(__always) init(unicodeScalarLiteral scalar: Unicode.Scalar) { value = Int32(bitPattern: scalar.value) }

    static let end = Char(-1 as Int32)
    /// What invalid UTF-8 decodes to.
    @inline(__always) static var invalid: Char { "\u{FFFD}" }

    @inline(__always) static func == (a: Char, b: Char) -> Bool { a.value == b.value }
    @inline(__always) static func < (a: Char, b: Char) -> Bool { a.value < b.value }

    @inline(__always) var isEnd: Bool { value < 0 }
    @inline(__always) var isASCII: Bool { value >= 0 && value < 0x80 }

    /// Its UTF-8 bytes. A lone surrogate becomes the three bytes UTF-8 would use if it could.
    var utf8: [UInt8] {
        let v = UInt32(bitPattern: value)
        func tail(_ shift: UInt32) -> UInt8 { UInt8(0x80 | (v >> shift) & 0x3F) }
        switch value {
        case ..<0x80: return [UInt8(v)]
        case ..<0x800: return [UInt8(0xC0 | v >> 6), tail(0)]
        case ..<0x10000: return [UInt8(0xE0 | v >> 12), tail(6), tail(0)]
        case ...0x10FFFF: return [UInt8(0xF0 | v >> 18), tail(12), tail(6), tail(0)]
        default: return Char.invalid.utf8
        }
    }

    var string: String { String(decoding: utf8, as: UTF8.self) }
}

// MARK: Character classes

extension Char {
    @inline(__always) var isDigit: Bool { value >= 0x30 && value <= 0x39 }
    @inline(__always) var isOctalDigit: Bool { value >= 0x30 && value <= 0x37 }
    @inline(__always) var isASCIILetter: Bool { (value | 0x20) >= 0x61 && (value | 0x20) <= 0x7A }
    @inline(__always) var isHexDigit: Bool { isDigit || ((value | 0x20) >= 0x61 && (value | 0x20) <= 0x66) }
    @inline(__always) var isWordCharacter: Bool { isASCIILetter || isDigit || self == "_" }

    @inline(__always) var isLineBreak: Bool {
        value == 0x0A || value == 0x0D || value == 0x2028 || value == 0x2029
    }

    var isWhiteSpaceSingleLine: Bool {
        switch value {
        case 0x20, 0x09, 0x0B, 0x0C, 0x85, 0xA0, 0x1680, 0x2000...0x200B, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    var isWhiteSpaceLike: Bool { isWhiteSpaceSingleLine || isLineBreak }

    var isIdentifierStart: Bool {
        isASCIILetter || self == "_" || self == "$" || (value >= 0x80 && isIn(IdentifierRanges.start))
    }

    var isIdentifierPart: Bool {
        isWordCharacter || self == "$" || (value >= 0x80 && isIn(IdentifierRanges.part))
    }

    func isIdentifierPart(jsx: Bool) -> Bool { isIdentifierPart || (jsx && self == "-") }

    /// Binary search over first, last pairs.
    private func isIn(_ ranges: [UInt32]) -> Bool {
        let wanted = UInt32(bitPattern: value)
        var low = 0, high = ranges.count / 2
        while low < high {
            let middle = (low + high) / 2
            if wanted > ranges[middle * 2 + 1] { low = middle + 1 } else { high = middle }
        }
        return low < ranges.count / 2 && ranges[low * 2] <= wanted
    }
}

// MARK: Surrogates

extension Char {
    var isHighSurrogate: Bool { value >= 0xD800 && value < 0xDC00 }
    var isLowSurrogate: Bool { value >= 0xDC00 && value < 0xE000 }

    init(high: Char, low: Char) { value = (high.value - 0xD800) << 10 + (low.value - 0xDC00) + 0x10000 }

    var surrogatePair: (high: Char, low: Char) {
        let offset = value - 0x10000
        return (Char(0xD800 + offset >> 10), Char(0xDC00 + offset & 0x3FF))
    }
}

// MARK: Decoding

/// A code point and how many bytes it took; the size is 0 at the end of the text.
struct Decoded {
    let char: Char
    let size: Int
}

/// Decodes UTF-8 the way Go does: anything invalid is U+FFFD with size 1.
func decode(_ start: UInt, limit: UInt) -> Decoded {
    if start >= limit { return Decoded(char: .invalid, size: 0) }
    let first = Int32(loadByte(start))
    if first < 0x80 { return Decoded(char: Char(first), size: 1) }
    let available = limit - start
    func tail(_ offset: UInt) -> Int32? {
        guard offset < available else { return nil }
        let byte = Int32(loadByte(start + offset))
        return byte & 0xC0 == 0x80 ? byte & 0x3F : nil
    }
    let bad = Decoded(char: .invalid, size: 1)
    guard first >= 0xC2, first <= 0xF4, let a = tail(1) else { return bad }
    if first < 0xE0 { return Decoded(char: Char((first & 0x1F) << 6 | a), size: 2) }
    guard let b = tail(2) else { return bad }
    if first < 0xF0 {
        let value = (first & 0x0F) << 12 | a << 6 | b
        let isValid = value >= 0x800 && !(0xD800...0xDFFF).contains(value)
        return isValid ? Decoded(char: Char(value), size: 3) : bad
    }
    guard let c = tail(3) else { return bad }
    let value = (first & 0x07) << 18 | a << 12 | b << 6 | c
    return (0x10000...0x10FFFF).contains(value) ? Decoded(char: Char(value), size: 4) : bad
}

/// Decodes the code point that ends at `end`.
func decodeLast(before end: UInt, start: UInt) -> Decoded {
    if end <= start { return Decoded(char: .invalid, size: 0) }
    for size in 1...4 as ClosedRange<UInt> where end - start >= size && loadByte(end - size) & 0xC0 != 0x80 {
        let decoded = decode(end - size, limit: end)
        return decoded.size == Int(size) ? decoded : Decoded(char: .invalid, size: 1)
    }
    return Decoded(char: .invalid, size: 1)
}

/// Decodes one code point of a string value, which may hold a lone surrogate in three bytes.
func decodeStringValue(_ bytes: [UInt8]) -> Decoded {
    if bytes.count >= 3, bytes[0] == 0xED, bytes[1] >= 0xA0, bytes[1] <= 0xBF, bytes[2] & 0xC0 == 0x80 {
        return Decoded(char: Char(0xD000 | Int32(bytes[1] & 0x3F) << 6 | Int32(bytes[2] & 0x3F)), size: 3)
    }
    return bytes.withUnsafeBufferPointer { buffer in
        let start = UInt(bitPattern: buffer.baseAddress)
        return decode(start, limit: start + UInt(buffer.count))
    }
}
