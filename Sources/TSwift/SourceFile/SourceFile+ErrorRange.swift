/// Where to underline errors about a node.
extension SourceFile {
    /// The token at or after a position.
    func tokenRange(at pos: Int, cache: TextCache) -> TextRange {
        var scanner = Scanner(source: source, variant: scriptKind.languageVariant, cache: cache)
        scanner.state.pos = pos
        scanner.scan()
        return TextRange(scanner.state.tokenStart, scanner.state.pos)
    }

    func errorRange(of node: Node, cache: TextCache) -> TextRange {
        switch node.kind {
        case .sourceFile:
            let pos = Trivia.skip(source, 0)
            return pos == source.count ? TextRange(0, 0) : tokenRange(at: pos, cache: cache)
        case .functionDeclaration, .methodDeclaration:
            return range(of: node.flags.has(.reparsed) ? node : node.declarationName, in: node, cache)
        case .variableDeclaration, .bindingElement, .classDeclaration, .interfaceDeclaration, .moduleDeclaration,
             .enumDeclaration, .enumMember, .functionExpression, .getAccessor, .setAccessor, .typeAliasDeclaration,
             .jsTypeAliasDeclaration, .propertyDeclaration, .propertySignature, .namespaceImport:
            return range(of: node.declarationName, in: node, cache)
        case .classExpression: return range(of: node.name, in: node, cache)
        case .arrowFunction: return arrowFunctionRange(node)
        case .caseClause, .defaultClause:
            let end = node.statements.isEmpty ? node.end : node.statements[0].pos
            return TextRange(Trivia.skip(source, node.pos), end)
        case .returnStatement, .yieldExpression: return tokenRange(at: Trivia.skip(source, node.pos), cache: cache)
        case .satisfiesExpression:
            let start = satisfiesTag(for: node)?.tagName.pos ?? node.expression.end
            return tokenRange(at: Trivia.skip(source, start), cache: cache)
        case .constructor where !node.flags.has(.reparsed): return constructorRange(node, cache)
        default: return range(of: node, in: node, cache)
        }
    }

    /// The `@satisfies` tag that an expression in a JavaScript file comes from.
    private func satisfiesTag(for expression: Node) -> Node? {
        guard expression.type.flags.has(.reparsed) else { return nil }
        var node = expression.parent
        while node.exists {
            let tags = jsDocInfos.last { $0.parent == node }?.comments.flatMap { $0.asJSDoc.tags.nodes }
            let candidates = tags?.filter { $0.kind == .jsDocSatisfiesTag } ?? []
            let exact = candidates.first { tag in
                let type = tag.typeExpression.exists ? tag.typeExpression.type : .none
                return type.exists && type.pos == expression.type.pos && type.end == expression.type.end
            }
            if let tag = exact ?? candidates.first { return tag }
            node = node.parent
        }
        return nil
    }

    /// The whole of `part`, without the space before it. The first token of `node` if there is no such part.
    private func range(of part: Node, in node: Node, _ cache: TextCache) -> TextRange {
        if part.isNone { return tokenRange(at: node.pos, cache: cache) }
        let isEmpty = part.isMissing || part.kind == .jsxText
        return TextRange(isEmpty ? part.pos : Trivia.skip(source, part.pos), part.end)
    }

    /// A long arrow function is underlined on its first line only.
    private func arrowFunctionRange(_ node: Node) -> TextRange {
        let pos = Trivia.skip(source, node.pos)
        let body = node.asArrowFunction.body
        if body.kind == .block {
            let line = lineMap.line(of: body.pos)
            if line < lineMap.line(of: body.end) { return TextRange(pos, lineMap.end(of: line, in: source)) }
        }
        return TextRange(pos, node.end)
    }

    /// From the first modifier to the word `constructor`.
    private func constructorRange(_ node: Node, _ cache: TextCache) -> TextRange {
        var scanner = Scanner(source: source, variant: scriptKind.languageVariant, cache: cache)
        scanner.state.pos = node.pos
        scanner.scan()
        let start = scanner.state.tokenStart
        while ![.constructorKeyword, .stringLiteral, .endOfFile].contains(scanner.state.token) { scanner.scan() }
        return TextRange(start, scanner.state.pos)
    }

    /// A name as it is written in the source.
    func nameText(_ name: Node) -> String {
        name.isNone || name.pos == name.end ? "(Missing)" : source.string(Trivia.skip(source, name.pos), name.end)
    }
}

extension LineMap {
    /// The zero-based line a position is on.
    func line(of pos: Int) -> Int {
        var (low, high) = (0, starts.count)
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= pos { low = middle } else { high = middle }
        }
        return low
    }

    /// Where a line ends, before its line break.
    func end(of line: Int, in source: SourceText) -> Int {
        var pos = starts[line]
        while pos < source.count {
            let current = source.decoded(at: pos)
            if current.char.isLineBreak { break }
            pos += current.size
        }
        return pos
    }
}
