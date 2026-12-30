extension Checker {
    func instantiateType(_ t: Type, _ m: Mapper) -> Type {
        return instantiateTypeWithAlias(t, m, .none)
    }

    @inline(never)
    private func reportExcessiveInstantiation() -> Type {
        // We have reached 100 recursive type instantiations, or 5M type instantiations caused by the same statement
        // or expression. There is a very high likelihood we're dealing with a combination of infinite generic types
        // that perpetually generate new type identities, so we stop the recursion here by yielding the error type.
        let circularTypeNames = getCircularTypeNames()
        if circularTypeNames.count == 1 {
            error(currentNode, .instantiations_of_type_0_appear_infinitely_circular, [.string(circularTypeNames[0])])
        } else if circularTypeNames.count > 1 {
            error(currentNode, .instantiations_of_the_following_types_appear_infinitely_circular_Colon_0, [.string(quotedAndCommaSeparated(circularTypeNames))])
        } else {
            error(currentNode, .type_instantiation_is_excessively_deep_and_possibly_infinite)
        }
        return errorType
    }

    func instantiateTypeWithAlias(_ t: Type, _ m: Mapper, _ alias: TypeAlias) -> Type {
        // Check for type variables in the alias, so things like `type Brand<T> = number & {}` can potentially be copied with new alias type args, despite them being unreferenced.
        // This is the behavior most people using aliases expect, and prevents the cache from leaking type parameters outside their scope of validity.
        // tests/cases/compiler/declarationEmitArrowFunctionNoRenaming.ts contains an example of this, which previously only worked in strada via some input node reuse logic instead.
        if t.isNone || m.isNone || !(couldContainTypeVariables(t) || (t.alias.exists && !t.alias.typeArguments.isEmpty && t.alias.typeArguments.some(couldContainTypeVariables))) {
            return t
        }
        if instantiationStack.count == 100 || instantiationCount >= 5_000_000 {
            return reportExcessiveInstantiation()
        }
        let index = findActiveMapper(m)
        var key: TypeKey = .none
        if index == -1 {
            // A newly pushed mapper has an empty cache, and the result is not cached below.
            pushActiveMapper(m)
        } else {
            key = getActiveMapperCacheKey(t, alias)
            if case let (cachedType, ok) = activeTypeMappersCaches[index].lookup(key), ok {
                return cachedType
            }
        }
        totalInstantiationCount += 1
        instantiationCount += 1
        instantiationStack.append(t)
        let result = instantiateTypeWorker(t, m, alias)
        if index == -1 {
            popActiveMapper()
        } else {
            activeTypeMappersCaches[index][key] = result
        }
        instantiationStack[instantiationStack.count - 1] = .none
        instantiationStack.removeLast()
        return result
    }

    func getCircularTypeNames() -> Slice<Text> {
        let typeCounts = Map<Type, Int>.make()
        var circularTypeNames: Slice<Text> = .none
        for t in instantiationStack {
            typeCounts[t] = typeCounts[t] + 1
            if typeCounts[t] == 3 {
                var symbol = t.symbol
                if t.alias.exists {
                    symbol = t.alias.symbol
                }
                if symbol.exists && !symbol.name.isEmpty && symbol.name[0] != 0xfe {
                    if case let name = symbolToString(symbol), !circularTypeNames.contains(name) {
                        circularTypeNames.append(name)
                    }
                }
            }
        }
        return circularTypeNames
    }

    func pushActiveMapper(_ mapper: Mapper) {
        activeMappers.append(mapper)
        let spare = spareTypeMapperCaches.last
        if spare.exists { spareTypeMapperCaches.removeLast() }
        activeTypeMappersCaches.append(spare.or(.make()))
    }

    func popActiveMapper() {
        activeMappers.removeLast()
        let cache = activeTypeMappersCaches.last
        cache.removeAll()
        activeTypeMappersCaches.removeLast()
        spareTypeMapperCaches.append(cache)
    }

    func findActiveMapper(_ mapper: Mapper) -> Int {
        return activeMappers.findLastIndex({ m in m == mapper })
    }

    func clearActiveMapperCaches() {
        for i in 0..<activeTypeMappersCaches.count {
            activeTypeMappersCaches[i].removeAll()
        }
    }

    // Return true if the given type could possibly reference a type parameter for which
    // we perform type inference (i.e. a type parameter of a generic function). We cache
    // results for union and intersection types for performance reasons.
    @inline(__always)
    func couldContainTypeVariables(_ t: Type) -> Bool {
        if !t.flags.has(.structuredOrInstantiable) {
            return false
        }
        let objectFlags = t.objectFlags
        if objectFlags.has(.couldContainTypeVariablesComputed) {
            return objectFlags.has(.couldContainTypeVariables)
        }
        return couldContainTypeVariablesWorker(t)
    }

    @inline(never)
    func couldContainTypeVariablesWorker(_ t: Type) -> Bool {
        let objectFlags = t.objectFlags
        let result = t.flags.has(.instantiable) || t.flags.has(.object) && !isNonGenericTopLevelType(t) && (objectFlags.has(.reference) && (t.node.exists || getTypeArguments(t).some(couldContainTypeVariables)) || objectFlags.has(.anonymous) && t.symbol.exists && t.symbol.flags.has(.function | .method | .class | .typeLiteral | .objectLiteral) && t.symbol.declarationList.exists && !isModuleWrapperSymbol(t.symbol) || objectFlags.has(.mapped | .reverseMapped | .objectRestType | .instantiationExpressionType)) || t.flags.has(.unionOrIntersection) && !t.flags.has(.enumLiteral) && !isNonGenericTopLevelType(t) && t.types.some(couldContainTypeVariables)
        t.objectFlags |= .couldContainTypeVariablesComputed | (result ? .couldContainTypeVariables : .none)
        return result
    }

    func isNonGenericTopLevelType(_ t: Type) -> Bool {
        if t.alias.exists && t.alias.typeArguments.isEmpty {
            var declaration = getDeclarationOfKind(t.alias.symbol, .typeAliasDeclaration)
            if declaration.isNone {
                declaration = getDeclarationOfKind(t.alias.symbol, .jsTypeAliasDeclaration)
            }
            return declaration.exists && findAncestorOrQuit(declaration.parent, { (n: Node) -> FindAncestorResult in
                switch n.kind {
                case .sourceFile:
                    return .true
                case .moduleDeclaration:
                    return .false
                default:
                    break
                }
                return .quit
            }).exists
        }
        return false
    }

    func instantiateTypeWorker(_ t: Type, _ m: Mapper, _ alias: TypeAlias) -> Type {
        var alias = alias
        let flags = t.flags
        if flags.has(.typeParameter) {
            return getMappedType(t, m)
        } else if flags.has(.object) {
            let objectFlags = t.objectFlags
            if objectFlags.has(.reference | .anonymous | .mapped) {
                if objectFlags.has(.reference) && t.node.isNone {
                    let resolvedTypeArguments = t.typeArguments
                    let newTypeArguments = instantiateTypes(resolvedTypeArguments, m)
                    if same(newTypeArguments, resolvedTypeArguments) {
                        return t
                    }
                    let result = createNormalizedTypeReference(t.target, newTypeArguments)
                    if result.typeArguments.start != newTypeArguments.start { newTypeArguments.discard() }
                    return result
                }
                if objectFlags.has(.reverseMapped) {
                    return instantiateReverseMappedType(t, m)
                }
                return getObjectTypeInstantiation(t, m, alias)
            }
            return t
        } else if flags.has(.unionOrIntersection) {
            var source = t
            if t.flags.has(.union) {
                let origin = t.origin
                if origin.exists && origin.flags.has(.unionOrIntersection) {
                    source = origin
                }
            }
            let types = source.types
            let newTypes = instantiateTypes(types, m)
            if same(newTypes, types) && alias.symbol == t.alias.symbol {
                return t
            }
            if alias.isNone {
                alias = instantiateTypeAlias(t.alias, m)
            }
            if source.flags.has(.intersection) {
                return getIntersectionTypeEx(newTypes, .none, alias)
            }
            return getUnionTypeEx(newTypes, .literal, alias, .none)
        } else if flags.has(.index) {
            return getIndexType(instantiateType(t.target, m))
        } else if flags.has(.indexedAccess) {
            if alias.isNone {
                alias = instantiateTypeAlias(t.alias, m)
            }
            let d = t
            return getIndexedAccessTypeEx(instantiateType(d.objectType, m), instantiateType(d.indexType, m), d.accessFlags, .none, alias)
        } else if flags.has(.templateLiteral) {
            return getTemplateLiteralType(t.texts, instantiateTypes(t.types, m))
        } else if flags.has(.stringMapping) {
            return getStringMappingType(t.symbol, instantiateType(t.target, m))
        } else if flags.has(.conditional) {
            return getConditionalTypeInstantiation(t, combineTypeMappers(t.mapper, m), false, alias)
        } else if flags.has(.substitution) {
            let newBaseType = instantiateType(t.baseType, m)
            if isNoInferType(t) {
                return getNoInferType(newBaseType)
            }
            let newConstraint = instantiateType(t.substitutionConstraint, m)
            // A substitution type originates in the true branch of a conditional type and can be resolved
            // to just the base type in the same cases as the conditional type resolves to its true branch
            // (because the base type is then known to satisfy the constraint).
            if newBaseType.flags.has(.typeVariable) && isGenericType(newConstraint) {
                return getSubstitutionType(newBaseType, newConstraint)
            }
            if newConstraint.flags.has(.anyOrUnknown) || isTypeAssignableTo(getRestrictiveInstantiation(newBaseType), getRestrictiveInstantiation(newConstraint)) {
                return newBaseType
            }
            if newBaseType.flags.has(.typeVariable) {
                return getSubstitutionType(newBaseType, newConstraint)
            }
            return getIntersectionType(.of(newConstraint, newBaseType))
        }
        return t
    }

    // Handles instantiation of the following object types:
    // AnonymousType (ObjectFlagsAnonymous|ObjectFlagsSingleSignatureType)
    // TypeReference with node != nil (ObjectFlagsReference)
    // InstantiationExpressionType (ObjectFlagsInstantiationExpressionType)
    // MappedType (ObjectFlagsMapped)
    func getObjectTypeInstantiation(_ t: Type, _ m: Mapper, _ alias: TypeAlias) -> Type {
        var declaration: Node = .none
        var target: Type = .none
        var typeParameters: Slice<Type> = .none
        if t.objectFlags.has(.reference) {
            declaration = t.node
        } else if t.objectFlags.has(.instantiationExpressionType) {
            declaration = t.node
        } else {
            declaration = t.symbol.declarationList[0]
        }
        let links = typeNodeLinks.get(declaration)
        if t.objectFlags.has(.reference) {
            target = links.resolvedType
        } else if t.objectFlags.has(.instantiated) {
            target = t.target
        } else {
            target = t
        }
        typeParameters = links.outerTypeParameters
        if typeParameters.isNone {
            // The first time an anonymous type is instantiated we compute and store a list of the type
            // parameters that are in scope (and therefore potentially referenced). For type literals that
            // aren't the right hand side of a generic type alias declaration we optimize by reducing the
            // set of type parameters to those that are possibly referenced in the literal.
            typeParameters = getOuterTypeParameters(declaration, true)
            if target.alias.typeArguments.isEmpty {
                if t.objectFlags.has(.reference | .instantiationExpressionType) {
                    typeParameters = typeParameters.filtered({ tp in isTypeParameterPossiblyReferenced(tp, declaration) })
                } else if target.symbol.flags.has(.method | .typeLiteral) {
                    typeParameters = typeParameters.filtered({ tp in t.symbol.declarationList.some({ d in isTypeParameterPossiblyReferenced(tp, d) }) })
                }
            }
            if typeParameters.isNone {
                typeParameters = Slice<Type>.empty
            }
            links.setOuterTypeParameters(typeParameters)
        }
        if typeParameters.isEmpty {
            return t
        }
        // We are instantiating an anonymous type that has one or more type parameters in scope. Apply the
        // mapper to the type parameters to produce the effective list of type arguments, and compute the
        // instantiation cache key from the type IDs of the type arguments.
        let typeArguments = Slice<Type>(zeros: typeParameters.count)
        for (i, tp) in typeParameters.enumerated() {
            typeArguments[i] = mapTypeWithCompositeMapper(tp, t.mapper, m)
        }
        var newAlias = alias
        if newAlias.isNone {
            newAlias = instantiateTypeAlias(t.alias, m)
        }
        let data = target
        let key = getTypeInstantiationKey(typeArguments, newAlias, t.objectFlags.has(.singleSignatureType))
        if data.instantiations.isNone {
            data.instantiations = Map<TypeKey, Type>.make()
            // The identity instantiation isn't the declared type itself when the type is declared in a
            // distributive context, as instantiation maps distributed type parameters back to their
            // non-distributed form.
            if !isInDistributiveContext(declaration, .none) {
                data.instantiations[getTypeInstantiationKey(typeParameters, target.alias, false)] = target
            }
        }
        var result = data.instantiations[key]
        if result.exists {
            typeArguments.discard()
        } else {
            var newMapper = newTypeMapper(typeParameters, typeArguments)
            if target.objectFlags.has(.singleSignatureType) && m.exists {
                newMapper = combineTypeMappers(newMapper, m)
            }
            if target.objectFlags.has(.reference) {
                result = createDeferredTypeReference(t.target, t.node, newMapper, newAlias)
            } else if target.objectFlags.has(.mapped) {
                result = instantiateMappedType(target, typeParameters, newMapper, newAlias)
            } else {
                result = instantiateAnonymousType(target, newMapper, newAlias)
            }
            data.instantiations[key] = result
            if result.flags.has(.objectFlagsType) && !result.objectFlags.has(.couldContainTypeVariablesComputed) {
                // if `result` is one of the object types we tried to make (it may not be, due to how `instantiateMappedType` works), we can carry forward the type variable containment check from the input type arguments
                let resultCouldContainObjectFlags = typeArguments.some(couldContainTypeVariables)
                if !result.objectFlags.has(.couldContainTypeVariablesComputed) {
                    if result.objectFlags.has(.mapped | .anonymous | .reference) {
                        result.objectFlags |= .couldContainTypeVariablesComputed | (resultCouldContainObjectFlags ? .couldContainTypeVariables : .none)
                    } else {
                        // If none of the type arguments for the outer type parameters contain type variables, it follows
                        // that the instantiated type doesn't reference type variables.
                        // Intrinsics have `CouldContainTypeVariablesComputed` pre-set, so this should only cover unions and intersections resulting from `instantiateMappedType`
                        result.objectFlags |= !resultCouldContainObjectFlags ? .couldContainTypeVariablesComputed : .none
                    }
                }
            }
            // A mapper of one type parameter has its replacement in it.
            if typeArguments.count == 1 { typeArguments.discard() }
        }
        return result
    }

    func isTypeParameterPossiblyReferenced(_ tp: Type, _ node: Node) -> Bool {
        func containsReference(_ node: Node) -> Bool {
            switch node.kind {
            case .thisType:
                return tp.isThisType
            case .typeReference:
                // use worker because we're looking for === equality
                if !tp.isThisType && node.typeArguments.nodes.isEmpty && getSymbolFromTypeReference(node) == tp.symbol {
                    return true
                }
            case .typeQuery:
                let entityName = node.asTypeQueryNode.exprName
                let firstIdentifier = getFirstIdentifier(entityName)
                if !isThisIdentifier(firstIdentifier) {
                    let firstIdentifierSymbol = getResolvedSymbol(firstIdentifier)
                    let tpDeclaration = tp.symbol.declarationList[0]  // There is exactly one declaration, otherwise `containsReference` is not called
                    var tpScope: Node = .none
                    if tpDeclaration.kind == .typeParameter {
                        tpScope = tpDeclaration.parent
                    } else if tp.isThisType {
                        tpScope = tpDeclaration
                    }
                    if tpScope.exists {
                        return firstIdentifierSymbol.declarationList.some({ d in isNodeDescendantOf(d, tpScope) }) || node.typeArguments.nodes.some(containsReference)
                    }
                }
                return true
            case .methodDeclaration, .methodSignature:
                let returnType = node.type
                return returnType.isNone && node.body.exists || node.typeParameters.nodes.some(containsReference) || node.parameters.nodes.some(containsReference) || returnType.exists && containsReference(returnType)
            default:
                break
            }
            return node.forEachChild(containsReference)
        }
        // If the type parameter doesn't have exactly one declaration, if there are intervening statement blocks
        // between the node and the type parameter declaration, if the node contains actual references to the
        // type parameter, or if the node contains type queries that we can't prove couldn't contain references to the type parameter,
        // we consider the type parameter possibly referenced.
        if tp.symbol.exists && tp.symbol.declarationList.count == 1 {
            let container = tp.symbol.declarationList[0].parent
            var n = node
            while n != container {
                if n.isNone || n.kind == .block || n.kind == .conditionalType && containsReference(n.asConditionalTypeNode.extendsType) {
                    return true
                }
                n = n.parent
            }
            return containsReference(node)
        }
        return true
    }

    func instantiateAnonymousType(_ t: Type, _ m: Mapper, _ alias: TypeAlias) -> Type {
        var m = m
        var alias = alias
        let result = newObjectType(t.objectFlags & ~(.couldContainTypeVariablesComputed | .couldContainTypeVariables) | .instantiated, t.symbol)
        if t.objectFlags.has(.mapped) {
            result.declaration = t.declaration
            // C.f. instantiateSignature
            let origTypeParameter = getTypeParameterFromMappedType(t)
            let freshTypeParameter = cloneTypeParameter(origTypeParameter)
            result.typeParameter = freshTypeParameter
            m = combineTypeMappers(newSimpleTypeMapper(origTypeParameter, freshTypeParameter), m)
            freshTypeParameter.mapper = m
        } else if t.objectFlags.has(.instantiationExpressionType) {
            result.node = t.node
        }
        if alias.isNone {
            alias = instantiateTypeAlias(t.alias, m)
        }
        result.alias = alias
        if alias.exists && !alias.typeArguments.isEmpty {
            result.objectFlags |= getPropagatingFlagsOfTypes(result.alias.typeArguments, .none)
        }
        let d = result
        d.target = t
        d.mapper = m
        return result
    }

    func getConditionalTypeInstantiation(_ t: Type, _ mapper: Mapper, _ forConstraint: Bool, _ alias: TypeAlias) -> Type {
        let root = t.root
        if !root.outerTypeParameters.isEmpty {
            // We are instantiating a conditional type that has one or more type parameters in scope. Apply the
            // mapper to the type parameters to produce the effective list of type arguments, and compute the
            // instantiation cache key from the type IDs of the type arguments.
            let typeArguments = root.outerTypeParameters.mapped({ map($0, with: mapper) })
            let key = getConditionalTypeKey(typeArguments, alias, forConstraint)
            var result = root.instantiations[key]
            if result.exists {
                typeArguments.discard()
            } else {
                let newMapper = newTypeMapper(root.outerTypeParameters, typeArguments)
                let checkType = root.checkType
                var distributionType: Type = .none
                if root.isDistributive {
                    distributionType = getReducedType(getMappedType(checkType, newMapper))
                }
                // Distributive conditional types are distributed over union types. For example, when the
                // distributive conditional type T extends U ? X : Y is instantiated with A | B for T, the
                // result is (A extends U ? X : Y) | (B extends U ? X : Y).
                if distributionType.exists && checkType != distributionType && distributionType.flags.has(.union | .never) {
                    result = mapTypeWithAlias(distributionType, { t in getConditionalType(root, prependTypeMapping(checkType, t, newMapper), forConstraint, .none) }, alias)
                } else {
                    result = getConditionalType(root, newMapper, forConstraint, alias)
                }
                root.instantiations[key] = result
                // A mapper of one type parameter has its replacement in it.
                if typeArguments.count == 1 { typeArguments.discard() }
            }
            return result
        }
        return t
    }

    func cloneTypeParameter(_ tp: Type) -> Type {
        let result = newTypeParameter(tp.symbol)
        result.target = tp
        return result
    }

    func getHomomorphicTypeVariable(_ t: Type) -> Type {
        let constraintType = getActualTypeVariable(getConstraintTypeFromMappedType(t))
        if constraintType.flags.has(.index) {
            let typeVariable = getActualTypeVariable(constraintType.target)
            if typeVariable.flags.has(.typeParameter) {
                return typeVariable
            }
        }
        return .none
    }

    func instantiateMappedType(_ t: Type, _ typeParameters: Slice<Type>, _ m: Mapper, _ alias: TypeAlias) -> Type {
        // For a homomorphic mapped type { [P in keyof T]: X }, where T is some type variable, the mapping
        // operation depends on T as follows:
        // * If T is a primitive type no mapping is performed and the result is simply T.
        // * If T is a union type we distribute the mapped type over the union.
        // * If T is an array we map to an array where the element type has been transformed.
        // * If T is a tuple we map to a tuple where the element types have been transformed.
        // * If T is an intersection of array or tuple types we map to an intersection of transformed array or tuple types.
        // * Otherwise we map to an object type where the type of each property has been transformed.
        // For example, when T is instantiated to a union type A | B, we produce { [P in keyof A]: X } |
        // { [P in keyof B]: X }, and when when T is instantiated to a union type A | undefined, we produce
        // { [P in keyof A]: X } | undefined.
        let d = t
        let typeVariable = getHomomorphicTypeVariable(t)
        func instantiateConstituent(_ s: Type) -> Type {
            if !s.flags.has(.anyOrUnknown | .instantiableNonPrimitive | .object | .intersection) || s == wildcardType || isErrorType(s) {
                return s
            }
            if d.declaration.nameType.isNone {
                if isArrayType(s) || s.flags.has(.any) && findResolutionCycleStartIndex(Entity(typeVariable), .resolvedBaseConstraint) < 0 && hasArrayOrTypeTypeConstraint(typeVariable) {
                    return instantiateMappedArrayType(s, t, prependTypeMapping(typeVariable, s, m))
                }
                if isTupleType(s) {
                    return instantiateMappedTupleType(s, t, typeVariable, m)
                }
                if isArrayOrTupleOrIntersection(s) {
                    return getIntersectionType(s.types.mapped(instantiateConstituent))
                }
            }
            return getMappedTypeConstituentInstantiation(t, typeParameters, typeVariable, s, m)
        }
        if typeVariable.exists {
            let mappedTypeVariable = instantiateType(typeVariable, m)
            if typeVariable != mappedTypeVariable {
                return mapTypeWithAlias(getReducedType(mappedTypeVariable), instantiateConstituent, alias)
            }
        }
        // If the constraint type of the instantiation is the wildcard type, return the wildcard type.
        if instantiateType(getConstraintTypeFromMappedType(t), m) == wildcardType {
            return wildcardType
        }
        return instantiateAnonymousType(t, m, alias)
    }

    // Returns the instantiation of the homomorphic mapped type t for a single constituent of its type variable.
    // The result is cached under the key getObjectTypeInstantiation computes when the result is itself instantiated,
    // such that instantiating it again yields the same type instead of a structurally identical duplicate. The key
    // is independent of any alias of the enclosing instantiation, since that alias doesn't propagate to constituents.
    func getMappedTypeConstituentInstantiation(_ t: Type, _ typeParameters: Slice<Type>, _ typeVariable: Type, _ s: Type, _ m: Mapper) -> Type {
        let mapper = prependTypeMapping(typeVariable, s, m)
        if map(typeVariable, with: mapper) != s {
            // When s is itself a type parameter mapped by m, the merged mapper maps the type variable to the mapping
            // of s. The result then differs from the instantiation for its key, so it isn't cached.
            return instantiateAnonymousType(t, mapper, .none)
        }
        let alias = instantiateTypeAlias(t.alias, mapper)
        let key = getTypeInstantiationKey(typeParameters.mapped({ map($0, with: mapper) }), alias, false)
        let data = t
        var result = data.instantiations[key]
        if result.isNone {
            result = instantiateAnonymousType(t, mapper, alias)
            data.instantiations[key] = result
        }
        return result
    }

    func hasArrayOrTypeTypeConstraint(_ typeVariable: Type) -> Bool {
        let constraint = getConstraintOfTypeParameter(typeVariable)
        return constraint.exists && everyType(constraint, isArrayOrTupleType)
    }

    func instantiateMappedArrayType(_ arrayType: Type, _ mappedType: Type, _ m: Mapper) -> Type {
        let elementType = instantiateMappedTypeTemplate(mappedType, numberType, true, m)
        if isErrorType(elementType) {
            return errorType
        }
        return createArrayTypeEx(elementType, getModifiedReadonlyState(isReadonlyArrayType(arrayType), getMappedTypeModifiers(mappedType)))
    }

    func instantiateMappedTupleType(_ tupleType: Type, _ mappedType: Type, _ typeVariable: Type, _ m: Mapper) -> Type {
        // We apply the mapped type's template type to each of the fixed part elements. For variadic elements, we
        // apply the mapped type itself to the variadic element type. For other elements in the variable part of the
        // tuple, we surround the element type with an array type and apply the mapped type to that. This ensures
        // that we get sequential property key types for the fixed part of the tuple, and property key type number
        // for the remaining elements. For example
        //
        //   type Keys<T> = { [K in keyof T]: K };
        //   type Foo<T extends any[]> = Keys<[string, string, ...T, string]>; // ["0", "1", ...Keys<T>, number]
        //
        let elementInfos = tupleType.targetTupleType.elementInfos
        let fixedLength = tupleType.targetTupleType.fixedLength
        var fixedMapper = m
        if fixedLength != 0 {
            fixedMapper = prependTypeMapping(typeVariable, tupleType, m)
        }
        let modifiers = getMappedTypeModifiers(mappedType)
        let elementTypes = getElementTypes(tupleType)
        let newElementTypes = Slice<Type>(zeros: elementTypes.count)
        let newElementInfos = elementInfos.cloned()
        for (i, e) in elementTypes.enumerated() {
            let flags = elementInfos[i].flags
            var mapped: Type = .none
            if i < fixedLength {
                mapped = instantiateMappedTypeTemplate(mappedType, getStringLiteralType(Text(number: i)), flags.has(.optional), fixedMapper)
            } else if flags.has(.variadic) {
                mapped = instantiateType(mappedType, prependTypeMapping(typeVariable, e, m))
            } else {
                mapped = getElementTypeOfArrayType(instantiateType(mappedType, prependTypeMapping(typeVariable, createArrayType(e), m)))
                if mapped.isNone {
                    mapped = unknownType
                }
            }
            if modifiers.has(.includeOptional) {
                if flags.has(.required) {
                    newElementInfos[i] = TupleElement.make(flags: .optional, labeledDeclaration: newElementInfos[i].labeledDeclaration)
                }
            } else if modifiers.has(.excludeOptional) {
                if flags.has(.optional) {
                    newElementInfos[i] = TupleElement.make(flags: .required, labeledDeclaration: newElementInfos[i].labeledDeclaration)
                }
            }
            newElementTypes[i] = mapped
        }
        let newReadonly = getModifiedReadonlyState(tupleType.targetTupleType.isReadonlyTuple, getMappedTypeModifiers(mappedType))
        if newElementTypes.contains(errorType) {
            return errorType
        }
        return createTupleTypeEx(newElementTypes, newElementInfos, newReadonly)
    }

    func instantiateMappedTypeTemplate(_ t: Type, _ key: Type, _ isOptional: Bool, _ m: Mapper) -> Type {
        let templateMapper = appendTypeMapping(m, getTypeParameterFromMappedType(t), key)
        let propType = instantiateType(getTemplateTypeFromMappedType(t.target.or(t)), templateMapper)
        let modifiers = getMappedTypeModifiers(t)
        if strictNullChecks && modifiers.has(.includeOptional) && !maybeTypeOfKind(propType, .undefined | .void) {
            return getOptionalType(propType, true)
        } else if strictNullChecks && modifiers.has(.excludeOptional) && isOptional {
            return removeMissingOrUndefinedType(propType)
        } else {
            return propType
        }
    }

    func getTypeParameterFromMappedType(_ t: Type) -> Type {
        let m = t
        if m.typeParameter.isNone {
            m.typeParameter = getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(m.declaration.typeParameter))
        }
        return m.typeParameter
    }

    func getConstraintTypeFromMappedType(_ t: Type) -> Type {
        let m = t
        if m.constraintType.isNone {
            m.constraintType = getConstraintOfTypeParameter(getTypeParameterFromMappedType(t)).or(errorType)
        }
        return m.constraintType
    }

    func getNameTypeFromMappedType(_ t: Type) -> Type {
        let m = t
        if m.declaration.nameType.isNone {
            return .none
        }
        if m.nameType.isNone {
            m.nameType = instantiateType(getTypeFromTypeNode(m.declaration.nameType), m.mapper)
        }
        return m.nameType
    }

    func getTemplateTypeFromMappedType(_ t: Type) -> Type {
        let m = t
        if m.templateType.isNone {
            if m.declaration.type.exists {
                m.templateType = instantiateType(addOptionalityEx(getTypeFromTypeNode(m.declaration.type), true, getMappedTypeModifiers(t).has(.includeOptional)), m.mapper)
            } else {
                m.templateType = errorType
            }
        }
        return m.templateType
    }

    func isMappedTypeWithKeyofConstraintDeclaration(_ t: Type) -> Bool {
        let constraintDeclaration = getConstraintDeclarationForMappedType(t)
        return constraintDeclaration.kind == .typeOperator && constraintDeclaration.asTypeOperatorNode.operatorKind == .keyOfKeyword
    }

    func getConstraintDeclarationForMappedType(_ t: Type) -> Node {
        return t.declaration.typeParameter.asTypeParameterDeclaration.constraint
    }

    func getApparentMappedTypeKeys(_ nameType: Type, _ targetType: Type) -> Type {
        let modifiersType = getApparentType(getModifiersTypeFromMappedType(targetType))
        var mappedKeys: Slice<Type> = .none
        forEachMappedTypePropertyKeyTypeAndIndexSignatureKeyType(modifiersType, .stringOrNumberLiteralOrUnique, false, { (t: Type) -> Void in
            mappedKeys.append(instantiateType(nameType, appendTypeMapping(targetType.mapper, getTypeParameterFromMappedType(targetType), t)))
        })
        return getUnionType(mappedKeys)
    }

    func forEachMappedTypePropertyKeyTypeAndIndexSignatureKeyType(_ t: Type, _ include: TypeFlags, _ stringsOnly: Bool, _ cb: (Type) -> Void) {
        for prop in getPropertiesOfType(t) {
            cb(getLiteralTypeFromProperty(prop, include, false))
        }
        if t.flags.has(.any) {
            cb(stringType)
        } else {
            for info in getIndexInfosOfType(t) {
                if !stringsOnly || info.keyType.flags.has(.string | .templateLiteral) {
                    cb(info.keyType)
                }
            }
        }
    }

    func instantiateReverseMappedType(_ t: Type, _ m: Mapper) -> Type {
        let r = t
        let innerMappedType = instantiateType(r.mappedType, m)
        if !innerMappedType.objectFlags.has(.mapped) {
            return t
        }
        let innerIndexType = instantiateType(r.constraintType, m)
        if !innerIndexType.flags.has(.index) {
            return t
        }
        let instantiated = inferTypeForHomomorphicMappedType(instantiateType(r.source, m), innerMappedType, innerIndexType)
        if instantiated.exists {
            return instantiated
        }
        return t
        // Nested invocation of `inferTypeForHomomorphicMappedType` or the `source` instantiated into something unmappable
    }

    func instantiateTypeAlias(_ alias: TypeAlias, _ m: Mapper) -> TypeAlias {
        if alias.isNone {
            return .none
        }
        return TypeAlias.make(symbol: alias.symbol, typeArguments: instantiateTypes(alias.typeArguments, m))
    }

    func instantiateTypes(_ types: Slice<Type>, _ m: Mapper) -> Slice<Type> {
        return instantiateList(types, m, { $0!.instantiateType($1, $2) })
    }

    func instantiateSymbols(_ symbols: Slice<Symbol>, _ m: Mapper) -> Slice<Symbol> {
        return instantiateList(symbols, m, { $0!.instantiateSymbol($1, $2) })
    }

    func instantiateSignatures(_ signatures: Slice<Signature>, _ m: Mapper) -> Slice<Signature> {
        return instantiateList(signatures, m, { $0!.instantiateSignature($1, $2) })
    }

    func instantiateIndexInfos(_ indexInfos: Slice<IndexInfo>, _ m: Mapper) -> Slice<IndexInfo> {
        return instantiateList(indexInfos, m, { $0!.instantiateIndexInfo($1, $2) })
    }

    func instantiateList<T: Handle & MapKey>(_ values: Slice<T>, _ m: Mapper, _ instantiator: (Checker?, T, Mapper) -> T) -> Slice<T> {
        for (i, value) in values.enumerated() {
            let mapped = instantiator(self, value, m)
            if mapped != value {
                let result = Slice<T>(zeros: values.count)
                result.copy(from: values.prefix(i))
                result[i] = mapped
                for j in i + 1..<max(i + 1, values.count) {
                    result[j] = instantiator(self, values[j], m)
                }
                return result
            }
        }
        return values
    }
}
