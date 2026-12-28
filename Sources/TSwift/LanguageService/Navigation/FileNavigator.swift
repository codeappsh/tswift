/// Finds its way around the tree of one file, including the tokens that the tree leaves out.
///
/// The tree has no nodes for tokens such as `(` or `,`. They are scanned when somebody asks for them, and are
/// kept, so the same token is always the same node. JSDoc comments count as comments, not as part of the tree.
final class FileNavigator {
    private struct TokenKey: Hashable {
        let parent: Node
        let pos: Int
        let end: Int
    }

    let file: SourceFile
    let source: SourceText
    /// What tokens are looked for in: the whole file, or some code in one of its comments.
    var root: Node
    private let cache: TextCache
    private var tokens: [TokenKey: Node] = [:]
    private var factory = NodeFactory(in: .none)

    init(_ file: SourceFile, cache: TextCache) {
        self.file = file
        source = file.source
        root = file.node
        self.cache = cache
    }

    deinit { ChunkPool.shared.give(factory.arena.finish().used) }

    // MARK: Parts

    /// The nodes right below another one, without those that stand for something in a comment.
    func children(of node: Node) -> [Node] {
        var children: [Node] = []
        node.forEachChild { child in
            if !child.flags.has(.reparsed) { children.append(child) }
            return false
        }
        return children
    }

    /// Where a node starts after the space and comments before it.
    func start(of node: Node) -> Int { node.isMissing ? node.pos : skipTrivia(source, node.pos) }

    /// A scanner that is at the first token from `pos` on.
    func scanner(at pos: Int) -> Scanner {
        var scanner = Scanner(source: source, variant: file.scriptKind.languageVariant, cache: cache)
        scanner.resetPosition(pos)
        scanner.scan()
        return scanner
    }

    /// The token that a scanner is at, as a node below `parent`.
    func token(_ scanner: borrowing Scanner, in parent: Node) -> Node {
        let (pos, end, kind) = (scanner.tokenFullStart, scanner.tokenEnd, scanner.token)
        let key = TokenKey(parent: parent, pos: pos, end: end)
        if let token = tokens[key], token.kind == kind { return token }
        let token = makeToken(kind, source.slice(scanner.tokenStart, end), scanner.tokenFlags)
        token.range = TextRange(pos, end)
        token.parent = parent
        tokens[key] = token
        return token
    }

    private func makeToken(_ kind: Kind, _ text: Text, _ flags: TokenFlags) -> Node {
        switch kind {
        case .numericLiteral: factory.makeNumericLiteral(text: text, tokenFlags: flags)
        case .bigIntLiteral: factory.makeBigIntLiteral(text: text, tokenFlags: flags)
        case .stringLiteral: factory.makeStringLiteral(text: text, tokenFlags: flags)
        case .jsxText, .jsxTextAllWhiteSpaces:
            factory.makeJsxText(text: text, containsOnlyTriviaWhiteSpaces: kind == .jsxTextAllWhiteSpaces)
        case .regularExpressionLiteral: factory.makeRegularExpressionLiteral(text: text, tokenFlags: flags)
        case .noSubstitutionTemplateLiteral: factory.makeNoSubstitutionTemplateLiteral(text: text, templateFlags: flags)
        case .templateHead: factory.makeTemplateHead(text: text, rawText: .none, templateFlags: flags)
        case .templateMiddle: factory.makeTemplateMiddle(text: text, rawText: .none, templateFlags: flags)
        case .templateTail: factory.makeTemplateTail(text: text, rawText: .none, templateFlags: flags)
        case .identifier: factory.makeIdentifier(text: text)
        case .privateIdentifier: factory.makePrivateIdentifier(text: text)
        default: factory.makeToken(kind)
        }
    }

    /// The tokens below `parent` from `start` until `end`, as the scanner sees them.
    func tokens(from start: Int, to end: Int, in parent: Node) -> [Node] {
        if start >= end { return [] }
        var tokens: [Node] = []
        var scanner = scanner(at: start)
        while scanner.tokenFullStart < end, scanner.token != .endOfFile {
            scanner.splitForJSX(in: parent)
            tokens.append(token(scanner, in: parent))
            scanner.scan()
        }
        return tokens
    }

    // MARK: Lines

    func line(of pos: Int) -> Int { file.lineMap.line(of: pos) }
    func areOnSameLine(_ first: Int, _ second: Int) -> Bool { line(of: first) == line(of: second) }
}

extension Scanner {
    /// Between the elements of JSX, `<<` is two tokens.
    mutating func splitForJSX(in parent: Node) {
        if token == .lessThanLessThanToken, parent.isJSXChild { rescanJSXToken() }
    }
}

extension Node {
    var isToken: Bool { kind.isBetween(.firstToken, .lastToken) }

    fileprivate var isJSXChild: Bool {
        switch kind {
        case .jsxElement, .jsxExpression, .jsxSelfClosingElement, .jsxText, .jsxFragment: true
        default: false
        }
    }

    var isBlankJSXText: Bool { kind == .jsxText && asJsxText.containsOnlyTriviaWhiteSpaces }
    var isTokenWithText: Bool { isToken && !isBlankJSXText }
}
