/// Tags such as `@param` in comments that document something.
extension CompletionSearch {
    func tagList(in comment: TextRange) -> CompletionList? {
        guard position >= comment.pos + 3, file.source.string(comment.pos, comment.pos + 3) == "/**" else { return nil }
        let isAfterSign = file.source[position - 1] == UInt8(ascii: "@")
        guard isAfterSign || isAtLineStart else { return nil }
        let sign = isAfterSign ? "" : "@"
        var items = Self.tagNames.map { CompletionItem(label: sign + $0, kind: .keyword) }
        items += undocumentedParameters(comment).map { CompletionItem(label: "\(sign)param \($0) ", kind: .variable) }
        return CompletionList(items: items, word: position..<position)
    }

    /// Whether there is nothing but stars and spaces before the cursor.
    private var isAtLineStart: Bool {
        var pos = position - 1
        while pos >= 0, file.source[pos] != UInt8(ascii: "\n") {
            guard " \t*/()|".utf8.contains(file.source[pos]) else { return false }
            pos -= 1
        }
        return true
    }

    /// The parameters of the function that the comment is about, after those that have a tag already.
    private func undocumentedParameters(_ comment: TextRange) -> [String] {
        var function = navigator.token(at: comment.end)
        while function.exists, !function.isFunctionLike, function.parent.exists, function.parent.pos == function.pos { function = function.parent }
        guard function.exists, function.isFunctionLike, function.pos <= comment.pos else { return [] }
        let documented = min(file.source.string(comment.pos, position).ranges(of: "@param ").count, function.parameters.nodes.count)
        return function.parameters.nodes.dropFirst(documented).compactMap { parameter in
            guard parameter.name.kind == .identifier else { return nil }
            let name = parameter.name.text.string
            return parameter.initializer.exists ? "[\(name)=\(getTextOfNode(parameter.initializer).string)]" : name
        }
    }

    private static let tagNames = """
        abstract access alias argument async augments author borrows callback class classdesc constant constructor constructs
        copyright default deprecated description emits enum event example exports extends external field file fileoverview fires
        function generator global hideconstructor host ignore implements import inheritdoc inner instance interface kind lends
        license link linkcode linkplain listens member memberof method mixes module name namespace overload override package param
        private prop property protected public readonly requires returns satisfies see since static summary template this throws
        todo tutorial type typedef var variation version virtual yields
        """.split { $0 == " " || $0 == "\n" }.map(String.init)
}
