/// What every node has, for views of one kind of node.
extension NodeView {
    @inline(__always) var kind: Kind { node.kind }
    @inline(__always) var parent: Node {
        get { node.parent }
        nonmutating set { node.parent = newValue }
    }
    @inline(__always) var flags: NodeFlags {
        get { node.flags }
        nonmutating set { node.flags = newValue }
    }
    @inline(__always) var pos: Int { node.pos }
    @inline(__always) var end: Int { node.end }
    @inline(__always) var loc: TextRange { node.range }
    @inline(__always) var sourceFile: SourceFileNode { node.sourceFile }

    @inline(__always) @discardableResult
    func forEachChild(_ visit: (Node) -> Bool) -> Bool { node.forEachChild(visit) }
}

extension Node {
    @inline(__always) var loc: TextRange {
        get { range }
        nonmutating set { range = newValue }
    }

    /// The file this node is in, or nothing for a node that is not part of a tree.
    var sourceFile: SourceFileNode {
        var node = self
        while node.exists, node.kind != .sourceFile { node = node.parent }
        return SourceFileNode(node)
    }
}
