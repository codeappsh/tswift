/// Skips space and comments without a scanner. Used to find where a node's text really starts.
enum Trivia {
    static let conflictMarkerLength = 7

    static func skip(_ source: SourceText, _ pos: Int, stopAfterLineBreak: Bool = false,
                     stopAtComments: Bool = false, inJSDoc: Bool = false) -> Int {
        skip(source.start, source.count, pos, stopAfterLineBreak: stopAfterLineBreak,
             stopAtComments: stopAtComments, inJSDoc: inJSDoc)
    }

    static func skip(_ base: UInt, _ length: Int, _ start: Int, stopAfterLineBreak: Bool = false,
                     stopAtComments: Bool = false, inJSDoc: Bool = false) -> Int {
        if start < 0 { return start }
        var pos = start
        var canSkipStar = false
        func byte(_ pos: Int) -> Char { pos < length ? Char(loadByte(base + UInt(pos))) : .end }
        while pos < length {
            let char = byte(pos)
            switch char {
            case "\r", "\n":
                pos += char == "\r" && byte(pos + 1) == "\n" ? 2 : 1
                if stopAfterLineBreak { return pos }
                canSkipStar = inJSDoc
            case "\t", "\u{0B}", "\u{0C}", " ":
                pos += 1
            case "/":
                if stopAtComments { return pos }
                if byte(pos + 1) == "/" { pos = skipLine(base, length, pos + 2) }
                else if byte(pos + 1) == "*" { pos = skipBlock(base, length, pos + 2) }
                else { return pos }
                canSkipStar = false
            case "<", "|", "=", ">":
                guard isConflictMarker(base, length, pos) else { return pos }
                pos = skipConflictMarker(base, length, pos)
                canSkipStar = false
            case "#":
                guard pos == 0, byte(1) == "!" else { return pos }
                pos = skipShebang(base, length)
                canSkipStar = false
            case "*":
                guard canSkipStar else { return pos }
                pos += 1
                canSkipStar = false
            default:
                if char.isASCII { return pos }
                let current = decode(base + UInt(pos), limit: base + UInt(length))
                guard current.char.isWhiteSpaceLike else { return pos }
                pos += current.size
            }
        }
        return pos
    }

    /// To the end of the line, not including the break.
    static func skipLine(_ base: UInt, _ length: Int, _ start: Int) -> Int {
        var pos = start
        while pos < length {
            let current = decode(base + UInt(pos), limit: base + UInt(length))
            if current.char.isLineBreak { return pos }
            pos += current.size
        }
        return min(pos, length)
    }

    /// Past the closing `*/`, or to the end of the text.
    static func skipBlock(_ base: UInt, _ length: Int, _ start: Int) -> Int {
        var pos = start
        while pos + 1 < length {
            if loadByte(base + UInt(pos)) == 0x2A, loadByte(base + UInt(pos + 1)) == 0x2F { return pos + 2 }
            pos += 1
        }
        return length
    }

    static func skipShebang(_ base: UInt, _ length: Int) -> Int { skipLine(base, length, 2) }

    /// Seven equal characters at the start of a line, followed by a space unless they are `=`.
    static func isConflictMarker(_ base: UInt, _ length: Int, _ pos: Int) -> Bool {
        let at = base + UInt(pos)
        guard pos + conflictMarkerLength < length, loadByte(at + 1) == loadByte(at) else { return false }
        guard pos == 0 || decodeLast(before: at, start: base).char.isLineBreak else { return false }
        for offset in 1..<UInt(conflictMarkerLength) where loadByte(at + offset) != loadByte(at) { return false }
        return Char(loadByte(at)) == "=" || Char(loadByte(at + UInt(conflictMarkerLength))) == " "
    }

    static func skipConflictMarker(_ base: UInt, _ length: Int, _ start: Int) -> Int {
        let marker = Char(loadByte(base + UInt(start)))
        if marker == "<" || marker == ">" { return skipLine(base, length, start) }
        // From ||||||| or ======= up to the next ======= or >>>>>>>.
        var pos = start
        while pos < length {
            let char = Char(loadByte(base + UInt(pos)))
            if char == "=" || char == ">", char != marker, isConflictMarker(base, length, pos) { break }
            pos += 1
        }
        return pos
    }
}
