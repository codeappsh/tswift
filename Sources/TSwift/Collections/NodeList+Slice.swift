extension NodeList {
    /// The nodes as a slice. It shares the memory of this list.
    @inline(__always) var nodes: Slice<Node> {
        isNone ? .none : Slice(sharing: raw &+ UInt32(Self.headerSlots), count: count)
    }
    @inline(__always) var loc: TextRange { TextRange(pos, end) }
}

extension Symbol {
    /// The declarations as a slice. A symbol holds its only declaration itself, so this never copies.
    @inline(__always) var declarationList: Slice<Node> {
        get {
            let list = declarations
            if list.isEmpty { return .none }
            return Slice(sharing: list.count == 1 ? raw &+ Self.declarationSlot : list.storage, count: list.count)
        }
        nonmutating set { declarations = Declarations(copying: newValue) }
    }
}
