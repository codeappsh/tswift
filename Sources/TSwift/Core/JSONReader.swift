/// Reads JSON. Configuration files may also have comments and commas at the end of lists.
struct JSONReader {
    private let bytes: UnsafeBufferPointer<UInt8>
    private let isLenient: Bool
    private var position = 0

    /// The value in a file, or nothing if it is not JSON.
    static func read(_ bytes: UnsafeBufferPointer<UInt8>, isLenient: Bool = false) -> JSONValue? {
        var reader = JSONReader(bytes: bytes, isLenient: isLenient)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { reader.position = 3 }
        guard let value = reader.value() else { return nil }
        reader.skipSpace()
        return reader.position == bytes.count ? value : nil
    }

    static func read(_ text: String, isLenient: Bool = false) -> JSONValue? {
        var text = text
        return text.withUTF8 { read($0, isLenient: isLenient) }
    }

    private init(bytes: UnsafeBufferPointer<UInt8>, isLenient: Bool) { (self.bytes, self.isLenient) = (bytes, isLenient) }

    private var current: UInt8 { position < bytes.count ? bytes[position] : 0 }

    private mutating func take(_ byte: Unicode.Scalar) -> Bool {
        guard current == UInt8(ascii: byte) else { return false }
        position += 1
        return true
    }

    private mutating func takeWord(_ word: StaticString) -> Bool {
        let length = word.utf8CodeUnitCount
        guard position + length <= bytes.count else { return false }
        for index in 0..<length where bytes[position + index] != word.utf8Start[index] { return false }
        position += length
        return true
    }

    private mutating func skipSpace() {
        while true {
            while current == 0x20 || current == 0x0A || current == 0x0D || current == 0x09 { position += 1 }
            guard isLenient, current == UInt8(ascii: "/") else { return }
            if takeWord("//") {
                while position < bytes.count, current != 0x0A { position += 1 }
            } else if takeWord("/*") {
                while position < bytes.count, !takeWord("*/") { position += 1 }
            } else {
                return
            }
        }
    }

    private mutating func value() -> JSONValue? {
        skipSpace()
        switch current {
        case UInt8(ascii: "\""): return string().map { .string($0) }
        case UInt8(ascii: "'") where isLenient: return string().map { .string($0) }
        case UInt8(ascii: "{"): return object()
        case UInt8(ascii: "["): return array()
        case UInt8(ascii: "t"): return takeWord("true") ? .bool(true) : nil
        case UInt8(ascii: "f"): return takeWord("false") ? .bool(false) : nil
        case UInt8(ascii: "n"): return takeWord("null") ? .null : nil
        default: return number()
        }
    }

    private mutating func object() -> JSONValue? {
        position += 1
        var members: [(name: String, value: JSONValue)] = []
        skipSpace()
        if take("}") { return .object(members) }
        while true {
            skipSpace()
            if isLenient, take("}") { return .object(members) }
            guard let name = string() else { return nil }
            skipSpace()
            guard take(":"), let value = value() else { return nil }
            members.append((name, value))
            skipSpace()
            if take("}") { return .object(members) }
            guard take(",") else { return nil }
        }
    }

    private mutating func array() -> JSONValue? {
        position += 1
        var elements: [JSONValue] = []
        skipSpace()
        if take("]") { return .array(elements) }
        while true {
            skipSpace()
            if isLenient, take("]") { return .array(elements) }
            guard let value = value() else { return nil }
            elements.append(value)
            skipSpace()
            if take("]") { return .array(elements) }
            guard take(",") else { return nil }
        }
    }

    private mutating func number() -> JSONValue? {
        let start = position
        while position < bytes.count, "+-.eE0123456789".utf8.contains(current) { position += 1 }
        return Double(String(decoding: bytes[start..<position], as: UTF8.self)).map { .number($0) }
    }

    // MARK: Strings

    private mutating func string() -> String? {
        let quote = current
        guard quote == UInt8(ascii: "\"") || isLenient && quote == UInt8(ascii: "'") else { return nil }
        position += 1
        let start = position
        while position < bytes.count, current != quote, current != UInt8(ascii: "\\") { position += 1 }
        guard position < bytes.count else { return nil }
        if current == quote {
            position += 1
            return String(decoding: bytes[start..<position - 1], as: UTF8.self)
        }
        return stringWithEscapes(Array(bytes[start..<position]), quote)
    }

    private mutating func stringWithEscapes(_ start: [UInt8], _ quote: UInt8) -> String? {
        var result = start
        while position < bytes.count {
            let byte = current
            position += 1
            if byte == quote { return String(decoding: result, as: UTF8.self) }
            if byte != UInt8(ascii: "\\") {
                result.append(byte)
                continue
            }
            guard let character = escape() else { return nil }
            result.append(contentsOf: String(character).utf8)
        }
        return nil
    }

    private mutating func escape() -> Unicode.Scalar? {
        let byte = current
        position += 1
        switch byte {
        case UInt8(ascii: "n"): return "\n"
        case UInt8(ascii: "t"): return "\t"
        case UInt8(ascii: "r"): return "\r"
        case UInt8(ascii: "b"): return "\u{8}"
        case UInt8(ascii: "f"): return "\u{c}"
        case UInt8(ascii: "u"):
            guard let unit = codeUnit() else { return nil }
            guard UTF16.isLeadSurrogate(unit) else { return Unicode.Scalar(unit) ?? "\u{fffd}" }
            guard takeWord("\\u"), let second = codeUnit(), UTF16.isTrailSurrogate(second) else { return "\u{fffd}" }
            return Unicode.Scalar(0x10000 + (UInt32(unit) - 0xD800) << 10 + UInt32(second) - 0xDC00)
        default: return Unicode.Scalar(byte)
        }
    }

    private mutating func codeUnit() -> UInt16? {
        guard position + 4 <= bytes.count else { return nil }
        defer { position += 4 }
        return UInt16(String(decoding: bytes[position..<position + 4], as: UTF8.self), radix: 16)
    }
}
