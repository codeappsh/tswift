/// Walks a tree once, giving every declaration its symbol and every reference its place in the
/// control flow. Everything it makes lives in the same heap as the tree and goes away with it.
struct Binder: ~Copyable {
    let file: SourceFile
    let cache: TextCache
    var arena: Arena
    /// Those of all files are kept together. Checkers have memory for every page with a symbol they looked at.
    private var symbolArena: Arena

    // Asked for every node, so kept here instead of looked up in the file.
    let isJavaScript: Bool
    let isDeclarationFile: Bool
    /// Whether to report reserved words used as names. Not if the file has syntax errors already.
    let checksNames: Bool

    /// Where declarations go: `container` for `var` and members, `blockContainer` for `let`.
    var container = Node.none
    var thisContainer = Node.none
    var blockContainer = Node.none
    private var lastContainer = Node.none

    var flow = FlowState()
    let unreachable: FlowNode
    /// The start of every function that says nothing about where it starts.
    let plainStart: FlowNode
    var trueTarget = FlowNode.none
    var falseTarget = FlowNode.none
    var preSwitchFlow = FlowNode.none
    var hasFlowEffects = false
    var isInAssignmentPattern = false

    var seenThis = false
    var emitFlags = NodeFlags.none
    var seenParseError = false
    var seenCommonJSIndicator = false
    var deferredAssignments: [DeferredAssignment] = []
    /// Modules known to hold more than const enums.
    var fullModules: Set<Symbol> = []
    var symbolCount = 0
    var diagnostics: [Diagnostic] = []

    /// The control flow of the function being bound. Saved and restored around nested functions.
    struct FlowState {
        var current = FlowNode.none
        var breakTarget = FlowNode.none
        var continueTarget = FlowNode.none
        var returnTarget = FlowNode.none
        var exceptionTarget = FlowNode.none
        var hasExplicitReturn = false
        var labels: [ActiveLabel] = []
    }

    struct ActiveLabel {
        let name: Text
        let breakTarget: FlowNode
        var continueTarget = FlowNode.none
        var isUsed = false
    }

    /// `f.a = 1`. Bound last, because `f` may be declared further down.
    struct DeferredAssignment {
        let node: Node
        let container: Node
        let blockContainer: Node
    }

    private init(_ file: SourceFile, _ cache: TextCache) {
        self.file = file
        self.cache = cache
        arena = Arena(in: cache.spare.pointee.nodes)
        cache.spare.pointee.nodes = .none
        symbolArena = Arena(in: cache.spare.pointee.symbols)
        cache.spare.pointee.symbols = .none
        isJavaScript = file.node.isInJavaScriptFile
        isDeclarationFile = file.isDeclarationFile
        checksNames = file.diagnostics.isEmpty
        unreachable = .make(.unreachable, in: &arena)
        plainStart = .make(.start, in: &arena)
    }

    /// Binds a file. The file must not be in use anywhere else, and not be bound yet.
    static func bind(_ file: SourceFile, cache: TextCache) {
        var binder = Binder(file, cache)
        binder.bind(file.node)
        binder.bindDeferredAssignments()
        binder.finish()
    }

    private mutating func finish() {
        let (nodes, symbols) = (arena.finish(), symbolArena.finish())
        cache.spare.pointee.nodes = nodes.left
        cache.spare.pointee.symbols = symbols.left
        file.finishBinding(chunks: nodes.used + symbols.used, symbolCount: symbolCount, diagnostics: diagnostics)
    }

    // MARK: Symbols and tables

    mutating func makeSymbol(_ flags: SymbolFlags, _ name: Text) -> Symbol {
        symbolCount &+= 1
        return .make(flags, name, in: &symbolArena)
    }

    /// The tables are made on first use; most symbols never need them.
    mutating func members(of symbol: Symbol) -> SymbolTable {
        if symbol.members.isNone { symbol.members = .make(in: &arena) }
        return symbol.members
    }

    mutating func exports(of symbol: Symbol) -> SymbolTable {
        if symbol.exports.isNone { symbol.exports = .make(in: &arena) }
        return symbol.exports
    }

    mutating func locals(of container: Node) -> SymbolTable {
        if container.locals.isNone { container.locals = .make(in: &arena) }
        return container.locals
    }

    /// Containers with locals are chained in source order.
    mutating func chain(_ container: Node) {
        if lastContainer.exists { lastContainer.nextContainer = container }
        lastContainer = container
    }

    // MARK: Errors

    func makeError(_ message: Message, _ node: Node, _ arguments: [String] = []) -> Diagnostic {
        Diagnostic(message, file.errorRange(of: node, cache: cache), arguments)
    }

    mutating func error(_ message: Message, _ node: Node, _ arguments: [String] = []) {
        diagnostics.append(makeError(message, node, arguments))
    }

    mutating func errorOnFirstToken(_ message: Message, _ node: Node, _ arguments: [String] = []) {
        diagnostics.append(Diagnostic(message, file.tokenRange(at: node.pos, cache: cache), arguments))
    }
}
