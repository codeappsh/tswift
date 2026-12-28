/// One reported problem.
final class Diagnostic: @unchecked Sendable {
    let message: Message
    /// Nothing for a problem with the program as a whole.
    var file = SourceFileNode.none
    var range: TextRange
    var category: Message.Category
    var isSkippedWithoutEmit = false
    var arguments: [String]
    var related: [Diagnostic] = []
    var chain: [Diagnostic] = []

    init(_ message: Message, _ range: TextRange, _ arguments: [String] = []) {
        self.message = message
        self.range = range
        category = message.category
        self.arguments = arguments
    }

    /// The same problem, as a suggestion.
    func asSuggestion() -> Diagnostic {
        let copy = Diagnostic(message, range, arguments)
        (copy.file, copy.category, copy.isSkippedWithoutEmit) = (file, .suggestion, isSkippedWithoutEmit)
        (copy.related, copy.chain) = (related, chain)
        return copy
    }

    /// The message with `{0}`, `{1}` and so on filled in.
    var text: String {
        if arguments.isEmpty { return message.text.description }
        let pattern = message.text.description.utf8
        var text = ""
        var (copied, position) = (pattern.startIndex, pattern.startIndex)
        while let open = pattern[position...].firstIndex(of: UInt8(ascii: "{")) {
            position = pattern.index(after: open)
            guard let close = pattern[position...].firstIndex(of: UInt8(ascii: "}")),
                  let index = Int(Substring(pattern[position..<close])), arguments.indices.contains(index) else { continue }
            text += Substring(pattern[copied..<open])
            text += arguments[index]
            position = pattern.index(after: close)
            copied = position
        }
        return text + Substring(pattern[copied...])
    }
}

/// Collects a file's syntax errors. A second error starting where the last one did is dropped.
struct DiagnosticList {
    var items: [Diagnostic] = []
    var hasError = false

    @inline(never) @discardableResult
    mutating func add(_ message: Message, _ pos: Int, _ end: Int, _ arguments: [String] = []) -> Diagnostic? {
        hasError = true
        if let last = items.last, last.range.pos == pos { return nil }
        let diagnostic = Diagnostic(message, TextRange(pos, end), arguments)
        items.append(diagnostic)
        return diagnostic
    }
}
