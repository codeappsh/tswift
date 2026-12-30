extension Checker {
    func mapTypeWithAlias(_ t: Type, _ f: (Type) -> Type, _ alias: TypeAlias) -> Type {
        if t.flags.has(.union) && alias.exists {
            return getUnionTypeEx(t.types.mapped(f), .literal, alias, .none)
        }
        return mapType(t, f)
    }

    func mapType(_ t: Type, _ f: (Type) -> Type) -> Type {
        return mapTypeEx(t, f, false)
    }

    func mapTypeEx(_ t: Type, _ f: (Type) -> Type, _ noReductions: Bool) -> Type {
        if t.flags.has(.never) {
            return t
        }
        if !t.flags.has(.union) {
            return f(t)
        }
        let u = t
        var types = u.types
        if u.origin.exists && u.origin.flags.has(.union) {
            types = u.origin.types
        }
        var set: TemporaryTypeSet!
        defer {
            if set != nil {
                releaseTemporaryTypeSet(set)
            }
        }
        var mappedTypes: Slice<Type> = .none
        var changed: Bool = false
        for (i, s) in types.enumerated() {
            var mapped: Type = .none
            if s.flags.has(.union) {
                mapped = mapTypeEx(s, f, noReductions)
            } else {
                mapped = f(s)
            }
            if mapped != s && !changed {
                changed = true
                set = getTemporaryTypeSet()
                mappedTypes = set.values.emptied
                mappedTypes.append(contentsOf: types.prefix(i))
            }
            if changed && mapped.exists {
                mappedTypes.append(mapped)
            }
        }
        if changed {
            set.values = mappedTypes
            if mappedTypes.isEmpty {
                return .none
            }
            return getUnionTypeEx(mappedTypes, noReductions ? .none : .literal, .none, .none)
        }
        return t
    }

    func getUnionOrIntersectionType(_ types: Slice<Type>, _ isUnion: Bool, _ unionReduction: UnionReduction) -> Type {
        if isUnion {
            return getUnionTypeEx(types, unionReduction, .none, .none)
        }
        return getIntersectionType(types)
    }

    func getUnionType(_ types: Slice<Type>) -> Type {
        return getUnionTypeEx(types, .literal, .none, .none)
    }

    // We sort and deduplicate the constituent types based on object identity. If the subtypeReduction
    // flag is specified we also reduce the constituent type set to only include types that aren't subtypes
    // of other types. Subtype reduction is expensive for large union types and is possible only when union
    // types are known not to circularly reference themselves (as is the case with union types created by
    // expression constructs such as array literals and the || and ?: operators). Named types can
    // circularly reference themselves and therefore cannot be subtype reduced during their declaration.
    // For example, "type Item = string | (() => Item" is a named type that circularly references itself.
    func getUnionTypeEx(_ types: Slice<Type>, _ unionReduction: UnionReduction, _ alias: TypeAlias, _ origin: Type) -> Type {
        if types.isEmpty {
            return neverType
        }
        if types.count == 1 {
            return types[0]
        }
        // We optimize for the common case of unioning a union type with some other type (such as `undefined`).
        if types.count == 2 && origin.isNone && (types[0].flags.has(.union) || types[1].flags.has(.union)) {
            var id1 = types[0].id
            var id2 = types[1].id
            if id1 > id2 {
                (id1, id2) = (id2, id1)
            }
            let key = UnionOfUnionKey(id1: id1, id2: id2, r: unionReduction, a: getAliasKey(alias))
            var t = unionOfUnionTypes[key]
            if t.isNone {
                t = getUnionTypeWorker(types, unionReduction, alias, .none)
                unionOfUnionTypes[key] = t
            }
            return t
        }
        return getUnionTypeWorker(types, unionReduction, alias, origin)
    }

    func getUnionTypeWorker(_ types: Slice<Type>, _ unionReduction: UnionReduction, _ alias: TypeAlias, _ origin: Type) -> Type {
        var origin = origin
        let set: TemporaryTypeSet! = getTemporaryTypeSet()
        defer { releaseTemporaryTypeSet(set) }
        var (typeSet, includes) = addTypesToUnion(types, set.values.emptied)
        set.values = typeSet
        if unionReduction != .none {
            if includes.has(.anyOrUnknown) {
                if includes.has(.any) {
                    if includes.has(.includesWildcard) {
                        return wildcardType
                    } else if includes.has(.includesError) {
                        return errorType
                    }
                    return anyType
                }
                return unknownType
            }
            if includes.has(.undefined) {
                // If type set contains both undefinedType and missingType, remove missingType
                if typeSet.count >= 2 && typeSet[0] == undefinedType && typeSet[1] == missingType {
                    typeSet = typeSet.deleting(1, 2)
                }
            }
            if includes.has(.enum | .literal | .uniqueESSymbol | .templateLiteral | .stringMapping) || includes.has(.void) && includes.has(.undefined) {
                typeSet = removeRedundantLiteralTypes(typeSet, includes, unionReduction.has(.subtype))
            }
            if includes.has(.stringLiteral) && includes.has(.templateLiteral | .stringMapping) {
                typeSet = removeStringLiteralsMatchedByTemplateLiterals(typeSet)
            }
            if includes.has(.includesConstrainedTypeVariable) {
                typeSet = removeConstrainedTypeVariables(typeSet)
            }
            if unionReduction == .subtype {
                typeSet = removeSubtypes(typeSet, includes.has(.object))
                if typeSet.isNone {
                    return errorType
                }
            }
            if typeSet.isEmpty {
                if includes.has(.null) {
                    if includes.has(.includesNonWideningType) {
                        return nullType
                    }
                    return nullWideningType
                } else if includes.has(.undefined) {
                    if includes.has(.includesNonWideningType) {
                        return undefinedType
                    }
                    return undefinedWideningType
                }
                return neverType
            }
        }
        if origin.isNone && includes.has(.union) {
            let namedUnions = addNamedUnions(.none, types)
            // CompareTypes only returns 0 for identical types, so membership is a pointer lookup.
            var namedTypes: HandleSet<Type> = .none
            for u in namedUnions {
                for t in u.types {
                    namedTypes.insert(t)
                }
            }
            var reducedTypes: Slice<Type> = .none
            for t in typeSet {
                if !namedTypes.contains(t) {
                    reducedTypes.append(t)
                }
            }
            if alias.isNone && namedUnions.count == 1 && reducedTypes.isEmpty {
                return namedUnions[0]
            }
            // We create a denormalized origin type only when the union was created from one or more named unions
            // (unions with alias symbols or origins) and when there is no overlap between those named unions.
            var namedTypesCount = 0
            for u in namedUnions {
                namedTypesCount += u.types.count
            }
            if namedTypesCount + reducedTypes.count == typeSet.count {
                for t in namedUnions {
                    (reducedTypes, _) = insertType(reducedTypes, t)
                }
                origin = newUnionType(.none, reducedTypes)
            }
        }
        let objectFlags: ObjectFlags = (includes.has(.notPrimitiveUnion) ? .none : .primitiveUnion) | (includes.has(.intersection) ? .containsIntersections : .none)
        return getUnionTypeFromSortedList(typeSet, objectFlags, alias, origin)
    }

    // This function assumes the constituent type list is sorted and deduplicated.
    func getUnionTypeFromSortedList(_ types: Slice<Type>, _ precomputedObjectFlags: ObjectFlags, _ alias: TypeAlias, _ origin: Type) -> Type {
        if types.isEmpty {
            return neverType
        }
        if types.count == 1 {
            return types[0]
        }
        let key = getUnionKey(types, origin, alias)
        var t = unionTypes[key]
        if t.isNone {
            t = newUnionType(precomputedObjectFlags | getPropagatingFlagsOfTypes(types, .nullable), types)
            t.origin = origin
            t.alias = alias
            if types.count == 2 && types[0].flags.has(.booleanLiteral) && types[1].flags.has(.booleanLiteral) {
                t.flags |= .boolean
            }
            unionTypes[key] = t
        }
        return t
    }

    func addTypesToUnion(_ sourceTypes: Slice<Type>, _ types: Slice<Type>) -> (Slice<Type>, TypeFlags) {
        var types = types
        var includes: TypeFlags = .none
        func addType(_ t: Type) {
            let flags = t.flags
            // We ignore 'never' types in unions
            if flags.has(.never) {
                return
            }
            includes |= flags & .includesMask
            if flags.has(.instantiable) {
                includes |= .includesInstantiable
            }
            if flags.has(.intersection) && t.objectFlags.has(.isConstrainedTypeVariable) {
                includes |= .includesConstrainedTypeVariable
            }
            if t == wildcardType {
                includes |= .includesWildcard
            }
            if isErrorType(t) {
                includes |= .includesError
            }
            if !strictNullChecks && flags.has(.nullable) {
                if !t.objectFlags.has(.containsWideningType) {
                    includes |= .includesNonWideningType
                }
                return
            }
            types.append(t)
        }
        var lastType: Type = .none
        for t in sourceTypes {
            if t != lastType {
                let start = types.count
                defer { types = types.mergingSortedEnd(from: start) }
                if t.flags.has(.union) {
                    let u = t
                    if t.alias.exists || u.origin.exists {
                        includes |= .union
                    }
                    for s in u.types {
                        addType(s)
                    }
                } else {
                    addType(t)
                }
                lastType = t
            }
        }
        return (types, includes)
    }

    func addNamedUnions(_ namedUnions: Slice<Type>, _ types: Slice<Type>) -> Slice<Type> {
        var namedUnions = namedUnions
        for t in types {
            if t.flags.has(.union) {
                let u = t
                if t.alias.exists || u.origin.exists && !u.origin.flags.has(.union) {
                    namedUnions = namedUnions.appendingIfUnique(t)
                } else if u.origin.exists && u.origin.flags.has(.union) {
                    namedUnions = addNamedUnions(namedUnions, u.origin.types)
                }
            }
        }
        return namedUnions
    }

    func removeRedundantLiteralTypes(_ types: Slice<Type>, _ includes: TypeFlags, _ reduceVoidUndefined: Bool) -> Slice<Type> {
        var types = types
        var i = types.count
        while i > 0 {
            i -= 1
            let t = types[i]
            let flags = t.flags
            let remove = flags.has(.stringLiteral | .templateLiteral | .stringMapping) && includes.has(.string) || flags.has(.numberLiteral) && includes.has(.number) || flags.has(.bigIntLiteral) && includes.has(.bigInt) || flags.has(.uniqueESSymbol) && includes.has(.esSymbol) || reduceVoidUndefined && flags.has(.undefined) && includes.has(.void) || isFreshLiteralType(t) && containsType(types, t.regularType)
            if remove {
                types = types.deleting(i, i + 1)
            }
        }
        return types
    }

    func removeStringLiteralsMatchedByTemplateLiterals(_ types: Slice<Type>) -> Slice<Type> {
        var types = types
        let templates = types.filtered(isPatternLiteralType)
        if !templates.isEmpty {
            var i = types.count
            while i > 0 {
                i -= 1
                let t = types[i]
                if t.flags.has(.stringLiteral) && templates.some({ template in isTypeMatchedByTemplateLiteralOrStringMapping(t, template) }) {
                    types = types.deleting(i, i + 1)
                }
            }
        }
        return types
    }

    func isTypeMatchedByTemplateLiteralOrStringMapping(_ t: Type, _ template: Type) -> Bool {
        if template.flags.has(.templateLiteral) {
            // Large unions ask this for every pair of text and pattern, and nearly always the ends already differ.
            let (text, parts) = (getStringLiteralValue(t), template.texts)
            if !text.hasPrefix(parts[0]) || !text.hasSuffix(parts[parts.count - 1]) { return false }
            return isTypeMatchedByTemplateLiteralType(t, template, compareTypesAssignable)
        }
        return isMemberOfStringMapping(t, template)
    }

    func removeConstrainedTypeVariables(_ types: Slice<Type>) -> Slice<Type> {
        var types = types
        var typeVariables: Slice<Type> = .none
        // First collect a list of the type variables occurring in constraining intersections.
        for t in types {
            if t.flags.has(.intersection) && t.objectFlags.has(.isConstrainedTypeVariable) {
                var index = 0
                if !t.types[0].flags.has(.typeVariable) {
                    index = 1
                }
                typeVariables = typeVariables.appendingIfUnique(t.types[index])
            }
        }
        // For each type variable, check if the constraining intersections for that type variable fully
        // cover the constraint of the type variable; if so, remove the constraining intersections and
        // substitute the type variable.
        for typeVariable in typeVariables {
            var primitives: Slice<Type> = .none
            // First collect the primitive types from the constraining intersections.
            for t in types {
                if t.flags.has(.intersection) && t.objectFlags.has(.isConstrainedTypeVariable) {
                    var index = 0
                    if !t.types[0].flags.has(.typeVariable) {
                        index = 1
                    }
                    if t.types[index] == typeVariable {
                        (primitives, _) = insertType(primitives, t.types[1 - index])
                    }
                }
            }
            // If every constituent in the type variable's constraint is covered by an intersection of the type
            // variable and that constituent, remove those intersections and substitute the type variable.
            let constraint = getBaseConstraintOfType(typeVariable)
            if everyType(constraint, { t in containsType(primitives, t) }) {
                var i = types.count
                while i > 0 {
                    i -= 1
                    let t = types[i]
                    if t.flags.has(.intersection) && t.objectFlags.has(.isConstrainedTypeVariable) {
                        var index = 0
                        if !t.types[0].flags.has(.typeVariable) {
                            index = 1
                        }
                        if t.types[index] == typeVariable && containsType(primitives, t.types[1 - index]) {
                            types = types.deleting(i, i + 1)
                        }
                    }
                }
                (types, _) = insertType(types, typeVariable)
            }
        }
        return types
    }

    func removeSubtypes(_ types: Slice<Type>, _ hasObjectTypes: Bool) -> Slice<Type> {
        var types = types
        // [] and [T] immediately reduce to [] and [T] respectively
        if types.count < 2 {
            return types
        }
        let key = getTypeListKey(types)
        if case let cached = subtypeReductionCache[key], cached.exists {
            return cached
        }
        // We assume that redundant primitive types have already been removed from the types array and that there
        // are no any and unknown types in the array. Thus, the only possible supertypes for primitive types are empty
        // object types, and if none of those are present we can exclude primitive types from the subtype check.
        let hasEmptyObject = hasObjectTypes && types.some({ t in t.flags.has(.object) && !isGenericMappedType(t) && isEmptyResolvedType(resolveStructuredTypeMembers(t)) })
        let length = types.count
        var i = length
        var count = 0
        while i > 0 {
            i -= 1
            let source = types[i]
            if hasEmptyObject || source.flags.has(.structuredOrInstantiable) {
                // A type parameter with a union constraint may be a subtype of some union, but not a subtype of the
                // individual constituents of that union. For example, `T extends A | B` is a subtype of `A | B`, but not
                // a subtype of just `A` or just `B`. When we encounter such a type parameter, we therefore check if the
                // type parameter is a subtype of a union of all the other types.
                if source.flags.has(.typeParameter) && getBaseConstraintOrType(source).flags.has(.union) {
                    if isTypeRelatedTo(source, getUnionType(types.mapped({ (t: Type) -> Type in
                        if t == source {
                            return neverType
                        }
                        return t
                    })), strictSubtypeRelation) {
                        types = types.deleting(i, i + 1)
                    }
                    continue
                }
                // Find the first property with a unit type, if any. When constituents have a property by the same name
                // but of a different unit type, we can quickly disqualify them from subtype checks. This helps subtype
                // reduction of large discriminated union types.
                var keyProperty: Symbol = .none
                var keyPropertyType: Type = .none
                if source.flags.has(.object | .intersection | .instantiableNonPrimitive) {
                    keyProperty = getPropertiesOfType(source).find({ p in isUnitType(getTypeOfSymbol(p)) })
                }
                if keyProperty.exists {
                    keyPropertyType = getRegularTypeOfLiteralType(getTypeOfSymbol(keyProperty))
                }
                for target in types {
                    if source != target {
                        if count == 100000 {
                            // After 100000 subtype checks we estimate the remaining amount of work by assuming the
                            // same ratio of checks per element. If the estimated number of remaining type checks is
                            // greater than 1M we deem the union type too complex to represent. This for example
                            // caps union types at 1000 unique object types.
                            let estimatedCount = (count / (length - i)) * length
                            if estimatedCount > 1000000 {
                                error(currentNode, .expression_produces_a_union_type_that_is_too_complex_to_represent)
                                return .none
                            }
                        }
                        count += 1
                        if keyProperty.exists && target.flags.has(.object | .intersection | .instantiableNonPrimitive) {
                            let t = getTypeOfPropertyOfType(target, keyProperty.name)
                            if t.exists && isUnitType(t) && getRegularTypeOfLiteralType(t) != keyPropertyType {
                                continue
                            }
                        }
                        if (source == emptyObjectType || source == unknownEmptyObjectType) && target.symbol.exists && isEmptyAnonymousObjectType(target) {
                            continue
                        }
                        if isTypeRelatedTo(source, target, strictSubtypeRelation) && (!getTargetType(source).objectFlags.has(.class) || !getTargetType(target).objectFlags.has(.class) || isTypeDerivedFrom(source, target)) {
                            types = types.deleting(i, i + 1)
                            break
                        }
                    }
                }
            }
        }
        let reduced = types.cloned()
        subtypeReductionCache[key] = reduced
        return reduced
    }

    func intersectTypes(_ type1: Type, _ type2: Type) -> Type {
        if type1.isNone {
            return type2
        } else if type2.isNone {
            return type1
        }
        return getIntersectionType(.of(type1, type2))
    }

    // We normalize combinations of intersection and union types based on the distributive property of the '&'
    // operator. Specifically, because X & (A | B) is equivalent to X & A | X & B, we can transform intersection
    // types with union type constituents into equivalent union types with intersection type constituents and
    // effectively ensure that union types are always at the top level in type representations.
    //
    // We do not perform structural deduplication on intersection types. Intersection types are created only by the &
    // type operator and we can't reduce those because we want to support recursive intersection types. For example,
    // a type alias of the form "type List<T> = T & { next: List<T> }" cannot be reduced during its declaration.
    // Also, unlike union types, the order of the constituent types is preserved in order that overload resolution
    // for intersections of types with signatures can be deterministic.
    func getIntersectionType(_ types: Slice<Type>) -> Type {
        return getIntersectionTypeEx(types, .none, .none)
    }

    func getIntersectionTypeEx(_ types: Slice<Type>, _ flags: IntersectionFlags, _ alias: TypeAlias) -> Type {
        let set: TemporaryTypeSet! = getTemporaryTypeSet()
        defer { releaseTemporaryTypeSet(set) }
        let includes = addTypesToIntersection(&set.orderedSet, .none, types)
        var typeSet = set.values
        var objectFlags = ObjectFlags.none
        // An intersection type is considered empty if it contains
        // the type never, or
        // more than one unit type or,
        // an object type and a nullable type (null or undefined), or
        // a string-like type and a type known to be non-string-like, or
        // a number-like type and a type known to be non-number-like, or
        // a symbol-like type and a type known to be non-symbol-like, or
        // a void-like type and a type known to be non-void-like, or
        // a non-primitive type and a type known to be primitive.
        if includes.has(.never) {
            if typeSet.contains(silentNeverType) {
                return silentNeverType
            }
            return neverType
        }
        if strictNullChecks && includes.has(.nullable) && includes.has(.object | .nonPrimitive | .includesEmptyObject) || includes.has(.nonPrimitive) && includes.has(.disjointDomains & ~.nonPrimitive) || includes.has(.stringLike) && includes.has(.disjointDomains & ~.stringLike) || includes.has(.numberLike) && includes.has(.disjointDomains & ~.numberLike) || includes.has(.bigIntLike) && includes.has(.disjointDomains & ~.bigIntLike) || includes.has(.esSymbolLike) && includes.has(.disjointDomains & ~.esSymbolLike) || includes.has(.voidLike) && includes.has(.disjointDomains & ~.voidLike) {
            return neverType
        }
        if includes.has(.templateLiteral | .stringMapping) && includes.has(.stringLiteral) {
            var isEmptySet: Bool = false
            (typeSet, isEmptySet) = extractRedundantTemplateLiterals(typeSet)
            if isEmptySet {
                return neverType
            }
        }
        if includes.has(.any) {
            if includes.has(.includesWildcard) {
                return wildcardType
            } else if includes.has(.includesError) {
                return errorType
            }
            return anyType
        }
        if !strictNullChecks && includes.has(.nullable) {
            if includes.has(.includesEmptyObject) {
                return neverType
            } else if includes.has(.undefined) {
                return undefinedType
            }
            return nullType
        }
        if includes.has(.string) && includes.has(.stringLiteral | .templateLiteral | .stringMapping) || includes.has(.number) && includes.has(.numberLiteral) || includes.has(.bigInt) && includes.has(.bigIntLiteral) || includes.has(.esSymbol) && includes.has(.uniqueESSymbol) || includes.has(.void) && includes.has(.undefined) || includes.has(.includesEmptyObject) && includes.has(.definitelyNonNullable) {
            if !flags.has(.noSupertypeReduction) {
                typeSet = removeRedundantSupertypes(typeSet, includes)
            }
        }
        if includes.has(.includesMissingType) {
            typeSet[typeSet.index(of: undefinedType)] = missingType
        }
        if typeSet.isEmpty {
            return unknownType
        }
        if typeSet.count == 1 {
            return typeSet[0]
        }
        if typeSet.count == 2 && !flags.has(.noConstraintReduction) {
            var typeVarIndex = 0
            if !typeSet[0].flags.has(.typeVariable) {
                typeVarIndex = 1
            }
            let typeVariable = typeSet[typeVarIndex]
            let primitiveType = typeSet[1 - typeVarIndex]
            if typeVariable.flags.has(.typeVariable) && (primitiveType.flags.has(.primitive | .nonPrimitive) && !isGenericStringLikeType(primitiveType) || includes.has(.includesEmptyObject)) {
                // We have an intersection T & P or P & T, where T is a type variable and P is a primitive type, the object type, or {}.
                let constraint = getBaseConstraintOfType(typeVariable)
                // Check that T's constraint is similarly composed of primitive types, the object type, or {}.
                if constraint.exists && everyType(constraint, isPrimitiveOrObjectOrEmptyType) {
                    // If T's constraint is a subtype of P, simply return T. For example, given `T extends "a" | "b"`,
                    // the intersection `T & string` reduces to just T.
                    if isTypeStrictSubtypeOf(constraint, primitiveType) {
                        return typeVariable
                    }
                    if !(constraint.flags.has(.union) && someType(constraint, { n in isTypeStrictSubtypeOf(n, primitiveType) })) {
                        // No constituent of T's constraint is a subtype of P. If P is also not a subtype of T's constraint,
                        // then the constraint and P are unrelated, and the intersection reduces to never. For example, given
                        // `T extends "a" | "b"`, the intersection `T & number` reduces to never.
                        if !isTypeStrictSubtypeOf(primitiveType, constraint) {
                            return neverType
                        }
                    }
                    // Some constituent of T's constraint is a subtype of P, or P is a subtype of T's constraint. Thus,
                    // the intersection further constrains the type variable. For example, given `T extends string | number`,
                    // the intersection `T & "a"` is marked as a constrained type variable. Likewise, given `T extends "a" | 1`,
                    // the intersection `T & number` is marked as a constrained type variable.
                    objectFlags = .isConstrainedTypeVariable
                }
            }
        }
        let key = getIntersectionKey(typeSet, flags, alias)
        var result = intersectionTypes[key]
        if result.isNone {
            if includes.has(.union) {
                var reduced: Bool = false
                (typeSet, reduced) = intersectUnionsOfPrimitiveTypes(typeSet)
                if reduced {
                    // When the intersection creates a reduced set (which might mean that *all* union types have
                    // disappeared), we restart the operation to get a new set of combined flags. Once we have
                    // reduced we'll never reduce again, so this occurs at most once.
                    result = getIntersectionTypeEx(typeSet, flags, alias)
                } else if typeSet.every(isUnionWithUndefined) {
                    var containedUndefinedType = undefinedType
                    if typeSet.some(containsMissingType) {
                        containedUndefinedType = missingType
                    }
                    filterTypes(typeSet, isNotUndefinedType)
                    result = getUnionTypeEx(.of(getIntersectionTypeEx(typeSet, flags, .none), containedUndefinedType), .literal, alias, .none)
                } else if typeSet.every(isUnionWithNull) {
                    filterTypes(typeSet, isNotNullType)
                    result = getUnionTypeEx(.of(getIntersectionTypeEx(typeSet, flags, .none), nullType), .literal, alias, .none)
                } else if typeSet.count >= 3 && types.count > 2 {
                    // When we have three or more constituents, more than two inputs (to head off infinite reexpansion), some of which are unions, we employ a "divide and conquer" strategy
                    // where A & B & C & D is processed as (A & B) & (C & D). Since intersections of unions often produce far smaller
                    // unions of intersections than the full cartesian product (due to some intersections becoming `never`), this can
                    // dramatically reduce the overall work.
                    let middle = typeSet.count / 2
                    result = getIntersectionTypeEx(.of(getIntersectionTypeEx(typeSet.prefix(middle), flags, .none), getIntersectionTypeEx(typeSet.dropFirst(middle), flags, .none)), flags, alias)
                } else {
                    // We are attempting to construct a type of the form X & (A | B) & (C | D). Transform this into a type of
                    // the form X & A & C | X & A & D | X & B & C | X & B & D. If the estimated size of the resulting union type
                    // exceeds 100000 constituents, report an error.
                    if !checkCrossProductUnion(typeSet) {
                        return errorType
                    }
                    let constituents = getCrossProductIntersections(typeSet, flags)
                    // We attach a denormalized origin type when at least one constituent of the cross-product union is an
                    // intersection (i.e. when the intersection didn't just reduce one or more unions to smaller unions) and
                    // the denormalized origin has fewer constituents than the union itself.
                    var origin: Type = .none
                    if constituents.some(isIntersectionType) && getConstituentCountOfTypes(constituents) > getConstituentCountOfTypes(typeSet) {
                        origin = newIntersectionType(.none, typeSet)
                    }
                    result = getUnionTypeEx(constituents, .literal, alias, origin)
                }
            } else {
                result = newIntersectionType(objectFlags | getPropagatingFlagsOfTypes(types, .nullable), typeSet)
                result.alias = alias
            }
            intersectionTypes[key] = result
        }
        return result
    }

    // Add the given types to the given type set. Order is preserved, freshness is removed from literal
    // types, duplicates are removed, and nested types of the given kind are flattened into the set.
    func addTypesToIntersection(_ typeSet: inout OrderedSet<Type>, _ includes: TypeFlags, _ types: Slice<Type>) -> TypeFlags {
        var includes = includes
        for t in types {
            includes = addTypeToIntersection(&typeSet, includes, getRegularTypeOfLiteralType(t))
        }
        return includes
    }

    func addTypeToIntersection(_ typeSet: inout OrderedSet<Type>, _ includes: TypeFlags, _ t: Type) -> TypeFlags {
        var includes = includes
        var t = t
        let flags = t.flags
        if flags.has(.intersection) {
            return addTypesToIntersection(&typeSet, includes, t.types)
        }
        if isEmptyAnonymousObjectType(t) {
            if !includes.has(.includesEmptyObject) {
                includes |= .includesEmptyObject
                typeSet.add(t)
            }
        } else {
            if flags.has(.anyOrUnknown) {
                if t == wildcardType {
                    includes |= .includesWildcard
                }
                if isErrorType(t) {
                    includes |= .includesError
                }
            } else if strictNullChecks || !flags.has(.nullable) {
                if t == missingType {
                    includes |= .includesMissingType
                    t = undefinedType
                }
                if !typeSet.contains(t) {
                    if t.flags.has(.unit) && includes.has(.unit) {
                        // An enum member is a subtype of the plain literal with the same value.
                        if flags.has(.enumLiteral), typeSet.values.some({ !$0.flags.has(.enumLiteral) && $0.flags.has(.stringOrNumberLiteral) }) {
                            if case let literal = getMatchingNonEnumLiteral(t), literal.exists, typeSet.replace(literal, t) {
                                return includes | flags & .includesMask
                            }
                        } else if !flags.has(.enumLiteral) && flags.has(.stringOrNumberLiteral) && includes.has(.enumLiteral) {
                            for existing in typeSet.values {
                                if getMatchingNonEnumLiteral(existing) == t {
                                    return includes
                                }
                            }
                        }
                        // We have seen two distinct unit types which means we should reduce to an
                        // empty intersection. Adding TypeFlags.NonPrimitive causes that to happen.
                        includes |= .nonPrimitive
                    }
                    typeSet.add(t)
                }
            }
            includes |= flags & .includesMask
        }
        return includes
    }

    func removeRedundantSupertypes(_ types: Slice<Type>, _ includes: TypeFlags) -> Slice<Type> {
        var types = types
        var i = types.count
        while i > 0 {
            i -= 1
            let t = types[i]
            let remove = t.flags.has(.string) && includes.has(.stringLiteral | .templateLiteral | .stringMapping) || t.flags.has(.number) && includes.has(.numberLiteral) || t.flags.has(.bigInt) && includes.has(.bigIntLiteral) || t.flags.has(.esSymbol) && includes.has(.uniqueESSymbol) || t.flags.has(.void) && includes.has(.undefined) || isEmptyAnonymousObjectType(t) && includes.has(.definitelyNonNullable)
            if remove {
                types = types.deleting(i, i + 1)
            }
        }
        return types
    }

    /**
     * Returns true if the intersection of the template literals and string literals is the empty set,
     * for example `get${string}` & "setX", and should reduce to never.
     */
    func extractRedundantTemplateLiterals(_ types: Slice<Type>) -> (Slice<Type>, Bool) {
        var types = types
        let literals = types.filtered({ t in t.flags.has(.stringLiteral) })
        var i = types.count
        while i > 0 {
            i -= 1
            let t = types[i]
            if !t.flags.has(.templateLiteral | .stringMapping) {
                continue
            }
            for t2 in literals {
                if isTypeSubtypeOf(t2, t) {
                    // For example, `get${T}` & "getX" is just "getX", and Lowercase<string> & "foo" is just "foo"
                    types = types.deleting(i, i + 1)
                    break
                }
                if isPatternLiteralType(t) {
                    return (types, true)
                }
            }
        }
        return (types, false)
    }

    // If the given list of types contains more than one union of primitive types, replace the
    // first with a union containing an intersection of those primitive types, then remove the
    // other unions and return true. Otherwise, do nothing and return false.
    func intersectUnionsOfPrimitiveTypes(_ types: Slice<Type>) -> (Slice<Type>, Bool) {
        var types = types
        let index = types.findIndex(isPrimitiveUnion)
        if index < 0 {
            return (types, false)
        }
        // Remove all but the first union of primitive types and collect them in
        // the unionTypes array.
        var i = index + 1
        var unionTypes = types.clipped(index, i)
        while i < types.count {
            let t = types[i]
            if t.objectFlags.has(.primitiveUnion) && unionTypes.count < UnionMembers.limit {
                unionTypes.append(t)
                types = types.deleting(i, i + 1)
            } else {
                i += 1
            }
        }
        // Return false if there was only one union of primitive types
        if unionTypes.count == 1 {
            return (types, false)
        }
        // We have more than one union of primitive types, now intersect them. For each
        // type in each union we check if the type is matched in every union and if so
        // we include it in the result.
        let members = UnionMembers(unionTypes)
        defer { members.discard() }
        var result: Slice<Type> = .none
        for (number, u) in unionTypes.enumerated() {
            for t in u.types {
                if members.isFirst(number, with: t) {
                    if eachUnionContains(members, t) {
                        // undefinedType/missingType are always sorted first so we leverage that here
                        if t == undefinedType && !result.isEmpty && result[0] == missingType {
                            continue
                        }
                        if t == missingType && !result.isEmpty && result[0] == undefinedType {
                            result[0] = missingType
                            continue
                        }
                        // Those of the first union are in order already.
                        if number == 0 { result.push(t) } else { (result, _) = insertType(result, t) }
                    }
                }
            }
        }
        // Finally replace the first union with the result
        types[index] = getUnionTypeFromSortedList(result, .primitiveUnion, .none, .none)
        // Those beyond the limit, if there ever are that many.
        if unionTypes.count == UnionMembers.limit { return (intersectUnionsOfPrimitiveTypes(types).0, true) }
        return (types, true)
    }

    // Check that the given type has a match in every union. A given type is matched by
    // an identical type, a literal type by its corresponding primitive type, an enum member
    // by its plain literal, and missingType by undefinedType (and vice versa).
    func eachUnionContains(_ members: UnionMembers, _ t: Type) -> Bool {
        var unions = members.unions(with: t)
        if unions == members.all { return true }
        if t == missingType {
            unions |= members.unions(with: undefinedType)
        } else if t == undefinedType {
            unions |= members.unions(with: missingType)
        } else if case let primitive = getPrimitiveTypeOfUnit(t, true), primitive.exists {
            unions |= members.unions(with: primitive)
        }
        if case let literal = getMatchingNonEnumLiteral(t), literal.exists { unions |= members.unions(with: literal) }
        return unions == members.all
    }

    func unionContainsType(_ union: Type, _ t: Type, _ matchSymbol: Bool) -> Bool {
        let types = union.types
        if containsType(types, t) {
            return true
        }
        if t == missingType {
            return containsType(types, undefinedType)
        }
        if t == undefinedType {
            return containsType(types, missingType)
        }
        let primitive = getPrimitiveTypeOfUnit(t, matchSymbol)
        return primitive.exists && containsType(types, primitive)
    }

    private func getPrimitiveTypeOfUnit(_ t: Type, _ matchSymbol: Bool) -> Type {
        if t.flags.has(.stringLiteral) {
            return stringType
        } else if t.flags.has(.enum | .numberLiteral) {
            return numberType
        } else if t.flags.has(.bigIntLiteral) {
            return bigintType
        } else if t.flags.has(.uniqueESSymbol) && matchSymbol {
            return esSymbolType
        }
        return .none
    }

    func getCrossProductIntersections(_ types: Slice<Type>, _ flags: IntersectionFlags) -> Slice<Type> {
        let count = getCrossProductUnionSize(types)
        var intersections: Slice<Type> = .none
        for i in 0..<count {
            let constituents = types.cloned()
            var n = i
            var j = types.count - 1
            while j >= 0 {
                if types[j].flags.has(.union) {
                    let sourceTypes = types[j].types
                    let length = sourceTypes.count
                    constituents[j] = sourceTypes[n % length]
                    n = n / length
                }
                j -= 1
            }
            let t = getIntersectionTypeEx(constituents, flags, .none)
            if !t.flags.has(.never) {
                intersections.append(t)
            }
        }
        return intersections
    }

    func filterTypes(_ types: Slice<Type>, _ predicate: (Type) -> Bool) {
        for (i, t) in types.enumerated() {
            types[i] = filterType(t, predicate)
        }
    }

    func isEmptyAnonymousObjectType(_ t: Type) -> Bool {
        return t.objectFlags.has(.anonymous) && (t.objectFlags.has(.membersResolved) && isEmptyResolvedType(t) || t.symbol.exists && t.symbol.flags.has(.typeLiteral) && getMembersOfSymbol(t.symbol).count == 0)
    }

    func isEmptyResolvedType(_ t: Type) -> Bool {
        return t != anyFunctionType && !t.hasProperties && t.signatures.isEmpty && t.indexInfos.isEmpty
    }

    func isEmptyObjectType(_ t: Type) -> Bool {
        if t.flags.has(.object) {
            return !isGenericMappedType(t) && isEmptyResolvedType(resolveStructuredTypeMembers(t))
        } else if t.flags.has(.nonPrimitive) {
            return true
        } else if t.flags.has(.union) {
            return t.types.some(isEmptyObjectType)
        } else if t.flags.has(.intersection) {
            return t.types.every(isEmptyObjectType)
        }
        return false
    }

    func isPatternLiteralPlaceholderType(_ t: Type) -> Bool {
        if t.flags.has(.intersection) {
            // Return true if the intersection consists of one or more placeholders and zero or
            // more object type tags.
            var seenPlaceholder = false
            for s in t.types {
                if s.flags.has(.literal | .nullable) || isPatternLiteralPlaceholderType(s) {
                    seenPlaceholder = true
                } else if !s.flags.has(.object) {
                    return false
                }
            }
            return seenPlaceholder
        }
        return t.flags.has(.any | .string | .number | .bigInt) || isPatternLiteralType(t)
    }

    func isPatternLiteralType(_ t: Type) -> Bool {
        // A pattern literal type is a template literal or a string mapping type that contains only
        // non-generic pattern literal placeholders.
        return t.flags.has(.templateLiteral) && t.types.every(isPatternLiteralPlaceholderType) || t.flags.has(.stringMapping) && isPatternLiteralPlaceholderType(t.target)
    }

    func isGenericStringLikeType(_ t: Type) -> Bool {
        return t.flags.has(.templateLiteral | .stringMapping) && !isPatternLiteralType(t)
    }

    func filterType(_ t: Type, _ f: (Type) -> Bool) -> Type {
        if t.flags.has(.union) {
            let types = t.types
            let firstRemoved = types.findIndex({ u in !f(u) })
            if firstRemoved < 0 {
                return t
            }
            // The filtered lists are only needed while constructing the result, which copies them
            // into a new type if needed, so borrow temporary storage for them.
            let set: TemporaryTypeSet! = getTemporaryTypeSet()
            defer { releaseTemporaryTypeSet(set) }
            var filtered = set.values.emptied.appending(contentsOf: types.prefix(firstRemoved))
            for u in types.dropFirst(firstRemoved + 1) {
                if f(u) {
                    filtered.append(u)
                }
            }
            set.values = filtered
            let origin = t.origin
            var newOrigin: Type = .none
            if origin.exists && origin.flags.has(.union) {
                // If the origin type is a (denormalized) union type, filter its non-union constituents. If that ends
                // up removing a smaller number of types than in the normalized constituent set (meaning some of the
                // filtered types are within nested unions in the origin), then we can't construct a new origin type.
                // Otherwise, if we have exactly one type left in the origin set, return that as the filtered type.
                // Otherwise, construct a new filtered origin type.
                let originTypes = origin.types
                let originSet: TemporaryTypeSet! = getTemporaryTypeSet()
                defer { releaseTemporaryTypeSet(originSet) }
                var originFiltered = originSet.values.emptied
                for u in originTypes {
                    if u.flags.has(.union) || f(u) {
                        originFiltered.append(u)
                    }
                }
                originSet.values = originFiltered
                if originTypes.count - originFiltered.count == types.count - filtered.count {
                    if originFiltered.count == 1 {
                        return originFiltered[0]
                    }
                    newOrigin = newUnionType(.none, originFiltered)
                }
            }
            // filtering could remove intersections so `ContainsIntersections` might be forwarded "incorrectly"
            // it is purely an optimization hint so there is no harm in accidentally forwarding it
            return getUnionTypeFromSortedList(filtered, t.objectFlags & (.primitiveUnion | .containsIntersections), .none, newOrigin)
        }
        if t.flags.has(.never) || f(t) {
            return t
        }
        return neverType
    }

    func removeType(_ t: Type, _ targetType: Type) -> Type {
        if !t.flags.has(.union) {
            if t == targetType {
                return neverType
            }
            return t
        }
        if case let origin = t.origin, origin.exists, origin.flags.has(.union), containsType(origin.types, targetType) {
            return filterType(t, { t in t != targetType })
        }
        let types = t.types
        if types.count == 2 {
            switch targetType {
            case types[0]:
                return types[1]
            case types[1]:
                return types[0]
            default:
                break
            }
            return t
        }
        if case let (i, ok) = types.binarySearch(targetType, compareTypes), ok {
            // Remove the target type from the slice.
            let set: TemporaryTypeSet! = getTemporaryTypeSet()
            defer { releaseTemporaryTypeSet(set) }
            set.values = set.values.emptied.appending(contentsOf: types.prefix(i))
            set.values.append(contentsOf: types.dropFirst(i + 1))
            let filtered = set.values
            return getUnionTypeFromSortedList(filtered, t.objectFlags & (.primitiveUnion | .containsIntersections), .none, .none)
        }
        return t
    }

    func isErrorType(_ t: Type) -> Bool {
        // The only 'any' types that have alias symbols are those manufactured by getTypeFromTypeAliasReference for
        // a reference to an unresolved symbol. We want those to behave like the errorType.
        return t == errorType || t.flags.has(.any) && t.alias.exists
    }

    func checkCrossProductUnion(_ types: Slice<Type>) -> Bool {
        let size = getCrossProductUnionSize(types)
        if size >= 100_000 {
            error(currentNode, .expression_produces_a_union_type_that_is_too_complex_to_represent)
            return false
        }
        return true
    }

    func getCrossProductUnionSize(_ types: Slice<Type>) -> Int {
        var size = 1
        for t in types {
            if t.flags.has(.union) {
                let n = t.types.count
                // Cap the result to avoid integer overflow when computing the cross product of many large unions.
                // In TypeScript, number overflow produces Infinity which naturally exceeds the limit check;
                // in Go, we must guard against int wrapping to zero or negative.
                if n > 0 && size > Int.max / n {
                    return Int.max
                }
                size *= n
            } else if t.flags.has(.never) {
                return 0
            }
        }
        return size
    }
}
