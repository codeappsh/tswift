/// Tags such as `@param` in comments that document something.
extension CompletionSearch {
    func tagList(in comment: TextRange) -> CompletionList? {
        guard position >= comment.pos + 3, file.source.string(comment.pos, comment.pos + 3) == "/**" else { return nil }
        if let names = parameterNames(comment) { return names }
        let word = tagName
        guard word != nil || isAtLineStart(position) else { return nil }
        let sign = word == nil ? "@" : ""
        var items = Self.tagNames.map { CompletionItem(label: sign + $0, kind: .keyword) }
        items += undocumentedParameters(comment).map { CompletionItem(label: "\(sign)param \($0) ", kind: .variable) }
        return CompletionList(items: items, word: word ?? position..<position)
    }

    /// The name of a tag around the cursor, without its sign. A sign in the middle of a line only counts right after it.
    private var tagName: Range<Int>? {
        let start = startOfWord
        guard start > 0, file.source[start - 1] == UInt8(ascii: "@") else { return nil }
        return start == position || isAtLineStart(start - 1) ? start..<endOfWord : nil
    }

    private static func isInName(_ byte: UInt8) -> Bool {
        let character = Char(byte)
        return character.isWordCharacter || character == "$" || byte >= 0x80
    }

    private var startOfWord: Int {
        var start = position
        while start > 0, Self.isInName(file.source[start - 1]) { start -= 1 }
        return start
    }

    private var endOfWord: Int {
        var end = position
        while end < file.source.count, Self.isInName(file.source[end]) { end += 1 }
        return end
    }

    /// Whether there is nothing but stars and spaces before a place.
    private func isAtLineStart(_ place: Int) -> Bool {
        var pos = place - 1
        while pos >= 0, file.source[pos] != UInt8(ascii: "\n") {
            guard " \t*/()|".utf8.contains(file.source[pos]) else { return false }
            pos -= 1
        }
        return true
    }

    /// The parameters of the function that the comment is about, after those that have a tag already.
    private func undocumentedParameters(_ comment: TextRange) -> [String] {
        let parameters = parameters(after: comment)
        let documented = min(file.source.string(comment.pos, position).ranges(of: "@param ").count, parameters.count)
        return parameters.dropFirst(documented).compactMap { parameter in
            guard parameter.name.kind == .identifier else { return nil }
            let name = parameter.name.text.string
            return parameter.initializer.exists ? "[\(name)=\(getTextOfNode(parameter.initializer).string)]" : name
        }
    }

    private func parameters(after comment: TextRange) -> [Node] {
        var function = navigator.token(at: comment.end)
        while function.exists, !function.isFunctionLike, function.parent.exists, function.parent.pos == function.pos { function = function.parent }
        guard function.exists, function.isFunctionLike, function.pos <= comment.pos else { return [] }
        return Array(function.parameters.nodes)
    }

    /// After `@param` and maybe a type: the parameters that no other tag is about.
    private func parameterNames(_ comment: TextRange) -> CompletionList? {
        let start = startOfWord
        guard Self.isParameterTag(file.source.string(max(navigator.startOfLine(at: position), comment.pos), start)) else { return nil }
        let others = file.source.string(comment.pos, start) + "\n" + file.source.string(endOfWord, comment.end)
        let documented = Set(others.split(separator: "\n").compactMap(Self.documentedParameter))
        let names = parameters(after: comment).filter { $0.name.kind == .identifier }.map(\.name.text.string)
        let items = names.filter { !documented.contains($0) }.map { CompletionItem(label: $0, kind: .variable) }
        return CompletionList(items: items, word: start..<endOfWord)
    }

    /// Whether the start of a line is a tag for a parameter up to where the name goes.
    private static func isParameterTag(_ line: String) -> Bool { afterParameterTag(line[...])?.isEmpty == true }

    private static func documentedParameter(_ line: Substring) -> String? {
        let name = afterParameterTag(line)?.drop { $0 == "[" }.prefix { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }
        return name.map(String.init)
    }

    /// What follows `@param` and the type in a line. Nothing if there is no such tag, or the type is not finished.
    private static func afterParameterTag(_ line: Substring) -> Substring? {
        let line = line.drop { " \t*/".contains($0) }
        guard line.hasPrefix("@param"), let next = line.dropFirst(6).first, next == " " || next == "\t" else { return nil }
        var rest = line.dropFirst(6).drop { $0 == " " || $0 == "\t" }
        guard rest.first == "{" else { return rest }
        var depth = 0
        guard let end = rest.firstIndex(where: { character in
            depth += character == "{" ? 1 : character == "}" ? -1 : 0
            return depth == 0
        }) else { return nil }
        rest = rest[rest.index(after: end)...]
        return rest.drop { $0 == " " || $0 == "\t" }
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
