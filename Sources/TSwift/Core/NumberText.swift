import Darwin

/// Number literals in the text form JavaScript would print them, which is how literal types compare.
enum NumberText {
    /// `Number(text).toString()` for a literal the scanner already checked.
    static func canonical(_ text: String) -> String { string(value(text)) }

    static func value(_ text: String) -> Double {
        let prefix = text.prefix(2).lowercased()
        switch prefix {
        case "0x": return Double("0x" + text.dropFirst(2)) ?? .nan
        case "0b": return Double("0x" + hexDigits(text.dropFirst(2), bitsPerDigit: 1)) ?? .nan
        case "0o": return Double("0x" + hexDigits(text.dropFirst(2), bitsPerDigit: 3)) ?? .nan
        default: return strtod(text, nil)
        }
    }

    /// Regroups binary or octal digits as hex so the C library can round them correctly.
    private static func hexDigits(_ digits: Substring, bitsPerDigit: Int) -> String {
        var bits: [UInt8] = []
        for digit in digits.utf8 {
            for bit in (0..<bitsPerDigit).reversed() { bits.append((digit - 48) >> UInt8(bit) & 1) }
        }
        bits.insert(contentsOf: repeatElement(0, count: (4 - bits.count % 4) % 4), at: 0)
        return stride(from: 0, to: bits.count, by: 4).map {
            String(bits[$0] << 3 | bits[$0 + 1] << 2 | bits[$0 + 2] << 1 | bits[$0 + 3], radix: 16)
        }.joined()
    }

    /// https://tc39.es/ecma262/#sec-numeric-types-number-tostring
    static func string(_ number: Double) -> String {
        if number.isNaN { return "NaN" }
        if number.isInfinite { return number < 0 ? "-Infinity" : "Infinity" }
        if abs(number) <= 9_007_199_254_740_991, number == number.rounded() { return String(Int64(number)) }
        let sign = number < 0 ? "-" : ""
        let (digits, point) = shortestDigits(abs(number))
        return sign + layOut(digits, point)
    }

    /// The shortest digits that read back as the same number, and where the decimal point goes in them.
    private static func shortestDigits(_ number: Double) -> (digits: [Character], point: Int) {
        let parts = number.description.split(separator: "e")
        let mantissa = parts[0].split(separator: ".")
        let exponent = parts.count > 1 ? Int(parts[1])! : 0
        let fraction = mantissa.count > 1 ? mantissa[1] : ""
        var digits = Array(mantissa[0] + fraction)
        var point = mantissa[0].count + exponent
        while digits.count > 1, digits.first == "0" { digits.removeFirst(); point -= 1 }
        while digits.count > 1, digits.last == "0" { digits.removeLast() }
        return (digits, point)
    }

    private static func layOut(_ digits: [Character], _ point: Int) -> String {
        let text = String(digits)
        if point >= digits.count && point <= 21 { return text + String(repeating: "0", count: point - digits.count) }
        if point > 0 && point <= 21 { return String(digits[..<point]) + "." + String(digits[point...]) }
        if point > -6 && point <= 0 { return "0." + String(repeating: "0", count: -point) + text }
        let exponent = point - 1
        let fraction = digits.count > 1 ? "." + String(digits[1...]) : ""
        return "\(digits[0])\(fraction)e\(exponent < 0 ? "-" : "+")\(abs(exponent))"
    }

    /// A bigint literal without its `n`, in base 10.
    static func decimalBigInt(_ literal: String) -> String {
        let text = literal.hasSuffix("n") ? literal.dropLast() : literal[...]
        let radix: UInt64? = switch text.prefix(2).lowercased() {
        case "0b": 2
        case "0o": 8
        case "0x": 16
        default: nil
        }
        guard let radix else {
            let trimmed = text.drop { $0 == "0" }
            return trimmed.isEmpty ? "0" : String(trimmed)
        }
        return decimal(text.dropFirst(2).compactMap { $0.hexDigitValue.map(UInt64.init) }, radix: radix)
    }

    private static func decimal(_ digits: [UInt64], radix: UInt64) -> String {
        let limbBase: UInt64 = 1_000_000_000
        var limbs: [UInt64] = [0]
        for digit in digits {
            var carry = digit
            for index in limbs.indices {
                let value = limbs[index] * radix + carry
                limbs[index] = value % limbBase
                carry = value / limbBase
            }
            if carry > 0 { limbs.append(carry) }
        }
        let rest = limbs.dropLast().reversed().map { limb in
            String(repeating: "0", count: 9 - String(limb).count) + String(limb)
        }
        return String(limbs.last!) + rest.joined()
    }
}
