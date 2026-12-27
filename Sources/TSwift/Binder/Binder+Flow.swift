/// Building blocks of the control flow graph.
extension Binder {
    @inline(__always)
    mutating func makeLabel(_ flags: FlowFlags) -> FlowNode { .make(flags, in: &arena) }

    /// What a label amounts to once everything that leads to it is known.
    @inline(__always)
    func finish(_ label: FlowNode) -> FlowNode {
        let list = label.antecedents
        if list.isNone { return unreachable }
        return list.next.isNone ? list.flow : label
    }

    @inline(__always)
    mutating func add(_ flow: FlowNode, to label: FlowNode) { label.add(flow, in: &arena) }

    /// Leads from here to both labels, knowing what the condition was. No condition means true.
    mutating func branch(on condition: Node, _ whenTrue: FlowNode, _ whenFalse: FlowNode) {
        add(makeCondition(.trueCondition, condition), to: whenTrue)
        add(makeCondition(.falseCondition, condition), to: whenFalse)
    }

    private mutating func makeCondition(_ flags: FlowFlags, _ condition: Node) -> FlowNode {
        let current = flow.current
        if current.isUnreachable { return current }
        if condition.isNone { return flags == .trueCondition ? current : unreachable }
        let never: Kind = flags == .trueCondition ? .falseKeyword : .trueKeyword
        if condition.kind == never, !condition.isExpressionOfOptionalChainRoot, !condition.parent.isNullishCoalesce {
            return unreachable
        }
        if !condition.isNarrowing { return current }
        current.markReferenced()
        return .make(flags, condition, current, in: &arena)
    }

    /// Something changes here. If it may throw, a handler has to know about the change too.
    mutating func noteMutation(_ flags: FlowFlags, _ node: Node) {
        flow.current.markReferenced()
        hasFlowEffects = true
        flow.current = .make(flags, node, flow.current, in: &arena)
        if flow.exceptionTarget.exists { add(flow.current, to: flow.exceptionTarget) }
    }

    /// A call that may assert something or never return.
    mutating func noteCall(_ node: Node) {
        flow.current.markReferenced()
        hasFlowEffects = true
        flow.current = .make(.call, node, flow.current, in: &arena)
    }

    /// A call with a plain name, standing alone: `assert(a)` or `fail()`.
    mutating func noteCallStatement(_ node: Node) {
        guard node.kind == .callExpression else { return }
        let callee = node.asCallExpression.expression
        if callee.kind != .superKeyword, callee.isDottedName { noteCall(node) }
    }

    mutating func makeSwitchClause(_ statement: Node, _ clauses: Range<Int>) -> FlowNode {
        preSwitchFlow.markReferenced()
        let node = FlowNode.make(.switchClause, statement, preSwitchFlow, extraSlots: 2, in: &arena)
        node.setClauses(clauses)
        return node
    }

    /// While looking back past this point, `label` can only be reached from `antecedents`.
    mutating func makeReducedLabel(_ label: FlowNode, _ antecedents: FlowList) -> FlowNode {
        let node = FlowNode.make(.reduceLabel, .none, flow.current, extraSlots: 1, in: &arena)
        node.target = label
        node.reducedAntecedents = antecedents
        return node
    }

    /// Nothing after this runs.
    mutating func endFlow() {
        flow.current = unreachable
        hasFlowEffects = true
    }

    // MARK: Going into children

    mutating func bindChildren(_ node: Node) {
        let savedPattern = isInAssignmentPattern
        isInAssignmentPattern = false
        defer { isInAssignmentPattern = savedPattern }
        let kind = node.kind

        if flow.current == unreachable {
            let slot = Node.flowNodeSlot(kind)
            if slot != 0 { node.setSlot(slot, 0) }
            if node.isPotentiallyExecutable { node.flags |= .unreachable }
            bindEachChild(node)
            return
        }
        if kind.isBetween(.firstStatement, .lastStatement) {
            node.flowNode = flow.current
            if bindStatement(node) { return }
        }
        switch kind {
        case .sourceFile:
            bindFunctionsFirst(node.asSourceFile.statements)
            bind(node.asSourceFile.endOfFileToken)
        case .block: bindFunctionsFirst(node.asBlock.statements)
        case .moduleBlock: bindFunctionsFirst(node.asModuleBlock.statements)
        case .caseBlock: bindCaseBlock(node)
        case .caseClause, .defaultClause: bindCaseClause(node)
        case .prefixUnaryExpression: bindPrefixUnary(node)
        case .postfixUnaryExpression: bindPostfixUnary(node)
        case .binaryExpression:
            if node.isDestructuringAssignment {
                bindDestructuringAssignment(node, isNested: savedPattern)
            } else {
                bindBinary(node)
            }
        case .deleteExpression: bindDelete(node)
        case .conditionalExpression: bindConditional(node)
        case .variableDeclaration: bindVariableFlow(node)
        case .propertyAccessExpression, .elementAccessExpression, .nonNullExpression:
            if node.isOptionalChain { bindOptionalChainFlow(node) } else { bindEachChild(node) }
        case .callExpression: bindCall(node)
        case .bindingElement: bindBindingElementFlow(node)
        case .parameter: bindParameterFlow(node)
        case .objectLiteralExpression, .arrayLiteralExpression, .propertyAssignment, .spreadElement:
            isInAssignmentPattern = savedPattern
            bindEachChild(node)
        default: bindEachChild(node)
        }
    }

    /// Functions can be called before the line they are declared on.
    private mutating func bindFunctionsFirst(_ statements: NodeList) {
        for node in statements where node.kind == .functionDeclaration { bind(node) }
        for node in statements where node.kind != .functionDeclaration { bind(node) }
    }
}
