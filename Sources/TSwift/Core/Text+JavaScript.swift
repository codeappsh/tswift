/// Strings as JavaScript has them, where half of a surrogate pair can be on its own. See `decodeStringValue`.
extension Text {
    /// The code point that starts at a position, and how many bytes it takes.
    func decodedValue(at index: Int) -> Decoded {
        let first = self[index]
        if first < 0x80 { return Decoded(char: Char(Int32(first)), size: 1) }
        return decodeStringValue(Array(bytes[index..<Swift.min(index + 4, count)]))
    }

    private var isASCII: Bool { bytes.allSatisfy { $0 < 0x80 } }
    private static var surrogateLead: UInt8 { 0xED }

    /// Joins halves of a surrogate pair that ended up next to each other.
    var combiningSurrogates: Text {
        guard contains(Self.surrogateLead) else { return self }
        var result = TextBuilder()
        var index = 0
        while index < count {
            let current = decodedValue(at: index)
            let next = index + current.size
            if current.char.isHighSurrogate, next < count {
                let low = decodedValue(at: next)
                if low.char.isLowSurrogate {
                    result.append(Char(high: current.char, low: low.char))
                    index = next + low.size
                    continue
                }
            }
            result.append(slice(index, next))
            index = next
        }
        return result.text
    }

    // MARK: Case

    var javaScriptUppercased: Text {
        if isASCII { return mapBytes { (0x61...0x7A).contains($0) ? $0 - 0x20 : $0 } }
        return mapScalars { scalar, _ in scalar.properties.uppercaseMapping }
    }

    var javaScriptLowercased: Text {
        if isASCII { return mapBytes { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 } }
        return mapScalars { scalar, index in
            scalar == "Σ" && isFinalSigma(at: index) ? "ς" : scalar.properties.lowercaseMapping
        }
    }

    private func mapBytes(_ change: (UInt8) -> UInt8) -> Text {
        bytes.map(change).withUnsafeBytes { Text(copying: $0) }
    }

    /// Leaves lone surrogates as they are.
    private func mapScalars(_ change: (Unicode.Scalar, Int) -> String) -> Text {
        var result = TextBuilder()
        var index = 0
        while index < count {
            let current = decodedValue(at: index)
            if let scalar = current.scalar { result.append(change(scalar, index)) } else { result.append(slice(index, index + current.size)) }
            index += current.size
        }
        return result.text
    }

    /// A sigma that ends a word: a letter comes before it and none after, not counting marks.
    private func isFinalSigma(at index: Int) -> Bool {
        func startsWithLetter(_ scalars: some Sequence<Unicode.Scalar>) -> Bool {
            scalars.first { !$0.properties.isCaseIgnorable }?.properties.isCased ?? false
        }
        return startsWithLetter(prefix(index).string.unicodeScalars.reversed())
            && !startsWithLetter(dropFirst(index + 2).string.unicodeScalars)
    }

    // MARK: As source text

    /// How the value is written between quotes, with what cannot be there escaped.
    func escaped(quote: UInt8, keepsUnicode: Bool = true) -> Text {
        var result = TextBuilder()
        var index = 0
        while index < count {
            let current = decodedValue(at: index)
            let next = index + current.size
            let nextIsDigit = next < count && (0x30...0x39).contains(self[next])
            if quote == UInt8(ascii: "`") && (current.char == "\n" || current.char == "$") {
                let needsEscape = current.char == "$" && next < count && self[next] == UInt8(ascii: "{")
                result.append(needsEscape ? "\\$" : slice(index, next).string)
            } else if let escape = current.char.escape(quote: quote, nextIsDigit: nextIsDigit) {
                result.append(escape)
            } else if !keepsUnicode, current.char.value > 0x7F, let scalar = current.scalar {
                for unit in String(scalar).utf16 { result.append(Char.unicodeEscape(Int32(unit))) }
            } else {
                result.append(slice(index, next))
            }
            index = next
        }
        return result.text
    }
}

extension Decoded {
    var scalar: Unicode.Scalar? { Unicode.Scalar(UInt32(bitPattern: char.value)) }
}

extension Char {
    fileprivate static func unicodeEscape(_ value: Int32) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return "\\u" + String(repeating: "0", count: 4 - digits.count) + digits
    }

    fileprivate func escape(quote: UInt8, nextIsDigit: Bool) -> String? {
        if value == Int32(quote) { return "\\" + String(Unicode.Scalar(quote)) }
        switch value {
        case 0: return nextIsDigit ? "\\x00" : "\\0"
        case 0x08: return "\\b"
        case 0x09: return "\\t"
        case 0x0A: return "\\n"
        case 0x0B: return "\\v"
        case 0x0C: return "\\f"
        case 0x0D: return "\\r"
        case 0x5C: return "\\\\"
        case ..<0x20, 0x85, 0x2028, 0x2029, 0xD800...0xDFFF:
            return Self.unicodeEscape(value)
        default: return nil
        }
    }
}
