/// Groups of fields that only some kinds of nodes have. Other nodes answer with nothing.
extension Node {
    @inline(__always) var flowNodeData: Node { Self.flowNodeSlot(kind) != 0 ? self : .none }
    @inline(__always) var functionLikeData: Node { Self.fullSignatureSlot(kind) != 0 ? self : .none }
    @inline(__always) var declarationData: Node { Self.symbolSlot(kind) != 0 ? self : .none }
    @inline(__always) var bodyData: Node { Self.endFlowNodeSlot(kind) != 0 || kind == .moduleDeclaration ? self : .none }
    @inline(__always) var classLikeData: Node { isClassLike ? self : .none }
    @inline(__always) var asFlowSwitchClauseData: Node { self }
}
