extension Checker {
    func getBaseConstraintOrType(_ t: Type) -> Type {
        let constraint = getBaseConstraintOfType(t)
        if constraint.exists {
            return constraint
        }
        return t
    }

    @discardableResult
    func getBaseConstraintOfType(_ t: Type) -> Type {
        if t.flags.has(.instantiableNonPrimitive | .unionOrIntersection | .templateLiteral | .stringMapping | .index) || isGenericTupleType(t) {
            let constraint = getResolvedBaseConstraint(t, .none)
            if constraint != noConstraintType && constraint != circularConstraintType {
                return constraint
            }
            return .none
        }
        return .none
    }

    func getResolvedBaseConstraint(_ t: Type, _ stack: [BaseConstraintFrame]) -> Type {
        let constrained = t
        // These cannot have one.
        if t.kind.rawValue <= TypeKind.uniqueSymbol.rawValue {
            return t
        }
        if constrained.baseConstraint.exists {
            return constrained.baseConstraint
        }
        if !pushTypeResolution(Entity(t), .resolvedBaseConstraint) {
            return circularConstraintType
        }
        var constraint: Type = .none
        // We always explore at least 10 levels of nested constraints. Thereafter, we continue to explore
        // up to 50 levels of nested constraints provided there are no "deeply nested" types on the stack
        // (i.e. no types for which five instantiations have been recorded on the stack). If we reach 50
        // levels of nesting, we are presumably exploring a repeating pattern with a long cycle that hasn't
        // yet triggered the deeply nested limiter. We have no test cases that actually get to 50 levels of
        // nesting, so it is effectively just a safety stop.
        let identity = getRecursionIdentity(t)
        if stack.count < 10 || stack.count < 50 && !repeatsInBaseConstraintWalk(identity, t.id, stack) {
            constraint = computeBaseConstraint(getSimplifiedType(t, false), stack.appending(BaseConstraintFrame(identity: identity, id: t.id)))
        }
        if !popTypeResolution() {
            if t.flags.has(.typeParameter) {
                let errorNode = getConstraintDeclaration(t)
                if errorNode.exists {
                    let diagnostic: Diagnostic! = error(errorNode, .type_parameter_0_has_a_circular_constraint, [.string(typeToString(t))])
                    if currentNode.exists && !isNodeDescendantOf(errorNode, currentNode) && !isNodeDescendantOf(currentNode, errorNode) {
                        diagnostic.addRelatedInfo(newDiagnosticForNode(currentNode, .circularity_originates_in_type_at_this_location))
                    }
                }
            }
            constraint = circularConstraintType
        }
        if constraint.isNone {
            constraint = noConstraintType
        }
        if constrained.baseConstraint.isNone {
            constrained.baseConstraint = constraint
        }
        return constraint
    }

    func computeBaseConstraint(_ t: Type, _ stack: [BaseConstraintFrame]) -> Type {
        if t.flags.has(.typeParameter) {
            let constraint = getConstraintFromTypeParameter(t)
            if t.isThisType {
                return constraint
            }
            return getNextBaseConstraint(constraint, stack)
        } else if t.flags.has(.unionOrIntersection) {
            let types = t.types
            var constraints = Slice<Type>(capacity: types.count)
            var different = false
            for s in types {
                let constraint = getNextBaseConstraint(s, stack)
                if constraint.exists {
                    if constraint != s {
                        different = true
                    }
                    constraints.append(constraint)
                } else {
                    different = true
                }
            }
            if !different {
                return t
            }
            if t.flags.has(.union) && constraints.count == types.count {
                return getUnionType(constraints)
            } else if t.flags.has(.intersection) && !constraints.isEmpty {
                return getIntersectionType(constraints)
            }
            return .none
        } else if t.flags.has(.index) {
            if isGenericMappedType(t.target) {
                let mappedType = t.target
                if getNameTypeFromMappedType(mappedType).exists && !isMappedTypeWithKeyofConstraintDeclaration(mappedType) {
                    return getNextBaseConstraint(getIndexTypeForMappedType(mappedType, .none), stack)
                }
            }
            return stringNumberSymbolType
        } else if t.flags.has(.templateLiteral) {
            let types = t.types
            var constraints = Slice<Type>(capacity: types.count)
            for s in types {
                let constraint = getNextBaseConstraint(s, stack)
                if constraint.exists {
                    constraints.append(constraint)
                }
            }
            if constraints.count == types.count {
                return getTemplateLiteralType(t.texts, constraints)
            }
            return stringType
        } else if t.flags.has(.stringMapping) {
            let constraint = getNextBaseConstraint(t.target, stack)
            if constraint.exists && constraint != t.target {
                return getStringMappingType(t.symbol, constraint)
            }
            return stringType
        } else if t.flags.has(.indexedAccess) {
            if isMappedTypeGenericIndexedAccess(t) {
                // For indexed access types of the form { [P in K]: E }[X], where K is non-generic and X is generic,
                // we substitute an instantiation of E where P is replaced with X.
                return getNextBaseConstraint(substituteIndexedMappedType(t.objectType, t.indexType), stack)
            }
            let baseObjectType = getNextBaseConstraint(t.objectType, stack)
            let baseIndexType = getNextBaseConstraint(t.indexType, stack)
            if baseObjectType.isNone || baseIndexType.isNone {
                return .none
            }
            return getNextBaseConstraint(getIndexedAccessTypeOrUndefined(baseObjectType, baseIndexType, t.accessFlags, .none, .none), stack)
        } else if t.flags.has(.conditional) {
            if conditionalConstraintDepth >= 100 {
                return .none
            }
            conditionalConstraintDepth += 1
            let constraint = getConstraintFromConditionalType(t)
            conditionalConstraintDepth -= 1
            return getNextBaseConstraint(constraint, stack)
        } else if t.flags.has(.substitution) {
            return getNextBaseConstraint(getSubstitutionIntersection(t), stack)
        } else if isGenericTupleType(t) {
            // We substitute constraints for variadic elements only when the constraints are array types or
            // non-variadic tuple types as we want to avoid further (possibly unbounded) recursion.
            let elementTypes = getElementTypes(t)
            let elementInfos = t.targetTupleType.elementInfos
            var newElements = Slice<Type>(capacity: elementTypes.count)
            for (i, v) in elementTypes.enumerated() {
                var newElement = v
                if v.flags.has(.typeParameter) && elementInfos[i].flags.has(.variadic) {
                    let constraint = getNextBaseConstraint(v, stack)
                    if constraint.exists && constraint != v && everyType(constraint, { n in isArrayOrTupleType(n) && !isGenericTupleType(n) }) {
                        newElement = constraint
                    }
                }
                newElements.append(newElement)
            }
            return createTupleTypeEx(newElements, elementInfos, t.targetTupleType.isReadonlyTuple)
        }
        return t
    }

    func getNextBaseConstraint(_ t: Type, _ stack: [BaseConstraintFrame]) -> Type {
        if t.isNone {
            return .none
        }
        let constraint = getResolvedBaseConstraint(t, stack)
        if constraint == noConstraintType || constraint == circularConstraintType {
            return .none
        }
        return constraint
    }

    // Return true if type might be of the given kind. A union or intersection type might be of a given
    // kind if at least one constituent type is of the given kind.
    func maybeTypeOfKind(_ t: Type, _ kind: TypeFlags) -> Bool {
        if t.flags.has(kind) {
            return true
        }
        if t.flags.has(.unionOrIntersection) {
            for t in t.types {
                if maybeTypeOfKind(t, kind) {
                    return true
                }
            }
        }
        return false
    }

    func maybeTypeOfKindConsideringBaseConstraint(_ t: Type, _ kind: TypeFlags) -> Bool {
        if maybeTypeOfKind(t, kind) {
            return true
        }
        let baseConstraint = getBaseConstraintOrType(t)
        return baseConstraint.exists && maybeTypeOfKind(baseConstraint, kind)
    }

    func allTypesAssignableToKind(_ source: Type, _ kind: TypeFlags) -> Bool {
        return allTypesAssignableToKindEx(source, kind, false)
    }

    func allTypesAssignableToKindEx(_ source: Type, _ kind: TypeFlags, _ strict: Bool) -> Bool {
        if source.flags.has(.union) {
            return source.types.every({ subType in allTypesAssignableToKindEx(subType, kind, strict) })
        }
        return isTypeAssignableToKindEx(source, kind, strict)
    }

    func isTypeAssignableToKind(_ source: Type, _ kind: TypeFlags) -> Bool {
        return isTypeAssignableToKindEx(source, kind, false)
    }

    func isTypeAssignableToKindEx(_ source: Type, _ kind: TypeFlags, _ strict: Bool) -> Bool {
        if source.flags.has(kind) {
            return true
        }
        if strict && source.flags.has(.anyOrUnknown | .void | .undefined | .null) {
            return false
        }
        return kind.has(.numberLike) && isTypeAssignableTo(source, numberType) || kind.has(.bigIntLike) && isTypeAssignableTo(source, bigintType) || kind.has(.stringLike) && isTypeAssignableTo(source, stringType) || kind.has(.booleanLike) && isTypeAssignableTo(source, booleanType) || kind.has(.void) && isTypeAssignableTo(source, voidType) || kind.has(.never) && isTypeAssignableTo(source, neverType) || kind.has(.null) && isTypeAssignableTo(source, nullType) || kind.has(.undefined) && isTypeAssignableTo(source, undefinedType) || kind.has(.esSymbol) && isTypeAssignableTo(source, esSymbolType) || kind.has(.nonPrimitive) && isTypeAssignableTo(source, nonPrimitiveType)
    }

    func compareProperties(_ sourceProp: Symbol, _ targetProp: Symbol, _ compareTypes: (Type, Type) -> Ternary) -> Ternary {
        // Two members are considered identical when
        // - they are public properties with identical names, optionality, and types,
        // - they are private or protected properties originating in the same declaration and having identical types
        if sourceProp == targetProp {
            return .true
        }
        let sourcePropAccessibility = getDeclarationModifierFlagsFromSymbol(sourceProp) & .nonPublicAccessibilityModifier
        let targetPropAccessibility = getDeclarationModifierFlagsFromSymbol(targetProp) & .nonPublicAccessibilityModifier
        if sourcePropAccessibility != targetPropAccessibility {
            return .false
        }
        if sourcePropAccessibility != .none {
            if getTargetSymbol(sourceProp) != getTargetSymbol(targetProp) {
                return .false
            }
        } else {
            if (sourceProp.flags & .optional) != (targetProp.flags & .optional) {
                return .false
            }
        }
        if isReadonlySymbol(sourceProp) != isReadonlySymbol(targetProp) {
            return .false
        }
        return compareTypes(getNonMissingTypeOfSymbol(sourceProp), getNonMissingTypeOfSymbol(targetProp))
    }

    func markPropertyAsReferenced(_ prop: Symbol, _ nodeForCheckWriteOnly: Node, _ isSelfTypeAccess: Bool) {
        if !prop.flags.has(.classMember) || prop.valueDeclaration.isNone {
            return
        }
        let hasPrivateModifier = hasModifier(prop.valueDeclaration, .private)
        let hasPrivateIdentifier = prop.valueDeclaration.name.exists && prop.valueDeclaration.name.kind == .privateIdentifier
        if !hasPrivateModifier && !hasPrivateIdentifier {
            return
        }
        if nodeForCheckWriteOnly.exists && isWriteOnlyAccess(nodeForCheckWriteOnly) && !prop.flags.has(.setAccessor) {
            return
        }
        if isSelfTypeAccess {
            // Find any FunctionLikeDeclaration because those create a new 'this' binding. But this should only matter for methods (or getters/setters).
            let containingMethod = findAncestor(nodeForCheckWriteOnly, isFunctionLikeDeclaration)
            if containingMethod.exists && containingMethod.symbol == prop {
                return
            }
        }
        var target = prop
        if prop.checkFlags.has(.instantiated) {
            target = valueSymbolLinks.get(prop).target
        }
        if !target.checkFlags.has(.mapped) { symbolReferenceLinks.get(target).referenceKinds |= .all }
    }

    func expandSignatureParametersWithTupleMembers(_ signature: Signature, _ restType: Type, _ restIndex: Int, _ restSymbol: Symbol) -> Slice<Symbol> {
        let elementTypes = getTypeArguments(restType)
        let elementInfos = restType.targetTupleType.elementInfos
        let associatedNames = getUniqAssociatedNamesFromTupleType(restType, restSymbol)
        var expanded = Slice<Symbol>(capacity: restIndex + elementTypes.count).appending(contentsOf: signature.parameters.prefix(restIndex))
        for (i, t) in elementTypes.enumerated() {
            let flags = elementInfos[i].flags
            var checkFlags = CheckFlags.none
            if flags.has(.variable) {
                checkFlags = .restParameter
            } else if flags.has(.optional) {
                checkFlags = .optionalParameter
            }
            let symbol = newSymbolEx(.functionScopedVariable, associatedNames[i], checkFlags)
            let links = valueSymbolLinks.get(symbol)
            if flags.has(.rest) {
                links.resolvedType = createArrayType(t)
            } else {
                links.resolvedType = t
            }
            expanded.append(symbol)
        }
        return expanded
    }

    func getUniqAssociatedNamesFromTupleType(_ t: Type, _ restSymbol: Symbol) -> Slice<Text> {
        let elementInfos = t.targetTupleType.elementInfos
        let names = Slice<Text>(zeros: elementInfos.count)
        let counters = Map<Text, Int>.make()
        for (i, info) in elementInfos.enumerated() {
            names[i] = getTupleElementLabel(info, restSymbol, i)
            // count duplicates using negative values
            counters[names[i]] -= 1
        }
        for (i, name) in names.enumerated() {
            if counters[name] == -1 {
                continue
            }
            while true {
                if counters[name] < 0 {
                    // switch to a positive suffix counter
                    counters[name] = 0
                }
                counters[name] += 1
                let candidateName = name + Text("_") + Text(number: counters[name])
                if counters[candidateName] == 0 {
                    names[i] = candidateName
                    break
                }
            }
        }
        return names
    }

    func isUnknownLikeUnionType(_ t: Type) -> Bool {
        if strictNullChecks && t.flags.has(.union) {
            if !t.objectFlags.has(.isUnknownLikeUnionComputed) {
                t.objectFlags |= .isUnknownLikeUnionComputed
                let types = t.types
                if types.count >= 3 && types[0].flags.has(.undefined) && types[1].flags.has(.null) && types.some(isEmptyAnonymousObjectType) {
                    t.objectFlags |= .isUnknownLikeUnion
                }
            }
            return t.objectFlags.has(.isUnknownLikeUnion)
        }
        return false
    }

    // Return true the given type is a primitive union type where no two literal type constituents are
    // comparable. Specifically, that means (a) the union doesn't contain literals from different enum
    // types, and (b) the union doesn't contain both enum literals and string or number literals.
    func isUniformUnionType(_ t: Type) -> Bool {
        if t.objectFlags.has(.primitiveUnion) {
            if !t.objectFlags.has(.isUniformEnumComputed) {
                t.objectFlags |= .isUniformEnumComputed | (computeIsUniformUnionType(t.types) ? .isUniformEnum : .none)
            }
            return t.objectFlags.has(.isUniformEnum)
        }
        return false
    }

    func computeIsUniformUnionType(_ types: Slice<Type>) -> Bool {
        var enumSymbol: Symbol = .none
        var hasStringOrNumberLiteral: Bool = false
        for t in types {
            if t.flags.has(.enumLike) {
                if hasStringOrNumberLiteral {
                    return false
                }
                let parent = getParentOfSymbol(t.symbol)
                if enumSymbol.isNone {
                    enumSymbol = parent
                } else if enumSymbol != parent {
                    return false
                }
            } else if t.flags.has(.stringOrNumberLiteral) {
                if enumSymbol.exists {
                    return false
                }
                hasStringOrNumberLiteral = true
            }
        }
        return true
    }

    func containsUndefinedType(_ t: Type) -> Bool {
        var t = t
        if t.flags.has(.union) {
            t = t.types[0]
        }
        return t.flags.has(.undefined)
    }

    func typeHasCallOrConstructSignatures(_ t: Type) -> Bool {
        return t.flags.has(.structuredType) && !resolveStructuredTypeMembers(t).signatures.isEmpty
    }

    func getNormalizedType(_ t: Type, _ writing: Bool) -> Type {
        var t = t
        while true {
            var n: Type = .none
            if isFreshLiteralType(t) {
                n = t.regularType
            } else if isGenericTupleType(t) {
                n = getNormalizedTupleType(t, writing)
            } else if t.objectFlags.has(.reference) {
                if t.node.exists {
                    n = createTypeReference(t.target, getTypeArguments(t))
                } else {
                    n = getSingleBaseForNonAugmentingSubtype(t)
                    if n.isNone {
                        n = t
                    }
                }
            } else if t.flags.has(.unionOrIntersection) {
                n = getNormalizedUnionOrIntersectionType(t, writing)
            } else if t.flags.has(.substitution) {
                if writing {
                    n = t.baseType
                } else {
                    n = getSubstitutionIntersection(t)
                }
            } else if t.flags.has(.simplifiable) {
                n = getSimplifiedType(t, writing)
            } else {
                return t
            }
            if n == t {
                return n
            }
            t = n
        }
    }

    func getSimplifiedType(_ t: Type, _ writing: Bool) -> Type {
        if t.flags.has(.indexedAccess) {
            return getSimplifiedIndexedAccessType(t, writing)
        } else if t.flags.has(.conditional) {
            return getSimplifiedConditionalType(t, writing)
        } else if t.flags.has(.index) {
            return getSimplifiedIndexType(t)
        }
        return t
    }

    func getSimplifiedIndexType(_ t: Type) -> Type {
        let target = t.target
        if isGenericMappedType(target) && getNameTypeFromMappedType(target).exists && !isMappedTypeWithKeyofConstraintDeclaration(target) {
            return getIndexTypeForMappedType(target, .none)
        }
        return t
    }

    // Transform an indexed access to a simpler form, if possible. Return the simpler form, or return
    // the type itself if no transformation is possible. The writing flag indicates that the type is
    // the target of an assignment.
    func getSimplifiedIndexedAccessType(_ t: Type, _ writing: Bool) -> Type {
        let key = CachedTypeKey(kind: writing ? .indexedAccessForWriting : .indexedAccessForReading, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached == circularConstraintType ? t : cached
        }
        cachedTypes[key] = t
        var result = getSimplifiedIndexedAccessTypeWorker(t, writing)
        if result != t {
            // If the simplification is a union type that includes t, remove t from the type.
            result = removeType(result, t)
            cachedTypes[key] = result
        }
        return result
    }

    func getSimplifiedIndexedAccessTypeWorker(_ t: Type, _ writing: Bool) -> Type {
        // We recursively simplify the object type as it may in turn be an indexed access type. For example, with
        // '{ [P in T]: { [Q in U]: number } }[T][U]' we want to first simplify the inner indexed access type.
        let objectType = getSimplifiedType(t.objectType, writing)
        let indexType = getSimplifiedType(t.indexType, writing)
        // T[A | B] -> T[A] | T[B] (reading)
        // T[A | B] -> T[A] & T[B] (writing)
        let distributedOverIndex = distributeObjectOverIndexType(objectType, indexType, writing)
        if distributedOverIndex.exists {
            return distributedOverIndex
        }
        // Only do the inner distributions if the index can no longer be instantiated to cause index distribution again
        if !indexType.flags.has(.instantiable) {
            // (T | U)[K] -> T[K] | U[K] (reading)
            // (T | U)[K] -> T[K] & U[K] (writing)
            // (T & U)[K] -> T[K] & U[K]
            let distributedOverObject = distributeIndexOverObjectType(objectType, indexType, writing)
            if distributedOverObject.exists {
                return distributedOverObject
            }
        }
        // So ultimately (reading):
        // ((A & B) | C)[K1 | K2] -> ((A & B) | C)[K1] | ((A & B) | C)[K2] -> (A & B)[K1] | C[K1] | (A & B)[K2] | C[K2] -> (A[K1] & B[K1]) | C[K1] | (A[K2] & B[K2]) | C[K2]
        // A generic tuple type indexed by a number exists only when the index type doesn't select a
        // fixed element. We simplify to either the combined type of all elements (when the index type
        // the actual number type) or to the combined type of all non-fixed elements.
        if isGenericTupleType(objectType) && indexType.flags.has(.numberLike) {
            let elementType = getElementTypeOfSliceOfTupleType(objectType, indexType.flags.has(.number) ? 0 : objectType.targetTupleType.fixedLength, 0, writing, false)
            if elementType.exists {
                return elementType
            }
        }
        // If the object type is a mapped type { [P in K]: E }, where K is generic, or { [P in K as N]: E }, where
        // K is generic and N is assignable to P, instantiate E using a mapper that substitutes the index type for P.
        // For example, for an index access { [P in K]: Box<T[P]> }[X], we construct the type Box<T[X]>.
        if isGenericMappedType(objectType) {
            if getMappedTypeNameTypeKind(objectType) != .remapping {
                return mapType(substituteIndexedMappedType(objectType, t.indexType), { t in getSimplifiedType(t, writing) })
            }
        }
        return t
    }

    func distributeObjectOverIndexType(_ objectType: Type, _ indexType: Type, _ writing: Bool) -> Type {
        // T[A | B] -> T[A] | T[B] (reading)
        // T[A | B] -> T[A] & T[B] (writing)
        if indexType.flags.has(.union) {
            let types = indexType.types.mapped({ t in getSimplifiedType(getIndexedAccessType(objectType, t), writing) })
            if writing {
                return getIntersectionType(types)
            }
            return getUnionType(types)
        }
        return .none
    }

    func distributeIndexOverObjectType(_ objectType: Type, _ indexType: Type, _ writing: Bool) -> Type {
        // (T | U)[K] -> T[K] | U[K] (reading)
        // (T | U)[K] -> T[K] & U[K] (writing)
        // (T & U)[K] -> T[K] & U[K]
        if objectType.flags.has(.union) || objectType.flags.has(.intersection) && !shouldDeferIndexType(objectType, .none) {
            let types = objectType.types.mapped({ t in getSimplifiedType(getIndexedAccessType(t, indexType), writing) })
            if objectType.flags.has(.intersection) || writing {
                return getIntersectionType(types)
            }
            return getUnionType(types)
        }
        return .none
    }

    func getSimplifiedConditionalType(_ t: Type, _ writing: Bool) -> Type {
        let key = CachedTypeKey(kind: writing ? .simplifiedConditionalTypeForWriting : .simplifiedConditionalTypeForReading, typeId: t.id)
        if case let (cached, ok) = cachedTypes.lookup(key), ok {
            return cached
        }
        let result = getSimplifiedConditionalTypeWorker(t, writing)
        cachedTypes[key] = result
        return result
    }

    func getSimplifiedConditionalTypeWorker(_ t: Type, _ writing: Bool) -> Type {
        let checkType = t.checkType
        let extendsType = t.extendsType
        let trueType = getTrueTypeFromConditionalType(t)
        let falseType = getFalseTypeFromConditionalType(t)
        // Simplifications for types of the form `T extends U ? T : never` and `T extends U ? never : T`.
        if falseType.flags.has(.never) && getActualTypeVariable(trueType) == getActualTypeVariable(checkType) {
            if checkType.flags.has(.any) || isTypeAssignableTo(getRestrictiveInstantiation(checkType), getRestrictiveInstantiation(extendsType)) {
                return getSimplifiedType(trueType, writing)
            } else if isIntersectionEmpty(checkType, extendsType) {
                return neverType
            }
        } else if trueType.flags.has(.never) && getActualTypeVariable(falseType) == getActualTypeVariable(checkType) {
            if !checkType.flags.has(.any) && isTypeAssignableTo(getRestrictiveInstantiation(checkType), getRestrictiveInstantiation(extendsType)) {
                return neverType
            } else if checkType.flags.has(.any) || isIntersectionEmpty(checkType, extendsType) {
                return getSimplifiedType(falseType, writing)
            }
        }
        return t
    }

    // Invokes union simplification logic to determine if an intersection is considered empty as a union constituent
    func isIntersectionEmpty(_ type1: Type, _ type2: Type) -> Bool {
        return getUnionType(.of(intersectTypes(type1, type2), neverType)).flags.has(.never)
    }

    func getSimplifiedTypeOrConstraint(_ t: Type) -> Type {
        if case let simplified = getSimplifiedType(t, false), simplified != t {
            return simplified
        }
        return getConstraintOfType(t)
    }

    func getNormalizedUnionOrIntersectionType(_ t: Type, _ writing: Bool) -> Type {
        if case let reduced = getReducedType(t), reduced != t {
            return reduced
        }
        if t.flags.has(.intersection) && shouldNormalizeIntersection(t) {
            // Normalization handles cases like
            // Partial<T>[K] & ({} | null) ==>
            // Partial<T>[K] & {} | Partial<T>[K} & null ==>
            // (T[K] | undefined) & {} | (T[K] | undefined) & null ==>
            // T[K] & {} | undefined & {} | T[K] & null | undefined & null ==>
            // T[K] & {} | T[K] & null
            let types = t.types
            let normalizedTypes = types.sameMapped({ u in getNormalizedType(u, writing) })
            if !same(normalizedTypes, types) {
                return getIntersectionType(normalizedTypes)
            }
        }
        return t
    }

    func shouldNormalizeIntersection(_ t: Type) -> Bool {
        var hasInstantiable = false
        var hasNullableOrEmpty = false
        for t in t.types {
            hasInstantiable = hasInstantiable || t.flags.has(.instantiable)
            hasNullableOrEmpty = hasNullableOrEmpty || t.flags.has(.nullable) || isEmptyAnonymousObjectType(t)
            if hasInstantiable && hasNullableOrEmpty {
                return true
            }
        }
        return false
    }

    func getNormalizedTupleType(_ t: Type, _ writing: Bool) -> Type {
        let elements = getElementTypes(t)
        let normalizedElements = elements.sameMapped({ (t: Type) -> Type in
            if t.flags.has(.simplifiable) {
                return getSimplifiedType(t, writing)
            }
            return t
        })
        if !same(elements, normalizedElements) {
            return createNormalizedTupleType(t.target, normalizedElements)
        }
        return t
    }

    func getSingleBaseForNonAugmentingSubtype(_ t: Type) -> Type {
        if !t.objectFlags.has(.reference) || !t.target.objectFlags.has(.classOrInterface) {
            return .none
        }
        let key = CachedTypeKey(kind: .equivalentBaseType, typeId: t.id)
        if t.objectFlags.has(.identicalBaseTypeCalculated) {
            return cachedTypes[key]
        }
        t.objectFlags |= .identicalBaseTypeCalculated
        let target = t.target
        if target.objectFlags.has(.class) {
            let baseTypeNode = getBaseTypeNodeOfClass(target)
            // A base type expression may circularly reference the class itself (e.g. as an argument to function call), so we only
            // check for base types specified as simple qualified names.
            if baseTypeNode.exists && !(baseTypeNode.expression.kind == .identifier) && !(baseTypeNode.expression.kind == .propertyAccessExpression) {
                return .none
            }
        }
        let bases = getBaseTypes(target)
        if bases.count != 1 {
            return .none
        }
        if getMembersOfSymbol(t.symbol).count != 0 {
            // If the interface has any members, they may subtype members in the base, so we should do a full structural comparison
            return .none
        }
        var instantiatedBase: Type = .none
        let typeParameters = target.typeParameters
        if typeParameters.isEmpty {
            instantiatedBase = bases[0]
        } else {
            instantiatedBase = instantiateType(bases[0], newTypeMapper(typeParameters, getTypeArguments(t).prefix(typeParameters.count)))
        }
        if getTypeArguments(t).count > typeParameters.count {
            instantiatedBase = getTypeWithThisArgument(instantiatedBase, getTypeArguments(t).last, false)
        }
        cachedTypes[key] = instantiatedBase
        return instantiatedBase
    }

    func getModifiersTypeFromMappedType(_ t: Type) -> Type {
        let m = t
        if m.modifiersType.isNone {
            if isMappedTypeWithKeyofConstraintDeclaration(t) {
                // If the constraint declaration is a 'keyof T' node, the modifiers type is T. We check
                // AST nodes here because, when T is a non-generic type, the logic below eagerly resolves
                // 'keyof T' to a literal union type and we can't recover T from that type.
                m.modifiersType = instantiateType(getTypeFromTypeNode(getConstraintDeclarationForMappedType(t).type), m.mapper)
            } else {
                // Otherwise, get the declared constraint type, and if the constraint type is a type parameter,
                // get the constraint of that type parameter. If the resulting type is an indexed type 'keyof T',
                // the modifiers type is T. Otherwise, the modifiers type is unknown.
                let declaredType = getTypeFromMappedTypeNode(m.declaration)
                let constraint = getConstraintTypeFromMappedType(declaredType)
                var extendedConstraint = constraint
                if constraint.exists && constraint.flags.has(.typeParameter) {
                    extendedConstraint = getConstraintOfTypeParameter(getNonDistributedTypeParameter(constraint))
                }
                if extendedConstraint.exists && extendedConstraint.flags.has(.index) {
                    m.modifiersType = instantiateType(extendedConstraint.target, m.mapper)
                } else {
                    m.modifiersType = unknownType
                }
            }
        }
        return m.modifiersType
    }

    func extractTypesOfKind(_ t: Type, _ kind: TypeFlags) -> Type {
        return filterType(t, { t in t.flags.has(kind) })
    }

    func getRegularTypeOfObjectLiteral(_ t: Type) -> Type {
        if !(isObjectLiteralType(t) && t.objectFlags.has(.freshLiteral)) {
            return t
        }
        let key = CachedTypeKey(kind: .regularObjectLiteral, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached
        }
        let resolved = resolveStructuredTypeMembers(t)
        let members = transformTypeOfMembers(t, getRegularTypeOfObjectLiteral)
        let regular = newAnonymousType(t.symbol, members, resolved.callSignatures, resolved.constructSignatures, resolved.indexInfos)
        regular.flags = resolved.flags
        regular.objectFlags |= resolved.objectFlags & ~.freshLiteral
        cachedTypes[key] = regular
        return regular
    }

    func transformTypeOfMembers(_ t: Type, _ f: (Type) -> Type) -> SymbolTable {
        let properties = getPropertiesOfObjectType(t)
        let members = SymbolTable.make(room: properties.count)
        for var property in properties {
            let original = getTypeOfSymbol(property)
            let updated = f(original)
            if updated != original {
                property = createSymbolWithType(property, updated)
            }
            members.set(property.name, property)
        }
        return members
    }
}
