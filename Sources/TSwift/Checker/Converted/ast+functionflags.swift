func getFunctionFlags(_ node: Node) -> FunctionFlags {
    if node.isNone {
        return .invalid
    }
    let data = node.bodyData
    if data.isNone {
        return .invalid
    }
    var flags = FunctionFlags.normal
    switch node.kind {
    case .functionDeclaration, .functionExpression, .methodDeclaration:
        if data.asteriskToken.exists {
            flags |= .generator
        }
        fallthrough
    case .arrowFunction:
        if hasSyntacticModifier(node, .async) {
            flags |= .async
        }
    default:
        break
    }
    if data.body.isNone {
        flags |= .invalid
    }
    return flags
}
