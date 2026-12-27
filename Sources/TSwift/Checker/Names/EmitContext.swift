/// Makes nodes that are not in any file, and keeps what the printer has to know about them.
final class EmitContext {
    var factory = NodeFactory(in: .none, isForFile: false, flags: .synthesized)
    private var originals: [Node: Node] = [:]
    private var hints: [Node: Hints] = [:]
    private(set) var uniqueNames: Set<Node> = []
    /// Where the comments of a node come from, if not from where it was made from.
    private(set) var commentSources: [Node: Node] = [:]
    /// Type arguments to show in a name that cannot hold any.
    private(set) var displayTypeArguments: [Node: NodeList] = [:]

    /// How to print a node.
    struct Hints {
        var flags = EmitFlags.none
        var leadingComments: [SyntheticComment] = []
        var trailingComments: [SyntheticComment] = []
    }

    deinit { ChunkPool.shared.give(factory.arena.finish().used) }

    // MARK: Where nodes come from

    func original(_ node: Node) -> Node { originals[node] ?? .none }

    /// Follows a node back to the one it was made from.
    func mostOriginal(_ node: Node) -> Node {
        var node = node
        while let original = originals[node] { node = original }
        return node
    }

    /// The node in a source file that a node was made from, if there is one.
    func parseNode(_ node: Node) -> Node {
        let original = mostOriginal(node)
        return original.exists && isParseTreeNode(original) ? original : .none
    }

    func setOriginal(_ node: Node, _ original: Node) { setOriginalEx(node, original, false) }

    func setOriginalEx(_ node: Node, _ original: Node, _ allowOverwrite: Bool) {
        if let existing = originals[node] {
            precondition(allowOverwrite || existing == original, "Original node already set.")
            originals[node] = original
            return
        }
        originals[node] = original
        if let inherited = hints[original] { hints[node] = inherited }
        if let arguments = displayTypeArguments[original] { displayTypeArguments[node] = arguments }
    }

    // MARK: Names that are not taken

    /// A name like the one given. The printer has to make sure that nothing else is called that.
    func makeUniqueName(_ base: Text) -> Node {
        let name = factory.makeIdentifier(text: base)
        uniqueNames.insert(name)
        return name
    }

    /// A name for something that has none.
    func makeName(for node: Node) -> Node { makeUniqueName(Text("(generated@\(node.raw))")) }

    // MARK: How to print them

    func hints(for node: Node) -> Hints? { hints[node] }
    func setEmitFlags(_ node: Node, _ flags: EmitFlags) { hints[node, default: Hints()].flags = flags }
    func addEmitFlags(_ node: Node, _ flags: EmitFlags) { hints[node, default: Hints()].flags |= flags }
    func setDisplayTypeArguments(_ node: Node, _ arguments: NodeList) { displayTypeArguments[node] = arguments }
    func clearDisplayTypeArguments() { displayTypeArguments.removeAll() }

    func takeComments(_ node: Node, from source: Node) { commentSources[node] = source }

    @discardableResult
    func addSyntheticLeadingComment(_ node: Node, _ kind: Kind, _ text: Text, _ hasTrailingNewLine: Bool) -> Node {
        hints[node, default: Hints()].leadingComments
            .append(SyntheticComment(kind: kind, text: text, hasTrailingNewLine: hasTrailingNewLine))
        return node
    }

    @discardableResult
    func addSyntheticTrailingComment(_ node: Node, _ kind: Kind, _ text: Text, _ hasTrailingNewLine: Bool) -> Node {
        hints[node, default: Hints()].trailingComments
            .append(SyntheticComment(kind: kind, text: text, hasTrailingNewLine: hasTrailingNewLine))
        return node
    }
}

struct SyntheticComment {
    let kind: Kind
    let text: Text
    let hasTrailingNewLine: Bool
}

struct EmitFlags: FlagSet {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    static var none: Self { Self(raw: 0) }
    static var singleLine: Self { .bit(0) }
    static var noAsciiEscaping: Self { .bit(1) }
    static var noIndentation: Self { .bit(2) }
    static var noComments: Self { .bit(3) }
}
