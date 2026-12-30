extension Checker {
    func checkExpressionStatement(_ node: Node) {
        // Grammar checking
        checkGrammarStatementInAmbientContext(node)
        checkExpression(node.expression)
    }

    // Returns the type of an expression. Unlike checkExpression, this function is simply concerned
    // with computing the type and may not fully check all contained sub-expressions for errors.
    func getTypeOfExpression(_ node: Node) -> Type {
        // Don't bother caching types that require no flow analysis and are quick to compute.
        let quickType = getQuickTypeOfExpression(node)
        if quickType.exists {
            return quickType
        }
        // If a type has been cached for the node, return it.
        if case let cachedType = flowTypeCache[node], cachedType.exists {
            sharing.passingTypeCount &+= 1
            return cachedType
        }
        let startInvocationCount = flowInvocationCount
        let t = checkExpressionEx(node, .typeOnly)
        // If control flow analysis was required to determine the type, it is worth caching.
        if flowInvocationCount != startInvocationCount {
            if flowTypeCache.isNone {
                flowTypeCache = Map<Node, Type>.make()
            }
            flowTypeCache[node] = t
        }
        return t
    }

    // Returns the type of an expression. Unlike checkExpression, this function is simply concerned
    // with computing the type and may not fully check all contained sub-expressions for errors.
    func getQuickTypeOfExpression(_ node: Node) -> Type {
        let expr = node.skippingParentheses
        if expr.kind == .awaitExpression {
            let t = getQuickTypeOfExpression(expr.expression)
            if t.exists {
                return getAwaitedType(t)
            }
            return .none
        } else if expr.kind == .callExpression && expr.expression.kind != .superKeyword && !isRequireCall(expr, true) && !isSymbolOrSymbolForCall(expr) && !isImportCall(expr) {
            // Optimize for the common case of a call to a function with a single non-generic call
            // signature where we can just fetch the return type without checking the arguments.
            if isCallChain(expr) {
                return getReturnTypeOfSingleNonGenericSignatureOfCallChain(expr)
            }
            return getReturnTypeOfSingleNonGenericSignature(checkNonNullExpression(expr.expression), .call)
        } else if expr.kind == .newExpression {
            return getReturnTypeOfSingleNonGenericSignature(checkNonNullExpression(expr.expression), .construct)
        } else if isAssertionExpression(expr) && !isConstTypeReference(expr.type) {
            return getTypeFromTypeNode(expr.type)
        } else if isLiteralExpression(node) || isBooleanLiteral(node) {
            return checkExpression(node)
        }
        return .none
    }

    func getReturnTypeOfSingleNonGenericSignature(_ funcType: Type, _ kind: SignatureKind) -> Type {
        let signature = getSingleSignature(funcType, kind, true)
        if signature.exists && signature.typeParameters.isEmpty {
            return getReturnTypeOfSignature(signature)
        }
        return .none
    }

    func getReturnTypeOfSingleNonGenericSignatureOfCallChain(_ expr: Node) -> Type {
        let funcType = checkExpression(expr.expression)
        let nonOptionalType = getOptionalExpressionType(funcType, expr.expression)
        let returnType = getReturnTypeOfSingleNonGenericSignature(funcType, .call)
        if returnType.exists {
            return propagateOptionalTypeMarker(returnType, expr, nonOptionalType != funcType)
        }
        return .none
    }

    func checkNonNullExpression(_ node: Node) -> Type {
        return checkNonNullType(checkExpression(node), node)
    }

    func checkNonNullType(_ t: Type, _ node: Node) -> Type {
        return checkNonNullTypeWithReporter(t, node, { $0!.reportObjectPossiblyNullOrUndefinedError($1, $2) })
    }

    func checkNonNullTypeWithReporter(_ t: Type, _ node: Node, _ reportError: (Checker?, Node, TypeFacts) -> Void) -> Type {
        if strictNullChecks && t.flags.has(.unknown) {
            if isEntityNameExpression(node) {
                let nodeText = entityNameToString(node)
                if nodeText.count < 100 {
                    error(node, .x_0_is_of_type_unknown, [.string(nodeText)])
                    return errorType
                }
            }
            error(node, .object_is_of_type_unknown)
            return errorType
        }
        let facts = getTypeFacts(t, .isUndefinedOrNull)
        if facts.has(.isUndefinedOrNull) {
            reportError(self, node, facts)
            let nonNullable = getNonNullableType(t)
            if nonNullable.flags.has(.nullable | .never) {
                return errorType
            }
            return nonNullable
        }
        return t
    }

    @discardableResult
    func checkNonNullNonVoidType(_ t: Type, _ node: Node) -> Type {
        let nonNullType = checkNonNullType(t, node)
        if nonNullType.flags.has(.void) {
            if isEntityNameExpression(node) {
                let nodeText = entityNameToString(node)
                if node.kind == .identifier && nodeText == "undefined" {
                    error(node, .the_value_0_cannot_be_used_here, [.string(nodeText)])
                    return nonNullType
                }
                if nodeText.count < 100 {
                    error(node, .x_0_is_possibly_undefined, [.string(nodeText)])
                    return nonNullType
                }
            }
            error(node, .object_is_possibly_undefined)
        }
        return nonNullType
    }

    func reportObjectPossiblyNullOrUndefinedError(_ node: Node, _ facts: TypeFacts) {
        var nodeText: Text = .none
        if isEntityNameExpression(node) {
            nodeText = entityNameToString(node)
        }
        if node.kind == .nullKeyword {
            error(node, .the_value_0_cannot_be_used_here, [.string(Text("null"))])
            return
        }
        if !nodeText.isEmpty && nodeText.count < 100 {
            if node.kind == .identifier && nodeText == "undefined" {
                error(node, .the_value_0_cannot_be_used_here, [.string(Text("undefined"))])
                return
            }
            error(node, facts.has(.isUndefined) ? (facts.has(.isNull) ? .x_0_is_possibly_null_or_undefined : .x_0_is_possibly_undefined) : .x_0_is_possibly_null, [.string(nodeText)])
        } else {
            error(node, facts.has(.isUndefined) ? (facts.has(.isNull) ? .object_is_possibly_null_or_undefined : .object_is_possibly_undefined) : .object_is_possibly_null)
        }
    }

    func checkExpressionWithContextualType(_ node: Node, _ contextualType: Type, _ inferenceContext: InferenceContext, _ checkMode: CheckMode) -> Type {
        let contextNode = getContextNode(node)
        pushContextualType(contextNode, contextualType, false)
        pushInferenceContext(contextNode, inferenceContext)
        var t = checkExpressionEx(node, checkMode | .contextual | (inferenceContext.exists ? .inferential : .none))
        // In CheckMode.Inferential we collect intra-expression inference sites to process before fixing any type
        // parameters. This information is no longer needed after the call to checkExpression.
        if inferenceContext.exists && inferenceContext.intraExpressionInferenceSites.exists {
            inferenceContext.intraExpressionInferenceSites = .none
        }
        // We strip literal freshness when an appropriate contextual type is present such that contextually typed
        // literals always preserve their literal types (otherwise they might widen during type inference). An alternative
        // here would be to not mark contextually typed literals as fresh in the first place.
        if maybeTypeOfKind(t, .literal) && isLiteralOfContextualType(t, instantiateContextualType(contextualType, node, .none)) {
            t = getRegularTypeOfLiteralType(t)
        }
        popInferenceContext()
        popContextualType()
        return t
    }

    func getContextNode(_ node: Node) -> Node {
        if node.kind == .jsxAttributes && !(node.parent.kind == .jsxSelfClosingElement) {
            // Needs to be the root JsxElement, so it encompasses the attributes _and_ the children (which are essentially part of the attributes)
            return node.parent.parent
        }
        return node
    }

    @discardableResult
    func checkExpressionCached(_ node: Node) -> Type {
        return checkExpressionCachedEx(node, .normal)
    }

    func checkExpressionCachedEx(_ node: Node, _ checkMode: CheckMode) -> Type {
        if checkMode != .normal {
            return checkExpressionEx(node, checkMode)
        }
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            // When computing a type that we're going to cache, we need to ignore any ongoing control flow
            // analysis because variables may have transient types in indeterminable states. Moving flowLoopStart
            // to the top of the stack ensures all transient types are computed from a known point.
            let saveFlowLoopStack = flowLoopStack
            let saveFlowTypeCache = flowTypeCache
            flowLoopStack = .none
            flowTypeCache = .none
            links.resolvedType = checkExpressionEx(node, checkMode)
            flowTypeCache = saveFlowTypeCache
            flowLoopStack = saveFlowLoopStack
        }
        return links.resolvedType
    }

    // Returns the type of an expression. Unlike checkExpression, this function is simply concerned
    // with computing the type and may not fully check all contained sub-expressions for errors.
    // It is intended for uses where you know there is no contextual type,
    // and requesting the contextual type might cause a circularity or other bad behaviour.
    // It sets the contextual type of the node to any before calling getTypeOfExpression.
    func getContextFreeTypeOfExpression(_ node: Node) -> Type {
        if case let cached = contextFreeTypes[node], cached.exists {
            return cached
        }
        pushContextualType(node, anyType, false)
        let t = checkExpressionEx(node, .skipContextSensitive)
        contextFreeTypes[node] = t
        popContextualType()
        return t
    }

    @discardableResult
    func checkExpression(_ node: Node) -> Type {
        return checkExpressionEx(node, .normal)
    }

    func checkExpressionEx(_ node: Node, _ checkMode: CheckMode) -> Type {
        let saveCurrentNode = currentNode
        currentNode = node
        instantiationCount = 0
        let uninstantiatedType = checkExpressionWorker(node, checkMode)
        let t = instantiateTypeWithSingleGenericCallSignature(node, uninstantiatedType, checkMode)
        if isConstEnumObjectType(t) {
            checkConstEnumAccess(node, t)
        }
        currentNode = saveCurrentNode
        return t
    }

    func checkConstEnumAccess(_ node: Node, _ t: Type) {
        // enum object type for const enums are only permitted in:
        // - 'left' in property access
        // - 'object' in indexed access
        // - target in rhs of import statement
        let ok = node.parent.kind == .propertyAccessExpression && node.parent.expression == node || node.parent.kind == .elementAccessExpression && node.parent.expression == node || ((node.kind == .identifier || node.kind == .qualifiedName) && isInRightSideOfImportOrExportAssignment(node) || node.parent.kind == .typeQuery && node.parent.asTypeQueryNode.exprName == node) || node.parent.kind == .exportSpecifier  // We allow reexporting const enums
        if !ok {
            error(node, .x_const_enums_can_only_be_used_in_property_or_index_access_expressions_or_the_right_hand_side_of_an_import_declaration_or_export_assignment_or_type_query)
        }
        // --verbatimModuleSyntax only gets checked here when the enum usage does not
        // resolve to an import, because imports of ambient const enums get checked
        // separately in `checkAliasSymbol`.
        if compilerOptions.isolatedModules.isTrue || compilerOptions.verbatimModuleSyntax.isTrue && ok && resolveName(node, getFirstIdentifier(node).text, .alias, nil, false, true).isNone {
            assert(t.symbol.flags.has(.constEnum))
            let constEnumDeclaration = t.symbol.valueDeclaration
            if constEnumDeclaration.flags.has(.ambient) && !isValidTypeOnlyAliasUseSite(node) {
                error(node, .cannot_access_ambient_const_enums_when_0_is_enabled, [.string(getIsolatedModulesLikeFlagName())])
            }
        }
    }

    func instantiateTypeWithSingleGenericCallSignature(_ node: Node, _ t: Type, _ checkMode: CheckMode) -> Type {
        if !checkMode.has(.inferential | .skipGenericFunctions) {
            return t
        }
        let callSignature = getSingleSignature(t, .call, true)
        let constructSignature = getSingleSignature(t, .construct, true)
        let signature = callSignature.or(constructSignature)
        if signature.isNone || signature.typeParameters.isEmpty {
            return t
        }
        let contextualType = getApparentTypeOfContextualType(node, .noConstraints)
        if contextualType.isNone {
            return t
        }
        let contextualSignature = getSingleSignature(getNonNullableType(contextualType), callSignature.exists ? .call : .construct, false)
        if contextualSignature.isNone || !contextualSignature.typeParameters.isEmpty {
            return t
        }
        if checkMode.has(.skipGenericFunctions) {
            skippedGenericFunction(node, checkMode)
            return anyFunctionType
        }
        let context = getInferenceContext(node)
        // We have an expression that is an argument of a generic function for which we are performing
        // type argument inference. The expression is of a function type with a single generic call
        // signature and a contextual function type with a single non-generic call signature. Now check
        // if the outer function returns a function type with a single non-generic call signature and
        // if some of the outer function type parameters have no inferences so far. If so, we can
        // potentially add inferred type parameters to the outer function return type.
        var returnSignature: Signature = .none
        if context.signature.exists {
            let returnType = getReturnTypeOfSignature(context.signature)
            if returnType.exists {
                returnSignature = getSingleCallOrConstructSignature(returnType)
            }
        }
        if returnSignature.exists && returnSignature.typeParameters.isEmpty && !context.inferences.every(hasInferenceCandidates) {
            // Instantiate the signature with its own type parameters as type arguments, possibly
            // renaming the type parameters to ensure they have unique names.
            let uniqueTypeParameters = getUniqueTypeParameters(context, signature.typeParameters)
            let instantiatedSignature = getSignatureInstantiationWithoutFillingInTypeArguments(signature, uniqueTypeParameters)
            // Infer from the parameters of the instantiated signature to the parameters of the
            // contextual signature starting with an empty set of inference candidates.
            let inferences = context.inferences.mapped({ info in newInferenceInfo(info.typeParameter) })
            applyToParameterTypes(instantiatedSignature, contextualSignature, { (source: Type, target: Type) -> Void in
                inferTypes(inferences, source, target, .none, true)
            })
            if inferences.some(hasInferenceCandidates) {
                // We have inference candidates, indicating that one or more type parameters are referenced
                // in the parameter types of the contextual signature. Now also infer from the return type.
                applyToReturnTypes(instantiatedSignature, contextualSignature, { (source: Type, target: Type) -> Void in
                    inferTypes(inferences, source, target, .none, false)
                })
                // If the type parameters for which we produced candidates do not have any inferences yet,
                // we adopt the new inference candidates and add the type parameters of the expression type
                // to the set of inferred type parameters for the outer function return type.
                if !hasOverlappingInferences(context.inferences, inferences) {
                    mergeInferences(context.inferences, inferences)
                    context.inferredTypeParameters = context.inferredTypeParameters.concatenated(with: uniqueTypeParameters)
                    return getOrCreateTypeFromSignature(instantiatedSignature)
                }
            }
        }
        // TODO: The signature may reference any outer inference contexts, but we map pop off and then apply new inference contexts,
        // and thus get different inferred types. That this is cached on the *first* such attempt is not currently an issue, since expression
        // types *also* get cached on the first pass. If we ever properly speculate, though, the cached "isolatedSignatureType" signature
        // field absolutely needs to be included in the list of speculative caches.
        return getOrCreateTypeFromSignature(instantiateSignatureInContextOf(signature, contextualSignature, context, nil))
    }

    func getOuterInferenceTypeParameters() -> Slice<Type> {
        var result: Slice<Type> = .none
        for i in 0..<inferenceContextInfos.count {
            let context = inferenceContextInfos[i].context
            if context.exists {
                for info in context.inferences {
                    result.append(info.typeParameter)
                }
            }
        }
        return result
    }

    func getUniqueTypeParameters(_ context: InferenceContext, _ typeParameters: Slice<Type>) -> Slice<Type> {
        var oldTypeParameters: Slice<Type> = .none
        var newTypeParameters: Slice<Type> = .none
        var result = Slice<Type>(capacity: typeParameters.count)
        for tp in typeParameters {
            let name = tp.symbol.name
            if hasTypeParameterByName(context.inferredTypeParameters, name) || hasTypeParameterByName(result, name) {
                let newName = getUniqueTypeParameterName(context.inferredTypeParameters.concatenated(with: result), name)
                let symbol = newSymbol(.typeParameter, newName)
                let newTypeParameter = newTypeParameter(symbol)
                newTypeParameter.target = tp
                oldTypeParameters.append(tp)
                newTypeParameters.append(newTypeParameter)
                result.append(newTypeParameter)
            } else {
                result.append(tp)
            }
        }
        if !newTypeParameters.isEmpty {
            let mapper = newTypeMapper(oldTypeParameters, newTypeParameters)
            for tp in newTypeParameters {
                tp.mapper = mapper
            }
        }
        return result
    }

    func checkExpressionWorker(_ node: Node, _ checkMode: CheckMode) -> Type {
        switch node.kind {
        case .identifier:
            return checkIdentifier(node, checkMode)
        case .privateIdentifier:
            return checkPrivateIdentifierExpression(node)
        case .thisKeyword:
            return checkThisExpression(node)
        case .superKeyword:
            return checkSuperExpression(node)
        case .nullKeyword:
            return nullWideningType
        case .stringLiteral, .noSubstitutionTemplateLiteral:
            if isSkipDirectInferenceNode(node) {
                return blockedStringType
            }
            return getFreshTypeOfLiteralType(getStringLiteralType(node.text))
        case .numericLiteral:
            checkGrammarNumericLiteral(node.asNumericLiteral)
            return getFreshTypeOfLiteralType(getNumberLiteralType(Double(javaScript: node.text)))
        case .bigIntLiteral:
            checkGrammarBigIntLiteral(node.asBigIntLiteral)
            return getFreshTypeOfLiteralType(getBigIntLiteralType(BigIntText(literal: node.text)))
        case .trueKeyword:
            return trueType
        case .falseKeyword:
            return falseType
        case .templateExpression:
            return checkTemplateExpression(node)
        case .regularExpressionLiteral:
            return checkRegularExpressionLiteral(node)
        case .arrayLiteralExpression:
            return checkArrayLiteral(node, checkMode)
        case .objectLiteralExpression:
            return checkObjectLiteral(node, checkMode)
        case .propertyAccessExpression:
            return checkPropertyAccessExpression(node, checkMode, false)
        case .qualifiedName:
            return checkQualifiedName(node, checkMode)
        case .elementAccessExpression:
            return checkIndexedAccess(node, checkMode)
        case .callExpression:
            if isImportCall(node) {
                return checkImportCallExpression(node)
            }
            return checkCallExpression(node, checkMode)
        case .newExpression:
            return checkCallExpression(node, checkMode)
        case .taggedTemplateExpression:
            return checkTaggedTemplateExpression(node)
        case .parenthesizedExpression:
            return checkParenthesizedExpression(node, checkMode)
        case .classExpression:
            return checkClassExpression(node)
        case .functionExpression, .arrowFunction:
            return checkFunctionExpressionOrObjectLiteralMethod(node, checkMode)
        case .typeAssertionExpression, .asExpression:
            return checkAssertion(node, checkMode)
        case .typeOfExpression:
            return checkTypeOfExpression(node)
        case .nonNullExpression:
            return checkNonNullAssertion(node)
        case .expressionWithTypeArguments:
            return checkExpressionWithTypeArguments(node)
        case .satisfiesExpression:
            return checkSatisfiesExpression(node)
        case .metaProperty:
            return checkMetaProperty(node)
        case .deleteExpression:
            return checkDeleteExpression(node)
        case .voidExpression:
            return checkVoidExpression(node)
        case .awaitExpression:
            return checkAwaitExpression(node)
        case .prefixUnaryExpression:
            return checkPrefixUnaryExpression(node)
        case .postfixUnaryExpression:
            return checkPostfixUnaryExpression(node)
        case .binaryExpression:
            return checkBinaryExpression(node, checkMode)
        case .conditionalExpression:
            return checkConditionalExpression(node, checkMode)
        case .spreadElement:
            return checkSpreadExpression(node, checkMode)
        case .omittedExpression:
            return undefinedWideningType
        case .yieldExpression:
            return checkYieldExpression(node)
        case .syntheticExpression:
            return checkSyntheticExpression(node)
        case .jsxExpression:
            return checkJsxExpression(node, checkMode)
        case .jsxElement:
            return checkJsxElement(node, checkMode)
        case .jsxSelfClosingElement:
            return checkJsxSelfClosingElement(node, checkMode)
        case .jsxFragment:
            return checkJsxFragment(node)
        case .jsxAttributes:
            return checkJsxAttributes(node, checkMode)
        case .jsxOpeningElement:
            fatalError("Should never directly check a JsxOpeningElement")
        default:
            break
        }
        return errorType
    }

    func checkPrivateIdentifierExpression(_ node: Node) -> Type {
        checkGrammarPrivateIdentifierExpression(node.asPrivateIdentifier)
        let symbol = getSymbolForPrivateIdentifierExpression(node)
        if symbol.exists {
            markPropertyAsReferenced(symbol, .none, false)
        }
        return anyType
    }

    func getSymbolForPrivateIdentifierExpression(_ node: Node) -> Symbol {
        let links = symbolNodeLinks.get(node)
        if links.resolvedSymbol.isNone {
            links.resolvedSymbol = lookupSymbolForPrivateIdentifierDeclaration(node.text, node)
        }
        return links.resolvedSymbol
    }

    func checkSuperExpression(_ node: Node) -> Type {
        let isCallExpression = node.parent.kind == .callExpression && node.parent.expression == node
        let immediateContainer = getSuperContainer(node, true)
        var container = immediateContainer
        // adjust the container reference in case if super is used inside arrow functions with arbitrarily deep nesting
        if !isCallExpression {
            while container.exists && container.kind == .arrowFunction {
                container = getSuperContainer(container, true)
            }
        }
        func isLegalUsageOfSuperExpression() -> Bool {
            if isCallExpression {
                // TS 1.0 SPEC (April 2014): 4.8.1
                // Super calls are only permitted in constructors of derived classes
                return container.kind == .constructor
            }
            // TS 1.0 SPEC (April 2014)
            // 'super' property access is allowed
            // - In a constructor, instance member function, instance member accessor, or instance member variable initializer where this references a derived class instance
            // - In a static member function or static member accessor
            // topmost container must be something that is directly nested in the class declaration\object literal expression
            if container.parent.isClassLike || container.parent.kind == .objectLiteralExpression {
                if isStatic(container) {
                    return nodeKindIs(container, [.methodDeclaration, .methodSignature, .getAccessor, .setAccessor, .propertyDeclaration, .classStaticBlockDeclaration])
                }
                return nodeKindIs(container, [.methodDeclaration, .methodSignature, .getAccessor, .setAccessor, .propertyDeclaration, .propertySignature, .constructor])
            }
            return false
        }
        if container.isNone || !isLegalUsageOfSuperExpression() {
            // issue more specific error if super is used in computed property name
            // class A { foo() { return "1" }}
            // class B {
            //     [super.foo()]() {}
            // }
            let current = findAncestorOrQuit(node, { (n: Node) -> FindAncestorResult in
                if n == container {
                    return .quit
                }
                if n.kind == .computedPropertyName {
                    return .true
                }
                return .false
            })
            if current.exists && current.kind == .computedPropertyName {
                error(node, .x_super_cannot_be_referenced_in_a_computed_property_name)
            } else if isCallExpression {
                error(node, .super_calls_are_not_permitted_outside_constructors_or_in_nested_functions_inside_constructors)
            } else if container.isNone || container.parent.isNone || !(container.parent.isClassLike || container.parent.kind == .objectLiteralExpression) {
                error(node, .x_super_can_only_be_referenced_in_members_of_derived_classes_or_object_literal_expressions)
            } else {
                error(node, .x_super_property_access_is_permitted_only_in_a_constructor_member_function_or_member_accessor_of_a_derived_class)
            }
            return errorType
        }
        if !isCallExpression && immediateContainer.kind == .constructor {
            checkThisBeforeSuper(node, container, .x_super_must_be_called_before_accessing_a_property_of_super_in_the_constructor_of_a_derived_class)
        }
        if container.parent.kind == .objectLiteralExpression {
            // for object literal assume that type of 'super' is 'any'
            return anyType
        }
        // at this point the only legal case for parent is ClassLikeDeclaration
        let classLikeDeclaration = container.parent
        if getClassExtendsHeritageElement(classLikeDeclaration).isNone {
            error(node, .x_super_can_only_be_referenced_in_a_derived_class)
            return errorType
        }
        if classDeclarationExtendsNull(classLikeDeclaration) {
            if isCallExpression {
                return errorType
            }
            return nullWideningType
        }
        let classType = getDeclaredTypeOfSymbol(getSymbolOfDeclaration(classLikeDeclaration))
        var baseClassType: Type = .none
        if classType.exists {
            baseClassType = getBaseTypes(classType).first
        }
        if baseClassType.isNone {
            return errorType
        }
        if container.kind == .constructor && isInConstructorArgumentInitializer(node, container) {
            // issue custom error message for super property access in constructor arguments (to be aligned with old compiler)
            error(node, .x_super_cannot_be_referenced_in_constructor_arguments)
            return errorType
        }
        if isStatic(container) || isCallExpression {
            if !isCallExpression && languageVersion <= .es2021 && (container.kind == .propertyDeclaration || container.kind == .classStaticBlockDeclaration) {
                // for `super.x` or `super[x]` in a static initializer, mark all enclosing
                // block scope containers so that we can report potential collisions with
                // `Reflect`.
                var current = getEnclosingBlockScopeContainer(node.parent)
                while current.exists {
                    if !(current.kind == .sourceFile) || isExternalOrCommonJSModule(current.asSourceFile) {
                        nodeLinks.get(current).flags |= .containsSuperPropertyInStaticInitializer
                    }
                    current = getEnclosingBlockScopeContainer(current)
                }
            }
            return getBaseConstructorTypeOfClass(classType)
        }
        return getTypeWithThisArgument(baseClassType, classType.thisType, false)
    }

    func isInConstructorArgumentInitializer(_ node: Node, _ constructorDecl: Node) -> Bool {
        return findAncestorOrQuit(node, { (n: Node) -> FindAncestorResult in
            if isFunctionLikeDeclaration(n) {
                return .quit
            }
            if n.kind == .parameter && n.parent == constructorDecl {
                return .true
            }
            return .false
        }).exists
    }

    func checkTemplateExpression(_ node: Node) -> Type {
        let expr = node.asTemplateExpression
        let length = expr.templateSpans.nodes.count
        let texts = Slice<Text>(zeros: length + 1)
        let types = Slice<Type>(zeros: length)
        texts[0] = expr.head.text
        for (i, span) in expr.templateSpans.nodes.enumerated() {
            let t = checkExpression(span.expression)
            if maybeTypeOfKindConsideringBaseConstraint(t, .esSymbolLike) {
                error(span.expression, .implicit_conversion_of_a_symbol_to_a_string_will_fail_at_runtime_Consider_wrapping_this_expression_in_String)
            }
            texts[i + 1] = span.asTemplateSpan.literal.text
            types[i] = isTypeAssignableTo(t, templateConstraintType) ? t : stringType
        }
        var evaluated: LiteralValue = .none
        if !(node.parent.kind == .taggedTemplateExpression) {
            evaluated = evaluate(node, node).value
        }
        if evaluated.exists {
            return getFreshTypeOfLiteralType(getStringLiteralType(evaluated.text))
        }
        if isConstContext(node) || isTemplateLiteralContext(node) || someType(getContextualType(node, .none).or(unknownType), isTemplateLiteralContextualType) {
            return getTemplateLiteralType(texts, types)
        }
        return stringType
    }

    func isTemplateLiteralContext(_ node: Node) -> Bool {
        let parent = node.parent
        return parent.kind == .parenthesizedExpression && isTemplateLiteralContext(parent) || parent.kind == .elementAccessExpression && parent.asElementAccessExpression.argumentExpression == node
    }

    func isTemplateLiteralContextualType(_ t: Type) -> Bool {
        return t.flags.has(.stringLiteral | .templateLiteral) || t.flags.has(.instantiableNonPrimitive) && maybeTypeOfKind(getBaseConstraintOfType(t).or(unknownType), .stringLike)
    }

    func checkRegularExpressionLiteral(_ node: Node) -> Type {
        let nodeLinks = nodeLinks.get(node)
        if !nodeLinks.flags.has(.typeChecked) {
            nodeLinks.flags |= .typeChecked
            checkGrammarRegularExpressionLiteral(node)
        }
        return globalRegExpType
    }

    func checkArrayLiteral(_ node: Node, _ checkMode: CheckMode) -> Type {
        let elements = node.elements.nodes
        let elementTypes = Slice<Type>(zeros: elements.count)
        let elementInfos = Slice<TupleElement>(zeros: elements.count)
        pushCachedContextualType(node)
        let inDestructuringPattern = isAssignmentTarget(node)
        let inConstContext = isConstContext(node)
        let contextualType = getApparentTypeOfContextualType(node, .none)
        let inTupleContext = isSpreadIntoCallOrNew(node) || contextualType.exists && someType(contextualType, { t in isTupleLikeType(t) || isGenericMappedType(t) && t.nameType.isNone && getHomomorphicTypeVariable(t.target.or(t)).exists })
        var hasOmittedExpression = false
        for (i, e) in elements.enumerated() {
            if e.kind == .spreadElement {
                let spreadType = checkExpressionEx(e.expression, checkMode)
                if isArrayLikeType(spreadType) {
                    elementTypes[i] = spreadType
                    elementInfos[i] = TupleElement.make(flags: .variadic)
                } else if inDestructuringPattern {
                    // Given the following situation:
                    //    var c: {};
                    //    [...c] = ["", 0];
                    //
                    // c is represented in the tree as a spread element in an array literal.
                    // But c really functions as a rest element, and its purpose is to provide
                    // a contextual type for the right hand side of the assignment. Therefore,
                    // instead of calling checkExpression on "...c", which will give an error
                    // if c is not iterable/array-like, we need to act as if we are trying to
                    // get the contextual element type from it. So we do something similar to
                    // getContextualTypeForElementExpression, which will crucially not error
                    // if there is no index type / iterated type.
                    var restElementType = getIndexTypeOfType(spreadType, numberType)
                    if restElementType.isNone {
                        restElementType = getIteratedTypeOrElementType(.destructuring, spreadType, undefinedType, .none, false)
                        if restElementType.isNone {
                            restElementType = unknownType
                        }
                    }
                    elementTypes[i] = restElementType
                    elementInfos[i] = TupleElement.make(flags: .rest)
                } else {
                    elementTypes[i] = checkIteratedTypeOrElementType(.spread, spreadType, undefinedType, e.expression)
                    elementInfos[i] = TupleElement.make(flags: .rest)
                }
            } else if exactOptionalPropertyTypes && e.kind == .omittedExpression {
                hasOmittedExpression = true
                elementTypes[i] = undefinedOrMissingType
                elementInfos[i] = TupleElement.make(flags: .optional)
            } else {
                let t = checkExpressionForMutableLocation(e, checkMode)
                elementTypes[i] = addOptionalityEx(t, true, hasOmittedExpression)
                elementInfos[i] = TupleElement.make(flags: hasOmittedExpression ? .optional : .required)
                if inTupleContext && checkMode.has(.inferential) && !checkMode.has(.skipContextSensitive) && isContextSensitive(e) {
                    let inferenceContext = getInferenceContext(node)
                    // In CheckMode.Inferential we should always have an inference context
                    addIntraExpressionInferenceSite(inferenceContext, e, t)
                }
            }
        }
        popContextualType()
        if inDestructuringPattern {
            return createTupleTypeEx(elementTypes, elementInfos, false)
        }
        if checkMode.has(.forceTuple) || inConstContext || inTupleContext {
            return createArrayLiteralType(createTupleTypeEx(elementTypes, elementInfos, inConstContext && !(contextualType.exists && someType(contextualType, isMutableArrayLikeType))))
        }
        var elementType: Type = .none
        if !elementTypes.isEmpty {
            for (i, e) in elementTypes.enumerated() {
                if elementInfos[i].flags.has(.variadic) {
                    elementTypes[i] = getIndexedAccessTypeOrUndefined(e, numberType, .none, .none, .none).or(anyType)
                }
            }
            elementType = getUnionTypeEx(elementTypes, .subtype, .none, .none)
        } else {
            elementType = strictNullChecks ? implicitNeverType : undefinedWideningType
        }
        return createArrayLiteralType(createArrayTypeEx(elementType, inConstContext))
    }

    func createArrayLiteralType(_ t: Type) -> Type {
        if !t.objectFlags.has(.reference) {
            return t
        }
        let key = CachedTypeKey(kind: .arrayLiteralType, typeId: t.id)
        if case let (cached, ok) = cachedTypes.lookup(key), ok {
            return cached
        }
        let literalType = cloneTypeReference(t)
        literalType.objectFlags |= .arrayLiteral | .containsObjectOrArrayLiteral
        cachedTypes[key] = literalType
        return literalType
    }

    func checkQualifiedName(_ node: Node, _ checkMode: CheckMode) -> Type {
        let left = node.asQualifiedName.left
        var leftType: Type = .none
        if isPartOfTypeQuery(node) && isThisIdentifier(left) {
            leftType = checkNonNullType(checkThisExpression(left), left)
        } else {
            leftType = checkNonNullExpression(left)
        }
        return checkPropertyAccessExpressionOrQualifiedName(node, left, leftType, node.asQualifiedName.right, checkMode, false)
    }

    func checkIndexedAccess(_ node: Node, _ checkMode: CheckMode) -> Type {
        if node.flags.has(.optionalChain) {
            return checkElementAccessChain(node, checkMode)
        }
        return checkElementAccessExpression(node, checkNonNullExpression(node.expression), checkMode)
    }

    func checkElementAccessChain(_ node: Node, _ checkMode: CheckMode) -> Type {
        let exprType = checkExpression(node.expression)
        let nonOptionalType = getOptionalExpressionType(exprType, node.expression)
        return propagateOptionalTypeMarker(checkElementAccessExpression(node, checkNonNullType(nonOptionalType, node.expression), checkMode), node, nonOptionalType != exprType)
    }

    func checkElementAccessExpression(_ node: Node, _ exprType: Type, _ checkMode: CheckMode) -> Type {
        var objectType = exprType
        if getAssignmentTargetKind(node) != .none || isMethodAccessForCall(node) {
            objectType = getWidenedType(objectType)
        }
        let indexExpression = node.asElementAccessExpression.argumentExpression
        let indexType = checkExpression(indexExpression)
        if isErrorType(objectType) || objectType == silentNeverType {
            return objectType
        }
        if isConstEnumObjectType(objectType) && !indexExpression.isStringLiteralLike {
            error(indexExpression, .a_const_enum_member_can_only_be_accessed_using_a_string_literal)
            return errorType
        }
        var effectiveIndexType = indexType
        if isForInVariableForNumericPropertyNames(indexExpression) {
            effectiveIndexType = numberType
        }
        let assignmentTargetKind = getAssignmentTargetKind(node)
        var accessFlags: AccessFlags = .none
        if assignmentTargetKind == .none {
            accessFlags = .expressionPosition
        } else {
            accessFlags = .writing | (assignmentTargetKind == .compound ? .expressionPosition : .none) | (isGenericObjectType(objectType) && !isThisTypeParameter(objectType) ? .noIndexSignatures : .none)
        }
        let indexedAccessType = getIndexedAccessTypeOrUndefined(objectType, effectiveIndexType, accessFlags, node, .none).or(errorType)
        return checkIndexedAccessIndexType(getFlowTypeOfAccessExpression(node, getResolvedSymbolOrNil(node), indexedAccessType, indexExpression, checkMode), node)
    }

    // Return true if given node is an expression consisting of an identifier (possibly parenthesized)
    // that references a for-in variable for an object with numeric property names.
    func isForInVariableForNumericPropertyNames(_ expr: Node) -> Bool {
        let e = expr.skippingParentheses
        if e.kind == .identifier {
            let symbol = getResolvedSymbol(e)
            if symbol.flags.has(.variable) {
                var child = expr
                var node = expr.parent
                while node.exists {
                    if node.kind == .forInStatement && child == node.asForInOrOfStatement.statement && getForInVariableSymbol(node) == symbol && hasNumericPropertyNames(getTypeOfExpression(node.expression)) {
                        return true
                    }
                    child = node
                    node = node.parent
                }
            }
        }
        return false
    }

    // Return the symbol of the for-in variable declared or referenced by the given for-in statement.
    func getForInVariableSymbol(_ node: Node) -> Symbol {
        let initializer = node.initializer
        if initializer.kind == .variableDeclarationList {
            let declarations = initializer.asVariableDeclarationList.declarations.nodes
            if !declarations.isEmpty {
                let variable = declarations[0]
                if variable.exists && !isBindingPattern(variable.name) {
                    return getSymbolOfDeclaration(variable)
                }
            }
        } else if initializer.kind == .identifier {
            return getResolvedSymbol(initializer)
        }
        return .none
    }

    // Return true if the given type is considered to have numeric property names.
    func hasNumericPropertyNames(_ t: Type) -> Bool {
        return getIndexInfosOfType(t).count == 1 && getIndexInfoOfType(t, numberType).exists
    }

    @discardableResult
    func checkIndexedAccessIndexType(_ t: Type, _ accessNode: Node) -> Type {
        if !t.flags.has(.indexedAccess) {
            return t
        }
        // Check if the index type is assignable to 'keyof T' for the object type.
        let objectType = t.objectType
        let indexType = t.indexType
        let hasNumberIndexInfo = getIndexInfoOfType(objectType, numberType).exists
        if everyType(indexType, { t in isTypeAssignableTo(t, getIndexTypeEx(objectType, .none)) || hasNumberIndexInfo && isApplicableIndexType(t, numberType) }) {
            if accessNode.kind == .elementAccessExpression && isAssignmentTarget(accessNode) && objectType.objectFlags.has(.mapped) && getMappedTypeModifiers(objectType).has(.includeReadonly) {
                error(accessNode, .index_signature_in_type_0_only_permits_reading, [.string(typeToString(objectType))])
            }
            return t
        }
        if isGenericObjectType(objectType) {
            let propertyName = getPropertyNameFromIndex(indexType, accessNode)
            if propertyName != SymbolName.missing {
                let propertySymbol = getConstituentProperty(objectType, propertyName)
                if propertySymbol.exists && getDeclarationModifierFlagsFromSymbol(propertySymbol).has(.nonPublicAccessibilityModifier) {
                    error(accessNode, .private_or_protected_member_0_cannot_be_accessed_on_a_type_parameter, [.string(propertyName)])
                    return errorType
                }
            }
        }
        error(accessNode, .type_0_cannot_be_used_to_index_type_1, [.string(typeToString(indexType)), .string(typeToString(objectType))])
        return errorType
    }

    func getConstituentProperty(_ objectType: Type, _ propertyName: Text) -> Symbol {
        for t in getApparentType(objectType).distributed {
            let prop = getPropertyOfType(t, propertyName)
            if prop.exists {
                return prop
            }
        }
        return .none
    }

    func checkImportCallExpression(_ node: Node) -> Type {
        // Check grammar of dynamic import
        checkGrammarImportCallExpression(node)
        let args = node.arguments.nodes
        if args.isEmpty {
            // No call arguments exist, so there are no child expressions to check.
            return createPromiseReturnType(node, anyType)  //nolint:customlint // no arguments to check
        }
        let specifier = args[0]
        if compilerOptions.rewriteRelativeImportExtensions.isTrue && !compilerOptions.disableDynamicImportExtensionRewriting.isTrue && !specifier.isStringLiteralLike {
            checkDynamicImportExtensionRewriting(node)
        }
        let specifierType = checkExpressionCached(specifier)
        var optionsType: Type = .none
        if args.count > 1 {
            optionsType = checkExpressionCached(args[1])
        }
        // Even though multiple arguments is grammatically incorrect, type-check extra arguments for completion
        for i in 2..<max(2, args.count) {
            checkExpressionCached(args[i])
        }
        if specifierType.flags.has(.nullable) || !isTypeAssignableTo(specifierType, stringType) {
            error(specifier, .dynamic_import_s_specifier_must_be_of_type_string_but_here_has_type_0, [.string(typeToString(specifierType))])
        }
        var importAttributesType: Type = .none
        if optionsType.exists {
            let importCallOptionsType = getGlobalImportCallOptionsTypeChecked()
            if importCallOptionsType != emptyObjectType {
                checkTypeAssignableTo(optionsType, getNullableType(importCallOptionsType, .undefined), args[1], nil)
            }
            if args[1].kind == .objectLiteralExpression {
                for prop in args[1].asObjectLiteralExpression.properties.nodes {
                    if prop.kind == .propertyAssignment && prop.name.kind == .identifier && prop.name.text == "assert" {
                        error(prop.name, .import_assertions_have_been_replaced_by_import_attributes_Use_with_instead_of_assert)
                        break
                    }
                }
            }
            importAttributesType = getTypeOfPropertyOfType(optionsType, Text("with"))
        }
        if isSourcePhaseImportCall(node) {
            return createPromiseReturnType(node, getGlobalAbstractModuleSourceType())
        }
        // resolveExternalModuleName will return undefined if the moduleReferenceExpression is not a string literal
        let moduleSymbol = resolveExternalModuleName(node, specifier, false, importAttributesType)
        if moduleSymbol.exists {
            let esModuleSymbol = resolveExternalModuleSymbol(moduleSymbol, true)
            if esModuleSymbol.exists {
                var syntheticType = getTypeWithSyntheticDefaultOnly(getTypeOfSymbol(esModuleSymbol), esModuleSymbol, moduleSymbol, specifier, importAttributesType)
                if syntheticType.isNone {
                    syntheticType = getTypeWithSyntheticDefaultImportType(getTypeOfSymbol(esModuleSymbol), esModuleSymbol, moduleSymbol, specifier)
                }
                return createPromiseReturnType(node, syntheticType)
            }
        }
        return createPromiseReturnType(node, anyType)
    }

    func checkDynamicImportExtensionRewriting(_ node: Node) {
        checkExternalEmitHelpers(node, .rewriteRelativeImportExtension)
    }

    /**
     * Syntactically and semantically checks a call or new expression.
     * @param node The call/new expression to be checked.
     * @returns On success, the expression's signature's return type. On failure, anyType.
     */
    func checkCallExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        if compilerOptions.rewriteRelativeImportExtensions.isTrue && !compilerOptions.disableDynamicImportExtensionRewriting.isTrue && node.isInJavaScriptFile && isRequireCall(node, false) && !node.arguments.nodes[0].isStringLiteralLike {
            checkDynamicImportExtensionRewriting(node)
        }
        checkGrammarTypeArguments(node, node.typeArguments)
        let signature = getResolvedSignature(node, nil, checkMode)
        if signature == resolvingSignature {
            // CheckMode.SkipGenericFunctions is enabled and this is a call to a generic function that
            // returns a function type. We defer checking and return silentNeverType.
            return silentNeverType
        }
        checkDeprecatedSignature(signature, node)
        if node.expression.kind == .superKeyword {
            return voidType
        }
        if node.kind == .newExpression {
            let declaration = signature.declaration
            if declaration.exists && !(declaration.kind == .constructor) && !(declaration.kind == .constructSignature) && !(declaration.kind == .constructorType) {
                // When resolved signature is a call signature (and not a construct signature) the result type is any
                if noImplicitAny {
                    error(node, .x_new_expression_whose_target_lacks_a_construct_signature_implicitly_has_an_any_type)
                }
                return anyType
            }
        }
        if node.isInJavaScriptFile && isCommonJSRequire(node) {
            return resolveExternalModuleTypeByLiteral(node.arguments.nodes[0])
        }
        let returnType = getReturnTypeOfSignature(signature)
        // Treat any call to the global 'Symbol' function that is part of a const variable or readonly property
        // as a fresh unique symbol literal type.
        if returnType.flags.has(.esSymbolLike) && isSymbolOrSymbolForCall(node) {
            return getESSymbolLikeTypeForNode(walkUpParenthesizedExpressions(node.parent))
        }
        if node.kind == .callExpression && node.questionDotToken.isNone && node.parent.kind == .expressionStatement && returnType.flags.has(.void) && getTypePredicateOfSignature(signature).exists {
            if !isDottedName(node.expression) {
                error(node.expression, .assertions_require_the_call_target_to_be_an_identifier_or_qualified_name)
            } else if getEffectsSignature(node).isNone {
                let diagnostic: Diagnostic! = error(node.expression, .assertions_require_every_name_in_the_call_target_to_be_declared_with_an_explicit_type_annotation)
                getTypeOfDottedName(node.expression, diagnostic)
            }
        }
        return returnType
    }

    func checkDeprecatedSignature(_ sig: Signature, _ node: Node) {
        if !makesSuggestions || sig.flags.has(.isSignatureCandidateForOverloadFailure) {
            return
        }
        if sig.declaration.exists && isDeprecatedDeclaration(sig.declaration) {
            let suggestionNode = getDeprecatedSuggestionNode(node)
            let name = tryGetPropertyAccessOrIdentifierToString(getInvokedExpression(node))
            addDeprecatedSuggestionWithSignature(suggestionNode, sig.declaration, name, signatureToString(sig))
        }
    }

    @discardableResult
    func addDeprecatedSuggestionWithSignature(_ location: Node, _ declaration: Node, _ deprecatedEntity: Text, _ signatureString: Text) -> Diagnostic! {
        let message: Message! = !deprecatedEntity.isEmpty ? .the_signature_0_of_1_is_deprecated : .x_0_is_deprecated
        let diagnostic: Diagnostic! = newDiagnosticForNode(location, message, [.string(signatureString), .string(deprecatedEntity)])
        return addDeprecatedSuggestionWorker(.of(declaration), diagnostic)
    }

    func isSymbolOrSymbolForCall(_ node: Node) -> Bool {
        if !(node.kind == .callExpression) {
            return false
        }
        var left = node.expression
        if left.kind == .propertyAccessExpression && left.name.text == "for" {
            left = left.expression
        }
        if !(left.kind == .identifier) || left.text != "Symbol" {
            return false
        }
        // make sure `Symbol` is the global symbol
        let globalESSymbol = getGlobalESSymbolConstructorSymbolOrNil()
        if globalESSymbol.isNone {
            return false
        }
        return globalESSymbol == resolveName(left, Text("Symbol"), .value, nil, false, false)
    }
}
