/// The first import of a file goes below what is said about the file as a whole.
extension ImportEditor {
    mutating func insertAtTop(_ text: String) {
        let place = top
        let isOnEmptyLine = place < source.count && source[place].isLineBreak
        edits.insert((place == 0 ? "" : lineBreak) + text + (isOnEmptyLine ? "" : lineBreak) + lineBreak, at: place)
    }

    /// Below directives such as "use strict", or else below the comments that are not about the first statement.
    private var top: Int {
        if let last = statements.prefix(while: \.isDirective).last { return afterLineBreak(last.end) }
        let start = source.byte(0) == UInt8(ascii: "#") && source.byte(1) == UInt8(ascii: "!")
            ? afterLineBreak(Trivia.skipShebang(source.start, source.count)) : 0
        return lastHeaderComment(from: start).map { afterLineBreak($0.range.end) } ?? start
    }

    private func afterLineBreak(_ pos: Int) -> Int {
        guard pos < source.count, source[pos].isLineBreak else { return pos }
        return pos + (source[pos] == UInt8(ascii: "\r") && source.byte(pos + 1) == UInt8(ascii: "\n") ? 2 : 1)
    }

    private func lastHeaderComment(from start: Int) -> CommentRange? {
        let firstLine = statements.first.map { navigator.line(of: navigator.start(of: $0)) }
        var last: CommentRange?
        var isLastFixed = false
        for comment in Comments.leading(source, start) {
            if hasToStayOnTop(comment) {
                (last, isLastFixed) = (comment, true)
                continue
            }
            if let last {
                // A blank line ends the header.
                if isLastFixed || navigator.line(of: comment.range.pos) >= navigator.line(of: last.range.end) + 2 { break }
            }
            if let firstLine, firstLine < navigator.line(of: comment.range.end) + 2 { break }
            (last, isLastFixed) = (comment, false)
        }
        return last
    }

    /// `/*! license */` and `/// <reference path="..." />`
    private func hasToStayOnTop(_ comment: CommentRange) -> Bool {
        let text = source.string(comment.range.pos, comment.range.end)
        if comment.isMultiLine { return text.hasPrefix("/*!") }
        return text.hasPrefix("///") && text.dropFirst(3).drop { $0 == " " || $0 == "\t" }.hasPrefix("<")
    }
}

private extension Node {
    /// "use strict" and the like.
    var isDirective: Bool { kind == .expressionStatement && expression.kind == .stringLiteral }
}
