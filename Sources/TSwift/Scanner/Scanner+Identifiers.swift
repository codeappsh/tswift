extension Scanner {
    enum IdentifierStyle { case standard, jsx, regExpGroupName }

    /// A to Z, a to z, 0 to 9, `_` and `$`. One bit per high half of the byte.
    @inline(__always)
    private static var identifierBytes: ByteSet {
        ByteSet(
            low: ByteBlock(0xA8, 0xF8, 0xF8, 0xF8, 0xFC, 0xF8, 0xF8, 0xF8, 0xF8, 0xF8, 0xF0, 0x50, 0x50, 0x50, 0x50, 0x70),
            high: ByteBlock(1, 2, 4, 8, 16, 32, 64, 128, 0, 0, 0, 0, 0, 0, 0, 0))
    }

    /// Scans an identifier whose first byte is known to be an ASCII letter, `_` or `$`.
    ///
    /// Finds the end 16 bytes at a time and looks the name up from the same block, so a typical
    /// name never goes through a per-byte loop.
    @inline(__always)
    mutating func scanASCIIIdentifier() {
        let start = state.pos
        let block = loadBlock(address(start))
        let count = firstSet(~Self.identifierBytes.matches(block))
        let next = byte(start &+ count)
        if _slowPath(count == 16 || next >= 0x80 || next == 0x5C) { return scanUnusualIdentifier() }
        state.pos = start &+ count
        setValue(cache.short(keepPrefix(block, count), count, at: address(start)))
    }

    /// Longer than 15 bytes, not ASCII, or with an escape.
    @inline(never)
    private mutating func scanUnusualIdentifier() {
        let start = state.pos
        var pos = start
        while true {
            let count = firstSet(~Self.identifierBytes.matches(loadBlock(address(pos))))
            pos &+= count
            if count < 16 { break }
        }
        if byte(pos) < 0x80, byte(pos) != 0x5C {
            state.pos = pos
            setValue(text(start, pos))
        } else {
            _ = scanIdentifier()
        }
    }

    /// The general form, after `prefix` bytes that belong to the name (`#`). Returns false, having
    /// moved only past the prefix, if there is no identifier here.
    @discardableResult
    mutating func scanIdentifier(prefix: Int = 0, style: IdentifierStyle = .standard) -> Bool {
        let start = state.pos
        state.pos += prefix
        let nameStart = state.pos
        var current = decoded()
        if current.char.isIdentifierStart {
            repeat {
                state.pos += current.size
                current = decoded()
            } while current.char.isIdentifierPart(jsx: style == .jsx)
            if current.char == "\\" {
                var name = bytes(start, state.pos)
                scanIdentifierParts(style, into: &name)
                setValue(name)
            } else {
                setValue(text(start, state.pos))
            }
            return true
        }
        if current.char == "\\",
           let escaped = scanIdentifierEscape(style, isValid: { $0.isIdentifierStart }) {
            var name = bytes(start, nameStart) + escaped.utf8
            scanIdentifierParts(style, into: &name)
            setValue(name)
            return true
        }
        return false
    }

    /// Appends the rest of an identifier, resolving escapes.
    mutating func scanIdentifierParts(_ style: IdentifierStyle, into name: inout [UInt8]) {
        while true {
            let current = decoded()
            if current.char.isIdentifierPart(jsx: style == .jsx) {
                name += bytes(state.pos, state.pos + current.size)
                state.pos += current.size
            } else if current.char == "\\",
                      let escaped = scanIdentifierEscape(style, isValid: { $0.isIdentifierPart(jsx: style == .jsx) }) {
                name += escaped.utf8
            } else {
                return
            }
        }
    }

    private mutating func scanIdentifierEscape(_ style: IdentifierStyle, isValid: (Char) -> Bool) -> Char? {
        let escaped = peekUnicodeEscape()
        if !escaped.isEnd, isValid(escaped) { return scanUnicodeEscape(reportsErrors: true) }
        // Group names in regular expressions also accept a surrogate pair of plain \u escapes.
        guard style == .regExpGroupName, char(2) != "{", escaped.isHighSurrogate else { return nil }
        let saved = state
        _ = scanUnicodeEscape(reportsErrors: false)
        if char(2) != "{", let combined = scanLowSurrogateEscape(after: escaped), isValid(combined) { return combined }
        state = saved
        return nil
    }
}
