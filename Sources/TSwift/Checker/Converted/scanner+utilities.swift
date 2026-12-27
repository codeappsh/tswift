func declarationNameToString(_ name: Node) -> Text {
    if name.isNone || name.pos == name.end {
        return Text("(Missing)")
    }
    return getTextOfNode(name)
}

func getTextOfNode(_ node: Node) -> Text {
    return getSourceTextOfNodeFromSourceFile(node.sourceFile, node, false)
}

func identifierToKeywordKind(_ node: Identifier) -> Kind {
    return lookupKeyword(node.text)
}

func isIntrinsicJsxName(_ name: Text) -> Bool {
    return !name.isEmpty && (name[0] >= 0x61 && name[0] <= 0x7a || name.contains(0x2d))
}

func getSourceTextOfNodeFromSourceFile(_ sourceFile: SourceFileNode, _ node: Node, _ includeTrivia: Bool) -> Text {
    return getTextOfNodeFromSourceText(sourceFile.source, node, includeTrivia)
}

func getTextOfNodeFromSourceText(_ sourceText: Text, _ node: Node, _ includeTrivia: Bool) -> Text {
    if node.isMissing {
        return Text.none
    }
    var pos = node.pos
    if !includeTrivia {
        pos = skipTrivia(sourceText, pos)
    }
    var text = sourceText.slice(pos, node.end)
    if isJSDocTypeExpressionOrChild(node) {
        text = normalizeJSDocTypeSourceText(text)
    }
    if node.flags.has(.reparserTransformedLiteral) {
        // This is similar to `getLiteralTextOfNode` in the printer, but without the context of an `emitContext` to provide overrides
        if node.kind == .stringLiteral {
            if node.asStringLiteral.tokenFlags.has(.singleQuote) {
                return Text("'") + text + Text("'")
            }
            return Text("\"") + text + Text("\"")
        } else if node.kind == .identifier {
            return node.text
        }
        // Only the above node kinds are currently transformed into one another by the reparser, requiring the textual remapping.
        // (Any reamppings done by emit transforms are handled by `getLiteralTextOfNode` in the printer)
        // Fail on any other kinds.
        failBadSyntaxKind(node, [.string(Text("Unexpected reparser-transformed node kind"))])
    }
    return text
}

func isJSDocTypeExpressionOrChild(_ node: Node) -> Bool {
    if node.kind == .jsDocTypeExpression {
        return true
    }
    if !node.flags.has(.jsDoc | .reparsed) {
        return false
    }
    var current = node
    while current.exists {
        if isTypeNode(current) {
            return true
        }
        current = current.parent
    }
    return false
}

func normalizeJSDocTypeSourceText(_ text: Text) -> Text {
    let lineStarts = computeECMALineStarts(text)
    if lineStarts.count == 1 {
        return stripLeadingJSDocComment(text)
    }
    var result: Builder = .none
    result.grow(text.count)
    let newLine = Int.lf.getNewLineCharacter
    for (i, lineStart) in lineStarts.enumerated() {
        if i > 0 {
            result.writeString(newLine)
        }
        var lineEnd = text.count
        if i + 1 < lineStarts.count {
            lineEnd = lineStarts[i + 1]
        }
        let line = strings_TrimRightFunc(text.slice(lineStart, lineEnd), isLineBreak)
        result.writeString(stripLeadingJSDocComment(line))
    }
    return result.string()
}

func stripLeadingJSDocComment(_ line: Text) -> Text {
    var line = line
    line = strings_TrimLeftFunc(line, isWhiteSpaceLike)
    if !line.isEmpty && line[0] == 0x2a {
        line = line.dropFirst(1)
    }
    return strings_TrimLeftFunc(line, isWhiteSpaceLike)
}
