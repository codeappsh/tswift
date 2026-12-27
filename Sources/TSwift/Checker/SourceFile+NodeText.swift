/// What nodes look like in the source.
extension SourceFileNode {
    /// The whole of a node, without the space before it.
    func text(of node: Node, withTrivia: Bool = false) -> Text {
        if node.isMissing { return .none }
        let source = source
        var text = source.slice(withTrivia ? node.pos : skipTrivia(source, node.pos), node.end)
        if node.isInJSDocType { text = text.withoutJSDocStars }
        guard node.flags.has(.reparserTransformedLiteral) else { return text }
        // The parser turned a name into a string, or the other way around.
        guard node.kind == .stringLiteral else { return node.text }
        let quote = Text(node.asStringLiteral.tokenFlags.has(.singleQuote) ? "'" : "\"")
        return quote + text + quote
    }

    func rangeOfToken(at pos: Int) -> TextRange { file.tokenRange(at: pos, cache: Checker.current.scanCache) }

    func kindOfToken(at pos: Int) -> Kind {
        var scanner = Scanner(source: source, variant: scriptKind.languageVariant, cache: Checker.current.scanCache)
        scanner.state.pos = pos
        scanner.scan()
        return scanner.token
    }

    func errorRange(of node: Node) -> TextRange { file.errorRange(of: node, cache: Checker.current.scanCache) }

    /// The `"use strict"` among the strings that start a function's body.
    func useStrictDirective(in statements: Slice<Node>) -> Node {
        for statement in statements {
            guard statement.kind == .expressionStatement, statement.expression.kind == .stringLiteral else { return .none }
            let text = text(of: statement.expression)
            if text == "\"use strict\"" || text == "'use strict'" { return statement }
        }
        return .none
    }
}

extension Node {
    fileprivate var isInJSDocType: Bool {
        if kind == .jsDocTypeExpression { return true }
        guard flags.has(.jsDoc | .reparsed) else { return false }
        return findAncestor(self, isTypeNode).exists
    }
}

extension Text {
    /// The lines of a JSDoc comment, each without the space and the star it starts with.
    fileprivate var withoutJSDocStars: Text {
        let isBreak = { (scalar: Unicode.Scalar) in Char(Int32(scalar.value)).isLineBreak }
        let normalized = string.replacing("\r\n", with: "\n")
        let lines = normalized.unicodeScalars.split(omittingEmptySubsequences: false, whereSeparator: isBreak)
        return Text(lines.map { String($0.withoutStar) }.joined(separator: "\n"))
    }
}

extension Substring.UnicodeScalarView {
    fileprivate var withoutStar: Substring.UnicodeScalarView {
        let isSpace = { (scalar: Unicode.Scalar) in Char(Int32(scalar.value)).isWhiteSpaceLike }
        let line = drop(while: isSpace)
        return (line.first == "*" ? line.dropFirst() : line).drop(while: isSpace)
    }
}

func getTextOfNode(_ node: Node) -> Text { node.sourceFile.text(of: node) }

func declarationNameToString(_ name: Node) -> Text {
    name.isNone || name.pos == name.end ? Text("(Missing)") : getTextOfNode(name)
}

/// Whether a tag stands for an HTML element rather than a component.
func isIntrinsicJsxName(_ name: Text) -> Bool {
    !name.isEmpty && ((0x61...0x7A).contains(name[0]) || name.contains(UInt8(ascii: "-")))
}
