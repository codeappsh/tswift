/// Rebuilds trees: `visit` gives what to put in the place of a node, or nothing to leave it out.
///
/// Only what changed is made anew, and the nodes around it.
final class NodeVisitor {
    private let context: EmitContext
    private let visit: (Node) -> Node
    /// Steps in when a child is visited, or a list of children, as part of visiting their parent.
    private let visitChild: ((Node, NodeVisitor) -> Node)?
    private let visitChildren: ((NodeList, NodeVisitor) -> NodeList)?

    init(
        _ context: EmitContext, visitChild: ((Node, NodeVisitor) -> Node)? = nil,
        visitChildren: ((NodeList, NodeVisitor) -> NodeList)? = nil, _ visit: @escaping (Node) -> Node
    ) {
        self.context = context
        self.visitChild = visitChild
        self.visitChildren = visitChildren
        self.visit = visit
    }

    func visitNode(_ node: Node) -> Node {
        if node.isNone { return .none }
        let visited = visit(node)
        guard visited.exists, visited.kind == .syntaxList else { return visited }
        precondition(visited.asSyntaxList.children.count == 1, "Only a single node fits here")
        return visited.asSyntaxList.children[0]
    }

    func visitNodes(_ list: NodeList) -> NodeList {
        if list.isNone { return .none }
        let visited = visitSlice(list.nodes)
        defer { visited.discard() }
        if visited.elementsEqual(list) { return list }
        return context.factory.makeList(Array(visited), pos: list.pos, end: list.end, flags: list.flags)
    }

    /// Lists that nodes turned into become part of the result.
    func visitSlice(_ nodes: Slice<Node>) -> Slice<Node> {
        var result = Slice<Node>(capacity: nodes.count)
        for node in nodes {
            let visited = visit(node)
            if visited.isNone { continue }
            if visited.kind == .syntaxList { result.append(contentsOf: visited.asSyntaxList.children.nodes) } else { result.append(visited) }
        }
        return result
    }

    func visitModifiers(_ list: NodeList) -> NodeList { visitNodes(list) }

    func visitEachChild(_ node: Node) -> Node {
        if node.isNone { return .none }
        let copy = context.factory.clone(node)
        copy.mapChildren(
            node: { visitChild?($0, self) ?? visitNode($0) },
            list: { visitChildren?($0, self) ?? visitNodes($0) })
        return context.keep(copy, insteadOf: node)
    }
}
