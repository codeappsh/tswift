/// Splits source text into tokens.
///
/// The source must be followed by at least 16 zero bytes. That lets the hot loops read whole
/// 16-byte blocks and stop on the final zero without checking for the end first.
struct Scanner: ~Copyable {
    /// Everything that changes per token, so looking ahead is a small copy.
    struct State {
        /// End of the current token, and where the next one starts.
        var pos = 0
        /// Start of the current token including the space and comments before it.
        var fullStart = 0
        var tokenStart = 0
        var token = Kind.unknown
        var flags = TokenFlags.none
        /// The token's value: a finished text, or else a range of the source.
        var valueText = Text.none
        var valueStart = 0
        var valueEnd = 0
        var directiveCount = 0
        /// Above zero while scanning types inside JSDoc, where lines may start with `*`.
        var jsDocAsteriskDepth = 0
    }

    let base: UInt
    /// End of the text. Earlier while parsing a JSDoc comment.
    private(set) var length: Int
    /// Normally `length`; earlier while checking a regular expression.
    var end: Int
    var state = State()
    let languageVariant: LanguageVariant
    let target: ScriptTarget
    var skipsTrivia = true
    var diagnostics = DiagnosticList()
    private(set) var directives: [CommentDirective] = []
    let cache: TextCache
    /// Holds text too long to intern.
    var longText: Arena

    init(source: SourceText, variant: LanguageVariant, target: ScriptTarget = .latest, cache: TextCache) {
        base = source.start
        length = source.count
        end = source.count
        languageVariant = variant
        self.target = target
        self.cache = cache
        longText = Arena(in: cache.spare.pointee.texts)
        cache.spare.pointee.texts = .none
    }

    // MARK: Current token

    @inline(__always) var token: Kind { state.token }
    @inline(__always) var tokenFlags: TokenFlags { state.flags }
    @inline(__always) var tokenFullStart: Int { state.fullStart }
    @inline(__always) var tokenStart: Int { state.tokenStart }
    @inline(__always) var tokenEnd: Int { state.pos }
    @inline(__always) var tokenRange: TextRange { TextRange(state.tokenStart, state.pos) }
    @inline(__always) var hasPrecedingLineBreak: Bool { state.flags.has(.precedingLineBreak) }

    /// The token's value as a text. Made on demand, because most tokens are never asked.
    @inline(__always)
    mutating func tokenValue() -> Text {
        if state.valueText == .none, state.valueStart != state.valueEnd { finishValue() }
        return state.valueText
    }

    private mutating func finishValue() {
        state.valueText = text(state.valueStart, state.valueEnd)
        state.valueStart = state.valueEnd
    }

    /// A piece of the source as a text.
    mutating func text(_ start: Int, _ end: Int) -> Text {
        cache.text(address(start), end &- start, in: &longText)
    }

    /// The token exactly as written.
    mutating func tokenText() -> Text { text(state.tokenStart, state.pos) }

    @inline(__always)
    mutating func setValue(_ text: Text) {
        state.valueText = text
        state.valueStart = 0
        state.valueEnd = 0
    }

    @inline(__always)
    mutating func setValue(from start: Int, to end: Int) {
        state.valueText = .none
        state.valueStart = start
        state.valueEnd = end
    }

    /// Interns bytes that do not appear in the source as such.
    mutating func setValue(_ bytes: [UInt8]) { setValue(makeText(bytes)) }

    mutating func makeText(_ bytes: [UInt8]) -> Text {
        (bytes + repeatElement(0, count: 16)).withUnsafeBufferPointer {
            cache.text(UInt(bitPattern: $0.baseAddress), bytes.count, in: &longText)
        }
    }

    // MARK: Moving around

    mutating func rewind(to saved: State) {
        state = saved
        if directives.count > saved.directiveCount { directives.removeSubrange(saved.directiveCount...) }
    }

    mutating func resetPosition(_ pos: Int) {
        state.pos = pos
        state.fullStart = pos
        state.tokenStart = pos
    }

    /// Makes the text end at `newEnd`, until `restoreText`.
    ///
    /// The hot loops stop on a zero byte and only then check for the end, so two zeros are written
    /// there for the time being. The file belongs to this parser alone while it runs.
    mutating func endText(at newEnd: Int) -> TextLimit {
        let limit = TextLimit(length: length, end: end, position: newEnd, bytes: (byte(newEnd), byte(newEnd + 1)))
        setBytes(newEnd, 0, 0)
        length = newEnd
        end = newEnd
        return limit
    }

    mutating func restoreText(_ limit: TextLimit) {
        setBytes(limit.position, limit.bytes.0, limit.bytes.1)
        length = limit.length
        end = limit.end
    }

    private func setBytes(_ pos: Int, _ first: UInt8, _ second: UInt8) {
        let target = UnsafeMutablePointer<UInt8>(bitPattern: address(pos)).unsafelyUnwrapped
        target[0] = first
        target[1] = second
    }

    /// Starts over at the beginning, as if new. Comment directives found so far are forgotten.
    mutating func restart() { rewind(to: State()) }

    // MARK: Reading

    @inline(__always) func address(_ pos: Int) -> UInt { base &+ UInt(bitPattern: pos) }

    /// The byte at a position. Zero at the end of the text.
    @inline(__always) func byte(_ pos: Int) -> UInt8 { loadByte(address(pos)) }

    /// The byte at the current position plus an offset, or `.end`. Only meaningful for ASCII.
    @inline(__always)
    func char(_ offset: Int = 0) -> Char {
        let pos = state.pos &+ offset
        return pos < end ? Char(byte(pos)) : .end
    }

    @inline(__always)
    func decoded() -> Decoded { decoded(at: state.pos) }

    @inline(__always)
    func decoded(at pos: Int) -> Decoded {
        if pos < end, byte(pos) < 0x80 { return Decoded(char: Char(byte(pos)), size: 1) }
        return decode(address(pos), limit: address(length))
    }

    func bytes(_ start: Int, _ end: Int) -> [UInt8] {
        Array(UnsafeRawBufferPointer(start: UnsafeRawPointer(bitPattern: address(start)), count: end - start))
    }

    func string(_ start: Int, _ end: Int) -> String { String(decoding: bytes(start, end), as: UTF8.self) }

    // MARK: Errors

    mutating func error(_ message: Message) { diagnostics.add(message, state.pos, state.pos) }

    mutating func error(_ message: Message, at pos: Int, _ length: Int, _ arguments: [String] = []) {
        diagnostics.add(message, pos, pos + length, arguments)
    }

    // MARK: Comment directives

    /// Records `// @ts-ignore` and `// @ts-expect-error`.
    mutating func readDirective(_ start: Int, _ end: Int, multiline: Bool) {
        var pos = start
        func skip(_ a: UInt8, _ b: UInt8) { while pos < end, byte(pos) == a || byte(pos) == b { pos += 1 } }
        let (space, tab, slash, star) = (UInt8(0x20), UInt8(0x09), UInt8(0x2F), UInt8(0x2A))
        if multiline {
            skip(space, tab)
            skip(slash, star)
        } else {
            pos += 2
            skip(slash, slash)
        }
        skip(space, tab)
        guard pos < end, byte(pos) == UInt8(ascii: "@") else { return }
        let kind: CommentDirective.Kind
        if starts(at: pos + 1, with: "ts-expect-error") { kind = .expectError }
        else if starts(at: pos + 1, with: "ts-ignore") { kind = .ignore }
        else { return }
        directives.append(CommentDirective(range: TextRange(start, end), kind: kind))
        state.directiveCount = directives.count
    }

    func starts(at pos: Int, with prefix: StaticString) -> Bool {
        length - pos >= prefix.utf8CodeUnitCount
            && bytesEqual(address(pos), UInt(bitPattern: prefix.utf8Start), prefix.utf8CodeUnitCount)
    }
}

/// What `endText` changed.
struct TextLimit {
    let length: Int
    let end: Int
    let position: Int
    let bytes: (UInt8, UInt8)
}

struct CommentDirective: Sendable {
    enum Kind: UInt8, Sendable { case expectError, ignore }
    let range: TextRange
    let kind: Kind
}
