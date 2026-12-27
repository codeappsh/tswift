/// Control flow of statements.
extension Binder {
    /// Returns false for statements without a flow of their own.
    mutating func bindStatement(_ node: Node) -> Bool {
        switch node.kind {
        case .whileStatement: bindWhile(node)
        case .doStatement: bindDo(node)
        case .forStatement: bindFor(node)
        case .forInStatement, .forOfStatement: bindForInOrOf(node)
        case .ifStatement: bindIf(node)
        case .returnStatement: bindReturn(node)
        case .throwStatement:
            bind(node.asThrowStatement.expression)
            endFlow()
        case .breakStatement: bindJump(node.asBreakStatement.label, flow.breakTarget, \.breakTarget)
        case .continueStatement: bindJump(node.asContinueStatement.label, flow.continueTarget, \.continueTarget)
        case .tryStatement: bindTry(node)
        case .switchStatement: bindSwitch(node)
        case .expressionStatement:
            bind(node.asExpressionStatement.expression)
            noteCallStatement(node.asExpressionStatement.expression)
        case .labeledStatement: bindLabeled(node)
        default: return false
        }
        return true
    }

    private mutating func bindIf(_ node: Node) {
        let statement = node.asIfStatement
        let (then, otherwise, end) = (makeLabel(.branchLabel), makeLabel(.branchLabel), makeLabel(.branchLabel))
        bindCondition(statement.expression, then, otherwise)
        flow.current = finish(then)
        bind(statement.thenStatement)
        add(flow.current, to: end)
        flow.current = finish(otherwise)
        bind(statement.elseStatement)
        add(flow.current, to: end)
        flow.current = finish(end)
    }

    private mutating func bindReturn(_ node: Node) {
        bind(node.asReturnStatement.expression)
        if flow.returnTarget.exists { add(flow.current, to: flow.returnTarget) }
        flow.hasExplicitReturn = true
        endFlow()
    }

    // MARK: Loops

    private mutating func bindBody(_ node: Node, breakTo: FlowNode, continueTo: FlowNode) {
        let saved = (flow.breakTarget, flow.continueTarget)
        flow.breakTarget = breakTo
        flow.continueTarget = continueTo
        bind(node)
        (flow.breakTarget, flow.continueTarget) = saved
    }

    /// Labels right before a loop continue at the same place as the loop itself.
    private mutating func setContinueTarget(_ loop: Node, _ target: FlowNode) {
        var node = loop
        var index = flow.labels.count - 1
        while index >= 0, node.parent.kind == .labeledStatement {
            flow.labels[index].continueTarget = target
            index -= 1
            node = node.parent
        }
    }

    private mutating func bindWhile(_ node: Node) {
        let statement = node.asWhileStatement
        let (start, body, end) = (makeLabel(.loopLabel), makeLabel(.branchLabel), makeLabel(.branchLabel))
        setContinueTarget(node, start)
        add(flow.current, to: start)
        flow.current = start
        bindCondition(statement.expression, body, end)
        flow.current = finish(body)
        bindBody(statement.statement, breakTo: end, continueTo: start)
        add(flow.current, to: start)
        flow.current = finish(end)
    }

    private mutating func bindDo(_ node: Node) {
        let statement = node.asDoStatement
        let (start, condition, end) = (makeLabel(.loopLabel), makeLabel(.branchLabel), makeLabel(.branchLabel))
        setContinueTarget(node, condition)
        add(flow.current, to: start)
        flow.current = start
        bindBody(statement.statement, breakTo: end, continueTo: condition)
        add(flow.current, to: condition)
        flow.current = finish(condition)
        bindCondition(statement.expression, start, end)
        flow.current = finish(end)
    }

    private mutating func bindFor(_ node: Node) {
        let statement = node.asForStatement
        bind(statement.initializer)
        // A loop that is never reached would be a cycle without a way out.
        if flow.current == unreachable {
            for child in [statement.condition, statement.statement, statement.incrementor] { bind(child) }
            return
        }
        let (start, body) = (makeLabel(.loopLabel), makeLabel(.branchLabel))
        let (increment, end) = (makeLabel(.branchLabel), makeLabel(.branchLabel))
        setContinueTarget(node, start)
        add(flow.current, to: start)
        flow.current = start
        bindCondition(statement.condition, body, end)
        flow.current = finish(body)
        bindBody(statement.statement, breakTo: end, continueTo: increment)
        add(flow.current, to: increment)
        flow.current = finish(increment)
        bind(statement.incrementor)
        add(flow.current, to: start)
        flow.current = finish(end)
    }

    private mutating func bindForInOrOf(_ node: Node) {
        let statement = node.asForInOrOfStatement
        bind(statement.expression)
        if flow.current == unreachable {
            bind(statement.initializer)
            bind(statement.statement)
            return
        }
        let (start, end) = (makeLabel(.loopLabel), makeLabel(.branchLabel))
        setContinueTarget(node, start)
        add(flow.current, to: start)
        flow.current = start
        if node.kind == .forOfStatement { bind(statement.awaitModifier) }
        add(flow.current, to: end)
        bind(statement.initializer)
        if statement.initializer.kind != .variableDeclarationList { bindAssignmentTarget(statement.initializer) }
        bindBody(statement.statement, breakTo: end, continueTo: start)
        add(flow.current, to: start)
        flow.current = finish(end)
    }

    // MARK: Labels, break and continue

    private mutating func bindLabeled(_ node: Node) {
        let statement = node.asLabeledStatement
        let end = makeLabel(.branchLabel)
        flow.labels.append(ActiveLabel(name: statement.label.text, breakTarget: end))
        bind(statement.label)
        bind(statement.statement)
        // The checker decides whether to report a label nobody uses.
        if !flow.labels.removeLast().isUsed { statement.label.flags |= .unreachable }
        add(flow.current, to: end)
        flow.current = finish(end)
    }

    private mutating func bindJump(_ label: Node, _ plainTarget: FlowNode, _ target: KeyPath<ActiveLabel, FlowNode>) {
        bind(label)
        if label.isNone { return jump(to: plainTarget) }
        guard let index = flow.labels.lastIndex(where: { $0.name == label.text }) else { return }
        flow.labels[index].isUsed = true
        jump(to: flow.labels[index][keyPath: target])
    }

    private mutating func jump(to target: FlowNode) {
        if target.isNone { return }
        add(flow.current, to: target)
        endFlow()
    }

    // MARK: try

    /// Any code in a `try` may throw, but only changes matter for what is known afterwards. So the
    /// way to the handler starts before the `try`, and after every change inside it.
    private mutating func bindTry(_ node: Node) {
        let statement = node.asTryStatement
        let saved = (flow.returnTarget, flow.exceptionTarget)
        let (normalExit, returns) = (makeLabel(.branchLabel), makeLabel(.branchLabel))
        if statement.finallyBlock.exists { flow.returnTarget = returns }

        var exceptions = beginThrowing()
        bind(statement.tryBlock)
        add(flow.current, to: normalExit)
        if statement.catchClause.exists {
            flow.current = finish(exceptions)
            // With a `finally`, the catch clause is like a second `try`.
            exceptions = beginThrowing()
            bind(statement.catchClause)
            add(flow.current, to: normalExit)
        }
        (flow.returnTarget, flow.exceptionTarget) = saved

        if statement.finallyBlock.exists {
            bindFinally(statement.finallyBlock, normalExit.antecedents, exceptions.antecedents, returns.antecedents)
        } else {
            flow.current = finish(normalExit)
        }
    }

    private mutating func beginThrowing() -> FlowNode {
        let label = makeLabel(.branchLabel)
        add(flow.current, to: label)
        flow.exceptionTarget = label
        return label
    }

    /// The block itself can be reached in every way. What comes after it can only be reached the way
    /// it left: normally, by a return, or by an exception. Reduced labels keep those apart.
    private mutating func bindFinally(_ block: Node, _ normal: FlowList, _ exceptions: FlowList, _ returns: FlowList) {
        let label = makeLabel(.branchLabel)
        let abrupt = exceptions.followed(by: returns, in: &arena)
        label.antecedents = normal.followed(by: abrupt, in: &arena)
        flow.current = label
        bind(block)
        if flow.current.isUnreachable {
            flow.current = unreachable
            return
        }
        if flow.returnTarget.exists, returns.exists { add(makeReducedLabel(label, returns), to: flow.returnTarget) }
        if flow.exceptionTarget.exists, exceptions.exists { add(makeReducedLabel(label, exceptions), to: flow.exceptionTarget) }
        flow.current = normal.exists ? makeReducedLabel(label, normal) : unreachable
    }

    // MARK: switch

    private mutating func bindSwitch(_ node: Node) {
        let statement = node.asSwitchStatement
        let end = makeLabel(.branchLabel)
        bind(statement.expression)
        let saved = (flow.breakTarget, preSwitchFlow)
        flow.breakTarget = end
        preSwitchFlow = flow.current
        bind(statement.caseBlock)
        add(flow.current, to: end)
        if !statement.caseBlock.asCaseBlock.clauses.contains(where: { $0.kind == .defaultClause }) {
            add(makeSwitchClause(node, 0..<0), to: end)
        }
        (flow.breakTarget, preSwitchFlow) = saved
        flow.current = finish(end)
    }

    mutating func bindCaseBlock(_ node: Node) {
        let clauses = node.asCaseBlock.clauses
        let subject = node.parent.expression
        let narrows = subject.kind == .trueKeyword || subject.isNarrowing
        var fallthroughFlow = unreachable
        var index = 0
        while index < clauses.count {
            let first = index
            // Clauses without statements share what the next one with statements knows.
            while clauses[index].statements.isEmpty, index + 1 < clauses.count {
                if fallthroughFlow == unreachable { flow.current = preSwitchFlow }
                bind(clauses[index])
                index += 1
            }
            let label = makeLabel(.branchLabel)
            add(narrows ? makeSwitchClause(node.parent, first..<index + 1) : preSwitchFlow, to: label)
            add(fallthroughFlow, to: label)
            flow.current = finish(label)
            bind(clauses[index])
            fallthroughFlow = flow.current
            if !flow.current.isUnreachable, index != clauses.count - 1 { clauses[index].fallthroughFlowNode = flow.current }
            index += 1
        }
    }

    mutating func bindCaseClause(_ node: Node) {
        if node.kind == .caseClause {
            let saved = flow.current
            flow.current = preSwitchFlow
            bind(node.asCaseClause.expression)
            flow.current = saved
        }
        bind(node.statements)
    }
}
