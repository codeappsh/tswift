extension Checker {
    func getInferenceState() -> InferenceState {
        var n = freeinferenceState
        if n.isNone {
            n = InferenceState.make(visited: .make())
        }
        freeinferenceState = n.next
        return n
    }

    func putInferenceState(_ n: InferenceState) {
        n.visited.removeAll()
        (n.inferences, n.sourceStack, n.targetStack) = (n.inferences.emptied, n.sourceStack.emptied, n.targetStack.emptied)
        (n.originalSource, n.originalTarget, n.propagationType) = (.none, .none, .none)
        (n.priority, n.inferencePriority, n.expandingFlags) = (.none, .none, .none)
        (n.contravariant, n.bivariant) = (false, false)
        n.next = freeinferenceState
        freeinferenceState = n
    }

    func inferTypes(_ inferences: Slice<InferenceInfo>, _ originalSource: Type, _ originalTarget: Type, _ priority: InferencePriority, _ contravariant: Bool) {
        let n = getInferenceState()
        n.inferences = inferences
        n.originalSource = originalSource
        n.originalTarget = originalTarget
        n.priority = priority
        n.inferencePriority = .maxValue
        n.contravariant = contravariant
        inferFromTypes(n, originalSource, originalTarget)
        putInferenceState(n)
    }

    func inferFromTypes(_ n: InferenceState, _ source: Type, _ target: Type) {
        var source = source
        var target = target
        if !couldContainTypeVariables(target) || isNoInferType(target) {
            return
        }
        if source == wildcardType || source == blockedStringType {
            // We are inferring from an 'any' type. We want to infer this type for every type parameter
            // referenced in the target type, so we record it as the propagation type and infer from the
            // target to itself. Then, as we find candidates we substitute the propagation type.
            let savePropagationType = n.propagationType
            n.propagationType = source
            inferFromTypes(n, target, target)
            n.propagationType = savePropagationType
            return
        }
        if source.alias.exists && target.alias.exists && source.alias.symbol == target.alias.symbol {
            if !source.alias.typeArguments.isEmpty || !target.alias.typeArguments.isEmpty {
                invokeOnce(n, source, target, { $0!.inferFromAliasTypeArguments($1, $2, $3) })
            }
            // And if there weren't any type arguments, there's no reason to run inference as the types must be the same.
            return
        }
        if source == target && source.flags.has(.unionOrIntersection) {
            // When source and target are the same union or intersection type, just relate each constituent
            // type to itself.
            for t in source.types {
                inferFromTypes(n, t, t)
            }
            return
        }
        if target.flags.has(.union) {
            var sourceTypes: Slice<Type> = .none
            if source.flags.has(.union) {
                sourceTypes = source.types
            } else {
                sourceTypes = .of(source)
            }
            // First, infer between identically matching source and target constituents and remove the
            // matching types.
            let (tempSources, tempTargets) = inferFromMatchingTypes(n, sourceTypes, target.types, { $0!.isTypeOrBaseIdenticalTo($1, $2) }, false)
            // Next, infer between closely matching source and target constituents and remove
            // the matching types. Types closely match when they are instantiations of the same
            // object type or instantiations of the same type alias.
            let (sources, targets) = inferFromMatchingTypes(n, tempSources, tempTargets, { $0!.isTypeCloselyMatchedBy($1, $2) }, true)
            if targets.isEmpty {
                return
            }
            target = getUnionType(targets)
            if sources.isEmpty {
                // All source constituents have been matched and there is nothing further to infer from.
                // However, simply making no inferences is undesirable because it could ultimately mean
                // inferring a type parameter constraint. Instead, make a lower priority inference from
                // the full source to whatever remains in the target. For example, when inferring from
                // string to 'string | T', make a lower priority inference of string for T.
                inferWithPriority(n, source, target, .nakedTypeVariable)
                return
            }
            source = getUnionType(sources)
        } else if target.flags.has(.intersection) && !target.types.every(isNonGenericObjectType) {
            // We reduce intersection types unless they're simple combinations of object types. For example,
            // when inferring from 'string[] & { extra: any }' to 'string[] & T' we want to remove string[] and
            // infer { extra: any } for T. But when inferring to 'string[] & Iterable<T>' we want to keep the
            // string[] on the source side and infer string for T.
            if !source.flags.has(.union) {
                var sourceTypes: Slice<Type> = .none
                if source.flags.has(.intersection) {
                    sourceTypes = source.types
                } else {
                    sourceTypes = .of(source)
                }
                // Infer between identically matching source and target constituents and remove the matching types.
                let (sources, targets) = inferFromMatchingTypes(n, sourceTypes, target.types, { $0!.isTypeIdenticalTo($1, $2) }, false)
                if sources.isEmpty || targets.isEmpty {
                    return
                }
                source = getIntersectionType(sources)
                target = getIntersectionType(targets)
            }
        }
        if target.flags.has(.indexedAccess | .substitution) {
            if isNoInferType(target) {
                return
            }
            target = getActualTypeVariable(target)
        }
        if target.flags.has(.typeVariable) {
            // Skip inference if the source is "blocked", which is used by the language service to
            // prevent inference on nodes currently being edited.
            if isFromInferenceBlockedSource(source) {
                return
            }
            let inference = getInferenceInfoForType(n, target)
            if inference.exists {
                // If target is a type parameter, make an inference, unless the source type contains
                // a "non-inferrable" type. Types with this flag set are markers used to prevent inference.
                //
                // For example:
                //     - anyFunctionType is a wildcard type that's used to avoid contextually typing functions;
                //       it's internal, so should not be exposed to the user by adding it as a candidate.
                //     - autoType (and autoArrayType) is a special "any" used in control flow; like anyFunctionType,
                //       it's internal and should not be observable.
                //     - silentNeverType is returned by getInferredType when instantiating a generic function for
                //       inference (and a type variable has no mapping).
                //
                // This flag is infectious; if we produce Box<never> (where never is silentNeverType), Box<never> is
                // also non-inferrable.
                //
                // As a special case, also ignore nonInferrableAnyType, which is a special form of the any type
                // used as a stand-in for binding elements when they are being inferred.
                if source.objectFlags.has(.nonInferrableType) || source == nonInferrableAnyType {
                    return
                }
                if !inference.isFixed {
                    let candidate = n.propagationType.or(source)
                    if candidate == blockedStringType {
                        return
                    }
                    if n.priority < inference.priority {
                        inference.candidates = .none
                        inference.contraCandidates = .none
                        inference.topLevel = true
                        inference.priority = n.priority
                    }
                    if n.priority == inference.priority {
                        // We make contravariant inferences only if we are in a pure contravariant position,
                        // i.e. only if we have not descended into a bivariant position.
                        if n.contravariant && !n.bivariant {
                            if !inference.contraCandidates.contains(candidate) {
                                inference.contraCandidates.append(candidate)
                                clearCachedInferences(n.inferences)
                            }
                        } else if !inference.candidates.contains(candidate) {
                            inference.candidates.append(candidate)
                            clearCachedInferences(n.inferences)
                        }
                    }
                    if !n.priority.has(.returnType) && target.flags.has(.typeParameter) && inference.topLevel && !isTypeParameterAtTopLevel(n.originalTarget, target, 0) {
                        inference.topLevel = false
                        clearCachedInferences(n.inferences)
                    }
                }
                n.inferencePriority = min(n.inferencePriority, n.priority)
                return
            }
            // Infer to the simplified version of an indexed access, if possible, to (hopefully) expose more bare type parameters to the inference engine
            let simplified = getSimplifiedType(target, false)
            if simplified != target {
                inferFromTypes(n, source, simplified)
            } else if target.flags.has(.indexedAccess) {
                let indexType = getSimplifiedType(target.indexType, false)
                // Generally simplifications of instantiable indexes are avoided to keep relationship checking correct, however if our target is an access, we can consider
                // that key of that access to be "instantiated", since we're looking to find the infernce goal in any way we can.
                if indexType.flags.has(.instantiable) {
                    let simplified = distributeIndexOverObjectType(getSimplifiedType(target.objectType, false), indexType, false)
                    if simplified.exists && simplified != target {
                        inferFromTypes(n, source, simplified)
                    }
                }
            }
        }
        if source.objectFlags.has(.reference) && target.objectFlags.has(.reference) && (source.target == target.target || isArrayType(source) && isArrayType(target)) && !(source.node.exists && target.node.exists) {
            // If source and target are references to the same generic type, infer from type arguments
            invokeOnce(n, source, target, { $0!.inferFromReferenceTypeArguments($1, $2, $3) })
        } else if source.flags.has(.index) && target.flags.has(.index) {
            inferFromContravariantTypes(n, source.target, target.target)
        } else if (isLiteralType(source) || source.flags.has(.string)) && target.flags.has(.index) {
            let empty = createEmptyObjectTypeFromStringLiteral(source)
            inferFromContravariantTypesWithPriority(n, empty, target.target, .literalKeyof)
        } else if source.flags.has(.indexedAccess) && target.flags.has(.indexedAccess) {
            inferFromTypes(n, source.objectType, target.objectType)
            inferFromTypes(n, source.indexType, target.indexType)
        } else if source.flags.has(.stringMapping) && target.flags.has(.stringMapping) {
            if source.symbol == target.symbol {
                inferFromTypes(n, source.target, target.target)
            }
        } else if source.flags.has(.substitution) {
            inferFromTypes(n, source.baseType, target)
            // Make substitute inference at a lower priority
            inferWithPriority(n, getSubstitutionIntersection(source), target, .substituteSource)
        } else if target.flags.has(.conditional) {
            invokeOnce(n, source, target, { $0!.inferToConditionalType($1, $2, $3) })
        } else if target.flags.has(.unionOrIntersection) {
            inferToMultipleTypes(n, source, target.types, target.flags)
        } else if source.flags.has(.union) {
            // Source is a union or intersection type, infer from each constituent type
            for sourceType in source.types {
                inferFromTypes(n, sourceType, target)
            }
        } else if target.flags.has(.templateLiteral) {
            inferToTemplateLiteralType(n, source, target)
        } else {
            source = getReducedType(source)
            if isGenericMappedType(source) && isGenericMappedType(target) {
                invokeOnce(n, source, target, { $0!.inferFromGenericMappedTypes($1, $2, $3) })
            }
            if !(n.priority.has(.noConstraints) && source.flags.has(.intersection | .instantiable)) {
                let apparentSource = getApparentType(source)
                // getApparentType can return _any_ type, since an indexed access or conditional may simplify to any other type.
                // If that occurs and it doesn't simplify to an object or intersection, we'll need to restart `inferFromTypes`
                // with the simplified source.
                if apparentSource != source && !apparentSource.flags.has(.object | .intersection) {
                    inferFromTypes(n, apparentSource, target)
                    return
                }
                source = apparentSource
            }
            if source.flags.has(.object | .intersection) {
                invokeOnce(n, source, target, { $0!.inferFromObjectTypes($1, $2, $3) })
            }
        }
    }

    func inferFromAliasTypeArguments(_ n: InferenceState, _ source: Type, _ target: Type) {
        // Source and target are types originating in the same generic type alias declaration.
        // Simply infer from source type arguments to target type arguments, with defaults applied.
        let params = typeAliasLinks.get(source.alias.symbol).typeParameters
        let minParams = getMinTypeArgumentCount(params)
        let nodeIsInJsFile = source.alias.symbol.valueDeclaration.isInJavaScriptFile
        let sourceTypes = fillMissingTypeArguments(source.alias.typeArguments, params, minParams, nodeIsInJsFile)
        let targetTypes = fillMissingTypeArguments(target.alias.typeArguments, params, minParams, nodeIsInJsFile)
        inferFromTypeArguments(n, sourceTypes, targetTypes, getAliasVariances(source.alias.symbol))
    }

    func inferFromReferenceTypeArguments(_ n: InferenceState, _ source: Type, _ target: Type) {
        inferFromTypeArguments(n, getTypeArguments(source), getTypeArguments(target), getVariances(source.target))
    }

    func inferFromTypeArguments(_ n: InferenceState, _ sourceTypes: Slice<Type>, _ targetTypes: Slice<Type>, _ variances: Slice<VarianceFlags>) {
        for i in 0..<min(sourceTypes.count, targetTypes.count) {
            if i < variances.count && variances[i] & .varianceMask == .contravariant {
                inferFromContravariantTypes(n, sourceTypes[i], targetTypes[i])
            } else {
                inferFromTypes(n, sourceTypes[i], targetTypes[i])
            }
        }
    }

    func inferWithPriority(_ n: InferenceState, _ source: Type, _ target: Type, _ newPriority: InferencePriority) {
        let savePriority = n.priority
        n.priority |= newPriority
        inferFromTypes(n, source, target)
        n.priority = savePriority
    }

    func inferFromContravariantTypesWithPriority(_ n: InferenceState, _ source: Type, _ target: Type, _ newPriority: InferencePriority) {
        let savePriority = n.priority
        n.priority |= newPriority
        inferFromContravariantTypes(n, source, target)
        n.priority = savePriority
    }

    func inferFromContravariantTypes(_ n: InferenceState, _ source: Type, _ target: Type) {
        n.contravariant = !n.contravariant
        inferFromTypes(n, source, target)
        n.contravariant = !n.contravariant
    }

    func inferFromContravariantTypesIfStrictFunctionTypes(_ n: InferenceState, _ source: Type, _ target: Type) {
        if strictFunctionTypes || n.priority.has(.alwaysStrict) {
            inferFromContravariantTypes(n, source, target)
        } else {
            inferFromTypes(n, source, target)
        }
    }

    // Ensure an inference action is performed only once for the given source and target types.
    // This includes two things:
    // Avoiding inferring between the same pair of source and target types,
    // and avoiding circularly inferring between source and target types.
    // For an example of the last, consider if we are inferring between source type
    // `type Deep<T> = { next: Deep<Deep<T>> }` and target type `type Loop<U> = { next: Loop<U> }`.
    // We would then infer between the types of the `next` property: `Deep<Deep<T>>` = `{ next: Deep<Deep<Deep<T>>> }` and `Loop<U>` = `{ next: Loop<U> }`.
    // We will then infer again between the types of the `next` property:
    // `Deep<Deep<Deep<T>>>` and `Loop<U>`, and so on, such that we would be forever inferring
    // between instantiations of the same types `Deep` and `Loop`.
    // In particular, we would be inferring from increasingly deep instantiations of `Deep` to `Loop`,
    // such that we would go on inferring forever, even though we would never infer
    // between the same pair of types.
    func invokeOnce(_ n: InferenceState, _ source: Type, _ target: Type, _ action: (Checker?, InferenceState, Type, Type) -> Void) {
        let priority = UInt64(n.priority.raw) << 2 | (n.contravariant ? 2 : 0) | (n.bivariant ? 1 : 0)
        let key = TypeKey(source, target, priority)
        if case let (status, ok) = n.visited.lookup(key), ok {
            n.inferencePriority = min(n.inferencePriority, status)
            return
        }
        n.visited[key] = .circularity
        let saveInferencePriority = n.inferencePriority
        n.inferencePriority = .maxValue
        // We stop inferring and report a circularity if we encounter duplicate recursion identities on both
        // the source side and the target side.
        let saveExpandingFlags = n.expandingFlags
        n.sourceStack.append(source)
        n.targetStack.append(target)
        if isDeeplyNestedType(source, n.sourceStack, 2) {
            n.expandingFlags |= .source
        }
        if isDeeplyNestedType(target, n.targetStack, 2) {
            n.expandingFlags |= .target
        }
        if n.expandingFlags != .both {
            action(self, n, source, target)
        } else {
            n.inferencePriority = .circularity
        }
        n.targetStack = n.targetStack.prefix(n.targetStack.count - 1)
        n.sourceStack = n.sourceStack.prefix(n.sourceStack.count - 1)
        n.expandingFlags = saveExpandingFlags
        n.visited[key] = n.inferencePriority
        n.inferencePriority = min(n.inferencePriority, saveInferencePriority)
    }

    func inferFromMatchingTypes(_ n: InferenceState, _ sources: Slice<Type>, _ targets: Slice<Type>, _ matches: (Checker?, Type, Type) -> Bool, _ sort: Bool) -> (Slice<Type>, Slice<Type>) {
        var sources = sources
        var targets = targets
        var matchedSources: Slice<Type> = .none
        var matchedTargets: Slice<Type> = .none
        for t in targets {
            for s in sources {
                if matches(self, s, t) {
                    if !sort {
                        inferFromTypes(n, s, t)
                    }
                    matchedSources = matchedSources.appendingIfUnique(s)
                    matchedTargets = matchedTargets.appendingIfUnique(t)
                }
            }
        }
        if sort {
            // Sort target types by decreasing depth of generic instantiations. Intuitively, a successful
            // inference from a type argument with deeper nesting is of higher quality because we've stripped
            // away more layers of type instantiations that otherwise might skew the results. For example,
            // when inferring from string[] | string[][] to T[] | T[][], the inference of string we make from
            // relating string[][] to T[][] is of higher quality than the inference of string[] we make relating
            // string[][] to T[].
            matchedTargets.sort(compareTypesAndDepth)
            for t in matchedTargets {
                for s in matchedSources {
                    if matches(self, s, t) {
                        inferFromTypes(n, s, t)
                    }
                }
            }
        }
        if !matchedSources.isEmpty {
            sources = sources.filtered({ t in !matchedSources.contains(t) })
        }
        if !matchedTargets.isEmpty {
            targets = targets.filtered({ t in !matchedTargets.contains(t) })
        }
        return (sources, targets)
    }

    func inferToMultipleTypes(_ n: InferenceState, _ source: Type, _ targets: Slice<Type>, _ targetFlags: TypeFlags) {
        var typeVariableCount = 0
        if targetFlags.has(.union) {
            var nakedTypeVariable: Type = .none
            var sources: Slice<Type> = .none
            if source.flags.has(.union) {
                sources = source.types
            } else {
                sources = .of(source)
            }
            let matched = Slice<Bool>(zeros: sources.count)
            var inferenceCircularity = false
            // First infer to types that are not naked type variables. For each source type we
            // track whether inferences were made from that particular type to some target with
            // equal priority (i.e. of equal quality) to what we would infer for a naked type
            // parameter.
            for t in targets {
                if getInferenceInfoForType(n, t).exists {
                    nakedTypeVariable = t
                    typeVariableCount += 1
                } else {
                    for i in 0..<sources.count {
                        let saveInferencePriority = n.inferencePriority
                        n.inferencePriority = .maxValue
                        inferFromTypes(n, sources[i], t)
                        if n.inferencePriority == n.priority {
                            matched[i] = true
                        }
                        inferenceCircularity = inferenceCircularity || n.inferencePriority == .circularity
                        n.inferencePriority = min(n.inferencePriority, saveInferencePriority)
                    }
                }
            }
            if typeVariableCount == 0 {
                // If every target is an intersection of types containing a single naked type variable,
                // make a lower priority inference to that type variable. This handles inferring from
                // 'A | B' to 'T & (X | Y)' where we want to infer 'A | B' for T.
                let intersectionTypeVariable = getSingleTypeVariableFromIntersectionTypes(n, targets)
                if intersectionTypeVariable.exists {
                    inferWithPriority(n, source, intersectionTypeVariable, .nakedTypeVariable)
                }
                return
            }
            // If the target has a single naked type variable and no inference circularities were
            // encountered above (meaning we explored the types fully), create a union of the source
            // types from which no inferences have been made so far and infer from that union to the
            // naked type variable.
            if typeVariableCount == 1 && !inferenceCircularity {
                var unmatched: Slice<Type> = .none
                for (i, s) in sources.enumerated() {
                    if !matched[i] {
                        unmatched.append(s)
                    }
                }
                if !unmatched.isEmpty {
                    inferFromTypes(n, getUnionType(unmatched), nakedTypeVariable)
                    return
                }
            }
        } else {
            // We infer from types that are not naked type variables first so that inferences we
            // make from nested naked type variables and given slightly higher priority by virtue
            // of being first in the candidates array.
            for t in targets {
                if getInferenceInfoForType(n, t).exists {
                    typeVariableCount += 1
                } else {
                    inferFromTypes(n, source, t)
                }
            }
        }
        // Inferences directly to naked type variables are given lower priority as they are
        // less specific. For example, when inferring from Promise<string> to T | Promise<T>,
        // we want to infer string for T, not Promise<string> | string. For intersection types
        // we only infer to single naked type variables.
        if targetFlags.has(.intersection) && typeVariableCount == 1 || !targetFlags.has(.intersection) && typeVariableCount > 0 {
            for t in targets {
                if getInferenceInfoForType(n, t).exists {
                    inferWithPriority(n, source, t, .nakedTypeVariable)
                }
            }
        }
    }

    func inferToMultipleTypesWithPriority(_ n: InferenceState, _ source: Type, _ targets: Slice<Type>, _ targetFlags: TypeFlags, _ newPriority: InferencePriority) {
        let savePriority = n.priority
        n.priority |= newPriority
        inferToMultipleTypes(n, source, targets, targetFlags)
        n.priority = savePriority
    }

    func inferToConditionalType(_ n: InferenceState, _ source: Type, _ target: Type) {
        if source.flags.has(.conditional) {
            let source = getNonDistributedConditionalType(source)
            inferFromTypes(n, source.checkType, target.checkType)
            inferFromTypes(n, source.extendsType, target.extendsType)
            inferFromTypes(n, getTrueTypeFromConditionalType(source), getTrueTypeFromConditionalType(target))
            inferFromTypes(n, getFalseTypeFromConditionalType(source), getFalseTypeFromConditionalType(target))
        } else {
            let targetTypes = Slice<Type>.of(getTrueTypeFromConditionalType(target), getFalseTypeFromConditionalType(target))
            inferToMultipleTypesWithPriority(n, source, targetTypes, target.flags, n.contravariant ? .contravariantConditional : .none)
        }
    }

    func inferToTemplateLiteralType(_ n: InferenceState, _ source: Type, _ target: Type) {
        var source = source
        let matches = inferTypesFromTemplateLiteralType(source, target, compareTypesAssignable)
        let types = target.types
        // When the target template literal contains only placeholders (meaning that inference is intended to extract
        // single characters and remainder strings) and inference fails to produce matches, we want to infer 'never' for
        // each placeholder such that instantiation with the inferred value(s) produces 'never', a type for which an
        // assignment check will fail. If we make no inferences, we'll likely end up with the constraint 'string' which,
        // upon instantiation, would collapse all the placeholders to just 'string', and an assignment check might
        // succeed. That would be a pointless and confusing outcome.
        if !matches.isEmpty || target.texts.every({ s in s.isEmpty }) {
            for (i, target) in types.enumerated() {
                var source: Type = .none
                if !matches.isEmpty {
                    source = matches[i]
                } else {
                    source = neverType
                }
                // If we are inferring from a string literal type to a type variable whose constraint includes one of the
                // allowed template literal placeholder types, infer from a literal type corresponding to the constraint.
                if source.flags.has(.stringLiteral) && target.flags.has(.typeVariable) {
                    if case let inferenceContext = getInferenceInfoForType(n, target), inferenceContext.exists {
                        if case let constraint = getBaseConstraintOfType(inferenceContext.typeParameter), constraint.exists, !isTypeAny(constraint) {
                            var allTypeFlags = TypeFlags.none
                            for t in constraint.distributed {
                                allTypeFlags |= t.flags
                            }
                            // If the constraint contains `string`, we don't need to look for a more preferred type
                            if !allTypeFlags.has(.string) {
                                let str = getStringLiteralValue(source)
                                // If the type contains `number` or a number literal and the string isn't a valid number, exclude numbers
                                if allTypeFlags.has(.numberLike) && !isValidNumberString(str, true) {
                                    allTypeFlags &= ~.numberLike
                                }
                                // If the type contains `bigint` or a bigint literal and the string isn't a valid bigint, exclude bigints
                                if allTypeFlags.has(.bigIntLike) && !str.isBigInt(roundTrips: true) {
                                    allTypeFlags &= ~.bigIntLike
                                }
                                func choose(_ left: Type, _ right: Type) -> Type {
                                    if !right.flags.has(allTypeFlags) {
                                        return left
                                    } else if left.flags.has(.string) {
                                        return left
                                    } else if right.flags.has(.string) {
                                        return source
                                    } else if left.flags.has(.templateLiteral) {
                                        return left
                                    } else if right.flags.has(.templateLiteral) && isTypeMatchedByTemplateLiteralType(source, right, compareTypesAssignable) {
                                        return source
                                    } else if left.flags.has(.stringMapping) {
                                        return left
                                    } else if right.flags.has(.stringMapping) && str == applyStringMapping(right.symbol, str) {
                                        return source
                                    } else if left.flags.has(.stringLiteral) {
                                        return left
                                    } else if right.flags.has(.stringLiteral) && getStringLiteralValue(right) == str {
                                        return right
                                    } else if left.flags.has(.number) {
                                        return left
                                    } else if right.flags.has(.number) {
                                        return getNumberLiteralType(Double(javaScript: str))
                                    } else if left.flags.has(.enum) {
                                        return left
                                    } else if right.flags.has(.enum) {
                                        return getNumberLiteralType(Double(javaScript: str))
                                    } else if left.flags.has(.numberLiteral) {
                                        return left
                                    } else if right.flags.has(.numberLiteral) && getNumberLiteralValue(right) == Double(javaScript: str) {
                                        return right
                                    } else if left.flags.has(.bigInt) {
                                        return left
                                    } else if right.flags.has(.bigInt) {
                                        return parseBigIntLiteralType(str)
                                    } else if left.flags.has(.bigIntLiteral) {
                                        return left
                                    } else if right.flags.has(.bigIntLiteral) && getBigIntLiteralValue(right).text == str {
                                        return right
                                    } else if left.flags.has(.boolean) {
                                        return left
                                    } else if right.flags.has(.boolean) {
                                        if str == "true" {
                                            return trueType
                                        } else if str == "false" {
                                            return falseType
                                        } else {
                                            return booleanType
                                        }
                                    } else if left.flags.has(.booleanLiteral) {
                                        return left
                                    } else if right.flags.has(.booleanLiteral) && (getBooleanLiteralValue(right) ? Text("true") : Text("false")) == str {
                                        return right
                                    } else if left.flags.has(.undefined) {
                                        return left
                                    } else if right.flags.has(.undefined) && right.name == str {
                                        return right
                                    } else if left.flags.has(.null) {
                                        return left
                                    } else if right.flags.has(.null) && right.name == str {
                                        return right
                                    } else {
                                        return left
                                    }
                                }
                                var matchingType = neverType
                                for t in constraint.distributed {
                                    matchingType = choose(matchingType, t)
                                }
                                if !matchingType.flags.has(.never) {
                                    inferFromTypes(n, matchingType, target)
                                    continue
                                }
                            }
                        }
                    }
                }
                inferFromTypes(n, source, target)
            }
        }
    }

    func inferFromGenericMappedTypes(_ n: InferenceState, _ source: Type, _ target: Type) {
        // The source and target types are generic types { [P in S]: X } and { [P in T]: Y }, so we infer
        // from S to T and from X to Y.
        inferFromTypes(n, getConstraintTypeFromMappedType(source), getConstraintTypeFromMappedType(target))
        inferFromTypes(n, getTemplateTypeFromMappedType(source), getTemplateTypeFromMappedType(target))
        let sourceNameType = getNameTypeFromMappedType(source)
        let targetNameType = getNameTypeFromMappedType(target)
        if sourceNameType.exists && targetNameType.exists {
            inferFromTypes(n, sourceNameType, targetNameType)
        }
    }

    func inferFromObjectTypes(_ n: InferenceState, _ source: Type, _ target: Type) {
        if source.objectFlags.has(.reference) && target.objectFlags.has(.reference) && (source.target == target.target || isArrayType(source) && isArrayType(target)) {
            // If source and target are references to the same generic type, infer from type arguments
            inferFromReferenceTypeArguments(n, source, target)
            return
        }
        if isGenericMappedType(source) && isGenericMappedType(target) {
            inferFromGenericMappedTypes(n, source, target)
        }
        if target.objectFlags.has(.mapped) && target.declaration.nameType.isNone {
            let constraintType = getConstraintTypeFromMappedType(target)
            if inferToMappedType(n, source, target, constraintType) {
                return
            }
        }
        // Infer from the members of source and target only if the two types are possibly related
        if typesDefinitelyUnrelated(source, target) {
            return
        }
        if isArrayOrTupleType(source) {
            if isTupleType(target) {
                let sourceArity = getTypeReferenceArity(source)
                let targetArity = getTypeReferenceArity(target)
                let elementTypes = getTypeArguments(target)
                let elementInfos = target.targetTupleType.elementInfos
                // When source and target are tuple types with the same structure (fixed, variadic, and rest are matched
                // to the same kind in each position), simply infer between the element types.
                if isTupleType(source) && isTupleTypeStructureMatching(source, target) {
                    for i in 0..<targetArity {
                        inferFromTypes(n, getTypeArguments(source)[i], elementTypes[i])
                    }
                    return
                }
                var startLength = 0
                var endLength = 0
                if isTupleType(source) {
                    startLength = min(source.targetTupleType.fixedLength, target.targetTupleType.fixedLength)
                    if target.targetTupleType.combinedFlags.has(.variable) {
                        endLength = min(getEndElementCount(source.targetTupleType, .fixed), getEndElementCount(target.targetTupleType, .fixed))
                    }
                }
                // Infer between starting fixed elements.
                for i in 0..<startLength {
                    inferFromTypes(n, getTypeArguments(source)[i], elementTypes[i])
                }
                if !isTupleType(source) || sourceArity - startLength - endLength == 1 && source.targetTupleType.elementInfos[startLength].flags.has(.rest) {
                    // Single rest element remains in source, infer from that to every element in target
                    let restType = getTypeArguments(source)[startLength]
                    for i in startLength..<max(startLength, targetArity - endLength) {
                        var t = restType
                        if elementInfos[i].flags.has(.variadic) {
                            t = createArrayType(t)
                        }
                        inferFromTypes(n, t, elementTypes[i])
                    }
                } else {
                    let middleLength = targetArity - startLength - endLength
                    if middleLength == 2 {
                        if (elementInfos[startLength].flags & elementInfos[startLength + 1].flags).has(.variadic) {
                            // Middle of target is [...T, ...U] and source is tuple type
                            let targetInfo = getInferenceInfoForType(n, elementTypes[startLength])
                            if targetInfo.exists && targetInfo.impliedArity >= 0 {
                                // Infer slices from source based on implied arity of T.
                                inferFromTypes(n, sliceTupleType(source, startLength, endLength + sourceArity - targetInfo.impliedArity), elementTypes[startLength])
                                inferFromTypes(n, sliceTupleType(source, startLength + targetInfo.impliedArity, endLength), elementTypes[startLength + 1])
                            }
                        } else if elementInfos[startLength].flags.has(.variadic) && elementInfos[startLength + 1].flags.has(.rest) {
                            // Middle of target is [...T, ...rest] and source is tuple type
                            // if T is constrained by a fixed-size tuple we might be able to use its arity to infer T
                            if case let info = getInferenceInfoForType(n, elementTypes[startLength]), info.exists {
                                let constraint = getBaseConstraintOfType(info.typeParameter)
                                if constraint.exists && isTupleType(constraint) && !constraint.targetTupleType.combinedFlags.has(.variable) {
                                    let impliedArity = constraint.targetTupleType.fixedLength
                                    inferFromTypes(n, sliceTupleType(source, startLength, sourceArity - (startLength + impliedArity)), elementTypes[startLength])
                                    if case let restType = getElementTypeOfSliceOfTupleType(source, startLength + impliedArity, endLength, false, false), restType.exists {
                                        inferFromTypes(n, restType, elementTypes[startLength + 1])
                                    }
                                }
                            }
                        } else if elementInfos[startLength].flags.has(.rest) && elementInfos[startLength + 1].flags.has(.variadic) {
                            // Middle of target is [...rest, ...T] and source is tuple type
                            // if T is constrained by a fixed-size tuple we might be able to use its arity to infer T
                            if case let info = getInferenceInfoForType(n, elementTypes[startLength + 1]), info.exists {
                                let constraint = getBaseConstraintOfType(info.typeParameter)
                                if constraint.exists && isTupleType(constraint) && !constraint.targetTupleType.combinedFlags.has(.variable) {
                                    let impliedArity = constraint.targetTupleType.fixedLength
                                    let endIndex = sourceArity - getEndElementCount(target.targetTupleType, .fixed)
                                    let startIndex = endIndex - impliedArity
                                    if startIndex >= startLength {
                                        let trailingSlice = createTupleTypeEx(getTypeArguments(source).slice(startIndex, endIndex), source.targetTupleType.elementInfos.slice(startIndex, endIndex), false)
                                        if case let restType = getElementTypeOfSliceOfTupleType(source, startLength, endLength + impliedArity, false, false), restType.exists {
                                            inferFromTypes(n, restType, elementTypes[startLength])
                                        }
                                        inferFromTypes(n, trailingSlice, elementTypes[startLength + 1])
                                    }
                                }
                            }
                        }
                    } else if middleLength == 1 && elementInfos[startLength].flags.has(.variadic) {
                        // Middle of target is exactly one variadic element. Infer the slice between the fixed parts in the source.
                        // If target ends in optional element(s), make a lower priority a speculative inference.
                        let priority: InferencePriority = elementInfos[targetArity - 1].flags.has(.optional) ? .speculativeTuple : .none
                        let sourceSlice = sliceTupleType(source, startLength, endLength)
                        inferWithPriority(n, sourceSlice, elementTypes[startLength], priority)
                    } else if middleLength == 1 && elementInfos[startLength].flags.has(.rest) {
                        // Middle of target is exactly one rest element. If middle of source is not empty, infer union of middle element types.
                        let restType = getElementTypeOfSliceOfTupleType(source, startLength, endLength, false, false)
                        if restType.exists {
                            inferFromTypes(n, restType, elementTypes[startLength])
                        }
                    }
                }
                // Infer between ending fixed elements
                for i in 0..<endLength {
                    inferFromTypes(n, getTypeArguments(source)[sourceArity - i - 1], elementTypes[targetArity - i - 1])
                }
                return
            }
            if isArrayType(target) {
                inferFromIndexTypes(n, source, target)
                return
            }
        }
        inferFromProperties(n, source, target)
        inferFromSignatures(n, source, target, .call)
        inferFromSignatures(n, source, target, .construct)
        inferFromIndexTypes(n, source, target)
    }

    func inferFromProperties(_ n: InferenceState, _ source: Type, _ target: Type) {
        let properties = getPropertiesOfObjectType(target)
        for targetProp in properties {
            let sourceProp = getPropertyOfType(source, targetProp.name)
            if sourceProp.exists && !sourceProp.declarationList.some(isSkipDirectInferenceNode) {
                inferFromTypes(n, removeMissingType(getTypeOfSymbol(sourceProp), sourceProp.flags.has(.optional)), removeMissingType(getTypeOfSymbol(targetProp), targetProp.flags.has(.optional)))
            }
        }
    }

    func inferFromSignatures(_ n: InferenceState, _ source: Type, _ target: Type, _ kind: SignatureKind) {
        let sourceSignatures = getSignaturesOfType(source, kind)
        let sourceLen = sourceSignatures.count
        if sourceLen > 0 {
            // We match source and target signatures from the bottom up, and if the source has fewer signatures
            // than the target, we infer from the first source signature to the excess target signatures.
            let targetSignatures = getSignaturesOfType(target, kind)
            let targetLen = targetSignatures.count
            for i in 0..<targetLen {
                let sourceIndex = max(sourceLen - targetLen + i, 0)
                inferFromSignature(n, getBaseSignature(sourceSignatures[sourceIndex]), getErasedSignature(targetSignatures[i]))
            }
        }
    }

    func inferFromSignature(_ n: InferenceState, _ source: Signature, _ target: Signature) {
        if !source.flags.has(.isNonInferrable) {
            let saveBivariant = n.bivariant
            var kind = Kind.unknown
            if target.declaration.exists {
                kind = target.declaration.kind
            }
            // Once we descend into a bivariant signature we remain bivariant for all nested inferences
            n.bivariant = n.bivariant || kind == .methodDeclaration || kind == .methodSignature || kind == .constructor
            applyToParameterTypes(source, target, { (s: Type, t: Type) -> Void in
                inferFromContravariantTypesIfStrictFunctionTypes(n, s, t)
            })
            n.bivariant = saveBivariant
        }
        applyToReturnTypes(source, target, { (s: Type, t: Type) -> Void in
            inferFromTypes(n, s, t)
        })
    }

    func applyToParameterTypes(_ source: Signature, _ target: Signature, _ callback: (Type, Type) -> Void) {
        let sourceCount = getParameterCount(source)
        let targetCount = getParameterCount(target)
        let sourceRestType = getEffectiveRestType(source)
        let targetRestType = getEffectiveRestType(target)
        var targetNonRestCount = targetCount
        if targetRestType.exists {
            targetNonRestCount -= 1
        }
        var paramCount = targetNonRestCount
        if sourceRestType.isNone {
            paramCount = min(sourceCount, targetNonRestCount)
        }
        let sourceThisType = getThisTypeOfSignature(source)
        if sourceThisType.exists {
            let targetThisType = getThisTypeOfSignature(target)
            if targetThisType.exists {
                callback(sourceThisType, targetThisType)
            }
        }
        for i in 0..<paramCount {
            callback(getTypeAtPosition(source, i), getTypeAtPosition(target, i))
        }
        if targetRestType.exists {
            callback(getRestTypeAtPosition(source, paramCount, isConstTypeVariable(targetRestType, 0) && !someType(targetRestType, isMutableArrayLikeType)), targetRestType)
        }
    }

    func applyToReturnTypes(_ source: Signature, _ target: Signature, _ callback: (Type, Type) -> Void) {
        let targetTypePredicate = getTypePredicateOfSignature(target)
        if targetTypePredicate.exists {
            let sourceTypePredicate = getTypePredicateOfSignature(source)
            if sourceTypePredicate.exists && typePredicateKindsMatch(sourceTypePredicate, targetTypePredicate) && sourceTypePredicate.type.exists && targetTypePredicate.type.exists {
                callback(sourceTypePredicate.type, targetTypePredicate.type)
                return
            }
        }
        let targetReturnType = getReturnTypeOfSignature(target)
        if couldContainTypeVariables(targetReturnType) {
            callback(getReturnTypeOfSignature(source), targetReturnType)
        }
    }

    func inferFromIndexTypes(_ n: InferenceState, _ source: Type, _ target: Type) {
        // Inferences across mapped type index signatures are pretty much the same a inferences to homomorphic variables
        var priority = InferencePriority.none
        if (source.objectFlags & target.objectFlags).has(.mapped) {
            priority = .homomorphicMappedType
        }
        let indexInfos = getIndexInfosOfType(target)
        if isObjectTypeWithInferableIndex(source) {
            for targetInfo in indexInfos {
                var propTypes: Slice<Type> = .none
                for prop in getPropertiesOfType(source) {
                    if isApplicableIndexType(getLiteralTypeFromProperty(prop, .stringOrNumberLiteralOrUnique, false), targetInfo.keyType) {
                        var propType = getTypeOfSymbol(prop)
                        if prop.flags.has(.optional) {
                            propType = removeMissingOrUndefinedType(propType)
                        }
                        propTypes.append(propType)
                    }
                }
                for info in getIndexInfosOfType(source) {
                    if isApplicableIndexType(info.keyType, targetInfo.keyType) {
                        propTypes.append(info.valueType)
                    }
                }
                if !propTypes.isEmpty {
                    inferWithPriority(n, getUnionType(propTypes), targetInfo.valueType, priority)
                }
            }
        }
        for targetInfo in indexInfos {
            let sourceInfo = getApplicableIndexInfo(source, targetInfo.keyType)
            if sourceInfo.exists {
                inferWithPriority(n, sourceInfo.valueType, targetInfo.valueType, priority)
            }
        }
    }

    func inferToMappedType(_ n: InferenceState, _ source: Type, _ target: Type, _ constraintType: Type) -> Bool {
        if constraintType.flags.has(.union) || constraintType.flags.has(.intersection) {
            var result = false
            for t in constraintType.types {
                let inferred = inferToMappedType(n, source, target, t)
            result = inferred || result
            }
            return result
        }
        if constraintType.flags.has(.index) {
            // We're inferring from some source type S to a homomorphic mapped type { [P in keyof T]: X },
            // where T is a type variable. Use inferTypeForHomomorphicMappedType to infer a suitable source
            // type and then make a secondary inference from that type to T. We make a secondary inference
            // such that direct inferences to T get priority over inferences to Partial<T>, for example.
            let inference = getInferenceInfoForType(n, constraintType.target)
            if inference.exists && !inference.isFixed && !isFromInferenceBlockedSource(source) {
                let inferredType = inferTypeForHomomorphicMappedType(source, target, constraintType)
                if inferredType.exists {
                    // We assign a lower priority to inferences made from types containing non-inferrable
                    // types because we may only have a partial result (i.e. we may have failed to make
                    // reverse inferences for some properties).
                    inferWithPriority(n, inferredType, inference.typeParameter, source.objectFlags.has(.nonInferrableType) ? .partialHomomorphicMappedType : .homomorphicMappedType)
                }
            }
            return true
        }
        if constraintType.flags.has(.typeParameter) {
            // We're inferring from some source type S to a mapped type { [P in K]: X }, where K is a type
            // parameter. First infer from 'keyof S' to K.
            inferWithPriority(n, getIndexTypeEx(source, patternForType[source].exists ? .noIndexSignatures : .none), constraintType, .mappedTypeConstraint)
            // If K is constrained to a type C, also infer to C. Thus, for a mapped type { [P in K]: X },
            // where K extends keyof T, we make the same inferences as for a homomorphic mapped type
            // { [P in keyof T]: X }. This enables us to make meaningful inferences when the target is a
            // Pick<T, K>.
            let extendedConstraint = getConstraintOfType(constraintType)
            if extendedConstraint.exists && inferToMappedType(n, source, target, extendedConstraint) {
                return true
            }
            // If no inferences can be made to K's constraint, infer from a union of the property types
            // in the source to the template type X.
            let propTypes = getPropertiesOfType(source).mapped(getTypeOfSymbol)
            let indexTypes = getIndexInfosOfType(source).mapped({ (info: IndexInfo) -> Type in
                if info != enumNumberIndexInfo {
                    return info.valueType
                }
                return neverType
            })
            inferFromTypes(n, getUnionType(propTypes.concatenated(with: indexTypes)), getTemplateTypeFromMappedType(target))
            return true
        }
        return false
    }

    // Infer a suitable input type for a homomorphic mapped type { [P in keyof T]: X }. We construct
    // an object type with the same set of properties as the source type, where the type of each
    // property is computed by inferring from the source property type to X for the type
    // variable T[P] (i.e. we treat the type T[P] as the type variable we're inferring for).
    func inferTypeForHomomorphicMappedType(_ source: Type, _ target: Type, _ constraint: Type) -> Type {
        let key = ReverseMappedTypeKey(sourceId: source.id, targetId: target.id, constraintId: constraint.id)
        if case let cached = reverseHomomorphicMappedCache[key], cached.exists {
            return cached
        }
        let t = createReverseMappedType(source, target, constraint)
        reverseHomomorphicMappedCache[key] = t
        return t
    }

    func createReverseMappedType(_ source: Type, _ target: Type, _ constraint: Type) -> Type {
        // We consider a source type reverse mappable if it has a string index signature or if
        // it has one or more properties and is of a partially inferable type.
        if !(getIndexInfoOfType(source, stringType).exists || !getPropertiesOfType(source).isEmpty && isPartiallyInferableType(source)) {
            return .none
        }
        // For arrays and tuples we infer new arrays and tuples where the reverse mapping has been
        // applied to the element type(s).
        if isArrayType(source) {
            let elementType = inferReverseMappedType(getTypeArguments(source)[0], target, constraint)
            if elementType.isNone {
                return .none
            }
            return createArrayTypeEx(elementType, isReadonlyArrayType(source))
        }
        if isTupleType(source) {
            let elementTypes = getElementTypes(source).mapped({ t in inferReverseMappedType(t, target, constraint) })
            if !elementTypes.every({ t in t.exists }) {
                return .none
            }
            var elementInfos = source.targetTupleType.elementInfos
            if getMappedTypeModifiers(target).has(.includeOptional) {
                elementInfos = elementInfos.sameMapped({ (info: TupleElement) -> TupleElement in
                    if info.flags.has(.optional) {
                        return TupleElement.make(flags: .required, labeledDeclaration: info.labeledDeclaration)
                    }
                    return info
                })
            }
            return createTupleTypeEx(elementTypes, elementInfos, source.targetTupleType.isReadonlyTuple)
        }
        // For all other object types we infer a new object type where the reverse mapping has been
        // applied to the type of each property.
        let reversed = newObjectType(.reverseMapped | .anonymous, .none)
        reversed.source = source
        reversed.mappedType = target
        reversed.constraintType = constraint
        return reversed
    }

    // We consider a type to be partially inferable if it isn't marked non-inferable or if it is
    // an object literal type with at least one property of an inferable type. For example, an object
    // literal { a: 123, b: x => true } is marked non-inferable because it contains a context sensitive
    // arrow function, but is considered partially inferable because property 'a' has an inferable type.
    func isPartiallyInferableType(_ t: Type) -> Bool {
        return !t.objectFlags.has(.nonInferrableType) || isObjectLiteralType(t) && getPropertiesOfType(t).some({ prop in isPartiallyInferableType(getTypeOfSymbol(prop)) }) || isTupleType(t) && getElementTypes(t).some(isPartiallyInferableType)
    }

    func inferReverseMappedType(_ source: Type, _ target: Type, _ constraint: Type) -> Type {
        let key = ReverseMappedTypeKey(sourceId: source.id, targetId: target.id, constraintId: constraint.id)
        if case let (cached, ok) = reverseMappedCache.lookup(key), ok {
            return cached.or(unknownType)
        }
        reverseMappedSourceStack.append(source)
        reverseMappedTargetStack.append(target)
        let saveExpandingFlags = reverseExpandingFlags
        if isDeeplyNestedType(source, reverseMappedSourceStack, 2) {
            reverseExpandingFlags |= .source
        }
        if isDeeplyNestedType(target, reverseMappedTargetStack, 2) {
            reverseExpandingFlags |= .target
        }
        var t: Type = .none
        if reverseExpandingFlags != .both {
            t = inferReverseMappedTypeWorker(source, target, constraint)
        }
        reverseMappedSourceStack = reverseMappedSourceStack.prefix(reverseMappedSourceStack.count - 1)
        reverseMappedTargetStack = reverseMappedTargetStack.prefix(reverseMappedTargetStack.count - 1)
        reverseExpandingFlags = saveExpandingFlags
        reverseMappedCache[key] = t
        return t
    }

    func inferReverseMappedTypeWorker(_ source: Type, _ target: Type, _ constraint: Type) -> Type {
        let typeParameter = getIndexedAccessType(constraint.target, getTypeParameterFromMappedType(target))
        let templateType = getTemplateTypeFromMappedType(target)
        let inference = newInferenceInfo(typeParameter)
        inferTypes(.of(inference), source, templateType, .none, false)
        return getWidenedType(getTypeFromInference(inference).or(unknownType))
    }

    func resolveReverseMappedTypeMembers(_ t: Type) {
        let r = t
        let indexInfo = getIndexInfoOfType(r.source, stringType)
        let modifiers = getMappedTypeModifiers(r.mappedType)
        let readonlyMask = !modifiers.has(.includeReadonly)
        let optionalMask: SymbolFlags = modifiers.has(.includeOptional) ? .none : .optional
        var indexInfos: Slice<IndexInfo> = .none
        if indexInfo.exists {
            indexInfos = .of(newIndexInfo(stringType, inferReverseMappedType(indexInfo.valueType, r.mappedType, r.constraintType).or(unknownType), readonlyMask && indexInfo.isReadonly, .none, .none))
        }
        let members = SymbolTable.make()
        let limitedConstraint = getLimitedConstraint(t)
        for prop in getPropertiesOfType(r.source) {
            // Private and protected properties are never produced by keyof, so they have no counterpart in a
            // reverse mapped type. Copying them would surface them as public properties of the inferred type.
            if getDeclarationModifierFlagsFromSymbol(prop).has(.nonPublicAccessibilityModifier) {
                continue
            }
            // In case of a reverse mapped type with an intersection constraint, if we were able to
            // extract the filtering type literals we skip those properties that are not assignable to them,
            // because the extra properties wouldn't get through the application of the mapped type anyway
            if limitedConstraint.exists {
                let propertyNameType = getLiteralTypeFromProperty(prop, .stringOrNumberLiteralOrUnique, false)
                if !isTypeAssignableTo(propertyNameType, limitedConstraint) {
                    continue
                }
            }
            let checkFlags: CheckFlags = CheckFlags.reverseMapped | (readonlyMask && isReadonlySymbol(prop) ? .readonly : .none)
            let inferredProp = newSymbolEx(.property | prop.flags & optionalMask, prop.name, checkFlags)
            inferredProp.declarationList = prop.declarationList
            valueSymbolLinks.get(inferredProp).nameType = valueSymbolLinks.get(prop).nameType
            let links = reverseMappedSymbolLinks.get(inferredProp)
            links.propertyType = getTypeOfSymbol(prop)
            let constraintTarget = r.constraintType.target
            if constraintTarget.flags.has(.indexedAccess) && constraintTarget.objectType.flags.has(.typeParameter) && constraintTarget.indexType.flags.has(.typeParameter) {
                // A reverse mapping of `{[K in keyof T[K_1]]: T[K_1]}` is the same as that of `{[K in keyof T]: T}`, since all we care about is
                // inferring to the "type parameter" (or indexed access) shared by the constraint and template. So, to reduce the number of
                // type identities produced, we simplify such indexed access occurrences
                let newTypeParam = constraintTarget.objectType
                let newMappedType = replaceIndexedAccess(r.mappedType, constraintTarget, newTypeParam)
                links.mappedType = newMappedType
                links.constraintType = getIndexType(newTypeParam)
            } else {
                links.mappedType = r.mappedType
                links.constraintType = r.constraintType
            }
            members.set(prop.name, inferredProp)
        }
        setStructuredTypeMembers(t, members, .none, .none, indexInfos)
    }

    func getTypeOfReverseMappedSymbol(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            let reverseLinks = reverseMappedSymbolLinks.get(symbol)
            links.resolvedType = inferReverseMappedType(reverseLinks.propertyType, reverseLinks.mappedType, reverseLinks.constraintType).or(unknownType)
        }
        return links.resolvedType
    }

    // If the original mapped type had an intersection constraint we extract its components,
    // and we make an attempt to do so even if the intersection has been reduced to a union.
    // This entire process allows us to possibly retrieve the filtering type literals.
    // e.g. { [K in keyof U & ("a" | "b") ] } -> "a" | "b"
    func getLimitedConstraint(_ t: Type) -> Type {
        let constraint = getConstraintTypeFromMappedType(t.mappedType)
        if !(constraint.flags.has(.union) || constraint.flags.has(.intersection)) {
            return .none
        }
        var origin = constraint
        if constraint.flags.has(.union) {
            origin = constraint.origin
        }
        if origin.isNone || !origin.flags.has(.intersection) {
            return .none
        }
        let constraintType = t.constraintType
        let limitedConstraint = getIntersectionType(origin.types.filtered({ t in t != constraintType }))
        if limitedConstraint != neverType {
            return limitedConstraint
        }
        return .none
    }

    func replaceIndexedAccess(_ instantiable: Type, _ t: Type, _ replacement: Type) -> Type {
        // map type.indexType to 0
        // map type.objectType to `[TReplacement]`
        // thus making the indexed access `[TReplacement][0]` or `TReplacement`
        return instantiateType(instantiable, newTypeMapper(.of(t.indexType, t.objectType), .of(getNumberLiteralType(0), createTupleType(.of(replacement)))))
    }

    func typesDefinitelyUnrelated(_ source: Type, _ target: Type) -> Bool {
        // Two tuple types with incompatible arities are definitely unrelated.
        // Two object types that each have a property that is unmatched in the other are definitely unrelated.
        if isTupleType(source) && isTupleType(target) {
            return tupleTypesDefinitelyUnrelated(source, target)
        }
        return getUnmatchedProperty(source, target, false, true).exists && getUnmatchedProperty(target, source, false, false).exists
    }

    func isTupleTypeStructureMatching(_ t1: Type, _ t2: Type) -> Bool {
        if getTypeReferenceArity(t1) != getTypeReferenceArity(t2) {
            return false
        }
        for (i, e) in t1.targetTupleType.elementInfos.enumerated() {
            if e.flags & .variable != t2.targetTupleType.elementInfos[i].flags & .variable {
                return false
            }
        }
        return true
    }

    func isTypeOrBaseIdenticalTo(_ s: Type, _ t: Type) -> Bool {
        if t == missingType {
            return s == t
        }
        return isTypeIdenticalTo(s, t) || t.flags.has(.string) && s.flags.has(.stringLiteral) || t.flags.has(.number) && s.flags.has(.numberLiteral)
    }

    func isTypeCloselyMatchedBy(_ s: Type, _ t: Type) -> Bool {
        return s.flags.has(.object) && t.flags.has(.object) && s.symbol.exists && s.symbol == t.symbol || s.alias.exists && t.alias.exists && !s.alias.typeArguments.isEmpty && s.alias.symbol == t.alias.symbol
    }

    // Create an object with properties named in the string literal type. Every property has type `any`.
    func createEmptyObjectTypeFromStringLiteral(_ t: Type) -> Type {
        let members = SymbolTable.make()
        for t in t.distributed {
            if !t.flags.has(.stringLiteral) {
                continue
            }
            let name = getStringLiteralValue(t)
            let literalProp = newSymbol(.property, name)
            valueSymbolLinks.get(literalProp).resolvedType = anyType
            if t.symbol.exists {
                literalProp.declarationList = t.symbol.declarationList
                literalProp.valueDeclaration = t.symbol.valueDeclaration
            }
            members.set(name, literalProp)
        }
        var indexInfos: Slice<IndexInfo> = .none
        if t.flags.has(.string) {
            indexInfos = .of(newIndexInfo(stringType, emptyObjectType, false, .none, .none))
        }
        return newAnonymousType(.none, members, .none, .none, indexInfos)
    }

    func addIntraExpressionInferenceSite(_ n: InferenceContext, _ node: Node, _ t: Type) {
        n.intraExpressionInferenceSites.append(IntraExpressionInferenceSite.make(node: node, t: t))
    }

    // We collect intra-expression inference sites within object and array literals to handle cases where
    // inferred types flow between context sensitive element expressions. For example:
    //
    //	declare function foo<T>(arg: [(n: number) => T, (x: T) => void]): void;
    //	foo([_a => 0, n => n.toFixed()]);
    //
    // Above, both arrow functions in the tuple argument are context sensitive, thus both are omitted from the
    // pass that collects inferences from the non-context sensitive parts of the arguments. In the subsequent
    // pass where nothing is omitted, we need to commit to an inference for T in order to contextually type the
    // parameter in the second arrow function, but we want to first infer from the return type of the first
    // arrow function. This happens automatically when the arrow functions are discrete arguments (because we
    // infer from each argument before processing the next), but when the arrow functions are elements of an
    // object or array literal, we need to perform intra-expression inferences early.
    func inferFromIntraExpressionSites(_ n: InferenceContext) {
        for site in n.intraExpressionInferenceSites {
            var contextualType: Type = .none
            if site.node.kind == .methodDeclaration {
                contextualType = getContextualTypeForObjectLiteralMethod(site.node, .noConstraints)
            } else {
                contextualType = getContextualType(site.node, .noConstraints)
            }
            if contextualType.exists {
                inferTypes(n.inferences, site.t, contextualType, .none, false)
            }
        }
        n.intraExpressionInferenceSites = .none
    }

    func getInferredType(_ n: InferenceContext, _ index: Int) -> Type {
        let inference = n.inferences[index]
        if inference.inferredType.isNone {
            if inference.typeParameter == errorType {
                return inference.typeParameter
            }
            var inferredType: Type = .none
            var fallbackType: Type = .none
            if n.signature.exists {
                var inferredCovariantType: Type = .none
                if !inference.candidates.isEmpty {
                    inferredCovariantType = getCovariantInference(inference, n.signature)
                }
                var inferredContravariantType: Type = .none
                if !inference.contraCandidates.isEmpty {
                    inferredContravariantType = getContravariantInference(inference)
                }
                if inferredCovariantType.exists || inferredContravariantType.exists {
                    // If we have both co- and contra-variant inferences, we prefer the co-variant inference if it is not 'never',
                    // all co-variant inferences are assignable to it (i.e. it isn't one of a conflicting set of candidates), it is
                    // assignable to some contra-variant inference, and no other type parameter is constrained to this type parameter
                    // and has inferences that would conflict. Otherwise, we prefer the contra-variant inference.
                    // Similarly ignore co-variant `any` inference when both are available as almost everything is assignable to it
                    // and it would spoil the overall inference.
                    let preferCovariantType = inferredCovariantType.exists && (inferredContravariantType.isNone || !inferredCovariantType.flags.has(.never | .any) && inference.contraCandidates.some({ t in isTypeAssignableTo(inferredCovariantType, t) }) && n.inferences.every({ other in other != inference && getConstraintOfTypeParameter(other.typeParameter) != inference.typeParameter || other.candidates.every({ t in isTypeAssignableTo(t, inferredCovariantType) }) }))
                    if preferCovariantType {
                        inferredType = inferredCovariantType
                        fallbackType = inferredContravariantType
                    } else {
                        inferredType = inferredContravariantType
                        fallbackType = inferredCovariantType
                    }
                } else if n.flags.has(.noDefault) {
                    // We use silentNeverType as the wildcard that signals no inferences.
                    inferredType = silentNeverType
                } else {
                    // Infer either the default or the empty object type when no inferences were
                    // made. It is important to remember that in this case, inference still
                    // succeeds, meaning there is no error for not having inference candidates. An
                    // inference error only occurs when there are *conflicting* candidates, i.e.
                    // candidates with no common supertype.
                    let defaultType = getDefaultFromTypeParameter(inference.typeParameter)
                    if defaultType.exists {
                        // Instantiate the default type. Any forward reference to a type
                        // parameter should be instantiated to the empty object type.
                        inferredType = instantiateType(defaultType, mergeTypeMappers(newBackreferenceMapper(n, index), n.nonFixingMapper))
                    }
                }
            } else {
                inferredType = getTypeFromInference(inference)
            }
            inference.inferredType = inferredType
            if inference.inferredType.isNone {
                inference.inferredType = n.flags.has(.anyDefault) ? anyType : unknownType
            }
            let constraint = getConstraintOfTypeParameter(inference.typeParameter)
            if constraint.exists {
                let instantiatedConstraint = instantiateType(constraint, n.nonFixingMapper)
                // A pure return type inference is still filtered in a recursive call resolution, whose result can become the type of the enclosing declaration.
                if inferredType.exists && (!n.flags.has(.noConstraintChecks) || inference.priority == .returnType) {
                    let constraintWithThis = getTypeWithThisArgument(instantiatedConstraint, inferredType, false)
                    if n.compareTypes(inferredType, constraintWithThis, false) == .false {
                        var filteredByConstraint: Type = .none
                        if inference.priority == .returnType {
                            // If we have a pure return type inference, we may succeed by removing constituents of the inferred type
                            // that aren't assignable to the constraint type (pure return type inferences are speculation anyway).
                            filteredByConstraint = mapType(inferredType, { t in n.compareTypes(t, constraintWithThis, false) != .false ? t : neverType })
                        }
                        inferredType = filteredByConstraint.exists && !filteredByConstraint.flags.has(.never) ? filteredByConstraint : .none
                    }
                }
                if inferredType.isNone {
                    // If the fallback type satisfies the constraint, we pick it. Otherwise, we pick the constraint.
                    inferredType = fallbackType.exists && n.compareTypes(fallbackType, getTypeWithThisArgument(instantiatedConstraint, fallbackType, false), false) != .false ? fallbackType : instantiatedConstraint
                }
                inference.inferredType = inferredType
            }
            clearActiveMapperCaches()
        }
        return inference.inferredType
    }

    func getInferredTypes(_ n: InferenceContext) -> Slice<Type> {
        let result = Slice<Type>(zeros: n.inferences.count)
        for i in 0..<n.inferences.count {
            result[i] = getInferredType(n, i)
        }
        return result
    }

    func getMapperFromContext(_ n: InferenceContext) -> Mapper {
        if n.isNone {
            return .none
        }
        return n.mapper
    }

    // Return a type mapper that combines the context's return mapper with a mapper that erases any additional type parameters
    // to their inferences at the time of creation.
    func createOuterReturnMapper(_ context: InferenceContext) -> Mapper {
        if context.outerReturnMapper.isNone {
            var mapper = cloneInferenceContext(context, .none).mapper
            if context.returnMapper.exists {
                mapper = newMergedTypeMapper(context.returnMapper, mapper)
            }
            context.outerReturnMapper = mapper
        }
        return context.outerReturnMapper
    }

    func getCovariantInference(_ inference: InferenceInfo, _ signature: Signature) -> Type {
        // Extract all object and array literal types and replace them with a single widened and normalized type.
        let candidates = unionObjectAndArrayLiteralCandidates(inference.candidates)
        // We widen inferred literal types if
        // all inferences were made to top-level occurrences of the type parameter, and
        // the type parameter has no constraint or its constraint includes no primitive or literal types, and
        // the type parameter was fixed during inference or does not occur at top-level in the return type.
        let primitiveConstraint = hasPrimitiveConstraint(inference.typeParameter) || isConstTypeVariable(inference.typeParameter, 0)
        let widenLiteralTypes = !primitiveConstraint && inference.topLevel && (inference.isFixed || !isTypeParameterAtTopLevelInReturnType(signature, inference.typeParameter))
        var baseCandidates: Slice<Type> = .none
        if primitiveConstraint {
            baseCandidates = candidates.sameMapped(getRegularTypeOfLiteralType)
        } else if widenLiteralTypes {
            baseCandidates = candidates.sameMapped(getWidenedLiteralType)
        } else {
            baseCandidates = candidates
        }
        // If all inferences were made from a position that implies a combined result, infer a union type.
        // Otherwise, infer a common supertype.
        var unwidenedType: Type = .none
        if inference.priority.has(.priorityImpliesCombination) {
            unwidenedType = getUnionTypeEx(baseCandidates, .subtype, .none, .none)
        } else {
            unwidenedType = getCommonSupertype(baseCandidates)
        }
        return getWidenedType(unwidenedType)
    }

    func getContravariantInference(_ inference: InferenceInfo) -> Type {
        if inference.priority.has(.priorityImpliesCombination) {
            return getIntersectionType(inference.contraCandidates)
        }
        return getCommonSubtype(inference.contraCandidates)
    }

    func unionObjectAndArrayLiteralCandidates(_ candidates: Slice<Type>) -> Slice<Type> {
        if candidates.count > 1 {
            let objectLiterals = candidates.filtered(isObjectOrArrayLiteralType)
            if !objectLiterals.isEmpty {
                let literalsType = getUnionTypeEx(objectLiterals, .subtype, .none, .none)
                let nonLiteralTypes = candidates.filtered({ t in !isObjectOrArrayLiteralType(t) })
                return nonLiteralTypes.concatenated(with: .of(literalsType))
            }
        }
        return candidates
    }

    func hasPrimitiveConstraint(_ t: Type) -> Bool {
        var constraint = getConstraintOfTypeParameter(t)
        if constraint.exists {
            if constraint.flags.has(.conditional) {
                constraint = getDefaultConstraintOfConditionalType(constraint)
            }
            return maybeTypeOfKind(constraint, .primitive | .index | .templateLiteral | .stringMapping)
        }
        return false
    }

    func isTypeParameterAtTopLevel(_ t: Type, _ tp: Type, _ depth: Int) -> Bool {
        return t == tp || t.flags.has(.unionOrIntersection) && t.types.some({ t in isTypeParameterAtTopLevel(t, tp, depth) }) || depth < 3 && t.flags.has(.conditional) && (isTypeParameterAtTopLevel(getTrueTypeFromConditionalType(t), tp, depth + 1) || isTypeParameterAtTopLevel(getFalseTypeFromConditionalType(t), tp, depth + 1))
    }

    func isTypeParameterAtTopLevelInReturnType(_ signature: Signature, _ typeParameter: Type) -> Bool {
        let typePredicate = getTypePredicateOfSignature(signature)
        if typePredicate.exists {
            return typePredicate.type.exists && isTypeParameterAtTopLevel(typePredicate.type, typeParameter, 0)
        }
        return isTypeParameterAtTopLevel(getReturnTypeOfSignature(signature), typeParameter, 0)
    }

    func getTypeFromInference(_ inference: InferenceInfo) -> Type {
        if !inference.candidates.isEmpty {
            return getUnionTypeEx(inference.candidates, .subtype, .none, .none)
        } else if !inference.contraCandidates.isEmpty {
            return getIntersectionType(inference.contraCandidates)
        }
        return .none
    }

    func getCommonSupertype(_ types: Slice<Type>) -> Type {
        if types.count == 1 {
            return types[0]
        }
        // Remove nullable types from each of the candidates.
        var primaryTypes = types
        if strictNullChecks {
            primaryTypes = types.sameMapped({ t in filterType(t, { u in !u.flags.has(.nullable) }) })
        }
        // When the candidate types are all literal types with the same base type, return a union
        // of those literal types. Otherwise, return the leftmost type for which no type to the
        // right is a supertype.
        var supertype: Type = .none
        if literalTypesWithSameBaseType(primaryTypes) {
            supertype = getUnionType(primaryTypes)
        } else {
            supertype = getSingleCommonSupertype(primaryTypes)
        }
        // Add any nullable types that occurred in the candidates back to the result.
        if same(primaryTypes, types) {
            return supertype
        }
        return getNullableType(supertype, getCombinedTypeFlags(types) & .nullable)
    }

    func getSingleCommonSupertype(_ types: Slice<Type>) -> Type {
        // First, find the leftmost type for which no type to the right is a strict supertype, and if that
        // type is a strict supertype of all other candidates, return it. Otherwise, return the leftmost type
        // for which no type to the right is a (regular) supertype.
        let candidate = findLeftmostType(types, { $0!.isTypeStrictSubtypeOf($1, $2) })
        if types.every({ t in t == candidate || isTypeStrictSubtypeOf(t, candidate) }) {
            return candidate
        }
        return findLeftmostType(types, { $0!.isTypeSubtypeOf($1, $2) })
    }

    func findLeftmostType(_ types: Slice<Type>, _ f: (Checker?, Type, Type) -> Bool) -> Type {
        var candidate: Type = .none
        for t in types {
            if candidate.isNone || f(self, candidate, t) {
                candidate = t
            }
        }
        return candidate
    }

    // Return the leftmost type for which no type to the right is a subtype.
    func getCommonSubtype(_ types: Slice<Type>) -> Type {
        var subtype: Type = .none
        for t in types {
            if subtype.isNone || isTypeSubtypeOf(t, subtype) {
                subtype = t
            }
        }
        return subtype
    }

    func getCombinedTypeFlags(_ types: Slice<Type>) -> TypeFlags {
        var flags = TypeFlags.none
        for t in types {
            if t.flags.has(.union) {
                flags |= getCombinedTypeFlags(t.types)
            } else {
                flags |= t.flags
            }
        }
        return flags
    }

    func literalTypesWithSameBaseType(_ types: Slice<Type>) -> Bool {
        var commonBaseType: Type = .none
        for t in types {
            if !t.flags.has(.never) {
                let baseType = getBaseTypeOfLiteralType(t)
                if commonBaseType.isNone {
                    commonBaseType = baseType
                }
                if baseType == t || baseType != commonBaseType {
                    return false
                }
            }
        }
        return true
    }

    func isFromInferenceBlockedSource(_ t: Type) -> Bool {
        return t.symbol.exists && t.symbol.declarationList.some(isSkipDirectInferenceNode)
    }

    func isSkipDirectInferenceNode(_ node: Node) -> Bool {
        return skipDirectInferenceNodes.contains(node)
    }

    func mergeInferences(_ target: Slice<InferenceInfo>, _ source: Slice<InferenceInfo>) {
        for i in 0..<target.count {
            if !hasInferenceCandidates(target[i]) && hasInferenceCandidates(source[i]) {
                target[i] = source[i]
            }
        }
    }
}

// Compare two types first by depth and then by the regular type ordering.
func compareTypesAndDepth(_ t1: Type, _ t2: Type) -> Int {
    let d1 = getTypeDepth(t1, 3)
    let d2 = getTypeDepth(t2, 3)
    if d1 != d2 {
        return d2 - d1  // Largest depth sorts first
    }
    return compareTypes(t1, t2)
}

// Return the depth of the given type up to the given maximum depth. For generic aliased types
// and type references, the depth is one plus the largest type argument depth. For union and
// intersection types, the depth is the largest constituent type depth. For all other types,
// the depth is zero. The maximum depth limits infinite recursion of circular types.
func getTypeDepth(_ t: Type, _ maxDepth: Int) -> Int {
    if maxDepth != 0 {
        if t.alias.exists && !t.alias.typeArguments.isEmpty {
            return getTypeListDepth(t.alias.typeArguments, maxDepth - 1) + 1
        }
        if t.objectFlags.has(.reference) {
            if case let typeArguments = Checker.current.getTypeArguments(t), !typeArguments.isEmpty {
                return getTypeListDepth(typeArguments, maxDepth - 1) + 1
            }
        }
        if t.flags.has(.unionOrIntersection) {
            return getTypeListDepth(t.types, maxDepth)
        }
    }
    return 0
}

func getTypeListDepth(_ types: Slice<Type>, _ maxDepth: Int) -> Int {
    var depth = 0
    for t in types {
        depth = max(depth, getTypeDepth(t, maxDepth))
    }
    return depth
}

func getSingleTypeVariableFromIntersectionTypes(_ n: InferenceState, _ types: Slice<Type>) -> Type {
    var typeVariable: Type = .none
    for t in types {
        if !t.flags.has(.intersection) {
            return .none
        }
        let v = t.types.find({ t in getInferenceInfoForType(n, t).exists })
        if v.isNone || typeVariable.exists && v != typeVariable {
            return .none
        }
        typeVariable = v
    }
    return typeVariable
}

func tupleTypesDefinitelyUnrelated(_ source: Type, _ target: Type) -> Bool {
    let s = source.targetTupleType
    let t = target.targetTupleType
    return !t.combinedFlags.has(.variadic) && t.minLength > s.minLength || !t.combinedFlags.has(.variable) && (s.combinedFlags.has(.variable) || t.fixedLength < s.fixedLength)
}

func getInferenceInfoForType(_ n: InferenceState, _ t: Type) -> InferenceInfo {
    var t = t
    if t.flags.has(.typeVariable) {
        t = getNonDistributedTypeParameter(t)
        for inference in n.inferences {
            if t == inference.typeParameter {
                return inference
            }
        }
    }
    return .none
}

func newInferenceInfo(_ typeParameter: Type) -> InferenceInfo {
    return InferenceInfo.make(typeParameter: typeParameter, priority: .maxValue, topLevel: true, impliedArity: -1)
}

func cloneInferenceInfo(_ info: InferenceInfo) -> InferenceInfo {
    return InferenceInfo.make(typeParameter: info.typeParameter, candidates: info.candidates.cloned(), contraCandidates: info.contraCandidates.cloned(), inferredType: info.inferredType, priority: info.priority, topLevel: info.topLevel, isFixed: info.isFixed, impliedArity: info.impliedArity)
}

func clearCachedInferences(_ inferences: Slice<InferenceInfo>) {
    for inference in inferences {
        if !inference.isFixed {
            inference.inferredType = .none
        }
    }
}

func hasInferenceCandidates(_ info: InferenceInfo) -> Bool {
    return !info.candidates.isEmpty || !info.contraCandidates.isEmpty
}

func hasInferenceCandidatesOrDefault(_ info: InferenceInfo) -> Bool {
    return hasInferenceCandidates(info) || hasTypeParameterDefault(info.typeParameter)
}

func hasTypeParameterDefault(_ tp: Type) -> Bool {
    if tp.symbol.exists {
        for d in tp.symbol.declarationList {
            if d.kind == .typeParameter && d.asTypeParameterDeclaration.defaultType.exists {
                return true
            }
        }
    }
    return false
}

func hasOverlappingInferences(_ a: Slice<InferenceInfo>, _ b: Slice<InferenceInfo>) -> Bool {
    for i in 0..<a.count {
        if hasInferenceCandidates(a[i]) && hasInferenceCandidates(b[i]) {
            return true
        }
    }
    return false
}
