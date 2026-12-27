/// One reported problem.
final class Diagnostic: @unchecked Sendable {
    let message: Message
    var range: TextRange
    var arguments: [String]
    var related: [Diagnostic] = []
    var chain: [Diagnostic] = []

    init(_ message: Message, _ range: TextRange, _ arguments: [String] = []) {
        self.message = message
        self.range = range
        self.arguments = arguments
    }

    /// The message with `{0}`, `{1}` and so on filled in.
    var text: String {
        var text = message.text.description
        for (index, argument) in arguments.enumerated() {
            text = text.split(separator: "{\(index)}", omittingEmptySubsequences: false).joined(separator: argument)
        }
        return text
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
