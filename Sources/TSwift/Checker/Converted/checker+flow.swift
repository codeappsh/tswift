nonisolated(unsafe) let typeofNEFacts: Map<Text, TypeFacts> = Map<Text, TypeFacts>([(Text("string"), .typeofNEString), (Text("number"), .typeofNENumber), (Text("bigint"), .typeofNEBigInt), (Text("boolean"), .typeofNEBoolean), (Text("symbol"), .typeofNESymbol), (Text("undefined"), .neUndefined), (Text("object"), .typeofNEObject), (Text("function"), .typeofNEFunction)])
nonisolated(unsafe) let nonDottedNameCacheKey: TypeKey = TypeKey(of: Text("?"))
func getFlowNodeOfNode(_ node: Node) -> FlowNode {
    let flowNodeData = node.flowNodeData
    if flowNodeData.exists {
        return flowNodeData.flowNode
    }
    return .none
}

func getBranchLabelAntecedents(_ flow: FlowNode, _ reduceLabels: Slice<FlowNode>) -> FlowList {
    var i = reduceLabels.count
    while i != 0 {
        i -= 1
        let data = reduceLabels[i]
        if data.target == flow {
            return data.reducedAntecedents
        }
    }
    return flow.antecedents
}

func getCandidateVariableDeclarationInitializer(_ node: Node) -> Node {
    if node.kind == .variableDeclaration && node.type.isNone {
        if case let initializer = node.initializer, initializer.exists {
            return initializer.skippingParentheses
        }
    }
    return .none
}

func isEvolvingArrayTypeList(_ types: Slice<Type>) -> Bool {
    var hasEvolvingArrayType = false
    for t in types {
        if !t.flags.has(.never) {
            if !t.objectFlags.has(.evolvingArray) {
                return false
            }
            hasEvolvingArrayType = true
        }
    }
    return hasEvolvingArrayType
}

func tryGetNameFromType(_ t: Type) -> (Text, Bool) {
    if t.flags.has(.uniqueESSymbol) {
        return (t.name, true)
    } else if t.flags.has(.stringOrNumberLiteral) {
        return (anyToString(t.value), true)
    }
    return (Text.none, false)
}

func isCoercibleUnderDoubleEquals(_ source: Type, _ target: Type) -> Bool {
    return source.flags.has(.number | .string | .booleanLiteral) && target.flags.has(.number | .string | .boolean)
}

extension FlowType {
    var isNil: Bool {
        return t.isNone
    }
}

extension Checker {
    func newFlowType(_ t: Type, _ incomplete: Bool) -> FlowType {
        var t = t
        if incomplete && t.flags.has(.never) {
            t = silentNeverType
        }
        return FlowType(t: t, incomplete: incomplete)
    }

    func getFlowState() -> FlowState! {
        var f: FlowState! = freeFlowState
        if f == nil {
            f = FlowState()
        }
        freeFlowState = f.next
        return f
    }

    func putFlowState(_ f: FlowState!) {
        f = FlowState(reduceLabels: f.reduceLabels.emptied, next: freeFlowState)
        freeFlowState = f
    }

    func getFlowTypeOfReference(_ reference: Node, _ declaredType: Type) -> Type {
        return getFlowTypeOfReferenceEx(reference, declaredType, declaredType, .none, .none)
    }

    func getFlowTypeOfReferenceEx(_ reference: Node, _ declaredType: Type, _ initialType: Type, _ flowContainer: Node, _ flowNode: FlowNode) -> Type {
        var flowNode = flowNode
        if flowAnalysisDisabled {
            return errorType
        }
        if flowNode.isNone {
            flowNode = getFlowNodeOfNode(reference)
            if flowNode.isNone {
                return declaredType
            }
        }
        let f: FlowState! = getFlowState()
        f.reference = reference
        f.declaredType = declaredType
        f.initialType = initialType.or(declaredType)
        f.flowContainer = flowContainer
        f.sharedFlowStart = sharedFlows.count
        flowInvocationCount += 1
        let evolvedType = getTypeAtFlowNode(f, flowNode).t
        sharedFlows = sharedFlows.prefix(f.sharedFlowStart)
        putFlowState(f)
        // When the reference is 'x' in an 'x.length', 'x.push(value)', 'x.unshift(value)' or x[n] = value' operation,
        // we give type 'any[]' to 'x' instead of using the type determined by control flow analysis such that operations
        // on empty arrays are possible without implicit any errors and new element types can be inferred without
        // type mismatch errors.
        var resultType: Type = .none
        if evolvedType.objectFlags.has(.evolvingArray) && isEvolvingArrayOperationTarget(reference) {
            resultType = autoArrayType
        } else {
            resultType = finalizeEvolvingArrayType(evolvedType)
        }
        if resultType == unreachableNeverType || reference.parent.exists && reference.parent.kind == .nonNullExpression && !resultType.flags.has(.never) && getTypeWithFacts(resultType, .neUndefinedOrNull).flags.has(.never) {
            return declaredType
        }
        return resultType
    }

    func getTypeAtFlowNode(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        var flow = flow
        if f.depth == 2000 {
            // We have made 2000 recursive invocations. To avoid overflowing the call stack we report an error
            // and disable further control flow analysis in the containing function or module body.
            flowAnalysisDisabled = true
            reportFlowControlError(f.reference)
            return FlowType(t: errorType)
        }
        f.depth += 1
        var sharedFlow: FlowNode = .none
        while true {
            let flags = flow.flags
            if flags.has(.shared) {
                // We cache results of flow type resolution for shared nodes that were previously visited in
                // the same getFlowTypeOfReference invocation. A node is considered shared when it is the
                // antecedent of more than one node.
                var i = f.sharedFlowStart
                while i < sharedFlows.count {
                    if sharedFlows[i].flow == flow {
                        f.depth -= 1
                        return sharedFlows[i].flowType
                    }
                    i += 1
                }
                sharedFlow = flow
            }
            var t: FlowType = FlowType()
            if flags.has(.assignment) {
                t = getTypeAtFlowAssignment(f, flow)
                if t.isNil {
                    flow = flow.antecedent
                    continue
                }
            } else if flags.has(.call) {
                t = getTypeAtFlowCall(f, flow)
                if t.isNil {
                    flow = flow.antecedent
                    continue
                }
            } else if flags.has(.condition) {
                t = getTypeAtFlowCondition(f, flow)
            } else if flags.has(.switchClause) {
                t = getTypeAtSwitchClause(f, flow)
            } else if flags.has(.branchLabel) {
                let antecedents = getBranchLabelAntecedents(flow, f.reduceLabels)
                if antecedents.next.isNone {
                    flow = antecedents.flow
                    continue
                }
                t = getTypeAtFlowBranchLabel(f, flow, antecedents)
            } else if flags.has(.loopLabel) {
                if flow.antecedents.next.isNone {
                    flow = flow.antecedents.flow
                    continue
                }
                t = getTypeAtFlowLoopLabel(f, flow)
            } else if flags.has(.arrayMutation) {
                t = getTypeAtFlowArrayMutation(f, flow)
                if t.isNil {
                    flow = flow.antecedent
                    continue
                }
            } else if flags.has(.reduceLabel) {
                f.reduceLabels.append(flow.node.asFlowReduceLabelData)
                t = getTypeAtFlowNode(f, flow.antecedent)
                f.reduceLabels = f.reduceLabels.prefix(f.reduceLabels.count - 1)
            } else if flags.has(.start) {
                // Check if we should continue with the control flow of the containing function.
                let container = flow.node
                if container.exists && container != f.flowContainer && !(f.reference.kind == .propertyAccessExpression) && !(f.reference.kind == .elementAccessExpression) && !(f.reference.kind == .thisKeyword && !(container.kind == .arrowFunction)) {
                    flow = container.flowNodeData.flowNode
                    continue
                }
                // At the top of the flow we have the initial type.
                t = FlowType(t: f.initialType)
            } else {
                // Unreachable code errors are reported in the binding phase. Here we
                // simply return the non-auto declared type to reduce follow-on errors.
                t = FlowType(t: convertAutoToAny(f.declaredType))
            }
            if sharedFlow.exists {
                // Record visited node and the associated type in the cache.
                sharedFlows.append(SharedFlow(flow: sharedFlow, flowType: t))
            }
            f.depth -= 1
            return t
        }
    }

    func getTypeAtFlowAssignment(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        let node = flow.node
        // Assignments only narrow the computed type if the declared type is a union type. Thus, we
        // only need to evaluate the assigned type if the declared type is a union type.
        if isMatchingReference(f.reference, node) {
            if !isReachableFlowNode(flow) {
                return FlowType(t: unreachableNeverType)
            }
            if getAssignmentTargetKind(node) == .compound {
                let flowType = getTypeAtFlowNode(f, flow.antecedent)
                return newFlowType(getBaseTypeOfLiteralType(flowType.t), flowType.incomplete)
            }
            if f.declaredType == autoType || f.declaredType == autoArrayType {
                if isEmptyArrayAssignment(node) {
                    return FlowType(t: getEvolvingArrayType(neverType))
                }
                let assignedType = getWidenedLiteralType(getInitialOrAssignedType(f, flow))
                if isTypeAssignableTo(assignedType, f.declaredType) {
                    return FlowType(t: assignedType)
                }
                return FlowType(t: anyArrayType)
            }
            var t = f.declaredType
            if isInCompoundLikeAssignment(node) {
                t = getBaseTypeOfLiteralType(t)
            }
            if t.flags.has(.union) {
                return FlowType(t: getAssignmentReducedType(t, getInitialOrAssignedType(f, flow)))
            }
            return FlowType(t: t)
        }
        // We didn't have a direct match. However, if the reference is a dotted name, this
        // may be an assignment to a left hand part of the reference. For example, for a
        // reference 'x.y.z', we may be at an assignment to 'x.y' or 'x'. In that case,
        // return the declared type.
        if containsMatchingReference(f.reference, node) {
            if !isReachableFlowNode(flow) {
                return FlowType(t: unreachableNeverType)
            }
            // A matching dotted name might also be an expando property on a function *expression*,
            // in which case we continue control flow analysis back to the function's declaration
            if node.kind == .variableDeclaration && (node.isInJavaScriptFile || TSwift.isVarConstLike(node)) {
                if case let initial = node.initializer, initial.exists, isFunctionExpressionOrArrowFunction(initial) {
                    return getTypeAtFlowNode(f, flow.antecedent)
                }
            }
            return FlowType(t: f.declaredType)
        }
        // for (const _ in ref) acts as a nonnull on ref
        if node.kind == .variableDeclaration && node.parent.parent.kind == .forInStatement && (isMatchingReference(f.reference, node.parent.parent.expression) || optionalChainContainsReference(node.parent.parent.expression, f.reference)) {
            return FlowType(t: getNonNullableTypeIfNeeded(finalizeEvolvingArrayType(getTypeAtFlowNode(f, flow.antecedent).t)))
        }
        // Assignment doesn't affect reference
        return FlowType()
    }

    func getInitialOrAssignedType(_ f: FlowState!, _ flow: FlowNode) -> Type {
        if flow.node.kind == .variableDeclaration || flow.node.kind == .bindingElement {
            return getNarrowableTypeForReference(getInitialType(flow.node), f.reference, .normal)
        }
        return getNarrowableTypeForReference(getAssignedType(flow.node), f.reference, .normal)
    }

    func isEmptyArrayAssignment(_ node: Node) -> Bool {
        return node.kind == .variableDeclaration && node.initializer.exists && isEmptyArrayLiteral(node.initializer) || !(node.kind == .bindingElement) && node.parent.kind == .binaryExpression && isEmptyArrayLiteral(node.parent.asBinaryExpression.right)
    }

    func getTypeAtFlowCall(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        let signature = getEffectsSignature(flow.node)
        if signature.exists {
            let predicate = getTypePredicateOfSignature(signature)
            if predicate.exists && (predicate.kind == .assertsThis || predicate.kind == .assertsIdentifier) {
                let flowType = getTypeAtFlowNode(f, flow.antecedent)
                let t = finalizeEvolvingArrayType(flowType.t)
                var narrowedType: Type = .none
                if predicate.type.exists {
                    narrowedType = narrowTypeByTypePredicate(f, t, predicate, flow.node, true)
                } else if predicate.kind == .assertsIdentifier && predicate.parameterIndex >= 0 && predicate.parameterIndex < flow.node.arguments.nodes.count {
                    narrowedType = narrowTypeByAssertion(f, t, flow.node.arguments.nodes[predicate.parameterIndex])
                } else {
                    narrowedType = t
                }
                if narrowedType == t {
                    return flowType
                }
                return newFlowType(narrowedType, flowType.incomplete)
            }
            if getReturnTypeOfSignature(signature).flags.has(.never) {
                return FlowType(t: unreachableNeverType)
            }
        }
        return FlowType()
    }

    func narrowTypeByTypePredicate(_ f: FlowState!, _ t: Type, _ predicate: TypePredicate, _ callExpression: Node, _ assumeTrue: Bool) -> Type {
        var t = t
        // Don't narrow from 'any' if the predicate type is exactly 'Object' or 'Function'
        if predicate.type.exists && !(isTypeAny(t) && (predicate.type == globalObjectType || predicate.type == globalFunctionType)) {
            let predicateArgument = getTypePredicateArgument(predicate, callExpression)
            if predicateArgument.exists {
                if isMatchingReference(f.reference, predicateArgument) {
                    return getNarrowedType(t, predicate.type, assumeTrue, false)
                }
                if strictNullChecks && optionalChainContainsReference(predicateArgument, f.reference) && (assumeTrue && !hasTypeFacts(predicate.type, .eqUndefined) || !assumeTrue && everyType(predicate.type, isNullableType)) {
                    t = getAdjustedTypeWithFacts(t, .neUndefinedOrNull)
                }
                let access = getDiscriminantPropertyAccess(f, predicateArgument, t)
                if access.exists {
                    return narrowTypeByDiscriminant(t, access, { t in getNarrowedType(t, predicate.type, assumeTrue, false) })
                }
            }
        }
        return t
    }

    func narrowTypeByAssertion(_ f: FlowState!, _ t: Type, _ expr: Node) -> Type {
        let node = expr.skippingParentheses
        if node.kind == .falseKeyword {
            return unreachableNeverType
        }
        if node.kind == .binaryExpression {
            if node.asBinaryExpression.operatorToken.kind == .ampersandAmpersandToken {
                return narrowTypeByAssertion(f, narrowTypeByAssertion(f, t, node.asBinaryExpression.left), node.asBinaryExpression.right)
            }
            if node.asBinaryExpression.operatorToken.kind == .barBarToken {
                return getUnionType(.of(narrowTypeByAssertion(f, t, node.asBinaryExpression.left), narrowTypeByAssertion(f, t, node.asBinaryExpression.right)))
            }
        }
        return narrowType(f, t, node, true)
    }

    func getTypeAtFlowCondition(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        let flowType = getTypeAtFlowNode(f, flow.antecedent)
        if flowType.t.flags.has(.never) {
            return flowType
        }
        // If we have an antecedent type (meaning we're reachable in some way), we first
        // attempt to narrow the antecedent type. If that produces the never type, and if
        // the antecedent type is incomplete (i.e. a transient type in a loop), then we
        // take the type guard as an indication that control *could* reach here once we
        // have the complete type. We proceed by switching to the silent never type which
        // doesn't report errors when operators are applied to it. Note that this is the
        // *only* place a silent never type is ever generated.
        let assumeTrue = flow.flags.has(.trueCondition)
        let nonEvolvingType = finalizeEvolvingArrayType(flowType.t)
        let narrowedType = narrowType(f, nonEvolvingType, flow.node, assumeTrue)
        if narrowedType == nonEvolvingType {
            return flowType
        }
        return newFlowType(narrowedType, flowType.incomplete)
    }

    // Narrow the given type based on the given expression having the assumed boolean value. The returned type
    // will be a subtype or the same type as the argument.
    func narrowType(_ f: FlowState!, _ t: Type, _ expr: Node, _ assumeTrue: Bool) -> Type {
        // for `a?.b`, we emulate a synthetic `a !== null && a !== undefined` condition for `a`
        if isExpressionOfOptionalChainRoot(expr) || expr.parent.kind == .binaryExpression && (expr.parent.asBinaryExpression.operatorToken.kind == .questionQuestionToken || expr.parent.asBinaryExpression.operatorToken.kind == .questionQuestionEqualsToken) && expr.parent.asBinaryExpression.left == expr {
            return narrowTypeByOptionality(f, t, expr, assumeTrue)
        }
        switch expr.kind {
        case .identifier:
            // When narrowing a reference to a const variable, non-assigned parameter, or readonly property, we inline
            // up to five levels of aliased conditional expressions that are themselves declared as const variables.
            if !isMatchingReference(f.reference, expr) && inlineLevel < 5 {
                let symbol = getResolvedSymbol(expr)
                if isConstantVariable(symbol) {
                    let declaration = symbol.valueDeclaration
                    if declaration.exists && declaration.kind == .variableDeclaration && declaration.type.isNone && declaration.initializer.exists && isConstantReference(f.reference) {
                        inlineLevel += 1
                        let result = narrowType(f, t, declaration.initializer, assumeTrue)
                        inlineLevel -= 1
                        return result
                    }
                }
            }
            fallthrough
        case .thisKeyword, .superKeyword, .propertyAccessExpression, .elementAccessExpression:
            return narrowTypeByTruthiness(f, t, expr, assumeTrue)
        case .callExpression:
            return narrowTypeByCallExpression(f, t, expr, assumeTrue)
        case .parenthesizedExpression, .nonNullExpression, .satisfiesExpression:
            return narrowType(f, t, expr.expression, assumeTrue)
        case .binaryExpression:
            return narrowTypeByBinaryExpression(f, t, expr.asBinaryExpression, assumeTrue)
        case .prefixUnaryExpression:
            if expr.asPrefixUnaryExpression.operatorKind == .exclamationToken {
                return narrowType(f, t, expr.asPrefixUnaryExpression.operand, !assumeTrue)
            }
        default:
            break
        }
        return t
    }

    func narrowTypeByOptionality(_ f: FlowState!, _ t: Type, _ expr: Node, _ assumePresent: Bool) -> Type {
        if isMatchingReference(f.reference, expr) {
            return getAdjustedTypeWithFacts(t, assumePresent ? .neUndefinedOrNull : .eqUndefinedOrNull)
        }
        let access = getDiscriminantPropertyAccess(f, expr, t)
        if access.exists {
            return narrowTypeByDiscriminant(t, access, { t in getTypeWithFacts(t, assumePresent ? .neUndefinedOrNull : .eqUndefinedOrNull) })
        }
        return t
    }

    func narrowTypeByTruthiness(_ f: FlowState!, _ t: Type, _ expr: Node, _ assumeTrue: Bool) -> Type {
        var t = t
        if isMatchingReference(f.reference, expr) {
            return getAdjustedTypeWithFacts(t, assumeTrue ? .truthy : .falsy)
        }
        if strictNullChecks && assumeTrue && optionalChainContainsReference(expr, f.reference) {
            t = getAdjustedTypeWithFacts(t, .neUndefinedOrNull)
        }
        let access = getDiscriminantPropertyAccess(f, expr, t)
        if access.exists {
            return narrowTypeByDiscriminant(t, access, { t in getTypeWithFacts(t, assumeTrue ? .truthy : .falsy) })
        }
        return t
    }

    func narrowTypeByCallExpression(_ f: FlowState!, _ t: Type, _ callExpression: Node, _ assumeTrue: Bool) -> Type {
        if hasMatchingArgument(callExpression, f.reference) {
            var predicate: TypePredicate = .none
            if assumeTrue || !isCallChain(callExpression) {
                let signature = getEffectsSignature(callExpression)
                if signature.exists {
                    predicate = getTypePredicateOfSignature(signature)
                }
            }
            if predicate.exists && (predicate.kind == .this || predicate.kind == .identifier) {
                return narrowTypeByTypePredicate(f, t, predicate, callExpression, assumeTrue)
            }
        }
        if containsMissingType(t) && isAccessExpression(f.reference) && callExpression.expression.kind == .propertyAccessExpression {
            let callAccess = callExpression.expression
            if isMatchingReference(f.reference.expression, getReferenceCandidate(callAccess.expression)) && callAccess.name.kind == .identifier && callAccess.name.text == "hasOwnProperty" && callExpression.arguments.nodes.count == 1 {
                let argument = callExpression.arguments.nodes[0]
                if case let (accessedName, ok) = getAccessedPropertyName(f.reference), ok, argument.isStringLiteralLike, accessedName == argument.text {
                    return getTypeWithFacts(t, assumeTrue ? .neUndefined : .eqUndefined)
                }
            }
        }
        return t
    }

    func narrowTypeByBinaryExpression(_ f: FlowState!, _ t: Type, _ expr: BinaryExpression, _ assumeTrue: Bool) -> Type {
        var t = t
        switch expr.operatorToken.kind {
        case .equalsToken, .barBarEqualsToken, .ampersandAmpersandEqualsToken, .questionQuestionEqualsToken:
            return narrowTypeByTruthiness(f, narrowType(f, t, expr.right, assumeTrue), expr.left, assumeTrue)
        case .equalsEqualsToken, .exclamationEqualsToken, .equalsEqualsEqualsToken, .exclamationEqualsEqualsToken:
            let `operator` = expr.operatorToken.kind
            let left = getReferenceCandidate(expr.left)
            let right = getReferenceCandidate(expr.right)
            if left.kind == .typeOfExpression && right.isStringLiteralLike {
                return narrowTypeByTypeof(f, t, left.asTypeOfExpression, `operator`, right, assumeTrue)
            }
            if right.kind == .typeOfExpression && left.isStringLiteralLike {
                return narrowTypeByTypeof(f, t, right.asTypeOfExpression, `operator`, left, assumeTrue)
            }
            if isMatchingReference(f.reference, left) {
                return narrowTypeByEquality(t, `operator`, right, assumeTrue)
            }
            if isMatchingReference(f.reference, right) {
                return narrowTypeByEquality(t, `operator`, left, assumeTrue)
            }
            if strictNullChecks {
                if optionalChainContainsReference(left, f.reference) {
                    t = narrowTypeByOptionalChainContainment(f, t, `operator`, right, assumeTrue)
                } else if optionalChainContainsReference(right, f.reference) {
                    t = narrowTypeByOptionalChainContainment(f, t, `operator`, left, assumeTrue)
                }
            }
            let leftAccess = getDiscriminantPropertyAccess(f, left, t)
            if leftAccess.exists {
                return narrowTypeByDiscriminantProperty(t, leftAccess, `operator`, right, assumeTrue)
            }
            let rightAccess = getDiscriminantPropertyAccess(f, right, t)
            if rightAccess.exists {
                return narrowTypeByDiscriminantProperty(t, rightAccess, `operator`, left, assumeTrue)
            }
            if isMatchingConstructorReference(f, left) {
                return narrowTypeByConstructor(t, `operator`, right, assumeTrue)
            }
            if isMatchingConstructorReference(f, right) {
                return narrowTypeByConstructor(t, `operator`, left, assumeTrue)
            }
            if isBooleanLiteral(right) && !isAccessExpression(left) {
                return narrowTypeByBooleanComparison(f, t, left, right, `operator`, assumeTrue)
            }
            if isBooleanLiteral(left) && !isAccessExpression(right) {
                return narrowTypeByBooleanComparison(f, t, right, left, `operator`, assumeTrue)
            }
        case .instanceOfKeyword:
            return narrowTypeByInstanceof(f, t, expr, assumeTrue)
        case .inKeyword:
            if expr.left.kind == .privateIdentifier {
                return narrowTypeByPrivateIdentifierInInExpression(f, t, expr, assumeTrue)
            }
            let target = getReferenceCandidate(expr.right)
            if containsMissingType(t) && isAccessExpression(f.reference) && isMatchingReference(f.reference.expression, target) {
                let leftType = getTypeOfExpression(expr.left)
                if isTypeUsableAsPropertyName(leftType) {
                    if case let (accessedName, ok) = getAccessedPropertyName(f.reference), ok, accessedName == getPropertyNameFromType(leftType) {
                        return getTypeWithFacts(t, assumeTrue ? .neUndefined : .eqUndefined)
                    }
                }
            }
            if isMatchingReference(f.reference, target) {
                let leftType = getTypeOfExpression(expr.left)
                if isTypeUsableAsPropertyName(leftType) {
                    return narrowTypeByInKeyword(f, t, leftType, assumeTrue)
                }
            }
        case .commaToken:
            return narrowType(f, t, expr.right, assumeTrue)
        case .ampersandAmpersandToken:
            // Ordinarily we won't see && and || expressions in control flow analysis because the Binder breaks those
            // expressions down to individual conditional control flows. However, we may encounter them when analyzing
            // aliased conditional expressions.
            if assumeTrue {
                return narrowType(f, narrowType(f, t, expr.left, true), expr.right, true)
            }
            return getUnionType(.of(narrowType(f, t, expr.left, false), narrowType(f, t, expr.right, false)))
        case .barBarToken:
            if assumeTrue {
                return getUnionType(.of(narrowType(f, t, expr.left, true), narrowType(f, t, expr.right, true)))
            }
            return narrowType(f, narrowType(f, t, expr.left, false), expr.right, false)
        default:
            break
        }
        return t
    }

    func narrowTypeByEquality(_ t: Type, _ `operator`: Kind, _ value: Node, _ assumeTrue: Bool) -> Type {
        var assumeTrue = assumeTrue
        if t.flags.has(.any) {
            return t
        }
        if `operator` == .exclamationEqualsToken || `operator` == .exclamationEqualsEqualsToken {
            assumeTrue = !assumeTrue
        }
        let valueType = getTypeOfExpression(value)
        let doubleEquals = `operator` == .equalsEqualsToken || `operator` == .exclamationEqualsToken
        if valueType.flags.has(.nullable) {
            if !strictNullChecks {
                return t
            }
            var facts: TypeFacts = .none
            if doubleEquals {
                facts = assumeTrue ? .eqUndefinedOrNull : .neUndefinedOrNull
            } else if valueType.flags.has(.null) {
                facts = assumeTrue ? .eqNull : .neNull
            } else {
                facts = assumeTrue ? .eqUndefined : .neUndefined
            }
            return getAdjustedTypeWithFacts(t, facts)
        }
        if assumeTrue {
            if !doubleEquals && (t.flags.has(.unknown) || someType(t, isEmptyAnonymousObjectType)) {
                if valueType.flags.has(.primitive | .nonPrimitive) || isEmptyAnonymousObjectType(valueType) {
                    return valueType
                }
                if valueType.flags.has(.object) {
                    return nonPrimitiveType
                }
            }
            if !doubleEquals && valueType.flags.has(.primitive) && isUniformUnionType(t) {
                let regularType = getRegularTypeOfLiteralType(valueType)
                if unionContainsType(t, regularType, false) {
                    return regularType
                }
            }
            let filteredType = filterType(t, { t in areTypesComparable(t, valueType) || doubleEquals && isCoercibleUnderDoubleEquals(t, valueType) })
            return replacePrimitivesWithLiterals(filteredType, valueType)
        }
        if isUnitType(valueType) {
            if isUniformUnionType(t) {
                let filteredType = removeType(t, getRegularTypeOfLiteralType(valueType))
                if filteredType != t {
                    return filteredType
                }
            }
            return filterType(t, { t in !(isUnitLikeType(t) && areTypesComparable(t, valueType)) })
        }
        return t
    }

    func narrowTypeByTypeof(_ f: FlowState!, _ t: Type, _ typeOfExpr: TypeOfExpression, _ `operator`: Kind, _ literal: Node, _ assumeTrue: Bool) -> Type {
        var t = t
        var assumeTrue = assumeTrue
        // We have '==', '!=', '===', or !==' operator with 'typeof xxx' and string literal operands
        if `operator` == .exclamationEqualsToken || `operator` == .exclamationEqualsEqualsToken {
            assumeTrue = !assumeTrue
        }
        let target = getReferenceCandidate(typeOfExpr.expression)
        if !isMatchingReference(f.reference, target) {
            if strictNullChecks && optionalChainContainsReference(target, f.reference) && assumeTrue == (literal.text != "undefined") {
                t = getAdjustedTypeWithFacts(t, .neUndefinedOrNull)
            }
            let propertyAccess = getDiscriminantPropertyAccess(f, target, t)
            if propertyAccess.exists {
                return narrowTypeByDiscriminant(t, propertyAccess, { t in narrowTypeByLiteralExpression(t, literal, assumeTrue) })
            }
            return t
        }
        return narrowTypeByLiteralExpression(t, literal, assumeTrue)
    }

    func narrowTypeByLiteralExpression(_ t: Type, _ literal: Node, _ assumeTrue: Bool) -> Type {
        if assumeTrue {
            return narrowTypeByTypeName(t, literal.text)
        }
        var (facts, ok) = typeofNEFacts.lookup(literal.text)
        if !ok {
            facts = .typeofNEHostObject
        }
        return getAdjustedTypeWithFacts(t, facts)
    }

    func narrowTypeByTypeName(_ t: Type, _ typeName: Text) -> Type {
        switch typeName {
        case "string":
            return narrowTypeByTypeFacts(t, stringType, .typeofEQString)
        case "number":
            return narrowTypeByTypeFacts(t, numberType, .typeofEQNumber)
        case "bigint":
            return narrowTypeByTypeFacts(t, bigintType, .typeofEQBigInt)
        case "boolean":
            return narrowTypeByTypeFacts(t, booleanType, .typeofEQBoolean)
        case "symbol":
            return narrowTypeByTypeFacts(t, esSymbolType, .typeofEQSymbol)
        case "object":
            if t.flags.has(.any) {
                return t
            }
            return getUnionType(.of(narrowTypeByTypeFacts(t, nonPrimitiveType, .typeofEQObject), narrowTypeByTypeFacts(t, nullType, .eqNull)))
        case "function":
            if t.flags.has(.any) {
                return t
            }
            return narrowTypeByTypeFacts(t, globalFunctionType, .typeofEQFunction)
        case "undefined":
            return narrowTypeByTypeFacts(t, undefinedType, .eqUndefined)
        default:
            break
        }
        return narrowTypeByTypeFacts(t, nonPrimitiveType, .typeofEQHostObject)
    }

    func narrowTypeByTypeFacts(_ t: Type, _ impliedType: Type, _ facts: TypeFacts) -> Type {
        return mapType(t, { (t: Type) -> Type in
            if isTypeRelatedTo(t, impliedType, strictSubtypeRelation) {
                if hasTypeFacts(t, facts) {
                    return t
                }
                return neverType
            } else if isTypeSubtypeOf(impliedType, t) {
                return impliedType
            } else if hasTypeFacts(t, facts) {
                return getIntersectionType(.of(t, impliedType))
            }
            return neverType
        })
    }

    func narrowTypeByDiscriminantProperty(_ t: Type, _ access: Node, _ `operator`: Kind, _ value: Node, _ assumeTrue: Bool) -> Type {
        if (`operator` == .equalsEqualsEqualsToken || `operator` == .exclamationEqualsEqualsToken) && t.flags.has(.union) {
            let keyPropertyName = getKeyPropertyName(t)
            if !keyPropertyName.isEmpty {
                if case let (accessedName, ok) = getAccessedPropertyName(access), ok, keyPropertyName == accessedName {
                    let candidate = getConstituentTypeForKeyType(t, getTypeOfExpression(value))
                    if candidate.exists {
                        if assumeTrue && `operator` == .equalsEqualsEqualsToken || !assumeTrue && `operator` == .exclamationEqualsEqualsToken {
                            return candidate
                        }
                        if case let propType = getTypeOfPropertyOfType(candidate, keyPropertyName), propType.exists, isUnitType(propType) {
                            return removeType(t, candidate)
                        }
                        return t
                    }
                }
            }
        }
        return narrowTypeByDiscriminant(t, access, { t in narrowTypeByEquality(t, `operator`, value, assumeTrue) })
    }

    func narrowTypeByDiscriminant(_ t: Type, _ access: Node, _ narrowType: (Type) -> Type) -> Type {
        let (propName, ok) = getAccessedPropertyName(access)
        if !ok {
            return t
        }
        let optionalChain = access.isOptionalChain
        let removeNullable = strictNullChecks && (optionalChain || isNonNullAccess(access)) && maybeTypeOfKind(t, .nullable)
        var nonNullType = t
        if removeNullable {
            nonNullType = getTypeWithFacts(t, .neUndefinedOrNull)
        }
        var propType = getTypeOfPropertyOfType(nonNullType, propName)
        if propType.isNone {
            return t
        }
        if removeNullable && optionalChain {
            propType = getOptionalType(propType, false)
        }
        let narrowedPropType = narrowType(propType)
        return filterType(t, { (t: Type) -> Bool in
            let discriminantType = getTypeOfPropertyOrIndexSignatureOfType(t, propName).or(unknownType)
            return !discriminantType.flags.has(.never) && !narrowedPropType.flags.has(.never) && areTypesComparable(narrowedPropType, discriminantType)
        })
    }

    func isMatchingConstructorReference(_ f: FlowState!, _ expr: Node) -> Bool {
        var name: Node = .none
        if expr.kind == .propertyAccessExpression {
            name = expr.asPropertyAccessExpression.name
        } else if expr.kind == .elementAccessExpression && expr.asElementAccessExpression.argumentExpression.isStringLiteralLike {
            name = expr.asElementAccessExpression.argumentExpression
        }
        return name.exists && name.text == "constructor" && isMatchingReference(f.reference, expr.expression)
    }

    func narrowTypeByConstructor(_ t: Type, _ `operator`: Kind, _ identifier: Node, _ assumeTrue: Bool) -> Type {
        // Do not narrow when checking inequality.
        if assumeTrue && `operator` != .equalsEqualsToken && `operator` != .equalsEqualsEqualsToken || !assumeTrue && `operator` != .exclamationEqualsToken && `operator` != .exclamationEqualsEqualsToken {
            return t
        }
        // Get the type of the constructor identifier expression, if it is not a function then do not narrow.
        let identifierType = getTypeOfExpression(identifier)
        if !isFunctionType(identifierType) && !isConstructorType(identifierType) {
            return t
        }
        // Get the prototype property of the type identifier so we can find out its type.
        let prototypeProperty = getPropertyOfType(identifierType, Text("prototype"))
        if prototypeProperty.isNone {
            return t
        }
        // Get the type of the prototype, if it is undefined, or the global `Object` or `Function` types then do not narrow.
        let prototypeType = getTypeOfSymbol(prototypeProperty)
        var candidate: Type = .none
        if !isTypeAny(prototypeType) {
            candidate = prototypeType
        }
        if candidate.isNone || candidate == globalObjectType || candidate == globalFunctionType {
            return t
        }
        // If the type that is being narrowed is `any` then just return the `candidate` type since every type is a subtype of `any`.
        if isTypeAny(t) {
            return candidate
        }
        // Filter out types that are not considered to be "constructed by" the `candidate` type.
        return filterType(t, { t in isConstructedBy(t, candidate) })
    }

    func isConstructedBy(_ source: Type, _ target: Type) -> Bool {
        // If either the source or target type are a class type then we need to check that they are the same exact type.
        // This is because you may have a class `A` that defines some set of properties, and another class `B`
        // that defines the same set of properties as class `A`, in that case they are structurally the same
        // type, but when you do something like `instanceOfA.constructor === B` it will return false.
        if source.flags.has(.object) && source.objectFlags.has(.class) || target.flags.has(.object) && target.objectFlags.has(.class) {
            return source.symbol == target.symbol
        }
        // For all other types just check that the `source` type is a subtype of the `target` type.
        return isTypeSubtypeOf(source, target)
    }

    func narrowTypeByBooleanComparison(_ f: FlowState!, _ t: Type, _ expr: Node, _ boolValue: Node, _ `operator`: Kind, _ assumeTrue: Bool) -> Type {
        var assumeTrue = assumeTrue
        assumeTrue = (assumeTrue != (boolValue.kind == .trueKeyword)) != (`operator` != .exclamationEqualsEqualsToken && `operator` != .exclamationEqualsToken)
        return narrowType(f, t, expr, assumeTrue)
    }

    func narrowTypeByInstanceof(_ f: FlowState!, _ t: Type, _ expr: BinaryExpression, _ assumeTrue: Bool) -> Type {
        let left = getReferenceCandidate(expr.left)
        if !isMatchingReference(f.reference, left) {
            if assumeTrue && strictNullChecks && optionalChainContainsReference(left, f.reference) {
                return getAdjustedTypeWithFacts(t, .neUndefinedOrNull)
            }
            return t
        }
        let right = expr.right
        let rightType = getTypeOfExpression(right)
        if !isTypeDerivedFrom(rightType, globalObjectType) {
            return t
        }
        // if the right-hand side has an object type with a custom `[Symbol.hasInstance]` method, and that method
        // has a type predicate, use the type predicate to perform narrowing. This allows normal `object` types to
        // participate in `instanceof`, as per Step 2 of https://tc39.es/ecma262/#sec-instanceofoperator.
        var predicate: TypePredicate = .none
        if case let signature = getEffectsSignature(expr.node), signature.exists {
            predicate = getTypePredicateOfSignature(signature)
        }
        if predicate.exists && predicate.kind == .identifier && predicate.parameterIndex == 0 {
            return getNarrowedType(t, predicate.type, assumeTrue, true)
        }
        if !isTypeDerivedFrom(rightType, globalFunctionType) {
            return t
        }
        let instanceType = mapType(rightType, getInstanceType)
        // Don't narrow from `any` if the target type is exactly `Object` or `Function`, and narrow
        // in the false branch only if the target is a non-empty object type.
        if isTypeAny(t) && (instanceType == globalObjectType || instanceType == globalFunctionType) || !assumeTrue && !(instanceType.flags.has(.object) && !isEmptyAnonymousObjectType(instanceType)) {
            return t
        }
        return getNarrowedType(t, instanceType, assumeTrue, true)
    }

    func getNarrowedType(_ t: Type, _ candidate: Type, _ assumeTrue: Bool, _ checkDerived: Bool) -> Type {
        if !t.flags.has(.union) {
            return getNarrowedTypeWorker(t, candidate, assumeTrue, checkDerived)
        }
        let key = NarrowedTypeKey(t: t, candidate: candidate, assumeTrue: assumeTrue, checkDerived: checkDerived)
        if case let (narrowedType, ok) = narrowedTypes.lookup(key), ok {
            return narrowedType
        }
        let narrowedType = getNarrowedTypeWorker(t, candidate, assumeTrue, checkDerived)
        narrowedTypes[key] = narrowedType
        return narrowedType
    }

    func getNarrowedTypeWorker(_ t: Type, _ candidate: Type, _ assumeTrue: Bool, _ checkDerived: Bool) -> Type {
        var t = t
        if !assumeTrue {
            if t == candidate {
                return neverType
            }
            if checkDerived {
                return filterType(t, { t in !isTypeDerivedFrom(t, candidate) })
            }
            if t.flags.has(.unknown) {
                t = unknownUnionType
            }
            let trueType = getNarrowedType(t, candidate, true, false)
            return recombineUnknownType(filterType(t, { t in !isTypeSubsetOf(t, trueType) }))
        }
        if t.flags.has(.anyOrUnknown) {
            return candidate
        }
        if t == candidate {
            return candidate
        }
        // We first attempt to filter the current type, narrowing constituents as appropriate and removing
        // constituents that are unrelated to the candidate.
        var keyPropertyName: Text = .none
        if t.flags.has(.union) {
            keyPropertyName = getKeyPropertyName(t)
        }
        let narrowedType = mapType(candidate, { (n: Type) -> Type in
            // If a discriminant property is available, use that to reduce the type.
            var matching = t
            if !keyPropertyName.isEmpty {
                if case let discriminant = getTypeOfPropertyOfType(n, keyPropertyName), discriminant.exists {
                    if case let constituent = getConstituentTypeForKeyType(t, discriminant), constituent.exists {
                        matching = constituent
                    }
                }
            }
            // For each constituent t in the current type, if t and c are directly related, pick the most
            // specific of the two. When t and c are related in both directions, we prefer c for type predicates
            // because that is the asserted type, but t for `instanceof` because generics aren't reflected in
            // prototype object types.
            var mapType: ((Type) -> Type)!
            if checkDerived {
                mapType = { (t: Type) -> Type in
                    if isTypeDerivedFrom(t, n) {
                        return t
                    } else if isTypeDerivedFrom(n, t) {
                        return n
                    }
                    return neverType
                }
            } else {
                mapType = { (t: Type) -> Type in
                    if isTypeStrictSubtypeOf(t, n) {
                        return t
                    } else if isTypeStrictSubtypeOf(n, t) {
                        return n
                    } else if isTypeSubtypeOf(t, n) {
                        return t
                    } else if isTypeSubtypeOf(n, t) {
                        return n
                    }
                    return neverType
                }
            }
            let directlyRelated = self.mapType(matching, mapType)
            if !directlyRelated.flags.has(.never) {
                return directlyRelated
            }
            // If no constituents are directly related, create intersections for any generic constituents that
            // are related by constraint.
            var isRelated: ((Type, Type) -> Bool)!
            if checkDerived {
                isRelated = isTypeDerivedFrom
            } else {
                isRelated = isTypeSubtypeOf
            }
            return self.mapType(t, { (t: Type) -> Type in
                if maybeTypeOfKind(t, .instantiable) {
                    let constraint = getBaseConstraintOfType(t).or(unknownType)
                    if isRelated(n, constraint) {
                        return getIntersectionType(.of(t, n))
                    }
                }
                return neverType
            })
        })
        // If filtering produced a non-empty type, return that. Otherwise, pick the most specific of the two
        // based on assignability, or as a last resort produce an intersection.
        if !narrowedType.flags.has(.never) {
            return narrowedType
        } else if isTypeSubtypeOf(candidate, t) {
            return candidate
        } else if isTypeAssignableTo(t, candidate) {
            return t
        } else if isTypeAssignableTo(candidate, t) {
            return candidate
        }
        return getIntersectionType(.of(t, candidate))
    }

    func getInstanceType(_ constructorType: Type) -> Type {
        let prototypePropertyType = getTypeOfPropertyOfType(constructorType, Text("prototype"))
        if prototypePropertyType.exists && !isTypeAny(prototypePropertyType) {
            return prototypePropertyType
        }
        let constructSignatures = getSignaturesOfType(constructorType, .construct)
        if !constructSignatures.isEmpty {
            return getUnionType(constructSignatures.mapped({ signature in getReturnTypeOfSignature(getErasedSignature(signature)) }))
        }
        // We use the empty object type to indicate we don't know the type of objects created by
        // this constructor function.
        return emptyObjectType
    }

    func narrowTypeByPrivateIdentifierInInExpression(_ f: FlowState!, _ t: Type, _ expr: BinaryExpression, _ assumeTrue: Bool) -> Type {
        let target = getReferenceCandidate(expr.right)
        if !isMatchingReference(f.reference, target) {
            return t
        }
        let symbol = getSymbolForPrivateIdentifierExpression(expr.left)
        if symbol.isNone {
            return t
        }
        let classSymbol = symbol.parent
        var targetType: Type = .none
        if hasStaticModifier(symbol.valueDeclaration) {
            targetType = getTypeOfSymbol(classSymbol)
        } else {
            targetType = getDeclaredTypeOfSymbol(classSymbol)
        }
        return getNarrowedType(t, targetType, assumeTrue, true)
    }

    func narrowTypeByInKeyword(_ f: FlowState!, _ t: Type, _ nameType: Type, _ assumeTrue: Bool) -> Type {
        let name = getPropertyNameFromType(nameType)
        let isKnownProperty = someType(t, { t in isTypePresencePossible(t, name, true) })
        if isKnownProperty {
            // If the check is for a known property (i.e. a property declared in some constituent of
            // the target type), we filter the target type by presence of absence of the property.
            return filterType(t, { t in isTypePresencePossible(t, name, assumeTrue) })
        }
        if assumeTrue {
            // If the check is for an unknown property, we intersect the target type with `Record<X, unknown>`,
            // where X is the name of the property.
            let recordSymbol = getGlobalRecordSymbol()
            if recordSymbol.exists {
                return getIntersectionType(.of(t, getTypeAliasInstantiation(recordSymbol, .of(nameType, unknownType), .none)))
            }
        }
        return t
    }

    func isTypePresencePossible(_ t: Type, _ propName: Text, _ assumeTrue: Bool) -> Bool {
        let prop = getPropertyOfType(t, propName)
        if prop.exists {
            return prop.flags.has(.optional) || prop.checkFlags.has(.partial) || assumeTrue
        }
        return getApplicableIndexInfoForName(t, propName).exists || !assumeTrue
    }

    func narrowTypeByOptionalChainContainment(_ f: FlowState!, _ t: Type, _ `operator`: Kind, _ value: Node, _ assumeTrue: Bool) -> Type {
        // We are in a branch of obj?.foo === value (or any one of the other equality operators). We narrow obj as follows:
        // When operator is === and type of value excludes undefined, null and undefined is removed from type of obj in true branch.
        // When operator is !== and type of value excludes undefined, null and undefined is removed from type of obj in false branch.
        // When operator is == and type of value excludes null and undefined, null and undefined is removed from type of obj in true branch.
        // When operator is != and type of value excludes null and undefined, null and undefined is removed from type of obj in false branch.
        // When operator is === and type of value is undefined, null and undefined is removed from type of obj in false branch.
        // When operator is !== and type of value is undefined, null and undefined is removed from type of obj in true branch.
        // When operator is == and type of value is null or undefined, null and undefined is removed from type of obj in false branch.
        // When operator is != and type of value is null or undefined, null and undefined is removed from type of obj in true branch.
        let equalsOperator = `operator` == .equalsEqualsToken || `operator` == .equalsEqualsEqualsToken
        var nullableFlags: TypeFlags = .none
        if `operator` == .equalsEqualsToken || `operator` == .exclamationEqualsToken {
            nullableFlags = .nullable
        } else {
            nullableFlags = .undefined
        }
        let valueType = getTypeOfExpression(value)
        // Note that we include any and unknown in the exclusion test because their domain includes null and undefined.
        let removeNullable = equalsOperator != assumeTrue && everyType(valueType, { t in t.flags.has(nullableFlags) }) || equalsOperator == assumeTrue && everyType(valueType, { t in !t.flags.has(.anyOrUnknown | nullableFlags) })
        if removeNullable {
            return getAdjustedTypeWithFacts(t, .neUndefinedOrNull)
        }
        return t
    }

    func getTypeAtSwitchClause(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        let data = flow.node.asFlowSwitchClauseData
        let expr = data.node.expression.skippingParentheses
        let flowType = getTypeAtFlowNode(f, flow.antecedent)
        var t = flowType.t
        if isMatchingReference(f.reference, expr) {
            t = narrowTypeBySwitchOnDiscriminant(t, data)
        } else if expr.kind == .typeOfExpression && isMatchingReference(f.reference, expr.expression) {
            t = narrowTypeBySwitchOnTypeOf(t, data)
        } else if expr.kind == .trueKeyword {
            t = narrowTypeBySwitchOnTrue(f, t, data)
        } else {
            if strictNullChecks {
                if optionalChainContainsReference(expr, f.reference) {
                    t = narrowTypeBySwitchOptionalChainContainment(t, data, { t in !t.flags.has(.undefined | .never) })
                } else if expr.kind == .typeOfExpression && optionalChainContainsReference(expr.expression, f.reference) {
                    t = narrowTypeBySwitchOptionalChainContainment(t, data, { t in !(t.flags.has(.never) || t.flags.has(.stringLiteral) && getStringLiteralValue(t) == "undefined") })
                }
            }
            let access = getDiscriminantPropertyAccess(f, expr, t)
            if access.exists {
                t = narrowTypeBySwitchOnDiscriminantProperty(t, access, data)
            }
        }
        return newFlowType(t, flowType.incomplete)
    }

    func narrowTypeBySwitchOnDiscriminant(_ t: Type, _ data: FlowNode) -> Type {
        // We only narrow if all case expressions specify
        // values with unit types, except for the case where
        // `type` is unknown. In this instance we map object
        // types to the nonPrimitive type and narrow with that.
        let switchTypes = getSwitchClauseTypes(data.node)
        if switchTypes.isEmpty {
            return t
        }
        let clauseTypes = switchTypes.slice(data.clauses.lowerBound, data.clauses.upperBound)
        let hasDefaultClause = data.clauses.lowerBound == data.clauses.upperBound || clauseTypes.contains(neverType)
        if t.flags.has(.unknown) && !hasDefaultClause {
            var groundClauseTypes: Slice<Type> = .none
            for (i, s) in clauseTypes.enumerated() {
                if s.flags.has(.primitive | .nonPrimitive) {
                    if groundClauseTypes.exists {
                        groundClauseTypes.append(s)
                    }
                } else if s.flags.has(.object) {
                    if groundClauseTypes.isNone {
                        groundClauseTypes = clauseTypes.clipped(0, i)
                    }
                    groundClauseTypes.append(nonPrimitiveType)
                } else {
                    return t
                }
            }
            return getUnionType(groundClauseTypes.isNone ? clauseTypes : groundClauseTypes)
        }
        let discriminantType = getUnionType(clauseTypes)
        var caseType: Type = .none
        if discriminantType.flags.has(.never) {
            caseType = neverType
        } else {
            if discriminantType.flags.has(.primitive) && isUniformUnionType(t) {
                let regularType = getRegularTypeOfLiteralType(discriminantType)
                if unionContainsType(t, regularType, false) {
                    caseType = regularType
                }
            }
            if caseType.isNone {
                let filtered = filterType(t, { t in areTypesComparable(discriminantType, t) })
                caseType = replacePrimitivesWithLiterals(filtered, discriminantType)
            }
        }
        if !hasDefaultClause {
            return caseType
        }
        let defaultType = filterType(t, { (t: Type) -> Bool in
            if !isUnitLikeType(t) {
                return true
            }
            var u = undefinedType
            if !t.flags.has(.undefined) {
                u = getRegularTypeOfLiteralType(extractUnitType(t))
            }
            return !switchTypes.some({ st in isUnitType(st) && areTypesComparable(st, u) })
        })
        if caseType.flags.has(.never) {
            return defaultType
        }
        return getUnionType(.of(caseType, defaultType))
    }

    func narrowTypeBySwitchOnTypeOf(_ t: Type, _ data: FlowNode) -> Type {
        let witnesses = getSwitchClauseTypeOfWitnesses(data.node)
        if witnesses.isNone {
            return t
        }
        let clauses = data.node.asSwitchStatement.caseBlock.asCaseBlock.clauses.nodes
        // Equal start and end denotes implicit fallthrough; undefined marks explicit default clause.
        let defaultIndex = clauses.findIndex({ clause in clause.kind == .defaultClause })
        let clauseStart = data.clauses.lowerBound
        let clauseEnd = data.clauses.upperBound
        let hasDefaultClause = clauseStart == clauseEnd || (defaultIndex >= clauseStart && defaultIndex < clauseEnd)
        if hasDefaultClause {
            // In the default clause we filter constituents down to those that are not-equal to all handled cases.
            let notEqualFacts = getNotEqualFactsFromTypeofSwitch(clauseStart, clauseEnd, witnesses)
            return filterType(t, { t in getTypeFacts(t, notEqualFacts) == notEqualFacts })
        }
        // In the non-default cause we create a union of the type narrowed by each of the listed cases.
        let clauseWitnesses = witnesses.slice(clauseStart, clauseEnd)
        return getUnionType(clauseWitnesses.mapped({ (text: Text) -> Type in
            if !text.isEmpty {
                return narrowTypeByTypeName(t, text)
            }
            return neverType
        }))
    }

    func narrowTypeBySwitchOnTrue(_ f: FlowState!, _ t: Type, _ data: FlowNode) -> Type {
        var t = t
        let clauses = data.node.asSwitchStatement.caseBlock.asCaseBlock.clauses.nodes
        let defaultIndex = clauses.findIndex({ clause in clause.kind == .defaultClause })
        let clauseStart = data.clauses.lowerBound
        let clauseEnd = data.clauses.upperBound
        let hasDefaultClause = clauseStart == clauseEnd || (defaultIndex >= clauseStart && defaultIndex < clauseEnd)
        // First, narrow away all of the cases that preceded this set of cases.
        for i in 0..<clauseStart {
            let clause = clauses[i]
            if clause.kind == .caseClause {
                t = narrowType(f, t, clause.expression, false)
            }
        }
        // If our current set has a default, then none the other cases were hit either.
        // There's no point in narrowing by the other cases in the set, since we can
        // get here through other paths.
        if hasDefaultClause {
            for i in clauseEnd..<max(clauseEnd, clauses.count) {
                let clause = clauses[i]
                if clause.kind == .caseClause {
                    t = narrowType(f, t, clause.expression, false)
                }
            }
            return t
        }
        // Now, narrow based on the cases in this set.
        return getUnionType(clauses.slice(clauseStart, clauseEnd).mapped({ (clause: Node) -> Type in
            if clause.kind == .caseClause {
                return narrowType(f, t, clause.expression, true)
            }
            return neverType
        }))
    }

    func narrowTypeBySwitchOptionalChainContainment(_ t: Type, _ data: FlowNode, _ clauseCheck: (Type) -> Bool) -> Type {
        let everyClauseChecks = data.clauses.lowerBound != data.clauses.upperBound && getSwitchClauseTypes(data.node).slice(data.clauses.lowerBound, data.clauses.upperBound).every(clauseCheck)
        if everyClauseChecks {
            return getTypeWithFacts(t, .neUndefinedOrNull)
        }
        return t
    }

    func narrowTypeBySwitchOnDiscriminantProperty(_ t: Type, _ access: Node, _ data: FlowNode) -> Type {
        if data.clauses.lowerBound < data.clauses.upperBound && t.flags.has(.union) {
            let (accessedName, _) = getAccessedPropertyName(access)
            if !accessedName.isEmpty && getKeyPropertyName(t) == accessedName {
                let clauseTypes = getSwitchClauseTypes(data.node).slice(data.clauses.lowerBound, data.clauses.upperBound)
                let candidate = getUnionType(clauseTypes.mapped({ (s: Type) -> Type in
                    let result = getConstituentTypeForKeyType(t, s)
                    if result.exists {
                        return result
                    }
                    return unknownType
                }))
                if candidate != unknownType {
                    return candidate
                }
            }
        }
        return narrowTypeByDiscriminant(t, access, { t in narrowTypeBySwitchOnDiscriminant(t, data) })
    }

    func getTypeAtFlowBranchLabel(_ f: FlowState!, _ flow: FlowNode, _ antecedents: FlowList) -> FlowType {
        let antecedentStart = antecedentTypes.count
        var subtypeReduction = false
        var seenIncomplete = false
        var bypassFlow: FlowNode = .none
        var list = antecedents
        while list.exists {
            defer { list = list.next }
            let antecedent = list.flow
            if bypassFlow.isNone && antecedent.flags.has(.switchClause) && antecedent.node.asFlowSwitchClauseData.clauses.isEmpty {
                // The antecedent is the bypass branch of a potentially exhaustive switch statement.
                bypassFlow = antecedent
                continue
            }
            let flowType = getTypeAtFlowNode(f, antecedent)
            // If the type at a particular antecedent path is the declared type and the
            // reference is known to always be assigned (i.e. when declared and initial types
            // are the same), there is no reason to process more antecedents since the only
            // possible outcome is subtypes that will be removed in the final union type anyway.
            if flowType.t == f.declaredType && f.declaredType == f.initialType {
                antecedentTypes = antecedentTypes.prefix(antecedentStart)
                return FlowType(t: flowType.t)
            }
            if !antecedentTypes.dropFirst(antecedentStart).contains(flowType.t) {
                antecedentTypes.append(flowType.t)
            }
            // If an antecedent type is not a subset of the declared type, we need to perform
            // subtype reduction. This happens when a "foreign" type is injected into the control
            // flow using the instanceof operator or a user defined type predicate.
            if !isTypeSubsetOf(flowType.t, f.initialType) {
                subtypeReduction = true
            }
            if flowType.incomplete {
                seenIncomplete = true
            }
        }
        if bypassFlow.exists {
            let flowType = getTypeAtFlowNode(f, bypassFlow)
            // If the bypass flow contributes a type we haven't seen yet and the switch statement
            // isn't exhaustive, process the bypass flow type. Since exhaustiveness checks increase
            // the risk of circularities, we only want to perform them when they make a difference.
            if !flowType.t.flags.has(.never) && !antecedentTypes.dropFirst(antecedentStart).contains(flowType.t) && !isExhaustiveSwitchStatement(bypassFlow.node.asFlowSwitchClauseData.node) {
                if flowType.t == f.declaredType && f.declaredType == f.initialType {
                    antecedentTypes = antecedentTypes.prefix(antecedentStart)
                    return FlowType(t: flowType.t)
                }
                antecedentTypes.append(flowType.t)
                if !isTypeSubsetOf(flowType.t, f.initialType) {
                    subtypeReduction = true
                }
                if flowType.incomplete {
                    seenIncomplete = true
                }
            }
        }
        let result = newFlowType(getUnionOrEvolvingArrayType(f, antecedentTypes.dropFirst(antecedentStart), subtypeReduction ? .subtype : .literal), seenIncomplete)
        antecedentTypes = antecedentTypes.prefix(antecedentStart)
        return result
    }

    // At flow control branch or loop junctions, if the type along every antecedent code path
    // is an evolving array type, we construct a combined evolving array type. Otherwise we
    // finalize all evolving array types.
    func getUnionOrEvolvingArrayType(_ f: FlowState!, _ types: Slice<Type>, _ subtypeReduction: UnionReduction) -> Type {
        if isEvolvingArrayTypeList(types) {
            return getEvolvingArrayType(getUnionType(types.mapped(getElementTypeOfEvolvingArrayType)))
        }
        let result = recombineUnknownType(getUnionTypeEx(types.sameMapped(finalizeEvolvingArrayType), subtypeReduction, .none, .none))
        if result != f.declaredType && (result.flags & f.declaredType.flags).has(.union) && result.types.elementsEqual(f.declaredType.types) {
            return f.declaredType
        }
        return result
    }

    func getTypeAtFlowLoopLabel(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        if f.refKey.isZero {
            f.refKey = getFlowReferenceKey(f)
        }
        if f.refKey == nonDottedNameCacheKey {
            // No cache key is generated when binding patterns are in unnarrowable situations
            return FlowType(t: f.declaredType)
        }
        let key = FlowLoopKey(flowNode: flow, refKey: f.refKey)
        // If we have previously computed the control flow type for the reference at
        // this flow loop junction, return the cached type.
        if case let cached = flowLoopCache[key], cached.exists {
            return FlowType(t: cached)
        }
        // If this flow loop junction and reference are already being processed, return
        // the union of the types computed for each branch so far, marked as incomplete.
        // It is possible to see an empty array in cases where loops are nested and the
        // back edge of the outer loop reaches an inner loop that is already being analyzed.
        // In such cases we restart the analysis of the inner loop, which will then see
        // a non-empty in-process array for the outer loop and eventually terminate because
        // the first antecedent of a loop junction is always the non-looping control flow
        // path that leads to the top.
        for loopInfo in flowLoopStack {
            if loopInfo.key == key && !loopInfo.types.isEmpty {
                return newFlowType(getUnionOrEvolvingArrayType(f, loopInfo.types, .literal), true)
            }
        }
        // Add the flow loop junction and reference to the in-process stack and analyze
        // each antecedent code path.
        var antecedentTypes = Slice<Type>(capacity: 4)
        var subtypeReduction = false
        var firstAntecedentType: FlowType = FlowType()
        var list = flow.antecedents
        while list.exists {
            var flowType: FlowType = FlowType()
            if firstAntecedentType.isNil {
                // The first antecedent of a loop junction is always the non-looping control
                // flow path that leads to the top.
                firstAntecedentType = getTypeAtFlowNode(f, list.flow)
                flowType = firstAntecedentType
            } else {
                // All but the first antecedent are the looping control flow paths that lead
                // back to the loop junction. We track these on the flow loop stack.
                flowLoopStack.append(FlowLoopInfo(key: key, types: antecedentTypes))
                let saveFlowTypeCache = flowTypeCache
                flowTypeCache = .none
                flowType = getTypeAtFlowNode(f, list.flow)
                flowTypeCache = saveFlowTypeCache
                flowLoopStack = flowLoopStack.prefix(flowLoopStack.count - 1)
                // If we see a value appear in the cache it is a sign that control flow analysis
                // was restarted and completed by checkExpressionCached. We can simply pick up
                // the resulting type and bail out.
                if case let cached = flowLoopCache[key], cached.exists {
                    return FlowType(t: cached)
                }
            }
            antecedentTypes = antecedentTypes.appendingIfUnique(flowType.t)
            // If an antecedent type is not a subset of the declared type, we need to perform
            // subtype reduction. This happens when a "foreign" type is injected into the control
            // flow using the instanceof operator or a user defined type predicate.
            if !isTypeSubsetOf(flowType.t, f.initialType) {
                subtypeReduction = true
            }
            // If the type at a particular antecedent path is the declared type there is no
            // reason to process more antecedents since the only possible outcome is subtypes
            // that will be removed in the final union type anyway.
            if flowType.t == f.declaredType {
                break
            }
            list = list.next
        }
        // The result is incomplete if the first antecedent (the non-looping control flow path)
        // is incomplete.
        let result = getUnionOrEvolvingArrayType(f, antecedentTypes, subtypeReduction ? .subtype : .literal)
        if firstAntecedentType.incomplete {
            return newFlowType(result, true)
        }
        flowLoopCache[key] = result
        return FlowType(t: result)
    }

    func getTypeAtFlowArrayMutation(_ f: FlowState!, _ flow: FlowNode) -> FlowType {
        if f.declaredType == autoType || f.declaredType == autoArrayType {
            let node = flow.node
            var expr: Node = .none
            if node.kind == .callExpression {
                expr = node.expression.expression
            } else {
                expr = node.asBinaryExpression.left.expression
            }
            if isMatchingReference(f.reference, getReferenceCandidate(expr)) {
                let flowType = getTypeAtFlowNode(f, flow.antecedent)
                if flowType.t.objectFlags.has(.evolvingArray) {
                    var evolvedType = flowType.t
                    if node.kind == .callExpression {
                        for arg in node.arguments.nodes {
                            evolvedType = addEvolvingArrayElementType(evolvedType, arg)
                        }
                    } else {
                        // We must get the context free expression type so as to not recur in an uncached fashion on the LHS (which causes exponential blowup in compile time)
                        let indexType = getContextFreeTypeOfExpression(node.asBinaryExpression.left.asElementAccessExpression.argumentExpression)
                        if isTypeAssignableToKind(indexType, .numberLike) {
                            evolvedType = addEvolvingArrayElementType(evolvedType, node.asBinaryExpression.right)
                        }
                    }
                    return newFlowType(evolvedType, flowType.incomplete)
                }
                return flowType
            }
        }
        return FlowType()
    }

    func getDiscriminantPropertyAccess(_ f: FlowState!, _ expr: Node, _ computedType: Type) -> Node {
        // As long as the computed type is a subset of the declared type, we use the full declared type to detect
        // a discriminant property. In cases where the computed type isn't a subset, e.g because of a preceding type
        // predicate narrowing, we use the actual computed type.
        if f.declaredType.flags.has(.union) || computedType.flags.has(.union) {
            let access = getCandidateDiscriminantPropertyAccess(f, expr)
            if access.exists {
                if case let (name, ok) = getAccessedPropertyName(access), ok {
                    var t = computedType
                    if f.declaredType.flags.has(.union) && isTypeSubsetOf(computedType, f.declaredType) {
                        t = f.declaredType
                    }
                    if isDiscriminantProperty(t, name) {
                        return access
                    }
                }
            }
        }
        return .none
    }

    func getCandidateDiscriminantPropertyAccess(_ f: FlowState!, _ expr: Node) -> Node {
        if isBindingPattern(f.reference) || isFunctionExpressionOrArrowFunction(f.reference) || isObjectLiteralMethod(f.reference) {
            // When the reference is a binding pattern or function or arrow expression, we are narrowing a pseudo-reference in
            // getNarrowedTypeOfSymbol. An identifier for a destructuring variable declared in the same binding pattern or
            // parameter declared in the same parameter list is a candidate.
            if expr.kind == .identifier {
                let symbol = getResolvedSymbol(expr)
                let declaration = getExportSymbolOfValueSymbolIfExported(symbol).valueDeclaration
                if declaration.exists && (declaration.kind == .bindingElement || declaration.kind == .parameter) && f.reference == declaration.parent && declaration.initializer.isNone && !hasDotDotDotToken(declaration) {
                    return declaration
                }
            }
        } else if isAccessExpression(expr) {
            // An access expression is a candidate if the reference matches the left hand expression.
            if isMatchingReference(f.reference, expr.expression) {
                return expr
            }
        } else if expr.kind == .identifier {
            let symbol = getResolvedSymbol(expr)
            if isConstantVariable(symbol) {
                let declaration = symbol.valueDeclaration
                var initializer = getCandidateVariableDeclarationInitializer(declaration)
                // Given 'const x = obj.kind', allow 'x' as an alias for 'obj.kind'
                if initializer.exists && isAccessExpression(initializer) && isMatchingReference(f.reference, initializer.expression) {
                    return initializer
                }
                // Given 'const { kind: x } = obj', allow 'x' as an alias for 'obj.kind'
                if declaration.kind == .bindingElement && declaration.initializer.isNone {
                    initializer = getCandidateVariableDeclarationInitializer(declaration.parent.parent)
                    if initializer.exists && (initializer.kind == .identifier || isAccessExpression(initializer)) && isMatchingReference(f.reference, initializer) {
                        return declaration
                    }
                }
            }
        }
        return .none
    }

    // An evolving array type tracks the element types that have so far been seen in an
    // 'x.push(value)' or 'x[n] = value' operation along the control flow graph. Evolving
    // array types are ultimately converted into manifest array types (using getFinalArrayType)
    // and never escape the getFlowTypeOfReference function.
    func getEvolvingArrayType(_ elementType: Type) -> Type {
        let key = CachedTypeKey(kind: .evolvingArrayType, typeId: elementType.id)
        var result = cachedTypes[key]
        if result.isNone {
            result = newObjectType(.evolvingArray, .none)
            result.elementType = elementType
            cachedTypes[key] = result
        }
        return result
    }

    func getElementTypeOfEvolvingArrayType(_ t: Type) -> Type {
        if t.objectFlags.has(.evolvingArray) {
            return t.elementType
        }
        return neverType
    }

    // Return true if the given node is 'x' in an 'x.length', x.push(value)', 'x.unshift(value)' or
    // 'x[n] = value' operation, where 'n' is an expression of type any, undefined, or a number-like type.
    func isEvolvingArrayOperationTarget(_ node: Node) -> Bool {
        let root = getReferenceRoot(node)
        let parent = root.parent
        let isLengthPushOrUnshift = parent.kind == .propertyAccessExpression && (parent.name.text == "length" || parent.parent.kind == .callExpression && parent.name.kind == .identifier && isPushOrUnshiftIdentifier(parent.name))
        let isElementAssignment = parent.kind == .elementAccessExpression && parent.expression == root && parent.parent.kind == .binaryExpression && parent.parent.asBinaryExpression.operatorToken.kind == .equalsToken && parent.parent.asBinaryExpression.left == parent && !isAssignmentTarget(parent.parent) && isTypeAssignableToKind(getTypeOfExpression(parent.asElementAccessExpression.argumentExpression), .numberLike)
        return isLengthPushOrUnshift || isElementAssignment
    }

    // When adding evolving array element types we do not perform subtype reduction. Instead,
    // we defer subtype reduction until the evolving array type is finalized into a manifest
    // array type.
    func addEvolvingArrayElementType(_ evolvingArrayType: Type, _ node: Node) -> Type {
        let newElementType = getRegularTypeOfObjectLiteral(getBaseTypeOfLiteralType(getContextFreeTypeOfExpression(node)))
        let elementType = evolvingArrayType.elementType
        if isTypeSubsetOf(newElementType, elementType) {
            return evolvingArrayType
        }
        return getEvolvingArrayType(getUnionType(.of(elementType, newElementType)))
    }

    func finalizeEvolvingArrayType(_ t: Type) -> Type {
        if t.objectFlags.has(.evolvingArray) {
            return getFinalArrayType(t)
        }
        return t
    }

    func getFinalArrayType(_ t: Type) -> Type {
        if t.finalArrayType.isNone {
            t.finalArrayType = createFinalArrayType(t.elementType)
        }
        return t.finalArrayType
    }

    func createFinalArrayType(_ elementType: Type) -> Type {
        if elementType.flags.has(.never) {
            return autoArrayType
        } else if elementType.flags.has(.union) {
            return createArrayType(getUnionTypeEx(elementType.types, .subtype, .none, .none))
        }
        return createArrayType(elementType)
    }

    func reportFlowControlError(_ node: Node) {
        let block = findAncestor(node, isFunctionOrModuleBlock)
        let sourceFile = node.sourceFile
        let span = getRangeOfTokenAtPosition(sourceFile, block.statements.pos)
        addDiagnostic(newDiagnostic(sourceFile, span, .the_containing_function_or_module_body_is_too_large_for_control_flow_analysis))
    }

    func isMatchingReference(_ source: Node, _ target: Node) -> Bool {
        switch target.kind {
        case .parenthesizedExpression, .nonNullExpression:
            return isMatchingReference(source, target.expression)
        case .binaryExpression:
            return isAssignmentExpression(target, false) && isMatchingReference(source, target.asBinaryExpression.left) || target.kind == .binaryExpression && target.asBinaryExpression.operatorToken.kind == .commaToken && isMatchingReference(source, target.asBinaryExpression.right)
        default:
            break
        }
        switch source.kind {
        case .metaProperty:
            return target.kind == .metaProperty && source.asMetaProperty.keywordToken == target.asMetaProperty.keywordToken && source.name.text == target.name.text
        case .identifier, .privateIdentifier:
            if isThisInTypeQuery(source) {
                return target.kind == .thisKeyword
            }
            if target.kind == .identifier {
                return getResolvedSymbol(source) == getResolvedSymbol(target)
            }
            if target.kind == .variableDeclaration || target.kind == .bindingElement {
                // A declaration's symbol is named by its identifier, so a reference with a
                // different name cannot resolve to it. Checking names first avoids loading
                // the symbols of every unrelated declaration seen while walking flow nodes.
                if case let name = target.name, name.exists, name.kind == .identifier, name.asIdentifier.text != source.text {
                    return false
                }
                return getExportSymbolOfValueSymbolIfExported(getResolvedSymbol(source)) == getSymbolOfDeclaration(target)
            }
            return false
        case .thisKeyword:
            return target.kind == .thisKeyword
        case .superKeyword:
            return target.kind == .superKeyword
        case .nonNullExpression, .parenthesizedExpression, .satisfiesExpression:
            return isMatchingReference(source.expression, target)
        case .propertyAccessExpression, .elementAccessExpression:
            if !isAccessExpression(target) {
                return false
            }
            var (sourcePropertyName, ok) = getAccessedPropertyName(source)
            if ok {
                if case let (targetPropertyName, ok) = getAccessedPropertyName(target), ok {
                    return targetPropertyName == sourcePropertyName && isMatchingReference(source.expression, target.expression)
                }
            }
            if source.kind == .elementAccessExpression && target.kind == .elementAccessExpression {
                let sourceArg = source.asElementAccessExpression.argumentExpression
                let targetArg = target.asElementAccessExpression.argumentExpression
                if sourceArg.kind == .identifier && targetArg.kind == .identifier {
                    let symbol = getResolvedSymbol(sourceArg)
                    if symbol == getResolvedSymbol(targetArg) && (isConstantVariable(symbol) || isParameterOrMutableLocalVariable(symbol) && !isSymbolAssigned(symbol)) {
                        return isMatchingReference(source.expression, target.expression)
                    }
                }
            }
        case .qualifiedName:
            if isAccessExpression(target) {
                if case let (targetPropertyName, ok) = getAccessedPropertyName(target), ok {
                    return source.asQualifiedName.right.text == targetPropertyName && isMatchingReference(source.asQualifiedName.left, target.expression)
                }
            }
        case .binaryExpression:
            return source.kind == .binaryExpression && source.asBinaryExpression.operatorToken.kind == .commaToken && isMatchingReference(source.asBinaryExpression.right, target)
        default:
            break
        }
        return false
    }

    // Return the flow cache key for a "dotted name" (i.e. a sequence of identifiers
    // separated by dots). The key consists of the id of the symbol referenced by the
    // leftmost identifier followed by zero or more property names separated by dots.
    // The result is nonDottedNameCacheKey if the reference isn't a dotted name.
    func getFlowReferenceKey(_ f: FlowState!) -> TypeKey {
        var b = TypeKey()
        if writeFlowCacheKey(&b, f.reference, f.declaredType, f.initialType, f.flowContainer) {
            return b
        }
        return nonDottedNameCacheKey  // Reference isn't a dotted name
    }

    func writeFlowCacheKey(_ b: inout TypeKey, _ node: Node, _ declaredType: Type, _ initialType: Type, _ flowContainer: Node) -> Bool {
        switch node.kind {
        case .identifier:
            if !isThisInTypeQuery(node) {
                let symbol = getResolvedSymbol(node)
                if symbol == unknownSymbol {
                    return false
                }
                b.add(symbol)
            }
            fallthrough
        case .thisKeyword:
            b.add(UInt32(0x3a))
            b.add(declaredType)
            if initialType != declaredType {
                b.add(UInt32(0x3d))
                b.add(initialType)
            }
            if flowContainer.exists {
                b.add(UInt32(0x40))
                b.add(flowContainer)
            }
            return true
        case .nonNullExpression, .parenthesizedExpression:
            return writeFlowCacheKey(b, node.expression, declaredType, initialType, flowContainer)
        case .qualifiedName:
            if !writeFlowCacheKey(b, node.asQualifiedName.left, declaredType, initialType, flowContainer) {
                return false
            }
            b.add(UInt32(0x2e))
            b.add(node.asQualifiedName.right.text)
            return true
        case .propertyAccessExpression, .elementAccessExpression:
            if case let (propName, ok) = getAccessedPropertyName(node), ok {
                if !writeFlowCacheKey(b, node.expression, declaredType, initialType, flowContainer) {
                    return false
                }
                b.add(UInt32(0x2e))
                b.add(propName)
                return true
            }
            if node.kind == .elementAccessExpression && node.asElementAccessExpression.argumentExpression.kind == .identifier {
                let symbol = getResolvedSymbol(node.asElementAccessExpression.argumentExpression)
                if isConstantVariable(symbol) || isParameterOrMutableLocalVariable(symbol) && !isSymbolAssigned(symbol) {
                    if !writeFlowCacheKey(b, node.expression, declaredType, initialType, flowContainer) {
                        return false
                    }
                    b.add(Text(".@"))
                    b.add(symbol)
                    return true
                }
            }
        case .objectBindingPattern, .arrayBindingPattern, .functionDeclaration, .functionExpression, .arrowFunction, .methodDeclaration:
            b.add(node)
            b.add(UInt32(0x23))
            b.add(declaredType)
            return true
        default:
            break
        }
        return false
    }

    func getAccessedPropertyName(_ access: Node) -> (Text, Bool) {
        if access.kind == .propertyAccessExpression {
            return (access.name.text, true)
        }
        if access.kind == .elementAccessExpression {
            return tryGetElementAccessExpressionName(access.asElementAccessExpression)
        }
        if access.kind == .bindingElement {
            return getDestructuringPropertyName(access)
        }
        if access.kind == .parameter {
            return (Text(number: access.parent.parameters.nodes.index(of: access)), true)
        }
        return (Text.none, false)
    }

    func tryGetElementAccessExpressionName(_ node: ElementAccessExpression) -> (Text, Bool) {
        if isStringOrNumericLiteralLike(node.argumentExpression) {
            return (node.argumentExpression.text, true)
        } else if isEntityNameExpression(node.argumentExpression) {
            return tryGetNameFromEntityNameExpression(node.argumentExpression)
        }
        return (Text.none, false)
    }

    func tryGetNameFromEntityNameExpression(_ node: Node) -> (Text, Bool) {
        let symbol = resolveEntityName(node, .value, true, false, .none)
        if symbol.isNone || !(isConstantVariable(symbol) || symbol.flags.has(.enumMember)) {
            return (Text.none, false)
        }
        let declaration = symbol.valueDeclaration
        if declaration.isNone {
            return (Text.none, false)
        }
        let t = tryGetTypeFromTypeNode(declaration)
        if t.exists {
            if case let (name, ok) = TSwift.tryGetNameFromType(t), ok {
                return (name, true)
            }
        }
        // We exclude binding elements because their initializers don't solely determine their types and resolving
        // full types can cause circularities (see https://github.com/microsoft/TypeScript/issues/63192).
        if hasOnlyExpressionInitializer(declaration) && !(declaration.kind == .bindingElement) && isBlockScopedNameDeclaredBeforeUse(declaration, node) {
            if case let initializer = declaration.initializer, initializer.exists {
                if case let initializerType = getTypeOfExpression(initializer), initializerType.exists {
                    return TSwift.tryGetNameFromType(initializerType)
                }
            } else if declaration.kind == .enumMember {
                return tryGetTextOfPropertyName(declaration.name)
            }
        }
        return (Text.none, false)
    }

    func getDestructuringPropertyName(_ node: Node) -> (Text, Bool) {
        let parent = node.parent
        if node.kind == .bindingElement && parent.kind == .objectBindingPattern {
            return getLiteralPropertyNameText(getBindingElementPropertyName(node))
        }
        if node.kind == .propertyAssignment || node.kind == .shorthandPropertyAssignment {
            return getLiteralPropertyNameText(node.name)
        }
        if parent.kind == .arrayLiteralExpression || parent.kind == .arrayBindingPattern {
            return (Text(number: parent.elements.nodes.index(of: node)), true)
        }
        return (Text.none, false)
    }

    func getLiteralPropertyNameText(_ name: Node) -> (Text, Bool) {
        let t = getLiteralTypeFromPropertyName(name)
        if t.flags.has(.stringLiteral | .numberLiteral) {
            return (anyToString(t.value), true)
        }
        return (Text.none, false)
    }

    func isConstantReference(_ node: Node) -> Bool {
        switch node.kind {
        case .thisKeyword:
            return true
        case .identifier:
            if !isThisInTypeQuery(node) {
                let symbol = getResolvedSymbol(node)
                return isConstantVariable(symbol) || isParameterOrMutableLocalVariable(symbol) && !isSymbolAssigned(symbol) || symbol.valueDeclaration.exists && symbol.valueDeclaration.kind == .functionExpression
            }
        case .propertyAccessExpression, .elementAccessExpression:
            // The resolvedSymbol property is initialized by checkPropertyAccess or checkElementAccess before we get here.
            if isConstantReference(node.expression) {
                let symbol = getResolvedSymbolOrNil(node)
                if symbol.exists {
                    return isReadonlySymbol(symbol)
                }
            }
        case .objectBindingPattern, .arrayBindingPattern:
            let rootDeclaration = node.parent.rootDeclaration
            if rootDeclaration.kind == .parameter || rootDeclaration.kind == .variableDeclaration && rootDeclaration.parent.kind == .catchClause {
                return !isSomeSymbolAssigned(rootDeclaration)
            }
            return rootDeclaration.kind == .variableDeclaration && isVarConstLike(rootDeclaration)
        default:
            break
        }
        return false
    }

    func containsMatchingReference(_ source: Node, _ target: Node) -> Bool {
        var source = source
        while isAccessExpression(source) {
            source = source.expression
            if isMatchingReference(source, target) {
                return true
            }
        }
        return false
    }

    func optionalChainContainsReference(_ source: Node, _ target: Node) -> Bool {
        var source = source
        while source.isOptionalChain {
            source = source.expression
            if isMatchingReference(source, target) {
                return true
            }
        }
        return false
    }

    func getReferenceCandidate(_ node: Node) -> Node {
        switch node.kind {
        case .parenthesizedExpression:
            return getReferenceCandidate(node.expression)
        case .binaryExpression:
            switch node.asBinaryExpression.operatorToken.kind {
            case .equalsToken, .barBarEqualsToken, .ampersandAmpersandEqualsToken, .questionQuestionEqualsToken:
                return getReferenceCandidate(node.asBinaryExpression.left)
            case .commaToken:
                return getReferenceCandidate(node.asBinaryExpression.right)
            default:
                break
            }
        default:
            break
        }
        return node
    }

    func getReferenceRoot(_ node: Node) -> Node {
        let parent = node.parent
        if parent.kind == .parenthesizedExpression || parent.kind == .binaryExpression && parent.asBinaryExpression.operatorToken.kind == .equalsToken && parent.asBinaryExpression.left == node || parent.kind == .binaryExpression && parent.asBinaryExpression.operatorToken.kind == .commaToken && parent.asBinaryExpression.right == node {
            return getReferenceRoot(parent)
        }
        return node
    }

    func hasMatchingArgument(_ expression: Node, _ reference: Node) -> Bool {
        for argument in expression.arguments.nodes {
            if isOrContainsMatchingReference(reference, argument) || optionalChainContainsReference(argument, reference) {
                return true
            }
        }
        if expression.expression.kind == .propertyAccessExpression && isOrContainsMatchingReference(reference, expression.expression.expression) {
            return true
        }
        return false
    }

    func isOrContainsMatchingReference(_ source: Node, _ target: Node) -> Bool {
        return isMatchingReference(source, target) || containsMatchingReference(source, target)
    }

    // Return a new type in which occurrences of the string, number and bigint primitives and placeholder template
    // literal types in typeWithPrimitives have been replaced with occurrences of compatible and more specific types
    // from typeWithLiterals. This is essentially a limited form of intersection between the two types. We avoid a
    // true intersection because it is more costly and, when applied to union types, generates a large number of
    // types we don't actually care about.
    func replacePrimitivesWithLiterals(_ typeWithPrimitives: Type, _ typeWithLiterals: Type) -> Type {
        if maybeTypeOfKind(typeWithPrimitives, .string | .templateLiteral | .number | .bigInt) && maybeTypeOfKind(typeWithLiterals, .stringLiteral | .templateLiteral | .stringMapping | .numberLiteral | .bigIntLiteral) {
            return mapType(typeWithPrimitives, { (t: Type) -> Type in
                if t.flags.has(.string) {
                    return extractTypesOfKind(typeWithLiterals, .string | .stringLiteral | .templateLiteral | .stringMapping)
                } else if isPatternLiteralType(t) && !maybeTypeOfKind(typeWithLiterals, .string | .templateLiteral | .stringMapping) {
                    return extractTypesOfKind(typeWithLiterals, .stringLiteral)
                } else if t.flags.has(.number) {
                    return extractTypesOfKind(typeWithLiterals, .number | .numberLiteral)
                } else if t.flags.has(.bigInt) {
                    return extractTypesOfKind(typeWithLiterals, .bigInt | .bigIntLiteral)
                } else {
                    return t
                }
            })
        }
        return typeWithPrimitives
    }

    func isExhaustiveSwitchStatement(_ node: Node) -> Bool {
        let links = switchStatementLinks.get(node)
        if links.exhaustiveState == .unknown {
            // Indicate resolution is in process
            links.exhaustiveState = .computing
            let isExhaustive = computeExhaustiveSwitchStatement(node)
            if links.exhaustiveState == .computing {
                links.exhaustiveState = isExhaustive ? .true : .false
            }
        } else if links.exhaustiveState == .computing {
            // Resolve circularity to false
            links.exhaustiveState = .false
        }
        return links.exhaustiveState == .true
    }

    func computeExhaustiveSwitchStatement(_ node: Node) -> Bool {
        if node.expression.kind == .typeOfExpression {
            let witnesses = getSwitchClauseTypeOfWitnesses(node)
            if witnesses.isNone {
                return false
            }
            let operandConstraint = getBaseConstraintOrType(checkExpressionCached(node.expression.expression))
            // Get the not-equal flags for all handled cases.
            let notEqualFacts = getNotEqualFactsFromTypeofSwitch(0, 0, witnesses)
            if operandConstraint.flags.has(.anyOrUnknown) {
                // We special case the top types to be exhaustive when all cases are handled.
                return TypeFacts.allTypeofNE & notEqualFacts == .allTypeofNE
            }
            // A missing not-equal flag indicates that the type wasn't handled by some case.
            return !someType(operandConstraint, { t in getTypeFacts(t, notEqualFacts) == notEqualFacts })
        }
        let t = getBaseConstraintOrType(checkExpressionCached(node.expression))
        if !isLiteralType(t) {
            return false
        }
        let switchTypes = getSwitchClauseTypes(node)
        if switchTypes.isEmpty || switchTypes.some(isNeitherUnitTypeNorNever) {
            return false
        }
        return eachTypeContainedIn(mapType(t, getRegularTypeOfLiteralType), switchTypes)
    }

    func eachTypeContainedIn(_ source: Type, _ types: Slice<Type>) -> Bool {
        if source.flags.has(.union) {
            return !source.types.some({ t in !types.contains(t) })
        }
        return types.contains(source)
    }

    // Get the type names from all cases in a switch on `typeof`. The default clause and/or duplicate type names are
    // represented as empty strings. Return nil if one or more case clause expressions are not string literals.
    func getSwitchClauseTypeOfWitnesses(_ node: Node) -> Slice<Text> {
        let links = switchStatementLinks.get(node)
        if !links.witnessesComputed {
            let clauses = node.asSwitchStatement.caseBlock.asCaseBlock.clauses.nodes
            var witnesses = Slice<Text>(zeros: clauses.count)
            for (i, clause) in clauses.enumerated() {
                if clause.kind == .caseClause {
                    if !clause.expression.isStringLiteralLike {
                        witnesses = .none
                        break
                    }
                    if case let text = clause.expression.text, !witnesses.contains(text) {
                        witnesses[i] = text
                    }
                }
            }
            links.witnesses = witnesses
            links.witnessesComputed = true
        }
        return links.witnesses
    }

    // Return the combined not-equal type facts for all cases except those between the start and end indices.
    func getNotEqualFactsFromTypeofSwitch(_ start: Int, _ end: Int, _ witnesses: Slice<Text>) -> TypeFacts {
        var facts: TypeFacts = .none
        for (i, witness) in witnesses.enumerated() {
            if (i < start || i >= end) && !witness.isEmpty {
                var (f, ok) = typeofNEFacts.lookup(witness)
                if !ok {
                    f = .typeofNEHostObject
                }
                facts |= f
            }
        }
        return facts
    }

    func getSwitchClauseTypes(_ node: Node) -> Slice<Type> {
        let links = switchStatementLinks.get(node)
        if !links.switchTypesComputed {
            let clauses = node.asSwitchStatement.caseBlock.asCaseBlock.clauses.nodes
            let types = Slice<Type>(zeros: clauses.count)
            for (i, clause) in clauses.enumerated() {
                types[i] = getTypeOfSwitchClause(clause)
            }
            links.switchTypes = types
            links.switchTypesComputed = true
        }
        return links.switchTypes
    }

    func getTypeOfSwitchClause(_ clause: Node) -> Type {
        if clause.kind == .caseClause {
            return getRegularTypeOfLiteralType(getTypeOfExpression(clause.expression))
        }
        return neverType
    }

    func getEffectsSignature(_ node: Node) -> Signature {
        let links = signatureLinks.get(node)
        var signature = links.effectsSignature
        if signature.isNone {
            // A call expression parented by an expression statement is a potential assertion. Other call
            // expressions are potential type predicate function calls. In order to avoid triggering
            // circularities in control flow analysis, we use getTypeOfDottedName when resolving the call
            // target expression of an assertion.
            var funcType: Type = .none
            if node.kind == .binaryExpression {
                let rightType = checkNonNullExpression(node.asBinaryExpression.right)
                funcType = getSymbolHasInstanceMethodOfObjectType(rightType)
            } else if node.parent.kind == .expressionStatement {
                funcType = getTypeOfDottedName(node.expression, nil)
            } else if node.expression.kind != .superKeyword {
                if node.isOptionalChain {
                    funcType = checkNonNullType(getOptionalExpressionType(checkExpression(node.expression), node.expression), node.expression)
                } else {
                    funcType = checkNonNullExpression(node.expression)
                }
            }
            var apparentType: Type = .none
            if funcType.exists {
                apparentType = getApparentType(funcType)
            }
            let signatures = getSignaturesOfType(apparentType.or(unknownType), .call)
            if signatures.count == 1 && signatures[0].typeParameters.isEmpty {
                signature = signatures[0]
            } else if signatures.some(hasTypePredicateOrNeverReturnType) {
                signature = getResolvedSignature(node, nil, .normal)
            }
            if !(signature.exists && hasTypePredicateOrNeverReturnType(signature)) {
                signature = unknownSignature
            }
            links.effectsSignature = signature
        }
        if signature == unknownSignature {
            return .none
        }
        return signature
    }

    /**
     * Get the type of the `[Symbol.hasInstance]` method of an object type.
     */
    func getSymbolHasInstanceMethodOfObjectType(_ t: Type) -> Type {
        let hasInstancePropertyName = getPropertyNameForKnownSymbolName(Text("hasInstance"))
        if allTypesAssignableToKind(t, .nonPrimitive) {
            let hasInstanceProperty = getPropertyOfType(t, hasInstancePropertyName)
            if hasInstanceProperty.exists {
                let hasInstancePropertyType = getTypeOfSymbol(hasInstanceProperty)
                if hasInstancePropertyType.exists && !getSignaturesOfType(hasInstancePropertyType, .call).isEmpty {
                    return hasInstancePropertyType
                }
            }
        }
        return .none
    }

    func getPropertyNameForKnownSymbolName(_ symbolName: Text) -> Text {
        let ctorType = getGlobalESSymbolConstructorSymbolOrNil()
        if ctorType.exists {
            let uniqueType = getTypeOfPropertyOfType(getTypeOfSymbol(ctorType), symbolName)
            if uniqueType.exists && isTypeUsableAsPropertyName(uniqueType) {
                return getPropertyNameFromType(uniqueType)
            }
        }
        return SymbolName.prefix + Text("@") + symbolName
    }

    // We require the dotted function name in an assertion expression to be comprised of identifiers
    // that reference function, method, class or value module symbols; or variable, property or
    // parameter symbols with declarations that have explicit type annotations. Such references are
    // resolvable with no possibility of triggering circularities in control flow analysis.
    @discardableResult
    func getTypeOfDottedName(_ node: Node, _ diagnostic: Diagnostic!) -> Type {
        if !node.flags.has(.inWithStatement) {
            switch node.kind {
            case .identifier:
                let symbol = getExportSymbolOfValueSymbolIfExported(getResolvedSymbol(node))
                return getExplicitTypeOfSymbol(symbol, diagnostic)
            case .thisKeyword:
                return getExplicitThisType(node)
            case .superKeyword:
                return checkSuperExpression(node)
            case .propertyAccessExpression:
                let t = getTypeOfDottedName(node.expression, diagnostic)
                if t.exists {
                    let name = node.name
                    var prop: Symbol = .none
                    if name.kind == .privateIdentifier {
                        if t.symbol.exists {
                            prop = getPropertyOfType(t, privateName(name.text, in: t.symbol))
                        }
                    } else {
                        prop = getPropertyOfType(t, name.text)
                    }
                    if prop.exists {
                        return getExplicitTypeOfSymbol(prop, diagnostic)
                    }
                }
            case .parenthesizedExpression:
                return getTypeOfDottedName(node.expression, diagnostic)
            default:
                break
            }
        }
        return .none
    }

    func getExplicitTypeOfSymbol(_ symbol: Symbol, _ diagnostic: Diagnostic!) -> Type {
        var symbol = symbol
        symbol = resolveSymbol(symbol)
        if !resolvingExplicitTypeOfSymbol.insert(symbol) {
            return .none
        }
        defer { resolvingExplicitTypeOfSymbol.remove(symbol) }
        if symbol.flags.has(.function | .method | .class | .valueModule) {
            return getTypeOfSymbol(symbol)
        }
        if symbol.flags.has(.variable | .property) {
            if symbol.checkFlags.has(.mapped) {
                let origin = mappedSymbolLinks.get(symbol).syntheticOrigin
                if origin.exists && getExplicitTypeOfSymbol(origin, diagnostic).exists {
                    return getTypeOfSymbol(symbol)
                }
            }
            let declaration = symbol.valueDeclaration
            if declaration.exists {
                if isDeclarationWithExplicitTypeAnnotation(declaration) {
                    return getTypeOfSymbol(symbol)
                }
                if declaration.kind == .variableDeclaration && declaration.parent.parent.kind == .forOfStatement {
                    let statement = declaration.parent.parent
                    let expressionType = getTypeOfDottedName(statement.expression, nil)
                    if expressionType.exists {
                        var use: IterationUse = .none
                        if statement.asForInOrOfStatement.awaitModifier.exists {
                            use = .forAwaitOf
                        } else {
                            use = .forOf
                        }
                        return checkIteratedTypeOrElementType(use, expressionType, undefinedType, .none)
                    }
                }
                if diagnostic != nil {
                    diagnostic.addRelatedInfo(createDiagnosticForNode(declaration, .x_0_needs_an_explicit_type_annotation, [.string(symbolToString(symbol))]))
                }
            }
        }
        return .none
    }

    func isDeclarationWithExplicitTypeAnnotation(_ node: Node) -> Bool {
        return (node.kind == .variableDeclaration || node.kind == .propertyDeclaration || node.kind == .propertySignature || node.kind == .parameter) && node.type.exists || isExpandoPropertyFunctionWithReturnTypeAnnotation(node)
    }

    func isExpandoPropertyFunctionWithReturnTypeAnnotation(_ node: Node) -> Bool {
        if node.kind == .binaryExpression {
            if case let expr = node.asBinaryExpression.right, expr.isFunctionLike, expr.type.exists {
                return true
            }
        }
        return false
    }

    func hasTypePredicateOrNeverReturnType(_ sig: Signature) -> Bool {
        return getTypePredicateOfSignature(sig).exists || sig.declaration.exists && getReturnTypeFromAnnotation(sig.declaration).or(unknownType).flags.has(.never)
    }

    func getExplicitThisType(_ node: Node) -> Type {
        let container = TSwift.getThisContainer(node, false, false)
        if container.isFunctionLike {
            let signature = getSignatureFromDeclaration(container)
            if signature.thisParameter.exists {
                return getExplicitTypeOfSymbol(signature.thisParameter, nil)
            }
        }
        if container.parent.exists && container.parent.isClassLike {
            let symbol = getSymbolOfDeclaration(container.parent)
            if isStatic(container) {
                return getTypeOfSymbol(symbol)
            } else {
                return getDeclaredTypeOfSymbol(symbol).thisType
            }
        }
        return .none
    }

    func getInitialType(_ node: Node) -> Type {
        switch node.kind {
        case .variableDeclaration:
            return getInitialTypeOfVariableDeclaration(node)
        case .bindingElement:
            return getInitialTypeOfBindingElement(node)
        default:
            break
        }
        fatalError("Unhandled case in getInitialType")
    }

    func getInitialTypeOfVariableDeclaration(_ node: Node) -> Type {
        if node.initializer.exists {
            return getTypeOfInitializer(node.initializer)
        }
        if node.parent.parent.kind == .forInStatement {
            return stringType
        }
        if node.parent.parent.kind == .forOfStatement {
            let t = checkRightHandSideOfForOf(node.parent.parent)
            if t.exists {
                return t
            }
        }
        return errorType
    }

    func getTypeOfInitializer(_ node: Node) -> Type {
        // Return the cached type if one is available. If the type of the variable was inferred
        // from its initializer, we'll already have cached the type. Otherwise we compute it now
        // without caching such that transient types are reflected.
        if typeNodeLinks.has(node) {
            let t = typeNodeLinks.get(node).resolvedType
            if t.exists {
                return t
            }
        }
        return getTypeOfExpression(node)
    }

    func getInitialTypeOfBindingElement(_ node: Node) -> Type {
        let pattern = node.parent
        let parentType = getInitialType(pattern.parent)
        var t: Type = .none
        if pattern.kind == .objectBindingPattern {
            t = getTypeOfDestructuredProperty(parentType, getBindingElementPropertyName(node))
        } else if !hasDotDotDotToken(node) {
            t = getTypeOfDestructuredArrayElement(parentType, pattern.elements.nodes.index(of: node))
        } else {
            t = getTypeOfDestructuredSpreadExpression(parentType)
        }
        return getTypeWithDefault(t, node.initializer)
    }

    func getAssignedType(_ node: Node) -> Type {
        let parent = node.parent
        switch parent.kind {
        case .forInStatement:
            return stringType
        case .forOfStatement:
            let t = checkRightHandSideOfForOf(parent)
            if t.exists {
                return t
            }
        case .binaryExpression:
            return getAssignedTypeOfBinaryExpression(parent)
        case .deleteExpression:
            return undefinedType
        case .arrayLiteralExpression:
            return getAssignedTypeOfArrayLiteralElement(parent, node)
        case .spreadElement:
            return getAssignedTypeOfSpreadExpression(parent)
        case .propertyAssignment:
            return getAssignedTypeOfPropertyAssignment(parent)
        case .shorthandPropertyAssignment:
            return getAssignedTypeOfShorthandPropertyAssignment(parent)
        default:
            break
        }
        return errorType
    }

    func getAssignedTypeOfBinaryExpression(_ node: Node) -> Type {
        let isDestructuringDefaultAssignment = node.parent.kind == .arrayLiteralExpression && isDestructuringAssignmentTarget(node.parent) || node.parent.kind == .propertyAssignment && isDestructuringAssignmentTarget(node.parent.parent)
        if isDestructuringDefaultAssignment {
            return getTypeWithDefault(getAssignedType(node), node.asBinaryExpression.right)
        }
        return getTypeOfExpression(node.asBinaryExpression.right)
    }

    func getAssignedTypeOfArrayLiteralElement(_ node: Node, _ element: Node) -> Type {
        return getTypeOfDestructuredArrayElement(getAssignedType(node), node.elements.nodes.index(of: element))
    }

    func getTypeOfDestructuredArrayElement(_ t: Type, _ index: Int) -> Type {
        if everyType(t, isTupleLikeType) {
            if case let elementType = getTupleElementType(t, index), elementType.exists {
                return elementType
            }
        }
        if case let elementType = checkIteratedTypeOrElementType(.destructuring, t, undefinedType, .none), elementType.exists {
            return includeUndefinedInIndexSignature(elementType)
        }
        return errorType
    }

    func includeUndefinedInIndexSignature(_ t: Type) -> Type {
        if t.isNone {
            return .none
        }
        if compilerOptions.noUncheckedIndexedAccess == .true {
            return getUnionType(.of(t, missingType))
        }
        return t
    }

    func getAssignedTypeOfSpreadExpression(_ node: Node) -> Type {
        return getTypeOfDestructuredSpreadExpression(getAssignedType(node.parent))
    }

    func getTypeOfDestructuredSpreadExpression(_ t: Type) -> Type {
        var elementType = checkIteratedTypeOrElementType(.destructuring, t, undefinedType, .none)
        if elementType.isNone {
            elementType = errorType
        }
        return createArrayType(elementType)
    }

    func getAssignedTypeOfPropertyAssignment(_ node: Node) -> Type {
        return getTypeOfDestructuredProperty(getAssignedType(node.parent), node.name)
    }

    func getTypeOfDestructuredProperty(_ t: Type, _ name: Node) -> Type {
        let nameType = getLiteralTypeFromPropertyName(name)
        if !isTypeUsableAsPropertyName(nameType) {
            return errorType
        }
        let text = getPropertyNameFromType(nameType)
        if case let propType = getTypeOfPropertyOfType(t, text), propType.exists {
            return propType
        }
        if case let indexInfo = getApplicableIndexInfoForName(t, text), indexInfo.exists {
            return includeUndefinedInIndexSignature(indexInfo.valueType)
        }
        return errorType
    }

    func getAssignedTypeOfShorthandPropertyAssignment(_ node: Node) -> Type {
        return getTypeWithDefault(getAssignedTypeOfPropertyAssignment(node), node.asShorthandPropertyAssignment.objectAssignmentInitializer)
    }

    func isDestructuringAssignmentTarget(_ parent: Node) -> Bool {
        return parent.parent.kind == .binaryExpression && parent.parent.asBinaryExpression.left == parent || parent.parent.kind == .forOfStatement && parent.parent.initializer == parent
    }

    func getTypeWithDefault(_ t: Type, _ defaultExpression: Node) -> Type {
        if defaultExpression.exists {
            return getUnionType(.of(getNonUndefinedType(t), getTypeOfExpression(defaultExpression)))
        }
        return t
    }

    // Remove those constituent types of declaredType to which no constituent type of assignedType is assignable.
    // For example, when a variable of type number | string | boolean is assigned a value of type number | boolean,
    // we remove type string.
    func getAssignmentReducedType(_ declaredType: Type, _ assignedType: Type) -> Type {
        if declaredType == assignedType {
            return declaredType
        }
        if assignedType.flags.has(.never) {
            return assignedType
        }
        let key = AssignmentReducedKey(id1: declaredType.id, id2: assignedType.id)
        var result = assignmentReducedTypes[key]
        if result.isNone {
            result = getAssignmentReducedTypeWorker(declaredType, assignedType)
            assignmentReducedTypes[key] = result
        }
        return result
    }

    func getAssignmentReducedTypeWorker(_ declaredType: Type, _ assignedType: Type) -> Type {
        let filteredType = filterType(declaredType, { t in typeMaybeAssignableTo(assignedType, t) })
        // Ensure that we narrow to fresh types if the assignment is a fresh boolean literal type.
        var reducedType = filteredType
        if assignedType.flags.has(.booleanLiteral) && isFreshLiteralType(assignedType) {
            reducedType = mapType(filteredType, getFreshTypeOfLiteralType)
        }
        // Our crude heuristic produces an invalid result in some cases: see GH#26130.
        // For now, when that happens, we give up and don't narrow at all.  (This also
        // means we'll never narrow for erroneous assignments where the assigned type
        // is not assignable to the declared type.)
        if isTypeAssignableTo(assignedType, reducedType) {
            return reducedType
        }
        return declaredType
    }

    func typeMaybeAssignableTo(_ source: Type, _ target: Type) -> Bool {
        if !source.flags.has(.union) {
            return isTypeAssignableTo(source, target)
        }
        // Quick exit when source union contains the target type
        if containsType(source.types, target) {
            return true
        }
        // Otherwise, check if any constituent type of the source union is assignable to the target type
        for t in source.types {
            if isTypeAssignableTo(t, target) {
                return true
            }
        }
        return false
    }

    func getTypePredicateArgument(_ predicate: TypePredicate, _ callExpression: Node) -> Node {
        if predicate.kind == .identifier || predicate.kind == .assertsIdentifier {
            let arguments = callExpression.arguments.nodes
            if predicate.parameterIndex >= 0 && predicate.parameterIndex < arguments.count {
                return arguments[predicate.parameterIndex]
            }
        } else {
            let invokedExpression = callExpression.expression.skippingParentheses
            if isAccessExpression(invokedExpression) {
                return invokedExpression.expression.skippingParentheses
            }
        }
        return .none
    }

    func getFlowTypeInConstructor(_ symbol: Symbol, _ constructor: Node) -> Type {
        var accessName: Node = .none
        if symbol.name.hasPrefix(SymbolName.prefix + Text("#")) {
            accessName = factory.makePrivateIdentifier(text: symbol.name.dropFirst(symbol.name.index(of: Text("@")) + 1))
        } else {
            accessName = factory.makeIdentifier(text: symbol.name)
        }
        let reference = factory.makePropertyAccessExpression(expression: factory.makeKeywordExpression(.thisKeyword), questionDotToken: .none, name: accessName)
        reference.expression.parent = reference
        reference.parent = constructor
        reference.flowNodeData.flowNode = constructor.asConstructorDeclaration.returnFlowNode
        let flowType = getFlowTypeOfProperty(reference, symbol)
        if noImplicitAny && (flowType == autoType || flowType == autoArrayType) {
            error(symbol.valueDeclaration, .member_0_implicitly_has_an_1_type, [.string(symbolToString(symbol)), .string(typeToString(flowType))])
        }
        // We don't infer a type if assignments are only null or undefined.
        if everyType(flowType, isNullableType) {
            return .none
        }
        return convertAutoToAny(flowType)
    }

    func getFlowTypeInStaticBlocks(_ symbol: Symbol, _ staticBlocks: Slice<Node>) -> Type {
        var accessName: Node = .none
        if symbol.name.hasPrefix(SymbolName.prefix + Text("#")) {
            accessName = factory.makePrivateIdentifier(text: symbol.name.dropFirst(symbol.name.index(of: Text("@")) + 1))
        } else {
            accessName = factory.makeIdentifier(text: symbol.name)
        }
        for staticBlock in staticBlocks {
            let reference = factory.makePropertyAccessExpression(expression: factory.makeKeywordExpression(.thisKeyword), questionDotToken: .none, name: accessName)
            reference.expression.parent = reference
            reference.parent = staticBlock
            reference.flowNodeData.flowNode = staticBlock.asClassStaticBlockDeclaration.returnFlowNode
            let flowType = getFlowTypeOfProperty(reference, symbol)
            if noImplicitAny && (flowType == autoType || flowType == autoArrayType) {
                error(symbol.valueDeclaration, .member_0_implicitly_has_an_1_type, [.string(symbolToString(symbol)), .string(typeToString(flowType))])
            }
            // We don't infer a type if assignments are only null or undefined.
            if everyType(flowType, isNullableType) {
                continue
            }
            return convertAutoToAny(flowType)
        }
        return .none
    }

    func isReachableFlowNode(_ flow: FlowNode) -> Bool {
        let f: FlowState! = getFlowState()
        let result = isReachableFlowNodeWorker(f, flow, false)
        putFlowState(f)
        lastFlowNode = flow
        lastFlowNodeReachable = result
        return result
    }

    func isReachableFlowNodeWorker(_ f: FlowState!, _ flow: FlowNode, _ noCacheCheck: Bool) -> Bool {
        var flow = flow
        var noCacheCheck = noCacheCheck
        while true {
            if flow == lastFlowNode {
                return lastFlowNodeReachable
            }
            let flags = flow.flags
            if flags.has(.shared) {
                if !noCacheCheck && f.reduceLabels.isEmpty {
                    if case let (reachable, ok) = flowNodeReachable.lookup(flow), ok {
                        return reachable
                    }
                    let reachable = isReachableFlowNodeWorker(f, flow, true)
                    flowNodeReachable[flow] = reachable
                    return reachable
                }
                noCacheCheck = false
            }
            if flags.has(.assignment | .condition | .arrayMutation) {
                flow = flow.antecedent
            } else if flags.has(.call) {
                if case let signature = getEffectsSignature(flow.node), signature.exists {
                    if case let predicate = getTypePredicateOfSignature(signature), predicate.exists, predicate.kind == .assertsIdentifier, predicate.type.isNone {
                        if case let arguments = flow.node.arguments.nodes, predicate.parameterIndex >= 0, predicate.parameterIndex < arguments.count, isFalseExpression(arguments[predicate.parameterIndex]) {
                            return false
                        }
                    }
                    if getReturnTypeOfSignature(signature).flags.has(.never) {
                        return false
                    }
                }
                flow = flow.antecedent
            } else if flags.has(.branchLabel) {
                // A branching point is reachable if any branch is reachable.
                var list = getBranchLabelAntecedents(flow, f.reduceLabels)
                while list.exists {
                    if isReachableFlowNodeWorker(f, list.flow, false) {
                        return true
                    }
                    list = list.next
                }
                return false
            } else if flags.has(.loopLabel) {
                if flow.antecedents.isNone {
                    return false
                }
                // A loop is reachable if the control flow path that leads to the top is reachable.
                flow = flow.antecedents.flow
            } else if flags.has(.switchClause) {
                // The control flow path representing an unmatched value in a switch statement with
                // no default clause is unreachable if the switch statement is exhaustive.
                let data = flow.node.asFlowSwitchClauseData
                if data.clauses.lowerBound == data.clauses.upperBound && isExhaustiveSwitchStatement(data.node) {
                    return false
                }
                flow = flow.antecedent
            } else if flags.has(.reduceLabel) {
                // Cache is unreliable once we start adjusting labels
                lastFlowNode = .none
                f.reduceLabels.append(flow.node.asFlowReduceLabelData)
                let result = isReachableFlowNodeWorker(f, flow.antecedent, false)
                f.reduceLabels = f.reduceLabels.prefix(f.reduceLabels.count - 1)
                return result
            } else {
                return !flags.has(.unreachable)
            }
        }
    }

    func isFalseExpression(_ expr: Node) -> Bool {
        let node = expr.skippingParentheses
        if node.kind == .falseKeyword {
            return true
        }
        if node.kind == .binaryExpression {
            let binary = node.asBinaryExpression
            return binary.operatorToken.kind == .ampersandAmpersandToken && (isFalseExpression(binary.left) || isFalseExpression(binary.right)) || binary.operatorToken.kind == .barBarToken && isFalseExpression(binary.left) && isFalseExpression(binary.right)
        }
        return false
    }

    // Return true if the given flow node is preceded by a 'super(...)' call in every possible code path
    // leading to the node.
    func isPostSuperFlowNode(_ flow: FlowNode, _ noCacheCheck: Bool) -> Bool {
        let f: FlowState! = getFlowState()
        let result = isPostSuperFlowNodeWorker(f, flow, noCacheCheck)
        putFlowState(f)
        return result
    }

    func isPostSuperFlowNodeWorker(_ f: FlowState!, _ flow: FlowNode, _ noCacheCheck: Bool) -> Bool {
        var flow = flow
        var noCacheCheck = noCacheCheck
        while true {
            let flags = flow.flags
            if flags.has(.shared) {
                if !noCacheCheck {
                    if case let (postSuper, ok) = flowNodePostSuper.lookup(flow), ok {
                        return postSuper
                    }
                    let postSuper = isPostSuperFlowNodeWorker(f, flow, true)
                    flowNodePostSuper[flow] = postSuper
                    return postSuper
                }
                noCacheCheck = false
            }
            if flags.has(.assignment | .condition | .arrayMutation | .switchClause) {
                flow = flow.antecedent
            } else if flags.has(.call) {
                if flow.node.expression.kind == .superKeyword {
                    return true
                }
                flow = flow.antecedent
            } else if flags.has(.branchLabel) {
                var list = getBranchLabelAntecedents(flow, f.reduceLabels)
                while list.exists {
                    if !isPostSuperFlowNodeWorker(f, list.flow, false) {
                        return false
                    }
                    list = list.next
                }
                return true
            } else if flags.has(.loopLabel) {
                // A loop is post-super if the control flow path that leads to the top is post-super.
                flow = flow.antecedents.flow
            } else if flags.has(.reduceLabel) {
                f.reduceLabels.append(flow.node.asFlowReduceLabelData)
                let result = isPostSuperFlowNodeWorker(f, flow.antecedent, false)
                f.reduceLabels = f.reduceLabels.prefix(f.reduceLabels.count - 1)
                return result
            } else {
                // Unreachable nodes are considered post-super to silence errors
                return flags.has(.unreachable)
            }
        }
    }

    // Check if a parameter, catch variable, or mutable local variable is definitely assigned anywhere
    func isSymbolAssignedDefinitely(_ symbol: Symbol) -> Bool {
        ensureAssignmentsMarked(symbol)
        return markedAssignmentSymbolLinks.get(symbol).hasDefiniteAssignment
    }

    // Check if a parameter, catch variable, or mutable local variable is assigned anywhere
    func isSymbolAssigned(_ symbol: Symbol) -> Bool {
        ensureAssignmentsMarked(symbol)
        return markedAssignmentSymbolLinks.get(symbol).lastAssignmentPos != 0
    }

    // Return true if there are no assignments to the given symbol or if the given location
    // is past the last assignment to the symbol.
    func isPastLastAssignment(_ symbol: Symbol, _ location: Node) -> Bool {
        ensureAssignmentsMarked(symbol)
        let lastAssignmentPos = markedAssignmentSymbolLinks.get(symbol).lastAssignmentPos
        return lastAssignmentPos == 0 || location.exists && lastAssignmentPos < location.pos
    }

    func ensureAssignmentsMarked(_ symbol: Symbol) {
        let parent = findAncestor(symbol.valueDeclaration, isFunctionOrSourceFile)
        if parent.isNone {
            return
        }
        let links = nodeLinks.get(parent)
        if !links.flags.has(.assignmentsMarked) {
            links.flags |= .assignmentsMarked
            if !hasParentWithAssignmentsMarked(parent) {
                markNodeAssignments(parent)
            }
        }
    }

    func hasParentWithAssignmentsMarked(_ node: Node) -> Bool {
        return findAncestor(node.parent, { node in isFunctionOrSourceFile(node) && nodeLinks.get(node).flags.has(.assignmentsMarked) }).exists
    }

    // For all assignments within the given root node, record the last assignment source position for all
    // referenced parameters and mutable local variables. When assignments occur in nested functions  or
    // references occur in export specifiers, record math.MaxInt32 as the assignment position. When
    // assignments occur in compound statements, record the ending source position of the compound statement
    // as the assignment position (this is more conservative than full control flow analysis, but requires
    // only a single walk over the AST).
    func markNodeAssignmentsWorker(_ node: Node) -> Bool {
        switch node.kind {
        case .identifier:
            let assignmentKind = getAssignmentTargetKind(node)
            if assignmentKind != .none {
                let symbol = getResolvedSymbol(node)
                if isParameterOrMutableLocalVariable(symbol) {
                    let links = markedAssignmentSymbolLinks.get(symbol)
                    if case let pos = links.lastAssignmentPos, pos == 0 || pos != Int(Int32.max) {
                        let referencingFunction = findAncestor(node, isFunctionOrSourceFile)
                        let declaringFunction = findAncestor(symbol.valueDeclaration, isFunctionOrSourceFile)
                        if referencingFunction == declaringFunction {
                            links.lastAssignmentPos = extendAssignmentPosition(node, symbol.valueDeclaration)
                        } else {
                            links.lastAssignmentPos = Int(Int32.max)
                        }
                    }
                    if assignmentKind == .definite {
                        links.hasDefiniteAssignment = true
                    }
                }
            }
            return false
        case .exportSpecifier:
            let exportDeclaration = node.asExportSpecifier.parent.parent.asExportDeclaration
            let name = node.propertyNameOrName
            if !node.isTypeOnly && !exportDeclaration.isTypeOnly && exportDeclaration.moduleSpecifier.isNone && !(name.kind == .stringLiteral) {
                let symbol = resolveEntityName(name, .value, true, true, .none)
                if symbol.exists && isParameterOrMutableLocalVariable(symbol) {
                    let links = markedAssignmentSymbolLinks.get(symbol)
                    links.lastAssignmentPos = Int(Int32.max)
                }
            }
            return false
        case .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .enumDeclaration:
            return false
        default:
            break
        }
        if isTypeNode(node) {
            return false
        }
        return node.forEachChild(markNodeAssignments)
    }

    // Extend the position of the given assignment target node to the end of any intervening variable statement,
    // expression statement, compound statement, or class declaration occurring between the node and the given
    // declaration node.
    func extendAssignmentPosition(_ node: Node, _ declaration: Node) -> Int {
        var node = node
        var pos = node.pos
        while node.exists && node.pos > declaration.pos {
            switch node.kind {
            case .variableStatement, .expressionStatement, .ifStatement, .doStatement, .whileStatement, .forStatement, .forInStatement, .forOfStatement, .withStatement, .switchStatement, .tryStatement, .classDeclaration:
                pos = node.end
            default:
                break
            }
            node = node.parent
        }
        return pos
    }
}
