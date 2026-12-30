extension PseudoChecker {
    func getReturnTypeOfSignature(_ signatureNode: Node) -> PseudoType {
        switch signatureNode.kind {
        case .getAccessor:
            return getTypeOfAccessor(signatureNode)
        case .methodDeclaration, .functionDeclaration, .constructor, .methodSignature, .callSignature, .constructSignature, .setAccessor, .indexSignature, .functionType, .constructorType, .functionExpression, .arrowFunction, .jsDocSignature:
            return createReturnFromSignature(signatureNode)
        default:
            fatalError("Cannot infer a type from a \(signatureNode.kind)")
        }
    }

    func getTypeOfAccessor(_ accessor: Node) -> PseudoType {
        return typeFromAccessor(accessor)
    }

    func getTypeOfExpression(_ node: Node) -> PseudoType {
        return typeFromExpression(node)
    }

    func getTypeOfDeclaration(_ node: Node) -> PseudoType {
        switch node.kind {
        case .parameter:
            return typeFromParameter(node.asParameterDeclaration)
        case .variableDeclaration:
            return typeFromVariable(node.asVariableDeclaration)
        case .propertySignature, .propertyDeclaration, .jsDocPropertyTag:
            return typeFromProperty(node)
        case .bindingElement:
            return PseudoTypeNoResult(node)
        case .exportAssignment:
            return typeFromExpression(node.asExportAssignment.expression)
        case .propertyAccessExpression, .elementAccessExpression, .binaryExpression:
            return typeFromExpandoProperty(node)
        case .propertyAssignment, .shorthandPropertyAssignment:
            return typeFromPropertyAssignment(node)
        case .callExpression:
            switch getAssignmentDeclarationKind(node) {
            // TODO: How much of the checker's getTypeFromPropertyDescriptor is worth trying to emulate over ASTs?
            case .definePropertyValue:
                do {
                    // !!!
                }
            case .definePropertyExports:
                do {
                    // !!!
                }
            default:
                break
            }
            return PseudoTypeNoResult(node)
        default:
            fatalError("Cannot infer a type from a \(node.kind)")
        }
    }

    func typeFromPropertyAssignment(_ node: Node) -> PseudoType {
        let annotation = node.type
        if annotation.exists {
            return PseudoTypeDirect(annotation)
        }
        if node.kind == .propertyAssignment {
            let initial = node.initializer
            if initial.exists {
                let expr: PseudoType = typeFromExpression(initial)
                if expr != nil && (expr.kind != .inferred || !expr.asPseudoTypeInferred().errorNodes.isEmpty) {
                    return expr
                }
                // fallback to NoResult if PseudoTypeKindInferred without error nodes
            }
        }
        return PseudoTypeNoResult(node)
    }

    // This is _not_ redundant with the reparser; see how expandoFunctionSymbolProperty.ts and similar behaves
    func typeFromExpandoProperty(_ node: Node) -> PseudoType {
        let declaredType = node.type
        if declaredType.exists {
            return PseudoTypeDirect(declaredType)
        }
        // While `node` is an expression, as an expando, it should also always be a
        // declaration with a `.Symbol()` which requires declaration fallback handling
        return PseudoTypeNoResult(node)
    }

    func typeFromProperty(_ node: Node) -> PseudoType {
        let t = node.type
        if t.exists {
            return PseudoTypeDirect(t)
        }
        if node.kind == .propertyDeclaration {
            let initial = node.initializer
            if initial.exists && !isContextuallyTyped(node) {
                // explicit fail on readonly template literals to allow for literal freshness in the future
                if hasModifier(node, .readonly) && initial.kind == .templateExpression {
                    return PseudoTypeNoResult(node)
                }
                let expr: PseudoType = typeFromExpression(initial)
                if expr != nil && (expr.kind != .inferred || !expr.asPseudoTypeInferred().errorNodes.isEmpty) {
                    if expr.kind != .direct && node.asPropertyDeclaration.postfixToken.exists && node.asPropertyDeclaration.postfixToken.kind == .questionToken {
                        // type comes from the initializer expression on a property with a `?` - add `| undefined` to the type
                        return addUndefinedIfDefinitelyRequired(expr)
                    }
                    return expr
                }
                // fallback to NoResult if PseudoTypeKindInferred without error nodes
            }
        }
        return PseudoTypeNoResult(node)
    }

    func typeFromVariable(_ declaration: VariableDeclaration) -> PseudoType {
        let t = declaration.type
        if t.exists {
            return PseudoTypeDirect(t)
        }
        let initial = declaration.initializer
        if initial.exists && declaration.symbol.exists && (declaration.symbol.declarationList.count == 1 || declaration.symbol.declarationList.countWhere({ $0.kind == .variableDeclaration }) == 1) {
            if !isContextuallyTyped(declaration.node) {
                // TODO: Strada forces an inference fallback on `const` variables with template expression initializers, to leave space for template literal freshness in the future
                if isVarConst(declaration.node) && initial.kind == .templateExpression {
                    return PseudoTypeNoResult(declaration.node)
                }
                let expr: PseudoType = typeFromExpression(initial)
                if expr != nil && (expr.kind != .inferred || !expr.asPseudoTypeInferred().errorNodes.isEmpty) {
                    return expr
                }
                // fallback to NoResult if PseudoTypeKindInferred without error nodes
            }
        }
        return PseudoTypeNoResult(declaration.node)
    }

    func typeFromAccessor(_ accessor: Node) -> PseudoType {
        let accessorDeclarations = getAllAccessorDeclarationsForDeclaration(accessor, accessor.declarationData.symbol.declarationList)
        let accessorType = getTypeAnnotationFromAllAccessorDeclarations(accessor, accessorDeclarations)
        if accessorType.exists && !(accessorType.kind == .typePredicate) {
            return PseudoTypeDirect(accessorType)
        }
        if accessorDeclarations.getAccessor.exists {
            var res: PseudoType = createReturnFromSignature(accessorDeclarations.getAccessor.node)
            if res.kind == .inferred && res.asPseudoTypeInferred().errorNodes.isEmpty {
                var errorNodes = Slice<Node>.of(accessorDeclarations.getAccessor.node)
                if accessorDeclarations.setAccessor.exists {
                    errorNodes.append(accessorDeclarations.setAccessor.node)
                }
                res = PseudoTypeInferred(res.asPseudoTypeInferred().expression, res.asPseudoTypeInferred().isSignatureReturn, errorNodes)  // Move error up to the accessor
            }
            return res
        }
        return PseudoTypeNoResult(accessor)
    }

    func getTypeAnnotationFromAllAccessorDeclarations(_ node: Node, _ accessors: AllAccessorDeclarations) -> Node {
        var accessorType = getTypeAnnotationFromAccessor(node)
        if accessorType.isNone && node != accessors.firstAccessor {
            accessorType = getTypeAnnotationFromAccessor(accessors.firstAccessor)
        }
        if accessorType.isNone && accessors.secondAccessor.exists && node != accessors.secondAccessor {
            accessorType = getTypeAnnotationFromAccessor(accessors.secondAccessor)
        }
        return accessorType
    }

    func getTypeAnnotationFromAccessor(_ node: Node) -> Node {
        if node.isNone {
            return .none
        }
        // !!! TODO: support ripping return type off of .FullSignature
        if node.kind == .getAccessor {
            return node.asGetAccessorDeclaration.type
        }
        let set = node.asSetAccessorDeclaration
        if set.parameters.isNone || set.parameters.nodes.count < 1 {
            return .none
        }
        let p = set.parameters.nodes[0]
        if !(p.kind == .parameter) {
            return .none
        }
        return p.asParameterDeclaration.type
    }

    // does not return `nil`, returns a `NoResult` pseudotype instead
    func createReturnFromSignature(_ fn: Node) -> PseudoType {
        if fn.isFunctionLike {
            let d = fn.functionLikeData
            // !!! TODO: support ripping return type off of .FullSignature
            let r = d.type
            if r.exists {
                return PseudoTypeDirect(r)
            }
        }
        if isValueSignatureDeclaration(fn) {
            return typeFromSingleReturnExpression(fn)
        }
        return PseudoTypeNoResult(fn)
    }

    func typeFromSingleReturnExpression(_ fn: Node) -> PseudoType {
        var candidateExpr: Node = .none
        if fn.exists && !fn.body.isMissing {
            let flags = getFunctionFlags(fn)
            if flags.has(.asyncGenerator) {
                return PseudoTypeInferred(fn, true)
            }
            let body = fn.body
            if body.kind == .block {
                forEachReturnStatement(body, { (stmt: Node) -> Bool in
                    if stmt.parent != body {
                        candidateExpr = .none
                        return true
                    }
                    if candidateExpr.isNone {
                        candidateExpr = stmt.asReturnStatement.expression
                    } else {
                        candidateExpr = .none
                        return true
                    }
                    return false
                })
            } else {
                candidateExpr = body
            }
        }
        if candidateExpr.exists {
            if isContextuallyTyped(candidateExpr) {
                var t: Node = .none
                if candidateExpr.kind == .typeAssertionExpression {
                    t = candidateExpr.asTypeAssertion.type
                } else if candidateExpr.kind == .asExpression {
                    t = candidateExpr.asAsExpression.type
                }
                if t.exists && !isConstTypeReference(t) {
                    return PseudoTypeDirect(t)
                }
            } else {
                return typeFromExpression(candidateExpr)
            }
        }
        return PseudoTypeInferred(fn, true)
    }

    // This is basically `checkExpression` for pseudotypes
    func typeFromExpression(_ node: Node) -> PseudoType {
        switch node.kind {
        case .omittedExpression:
            return pseudoTypeUndefined
        case .parenthesizedExpression:
            // assertions transformed on reparse, just unwrap
            return typeFromExpression(node.asParenthesizedExpression.expression)
        case .identifier:
            // !!! TODO: in strada, this uses symbol information to ensure `node` refers to the global `undefined` symbol instead
            // we should probably import `resolveName` and use it here to check for the same; but we have to setup some barebones pseudoglobals for that to work!
            if node.asIdentifier.text == "undefined" {
                return pseudoTypeUndefined
            }
        case .nullKeyword:
            return pseudoTypeNull
        case .arrowFunction, .functionExpression:
            return typeFromFunctionLikeExpression(node)
        case .typeAssertionExpression:
            return typeFromTypeAssertion(node.asTypeAssertion.expression, node.asTypeAssertion.type)
        case .asExpression:
            return typeFromTypeAssertion(node.asAsExpression.expression, node.asAsExpression.type)
        case .prefixUnaryExpression:
            if isPrimitiveLiteralValue(node, true) {
                return typeFromPrimitiveLiteralPrefix(node.asPrefixUnaryExpression)
            }
        case .arrayLiteralExpression:
            return typeFromArrayLiteral(node.asArrayLiteralExpression)
        case .objectLiteralExpression:
            return typeFromObjectLiteral(node.asObjectLiteralExpression)
        case .classExpression:
            return PseudoTypeInferred(node, false, .of(node))
        case .templateExpression:
            // templateLitWithHoles as const, not supported
            if isInConstContext(node) {
                return PseudoTypeInferred(node, false)
            }
            return PseudoTypeMaybeConstLocation(node, PseudoTypeInferred(node, false), pseudoTypeString)
        case .numericLiteral:
            return PseudoTypeMaybeConstLocation(node, PseudoTypeLiteral(.numericLiteral, node), pseudoTypeNumber)
        case .noSubstitutionTemplateLiteral:
            return PseudoTypeMaybeConstLocation(node, PseudoTypeLiteral(.stringLiteral, node), pseudoTypeString)
        case .stringLiteral:
            return PseudoTypeMaybeConstLocation(node, PseudoTypeLiteral(.stringLiteral, node), pseudoTypeString)
        case .bigIntLiteral:
            return PseudoTypeMaybeConstLocation(node, PseudoTypeLiteral(.bigIntLiteral, node), pseudoTypeBigInt)
        case .trueKeyword:
            return PseudoTypeMaybeConstLocation(node, pseudoTypeTrue, pseudoTypeBoolean)
        case .falseKeyword:
            return PseudoTypeMaybeConstLocation(node, pseudoTypeFalse, pseudoTypeBoolean)
        default:
            break
        }
        return PseudoTypeInferred(node, false)
    }

    func typeFromObjectLiteral(_ node: ObjectLiteralExpression) -> PseudoType {
        if case let errorNodes = canGetTypeFromObjectLiteral(node), errorNodes.exists {
            return PseudoTypeInferred(node.node, false, errorNodes)
        }
        // we are in a const context producing an object literal type, there are no shorthand or spread assignments
        if node.properties.isNone || node.properties.nodes.isEmpty {
            return PseudoTypeObjectLiteral(.none)
        }
        var results = [PseudoObjectElement]()
        for e in node.properties.nodes {
            switch e.kind {
            case .methodDeclaration:
                let optional = e.asMethodDeclaration.postfixToken.exists && e.asMethodDeclaration.postfixToken.kind == .questionToken
                if e.functionLikeData.fullSignature.exists {
                    results.append(PseudoObjectElement(.propertyAssignment, name: e.name, optional: optional, result: PseudoTypeDirect(e.functionLikeData.fullSignature)))
                } else {
                    results.append(PseudoObjectElement(.method, name: e.name, optional: optional, signature: e, typeParameters: cloneTypeParameters(e.asMethodDeclaration.typeParameters), parameters: cloneParameters(e.parameters), result: createReturnFromSignature(e)))
                }
            case .propertyAssignment:
                results.append(PseudoObjectElement(.propertyAssignment, name: e.name, optional: e.asPropertyAssignment.postfixToken.kind == .questionToken, result: typeFromExpression(e.initializer)))
            case .setAccessor, .getAccessor:
                let member = getAccessorMember(e, e.name)
                if let member { results.append(member) }
            default:
                break
            }
        }
        return PseudoTypeObjectLiteral(results)
    }

    // roughly analogous to typeFromObjectLiteralAccessor in strada
    func getAccessorMember(_ accessor: Node, _ name: Node) -> PseudoObjectElement? {
        let allAccessors = getAllAccessorDeclarationsForDeclaration(accessor, accessor.symbol.declarationList)  // TODO: node preservation for late-bound accessor pairs?
        // TODO: handle pseudo-annotations from get accessor return positions?
        if allAccessors.getAccessor.exists && allAccessors.getAccessor.type.exists && allAccessors.setAccessor.exists && !allAccessors.setAccessor.parameters.nodes.isEmpty && allAccessors.setAccessor.parameters.nodes[0].asParameterDeclaration.type.exists {
            // We have possible types for both accessors, we can't know if they are the same type so we keep both accessors
            if accessor.kind == .getAccessor {
                return PseudoObjectElement(.getAccessor, name: name, optional: false, signature: accessor, result: typeFromAccessor(accessor))
            } else {
                return PseudoObjectElement(.setAccessor, name: name, optional: false, signature: accessor, parameters: cloneParameters(accessor.asSetAccessorDeclaration.parameters))
            }
        }
        if accessor == allAccessors.firstAccessor {
            // only one annotated accessor; output a property - `readonly` for a single `get` accessor
            let accessorType: PseudoType = typeFromAccessor(accessor)
            let readonly = accessor.kind == .getAccessor && allAccessors.secondAccessor.isNone
            return PseudoObjectElement(.propertyAssignment, name: name, optional: false, result: accessorType, readonly: readonly)
        }
        return nil
    }

    // canGetTypeFromObjectLiteral checks whether an object literal can be typed by the pseudochecker.
    // Returns nil if the object can be typed, or a slice of error nodes (shorthand/spread properties,
    // non-literal computed names) that prevent typing.
    func canGetTypeFromObjectLiteral(_ node: ObjectLiteralExpression) -> Slice<Node> {
        if node.properties.isNone || node.properties.nodes.isEmpty {
            return .none  // empty object, ok
        }
        var errorNodes: Slice<Node> = .none
        for e in node.properties.nodes {
            if e.flags.has(.thisNodeHasError) {
                errorNodes.append(e)
                continue
            }
            if e.kind == .shorthandPropertyAssignment || e.kind == .spreadAssignment {
                errorNodes.append(e)
                continue
            }
            if e.name.flags.has(.thisNodeHasError) {
                errorNodes.append(e.name)
                continue
            }
            if e.name.kind == .privateIdentifier {
                errorNodes.append(e)
                continue
            }
            if e.name.kind == .computedPropertyName {
                let expression = e.name.expression
                if !isPrimitiveLiteralValue(expression, false) {
                    errorNodes.append(e.name)
                }
            }
        }
        return errorNodes
    }

    func typeFromArrayLiteral(_ node: ArrayLiteralExpression) -> PseudoType {
        if case let errorNodes = canGetTypeFromArrayLiteral(node), errorNodes.exists {
            return PseudoTypeInferred(node.node, false, errorNodes)
        }
        if isInConstContext(node.node) && isContextuallyTyped(node.node) {
            return PseudoTypeInferred(node.node, false)  // expr in an as const cast with a contextual type has variable readonly state, bail
        }
        // we are in a const context producing a tuple type, there are no spread elements
        var results = [PseudoType]()
        for e in node.elements.nodes {
            results.append(typeFromExpression(e))
        }
        return PseudoTypeTuple(results)
    }

    // canGetTypeFromArrayLiteral checks whether an array literal can be typed by the pseudochecker.
    // Returns nil if the array can be typed, or a slice of error nodes that prevent typing.
    // For non-const arrays, the error node is the array expression itself.
    // For const arrays with spreads, the error node is the spread element.
    func canGetTypeFromArrayLiteral(_ node: ArrayLiteralExpression) -> Slice<Node> {
        if !isInConstContext(node.node) {
            return .of(node.node)
        }
        for e in node.elements.nodes {
            if e.kind == .spreadElement {
                return .of(e)
            }
        }
        return .none
    }

    func typeFromPrimitiveLiteralPrefix(_ node: PrefixUnaryExpression) -> PseudoType {
        var expr = node.node
        if node.operatorKind == .plusToken {
            expr = node.operand
        }
        let inner = node.operand
        if inner.kind == .bigIntLiteral {
            return PseudoTypeMaybeConstLocation(node.node, PseudoTypeLiteral(.bigIntLiteral, expr), pseudoTypeBigInt)
        }
        if inner.kind == .numericLiteral {
            return PseudoTypeMaybeConstLocation(node.node, PseudoTypeLiteral(.numericLiteral, expr), pseudoTypeNumber)
        }
        fatalError("Cannot infer a type from a \(inner.kind)")
    }

    func typeFromTypeAssertion(_ expression: Node, _ typeNode: Node) -> PseudoType {
        if isConstTypeReference(typeNode) {
            return typeFromExpression(expression)
        }
        return PseudoTypeDirect(typeNode)
    }

    func typeFromFunctionLikeExpression(_ node: Node) -> PseudoType {
        if node.functionLikeData.fullSignature.exists {
            return PseudoTypeDirect(node.functionLikeData.fullSignature)
        }
        let returnType: PseudoType = createReturnFromSignature(node)
        let typeParameters = cloneTypeParameters(node.functionLikeData.typeParameters)
        let parameters = cloneParameters(node.functionLikeData.parameters)
        return PseudoTypeSingleCallSignature(node, parameters, typeParameters, returnType)
    }

    func cloneTypeParameters(_ nodes: NodeList) -> Slice<Node> {
        if nodes.isNone {
            return .none
        }
        if nodes.nodes.isEmpty {
            return .none
        }
        var result = Slice<Node>(capacity: nodes.nodes.count)
        for e in nodes.nodes {
            result.append(e)
        }
        return result
    }

    func typeFromParameter(_ node: ParameterDeclaration) -> PseudoType {
        let parent = node.parent
        if parent.kind == .setAccessor {
            return getTypeOfAccessor(parent)
        }
        // Fast path: no initializer means we never need parameter position info.
        if node.initializer.isNone {
            if node.type.exists {
                return PseudoTypeDirect(node.type)
            }
            return PseudoTypeNoResult(node.node)
        }
        let p = parent.parameters.nodes
        let selfIdx = p.index(of: node.node)
        let lastRequired = lastRequiredParamIndex(p)
        return typeFromParameterWorker(node, selfIdx, lastRequired)
    }

    func typeFromParameterWorker(_ node: ParameterDeclaration, _ selfIdx: Int, _ lastRequired: Int) -> PseudoType {
        let parent = node.parent
        if parent.kind == .setAccessor {
            return getTypeOfAccessor(parent)
        }
        let hasRequiredAfter = selfIdx < lastRequired - 1
        let declaredType = node.type
        if declaredType.exists {
            let result: PseudoType = PseudoTypeDirect(declaredType)
            // When the parameter has an initializer and strict null checks are enabled,
            // check if `| undefined` needs to be added because there are required parameters after this one.
            // This mirrors the checker's getTypeOfParameter which adds optionality for initialized parameters.
            if strictNullChecks && node.initializer.exists && hasRequiredAfter {
                return addUndefinedIfDefinitelyRequired(result)
            }
            return result
        }
        if node.initializer.exists && node.name.kind == .identifier && !isContextuallyTyped(node.node) {
            var expr: PseudoType = typeFromExpression(node.initializer)
            if expr != nil && (expr.kind == .inferred && expr.asPseudoTypeInferred().errorNodes.isEmpty) {
                expr = PseudoTypeInferred(expr.asPseudoTypeInferred().expression, false, .of(node.node))  // Move error up to the parameter
            }
            if !strictNullChecks {
                return expr
            }
            if !hasRequiredAfter {
                return expr
            }
            // if there is a non-optional parameter after this one, a `| undefined` will need to explicitly be emitted on this parameter, if it's not already there
            return addUndefinedIfDefinitelyRequired(expr)
        }
        // TODO: In strada, the ID checker doesn't infer a parameter type from binding pattern names, but the real checker _does_!
        // This means ID won't let you write, say, `({elem}) => false` without an annotation, even though it's trivially of type
        // `(p0: {elem: any}) => boolean` and error-free under `noImplicitAny: false`!
        // That limitation is retained here.
        return PseudoTypeNoResult(node.node)
    }

    func cloneParameters(_ nodes: NodeList) -> [PseudoParameter] {
        if nodes.isNone {
            return .none
        }
        if nodes.nodes.isEmpty {
            return .none
        }
        let lastRequired = lastRequiredParamIndex(nodes.nodes)
        var result = [PseudoParameter]()
        for (i, e) in nodes.nodes.enumerated() {
            let p = e.asParameterDeclaration
            var optional = p.questionToken.exists
            if !optional && p.initializer.exists {
                // A parameter with an initializer is optional only if all subsequent
                // parameters are also optional/have initializers/are rest parameters.
                // This matches the checker's isOptionalParameter semantics.
                optional = i >= lastRequired - 1
            }
            result.append(PseudoParameter(p.dotDotDotToken.exists, e.name, optional, typeFromParameterWorker(p, i, lastRequired)))
        }
        return result
    }
}

func isValueSignatureDeclaration(_ node: Node) -> Bool {
    return node.kind == .functionExpression || node.kind == .arrowFunction || node.kind == .methodDeclaration || isAccessor(node) || node.kind == .functionDeclaration || node.kind == .constructor
}

// See `isConstContext` in `checker.go` - this is basically any node kind mentioned in that
func isConstContextPropagatingKind(_ kind: Kind) -> Bool {
    switch kind {
    case .arrayLiteralExpression, .objectLiteralExpression, .parenthesizedExpression, .spreadElement, .propertyAssignment, .shorthandPropertyAssignment, .templateSpan, .prefixUnaryExpression:
        return true
    default:
        break
    }
    return false
}

// IsInConstContext traverses up the parent chain to determine if the node is within a const context without needing any
// persistent traversal scope tracking (which could be unreliable in the presence of `typeof` queries anyway!)
func isInConstContext(_ node: Node) -> Bool {
    // An expression is in a const context if an ancestor is a const type maybeAssertion expression
    let maybeAssertion = findAncestor(node.parent, { (n: Node) -> Bool in
        // stop traversing at assertions or anything not an array/object literal, since only those create or transfer const-ness
        return isAssertionExpression(n) || !isConstContextPropagatingKind(n.kind)
    })
    return isConstAssertion(maybeAssertion)
}

func isUndefinedPseudoType(_ t: PseudoType) -> Bool {
    return t.kind == .undefined || (t.kind == .maybeConstLocation && isUndefinedPseudoType(t.asPseudoTypeMaybeConstLocation().constType))
}

func typeNodeCouldReferToUndefined(_ node: Node) -> Bool {
    var node = node
    while node.kind == .parenthesizedType {
        node = node.asParenthesizedTypeNode.type
    }
    switch node.kind {
    // these types require symbolic/type resolution to know if they definitely do or do not refer to `undefined`, so might (or definitely do)
    case .typeReference, .indexedAccessType, .typeQuery, .optionalType, .restType, .importType:
        return true
    case .intersectionType:
        return node.asIntersectionTypeNode.types.nodes.every(typeNodeCouldReferToUndefined)
    case .unionType:
        return node.asUnionTypeNode.types.nodes.some(typeNodeCouldReferToUndefined)
    case .conditionalType:
        return true
    case .typeOperator:
        return true
    case .typePredicate:
        return true
    case .undefinedKeyword:
        return true
    default:
        return false
    }
}

// see this as the inverse of `canAddUndefined` in `expressionToTypeNode` in strada
func couldAlreadyReferToUndefinedType(_ t: PseudoType) -> Bool {
    if t.kind == .noResult || t.kind == .inferred || isUndefinedPseudoType(t) {
        return true
    }
    if t.kind == .maybeConstLocation {
        let mc: PseudoTypeMaybeConstLocation = t.asPseudoTypeMaybeConstLocation()
        return couldAlreadyReferToUndefinedType(mc.regularType)  // if we're even asking this question, it's not a `const` location
    }
    if t.kind == .direct {
        // inspect the direct type node
        let node = t.asPseudoTypeDirect().typeNode
        return typeNodeCouldReferToUndefined(node)
    }
    if t.kind == .union {
        return t.asPseudoTypeUnion().types.some(couldAlreadyReferToUndefinedType)
    }
    return false
}

func isOptionalInitializedOrRestParameter(_ node: Node) -> Bool {
    let p = node.asParameterDeclaration
    if p.dotDotDotToken.exists || p.initializer.exists || p.questionToken.exists {
        return true
    }
    return false
}

// lastRequiredParamIndex returns the index just past the last required parameter
// in the list. A parameter is "required" if it has no question token, no initializer,
// and no rest token. This is computed in a single reverse pass so callers can
// determine "has required parameter after index i" with `i+1 < lastRequired`
// (equivalently, `i < lastRequired-1`) in O(1).
func lastRequiredParamIndex(_ params: Slice<Node>) -> Int {
    for (i, param) in params.enumerated().reversed() {
        if !isOptionalInitializedOrRestParameter(param) {
            return i + 1
        }
    }
    return 0
}

func addUndefinedIfDefinitelyRequired(_ expr: PseudoType) -> PseudoType {
    // If `expr` doesn't already contain `| undefined` or a direct/inferred type that may contain `undefined`, add `| undefined`
    // in Strada, this reached into the checker to see if `undefined` was necessary, using `isRequiredOptionalParameter` from the emit resolver,
    // but that's not required on top of the syntactic checks to get the same behavior. (If we get the type wrong, it'll mismatch later and be discarded
    // for an inference error since corsa actually validates that pseudotypes semantically match the inferred type the checker produces)
    if couldAlreadyReferToUndefinedType(expr) {
        return expr  // will just error later, more like than not, unless the `undefined` is explicit in the pseudo
    }
    // Explicitly add an `| undefined`
    return PseudoTypeUnion(.of(expr, pseudoTypeUndefined))
}

func isContextuallyTyped(_ node: Node) -> Bool {
    return findAncestor(node.parent, { (n: Node) -> Bool in
        // Functions calls or parent type annotations (but not the return type of a function expression) may impact the inferred type and local inference is unreliable
        if n.kind == .callExpression {
            return true
        }
        if n.kind == .satisfiesExpression {
            return true
        }
        if (isVariableParameterOrProperty(n) || isAssertionExpression(n)) && n.type.exists && !isConstAssertion(n) {
            return true
        }
        return n.kind == .jsxElement || n.kind == .jsxExpression
    }).exists
}
