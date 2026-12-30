extension NodeBuilderImpl {
    // pseudoTypeToNodeWithCheckerFallback is like pseudoTypeToNode but when the top-level pseudo type
    // is PseudoTypeInferred, it reports any error nodes and then serializes from the checker's type.
    // This avoids incorrect type output when PseudoTypeInferred would derive the type from the
    // original declaration expression in an instantiated context.
    func pseudoTypeToNodeWithCheckerFallback(_ t: PseudoType, _ checkerType: Type) -> Node {
        if t.kind == .inferred {
            if !ctx.suppressReportInferenceFallback {
                if case let errorNodes = t.asPseudoTypeInferred().errorNodes, !errorNodes.isEmpty {
                    for n in errorNodes {
                        ctx.tracker.reportInferenceFallback(n)
                    }
                } else {
                    ctx.tracker.reportInferenceFallback(t.asPseudoTypeInferred().expression)
                }
            }
            let oldSuppress = ctx.suppressReportInferenceFallback
            ctx.suppressReportInferenceFallback = true
            let result = typeToTypeNode(checkerType)
            ctx.suppressReportInferenceFallback = oldSuppress
            return result
        } else if t.kind == .direct {
            let existing = t.asPseudoTypeDirect().typeNode
            if !canReuseExistingJSTypeNode(existing, checkerType) {
                if !ctx.suppressReportInferenceFallback {
                    ctx.tracker.reportInferenceFallback(existing)
                }
                let oldSuppress = ctx.suppressReportInferenceFallback
                ctx.suppressReportInferenceFallback = true
                let result = typeToTypeNode(checkerType)
                ctx.suppressReportInferenceFallback = oldSuppress
                return result
            }
        }
        return pseudoTypeToNode(t)
    }

    // Maps a pseudochecker's pseudotypes into ast nodes and reports any inference fallback errors the pseudotype structure implies
    func pseudoTypeToNode(_ t: PseudoType) -> Node {
        assert(t != nil)
        switch t.kind {
        case .direct:
            return reuseTypeNode(t.asPseudoTypeDirect().typeNode)
        case .inferred:
            let inferred: PseudoTypeInferred = t.asPseudoTypeInferred()
            let node = inferred.expression
            if case let errorNodes = inferred.errorNodes, !errorNodes.isEmpty {
                for n in errorNodes {
                    ctx.tracker.reportInferenceFallback(n)
                }
            } else if isEntityNameExpression(node) && isDeclaration(node.parent) {
                ctx.tracker.reportInferenceFallback(node.parent)
            } else {
                ctx.tracker.reportInferenceFallback(node)
            }
            if inferred.isSignatureReturn {
                return serializeReturnTypeForSignature(ch.getSignatureFromDeclaration(node), false)
            }
            // use symbol type from parent declaration to automatically handle expression type widening without duplicating logic
            if node.parent.kind == .returnStatement {
                let enclosing = getContainingFunction(node)
                if isAccessor(enclosing) {
                    return serializeTypeForDeclaration(enclosing, .none, .none, false)
                }
                return serializeReturnTypeForSignature(ch.getSignatureFromDeclaration(enclosing), false)
            }
            if node.parent.kind == .arrowFunction && node.parent.asArrowFunction.body == node {
                return serializeReturnTypeForSignature(ch.getSignatureFromDeclaration(node.parent), false)
            }
            if isDeclaration(node.parent) {
                return serializeTypeForDeclaration(node.parent, .none, .none, false)
            }
            // This might be effectively unreachable. If it's not, it may need more widening rules to mirror checker behavior for whatever expressions are serialized here
            let ty = ch.getTypeOfExpression(node)
            return typeToTypeNode(ty)
        case .noResult:
            let node = t.asPseudoTypeNoResult().declaration
            ctx.tracker.reportInferenceFallback(node)
            if node.isFunctionLike && !isAccessor(node) {
                return serializeReturnTypeForSignature(ch.getSignatureFromDeclaration(node), false)
            }
            return serializeTypeForDeclaration(node, .none, .none, false)
        case .maybeConstLocation:
            let d: PseudoTypeMaybeConstLocation = t.asPseudoTypeMaybeConstLocation()
            // see checkExpressionWithContextualType for general literal widening rules which need to be emulated here, plus
            // checkTemplateLiteralExpression for template literal widening rules if the pseudochecker ever supports literalized templates
            var isInConstContext = ch.isConstContext(d.node)
            if !isInConstContext && TSwift.isInConstContext(d.node) {
                // Only consult the contextual type if the pseudochecker's syntactic check also puts us in a const context.
                // getContextualType returns post-inference results at node-printing time which may not have existed
                // during initial checking (e.g. when the contextual type depends on inference), causing incorrect
                // literal type preservation.
                let contextualType = ch.getContextualType(d.node, .none)
                let t = pseudoTypeToType(d.constType)
                if t.exists && ch.isLiteralOfContextualType(t, ch.instantiateContextualType(contextualType, d.node, .none)) {
                    isInConstContext = true
                }
            }
            if isInConstContext {
                return pseudoTypeToNode(d.constType)
            } else {
                return pseudoTypeToNode(d.regularType)
            }
        case .union:
            var res: Slice<Node> = .none
            var hasElidedType: Bool = false
            var hasUndefined: Bool = false
            let members = t.asPseudoTypeUnion().types
            func appendTypeNode(_ node: Node) {
                if node.kind == .unionType {
                    for node in node.asUnionTypeNode.types.nodes {
                        appendTypeNode(node)
                    }
                    return
                }
                if node.kind == .undefinedKeyword {
                    if hasUndefined {
                        return
                    }
                    hasUndefined = true
                }
                res.append(node)
            }
            for m in members {
                if !ch.strictNullChecks {
                    if m.kind == .undefined || m.kind == .null {
                        hasElidedType = true
                        continue
                    }
                }
                appendTypeNode(pseudoTypeToNode(m))
            }
            if res.count == 1 {
                return res[0]
            }
            if res.isEmpty {
                if hasElidedType {
                    return f.makeKeywordTypeNode(.anyKeyword)
                }
                return f.makeKeywordTypeNode(.neverKeyword)
            }
            return f.makeUnionTypeNode(types: f.makeNodeList(res))
        case .undefined:
            if !ch.strictNullChecks {
                return f.makeKeywordTypeNode(.anyKeyword)
            }
            return f.makeKeywordTypeNode(.undefinedKeyword)
        case .null:
            if !ch.strictNullChecks {
                return f.makeKeywordTypeNode(.anyKeyword)
            }
            return f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.nullKeyword))
        case .any:
            return f.makeKeywordTypeNode(.anyKeyword)
        case .string:
            return f.makeKeywordTypeNode(.stringKeyword)
        case .number:
            return f.makeKeywordTypeNode(.numberKeyword)
        case .bigInt:
            return f.makeKeywordTypeNode(.bigIntKeyword)
        case .boolean:
            return f.makeKeywordTypeNode(.booleanKeyword)
        case .false:
            return f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.falseKeyword))
        case .true:
            return f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.trueKeyword))
        case .singleCallSignature:
            let d: PseudoTypeSingleCallSignature = t.asPseudoTypeSingleCallSignature()
            let signature = ch.getSignatureFromDeclaration(d.signature)
            let expandedParams = ch.getExpandedParameters(signature, true)[0]
            let cleanup = enterNewScope(d.signature, expandedParams, signature.typeParameters, signature.parameters, signature.mapper)
            defer { cleanup() }
            var typeParams: NodeList = .none
            if !d.typeParameters.isEmpty {
                var res = Slice<Node>(capacity: d.typeParameters.count)
                for tp in d.typeParameters {
                    res.append(reuseNode(tp))
                }
                typeParams = f.makeNodeList(res)
            }
            let params = pseudoParametersToNodeList(d.parameters)
            let returnType = pseudoTypeToNode(d.returnType)
            return f.makeFunctionTypeNode(typeParameters: typeParams, parameters: params, type: returnType)
        case .tuple:
            var res: Slice<Node> = .none
            let elements = t.asPseudoTypeTuple().elements
            for e in elements {
                res.append(pseudoTypeToNode(e))
            }
            // pseudo-tuples are implicitly `readonly` since they originate from `as const` contexts
            // but strada *sometimes* fails to add the `readonly` modifier to the generated node.
            let result = f.makeTupleTypeNode(elements: f.makeNodeList(res))
            e.addEmitFlags(result, .singleLine)
            return f.makeTypeOperatorNode(operatorKind: .readonlyKeyword, type: result)
        case .objectLiteral:
            let elements = t.asPseudoTypeObjectLiteral().elements
            if elements.isEmpty {
                let result = f.makeTypeLiteralNode(members: f.makeNodeList(.none))
                e.addEmitFlags(result, .singleLine)
                return result
            }
            // NOTE: using the checker's `isConstContext` instead of the pseudochecker's `isInConstContext`
            // results in different results here. The checker one is more "correct" but means we'll mark
            // objects in parameter positions contextually typed by const type parameters as readonly -
            // something a true syntactic ID emitter couldn't possibly know (since the signature could
            // be from across files). This can't *really* happen in any cases ID doesn't already error on, though.
            // Just something to keep in mind if the ID checker keeps growing.
            let isConst = ch.isConstContext(elements[0].name.parent.parent)
            var newElements = Slice<Node>(capacity: elements.count)
            // Member types are serialized within an object type literal, so set the
            // corresponding flag to mirror createTypeNodeFromObjectType. This ensures
            // inaccessible `this` references inside the members are reported (TS2527).
            let restoreObjectLiteralFlags = saveRestoreFlags()
            ctx.flags |= .inObjectTypeLiteral
            for e in elements {
                var modifiers: NodeList = .none
                if isConst || (e.kind == .propertyAssignment && e.readonly) {
                    modifiers = f.makeModifierList(.of(f.makeModifier(.readonlyKeyword)))
                }
                var cleanup: (() -> Void)!
                if e.kind != .propertyAssignment {
                    let signature = ch.getSignatureFromDeclaration(e.signature)
                    let expandedParams = ch.getExpandedParameters(signature, true)[0]
                    cleanup = enterNewScope(e.signature, expandedParams, signature.typeParameters, signature.parameters, signature.mapper)
                }
                var newProp: Node = .none
                switch e.kind {
                case .method:
                    var typeParams: NodeList = .none
                    if !e.typeParameters.isEmpty {
                        var res = Slice<Node>(capacity: e.typeParameters.count)
                        for tp in e.typeParameters {
                            res.append(reuseNode(tp))
                        }
                        typeParams = f.makeNodeList(res)
                    }
                    if isConst {
                        newProp = f.makePropertySignatureDeclaration(modifiers: modifiers, name: reuseName(e.name, false), postfixToken: .none, type: f.makeFunctionTypeNode(typeParameters: typeParams, parameters: pseudoParametersToNodeList(e.parameters), type: pseudoTypeToNode(e.returnType)), initializer: .none)
                        break
                    }
                    newProp = f.makeMethodSignatureDeclaration(modifiers: modifiers, name: reuseName(e.name, true), postfixToken: .none, typeParameters: typeParams, parameters: pseudoParametersToNodeList(e.parameters), type: pseudoTypeToNode(e.returnType))
                case .propertyAssignment:
                    newProp = f.makePropertySignatureDeclaration(modifiers: modifiers, name: reuseName(e.name, false), postfixToken: .none, type: pseudoTypeToNode(e.type), initializer: .none)
                case .setAccessor:
                    newProp = f.makeSetAccessorDeclaration(modifiers: .none, name: reuseName(e.name, false), typeParameters: .none, parameters: f.makeNodeList(.of(pseudoParameterToNode(e.parameter))), type: .none, fullSignature: .none, body: .none)
                case .getAccessor:
                    newProp = f.makeGetAccessorDeclaration(modifiers: .none, name: reuseName(e.name, false), typeParameters: .none, parameters: .none, type: pseudoTypeToNode(e.type), fullSignature: .none, body: .none)
                default:
                    break
                }
                newElements.append(newProp)
                if cleanup != nil {
                    cleanup()
                }
            }
            restoreObjectLiteralFlags()
            let result = f.makeTypeLiteralNode(members: f.makeNodeList(newElements))
            if !ctx.flags.has(.multilineObjectLiterals) {
                e.addEmitFlags(result, .singleLine)
            }
            return result
        case .stringLiteral, .numericLiteral, .bigIntLiteral:
            let source = t.asPseudoTypeLiteral().node
            return f.makeLiteralTypeNode(literal: reuseNode(source))
        default:
            fatalError("Unexpected value")
            return .none
        }
    }

    func pseudoParametersToNodeList(_ params: [PseudoParameter]) -> NodeList {
        var res = Slice<Node>(capacity: params.count)
        for p in params {
            res.append(pseudoParameterToNode(p))
        }
        return f.makeNodeList(res)
    }

    func pseudoParameterToNode(_ p: PseudoParameter) -> Node {
        var dotDotDot: Node = .none
        var questionMark: Node = .none
        if p.rest {
            dotDotDot = f.makeToken(.dotDotDotToken)
        }
        if p.optional {
            questionMark = f.makeToken(.questionToken)
        }
        let parameter = f.makeParameterDeclaration(modifiers: .none, dotDotDotToken: dotDotDot, name: parameterToParameterDeclarationName(p.name.parent.symbol, p.name.parent), questionToken: questionMark, type: pseudoTypeToNode(p.type), initializer: .none)
        return parameter
    }

    // see `typeNodeIsEquivalentToType` in strada, but applied more broadly here, so is setup to handle more equivalences - strada only used it via
    // the `canReuseTypeNodeAnnotation` host hook and not the `canReuseTypeNode` hook, which meant locations using the later were reliant on
    // over-invalidation by the ID inference engine to not emit incorrect types.
    func pseudoTypeEquivalentToType(_ t: PseudoType, _ type_: Type, _ isOptionalAnnotated: Bool, _ reportErrors: Bool) -> Bool {
        // if type_ resolves to an error, we charitably assume equality, since we might be in a single-file checking mode
        if type_.exists && ch.isErrorType(type_) {
            return true
        }
        // If we can easily operate on just types, we should
        let typeFromPseudo = pseudoTypeToType(t)  // note: cannot convert complex types like objects, which must be validated separately
        if typeFromPseudo == type_ {
            return true
        }
        var undefinedStripped = type_
        if isOptionalAnnotated {
            undefinedStripped = ch.getTypeWithFacts(type_, .neUndefined)
        }
        if typeFromPseudo.exists && type_.exists {
            if isOptionalAnnotated {
                if undefinedStripped == typeFromPseudo {
                    return true
                }
                if typeFromPseudo.flags.has(.union) && undefinedStripped.flags.has(.union) {
                    // does union comparison in general, since the unions may not be `==` identical due to aliasing and the like
                    if ch.compareTypesIdentical(typeFromPseudo, undefinedStripped) == .true {
                        return true
                    }
                }
            }
            // handles freshness mismatches (e.g., fresh true vs regular true in as const)
            if ch.getRegularTypeOfLiteralType(typeFromPseudo) == ch.getRegularTypeOfLiteralType(type_) {
                return true
            }
            if typeFromPseudo.flags.has(.union) && type_.flags.has(.union) {
                // handles union comparison in general, since unions may not be `==` identical due to aliasing
                if ch.compareTypesIdentical(typeFromPseudo, type_) == .true {
                    return true
                }
            }
        }
        // otherwise, fallback to actual pseudo/type cross-comparisons
        switch t.kind {
        case .inferred:
            // PseudoTypeInferred with error nodes identifies specific problematic children.
            // Report fine-grained errors on them, then return false so the parent falls back
            // to checker-based serialization (avoiding issues like reusing raw JSON string
            // literal property names from the pseudochecker's AST).
            if case let errorNodes = t.asPseudoTypeInferred().errorNodes, !errorNodes.isEmpty {
                if reportErrors {
                    for n in errorNodes {
                        ctx.tracker.reportInferenceFallback(n)
                    }
                }
                return false
            }
            if reportErrors {
                ctx.tracker.reportInferenceFallback(t.asPseudoTypeInferred().expression)
            }
            return false
        case .objectLiteral:
            let pt: PseudoTypeObjectLiteral = t.asPseudoTypeObjectLiteral()
            if type_.isNone {
                return false
            }
            let targetProps = ch.getPropertiesOfType(undefinedStripped)
            // Count total declarations across all target prop symbols to handle getter/setter pairs,
            // which are two elements in pt.Elements but only one symbol in targetProps.
            var targetDeclCount = 0
            for prop in targetProps {
                targetDeclCount += prop.declarationList.count
            }
            if pt.elements.count != targetDeclCount {
                return false
            }
            for e in pt.elements {
                var targetProp: Symbol = .none
                let elemSymbol = e.name.parent.symbol
                if elemSymbol.exists {
                    targetProp = ch.getPropertyOfType(undefinedStripped, elemSymbol.name)
                }
                if targetProp.isNone {
                    // Name lookup failed or returned no result; search target properties
                    // for one whose declaration name node matches the one we have
                    for prop in targetProps {
                        if prop.valueDeclaration.exists && prop.valueDeclaration.name == e.name {
                            targetProp = prop
                            break
                        }
                    }
                    if targetProp.isNone {
                        if reportErrors {
                            ctx.tracker.reportInferenceFallback(e.name.parent)
                        }
                        return false
                    }
                }
                let targetIsOptional = targetProp.flags.has(.optional)
                if e.optional != targetIsOptional {
                    if reportErrors {
                        ctx.tracker.reportInferenceFallback(e.name.parent)
                    }
                    return false
                }
                var propType = ch.getTypeOfSymbol(targetProp)
                propType = ch.removeMissingType(propType, targetIsOptional)
                switch e.kind {
                case .propertyAssignment:
                    if !pseudoTypeEquivalentToType(e.type, propType, e.optional, false) {
                        if reportErrors {
                            if e.type.kind == .inferred && !e.type.asPseudoTypeInferred().errorNodes.isEmpty {
                                // Re-report the fine-grained error nodes; the recursive call used reportErrors=false
                                for n in e.type.asPseudoTypeInferred().errorNodes {
                                    ctx.tracker.reportInferenceFallback(n)
                                }
                            } else if !isStructuralPseudoType(e.type) {
                                ctx.tracker.reportInferenceFallback(e.name.parent)
                            }
                        }
                        return false
                    }
                case .method:
                    let targetSig = ch.getSingleCallSignature(propType)
                    if targetSig.isNone {
                        // Target property type doesn't have a single call signature; can't validate
                        continue
                    }
                    let paramEq = pseudoParametersEquivalentToParameters(e.parameters, targetSig, reportErrors, e.name.parent)
                    if !paramEq {
                        return false
                    }
                    let targetPredicate = ch.getTypePredicateOfSignature(targetSig)
                    if targetPredicate.exists {
                        if !pseudoReturnTypeMatchesPredicate(e.returnType, targetPredicate) {
                            if reportErrors {
                                ctx.tracker.reportInferenceFallback(e.name.parent)
                            }
                            return false
                        }
                    } else if !pseudoTypeEquivalentToType(e.returnType, ch.getReturnTypeOfSignature(targetSig), false, false) {
                        if reportErrors {
                            ctx.tracker.reportInferenceFallback(e.name.parent)
                        }
                        return false
                    }
                case .getAccessor:
                    if !pseudoTypeEquivalentToType(e.type, propType, false, false) {
                        if reportErrors {
                            ctx.tracker.reportInferenceFallback(e.name.parent)
                        }
                        return false
                    }
                case .setAccessor:
                    let writeType = ch.getWriteTypeOfSymbol(targetProp)
                    if !pseudoTypeEquivalentToType(e.parameter.type, writeType, false, false) {
                        if reportErrors {
                            ctx.tracker.reportInferenceFallback(e.name.parent)
                        }
                        return false
                    }
                default:
                    break
                }
            }
            return true
        case .tuple:
            let pt: PseudoTypeTuple = t.asPseudoTypeTuple()
            if undefinedStripped.isNone || !isTupleType(undefinedStripped) {
                return false
            }
            let tupleTarget = undefinedStripped.targetTupleType
            // Pseudo-tuples come from `as const` array literals, so they only ever have required elements.
            // If the target tuple has optional, rest, or variadic elements, the structures can't match.
            if tupleTarget.combinedFlags.has(.nonRequired) {
                return false
            }
            let elementTypes = ch.getTypeArguments(undefinedStripped)
            if pt.elements.count != elementTypes.count {
                return false
            }
            for (i, elem) in pt.elements.enumerated() {
                if !pseudoTypeEquivalentToType(elem, elementTypes[i], false, reportErrors) {
                    return false
                }
            }
            return true
        case .singleCallSignature:
            let targetSig = ch.getSingleCallSignature(undefinedStripped)
            if targetSig.isNone {
                return false
            }
            let pt: PseudoTypeSingleCallSignature = t.asPseudoTypeSingleCallSignature()
            if targetSig.typeParameters.count != pt.typeParameters.count {
                if reportErrors {
                    ctx.tracker.reportInferenceFallback(pt.signature)
                }
                return false
            }
            let paramEq = pseudoParametersEquivalentToParameters(pt.parameters, targetSig, reportErrors, pt.signature)
            if !paramEq {
                return false
            }
            let targetPredicate = ch.getTypePredicateOfSignature(targetSig)
            if targetPredicate.exists {
                if !pseudoReturnTypeMatchesPredicate(pt.returnType, targetPredicate) {
                    if reportErrors {
                        ctx.tracker.reportInferenceFallback(pt.signature)
                    }
                    return false
                }
            } else if !pseudoTypeEquivalentToType(pt.returnType, ch.getReturnTypeOfSignature(targetSig), false, reportErrors) {
                // error reported within the return type
                return false
            }
            return true
        case .noResult:
            if reportErrors {
                ctx.tracker.reportInferenceFallback(t.asPseudoTypeNoResult().declaration)
            }
            return false
        default:
            return false
        }
    }

    func pseudoParametersEquivalentToParameters(_ params: [PseudoParameter], _ targetSig: Signature, _ reportErrors: Bool, _ nonParamErrorLocation: Node) -> Bool {
        var params = params
        if targetSig.thisParameter.exists && params.isEmpty {
            if reportErrors {
                ctx.tracker.reportInferenceFallback(nonParamErrorLocation)  // missing `this` param
            }
            return false
        } else if targetSig.thisParameter.exists && isThisIdentifier(params[0].name) {
            let targetParam = targetSig.thisParameter
            let paramType = ch.getTypeOfParameter(targetParam)
            if !pseudoTypeEquivalentToType(params[0].type, paramType, params[0].optional, false) {
                if reportErrors {
                    ctx.tracker.reportInferenceFallback(params[0].name.parent)
                }
                return false
            }
            params.removeFirst()
        } else if targetSig.thisParameter.exists {
            if reportErrors {
                ctx.tracker.reportInferenceFallback(nonParamErrorLocation)
            }
            return false
        }
        if targetSig.parameters.count != params.count {
            if reportErrors {
                ctx.tracker.reportInferenceFallback(nonParamErrorLocation)
            }
            return false  // TODO: spread tuple params may mess with this check
        }
        for (i, p) in params.enumerated() {
            let targetParam = targetSig.parameters[i]
            if p.optional != ch.isOptionalParameter(targetParam.valueDeclaration) {
                if reportErrors {
                    ctx.tracker.reportInferenceFallback(p.name.parent)
                }
                return false
            }
            let paramType = ch.getTypeOfParameter(targetParam)
            if !pseudoTypeEquivalentToType(p.type, paramType, p.optional, false) {
                if reportErrors {
                    ctx.tracker.reportInferenceFallback(p.name.parent)
                }
                return false
            }
        }
        return true
    }

    // pseudoReturnTypeMatchesPredicate checks if a pseudo return type (which should be a Direct type
    // wrapping a TypePredicate) matches the given type predicate from the checker.
    func pseudoReturnTypeMatchesPredicate(_ rt: PseudoType, _ predicate: TypePredicate) -> Bool {
        if rt.kind != .direct {
            return false
        }
        let node = rt.asPseudoTypeDirect().typeNode
        if !(node.kind == .typePredicate) {
            return false
        }
        let tp = node.asTypePredicateNode
        // Check asserts modifier matches
        let isAsserts = tp.assertsModifier.exists
        let predicateIsAsserts = predicate.kind == .assertsThis || predicate.kind == .assertsIdentifier
        if isAsserts != predicateIsAsserts {
            return false
        }
        // Check this vs identifier matches
        let isThis = tp.parameterName.kind == .thisType
        let predicateIsThis = predicate.kind == .this || predicate.kind == .assertsThis
        if isThis != predicateIsThis {
            return false
        }
        // For identifier predicates, check parameter name matches
        if !isThis {
            if tp.parameterName.text != predicate.parameterName {
                return false
            }
        }
        // Check the narrowed type, if any
        if predicate.type.exists {
            if tp.type.isNone {
                return false
            }
            let predicateTypeFromNode = ch.getTypeFromTypeNode(tp.type)
            if predicateTypeFromNode != predicate.type {
                if ch.compareTypesIdentical(predicateTypeFromNode, predicate.type) != .true {
                    return false
                }
            }
        } else if tp.type.exists {
            return false
        }
        return true
    }

    func pseudoTypeToType(_ t: PseudoType) -> Type {
        // !!! TODO: only literal types currently mapped because this is only used to determine if literal contextual typing need apply to the pseudotype
        // If this is used more broadly, the implementation needs to be filled out more to handle the structural pseudotypes - signatures, objects, tuples, etc
        assert(t != nil)
        switch t.kind {
        case .direct:
            return ch.getTypeFromTypeNode(t.asPseudoTypeDirect().typeNode)
        case .inferred:
            let node = t.asPseudoTypeInferred().expression
            if t.asPseudoTypeInferred().isSignatureReturn {
                return ch.getReturnTypeOfSignature(ch.getSignatureFromDeclaration(node))
            }
            let ty = ch.getWidenedType(ch.getRegularTypeOfExpression(node))
            return ty
        case .noResult:
            return .none
        case .maybeConstLocation:
            let d: PseudoTypeMaybeConstLocation = t.asPseudoTypeMaybeConstLocation()
            if ch.isConstContext(d.node) {
                return pseudoTypeToType(d.constType)
            }
            return pseudoTypeToType(d.regularType)
        case .union:
            var res: Slice<Type> = .none
            var hasElidedType: Bool = false
            let members = t.asPseudoTypeUnion().types
            for m in members {
                if !ch.strictNullChecks {
                    if m.kind == .undefined || m.kind == .null {
                        hasElidedType = true
                        continue
                    }
                }
                let t = pseudoTypeToType(m)
                if t.isNone {
                    return .none  // propagate failure
                }
                res.append(t)
            }
            if res.count == 1 {
                return res[0]
            }
            if res.isEmpty {
                if hasElidedType {
                    return ch.anyType
                }
                return ch.neverType
            }
            return ch.getUnionType(res)
        case .undefined:
            return ch.undefinedWideningType
        case .null:
            return ch.nullWideningType
        case .any:
            return ch.anyType
        case .string:
            return ch.stringType
        case .number:
            return ch.numberType
        case .bigInt:
            return ch.bigintType
        case .boolean:
            return ch.booleanType
        case .false:
            return ch.falseType
        case .true:
            return ch.trueType
        case .stringLiteral, .numericLiteral, .bigIntLiteral:
            let source = t.asPseudoTypeLiteral().node
            return ch.getRegularTypeOfExpression(source)
        case .objectLiteral, .singleCallSignature, .tuple:
            return .none
        default:
            fatalError("Unhandled kind of pseudo type")
            return .none
        }
    }
}

func isStructuralPseudoType(_ t: PseudoType) -> Bool {
    switch t.kind {
    case .objectLiteral, .tuple, .singleCallSignature:
        return true
    case .maybeConstLocation:
        let d: PseudoTypeMaybeConstLocation = t.asPseudoTypeMaybeConstLocation()
        return isStructuralPseudoType(d.constType) || isStructuralPseudoType(d.regularType)
    default:
        break
    }
    return false
}
