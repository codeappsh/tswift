extension NodeFactory {
    /// Copies a tree, keeping positions and flags. Only for trees nothing has been bound to yet.
    mutating func deepClone(_ node: Node) -> Node {
        if node.isNone { return .none }
        let shape = node.kind.shape
        let copy = Node(raw: Heap.handle(arena.allocate(shape.slotCount * 4)))
        nodeCount += 1
        for index in 0..<shape.slotCount { copy.setSlot(index, node.slot(index)) }
        for index in NodeShape.headerSlots..<NodeShape.headerSlots + shape.childCount {
            let value = node.slot(index)
            if value == 0 { continue }
            if shape.isList(index - NodeShape.headerSlots) { copy.setChildren(index, deepClone(NodeList(raw: value))) }
            else { copy.setChild(index, deepClone(Node(raw: value))) }
        }
        return copy
    }

    mutating func deepClone(_ list: NodeList) -> NodeList {
        if list.isNone { return .none }
        let copies = list.map { deepClone($0) }
        return makeList(copies, pos: list.pos, end: list.end, flags: Heap.load(list.raw, 3))
    }
}

extension Node {
    /// Makes this node the parent of its children again, after they were moved around.
    func adoptChildren() {
        forEachChild { child in
            child.parent = self
            return false
        }
    }
}
