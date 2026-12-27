import Darwin

/// Numbers as JavaScript computes with them.
extension Double {
    /// `Number(text)`
    init(javaScript text: Text) {
        let trimmed = text.string.unicodeScalars.drop { Char(Int32($0.value)).isWhiteSpaceLike }
        let end = trimmed.lastIndex { !Char(Int32($0.value)).isWhiteSpaceLike }
        let content = end.map { String(trimmed[...$0]) } ?? ""
        self = Self.parse(content)
    }

    private static func parse(_ text: String) -> Double {
        switch text {
        case "": return 0
        case "Infinity", "+Infinity": return .infinity
        case "-Infinity": return -.infinity
        default: break
        }
        let bytes = Array(text.utf8)
        if bytes.count > 2, bytes[0] == UInt8(ascii: "0") {
            let digits = bytes.dropFirst(2)
            switch bytes[1] | 0x20 {
            case UInt8(ascii: "x"): return digits.allSatisfy { Char($0).isHexDigit } ? NumberText.value(text) : .nan
            case UInt8(ascii: "o"): return digits.allSatisfy { Char($0).isOctalDigit } ? NumberText.value(text) : .nan
            case UInt8(ascii: "b"): return digits.allSatisfy { $0 | 1 == UInt8(ascii: "1") } ? NumberText.value(text) : .nan
            default: break
            }
        }
        return isDecimal(bytes) ? strtod(text, nil) : .nan
    }

    private static func isDecimal(_ bytes: [UInt8]) -> Bool {
        var at = 0
        func skipSign() { if at < bytes.count, bytes[at] == UInt8(ascii: "+") || bytes[at] == UInt8(ascii: "-") { at += 1 } }
        func digits() -> Int {
            let start = at
            while at < bytes.count, Char(bytes[at]).isDigit { at += 1 }
            return at - start
        }
        skipSign()
        var count = digits()
        if at < bytes.count, bytes[at] == UInt8(ascii: ".") { at += 1; count += digits() }
        if count == 0 { return false }
        if at < bytes.count, bytes[at] | 0x20 == UInt8(ascii: "e") {
            at += 1
            skipSign()
            if digits() == 0 { return false }
        }
        return at == bytes.count
    }

    /// The 32-bit integer that JavaScript's bit operators see.
    var int32: Int32 {
        if let exact = Int32(exactly: self) { return exact }
        guard isFinite else { return 0 }
        let wrapped = rounded(.towardZero).truncatingRemainder(dividingBy: 4_294_967_296)
        return Int32(truncatingIfNeeded: Int64(wrapped))
    }
    private var shiftCount: Int32 { int32 & 31 }

    var bitwiseNOT: Double { Double(~int32) }
    func bitwiseAND(_ other: Double) -> Double { Double(int32 & other.int32) }
    func bitwiseOR(_ other: Double) -> Double { Double(int32 | other.int32) }
    func bitwiseXOR(_ other: Double) -> Double { Double(int32 ^ other.int32) }
    func leftShift(_ other: Double) -> Double { Double(int32 << other.shiftCount) }
    func signedRightShift(_ other: Double) -> Double { Double(int32 >> other.shiftCount) }
    func unsignedRightShift(_ other: Double) -> Double { Double(UInt32(bitPattern: int32) >> UInt32(other.shiftCount)) }
    func remainder(_ other: Double) -> Double { truncatingRemainder(dividingBy: other) }
    func exponentiate(_ other: Double) -> Double {
        abs(self) == 1 && other.isInfinite || other.isNaN ? .nan : pow(self, other)
    }
}

extension Text {
    init(number: Double) { self.init(NumberText.string(number)) }
}

/// Whether `name` is what JavaScript prints for some number: `1.5` is, `1.50` is not.
func isNumericName(_ name: Text) -> Bool {
    if let first = name.bytes.first, !Char(first).isDigit, first != UInt8(ascii: "-"), first != UInt8(ascii: "I"),
       first != UInt8(ascii: "N") { return false }
    return Text(number: Double(javaScript: name)) == name
}
