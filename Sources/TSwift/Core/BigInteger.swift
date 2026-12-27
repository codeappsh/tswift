/// The integers of JavaScript's `bigint`, as their decimal digits.
extension BigIntText {
    /// Zeros in front do not count, and zero has no digits at all.
    init(digits: Text, isNegative: Bool) {
        let start = digits.bytes.firstIndex { $0 != 0x30 } ?? digits.count
        self.digits = digits.dropFirst(start)
        self.isNegative = isNegative && start < digits.count
    }

    /// From what is written in source: decimal, or binary, octal or hexadecimal after `0b`, `0o` or `0x`.
    init(literal: Text, isNegative: Bool = false) {
        let text = literal.trimmingSuffix(Text("n"))
        let radix = text.radixOfPrefix
        self.init(digits: radix == 10 ? text : Self.decimal(text.dropFirst(2), radix), isNegative: isNegative)
    }

    init(signedLiteral text: Text) {
        let isNegative = text.hasPrefix(Text("-"))
        self.init(literal: isNegative ? text.dropFirst(1) : text, isNegative: isNegative)
    }

    var text: Text {
        if digits.isEmpty { return Text("0") }
        return isNegative ? Text("-") + digits : digits
    }

    func compare(_ other: BigIntText) -> Int {
        if sign != other.sign { return TSwift.compare(sign, other.sign) }
        let sizes = TSwift.compare(digits.count, other.digits.count)
        let order = sizes != 0 ? sizes : digits.compare(other.digits)
        return isNegative ? -order : order
    }

    private var sign: Int { digits.isEmpty ? 0 : isNegative ? -1 : 1 }

    /// Multiplies and adds digit by digit, in parts of nine decimal digits, the lowest first.
    private static func decimal(_ digits: Text, _ radix: UInt64) -> Text {
        var parts: [UInt64] = [0]
        for byte in digits.bytes {
            var carry = byte.digitValue
            for index in parts.indices {
                let value = parts[index] * radix + carry
                parts[index] = value % 1_000_000_000
                carry = value / 1_000_000_000
            }
            if carry > 0 { parts.append(carry) }
        }
        let lower = parts.dropLast().reversed().map { part in
            let digits = String(part)
            return String(repeating: "0", count: 9 - digits.count) + digits
        }
        return Text(String(parts[parts.count - 1]) + lower.joined())
    }
}

extension Text {
    fileprivate var radixOfPrefix: UInt64 {
        guard count > 2, self[0] == UInt8(ascii: "0") else { return 10 }
        switch self[1] | 0x20 {
        case UInt8(ascii: "b"): return 2
        case UInt8(ascii: "o"): return 8
        case UInt8(ascii: "x"): return 16
        default: return 10
        }
    }

    /// Whether `BigInt` accepts this text. If it must round-trip, only as the text that comes back.
    func isBigInt(roundTrips: Bool) -> Bool {
        let digits = hasPrefix(Text("-")) ? dropFirst(1) : self
        let radix = digits.radixOfPrefix
        let start = radix == 10 ? 0 : 2
        guard digits.count > start, digits.bytes[start...].allSatisfy({ $0.isDigit(radix) }) else { return false }
        if radix == 10, digits.count > 1, digits[0] == UInt8(ascii: "0") { return false }
        return !roundTrips || BigIntText(signedLiteral: self).text == self
    }
}

extension UInt8 {
    fileprivate var digitValue: UInt64 { UInt64(self < 0x40 ? self - 0x30 : (self | 0x20) - 0x61 + 10) }

    fileprivate func isDigit(_ radix: UInt64) -> Bool {
        let isLetter = (0x61...0x66).contains(self | 0x20)
        return ((0x30...0x39).contains(self) || isLetter) && digitValue < radix
    }
}
