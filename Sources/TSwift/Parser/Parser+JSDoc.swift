/// JSDoc comments. In JavaScript they hold the types, so they are parsed right away and their tags
/// become part of the tree. In TypeScript a flag on the node is enough until someone asks.
extension Parser {
    @inline(__always)
    mutating func attachJSDoc(to node: Node, _ mark: JSDocMark) {
        if _slowPath(mark.exists) { attachExistingJSDoc(to: node, mark) }
    }

    @inline(never)
    private mutating func attachExistingJSDoc(to node: Node, _ mark: JSDocMark) {
        if !isJavaScript {
            node.flags |= .hasJSDoc
            if mark.hasDeprecated { node.flags |= .possiblyContainsDeprecatedTag }
            // Names in @see and @link count as used, so those are needed now. Declaration files are never
            // checked for unused names, so there they can wait too. The original parses them anyway.
            guard mark.hasSeeOrLink, !options.isDeclarationFile else { return }
        }
        hasDeprecatedTag = false
        var comments: [Node] = []
        var pos = node.pos
        for range in Comments.jsDoc(of: node, in: source) {
            let comment = parseJSDocComment(range, pos)
            comment.parent = node
            comments.append(comment)
            pos = comment.end
        }
        guard !comments.isEmpty else { return }
        node.flags |= .hasJSDoc
        if hasDeprecatedTag { node.flags |= .possiblyContainsDeprecatedTag }
        hasDeprecatedTag = false
        if isJavaScript { reparseTags(of: node, comments) }
        jsDocInfos.append(JSDocInfo(parent: node, comments: comments))
    }

    private mutating func parseJSDocComment(_ range: TextRange, _ fullStart: Int) -> Node {
        let savedState = scanner.state
        let (savedFlags, savedContexts) = (contextFlags, parsingContexts)
        let (savedHasError, savedAwait) = (scanner.diagnostics.hasError, statementHasAwaitIdentifier)
        let errorCount = scanner.diagnostics.items.count
        let limit = scanner.endText(at: range.end - 2)
        scanner.resetPosition(range.pos + 3)
        contextFlags |= .jsDoc
        parsingContexts |= ParsingContext.jsDocComment.bit

        let comment = parseJSDocCommentBody(range, fullStart)

        // Only JavaScript files report these.
        if contextFlags.has(.javaScriptFile) { jsDocDiagnostics += scanner.diagnostics.items[errorCount...] }
        scanner.diagnostics.items.truncate(to: errorCount)
        scanner.restoreText(limit)
        scanner.rewind(to: savedState)
        (contextFlags, parsingContexts) = (savedFlags, savedContexts)
        (scanner.diagnostics.hasError, statementHasAwaitIdentifier) = (savedHasError, savedAwait)
        return comment
    }

    // MARK: Tokens

    @inline(__always) @discardableResult
    mutating func nextJSDocToken() -> Kind { scanner.scanJSDocToken() }

    mutating func parseOptionalJSDoc(_ kind: Kind) -> Bool {
        guard token == kind else { return false }
        nextJSDocToken()
        return true
    }

    mutating func parseExpectedJSDoc(_ kind: Kind) {
        if token == kind { nextJSDocToken() } else { errorExpected(kind) }
    }

    private var isAtSpace: Bool { token == .whitespaceTrivia || token == .newLineTrivia }

    /// Space before the end of the comment is left alone, so no node ends up covering it.
    private mutating func isOnlySpaceLeft() -> Bool {
        isAtSpace && lookAhead {
            repeat { $0.nextJSDocToken() } while $0.isAtSpace
            return $0.token == .endOfFile
        }
    }

    mutating func skipJSDocSpace() {
        if isOnlySpaceLeft() { return }
        while isAtSpace { nextJSDocToken() }
    }

    /// Also skips the asterisk that starts a line. Returns the indentation of the line this ends on,
    /// or an empty range if it is still the same line.
    @discardableResult
    mutating func skipJSDocSpaceOrAsterisk() -> TextRange {
        if isOnlySpaceLeft() { return TextRange(0, 0) }
        var followsLineBreak = hasPrecedingLineBreak
        var lineStart = -1
        while followsLineBreak && token == .asteriskToken || isAtSpace {
            if token == .newLineTrivia {
                followsLineBreak = true
                lineStart = scanner.tokenEnd
            } else if token == .asteriskToken {
                followsLineBreak = false
            }
            nextJSDocToken()
        }
        return lineStart < 0 ? TextRange(0, 0) : TextRange(lineStart, scanner.tokenFullStart)
    }

    // MARK: The comment

    private mutating func parseJSDocCommentBody(_ range: TextRange, _ fullStart: Int) -> Node {
        var writer = JSDocCommentWriter(indent: range.pos + 4 - lineStart(before: range.pos), state: .sawAsterisk)
        var tags: [Node] = []
        var textEnd = -1
        var linkEnd = range.pos

        nextJSDocToken()
        while parseOptionalJSDoc(.whitespaceTrivia) {}
        if parseOptionalJSDoc(.newLineTrivia) {
            writer.state = .beginningOfLine
            writer.indent = 0
        }
        while token != .endOfFile {
            writer.noteBackticks(token)
            switch token {
            case .atToken where !writer.isInCodeBlock && scanner.canFollowJSDocAt():
                writer.text.trimTrailingSpace()
                if textEnd < 0 { textEnd = nodePos }
                tags.append(parseJSDocTag(tags, writer.indent))
                writer.startLine()
                writer.margin = -1
            case .whitespaceTrivia:
                writer.addSpace(scanner.bytes(scanner.tokenStart, scanner.tokenEnd), startsSaving: false)
            case .openBraceToken where !writer.isInCodeBlock:
                writer.state = .savingComments
                let commentEnd = scanner.tokenFullStart
                let link = parseJSDocLink(scanner.tokenEnd - 1)
                if link.exists {
                    if linkEnd == range.pos { writer.text.trimLeadingLineBreaks() }
                    writer.addLink(makeText(writer.text, linkEnd, commentEnd), link)
                    linkEnd = scanner.tokenEnd
                } else {
                    writer.addToken(token, scanner.bytes(scanner.tokenStart, scanner.tokenEnd))
                }
            default:
                writer.addToken(token, scanner.bytes(scanner.tokenStart, scanner.tokenEnd))
            }
            nextJSDocToken(for: writer)
        }

        if textEnd < 0 { textEnd = scanner.tokenFullStart }
        if !writer.text.isEmpty {
            writer.text.trimLastPiece()
            writer.parts.append(makeText(writer.text, linkEnd, textEnd))
        }
        let comment = factory.makeList(writer.parts, pos: range.pos, end: textEnd)
        let tagList = tags.isEmpty ? .none : factory.makeList(tags, pos: tags[0].pos, end: tags[tags.count - 1].end)
        return finish(factory.makeJSDoc(comment: comment, tags: tagList), fullStart, range.end)
    }

    private func lineStart(before pos: Int) -> Int {
        var start = pos
        while start > 0, source.byte(start - 1) != 0x0A { start -= 1 }
        return start
    }

    private mutating func makeText(_ text: JSDocTextBuffer, _ pos: Int, _ end: Int) -> Node {
        finish(factory.makeJSDocText(text: scanner.makeText(text.bytes)), pos, end)
    }

    private mutating func nextJSDocToken(for writer: JSDocCommentWriter) {
        if writer.state.isSaving { scanner.scanJSDocCommentText(inBackticks: writer.state == .savingBackticks) }
        else { scanner.scanJSDocToken() }
    }

    // MARK: The text after a tag

    mutating func parseTrailingTagComments(_ pos: Int, _ end: Int, _ margin: Int, _ indentation: TextRange) -> NodeList {
        let margin = indentation.count == 0 ? margin + end - pos : margin
        let rest = min(indentation.pos + margin, indentation.end)
        return parseTagComments(margin, initial: scanner.bytes(rest, indentation.end))
    }

    /// `initial` is what the first line has beyond the margin; nothing if the text starts on a new line.
    mutating func parseTagComments(_ indent: Int, initial: [UInt8]? = nil) -> NodeList {
        let pos = nodePos
        var writer = JSDocCommentWriter(indent: indent, state: .beginningOfLine)
        var textStart = pos
        if let initial {
            if !initial.isEmpty { writer.push(initial) }
            writer.state = .sawAsterisk
        }
        while token != .endOfFile {
            writer.noteBackticks(token)
            if token == .atToken, !writer.isInCodeBlock, scanner.canFollowJSDocAt() {
                scanner.resetPosition(scanner.tokenEnd - 1)
                break
            }
            switch token {
            case .whitespaceTrivia:
                writer.addSpace(scanner.bytes(scanner.tokenStart, scanner.tokenEnd), startsSaving: true)
            case .openBraceToken where !writer.isInCodeBlock:
                writer.state = .savingComments
                let commentEnd = scanner.tokenFullStart
                let link = parseJSDocLink(scanner.tokenEnd - 1)
                if link.exists {
                    writer.addLink(makeText(writer.text, textStart, commentEnd), link)
                    textStart = scanner.tokenEnd
                } else {
                    writer.addToken(token, scanner.bytes(scanner.tokenStart, scanner.tokenEnd))
                }
            default:
                writer.addToken(token, scanner.bytes(scanner.tokenStart, scanner.tokenEnd))
            }
            nextJSDocToken(for: writer)
        }
        writer.text.trimLeadingLineBreaks()
        writer.text.trimTrailingSpace()
        if !writer.text.isEmpty { writer.parts.append(makeText(writer.text, textStart, nodePos)) }
        return writer.parts.isEmpty ? .none : factory.makeList(writer.parts, pos: pos, end: scanner.tokenEnd)
    }

    // MARK: Links

    /// `{@link name text}`, starting at the brace.
    private mutating func parseJSDocLink(_ pos: Int) -> Node {
        let start = mark()
        guard let kind = parseJSDocLinkStart() else {
            rewind(start)
            return .none
        }
        nextJSDocToken()
        skipJSDocSpace()
        let name = parseJSDocLinkName()
        var bytes: [UInt8] = []
        while token != .closeBraceToken, token != .newLineTrivia, token != .endOfFile {
            bytes += scanner.bytes(scanner.tokenStart, scanner.tokenEnd)
            nextJSDocToken()
        }
        let text = scanner.makeText(bytes)
        let node = switch kind {
        case .link: factory.makeJSDocLink(name: name, text: text)
        case .code: factory.makeJSDocLinkCode(name: name, text: text)
        case .plain: factory.makeJSDocLinkPlain(name: name, text: text)
        }
        return finish(node, pos, scanner.tokenEnd)
    }

    enum JSDocLinkKind { case link, code, plain }

    mutating func parseJSDocLinkStart() -> JSDocLinkKind? {
        skipJSDocSpaceOrAsterisk()
        guard token == .openBraceToken, nextJSDocToken() == .atToken, nextJSDocToken().isIdentifierOrKeyword else { return nil }
        let name = scanner.tokenValue()
        if name == "link" { return .link }
        if name == "linkcode" { return .code }
        return name == "linkplain" ? .plain : nil
    }

    mutating func parseJSDocLinkName() -> Node {
        guard token.isIdentifierOrKeyword else { return .none }
        let pos = nodePos
        var name = parseIdentifierName()
        while parseOptional(.dotToken) {
            let right = token == .privateIdentifier ? makeMissingIdentifier() : parseIdentifierName()
            name = finish(factory.makeQualifiedName(left: name, right: right), pos)
        }
        while token == .privateIdentifier {
            _ = scanner.rescanHash()
            nextJSDocToken()
            let right = parseIdentifier()
            name = finish(factory.makeQualifiedName(left: name, right: right), pos)
        }
        return name
    }
}
