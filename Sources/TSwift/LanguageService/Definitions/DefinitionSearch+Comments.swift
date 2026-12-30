/// Names in comments that the parser passes over, because the checker has no use for them in TypeScript.
extension DefinitionSearch {
    /// For `@param name` in the comment of a function, that parameter.
    var documentedParameter: DefinitionList? {
        guard let comment = navigator.comment(at: position), comment.isMultiLine else { return nil }
        let word = word(in: comment.range.pos..<comment.range.end)
        guard !word.isEmpty, isAfterParameterTag(word.lowerBound) else { return nil }
        let next = navigator.token(at: position)
        let start = navigator.start(of: next)
        let function = findAncestor(next) { $0.isFunctionLike && navigator.start(of: $0) == start }
        guard function.exists else { return nil }
        let name = Text(navigator.source.string(word.lowerBound, word.upperBound))
        let parameter = function.parameters.nodes.find { $0.name.kind == .identifier && $0.name.text == name }
        return place(of: parameter).map { DefinitionList(word: word, places: [$0]) }
    }

    private func word(in comment: Range<Int>) -> Range<Int> {
        let source = navigator.source
        var (start, end) = (position, position)
        while start > comment.lowerBound, isPartOfWord(source[start - 1]) { start -= 1 }
        while end < comment.upperBound, isPartOfWord(source[end]) { end += 1 }
        return start..<end
    }

    /// Bytes from 128 on are parts of letters that aren't ASCII.
    private func isPartOfWord(_ byte: UInt8) -> Bool { byte >= 128 || Char(Int32(byte)).isIdentifierPart }

    /// Whether only `@param`, and perhaps the bracket of an optional one, are before a place.
    private func isAfterParameterTag(_ place: Int) -> Bool {
        let line = navigator.source.string(navigator.startOfLine(at: place), place)
        guard let tag = line.split(whereSeparator: { " \t*/[".contains($0) }).last else { return false }
        return tag == "@param" && line.last != "m"
    }
}
