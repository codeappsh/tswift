/// Control flow of expressions: conditions, assignments, calls and optional chains.
extension Binder {
    // MARK: Conditions

    private mutating func bind(_ node: Node, _ whenTrue: FlowNode, _ whenFalse: FlowNode) {
        let saved = (trueTarget, falseTarget)
        (trueTarget, falseTarget) = (whenTrue, whenFalse)
        bind(node)
        (trueTarget, falseTarget) = saved
    }

    /// Binds an expression that decides between two ways to go on.
    mutating func bindCondition(_ node: Node, _ whenTrue: FlowNode, _ whenFalse: FlowNode) {
        bind(node, whenTrue, whenFalse)
        // These have led to the targets themselves already.
        let isDone = node.exists && (node.isLogicalAssignment || node.isLogicalExpression
            || node.isOptionalChain && node.isOutermostOptionalChain)
        if !isDone { branch(on: node, whenTrue, whenFalse) }
    }

    mutating func bindPrefixUnary(_ node: Node) {
        let expression = node.asPrefixUnaryExpression
        if expression.operatorKind == .exclamationToken {
            swap(&trueTarget, &falseTarget)
            bindEachChild(node)
            swap(&trueTarget, &falseTarget)
        } else {
            bindEachChild(node)
            if expression.operatorKind.isIncrementOrDecrement { bindAssignmentTarget(expression.operand) }
        }
    }

    mutating func bindPostfixUnary(_ node: Node) {
        bindEachChild(node)
        if node.asPostfixUnaryExpression.operatorKind.isIncrementOrDecrement {
            bindAssignmentTarget(node.asPostfixUnaryExpression.operand)
        }
    }

    /// Runs `body` with a label for where the expression ends. If nothing in it changed anything,
    /// what was known before still holds and the branches are forgotten.
    private mutating func joinBranches(keepingEffects: Bool = false, _ body: (inout Self, FlowNode) -> Void) {
        let end = makeLabel(.branchLabel)
        let (savedFlow, savedEffects) = (flow.current, hasFlowEffects)
        if !keepingEffects { hasFlowEffects = false }
        body(&self, end)
        flow.current = hasFlowEffects ? finish(end) : savedFlow
        hasFlowEffects = hasFlowEffects || savedEffects
    }

    mutating func bindConditional(_ node: Node) {
        let expression = node.asConditionalExpression
        let (whenTrue, whenFalse) = (makeLabel(.branchLabel), makeLabel(.branchLabel))
        joinBranches { binder, end in
            binder.bindCondition(expression.condition, whenTrue, whenFalse)
            binder.flow.current = binder.finish(whenTrue)
            binder.bind(expression.questionToken)
            binder.bind(expression.whenTrue)
            binder.add(binder.flow.current, to: end)
            binder.flow.current = binder.finish(whenFalse)
            binder.bind(expression.colonToken)
            binder.bind(expression.whenFalse)
            binder.add(binder.flow.current, to: end)
        }
    }

    // MARK: Binary expressions

    mutating func bindBinary(_ node: Node) {
        let expression = node.asBinaryExpression
        let operation = expression.operatorToken.kind
        if operation.isLogicalOperator || operation.isLogicalAssignment {
            if node.isTopLevelLogicalExpression {
                joinBranches { $0.bindLogical(node, $1, $1) }
            } else {
                bindLogical(node, trueTarget, falseTarget)
            }
            return
        }
        bind(expression.left)
        bind(expression.type)
        if operation == .commaToken { noteCallStatement(expression.left) }
        bind(expression.operatorToken)
        bind(expression.right)
        if operation == .commaToken { noteCallStatement(expression.right) }
        if operation.isAssignmentOperator, !node.isAssignmentTarget {
            bindAssignmentTarget(expression.left)
            if operation == .equalsToken, expression.left.kind == .elementAccessExpression,
               expression.left.asElementAccessExpression.expression.isNarrowableOperand {
                noteMutation(.arrayMutation, node)
            }
        }
    }

    private mutating func bindLogical(_ node: Node, _ whenTrue: FlowNode, _ whenFalse: FlowNode) {
        let expression = node.asBinaryExpression
        let operation = expression.operatorToken.kind
        let beforeRight = makeLabel(.branchLabel)
        if operation == .ampersandAmpersandToken || operation == .ampersandAmpersandEqualsToken {
            bindCondition(expression.left, beforeRight, whenFalse)
        } else {
            bindCondition(expression.left, whenTrue, beforeRight)
        }
        flow.current = finish(beforeRight)
        bind(expression.operatorToken)
        if operation.isLogicalAssignment {
            bind(expression.right, whenTrue, whenFalse)
            bindAssignmentTarget(expression.left)
            branch(on: node, whenTrue, whenFalse)
        } else {
            bindCondition(expression.right, whenTrue, whenFalse)
        }
    }

    // MARK: Assignment

    mutating func bindAssignmentTarget(_ node: Node) {
        switch node.kind {
        case .arrayLiteralExpression:
            for element in node.asArrayLiteralExpression.elements {
                if element.kind == .spreadElement { bindAssignmentTarget(element.expression) }
                else { bindPatternTarget(element) }
            }
        case .objectLiteralExpression:
            for property in node.asObjectLiteralExpression.properties {
                switch property.kind {
                case .propertyAssignment: bindPatternTarget(property.initializer)
                case .shorthandPropertyAssignment: bindAssignmentTarget(property.name)
                case .spreadAssignment: bindAssignmentTarget(property.expression)
                default: break
                }
            }
        default: if node.isNarrowableReference { noteMutation(.assignment, node) }
        }
    }

    /// `a = 1` in a pattern gives `a` a default.
    private mutating func bindPatternTarget(_ node: Node) {
        let hasDefault = node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind == .equalsToken
        bindAssignmentTarget(hasDefault ? node.asBinaryExpression.left : node)
    }

    /// In a nested pattern the default on the right is evaluated before the target on the left.
    mutating func bindDestructuringAssignment(_ node: Node, isNested: Bool) {
        let expression = node.asBinaryExpression
        if isNested {
            bind(expression.operatorToken)
            bind(expression.right)
        }
        isInAssignmentPattern = true
        bind(expression.left)
        bind(expression.type)
        isInAssignmentPattern = false
        if !isNested {
            bind(expression.operatorToken)
            bind(expression.right)
        }
        bindAssignmentTarget(expression.left)
    }

    mutating func bindDelete(_ node: Node) {
        bindEachChild(node)
        let target = node.asDeleteExpression.expression
        if target.kind == .propertyAccessExpression { bindAssignmentTarget(target) }
    }

    // MARK: Variables and parameters

    mutating func bindVariableFlow(_ node: Node) {
        bindEachChild(node)
        let statement = node.parent.parent.kind
        if node.asVariableDeclaration.initializer.exists || statement == .forInStatement || statement == .forOfStatement {
            noteInitialized(node)
        }
    }

    private mutating func noteInitialized(_ node: Node) {
        let name = node.name
        guard name.isBindingPattern else { return noteMutation(.assignment, node) }
        for element in name.elements { noteInitialized(element) }
    }

    /// The default is evaluated before the names on the left get their values.
    mutating func bindBindingElementFlow(_ node: Node) {
        let element = node.asBindingElement
        bind(element.dotDotDotToken)
        bind(element.propertyName)
        bindDefault(element.initializer)
        bind(element.name)
    }

    mutating func bindParameterFlow(_ node: Node) {
        let parameter = node.asParameterDeclaration
        bind(parameter.modifiers)
        bind(parameter.dotDotDotToken)
        bind(parameter.questionToken)
        bind(parameter.type)
        bindDefault(parameter.initializer)
        bind(parameter.name)
    }

    /// A default may or may not be evaluated.
    private mutating func bindDefault(_ node: Node) {
        if node.isNone { return }
        let before = flow.current
        bind(node)
        if before == unreachable || before == flow.current { return }
        let end = makeLabel(.branchLabel)
        add(before, to: end)
        add(flow.current, to: end)
        flow.current = finish(end)
    }

    // MARK: Calls

    mutating func bindCall(_ node: Node) {
        let call = node.asCallExpression
        let callee = call.expression
        if node.isOptionalChain {
            bindOptionalChainFlow(node)
        } else if callee.skippingParentheses.isFunctionExpressionOrArrow {
            // The arguments are evaluated before the body of a function called where it stands.
            bind(call.typeArguments)
            bind(call.arguments)
            bind(callee)
        } else {
            bindEachChild(node)
            if callee.kind == .superKeyword { noteCall(node) }
        }
        if callee.kind == .propertyAccessExpression, callee.asPropertyAccessExpression.name.kind == .identifier {
            let name = callee.asPropertyAccessExpression.name.asIdentifier.text
            if name == SymbolName.push || name == SymbolName.unshift, callee.asPropertyAccessExpression.expression.isNarrowableOperand {
                noteMutation(.arrayMutation, node)
            }
        }
    }

    // MARK: Optional chains, which flow like `a && a.b`

    mutating func bindOptionalChainFlow(_ node: Node) {
        if node.isTopLevelLogicalExpression {
            joinBranches(keepingEffects: true) { $0.bindOptionalChain(node, $1, $1) }
        } else {
            bindOptionalChain(node, trueTarget, falseTarget)
        }
    }

    /// Goes down to the `?.`, treats what is before it as a condition, and the rest as what
    /// happens when that is true.
    private mutating func bindOptionalChain(_ node: Node, _ whenTrue: FlowNode, _ whenFalse: FlowNode) {
        let isRoot = node.isOptionalChainRoot
        let beforeRest = isRoot ? makeLabel(.branchLabel) : whenTrue
        let start = node.expression
        bind(start, beforeRest, whenFalse)
        if !start.isOptionalChain || start.isOutermostOptionalChain { branch(on: start, beforeRest, whenFalse) }
        if isRoot { flow.current = finish(beforeRest) }

        let saved = (trueTarget, falseTarget)
        (trueTarget, falseTarget) = (whenTrue, whenFalse)
        bindRestOfChain(node)
        (trueTarget, falseTarget) = saved
        if node.isOutermostOptionalChain { branch(on: node, whenTrue, whenFalse) }
    }

    private mutating func bindRestOfChain(_ node: Node) {
        switch node.kind {
        case .propertyAccessExpression:
            bind(node.asPropertyAccessExpression.questionDotToken)
            bind(node.asPropertyAccessExpression.name)
        case .elementAccessExpression:
            bind(node.asElementAccessExpression.questionDotToken)
            bind(node.asElementAccessExpression.argumentExpression)
        case .callExpression:
            bind(node.asCallExpression.questionDotToken)
            bind(node.asCallExpression.typeArguments)
            bind(node.asCallExpression.arguments)
        default: break
        }
    }
}
