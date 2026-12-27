/// Puts together the text of a type: indents lines and holds back semicolons that may not be wanted.
struct TypeWriter {
    enum LineBreak { case newLine, space, nothing }

    let lineBreak: LineBreak
    /// Whether a semicolon at the very end is left out.
    let dropsLastSemicolon: Bool
    var indent = 0
    private var bytes: [UInt8] = []
    private var isAtLineStart = true
    private var hasPendingSemicolon = false

    init(lineBreak: LineBreak, dropsLastSemicolon: Bool) {
        self.lineBreak = lineBreak
        self.dropsLastSemicolon = dropsLastSemicolon
        bytes.reserveCapacity(128)
    }

    var text: Text { bytes.withUnsafeBytes { Text(copying: $0) } }
    var count: Int { bytes.count }

    func text(cutTo length: Int) -> Text { text.prefix(length) + Text("...") }

    mutating func write(_ text: StaticString) {
        start()
        bytes.append(contentsOf: UnsafeBufferPointer(start: text.utf8Start, count: text.utf8CodeUnitCount))
    }

    mutating func write(_ text: Text) {
        guard !text.isEmpty else { return }
        start()
        bytes.append(contentsOf: text.bytes)
    }

    mutating func write(_ kind: Kind) {
        start()
        bytes.append(contentsOf: kind.text.utf8)
    }

    mutating func semicolon() {
        if dropsLastSemicolon { hasPendingSemicolon = true } else { write(";") }
    }

    mutating func line() {
        writePendingSemicolon()
        if lineBreak == .space { return bytes.append(UInt8(ascii: " ")) }
        guard !isAtLineStart else { return }
        if lineBreak == .newLine { bytes.append(UInt8(ascii: "\n")) }
        isAtLineStart = true
    }

    private mutating func start() {
        writePendingSemicolon()
        if isAtLineStart && lineBreak != .space {
            bytes.append(contentsOf: repeatElement(UInt8(ascii: " "), count: indent * 4))
        }
        isAtLineStart = false
    }

    private mutating func writePendingSemicolon() {
        guard hasPendingSemicolon else { return }
        hasPendingSemicolon = false
        bytes.append(UInt8(ascii: ";"))
    }
}
