extension EmitContext {
    /// A copy of one node with the same children. It says where it came from.
    func clone(_ node: Node) -> Node {
        let copy = factory.clone(node)
        setOriginal(copy, node)
        return copy
    }

    /// The node with changed fields: a copy, or the node itself if nothing turned out different.
    func update<View: NodeView>(_ view: View, _ change: (View) -> Void) -> Node {
        let node = view.node
        let copy = factory.clone(node)
        change(View(copy))
        return keep(copy, insteadOf: node)
    }

    /// The copy if it differs from the node it was made from.
    func keep(_ copy: Node, insteadOf node: Node) -> Node {
        if copy.hasSameFields(as: node) { return node }
        setOriginal(copy, node)
        return copy
    }

    /// Copies a whole tree, without its positions.
    func deepClone(_ node: Node) -> Node {
        if node.isNone { return .none }
        let copy = factory.clone(node)
        setOriginal(copy, node)
        copy.range = TextRange(-1, -1)
        copy.mapChildren(node: deepClone, list: { list in
            let copies = factory.makeList(list.map(deepClone), flags: list.flags)
            if list.hasTrailingComma { copies[copies.count - 1].range = TextRange(-2, -2) }
            return copies
        })
        return copy
    }
}

extension NodeFactory {
    /// Copies one node, except for what the binder found out about it.
    mutating func clone(_ node: Node) -> Node {
        let shape = node.kind.shape
        let copy = Node(raw: Heap.handle(arena.allocate(shape.slotCount * 4)))
        nodeCount += 1
        let binderStart = shape.slotCount - shape.binderSlotCount
        for index in 0..<binderStart { copy.setSlot(index, node.slot(index)) }
        for index in binderStart..<shape.slotCount { copy.setSlot(index, 0) }
        copy.parent = .none
        copy.flags |= .synthesized
        return copy
    }

    mutating func makeNodeList(_ nodes: Slice<Node>) -> NodeList { makeList(Array(nodes)) }
    mutating func makeModifierList(_ nodes: Slice<Node>) -> NodeList { makeModifierList(Array(nodes)) }
    mutating func makeModifier(_ kind: Kind) -> Node { makeToken(kind) }
}

extension Node {
    /// Replaces the children of a new node.
    func mapChildren(node mapNode: (Node) -> Node, list mapList: (NodeList) -> NodeList) {
        let shape = kind.shape
        for index in 0..<shape.childCount {
            let place = NodeShape.headerSlots + index
            let value = slot(place)
            if value == 0 { continue }
            setSlot(place, shape.isList(index) ? mapList(NodeList(raw: value)).raw : mapNode(Node(raw: value)).raw)
        }
    }

    fileprivate func hasSameFields(as other: Node) -> Bool {
        let shape = kind.shape
        if packed != other.packed { return false }
        return (NodeShape.headerSlots..<shape.slotCount - shape.binderSlotCount).allSatisfy { slot($0) == other.slot($0) }
    }
}
