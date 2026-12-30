extension Checker {
    func getSignatureFromDeclaration(_ declaration: Node) -> Signature {
        let links = signatureLinks.get(declaration)
        if links.resolvedSignature.exists {
            return links.resolvedSignature
        }
        var parameters: Slice<Symbol> = .none
        var flags: SignatureFlags = .none
        var thisParameter: Symbol = .none
        var minArgumentCount = 0
        var hasThisParameter = false
        let iife = getImmediatelyInvokedFunctionExpression(declaration)
        let isUntypedSignatureInJSFile = iife.isNone && declaration.isInJavaScriptFile && (declaration.kind == .functionExpression || declaration.kind == .arrowFunction || isMethodOrAccessor(declaration) || declaration.kind == .functionDeclaration || declaration.kind == .constructor) && declaration.parameters.nodes.every({ param in param.type.isNone }) && getContextualType(declaration, .signature).isNone
        if isUntypedSignatureInJSFile {
            flags |= .isUntypedSignatureInJSFile
        }
        for (i, param) in declaration.parameters.nodes.enumerated() {
            var paramSymbol = param.symbol
            let typeNode = param.type
            // Include parameter symbol instead of property symbol in the signature
            if paramSymbol.exists && paramSymbol.flags.has(.property) && !isBindingPattern(param.name) {
                let resolvedSymbol = resolveName(param, paramSymbol.name, .value, nil, false, false)
                paramSymbol = resolvedSymbol
            }
            if i == 0 && paramSymbol.name == SymbolName.this {
                hasThisParameter = true
                thisParameter = param.symbol
            } else {
                parameters.append(paramSymbol)
            }
            if typeNode.exists && typeNode.kind == .literalType {
                flags |= .hasLiteralTypes
            }
            // Record a new minimum argument count if this is not an optional parameter
            let isOptionalParameter = isOptionalDeclaration(param) || param.initializer.exists || isRestParameter(param) || iife.exists && parameters.count > iife.arguments.nodes.count && typeNode.isNone
            if !isOptionalParameter {
                minArgumentCount = parameters.count
            }
        }
        // If only one accessor includes a this-type annotation, the other behaves as if it had the same type annotation
        if (declaration.kind == .getAccessor || declaration.kind == .setAccessor) && hasBindableName(declaration) && (!hasThisParameter || thisParameter.isNone) {
            let otherKind: Kind = declaration.kind == .getAccessor ? .setAccessor : .getAccessor
            let other = getDeclarationOfKind(getSymbolOfDeclaration(declaration), otherKind)
            if other.exists {
                thisParameter = getAnnotatedAccessorThisParameter(other)
            }
        }
        var classType: Type = .none
        if declaration.kind == .constructor {
            classType = getDeclaredTypeOfClassOrInterface(getMergedSymbol(declaration.parent.symbol))
        }
        var typeParameters: Slice<Type> = .none
        if classType.exists {
            typeParameters = classType.localTypeParameters
        } else {
            typeParameters = getTypeParametersFromDeclaration(declaration)
        }
        if hasRestParameter(declaration) {
            flags |= .hasRestParameter
        }
        if declaration.kind == .constructorType || declaration.kind == .constructor || declaration.kind == .constructSignature {
            flags |= .construct
        }
        if declaration.kind == .constructorType && hasSyntacticModifier(declaration, .abstract) || declaration.kind == .constructor && hasSyntacticModifier(declaration.parent, .abstract) {
            flags |= .abstract
        }
        links.resolvedSignature = newSignature(flags, declaration, typeParameters, thisParameter, parameters, .none, .none, minArgumentCount)
        return links.resolvedSignature
    }

    func getTypeParametersFromDeclaration(_ declaration: Node) -> Slice<Type> {
        if case let sig = getSignatureOfFullSignatureType(declaration), sig.exists {
            return sig.typeParameters
        }
        var result: Slice<Type> = .none
        for node in declaration.typeParameters.nodes {
            result = result.appendingIfUnique(getDeclaredTypeOfTypeParameter(node.symbol))
        }
        return result
    }

    func getAnnotatedAccessorThisParameter(_ accessor: Node) -> Symbol {
        let parameter = getAccessorThisParameter(accessor)
        if parameter.exists {
            return parameter.symbol
        }
        return .none
    }

    func getAccessorThisParameter(_ accessor: Node) -> Node {
        if accessor.parameters.nodes.count == (accessor.kind == .getAccessor ? 1 : 2) {
            return getThisParameter(accessor)
        }
        return .none
    }

    /**
     * Indicates whether a declaration has an early-bound name or a dynamic name that can be late-bound.
     */
    func hasBindableName(_ node: Node) -> Bool {
        return !hasDynamicName(node) || hasLateBindableName(node)
    }

    /**
     * Indicates whether a declaration has a late-bindable dynamic name.
     */
    func hasLateBindableName(_ node: Node) -> Bool {
        let name = getNameOfDeclaration(node)
        return name.exists && isLateBindableName(name)
    }

    /**
     * Indicates whether a declaration name is definitely late-bindable.
     * A declaration name is only late-bindable if:
     * - It is a `ComputedPropertyName`.
     * - Its expression is an `Identifier` or either a `PropertyAccessExpression` an
     * `ElementAccessExpression` consisting only of these same three types of nodes.
     * - The type of its expression is a string or numeric literal type, or is a `unique symbol` type.
     */
    func isLateBindableName(_ node: Node) -> Bool {
        if !isLateBindableAST(node) {
            return false
        }
        if node.kind == .computedPropertyName {
            return isTypeUsableAsPropertyName(checkComputedPropertyName(node))
        }
        return isTypeUsableAsPropertyName(checkExpressionCached(node.asElementAccessExpression.argumentExpression))
    }

    func hasLateBindableIndexSignature(_ node: Node) -> Bool {
        let name = getNameOfDeclaration(node)
        return name.exists && isLateBindableIndexSignature(name)
    }

    func isLateBindableIndexSignature(_ node: Node) -> Bool {
        if !isLateBindableAST(node) {
            return false
        }
        if node.kind == .computedPropertyName {
            return isTypeUsableAsIndexSignatureDeclaration(checkComputedPropertyName(node))
        }
        return isTypeUsableAsIndexSignatureDeclaration(checkExpressionCached(node.asElementAccessExpression.argumentExpression))
    }

    func isTypeUsableAsIndexSignatureDeclaration(_ t: Type) -> Bool {
        return isTypeAssignableTo(t, stringNumberSymbolType)
    }

    @discardableResult
    func getReturnTypeOfSignature(_ sig: Signature) -> Type {
        if sig.returnType.exists {
            return sig.returnType
        }
        if !pushTypeResolution(Entity(sig), .resolvedReturnType) {
            return errorType
        }
        var t: Type = .none
        if sig.target.exists {
            t = instantiateType(getReturnTypeOfSignature(sig.target), sig.mapper)
        } else if sig.composite.exists {
            t = instantiateType(getUnionOrIntersectionType(sig.composite.signatures.mapped(getReturnTypeOfSignature), sig.composite.isUnion, .subtype), sig.mapper)
        } else {
            t = getReturnTypeFromAnnotation(sig.declaration)
            if t.isNone {
                if !sig.declaration.body.isMissing {
                    t = shared(sig.declaration, isReturned: true) { getReturnTypeFromBody(sig.declaration, .normal) }
                } else {
                    t = anyType
                }
            }
        }
        if sig.flags.has(.isInnerCallChain) {
            t = addOptionalTypeMarker(t)
        } else if sig.flags.has(.isOuterCallChain) {
            t = getOptionalType(t, false)
        }
        if !popTypeResolution() {
            if sig.declaration.exists {
                let typeNode = sig.declaration.type
                if typeNode.exists {
                    error(typeNode, .return_type_annotation_circularly_references_itself)
                } else if noImplicitAny {
                    let name = getNameOfDeclaration(sig.declaration)
                    if name.exists {
                        error(name, .x_0_implicitly_has_return_type_any_because_it_does_not_have_a_return_type_annotation_and_is_referenced_directly_or_indirectly_in_one_of_its_return_expressions, [.string(declarationNameToString(name))])
                    } else {
                        error(sig.declaration, .function_implicitly_has_return_type_any_because_it_does_not_have_a_return_type_annotation_and_is_referenced_directly_or_indirectly_in_one_of_its_return_expressions)
                    }
                }
            }
            t = anyType
        }
        if sig.returnType.isNone {
            sig.returnType = t
        }
        return sig.returnType
    }

    func getNonCircularReturnTypeOfSignature(_ sig: Signature) -> Type {
        if isResolvingReturnTypeOfSignature(sig) {
            return anyType
        }
        return getReturnTypeOfSignature(sig)
    }

    func getReturnTypeFromAnnotation(_ declaration: Node) -> Type {
        if declaration.kind == .constructor {
            return getDeclaredTypeOfClassOrInterface(getMergedSymbol(declaration.parent.symbol))
        }
        let returnType = declaration.type
        if returnType.exists {
            return getTypeFromTypeNode(returnType)
        }
        if declaration.kind == .getAccessor && hasBindableName(declaration) {
            return getAnnotatedAccessorType(getDeclarationOfKind(getSymbolOfDeclaration(declaration), .setAccessor))
        }
        return getReturnTypeOfFullSignature(declaration)
    }

    func getSignatureOfFullSignatureType(_ node: Node) -> Signature {
        if node.isInJavaScriptFile && (node.kind == .functionDeclaration || node.kind == .methodDeclaration || isFunctionExpressionOrArrowFunction(node)) && node.functionLikeData.fullSignature.exists {
            return getSingleCallSignature(getTypeFromTypeNode(node.functionLikeData.fullSignature))
        }
        return .none
    }

    func getParameterTypeOfFullSignature(_ node: Node, _ parameter: Node) -> Type {
        if case let signature = getSignatureOfFullSignatureType(node), signature.exists {
            let pos = node.parameters.nodes.index(of: parameter)
            if parameter.asParameterDeclaration.dotDotDotToken.exists {
                return getRestTypeAtPosition(signature, pos, false)
            } else {
                return getTypeAtPosition(signature, pos)
            }
        }
        return .none
    }

    func getReturnTypeOfFullSignature(_ node: Node) -> Type {
        if case let signature = getSignatureOfFullSignatureType(node), signature.exists {
            return getReturnTypeOfSignature(signature)
        }
        return .none
    }

    func getAnnotatedAccessorType(_ accessor: Node) -> Type {
        let node = getAnnotatedAccessorTypeNode(accessor)
        if node.exists {
            return getTypeFromTypeNode(node)
        }
        return .none
    }

    func getAnnotatedAccessorTypeNode(_ accessor: Node) -> Node {
        if accessor.exists {
            switch accessor.kind {
            case .getAccessor, .propertyDeclaration:
                return accessor.type
            case .setAccessor:
                return getEffectiveSetAccessorTypeAnnotationNode(accessor)
            default:
                break
            }
        }
        return .none
    }

    func getReturnTypeFromBody(_ fn: Node, _ checkMode: CheckMode) -> Type {
        let body = fn.body
        if body.isNone {
            return errorType
        }
        let functionFlags = getFunctionFlags(fn)
        let isAsync = functionFlags.has(.async)
        let isGenerator = functionFlags.has(.generator)
        var returnType: Type = .none
        var yieldType: Type = .none
        var nextType: Type = .none
        var fallbackReturnType: Type = voidType
        if !(body.kind == .block) {
            returnType = checkExpressionCachedEx(body, checkMode & ~.skipGenericFunctions)
            if isConstContext(body) {
                returnType = getRegularTypeOfLiteralType(returnType)
            }
            if isAsync {
                // From within an async function you can return either a non-promise value or a promise. Any
                // Promise/A+ compatible implementation will always assimilate any foreign promise, so the
                // return type of the body should be unwrapped to its awaited type, which we will wrap in
                // the native Promise<T> type later in this function.
                returnType = unwrapAwaitedType(checkAwaitedType(returnType, false, fn, .the_return_type_of_an_async_function_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member))
            }
        } else if isGenerator {
            let (returnTypes, isNeverReturning) = checkAndAggregateReturnExpressionTypes(fn, checkMode)
            if isNeverReturning {
                fallbackReturnType = neverType
            } else if !returnTypes.isEmpty {
                returnType = getUnionTypeEx(returnTypes, .subtype, .none, .none)
            }
            let (yieldTypes, nextTypes) = checkAndAggregateYieldOperandTypes(fn, checkMode)
            if !yieldTypes.isEmpty {
                yieldType = getUnionTypeEx(yieldTypes, .subtype, .none, .none)
            }
            if !nextTypes.isEmpty {
                nextType = getIntersectionType(nextTypes)
            }
        } else {
            let (types, isNeverReturning) = checkAndAggregateReturnExpressionTypes(fn, checkMode)
            if isNeverReturning {
                // For an async function, the return type will not be never, but rather a Promise for never.
                if functionFlags.has(.async) {
                    return createPromiseReturnType(fn, neverType)
                }
                // Normal function
                return neverType
            }
            if types.isEmpty {
                // For an async function, the return type will not be void/undefined, but rather a Promise for void/undefined.
                let contextualReturnType = getContextualReturnType(fn, .none)
                var returnType: Type = .none
                if contextualReturnType.exists && someType(unwrapReturnType(contextualReturnType, functionFlags).or(voidType), { t in t.flags.has(.undefined) }) {
                    returnType = undefinedType
                } else {
                    returnType = voidType
                }
                if functionFlags.has(.async) {
                    return createPromiseReturnType(fn, returnType)
                }
                // Normal function
                return returnType
            }
            // Return a union of the return expression types.
            returnType = getUnionTypeEx(types, .subtype, .none, .none)
        }
        if returnType.exists || yieldType.exists || nextType.exists {
            if yieldType.exists {
                reportErrorsFromWidening(fn, yieldType, .generatorYield)
            }
            if returnType.exists {
                reportErrorsFromWidening(fn, returnType, .functionReturn)
            }
            if nextType.exists {
                reportErrorsFromWidening(fn, nextType, .generatorNext)
            }
            if returnType.exists && isUnitType(returnType) || yieldType.exists && isUnitType(yieldType) || nextType.exists && isUnitType(nextType) {
                let contextualSignature = getContextualSignatureForFunctionLikeDeclaration(fn)
                var contextualType: Type = .none
                if contextualSignature.isNone {
                } else if contextualSignature == getSignatureFromDeclaration(fn) {
                    // No contextual type
                    if !isGenerator {
                        contextualType = returnType
                    }
                } else {
                    contextualType = instantiateContextualType(getReturnTypeOfSignature(contextualSignature), fn, .none)
                }
                if isGenerator {
                    yieldType = getWidenedLiteralLikeTypeForContextualIterationTypeIfNeeded(yieldType, contextualType, .yield, isAsync)
                    returnType = getWidenedLiteralLikeTypeForContextualIterationTypeIfNeeded(returnType, contextualType, .return, isAsync)
                    nextType = getWidenedLiteralLikeTypeForContextualIterationTypeIfNeeded(nextType, contextualType, .next, isAsync)
                } else {
                    returnType = getWidenedLiteralLikeTypeForContextualReturnTypeIfNeeded(returnType, contextualType, isAsync)
                }
            }
            if yieldType.exists {
                yieldType = getWidenedType(yieldType)
            }
            if returnType.exists {
                returnType = getWidenedType(returnType)
            }
            if nextType.exists {
                nextType = getWidenedType(nextType)
            }
        }
        if returnType.isNone {
            returnType = fallbackReturnType
        }
        if isGenerator {
            if yieldType.isNone {
                yieldType = neverType
            }
            if nextType.isNone {
                nextType = getContextualIterationType(.next, fn)
                if nextType.isNone {
                    nextType = unknownType
                }
            }
            return createGeneratorType(yieldType, returnType, nextType, isAsync)
        }
        // From within an async function you can return either a non-promise value or a promise. Any
        // Promise/A+ compatible implementation will always assimilate any foreign promise, so the
        // return type of the body is awaited type of the body, wrapped in a native Promise<T> type.
        if isAsync {
            return createPromiseType(returnType)
        }
        return returnType
    }

    // Returns the aggregated list of return types, plus a bool indicating a never-returning function.
    func checkAndAggregateReturnExpressionTypes(_ fn: Node, _ checkMode: CheckMode) -> (Slice<Type>, Bool) {
        let functionFlags = getFunctionFlags(fn)
        var aggregatedTypes: Slice<Type> = .none
        var hasReturnWithNoExpression = functionHasImplicitReturn(fn)
        var hasReturnOfTypeNever = false
        forEachReturnStatement(fn.body, { (returnStatement: Node) -> Bool in
            var expr = returnStatement.expression
            if expr.isNone {
                hasReturnWithNoExpression = true
                return false
            }
            expr = expr.skippingParentheses
            // Bare calls to this same function don't contribute to inference
            // and `return await` is also safe to unwrap here
            if functionFlags.has(.async) && expr.kind == .awaitExpression {
                expr = expr.expression.skippingParentheses
            }
            if expr.kind == .callExpression && expr.expression.kind == .identifier && checkExpressionCached(expr.expression).symbol == getMergedSymbol(fn.symbol) && (!isFunctionExpressionOrArrowFunction(fn.symbol.valueDeclaration) || isConstantReference(expr.expression)) {
                hasReturnOfTypeNever = true
                return false
            }
            var t = checkExpressionCachedEx(expr, checkMode & ~.skipGenericFunctions)
            if functionFlags.has(.async) {
                // From within an async function you can return either a non-promise value or a promise. Any
                // Promise/A+ compatible implementation will always assimilate any foreign promise, so the
                // return type of the body should be unwrapped to its awaited type, which should be wrapped in
                // the native Promise<T> type by the caller.
                t = unwrapAwaitedType(checkAwaitedType(t, false, fn, .the_return_type_of_an_async_function_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member))
            }
            if t.flags.has(.never) {
                hasReturnOfTypeNever = true
            }
            if isConstContext(expr) {
                t = getRegularTypeOfLiteralType(t)
            }
            aggregatedTypes = aggregatedTypes.appendingIfUnique(t)
            return false
        })
        if aggregatedTypes.isEmpty && !hasReturnWithNoExpression && (hasReturnOfTypeNever || mayReturnNever(fn)) {
            return (.none, true)
        }
        if strictNullChecks && !aggregatedTypes.isEmpty && hasReturnWithNoExpression {
            aggregatedTypes = aggregatedTypes.appendingIfUnique(undefinedType)
        }
        return (aggregatedTypes, false)
    }

    func functionHasImplicitReturn(_ fn: Node) -> Bool {
        let endFlowNode = fn.bodyData.endFlowNode
        return endFlowNode.exists && isReachableFlowNode(endFlowNode)
    }

    func checkAndAggregateYieldOperandTypes(_ fn: Node, _ checkMode: CheckMode) -> (Slice<Type>, Slice<Type>) {
        var yieldTypes: Slice<Type> = .none
        var nextTypes: Slice<Type> = .none
        let isAsync = getFunctionFlags(fn).has(.async)
        forEachYieldExpression(fn.body, { (yieldExpr: Node) -> Bool in
            var yieldExprType = undefinedWideningType
            if yieldExpr.expression.exists {
                yieldExprType = checkExpressionEx(yieldExpr.expression, checkMode & ~.skipGenericFunctions)
            }
            if yieldExpr.expression.exists && isConstContext(yieldExpr.expression) {
                yieldExprType = getRegularTypeOfLiteralType(yieldExprType)
            }
            if case let yieldedType = getYieldedTypeOfYieldExpression(yieldExpr, yieldExprType, anyType, isAsync), yieldedType.exists {
                yieldTypes = yieldTypes.appendingIfUnique(yieldedType)
            }
            var nextType: Type = .none
            if yieldExpr.asYieldExpression.asteriskToken.exists {
                let iterationTypes = getIterationTypesOfIterable(yieldExprType, isAsync ? .asyncYieldStar : .yieldStar, yieldExpr.expression)
                nextType = iterationTypes.nextType
            } else {
                nextType = getContextualType(yieldExpr, .none)
            }
            if nextType.exists {
                nextTypes = nextTypes.appendingIfUnique(nextType)
            }
            return false
        })
        return (yieldTypes, nextTypes)
    }

    func createPromiseType(_ promisedType: Type) -> Type {
        var promisedType = promisedType
        // creates a `Promise<T>` type where `T` is the promisedType argument
        let globalPromiseType = getGlobalPromiseTypeChecked()
        if globalPromiseType != emptyGenericType {
            // if the promised type is itself a promise, get the underlying type; otherwise, fallback to the promised type
            // Unwrap an `Awaited<T>` to `T` to improve inference.
            promisedType = getAwaitedTypeNoAlias(unwrapAwaitedType(promisedType)).or(unknownType)
            return createTypeReference(globalPromiseType, .of(promisedType))
        }
        return unknownType
    }

    func createPromiseLikeType(_ promisedType: Type) -> Type {
        var promisedType = promisedType
        // creates a `PromiseLike<T>` type where `T` is the promisedType argument
        let globalPromiseLikeType = getGlobalPromiseLikeType()
        if globalPromiseLikeType != emptyGenericType {
            // if the promised type is itself a promise, get the underlying type; otherwise, fallback to the promised type
            // Unwrap an `Awaited<T>` to `T` to improve inference.
            promisedType = getAwaitedTypeNoAlias(unwrapAwaitedType(promisedType)).or(unknownType)
            return createTypeReference(globalPromiseLikeType, .of(promisedType))
        }
        return unknownType
    }

    func createPromiseReturnType(_ fn: Node, _ promisedType: Type) -> Type {
        let promiseType = createPromiseType(promisedType)
        if promiseType == unknownType {
            error(fn, isImportCall(fn) ? .a_dynamic_import_call_returns_a_Promise_Make_sure_you_have_a_declaration_for_Promise_or_include_ES2015_in_your_lib_option : .an_async_function_or_method_must_return_a_Promise_Make_sure_you_have_a_declaration_for_Promise_or_include_ES2015_in_your_lib_option)
            return errorType
        }
        if getGlobalPromiseConstructorSymbol().isNone {
            error(fn, isImportCall(fn) ? .a_dynamic_import_call_in_ES5_requires_the_Promise_constructor_Make_sure_you_have_a_declaration_for_the_Promise_constructor_or_include_ES2015_in_your_lib_option : .an_async_function_or_method_in_ES5_requires_the_Promise_constructor_Make_sure_you_have_a_declaration_for_the_Promise_constructor_or_include_ES2015_in_your_lib_option)
        }
        return promiseType
    }

    func unwrapReturnType(_ returnType: Type, _ functionFlags: FunctionFlags) -> Type {
        let isGenerator = functionFlags.has(.generator)
        let isAsync = functionFlags.has(.async)
        if isGenerator {
            let returnIterationType = getIterationTypeOfGeneratorFunctionReturnType(.return, returnType, isAsync)
            if returnIterationType.isNone {
                return errorType
            }
            if isAsync {
                return getAwaitedTypeNoAlias(unwrapAwaitedType(returnIterationType))
            }
            return returnIterationType
        }
        if isAsync {
            return getAwaitedTypeNoAlias(returnType).or(errorType)
        }
        return returnType
    }

    func getWidenedLiteralLikeTypeForContextualReturnTypeIfNeeded(_ t: Type, _ contextualSignatureReturnType: Type, _ isAsync: Bool) -> Type {
        var t = t
        if t.exists && isUnitType(t) {
            var contextualType: Type = .none
            if contextualSignatureReturnType.isNone {
            } else if isAsync {
                // No contextual type
                contextualType = getPromisedTypeOfPromise(contextualSignatureReturnType)
            } else {
                contextualType = contextualSignatureReturnType
            }
            t = getWidenedLiteralLikeTypeForContextualType(t, contextualType)
        }
        return t
    }

    func getWidenedLiteralLikeTypeForContextualIterationTypeIfNeeded(_ t: Type, _ contextualSignatureReturnType: Type, _ kind: IterationTypeKind, _ isAsyncGenerator: Bool) -> Type {
        var t = t
        if t.exists && isUnitType(t) {
            var contextualType: Type = .none
            if contextualSignatureReturnType.exists {
                contextualType = getIterationTypeOfGeneratorFunctionReturnType(kind, contextualSignatureReturnType, isAsyncGenerator)
            }
            t = getWidenedLiteralLikeTypeForContextualType(t, contextualType)
        }
        return t
    }

    func createGeneratorType(_ yieldType: Type, _ returnType: Type, _ nextType: Type, _ isAsyncGenerator: Bool) -> Type {
        var yieldType = yieldType
        var returnType = returnType
        let resolver: IterationTypesResolver! = isAsyncGenerator ? asyncIterationTypesResolver : syncIterationTypesResolver
        let globalGeneratorType = resolver.getGlobalGeneratorType()
        yieldType = resolver.resolveIterationType(yieldType, .none).or(unknownType)
        returnType = resolver.resolveIterationType(returnType, .none).or(unknownType)
        if globalGeneratorType == emptyGenericType {
            // Fall back to the global IterableIterator type.
            let globalIterableIteratorType = resolver.getGlobalIterableIteratorType()
            if globalIterableIteratorType != emptyGenericType {
                return createTypeFromGenericGlobalType(globalIterableIteratorType, .of(yieldType, returnType, nextType))
            }
            // The global Generator type doesn't exist, so report an error
            resolver.getGlobalIterableIteratorTypeChecked()
            return emptyObjectType
        }
        return createTypeFromGenericGlobalType(globalGeneratorType, .of(yieldType, returnType, nextType))
    }

    func reportErrorsFromWidening(_ declaration: Node, _ t: Type, _ wideningKind: WideningKind) {
        if noImplicitAny && t.objectFlags.has(.containsWideningType) {
            if wideningKind == .normal || isFunctionLikeDeclaration(declaration) && shouldReportErrorsFromWideningWithContextualSignature(declaration, wideningKind) {
                // Report implicit any error within type if possible, otherwise report error on declaration
                if !reportWideningErrorsInType(t) {
                    reportImplicitAny(declaration, t, wideningKind)
                }
            }
        }
    }

    func shouldReportErrorsFromWideningWithContextualSignature(_ declaration: Node, _ wideningKind: WideningKind) -> Bool {
        let signature = getContextualSignatureForFunctionLikeDeclaration(declaration)
        if signature.isNone {
            return true
        }
        var returnType = getReturnTypeOfSignature(signature)
        let flags = getFunctionFlags(declaration)
        switch wideningKind {
        case .functionReturn:
            if flags.has(.generator) {
                returnType = getIterationTypeOfGeneratorFunctionReturnType(.return, returnType, flags.has(.async)).or(returnType)
            } else if flags.has(.async) {
                returnType = getAwaitedTypeNoAlias(returnType).or(returnType)
            }
            return isGenericType(returnType)
        case .generatorYield:
            let yieldType = getIterationTypeOfGeneratorFunctionReturnType(.yield, returnType, flags.has(.async))
            return yieldType.exists && isGenericType(yieldType)
        case .generatorNext:
            let nextType = getIterationTypeOfGeneratorFunctionReturnType(.next, returnType, flags.has(.async))
            return nextType.exists && isGenericType(nextType)
        default:
            break
        }
        return false
    }

    // Reports implicit any errors that occur as a result of widening 'null' and 'undefined'
    // to 'any'. A call to reportWideningErrorsInType is normally accompanied by a call to
    // getWidenedType. But in some cases getWidenedType is called without reporting errors
    // (type argument inference is an example).
    //
    // The return value indicates whether an error was in fact reported. The particular circumstances
    // are on a best effort basis. Currently, if the null or undefined that causes widening is inside
    // an object literal property (arbitrarily deeply), this function reports an error. If no error is
    // reported, reportImplicitAnyError is a suitable fallback to report a general error.
    func reportWideningErrorsInType(_ t: Type) -> Bool {
        var errorReported = false
        if t.objectFlags.has(.containsWideningType) {
            if t.flags.has(.union) {
                if t.types.some(isEmptyObjectType) {
                    errorReported = true
                } else {
                    for s in t.types {
                        errorReported = errorReported || reportWideningErrorsInType(s)
                    }
                }
            } else if isArrayOrTupleType(t) {
                for s in getTypeArguments(t) {
                    errorReported = errorReported || reportWideningErrorsInType(s)
                }
            } else if isObjectLiteralType(t) {
                for p in getPropertiesOfObjectType(t) {
                    let s = getTypeOfSymbol(p)
                    if s.objectFlags.has(.containsWideningType) {
                        errorReported = reportWideningErrorsInType(s)
                        if !errorReported {
                            // we need to account for property types coming from object literal type normalization in unions
                            let valueDeclaration = p.declarationList.find({ (d: Node) -> Bool in
                                let valueDeclaration = d.symbol.valueDeclaration
                                return valueDeclaration.exists && valueDeclaration.parent == t.symbol.valueDeclaration
                            })
                            if valueDeclaration.exists {
                                error(valueDeclaration, .object_literal_s_property_0_implicitly_has_an_1_type, [.string(symbolToString(p)), .string(typeToString(getWidenedType(s)))])
                                errorReported = true
                            }
                        }
                    }
                }
            }
        }
        return errorReported
    }

    func getTypePredicateFromBody(_ fn: Node) -> TypePredicate {
        switch fn.kind {
        case .constructor, .getAccessor, .setAccessor:
            return .none
        default:
            break
        }
        let functionFlags = getFunctionFlags(fn)
        if functionFlags != .normal {
            return .none
        }
        // Only attempt to infer a type predicate if there's exactly one return.
        var singleReturn: Node = .none
        let body = fn.body
        if body.exists && !(body.kind == .block) {
            // arrow function
            singleReturn = body
        } else {
            let bailedEarly = forEachReturnStatement(body, { (returnStatement: Node) -> Bool in
                if singleReturn.exists || returnStatement.expression.isNone {
                    return true
                }
                singleReturn = returnStatement.expression
                return false
            })
            if bailedEarly || singleReturn.isNone || functionHasImplicitReturn(fn) {
                return .none
            }
        }
        return checkIfExpressionRefinesAnyParameter(fn, singleReturn)
    }

    func checkIfExpressionRefinesAnyParameter(_ fn: Node, _ expr: Node) -> TypePredicate {
        var expr = expr
        expr = expr.skippingParentheses
        let returnType = checkExpressionCached(expr)
        if !returnType.flags.has(.boolean) {
            return .none
        }
        for (i, param) in fn.parameters.nodes.enumerated() {
            let initType = getTypeOfSymbol(param.symbol)
            if initType.isNone || initType.flags.has(.boolean) || !(param.name.kind == .identifier) || isSymbolAssigned(param.symbol) || isRestParameter(param) {
                // Refining "x: boolean" to "x is true" or "x is false" isn't useful.
                continue
            }
            let trueType = checkIfExpressionRefinesParameter(fn, expr, param, initType)
            if trueType.exists {
                return newTypePredicate(.identifier, param.name.text, i, trueType)
            }
        }
        return .none
    }

    func checkIfExpressionRefinesParameter(_ fn: Node, _ expr: Node, _ param: Node, _ initType: Type) -> Type {
        var antecedent = getFlowNodeOfNode(expr)
        if antecedent.isNone && expr.parent.kind == .returnStatement {
            antecedent = getFlowNodeOfNode(expr.parent)
        }
        if antecedent.isNone {
            antecedent = CurrentArena.use { FlowNode.make(.start, in: &$0) }
        }
        let trueCondition = CurrentArena.use { FlowNode.make(.trueCondition, expr, antecedent, in: &$0) }
        let trueType = getFlowTypeOfReferenceEx(param.name, initType, initType, fn, trueCondition)
        if trueType == initType {
            return .none
        }
        // "x is T" means that x is T if and only if it returns true. If it returns false then x is not T.
        // This means that if the function is called with an argument of type trueType, there can't be anything left in the `else` branch. It must reduce to `never`.
        let falseCondition = CurrentArena.use { FlowNode.make(.falseCondition, expr, antecedent, in: &$0) }
        let falseSubtype = getReducedType(getFlowTypeOfReferenceEx(param.name, initType, trueType, fn, falseCondition))
        if falseSubtype.flags.has(.never) {
            return trueType
        }
        return .none
    }

    func addOptionalTypeMarker(_ t: Type) -> Type {
        if strictNullChecks {
            return getUnionType(.of(t, optionalType))
        }
        return t
    }

    func instantiateSignature(_ sig: Signature, _ m: Mapper) -> Signature {
        return instantiateSignatureEx(sig, m, m == permissiveMapper)
    }

    func instantiateSignatureEx(_ sig: Signature, _ m: Mapper, _ eraseTypeParameters: Bool) -> Signature {
        var m = m
        var freshTypeParameters: Slice<Type> = .none
        if !sig.typeParameters.isEmpty && !eraseTypeParameters {
            // First create a fresh set of type parameters, then include a mapping from the old to the
            // new type parameters in the mapper function. Finally store this mapper in the new type
            // parameters such that we can use it when instantiating constraints.
            freshTypeParameters = sig.typeParameters.mapped(cloneTypeParameter)
            m = combineTypeMappers(newTypeMapper(sig.typeParameters, freshTypeParameters), m)
            for tp in freshTypeParameters {
                tp.mapper = m
            }
        }
        // Don't compute resolvedReturnType and resolvedTypePredicate now,
        // because using `mapper` now could trigger inferences to become fixed. (See `createInferenceContext`.)
        // See GH#17600.
        let result = newSignature(sig.flags & .propagatingFlags, sig.declaration, freshTypeParameters, instantiateSymbol(sig.thisParameter, m), instantiateSymbols(sig.parameters, m), .none, .none, sig.minArgumentCount)
        result.target = sig
        result.mapper = m
        return result
    }

    func instantiateIndexInfo(_ info: IndexInfo, _ m: Mapper) -> IndexInfo {
        let newValueType = instantiateType(info.valueType, m)
        if newValueType == info.valueType {
            return info
        }
        return newIndexInfo(info.keyType, newValueType, info.isReadonly, info.declaration, info.components)
    }
}
