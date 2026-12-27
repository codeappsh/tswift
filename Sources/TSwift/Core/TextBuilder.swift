/// Bytes of a text that is being put together.
struct TextBuilder {
    private var bytes: [UInt8] = []

    var count: Int { bytes.count }
    var text: Text { bytes.withUnsafeBytes { Text(copying: $0) } }

    mutating func append(_ text: Text) { bytes.append(contentsOf: text.bytes) }
    mutating func append(_ string: String) { bytes.append(contentsOf: string.utf8) }
    mutating func append(_ byte: UInt8) { bytes.append(byte) }
    mutating func append(_ char: Char) { bytes.append(contentsOf: char.utf8) }
    /// Texts are hashed and copied 16 bytes at a time, so they need room behind them.
    func withPaddedBytes<Result>(_ body: (UInt, Int) -> Result) -> Result {
        (bytes + Array(repeating: 0, count: 16)).withUnsafeBytes { body(UInt(bitPattern: $0.baseAddress), count) }
    }

    mutating func removeAll() { bytes.removeAll(keepingCapacity: true) }
}
