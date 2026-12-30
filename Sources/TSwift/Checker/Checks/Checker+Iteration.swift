extension Checker {
    @discardableResult
    func checkIteratedTypeOrElementType(_ use: IterationUse, _ inputType: Type, _ sentType: Type, _ errorNode: Node) -> Type {
        if isTypeAny(inputType) {
            return inputType
        }
        let t = getIteratedTypeOrElementType(use, inputType, sentType, errorNode, true)
        if t.exists {
            return t
        }
        return anyType
    }

    func getIteratedTypeOrElementType(_ use: IterationUse, _ inputType: Type, _ sentType: Type, _ errorNode: Node, _ checkAssignability: Bool) -> Type {
        let allowAsyncIterables = use.has(.allowsAsyncIterablesFlag)
        if inputType == neverType {
            if errorNode.exists {
                reportTypeNotIterableError(errorNode, inputType, allowAsyncIterables)
            }
            return .none
        }
        let iterableExists = getGlobalIterableType() != emptyGenericType
        let possibleOutOfBounds = compilerOptions.noUncheckedIndexedAccess == .true && use.has(.possiblyOutOfBounds)
        if iterableExists || allowAsyncIterables {
            let iterationTypes = getIterationTypesOfIterable(inputType, use, iterableExists ? errorNode : .none)
            if checkAssignability {
                if iterationTypes.nextType.exists {
                    var diagnostic: Message!
                    if use.has(.forOfFlag) {
                        diagnostic = .cannot_iterate_value_because_the_next_method_of_its_iterator_expects_type_1_but_for_of_will_always_send_0
                    } else if use.has(.spreadFlag) {
                        diagnostic = .cannot_iterate_value_because_the_next_method_of_its_iterator_expects_type_1_but_array_spread_will_always_send_0
                    } else if use.has(.destructuringFlag) {
                        diagnostic = .cannot_iterate_value_because_the_next_method_of_its_iterator_expects_type_1_but_array_destructuring_will_always_send_0
                    } else if use.has(.yieldStarFlag) {
                        diagnostic = .cannot_delegate_iteration_to_value_because_the_next_method_of_its_iterator_expects_type_1_but_the_containing_generator_will_always_send_0
                    }
                    if diagnostic != nil {
                        checkTypeAssignableTo(sentType, iterationTypes.nextType, errorNode, diagnostic)
                    }
                }
            }
            if iterationTypes.yieldType.exists || iterableExists {
                if iterationTypes.yieldType.isNone {
                    return .none
                }
                if possibleOutOfBounds {
                    return includeUndefinedInIndexSignature(iterationTypes.yieldType)
                }
                return iterationTypes.yieldType
            }
        }
        var arrayType = inputType
        var hasStringConstituent = false
        // If strings are permitted, remove any string-like constituents from the array type.
        // This allows us to find other non-string element types from an array unioned with
        // a string.
        if use.has(.allowsStringInputFlag) {
            if arrayType.flags.has(.union) {
                // After we remove all types that are StringLike, we will know if there was a string constituent
                // based on whether the result of filter is a new array.
                let arrayTypes = inputType.types
                let filteredTypes = arrayTypes.filtered({ t in !t.flags.has(.stringLike) })
                if !same(filteredTypes, arrayTypes) {
                    arrayType = getUnionTypeEx(filteredTypes, .subtype, .none, .none)
                }
            } else if arrayType.flags.has(.stringLike) {
                arrayType = neverType
            }
            hasStringConstituent = arrayType != inputType
            if hasStringConstituent {
                // Now that we've removed all the StringLike types, if no constituents remain, then the entire
                // arrayOrStringType was a string.
                if arrayType.flags.has(.never) {
                    if possibleOutOfBounds {
                        return includeUndefinedInIndexSignature(stringType)
                    }
                    return stringType
                }
            }
        }
        if !isArrayLikeType(arrayType) {
            if errorNode.exists {
                // Which error we report depends on whether we allow strings or if there was a
                // string constituent. For example, if the input type is number | string, we
                // want to say that number is not an array type. But if the input was just
                // number and string input is allowed, we want to say that number is not an
                // array type or a string type.
                let allowsStrings = use.has(.allowsStringInputFlag) && !hasStringConstituent
                let (defaultDiagnostic, maybeMissingAwait) = getIterationDiagnosticDetails(use, inputType, allowsStrings)
                errorAndMaybeSuggestAwait(errorNode, maybeMissingAwait && getAwaitedTypeOfPromise(arrayType).exists, defaultDiagnostic, [.string(typeToString(arrayType))])
            }
            if hasStringConstituent {
                if possibleOutOfBounds {
                    return includeUndefinedInIndexSignature(stringType)
                }
                return stringType
            }
            return .none
        }
        let arrayElementType = getIndexTypeOfType(arrayType, numberType)
        if hasStringConstituent && arrayElementType.exists {
            // This is just an optimization for the case where arrayOrStringType is string | string[]
            if arrayElementType.flags.has(.stringLike) && compilerOptions.noUncheckedIndexedAccess != .true {
                return stringType
            }
            if possibleOutOfBounds {
                return getUnionTypeEx(.of(arrayElementType, stringType, undefinedType), .subtype, .none, .none)
            }
            return getUnionTypeEx(.of(arrayElementType, stringType), .subtype, .none, .none)
        }
        if use.has(.possiblyOutOfBounds) {
            return includeUndefinedInIndexSignature(arrayElementType)
        }
        return arrayElementType
    }

    // Gets the requested "iteration type" from a type that is either `Iterable`-like, `Iterator`-like,
    // `IterableIterator`-like, or `Generator`-like (for a non-async generator); or `AsyncIterable`-like,
    // `AsyncIterator`-like, `AsyncIterableIterator`-like, or `AsyncGenerator`-like (for an async generator).
    func getIterationTypeOfGeneratorFunctionReturnType(_ typeKind: IterationTypeKind, _ returnType: Type, _ isAsyncGenerator: Bool) -> Type {
        if isTypeAny(returnType) {
            return .none
        }
        let iterationTypes = getIterationTypesOfGeneratorFunctionReturnType(returnType, isAsyncGenerator)
        return iterationTypes.getType(typeKind)
    }

    func getIterationTypesOfGeneratorFunctionReturnType(_ t: Type, _ isAsyncGenerator: Bool) -> IterationTypes {
        if isTypeAny(t) {
            return IterationTypes(yieldType: anyType, returnType: anyType, nextType: anyType)
        }
        let use: IterationUse = isAsyncGenerator ? .asyncGeneratorReturnType : .generatorReturnType
        let resolver: IterationTypesResolver! = isAsyncGenerator ? asyncIterationTypesResolver : syncIterationTypesResolver
        let result = getIterationTypesOfIterable(t, use, .none)
        if result.hasTypes {
            return result
        }
        return getIterationTypesOfIterator(t, resolver, .none, nil)
    }

    // Gets the requested "iteration type" from an `Iterable`-like or `AsyncIterable`-like type.
    func getIterationTypeOfIterable(_ use: IterationUse, _ typeKind: IterationTypeKind, _ inputType: Type, _ errorNode: Node) -> Type {
        if isTypeAny(inputType) {
            return .none
        }
        let iterationTypes = getIterationTypesOfIterable(inputType, use, errorNode)
        return iterationTypes.getType(typeKind)
    }

    // Gets the *yield*, *return*, and *next* types from an `Iterable`-like or `AsyncIterable`-like type.
    //
    // At every level that involves analyzing return types of signatures, we union the return types of all the signatures.
    //
    // Another thing to note is that at any step of this process, we could run into a dead end,
    // meaning either the property is missing, or we run into the anyType. If either of these things
    // happens, we return a default `IterationTypes{}` to signal that we could not find the iteration type.
    // If a property is missing, and the previous step did not result in `any`, then we also give an error
    // if the caller requested it. Then the caller can decide what to do in the case where there is no
    // iterated type.
    //
    // For a **for-of** statement, `yield*` (in a normal generator), spread, array
    // destructuring, or normal generator we will only ever look for a `[Symbol.iterator]()`
    // method.
    //
    // For an async generator we will only ever look at the `[Symbol.asyncIterator]()` method.
    //
    // For a **for-await-of** statement or a `yield*` in an async generator we will look for
    // the `[Symbol.asyncIterator]()` method first, and then the `[Symbol.iterator]()` method.
    func getIterationTypesOfIterable(_ t: Type, _ use: IterationUse, _ errorNode: Node) -> IterationTypes {
        var t = t
        t = getReducedType(t)
        if isTypeAny(t) {
            return IterationTypes(yieldType: anyType, returnType: anyType, nextType: anyType)
        }
        let key = IterationTypesKey(typeId: t.id, use: use & .cacheFlags)
        // If we are reporting errors and encounter a cached `noIterationTypes`, we should ignore the cached value and continue as if nothing was cached.
        // In addition, we should not cache any new results for this call.
        var noCache = false
        if case let (cached, ok) = iterationTypesCache.lookup(key), ok {
            if let cached, errorNode.isNone || cached.hasTypes {
                return cached
            }
            noCache = true
        }
        let result = getIterationTypesOfIterableWorker(t, use, errorNode)
        if !noCache {
            iterationTypesCache[key] = result
        }
        return result
    }

    func getIterationTypesOfIterableWorker(_ t: Type, _ use: IterationUse, _ errorNode: Node) -> IterationTypes {
        if t.flags.has(.union) {
            var allIterationTypes: [IterationTypes] = []
            for constituent in t.types {
                let iterationTypes = getIterationTypesOfIterableWorker(constituent, use, .none)
                if !iterationTypes.hasTypes {
                    if errorNode.exists {
                        addDeferredDiagnostic({ [self] in
                            reportTypeNotIterableError(errorNode, t, use.has(.allowsAsyncIterablesFlag))
                        })
                    }
                    return IterationTypes()
                }
                allIterationTypes.append(iterationTypes)
            }
            return combineIterationTypes(allIterationTypes)
        }
        let diags = Out<[Diagnostic]>(.none)
        if use.has(.allowsAsyncIterablesFlag) {
            var iterationTypes = getIterationTypesOfIterableFast(t, asyncIterationTypesResolver)
            if iterationTypes.hasTypes {
                if use.has(.forOfFlag) {
                    return getAsyncFromSyncIterationTypes(iterationTypes, errorNode)
                }
                return iterationTypes
            }
            iterationTypes = getIterationTypesOfIterableSlow(t, asyncIterationTypesResolver, errorNode, diags)
            if iterationTypes.hasTypes {
                if !diags.value.isEmpty {
                    for d in diags.value {
                        addDiagnostic(d)
                    }
                }
                return iterationTypes
            }
        }
        if use.has(.allowsSyncIterablesFlag) {
            var iterationTypes = getIterationTypesOfIterableFast(t, syncIterationTypesResolver)
            if iterationTypes.hasTypes {
                if use.has(.allowsAsyncIterablesFlag) {
                    return getAsyncFromSyncIterationTypes(iterationTypes, errorNode)
                }
                return iterationTypes
            }
            iterationTypes = getIterationTypesOfIterableSlow(t, syncIterationTypesResolver, errorNode, diags)
            if iterationTypes.hasTypes {
                if !diags.value.isEmpty {
                    for d in diags.value {
                        addDiagnostic(d)
                    }
                }
                if use.has(.allowsAsyncIterablesFlag) {
                    return getAsyncFromSyncIterationTypes(iterationTypes, errorNode)
                }
                return iterationTypes
            }
        }
        if errorNode.exists {
            // We defer the diagnostic because TypeToString may attempt to resolve symbols that are already being
            // resolved, possibly causing circularities.
            addDeferredDiagnostic({ [self] in
                let diagnostic: Diagnostic! = reportTypeNotIterableError(errorNode, t, use.has(.allowsAsyncIterablesFlag))
                for d in diags.value {
                    diagnostic.addRelatedInfo(d)
                }
            })
        }
        return IterationTypes()
    }

    func getIterationTypesOfIterableFast(_ t: Type, _ r: IterationTypesResolver!) -> IterationTypes {
        // As an optimization, if the type is an instantiation of the following global type, then
        // just grab its related type arguments:
        // - `Iterable<T, TReturn, TNext>` or `AsyncIterable<T, TReturn, TNext>`
        // - `IteratorObject<T, TReturn, TNext>` or `AsyncIteratorObject<T, TReturn, TNext>`
        // - `IterableIterator<T, TReturn, TNext>` or `AsyncIterableIterator<T, TReturn, TNext>`
        // - `Generator<T, TReturn, TNext>` or `AsyncGenerator<T, TReturn, TNext>`
        if isReferenceToType(t, r.getGlobalIterableType()) || isReferenceToType(t, r.getGlobalIteratorObjectType()) || isReferenceToType(t, r.getGlobalIterableIteratorType()) || isReferenceToType(t, r.getGlobalGeneratorType()) {
            let typeArguments = getTypeArguments(t)
            return r.getResolvedIterationTypes(typeArguments[0], typeArguments[1], typeArguments[2])
        }
        // As an optimization, if the type is an instantiation of one of the following global types, then
        // just grab the related type argument:
        // - `ArrayIterator<T>`
        // - `MapIterator<T>`
        // - `SetIterator<T>`
        // - `StringIterator<T>`
        // - `ReadableStreamAsyncIterator<T>`
        if isReferenceToSomeType(t, r.getGlobalBuiltinIteratorTypes()) {
            return r.getResolvedIterationTypes(getTypeArguments(t)[0], getBuiltinIteratorReturnType(), unknownType)
        }
        return IterationTypes()
    }

    func isReferenceToType(_ t: Type, _ target: Type) -> Bool {
        return t.exists && t.objectFlags.has(.reference) && t.target == target
    }

    func isReferenceToSomeType(_ t: Type, _ targets: Slice<Type>) -> Bool {
        return t.exists && t.objectFlags.has(.reference) && targets.contains(t.target)
    }

    func getBuiltinIteratorReturnType() -> Type {
        return strictBuiltinIteratorReturn ? undefinedType : anyType
    }

    func combineIterationTypes(_ iterationTypes: [IterationTypes]) -> IterationTypes {
        return IterationTypes(yieldType: getIterationTypeUnion(iterationTypes, { t in t.yieldType }), returnType: getIterationTypeUnion(iterationTypes, { t in t.returnType }), nextType: getIterationTypeUnion(iterationTypes, { t in t.nextType }))
    }

    func getIterationTypeUnion(_ iterationTypes: [IterationTypes], _ f: (IterationTypes) -> Type) -> Type {
        let types = Slice(iterationTypes.map(f).filter(\.exists))
        if types.isEmpty {
            return .none
        }
        return getUnionType(types)
    }

    func getAsyncFromSyncIterationTypes(_ iterationTypes: IterationTypes, _ errorNode: Node) -> IterationTypes {
        if !iterationTypes.hasTypes || iterationTypes.yieldType == anyType && iterationTypes.returnType == anyType && iterationTypes.nextType == anyType {
            return iterationTypes
        }
        // if we're requesting diagnostics, report errors for a missing `Awaited<T>`.
        if errorNode.exists {
            getGlobalAwaitedSymbol()
        }
        return IterationTypes(yieldType: getAwaitedTypeEx(iterationTypes.yieldType, errorNode, nil).or(anyType), returnType: getAwaitedTypeEx(iterationTypes.returnType, errorNode, nil).or(anyType), nextType: iterationTypes.nextType)
    }

    // Gets the *yield*, *return*, and *next* types of an `Iterable`-like or `AsyncIterable`-like
    // type from its members.
    //
    // If we successfully found the *yield*, *return*, and *next* types, an `IterationTypes` with non-nil
    // members is returned. Otherwise, a default `IterationTypes{}` is returned.
    //
    // NOTE: You probably don't want to call this directly and should be calling
    // `getIterationTypesOfIterable` instead.
    func getIterationTypesOfIterableSlow(_ t: Type, _ r: IterationTypesResolver!, _ errorNode: Node, _ diagnosticOutput: Out<[Diagnostic]>!) -> IterationTypes {
        if case let method = getPropertyOfType(t, getPropertyNameForKnownSymbolName(r.iteratorSymbolName)), method.exists, !method.flags.has(.optional) {
            let methodType = getTypeOfSymbol(method)
            if isTypeAny(methodType) {
                return IterationTypes(yieldType: anyType, returnType: anyType, nextType: anyType)
            }
            let allSignatures = getSignaturesOfType(methodType, .call)
            let validSignatures = allSignatures.filtered({ sig in getMinArgumentCount(sig) == 0 })
            if !validSignatures.isEmpty {
                let iteratorType = getIntersectionType(validSignatures.mapped(getReturnTypeOfSignature))
                return getIterationTypesOfIteratorWorker(iteratorType, r, errorNode, diagnosticOutput)
            }
            if errorNode.exists && !allSignatures.isEmpty {
                checkTypeAssignableToEx(t, r.getGlobalIterableTypeChecked(), errorNode, nil, diagnosticOutput)
            }
        }
        return IterationTypes()
    }

    // Gets the *yield*, *return*, and *next* types from an `Iterator`-like or `AsyncIterator`-like type.
    //
    // If we successfully found the *yield*, *return*, and *next* types, an `IterationTypes` with non-nil
    // members is returned. Otherwise, a default `IterationTypes{}` is returned.
    func getIterationTypesOfIterator(_ t: Type, _ r: IterationTypesResolver!, _ errorNode: Node, _ diagnosticOutput: Out<[Diagnostic]>!) -> IterationTypes {
        return getIterationTypesOfIteratorWorker(t, r, errorNode, diagnosticOutput)
    }

    // Gets the *yield*, *return*, and *next* types from an `Iterator`-like or `AsyncIterator`-like type.
    //
    // If we successfully found the *yield*, *return*, and *next* types, an `IterationTypes` with non-nil
    // members is returned. Otherwise, a default `IterationTypes{}` is returned.
    //
    // NOTE: You probably don't want to call this directly and should be calling `getIterationTypesOfIterator` instead.
    func getIterationTypesOfIteratorWorker(_ t: Type, _ r: IterationTypesResolver!, _ errorNode: Node, _ diagnosticOutput: Out<[Diagnostic]>!) -> IterationTypes {
        if isTypeAny(t) {
            return IterationTypes(yieldType: anyType, returnType: anyType, nextType: anyType)
        }
        let iterationTypes = getIterationTypesOfIteratorFast(t, r)
        if iterationTypes.hasTypes {
            return iterationTypes
        }
        return getIterationTypesOfIteratorSlow(t, r, errorNode, diagnosticOutput)
    }

    func getIterationTypesOfIteratorFast(_ t: Type, _ r: IterationTypesResolver!) -> IterationTypes {
        // As an optimization, if the type is an instantiation of the following global type, then
        // just grab its related type arguments:
        // - `Iterable<T, TReturn, TNext>` or `AsyncIterable<T, TReturn, TNext>`
        // - `IteratorObject<T, TReturn, TNext>` or `AsyncIteratorObject<T, TReturn, TNext>`
        // - `IterableIterator<T, TReturn, TNext>` or `AsyncIterableIterator<T, TReturn, TNext>`
        // - `Generator<T, TReturn, TNext>` or `AsyncGenerator<T, TReturn, TNext>`
        if isReferenceToType(t, r.getGlobalIteratorType()) || isReferenceToType(t, r.getGlobalIteratorObjectType()) || isReferenceToType(t, r.getGlobalIterableIteratorType()) || isReferenceToType(t, r.getGlobalGeneratorType()) {
            let typeArguments = getTypeArguments(t)
            return r.getResolvedIterationTypes(typeArguments[0], typeArguments[1], typeArguments[2])
        }
        // As an optimization, if the type is an instantiation of one of the following global types, then
        // just grab the related type argument:
        // - `ArrayIterator<T>`
        // - `MapIterator<T>`
        // - `SetIterator<T>`
        // - `StringIterator<T>`
        // - `ReadableStreamAsyncIterator<T>`
        if isReferenceToSomeType(t, r.getGlobalBuiltinIteratorTypes()) {
            return r.getResolvedIterationTypes(getTypeArguments(t)[0], getBuiltinIteratorReturnType(), unknownType)
        }
        return IterationTypes()
    }

    func getIterationTypesOfIteratorSlow(_ t: Type, _ r: IterationTypesResolver!, _ errorNode: Node, _ diagnosticOutput: Out<[Diagnostic]>!) -> IterationTypes {
        return combineIterationTypes(.of(getIterationTypesOfMethod(t, r, Text("next"), errorNode, diagnosticOutput), getIterationTypesOfMethod(t, r, Text("return"), errorNode, diagnosticOutput), getIterationTypesOfMethod(t, r, Text("throw"), errorNode, diagnosticOutput)))
    }

    func getIterationTypesOfMethod(_ t: Type, _ resolver: IterationTypesResolver!, _ methodName: Text, _ errorNode: Node, _ diagnosticOutput: Out<[Diagnostic]>!) -> IterationTypes {
        let method = getPropertyOfType(t, methodName)
        // Ignore 'return' or 'throw' if they are missing.
        if method.isNone && methodName != "next" {
            return IterationTypes()
        }
        var methodType: Type = .none
        if method.exists && !(methodName == "next" && method.flags.has(.optional)) {
            if methodName == "next" {
                methodType = getTypeOfSymbol(method)
            } else {
                methodType = getTypeWithFacts(getTypeOfSymbol(method), .neUndefinedOrNull)
            }
        }
        if isTypeAny(methodType) {
            return IterationTypes(yieldType: anyType, returnType: anyType, nextType: anyType)
        }
        // Both async and non-async iterators *must* have a `next` method.
        var methodSignatures: Slice<Signature> = .none
        if methodType.exists {
            methodSignatures = getSignaturesOfType(methodType, .call)
        }
        if methodSignatures.isEmpty {
            if errorNode.exists {
                let diagnostic: Message! = methodName == "next" ? resolver.mustHaveANextMethodDiagnostic : resolver.mustBeAMethodDiagnostic
                reportDiagnostic(newDiagnosticForNode(errorNode, diagnostic, [.string(methodName)]), diagnosticOutput)
            }
            return IterationTypes()
        }
        // If the method signature comes exclusively from the global iterator or generator type,
        // create iteration types from its type arguments like `getIterationTypesOfIteratorFast`
        // does (so as to remove `undefined` from the next and return types). We arrive here when
        // a contextual type for a generator was not a direct reference to one of those global types,
        // but looking up `methodType` referred to one of them (and nothing else). E.g., in
        // `interface SpecialIterator extends Iterator<number> {}`, `SpecialIterator` is not a
        // reference to `Iterator`, but its `next` member derives exclusively from `Iterator`.
        if methodSignatures.count == 1 && methodType.symbol.exists {
            let globalGeneratorType = resolver.getGlobalGeneratorType()
            let globalIteratorType = resolver.getGlobalIteratorType()
            let isGeneratorMethod = globalGeneratorType.symbol.exists && globalGeneratorType.symbol.members[methodName] == methodType.symbol
            let isIteratorMethod = !isGeneratorMethod && globalIteratorType.symbol.exists && globalIteratorType.symbol.members[methodName] == methodType.symbol
            if isGeneratorMethod || isIteratorMethod {
                let typeParameters = (isGeneratorMethod ? globalGeneratorType : globalIteratorType).typeParameters
                let mapper = methodType.mapper
                var nextType: Type = .none
                if methodName == "next" {
                    nextType = getMappedType(typeParameters[2], mapper)
                }
                return IterationTypes(yieldType: getMappedType(typeParameters[0], mapper), returnType: getMappedType(typeParameters[1], mapper), nextType: nextType)
            }
        }
        // Extract the first parameter and return type of each signature.
        var methodParameterTypes: Slice<Type> = .none
        var methodReturnTypes: Slice<Type> = .none
        for signature in methodSignatures {
            if methodName != "throw" && !signature.parameters.isEmpty {
                methodParameterTypes.append(getTypeAtPosition(signature, 0))
            }
            methodReturnTypes.append(getReturnTypeOfSignature(signature))
        }
        // Resolve the *next* or *return* type from the first parameter of a `next()` or
        // `return()` method, respectively.
        var returnTypes: Slice<Type> = .none
        var nextType: Type = .none
        if methodName != "throw" {
            var methodParameterType: Type = .none
            if methodParameterTypes.exists {
                methodParameterType = getUnionType(methodParameterTypes)
            } else {
                methodParameterType = unknownType
            }
            if methodName == "next" {
                // The value of `next(value)` is *not* awaited by async generators
                nextType = methodParameterType
            } else if methodName == "return" {
                // The value of `return(value)` *is* awaited by async generators
                let resolvedMethodParameterType = resolver.resolveIterationType(methodParameterType, errorNode).or(anyType)
                returnTypes.append(resolvedMethodParameterType)
            }
        }
        // Resolve the *yield* and *return* types from the return type of the method (i.e. `IteratorResult`)
        var yieldType: Type = .none
        var methodReturnType: Type = .none
        if methodReturnTypes.exists {
            methodReturnType = getIntersectionType(methodReturnTypes)
        } else {
            methodReturnType = neverType
        }
        let resolvedMethodReturnType = resolver.resolveIterationType(methodReturnType, errorNode).or(anyType)
        let iterationTypes = getIterationTypesOfIteratorResult(resolvedMethodReturnType)
        if !iterationTypes.hasTypes {
            if errorNode.exists {
                reportDiagnostic(newDiagnosticForNode(errorNode, resolver.mustHaveAValueDiagnostic, [.string(methodName)]), diagnosticOutput)
            }
            yieldType = anyType
            returnTypes.append(anyType)
        } else {
            yieldType = iterationTypes.yieldType
            returnTypes.append(iterationTypes.returnType)
        }
        return IterationTypes(yieldType: yieldType, returnType: getUnionType(returnTypes), nextType: nextType)
    }

    // Gets the *yield* and *return* types of an `IteratorResult`-like type.
    //
    // If we are unable to determine a *yield* or a *return* type, `noIterationTypes` is
    // returned to indicate to the caller that it should handle the error. Otherwise, an
    // `IterationTypes` record is returned.
    func getIterationTypesOfIteratorResult(_ t: Type) -> IterationTypes {
        if isTypeAny(t) {
            return IterationTypes(yieldType: anyType, returnType: anyType, nextType: anyType)
        }
        // As an optimization, if the type is an instantiation of one of the global `IteratorYieldResult<T>`
        // or `IteratorReturnResult<TReturn>` types, then just grab its type argument.
        if isReferenceToType(t, getGlobalIteratorYieldResultType()) {
            return IterationTypes(yieldType: getTypeArguments(t)[0], returnType: .none, nextType: .none)
        }
        if isReferenceToType(t, getGlobalIteratorReturnResultType()) {
            return IterationTypes(yieldType: .none, returnType: getTypeArguments(t)[0], nextType: .none)
        }
        // Choose any constituents that can produce the requested iteration type.
        let yieldIteratorResult = filterType(t, isYieldIteratorResult)
        var yieldType: Type = .none
        if yieldIteratorResult != neverType {
            yieldType = getTypeOfPropertyOfType(yieldIteratorResult, SymbolName.value)
        }
        let returnIteratorResult = filterType(t, isReturnIteratorResult)
        var returnType: Type = .none
        if returnIteratorResult != neverType {
            returnType = getTypeOfPropertyOfType(returnIteratorResult, SymbolName.value)
        }
        if yieldType.isNone && returnType.isNone {
            return IterationTypes()
        }
        // From https://tc39.github.io/ecma262/#sec-iteratorresult-interface
        // > ... If the iterator does not have a return value, `value` is `undefined`. In that case, the
        // > `value` property may be absent from the conforming object if it does not inherit an explicit
        // > `value` property.
        return IterationTypes(yieldType: yieldType, returnType: returnType.or(voidType), nextType: .none)
    }

    func isYieldIteratorResult(_ t: Type) -> Bool {
        return isIteratorResult(t, .yield)
    }

    func isReturnIteratorResult(_ t: Type) -> Bool {
        return isIteratorResult(t, .return)
    }

    func isIteratorResult(_ t: Type, _ kind: IterationTypeKind) -> Bool {
        // From https://tc39.github.io/ecma262/#sec-iteratorresult-interface:
        // > [done] is the result status of an iterator `next` method call. If the end of the iterator was reached `done` is `true`.
        // > If the end was not reached `done` is `false` and a value is available.
        // > If a `done` property (either own or inherited) does not exist, it is consider to have the value `false`.
        let doneType = getTypeOfPropertyOfType(t, SymbolName.done).or(falseType)
        return isTypeAssignableTo(kind == .yield ? falseType : trueType, doneType)
    }

    @discardableResult
    func reportTypeNotIterableError(_ errorNode: Node, _ t: Type, _ allowAsyncIterables: Bool) -> Diagnostic! {
        var message: Message!
        if allowAsyncIterables {
            message = .type_0_must_have_a_Symbol_asyncIterator_method_that_returns_an_async_iterator
        } else {
            message = .type_0_must_have_a_Symbol_iterator_method_that_returns_an_iterator
        }
        let suggestAwait = getAwaitedTypeOfPromise(t).exists || (!allowAsyncIterables && errorNode.parent.kind == .forOfStatement && errorNode.parent.expression == errorNode && getGlobalAsyncIterableType() != emptyGenericType && isTypeAssignableTo(t, createTypeFromGenericGlobalType(getGlobalAsyncIterableType(), .of(anyType, anyType, anyType))))
        return errorAndMaybeSuggestAwait(errorNode, suggestAwait, message, [.string(typeToString(t))])
    }

    func getIterationDiagnosticDetails(_ use: IterationUse, _ inputType: Type, _ allowsStrings: Bool) -> (Message?, Bool) {
        let yieldType = getIterationTypeOfIterable(use, .yield, inputType, .none)
        if yieldType.exists {
            return (.type_0_can_only_be_iterated_through_when_using_the_downlevelIteration_flag_or_with_a_target_of_es2015_or_higher, false)
        }
        if inputType.symbol.exists && isES2015OrLaterIterable(inputType.symbol.name) {
            return (.type_0_can_only_be_iterated_through_when_using_the_downlevelIteration_flag_or_with_a_target_of_es2015_or_higher, true)
        }
        if allowsStrings {
            return (.type_0_is_not_an_array_type_or_a_string_type, true)
        }
        return (.type_0_is_not_an_array_type, true)
    }
}
