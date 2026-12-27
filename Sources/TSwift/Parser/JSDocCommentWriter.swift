/// Decides which parts of a comment are text and which are only layout.
struct JSDocCommentWriter {
    enum State {
        case beginningOfLine, sawAsterisk, savingComments, savingBackticks
        var isSaving: Bool { self == .savingComments || self == .savingBackticks }
    }

    var text = JSDocTextBuffer()
    /// Finished pieces: text and links.
    var parts: [Node] = []
    var state: State
    var indent: Int
    /// Space up to this column is layout. Negative until the first text is seen.
    var margin = -1
    /// Between two lines of three or more backticks, nothing has a special meaning.
    private(set) var isInCodeBlock = false
    private var backticks = 0

    init(indent: Int, state: State) {
        self.indent = indent
        self.state = state
    }

    mutating func startLine() { state = .beginningOfLine }

    mutating func noteBackticks(_ token: Kind) {
        guard token != .backtickToken, backticks > 0 else { return }
        if backticks >= 3 { isInCodeBlock.toggle() }
        backticks = 0
    }

    mutating func push(_ bytes: [UInt8]) {
        if margin < 0 { margin = indent }
        text.append(bytes)
        indent += bytes.count
    }

    mutating func addLink(_ before: Node, _ link: Node) {
        parts += [before, link]
        text.removeAll()
    }

    mutating func addSpace(_ bytes: [UInt8], startsSaving: Bool) {
        if margin >= 0, indent + bytes.count > margin {
            // The part past the margin belongs to the text.
            var skipped = margin - indent
            if skipped < 0, !startsSaving { skipped += bytes.count }
            text.append(Array(bytes[max(skipped, 0)...]))
            if startsSaving { startSaving() }
        }
        indent += bytes.count
    }

    mutating func addToken(_ token: Kind, _ bytes: [UInt8]) {
        switch token {
        case .newLineTrivia:
            text.append(bytes)
            state = .beginningOfLine
            indent = 0
        case .asteriskToken where state == .beginningOfLine:
            state = .sawAsterisk
            indent += bytes.count
        case .backtickToken:
            backticks += 1
            state = state == .savingBackticks ? .savingComments : .savingBackticks
            push(bytes)
        default:
            if state != .savingBackticks || token == .atToken || token == .openBraceToken { startSaving() }
            push(bytes)
        }
    }

    private mutating func startSaving() { state = isInCodeBlock ? .savingBackticks : .savingComments }
}
