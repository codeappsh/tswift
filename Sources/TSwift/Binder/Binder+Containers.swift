/// Nodes that hold declarations of their own, or a control flow of their own.
extension Node {
    var containerFlags: ContainerFlags {
        let function: ContainerFlags = .isContainer | .isControlFlowContainer | .hasLocals | .isFunctionLike
        switch kind {
        case .classExpression, .classDeclaration, .enumDeclaration, .objectLiteralExpression, .typeLiteral, .jsxAttributes:
            return .isContainer
        case .interfaceDeclaration: return .isContainer | .isInterface
        case .moduleDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .mappedType, .indexSignature:
            return .isContainer | .hasLocals
        case .sourceFile: return .isContainer | .isControlFlowContainer | .hasLocals
        case .getAccessor, .setAccessor, .methodDeclaration:
            return function | .isThisContainer
                | (isExpressionMember ? .isObjectLiteralOrClassExpressionMethodOrAccessor : .none)
        case .constructor, .functionDeclaration, .classStaticBlockDeclaration: return function | .isThisContainer
        case .methodSignature, .callSignature, .functionType, .constructSignature, .constructorType:
            return function | .propagatesThisKeyword
        case .functionExpression: return function | .isFunctionExpression | .isThisContainer
        case .arrowFunction: return function | .isFunctionExpression | .propagatesThisKeyword
        case .moduleBlock: return .isControlFlowContainer
        case .propertyDeclaration:
            return asPropertyDeclaration.initializer.exists ? .isControlFlowContainer | .isThisContainer : .none
        case .catchClause, .forStatement, .forInStatement, .forOfStatement, .caseBlock:
            return .isBlockScopedContainer | .hasLocals
        // The body of a function shares the scope of its parameters.
        case .block:
            return parent.isFunctionLike || parent.kind == .classStaticBlockDeclaration ? .none : .isBlockScopedContainer | .hasLocals
        default: return .none
        }
    }
}

extension Binder {
    mutating func bindContainer(_ node: Node, _ flags: ContainerFlags) {
        let saved = (container, thisContainer, blockContainer)
        if flags.has(.isContainer) {
            container = node
            blockContainer = node
            if flags.has(.hasLocals) { chain(node) }
        } else if flags.has(.isBlockScopedContainer) {
            blockContainer = node
            chain(node)
        }
        if flags.has(.isThisContainer) { thisContainer = node }

        if flags.has(.isControlFlowContainer) {
            bindFlowContainer(node, flags)
        } else if flags.has(.isInterface) {
            bindInterfaceMembers(node)
        } else {
            bindChildren(node)
        }

        if node.kind == .sourceFile, isJavaScript { finishJavaScriptFile() }
        if node.kind == .sourceFile ? isModule : node.isAmbientModule { promoteTypeExports(of: node.symbol) }
        (container, thisContainer, blockContainer) = saved
    }

    private mutating func bindInterfaceMembers(_ node: Node) {
        let savedThis = seenThis
        seenThis = false
        bindChildren(node)
        node.setFlag(.containsThis, seenThis)
        seenThis = savedThis
    }

    private mutating func bindFlowContainer(_ node: Node, _ flags: ContainerFlags) {
        let saved = flow
        let savedThis = seenThis
        // A function called where it stands is part of the flow around it. Its returns lead to a
        // label right behind the body, like a break out of a loop.
        let isInline = node.kind == .classStaticBlockDeclaration || flags.has(.isFunctionExpression) && runsInline(node)
        flow = FlowState(current: isInline ? saved.current : startOfFlow(node, flags))
        // Constructors have one too, to check that properties are set.
        if isInline || node.kind == .constructor { flow.returnTarget = makeLabel(.branchLabel) }
        seenThis = false

        bindChildren(node)

        node.flags &= ~(NodeFlags.reachabilityAndEmitFlags | .containsThis)
        if flags.has(.isFunctionLike) { finishBody(node) }
        if seenThis { node.flags |= .containsThis }
        if node.kind == .sourceFile { node.flags |= emitFlags }
        if flow.returnTarget.exists { finishReturns(node) }

        let end = flow.current
        flow = saved
        if isInline { flow.current = end }
        seenThis = savedThis || seenThis && flags.has(.propagatesThisKeyword)
    }

    private func runsInline(_ node: Node) -> Bool {
        node.isImmediatelyInvoked && !node.hasModifier(.async)
            && (node.kind == .arrowFunction || node.asFunctionExpression.asteriskToken.isNone)
    }

    /// Function expressions remember where they were written: narrowing of constants carries in.
    private mutating func startOfFlow(_ node: Node, _ flags: ContainerFlags) -> FlowNode {
        flags.has(.isFunctionExpression | .isObjectLiteralOrClassExpressionMethodOrAccessor)
            ? .make(.start, node, in: &arena) : plainStart
    }

    private mutating func finishBody(_ node: Node) {
        guard !flow.current.isUnreachable, Node.endFlowNodeSlot(node.kind) != 0, node.body.isPresent else { return }
        node.flags |= flow.hasExplicitReturn ? .hasImplicitReturn | .hasExplicitReturn : .hasImplicitReturn
        node.endFlowNode = flow.current
    }

    private mutating func finishReturns(_ node: Node) {
        flow.returnTarget.add(flow.current, in: &arena)
        flow.current = finish(flow.returnTarget)
        if node.kind == .constructor || node.kind == .classStaticBlockDeclaration { node.returnFlowNode = flow.current }
    }
}

extension Node {
    @inline(__always) func setFlag(_ flag: NodeFlags, _ value: Bool) {
        flags = value ? flags | flag : flags & ~flag
    }
}
