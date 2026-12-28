/// Strings, comments and lines around a place.
extension FileNavigator {
    /// Whether `pos` is inside of a string or template, whose token is `previous`.
    func isInString(_ pos: Int, after previous: Node) -> Bool {
        guard previous.exists, previous.kind == .stringLiteral || isTemplateLiteralKind(previous.kind) else { return false }
        if start(of: previous) < pos, pos < previous.end { return true }
        return pos == previous.end && isUnterminatedLiteral(previous)
    }

    /// The comment that `pos` is in.
    func comment(at pos: Int) -> CommentRange? {
        let next = token(at: pos)
        if start(of: next) <= pos, pos < next.end { return nil }
        // Between two tokens, comments go with the one before if they start on its line.
        let previous = precedingToken(before: pos)
        let comments = (previous.exists ? Comments.trailing(source, previous.end) : []) + Comments.leading(source, next.pos)
        return comments.first { comment in
            let range = comment.range
            // At its very end, a comment only goes on if the line or the file ends there as well.
            return range.pos < pos && pos < range.end || pos == range.end && (!comment.isMultiLine || pos == source.count)
        }
    }

    /// The quotes that the file uses, going by its first import.
    var quote: UInt8 {
        guard let first = file.imports.first(where: { $0.kind == .stringLiteral && !$0.flags.has(.reparsed) }) else {
            return UInt8(ascii: "\"")
        }
        return source[start(of: first)]
    }

    // MARK: Lines

    func startOfLine(at pos: Int) -> Int {
        var start = pos
        while start > 0, !source[start - 1].isLineBreak { start -= 1 }
        return start
    }

    /// Before the line break.
    func endOfLine(at pos: Int) -> Int {
        var end = pos
        while end < source.count, !source[end].isLineBreak { end += 1 }
        return end
    }

    /// The blanks that the line starts with.
    func indentation(at pos: Int) -> String {
        let start = startOfLine(at: pos)
        var end = start
        while end < pos, source[end] == UInt8(ascii: " ") || source[end] == UInt8(ascii: "\t") { end += 1 }
        return source.string(start, end)
    }

    // MARK: Missing semicolons

    /// Whether a statement could end at `pos` although there is no semicolon.
    func canEndStatement(at pos: Int, _ context: Node) -> Bool {
        var node = context
        while node.exists, node.end == pos {
            if node.kind.semicolonRule != nil { return canEndWithoutSemicolon(node) }
            node = node.parent
        }
        return false
    }

    private func canEndWithoutSemicolon(_ node: Node) -> Bool {
        let last = lastToken(of: node)
        if last.exists, last.kind == .semicolonToken { return false }
        switch node.kind.semicolonRule {
        case .orComma: if last.exists, last.kind == .commaToken { return false }
        case .orModuleBody: if lastChild(of: node).exists, lastChild(of: node).kind == .moduleBlock { return false }
        case .orFunctionBody: if lastChild(of: node).exists, isFunctionBlock(lastChild(of: node)) { return false }
        case .always: break
        case nil: return false
        }
        if node.kind == .doStatement { return true }
        let next = nextToken(after: node, in: file.node)
        return next.isNone || next.kind == .closeBraceToken || !areOnSameLine(node.end, start(of: next))
    }

    /// Whether the file looks like its author writes semicolons. Goes by the first few statements.
    var usesSemicolons: Bool {
        var (with, without) = (0, 0)
        let enough = 5
        func visit(_ node: Node) -> Bool {
            if node.flags.has(.reparsed) { return false }
            let last = node.kind.semicolonRule == .always || node.kind.semicolonRule == .orComma ? lastToken(of: node) : .none
            if last.exists, last.kind == .semicolonToken {
                with += 1
            } else if node.kind.semicolonRule == .always {
                without += 1
            } else if last.exists, last.kind != .commaToken, !areOnSameLine(start(of: last), skipTrivia(source, last.end)) {
                without += 1
            }
            return with + without >= enough || node.forEachChild(visit)
        }
        file.node.forEachChild(visit)
        // A single statement without one may just not be finished.
        if without == 0 || with == 0 && without <= 1 { return true }
        return with * enough > without
    }
}

/// What has to end a statement or member, where a line break can take the place of a semicolon.
private enum SemicolonRule { case always, orComma, orFunctionBody, orModuleBody }

extension Kind {
    fileprivate var semicolonRule: SemicolonRule? {
        switch self {
        case .callSignature, .constructSignature, .indexSignature, .propertySignature, .methodSignature: .orComma
        case .functionDeclaration, .constructor, .methodDeclaration, .getAccessor, .setAccessor: .orFunctionBody
        case .moduleDeclaration: .orModuleBody
        case .variableStatement, .expressionStatement, .doStatement, .continueStatement, .breakStatement, .returnStatement,
             .throwStatement, .debuggerStatement, .propertyDeclaration, .typeAliasDeclaration, .importDeclaration,
             .importEqualsDeclaration, .exportDeclaration, .namespaceExportDeclaration, .exportAssignment: .always
        default: nil
        }
    }
}

extension Text {
    func quoted(with quote: UInt8) -> Text {
        let mark = Text(String(UnicodeScalar(quote)))
        return mark + escaped(quote: quote) + mark
    }
}
