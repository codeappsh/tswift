/// Comment text while it is being put together, without the leading asterisks.
struct JSDocTextBuffer {
    private(set) var bytes: [UInt8] = []
    private var lastPiece = 0

    var isEmpty: Bool { bytes.isEmpty }

    mutating func append(_ piece: [UInt8]) {
        lastPiece = bytes.count
        bytes += piece
    }

    mutating func removeAll() {
        bytes.removeAll(keepingCapacity: true)
        lastPiece = 0
    }

    mutating func trimLeadingLineBreaks() {
        guard let start = bytes.firstIndex(where: { $0 != 0x0A && $0 != 0x0D }) else { return removeAll() }
        bytes.removeSubrange(..<start)
        lastPiece = max(0, lastPiece - start)
    }

    mutating func trimTrailingSpace() { trim(downTo: 0) }

    /// Only within the piece added last, so a line break before it stays.
    mutating func trimLastPiece() { trim(downTo: lastPiece) }

    private mutating func trim(downTo limit: Int) {
        var end = bytes.count
        bytes.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            let start = UInt(bitPattern: base)
            while end > limit {
                let last = decodeLast(before: start + UInt(end), start: start + UInt(limit))
                guard last.size > 0, last.char.isWhiteSpaceLike else { break }
                end -= last.size
            }
        }
        bytes.removeSubrange(end...)
        lastPiece = min(lastPiece, end)
    }
}
