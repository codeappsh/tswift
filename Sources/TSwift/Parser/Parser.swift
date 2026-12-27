/// Turns source text into a syntax tree. A port of Microsoft's parser, split over several files.
///
/// Functions that parse take the current token as their start and leave the token after what they
/// parsed as the current one. `.none` means absent, as `nil` does in the original.
struct Parser: ~Copyable {
    var scanner: Scanner
    var factory: NodeFactory
    var scratch = NodeStack()
    let source: SourceText
    let options: ParseOptions
    let scriptKind: ScriptKind
    let isJavaScript: Bool

    var contextFlags: NodeFlags
    var sourceFlags = NodeFlags.none
    var parsingContexts: UInt32 = 0
    var statementHasAwaitIdentifier = false
    var identifierCount = 0
    /// Where a parenthesis was already found not to start an arrow function.
    var notParenthesizedArrow: Set<Int> = []

    var jsDiagnostics: [Diagnostic] = []
    var jsDocDiagnostics: [Diagnostic] = []
    var jsDocInfos: [JSDocInfo] = []

    // Top-level await
    /// Pairs of statement indices, first and past the last, to parse again if this is a module.
    var possibleAwaitSpans: [Int] = []
    var topLevelStart = 0

    // Declarations made from JSDoc in JavaScript files
    var reparseList: [Node] = []
    var reparsedClones: [Node] = []

    /// Every `import(...)`, import type and `require(...)`, with its first argument.
    var dynamicImports: [DynamicImport] = []
    var containsJSX = false
    var hasDeprecatedTag = false

    var commonJSModuleIndicator = Node.none
    var jsDocHasCommonJSConstruct = false

    init(source: SourceText, options: ParseOptions, scriptKind: ScriptKind, cache: TextCache) {
        self.source = source
        self.options = options
        self.scriptKind = scriptKind
        isJavaScript = scriptKind.isJavaScript
        scanner = Scanner(source: source, variant: scriptKind.languageVariant, cache: cache)
        factory = NodeFactory(in: cache.spare.pointee.nodes)
        cache.spare.pointee.nodes = .none
        contextFlags = switch scriptKind {
        case .js, .jsx: .javaScriptFile
        case .json: .javaScriptFile | .jsonFile
        default: .none
        }
    }

    // MARK: Going back

    struct Mark {
        fileprivate let scannerState: Scanner.State
        fileprivate let contextFlags: NodeFlags
        fileprivate var diagnosticCount: Int
        fileprivate let jsDiagnosticCount: Int
        fileprivate let jsDocInfoCount: Int
        fileprivate let reparsedCloneCount: Int
        fileprivate var dynamicImportCount: Int
        fileprivate let statementHasAwaitIdentifier: Bool
        fileprivate let hasError: Bool
        fileprivate let commonJSModuleIndicator: Node
        fileprivate let jsDocHasCommonJSConstruct: Bool

        /// Going back to this mark will keep the errors and imports found since.
        mutating func keepResults(of parser: borrowing Parser) {
            diagnosticCount = parser.scanner.diagnostics.items.count
            dynamicImportCount = parser.dynamicImports.count
        }
    }

    @inline(__always)
    func mark() -> Mark {
        Mark(scannerState: scanner.state, contextFlags: contextFlags,
             diagnosticCount: scanner.diagnostics.items.count, jsDiagnosticCount: jsDiagnostics.count,
             jsDocInfoCount: jsDocInfos.count, reparsedCloneCount: reparsedClones.count,
             dynamicImportCount: dynamicImports.count,
             statementHasAwaitIdentifier: statementHasAwaitIdentifier, hasError: scanner.diagnostics.hasError,
             commonJSModuleIndicator: commonJSModuleIndicator, jsDocHasCommonJSConstruct: jsDocHasCommonJSConstruct)
    }

    @inline(__always)
    mutating func rewind(_ mark: Mark) {
        scanner.rewind(to: mark.scannerState)
        contextFlags = mark.contextFlags
        scanner.diagnostics.items.truncate(to: mark.diagnosticCount)
        scanner.diagnostics.hasError = mark.hasError
        statementHasAwaitIdentifier = mark.statementHasAwaitIdentifier
        if isJavaScript {
            jsDiagnostics.truncate(to: mark.jsDiagnosticCount)
            reparsedClones.truncate(to: mark.reparsedCloneCount)
            commonJSModuleIndicator = mark.commonJSModuleIndicator
            jsDocHasCommonJSConstruct = mark.jsDocHasCommonJSConstruct
        }
        jsDocInfos.truncate(to: mark.jsDocInfoCount)
        dynamicImports.truncate(to: mark.dynamicImportCount)
    }

    /// Runs `body`, then returns to the current token.
    @inline(__always)
    mutating func lookAhead(_ body: (inout Parser) -> Bool) -> Bool {
        let start = mark()
        let result = body(&self)
        rewind(start)
        return result
    }

    /// Runs `body` and stays where it ended, unless it returns nothing.
    @inline(__always)
    mutating func attempt(_ body: (inout Parser) -> Node) -> Node {
        let start = mark()
        let result = body(&self)
        if result.isNone { rewind(start) }
        return result
    }

    // MARK: Finishing nodes

    @inline(__always)
    mutating func finish(_ node: Node, _ pos: Int) -> Node {
        finish(node, pos, scanner.tokenFullStart)
    }

    @inline(__always)
    mutating func finish(_ node: Node, _ pos: Int, _ end: Int) -> Node {
        node.pos = pos
        node.end = end
        node.flags |= contextFlags
        if _slowPath(scanner.diagnostics.hasError) {
            node.flags |= .thisNodeHasError
            scanner.diagnostics.hasError = false
        }
        return node
    }

    /// Runs `body` with some context flags changed.
    @inline(__always)
    mutating func withContext<T>(_ flags: NodeFlags, _ isOn: Bool, _ body: (inout Parser) -> T) -> T {
        let saved = contextFlags
        setContext(flags, isOn)
        defer { contextFlags = saved }
        return body(&self)
    }

    @inline(__always)
    mutating func setContext(_ flags: NodeFlags, _ isOn: Bool) {
        contextFlags = isOn ? contextFlags | flags : contextFlags & ~flags
    }
}

/// The JSDoc comments attached to a node.
struct JSDocInfo {
    let parent: Node
    let comments: [Node]
}

/// Whether the token about to be parsed has a JSDoc comment before it, and what the comment holds.
struct JSDocMark {
    let flags: TokenFlags
    @inline(__always) var exists: Bool { flags.has(.precedingJSDocComment) }
    @inline(__always) var hasDeprecated: Bool { flags.has(.precedingJSDocWithDeprecated) }
    @inline(__always) var hasSeeOrLink: Bool { flags.has(.precedingJSDocWithSeeOrLink) }
}

extension Array {
    @inline(__always)
    mutating func truncate(to count: Int) {
        if _slowPath(self.count > count) { removeSubrange(count...) }
    }
}
