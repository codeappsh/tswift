extension Checker {
    func createTypeFromGenericGlobalType(_ genericGlobalType: Type, _ typeArguments: Slice<Type>) -> Type {
        if genericGlobalType != emptyGenericType {
            return createTypeReference(genericGlobalType, typeArguments)
        }
        return emptyObjectType
    }

    func getGlobalStrictFunctionType(_ name: Text) -> Type {
        if strictBindCallApply {
            return getGlobalType(name, 0, true)
        }
        return globalFunctionType
    }

    func getGlobalImportMetaExpressionType() -> Type {
        if deferredGlobalImportMetaExpressionType.isNone {
            // Create a synthetic type `ImportMetaExpression { meta: MetaProperty }`
            let symbol = newSymbol(.none, Text("ImportMetaExpression"))
            let importMetaType = getGlobalImportMetaType()
            let metaPropertySymbol = newSymbolEx(.property, Text("meta"), .readonly)
            metaPropertySymbol.parent = symbol
            valueSymbolLinks.get(metaPropertySymbol).resolvedType = importMetaType
            let members = createSymbolTable(.of(metaPropertySymbol))
            symbol.members = members
            deferredGlobalImportMetaExpressionType = newAnonymousType(symbol, members, .none, .none, .none)
        }
        return deferredGlobalImportMetaExpressionType
    }

    func createIterableType(_ iteratedType: Type) -> Type {
        return createTypeFromGenericGlobalType(getGlobalIterableTypeChecked(), .of(iteratedType, voidType, undefinedType))
    }

    func createArrayType(_ elementType: Type) -> Type {
        return createArrayTypeEx(elementType, false)
    }

    func createArrayTypeEx(_ elementType: Type, _ readonly: Bool) -> Type {
        return createTypeFromGenericGlobalType(readonly ? globalReadonlyArrayType : globalArrayType, .of(elementType))
    }

    func getTupleElementFlags(_ node: Node) -> ElementFlags {
        switch node.kind {
        case .optionalType:
            return .optional
        case .restType:
            return getArrayElementTypeNode(node.type).exists ? .rest : .variadic
        case .namedTupleMember:
            let named = node.asNamedTupleMember
            if named.questionToken.exists {
                return .optional
            } else if named.dotDotDotToken.exists {
                return getArrayElementTypeNode(named.type).exists ? .rest : .variadic
            }
            return .required
        default:
            break
        }
        return .required
    }

    func getTupleElementInfo(_ node: Node) -> TupleElement {
        return TupleElement.make(flags: getTupleElementFlags(node), labeledDeclaration: node.kind == .namedTupleMember || node.kind == .parameter ? node : .none)
    }

    func createTupleType(_ elementTypes: Slice<Type>) -> Type {
        let elementInfos = elementTypes.mapped({ _ in TupleElement.make(flags: .required) })
        return createTupleTypeEx(elementTypes, elementInfos, false)
    }

    func createTupleTypeEx(_ elementTypes: Slice<Type>, _ elementInfos: Slice<TupleElement>, _ readonly: Bool) -> Type {
        let tupleTarget = getTupleTargetType(elementInfos, readonly)
        if tupleTarget == emptyGenericType {
            return emptyObjectType
        } else if !elementTypes.isEmpty {
            return createNormalizedTypeReference(tupleTarget, elementTypes)
        }
        return tupleTarget
    }

    func getTupleTargetType(_ elementInfos: Slice<TupleElement>, _ readonly: Bool) -> Type {
        if elementInfos.count == 1 && elementInfos[0].flags.has(.rest) {
            // [...X[]] is equivalent to just X[]
            if readonly {
                return globalReadonlyArrayType
            }
            return globalArrayType
        }
        let key = getTupleKey(elementInfos, readonly)
        var t = tupleTypes[key]
        if t.isNone {
            t = createTupleTargetType(elementInfos, readonly)
            tupleTypes[key] = t
        }
        return t
    }

    // We represent tuple types as type references to synthesized generic interface types created by
    // this function. The types are of the form:
    //
    //	interface Tuple<T0, T1, T2, ...> extends Array<T0 | T1 | T2 | ...> { 0: T0, 1: T1, 2: T2, ... }
    //
    // Note that the generic type created by this function has no symbol associated with it. The same
    // is true for each of the synthesized type parameters.
    func createTupleTargetType(_ elementInfos: Slice<TupleElement>, _ readonly: Bool) -> Type {
        let arity = elementInfos.count
        let minLength = elementInfos.countWhere({ e in e.flags.has(.required | .variadic) })
        var typeParameters: Slice<Type> = .none
        let members = SymbolTable.make()
        var combinedFlags = ElementFlags.none
        if arity != 0 {
            typeParameters = Slice<Type>(capacity: arity)
            for i in 0..<arity {
                let typeParameter = newTypeParameter(.none)
                typeParameters.append(typeParameter)
                let flags = elementInfos[i].flags
                combinedFlags |= flags
                if !combinedFlags.has(.variable) {
                    let property = newSymbolEx(.property | (flags.has(.optional) ? .optional : .none), Text(number: i), readonly ? .readonly : .none)
                    valueSymbolLinks.get(property).resolvedType = typeParameter
                    // c.valueSymbolLinks.get(property).tupleLabelDeclaration = elementInfos[i].labeledDeclaration
                    members.set(property.name, property)
                }
            }
        }
        let fixedLength = members.count
        let lengthSymbol = newSymbolEx(.property, SymbolName.length, readonly ? .readonly : .none)
        if combinedFlags.has(.variable) {
            valueSymbolLinks.get(lengthSymbol).resolvedType = numberType
        } else {
            var literalTypes: Slice<Type> = .none
            for i in minLength...max(minLength, arity) {
                literalTypes.append(getNumberLiteralType(Double(i)))
            }
            valueSymbolLinks.get(lengthSymbol).resolvedType = getUnionType(literalTypes)
        }
        members.set(lengthSymbol.name, lengthSymbol)
        let t = newObjectType(.tuple | .reference, .none)
        let d = t
        d.thisType = newTypeParameter(.none)
        d.thisType.isThisType = true
        d.thisType.constraint = t
        d.allTypeParameters = typeParameters.appending(d.thisType)
        d.instantiations = Map<TypeKey, Type>.make()
        d.instantiations[getTypeListKey(d.typeParameters)] = t
        d.target = t
        d.typeArguments = d.typeParameters
        d.declaredMembersResolved = true
        d.declaredMembers = members
        d.elementInfos = elementInfos
        d.minLength = minLength
        d.fixedLength = fixedLength
        d.combinedFlags = combinedFlags
        d.isReadonlyTuple = readonly
        return t
    }

    func getElementTypeOfSliceOfTupleType(_ t: Type, _ index: Int, _ endSkipCount: Int, _ writing: Bool, _ noReductions: Bool) -> Type {
        let length = getTypeReferenceArity(t) - endSkipCount
        let elementInfos = t.targetTupleType.elementInfos
        if index < length {
            let typeArguments = getTypeArguments(t)
            var elementTypes: Slice<Type> = .none
            for i in index..<max(index, length) {
                var e = typeArguments[i]
                if elementInfos[i].flags.has(.variadic) {
                    e = getIndexedAccessType(e, numberType)
                }
                elementTypes.append(e)
            }
            if writing {
                return getIntersectionType(elementTypes)
            }
            return getUnionTypeEx(elementTypes, noReductions ? .none : .literal, .none, .none)
        }
        return .none
    }

    func getRestTypeOfTupleType(_ t: Type) -> Type {
        return getElementTypeOfSliceOfTupleType(t, t.targetTupleType.fixedLength, 0, false, false)
    }

    func getTupleElementTypeOutOfStartCount(_ t: Type, _ index: Double, _ undefinedLikeType: Type) -> Type {
        return mapType(t, { (t: Type) -> Type in
            let restType = getRestTypeOfTupleType(t)
            if restType.isNone {
                return undefinedType
            }
            if undefinedLikeType.exists && index >= Double(getTotalFixedElementCount(t.targetTupleType)) {
                return getUnionType(.of(restType, undefinedLikeType))
            }
            return restType
        })
    }

    func isGenericType(_ t: Type) -> Bool {
        return !getGenericObjectFlags(t).isEmpty
    }

    func isGenericObjectType(_ t: Type) -> Bool {
        return getGenericObjectFlags(t).has(.isGenericObjectType)
    }

    func isGenericIndexType(_ t: Type) -> Bool {
        return getGenericObjectFlags(t).has(.isGenericIndexType)
    }

    func getGenericObjectFlags(_ t: Type) -> ObjectFlags {
        var combinedFlags: ObjectFlags = .none
        if t.flags.has(.unionOrIntersection | .substitution) {
            if !t.objectFlags.has(.isGenericTypeComputed) {
                if t.flags.has(.unionOrIntersection) {
                    for u in t.types {
                        combinedFlags |= getGenericObjectFlags(u)
                    }
                } else {
                    combinedFlags = getGenericObjectFlags(t.baseType) | getGenericObjectFlags(t.substitutionConstraint)
                }
                t.objectFlags |= .isGenericTypeComputed | combinedFlags
            }
            return t.objectFlags & .isGenericType
        }
        if t.flags.has(.instantiableNonPrimitive) || isGenericMappedType(t) || isGenericTupleType(t) {
            combinedFlags |= .isGenericObjectType
        }
        if t.flags.has(.instantiableNonPrimitive | .index) || isGenericStringLikeType(t) {
            combinedFlags |= .isGenericIndexType
        }
        return combinedFlags
    }

    func isGenericTupleType(_ t: Type) -> Bool {
        return isTupleType(t) && t.targetTupleType.combinedFlags.has(.variadic)
    }

    func isGenericMappedType(_ t: Type) -> Bool {
        if t.objectFlags.has(.mapped) {
            let constraint = getConstraintTypeFromMappedType(t)
            if isGenericIndexType(constraint) {
                return true
            }
            // A mapped type is generic if the 'as' clause references generic types other than the iteration type.
            // To determine this, we substitute the constraint type (that we now know isn't generic) for the iteration
            // type and check whether the resulting type is generic.
            let nameType = getNameTypeFromMappedType(t)
            return nameType.exists && isGenericName(nameType, of: t, constraint)
        }
        return false
    }

    /**
     * A union type which is reducible upon instantiation (meaning some members are removed under certain instantiations)
     * must be kept generic, as that instantiation information needs to flow through the type system. By replacing all
     * type parameters in the union with a special never type that is treated as a literal in `getReducedType`, we can cause
     * the `getReducedType` logic to reduce the resulting type if possible (since only intersections with conflicting
     * literal-typed properties are reducible).
     */
    func isGenericReducibleType(_ t: Type) -> Bool {
        return t.flags.has(.union) && t.objectFlags.has(.containsIntersections) && t.types.some(isGenericReducibleType) || t.flags.has(.intersection) && isReducibleIntersection(t)
    }

    func isReducibleIntersection(_ t: Type) -> Bool {
        let d = t
        if d.uniqueLiteralInstantiation.isNone {
            d.uniqueLiteralInstantiation = instantiateType(t, uniqueLiteralMapper)
        }
        return getReducedType(d.uniqueLiteralInstantiation) != d.uniqueLiteralInstantiation
    }

    func getUniqueLiteralTypeForTypeParameter(_ t: Type) -> Type {
        if t.flags.has(.typeParameter) {
            return uniqueLiteralType
        }
        return t
    }

    func getConditionalFlowTypeOfType(_ t: Type, _ node: Node) -> Type {
        var node = node
        var constraints: Slice<Type> = .none
        var covariant = true
        while node.exists && !isStatement(node) && node.kind != .jsDoc {
            let parent = node.parent
            // only consider variance flipped by parameter locations - `keyof` types would usually be considered variance inverting, but
            // often get used in indexed accesses where they behave sortof invariantly, but our checking is lax
            if parent.kind == .parameter {
                covariant = !covariant
            }
            // Always substitute on type parameters, regardless of variance, since even
            // in contravariant positions, they may rely on substituted constraints to be valid
            if (covariant || t.flags.has(.typeVariable)) && parent.kind == .conditionalType && node == parent.asConditionalTypeNode.trueType {
                let constraint = getImpliedConstraint(t, parent.asConditionalTypeNode.checkType, parent.asConditionalTypeNode.extendsType)
                if constraint.exists {
                    constraints.append(constraint)
                }
            } else if t.flags.has(.typeParameter) && parent.kind == .mappedType && parent.asMappedTypeNode.nameType.isNone && node == parent.type {
                let mappedType = getTypeFromTypeNode(parent)
                if getTypeParameterFromMappedType(mappedType) == getActualTypeVariable(t) {
                    let typeParameter = getHomomorphicTypeVariable(mappedType)
                    if typeParameter.exists {
                        let constraint = getConstraintOfTypeParameter(typeParameter)
                        if constraint.exists && everyType(constraint, isArrayOrTupleType) {
                            constraints.append(getUnionType(.of(numberType, numericStringType)))
                        }
                    }
                }
            }
            node = parent
        }
        if !constraints.isEmpty {
            return getSubstitutionType(t, getIntersectionType(constraints))
        }
        return t
    }

    func getImpliedConstraint(_ t: Type, _ checkNode: Node, _ extendsNode: Node) -> Type {
        if isUnaryTupleTypeNode(checkNode) && isUnaryTupleTypeNode(extendsNode) {
            return getImpliedConstraint(t, checkNode.elements.nodes[0], extendsNode.elements.nodes[0])
        } else if getActualTypeVariable(getTypeFromTypeNode(checkNode)) == getActualTypeVariable(t) {
            return getTypeFromTypeNode(extendsNode)
        }
        return .none
    }

    func createWideningType(_ nonWideningType: Type) -> Type {
        if strictNullChecks {
            return nonWideningType
        }
        let t = newIntrinsicType(nonWideningType.flags, nonWideningType.name)
        t.objectFlags |= .containsWideningType
        return t
    }

    func createUnknownUnionType() -> Type {
        if strictNullChecks {
            return getUnionType(.of(undefinedType, nullType, unknownEmptyObjectType))
        }
        return unknownType
    }

    func newAnonymousType(_ symbol: Symbol, _ members: SymbolTable, _ callSignatures: Slice<Signature>, _ constructSignatures: Slice<Signature>, _ indexInfos: Slice<IndexInfo>) -> Type {
        let t = newObjectType(.anonymous, symbol)
        setStructuredTypeMembers(t, members, callSignatures, constructSignatures, indexInfos)
        return t
    }

    func tryCreateTypeReference(_ target: Type, _ typeArguments: Slice<Type>) -> Type {
        if !typeArguments.isEmpty && target == emptyGenericType {
            return unknownType
        }
        return createTypeReference(target, typeArguments)
    }

    func createTypeReference(_ target: Type, _ typeArguments: Slice<Type>) -> Type {
        return createTypeReferenceEx(target, typeArguments, .none)
    }

    func createTypeReferenceEx(_ target: Type, _ typeArguments: Slice<Type>, _ objectFlags: ObjectFlags) -> Type {
        let id = getTypeListKey(typeArguments)
        let intf = target
        if case let (t, ok) = intf.instantiations.lookup(id), ok {
            return t
        }
        let t = newObjectType(.reference | objectFlags | getPropagatingFlagsOfTypes(typeArguments, .none), target.symbol)
        let d = t
        d.target = target
        d.typeArguments = typeArguments
        intf.instantiations[id] = t
        return t
    }

    /// For type arguments that nothing else refers to.
    func createTypeReference(_ target: Type, fresh typeArguments: Slice<Type>) -> Type {
        let t = createTypeReference(target, typeArguments)
        if t.typeArguments.start != typeArguments.start { typeArguments.discard() }
        return t
    }

    func createDeferredTypeReference(_ target: Type, _ node: Node, _ mapper: Mapper, _ alias: TypeAlias) -> Type {
        var alias = alias
        if alias.isNone {
            alias = getAliasForTypeNode(node)
            if alias.exists && mapper.exists {
                alias.typeArguments = instantiateTypes(alias.typeArguments, mapper)
            }
        }
        let t = newObjectType(.reference, target.symbol)
        t.alias = alias
        let d = t
        d.target = target
        d.mapper = mapper
        d.node = node
        return t
    }

    func cloneTypeReference(_ source: Type) -> Type {
        let t = newObjectType(.reference, source.symbol)
        t.objectFlags = source.objectFlags & ~.membersResolved
        t.target = source.target
        t.typeArguments = source.typeArguments
        return t
    }

    func setStructuredTypeMembers(_ t: Type, _ members: SymbolTable, _ callSignatures: Slice<Signature>, _ constructSignatures: Slice<Signature>, _ indexInfos: Slice<IndexInfo>) {
        t.objectFlags |= .membersResolved
        let data = t
        data.members = members
        data.properties = getNamedMembers(members)
        setStructuredTypeSignatures(data, callSignatures, constructSignatures, indexInfos)
    }

    // This function is used to propagate certain flags when creating new object type references and union types.
    // It is only necessary to do so if a constituent type might be the undefined type, the null type, the type
    // of an object literal or a non-inferrable type. This is because there are operations in the type checker
    // that care about the presence of such types at arbitrary depth in a containing type.
    func getPropagatingFlagsOfTypes(_ types: Slice<Type>, _ excludeKinds: TypeFlags) -> ObjectFlags {
        var result = ObjectFlags.none
        for t in types {
            if !t.flags.has(excludeKinds) {
                result |= t.objectFlags
            }
        }
        return result & .propagatingFlags
    }

    func newSignature(_ flags: SignatureFlags, _ declaration: Node, _ typeParameters: Slice<Type>, _ thisParameter: Symbol, _ parameters: Slice<Symbol>, _ resolvedReturnType: Type, _ resolvedTypePredicate: TypePredicate, _ minArgumentCount: Int) -> Signature {
        signatureCount += 1
        let sig = Signature.make()
        sig.id = Int(signatureCount)
        sig.flags = flags
        sig.declaration = declaration
        sig.typeParameters = typeParameters
        sig.parameters = parameters
        sig.thisParameter = thisParameter
        sig.returnType = resolvedReturnType
        sig.typePredicate = resolvedTypePredicate
        sig.minArgumentCount = minArgumentCount
        sig.resolvedMinArgumentCount = -1
        return sig
    }

    func newIndexInfo(_ keyType: Type, _ valueType: Type, _ isReadonly: Bool, _ declaration: Node, _ components: Slice<Node>) -> IndexInfo {
        let info = IndexInfo.make()
        info.keyType = keyType
        info.valueType = valueType
        info.isReadonly = isReadonly
        info.declaration = declaration
        info.components = components
        return info
    }

    func getRegularTypeOfLiteralType(_ t: Type) -> Type {
        if t.flags.has(.freshable) {
            return t.regularType
        }
        if t.flags.has(.union) {
            let u = t
            if u.regularUnion.isNone {
                u.regularUnion = mapType(t, getRegularTypeOfLiteralType)
            }
            return u.regularUnion
        }
        return t
    }

    func getFreshTypeOfLiteralType(_ t: Type) -> Type {
        if t.flags.has(.freshable) {
            let d = t
            if d.freshType.isNone {
                let f = newLiteralType(t.flags, d.value, t)
                f.symbol = t.symbol
                f.freshType = f
                d.freshType = f
            }
            return d.freshType
        }
        return t
    }

    func getStringLiteralType(_ value: Text) -> Type {
        var t = stringLiteralTypes[value]
        if t.isNone {
            t = newLiteralType(.stringLiteral, .string(value), .none)
            stringLiteralTypes[value] = t
        }
        return t
    }

    func getNumberLiteralType(_ value: Double) -> Type {
        // NaN cannot be used as a Go map key because NaN != NaN in IEEE 754,
        // so Go map lookups for NaN always miss. Cache NaN type separately.
        if value.isNaN {
            if nanType.isNone {
                nanType = newLiteralType(.numberLiteral, .number(value), .none)
            }
            return nanType
        }
        var t = numberLiteralTypes[value]
        if t.isNone {
            t = newLiteralType(.numberLiteral, .number(value), .none)
            numberLiteralTypes[value] = t
        }
        return t
    }

    func getBigIntLiteralType(_ value: BigIntText) -> Type {
        var t = bigintLiteralTypes[value]
        if t.isNone {
            t = newLiteralType(.bigIntLiteral, .bigInt(value), .none)
            bigintLiteralTypes[value] = t
        }
        return t
    }

    // text is a valid bigint string excluding a trailing `n`, but including a possible prefix `-`.
    // Use `isValidBigIntString(text, roundTripOnly)` before calling this function.
    func parseBigIntLiteralType(_ text: Text) -> Type {
        return getBigIntLiteralType(BigIntText(signedLiteral: text))
    }

    // Look up the plain literal that contains this enum member without creating a new type.
    func getMatchingNonEnumLiteral(_ t: Type) -> Type {
        if t.flags.has(.enumLiteral) {
            if t.flags.has(.stringLiteral) {
                return stringLiteralTypes[getStringLiteralValue(t)]
            } else if t.flags.has(.numberLiteral) {
                return numberLiteralTypes[getNumberLiteralValue(t)]
            }
        }
        return .none
    }

    func isUnitLikeType(_ t: Type) -> Bool {
        var t = t
        // Intersections that reduce to 'never' (e.g. 'T & null' where 'T extends {}') are not unit types.
        t = getBaseConstraintOrType(t)
        // Scan intersections such that tagged literal types are considered unit types.
        if t.flags.has(.intersection) {
            return t.types.some(isUnitType)
        }
        return isUnitType(t)
    }

    func extractUnitType(_ t: Type) -> Type {
        if t.flags.has(.intersection) {
            let u = t.types.find(isUnitType)
            if u.exists {
                return u
            }
        }
        return t
    }

    func getBaseTypeOfLiteralType(_ t: Type) -> Type {
        if t.flags.has(.enumLike) {
            return getBaseTypeOfEnumLikeType(t)
        } else if t.flags.has(.stringLiteral | .templateLiteral | .stringMapping) {
            return stringType
        } else if t.flags.has(.numberLiteral) {
            return numberType
        } else if t.flags.has(.bigIntLiteral) {
            return bigintType
        } else if t.flags.has(.booleanLiteral) {
            return booleanType
        } else if t.flags.has(.union) {
            return getBaseTypeOfLiteralTypeUnion(t)
        }
        return t
    }

    // This like getBaseTypeOfLiteralType, but instead treats enum literals as strings/numbers instead
    // of returning their enum base type (which depends on the types of other literals in the enum).
    func getBaseTypeOfLiteralTypeForComparison(_ t: Type) -> Type {
        if t.flags.has(.stringLiteral | .templateLiteral | .stringMapping) {
            return stringType
        } else if t.flags.has(.numberLiteral | .enum) {
            return numberType
        } else if t.flags.has(.bigIntLiteral) {
            return bigintType
        } else if t.flags.has(.booleanLiteral) {
            return booleanType
        } else if t.flags.has(.union) {
            return mapType(t, getBaseTypeOfLiteralTypeForComparison)
        }
        return t
    }

    func getBaseTypeOfEnumLikeType(_ t: Type) -> Type {
        if t.flags.has(.enumLike) && t.symbol.flags.has(.enumMember) {
            return getDeclaredTypeOfSymbol(getParentOfSymbol(t.symbol))
        }
        return t
    }

    func getBaseTypeOfLiteralTypeUnion(_ t: Type) -> Type {
        let key = CachedTypeKey(kind: .literalUnionBaseType, typeId: t.id)
        if case let (cached, ok) = cachedTypes.lookup(key), ok {
            return cached
        }
        let result = mapType(t, getBaseTypeOfLiteralType)
        cachedTypes[key] = result
        return result
    }

    func getWidenedLiteralType(_ t: Type) -> Type {
        if t.flags.has(.enumLike) && isFreshLiteralType(t) {
            return getBaseTypeOfEnumLikeType(t)
        } else if t.flags.has(.stringLiteral) && isFreshLiteralType(t) {
            return stringType
        } else if t.flags.has(.numberLiteral) && isFreshLiteralType(t) {
            return numberType
        } else if t.flags.has(.bigIntLiteral) && isFreshLiteralType(t) {
            return bigintType
        } else if t.flags.has(.booleanLiteral) && isFreshLiteralType(t) {
            return booleanType
        } else if t.flags.has(.union) {
            return mapType(t, getWidenedLiteralType)
        }
        return t
    }

    func getWidenedUniqueESSymbolType(_ t: Type) -> Type {
        if t.flags.has(.uniqueESSymbol) {
            return esSymbolType
        } else if t.flags.has(.union) {
            return mapType(t, getWidenedUniqueESSymbolType)
        }
        return t
    }

    func getWidenedLiteralLikeTypeForContextualType(_ t: Type, _ contextualType: Type) -> Type {
        var t = t
        if !isLiteralOfContextualType(t, contextualType) {
            t = getWidenedUniqueESSymbolType(getWidenedLiteralType(t))
        }
        return getRegularTypeOfLiteralType(t)
    }

    func isLiteralOfContextualType(_ candidateType: Type, _ contextualType: Type) -> Bool {
        if contextualType.exists {
            if contextualType.flags.has(.unionOrIntersection) {
                return contextualType.types.some({ t in isLiteralOfContextualType(candidateType, t) })
            }
            if contextualType.flags.has(.instantiableNonPrimitive) {
                // If the contextual type is a type variable constrained to a primitive type, consider
                // this a literal context for literals of that primitive type. For example, given a
                // type parameter 'T extends string', infer string literal types for T.
                var constraint = getBaseConstraintOfType(contextualType)
                if constraint.isNone {
                    constraint = unknownType
                }
                return maybeTypeOfKind(constraint, .string) && maybeTypeOfKind(candidateType, .stringLiteral) || maybeTypeOfKind(constraint, .number) && maybeTypeOfKind(candidateType, .numberLiteral) || maybeTypeOfKind(constraint, .bigInt) && maybeTypeOfKind(candidateType, .bigIntLiteral) || maybeTypeOfKind(constraint, .esSymbol) && maybeTypeOfKind(candidateType, .uniqueESSymbol) || isLiteralOfContextualType(candidateType, constraint)
            }
            // If the contextual type is a literal of a particular primitive type, we consider this a
            // literal context for all literals of that primitive type.
            return contextualType.flags.has(.stringLiteral | .index | .templateLiteral | .stringMapping) && maybeTypeOfKind(candidateType, .stringLiteral) || contextualType.flags.has(.numberLiteral) && maybeTypeOfKind(candidateType, .numberLiteral) || contextualType.flags.has(.bigIntLiteral) && maybeTypeOfKind(candidateType, .bigIntLiteral) || contextualType.flags.has(.booleanLiteral) && maybeTypeOfKind(candidateType, .booleanLiteral) || contextualType.flags.has(.uniqueESSymbol) && maybeTypeOfKind(candidateType, .uniqueESSymbol)
        }
        return false
    }

    // Return -1, 0, or 1, for stripped, unchanged, or added optionality respectively. When a homomorphic mapped type doesn't
    // modify optionality, recursively consult the optionality of the type being mapped over to see if it strips or adds optionality.
    // For intersections, return -1 or 1 when all constituents strip or add optionality, otherwise return 0.
    func getCombinedMappedTypeOptionality(_ t: Type) -> Int {
        if t.objectFlags.has(.mapped) {
            let optionality = getMappedTypeOptionality(t)
            if optionality != 0 {
                return optionality
            }
            return getCombinedMappedTypeOptionality(getModifiersTypeFromMappedType(t))
        }
        if t.flags.has(.intersection) {
            let optionality = getCombinedMappedTypeOptionality(t.types[0])
            for t in t.types.dropFirst(1) {
                if getCombinedMappedTypeOptionality(t) != optionality {
                    return 0
                }
            }
            return optionality
        }
        return 0
    }

    func getOptionalExpressionType(_ exprType: Type, _ expression: Node) -> Type {
        if isExpressionOfOptionalChainRoot(expression) {
            return getNonNullableType(exprType)
        } else if expression.isOptionalChain {
            return removeOptionalTypeMarker(exprType)
        } else {
            return exprType
        }
    }

    func removeOptionalTypeMarker(_ t: Type) -> Type {
        if strictNullChecks {
            return removeType(t, optionalType)
        }
        return t
    }

    func propagateOptionalTypeMarker(_ t: Type, _ node: Node, _ wasOptional: Bool) -> Type {
        if wasOptional {
            if isOutermostOptionalChain(node) {
                return getOptionalType(t, false)
            }
            return addOptionalTypeMarker(t)
        }
        return t
    }

    func removeMissingType(_ t: Type, _ isOptional: Bool) -> Type {
        if exactOptionalPropertyTypes && isOptional {
            return removeType(t, missingType)
        }
        return t
    }

    func removeMissingOrUndefinedType(_ t: Type) -> Type {
        if exactOptionalPropertyTypes {
            return removeType(t, missingType)
        }
        return getTypeWithFacts(t, .neUndefined)
    }

    func removeDefinitelyFalsyTypes(_ t: Type) -> Type {
        return filterType(t, { t in hasTypeFacts(t, .truthy) })
    }

    func extractDefinitelyFalsyTypes(_ t: Type) -> Type {
        return mapType(t, getDefinitelyFalsyPartOfType)
    }

    func getDefinitelyFalsyPartOfType(_ t: Type) -> Type {
        if t.flags.has(.string) {
            return emptyStringType
        } else if t.flags.has(.number) {
            return zeroType
        } else if t.flags.has(.bigInt) {
            return zeroBigIntType
        } else if t == regularFalseType || t == falseType || t.flags.has(.void | .undefined | .null | .anyOrUnknown) || t.flags.has(.stringLiteral) && getStringLiteralValue(t).isEmpty || t.flags.has(.numberLiteral) && getNumberLiteralValue(t) == 0 || t.flags.has(.bigIntLiteral) && isZeroBigInt(t) {
            return t
        }
        return neverType
    }

    func getConstraintDeclaration(_ t: Type) -> Node {
        if t.symbol.exists {
            for d in t.symbol.declarationList {
                if d.kind == .typeParameter {
                    if case let constraint = d.asTypeParameterDeclaration.constraint, constraint.exists {
                        return constraint
                    }
                }
            }
        }
        return .none
    }

    func getTemplateLiteralType(_ texts: Slice<Text>, _ types: Slice<Type>) -> Type {
        let unionIndex = types.findIndex({ t in t.flags.has(.never | .union) })
        if unionIndex >= 0 {
            if !checkCrossProductUnion(types) {
                return errorType
            }
            return mapType(types[unionIndex], { t in getTemplateLiteralType(texts, types.replacing(unionIndex, with: t)) })
        }
        if types.contains(wildcardType) {
            return wildcardType
        }
        var newTypes: Slice<Type> = .none
        var newTexts: Slice<Text> = .none
        var sb = TextBuilder()
        sb.append(texts[0])
        var textLength = 0  // combined length of the segments already moved into newTexts
        var tooLarge = false
        func addSpans(_ texts: Slice<Text>, _ types: Slice<Type>) -> Bool {
            for (i, t) in types.enumerated() {
                if t.flags.has(.literal | .null | .undefined) {
                    sb.append(getTemplateStringForType(t))
                    sb.append(texts[i + 1])
                } else if t.flags.has(.templateLiteral) {
                    sb.append(t.texts[0])
                    if !addSpans(t.texts, t.types) {
                        return false
                    }
                    sb.append(texts[i + 1])
                } else if isGenericIndexType(t) || isPatternLiteralPlaceholderType(t) {
                    newTypes.append(t)
                    newTexts.append(sb.text.combiningSurrogates)
                    textLength += sb.count
                    sb.removeAll()
                    sb.append(texts[i + 1])
                } else {
                    return false
                }
                if textLength + sb.count > 50_000_000 || newTypes.count > 100_000 {
                    tooLarge = true
                    return false
                }
            }
            return true
        }
        if !addSpans(texts, types) {
            if tooLarge {
                error(currentNode, .type_instantiation_is_excessively_deep_and_possibly_infinite)
                return errorType
            }
            return stringType
        }
        if newTypes.isEmpty {
            return getStringLiteralType(sb.text.combiningSurrogates)
        }
        newTexts.append(sb.text.combiningSurrogates)
        if newTexts.every({ t in t.isEmpty }) {
            if newTypes.every({ t in t.flags.has(.string) }) {
                return stringType
            }
            // Normalize `${Mapping<xxx>}` into Mapping<xxx>
            if newTypes.count == 1 && isPatternLiteralType(newTypes[0]) {
                return newTypes[0]
            }
        }
        let key = getTemplateTypeKey(newTexts, newTypes)
        var t = templateLiteralTypes[key]
        if t.isNone {
            t = newTemplateLiteralType(newTexts, newTypes)
            templateLiteralTypes[key] = t
        }
        return t
    }

    func getTemplateStringForType(_ t: Type) -> Text {
        if t.flags.has(.stringLiteral | .numberLiteral | .booleanLiteral | .bigIntLiteral) {
            return t.value.converted
        } else if t.flags.has(.nullable) {
            return t.name
        }
        return Text.none
    }

    func getStringMappingType(_ symbol: Symbol, _ t: Type) -> Type {
        if t.flags.has(.union | .never) {
            return mapType(t, { t in getStringMappingType(symbol, t) })
        } else if t.flags.has(.stringLiteral) {
            let key = StringMappingKey(s: symbol, t: t)
            var result = stringMappingTypes[key]
            if result.isNone {
                result = getStringLiteralType(applyStringMapping(symbol, getStringLiteralValue(t)))
                stringMappingTypes[key] = result
            }
            return result
        } else if t.flags.has(.templateLiteral) {
            let (texts, types) = applyTemplateStringMapping(symbol, t.texts, t.types)
            return getTemplateLiteralType(texts, types)
        } else if t.flags.has(.stringMapping) && symbol == t.symbol {
            return t
        } else if t.flags.has(.any | .string | .stringMapping) || isGenericIndexType(t) {
            return getStringMappingTypeForGenericType(symbol, t)
        } else if isPatternLiteralPlaceholderType(t) {
            return getStringMappingTypeForGenericType(symbol, getTemplateLiteralType(.of(Text.none, Text.none), .of(t)))
        } else {
            return t
        }
    }

    func applyTemplateStringMapping(_ symbol: Symbol, _ texts: Slice<Text>, _ types: Slice<Type>) -> (Slice<Text>, Slice<Type>) {
        switch intrinsicTypeKinds[symbol.name] {
        case .uppercase, .lowercase:
            return (texts.mapped({ t in applyStringMapping(symbol, t) }), types.mapped({ t in getStringMappingType(symbol, t) }))
        case .capitalize, .uncapitalize:
            if !texts[0].isEmpty {
                let newTexts = texts.cloned()
                newTexts[0] = applyStringMapping(symbol, newTexts[0])
                return (newTexts, types)
            }
            let newTypes = types.cloned()
            newTypes[0] = getStringMappingType(symbol, newTypes[0])
            return (texts, newTypes)
        default:
            break
        }
        return (texts, types)
    }

    func getStringMappingTypeForGenericType(_ symbol: Symbol, _ t: Type) -> Type {
        let key = StringMappingKey(s: symbol, t: t)
        var result = stringMappingTypes[key]
        if result.isNone {
            result = newStringMappingType(symbol, t)
            stringMappingTypes[key] = result
        }
        return result
    }

    // Given an indexed access on a mapped type of the form { [P in K]: E }[X], return an instantiation of E where P is
    // replaced with X. Since this simplification doesn't account for mapped type modifiers, add 'undefined' to the
    // resulting type if the mapped type includes a '?' modifier or if the modifiers type indicates that some properties
    // are optional. If the modifiers type is generic, conservatively estimate optionality by recursively looking for
    // mapped types that include '?' modifiers.
    func substituteIndexedMappedType(_ objectType: Type, _ index: Type) -> Type {
        let mapper = newSimpleTypeMapper(getTypeParameterFromMappedType(objectType), index)
        let templateMapper = combineTypeMappers(objectType.mapper, mapper)
        let instantiatedTemplateType = instantiateType(getTemplateTypeFromMappedType(objectType.target.or(objectType)), templateMapper)
        var isOptional = getMappedTypeOptionality(objectType) > 0
        if !isOptional {
            if isGenericType(objectType) {
                isOptional = getCombinedMappedTypeOptionality(getModifiersTypeFromMappedType(objectType)) > 0
            } else {
                isOptional = couldAccessOptionalProperty(objectType, index)
            }
        }
        return addOptionalityEx(instantiatedTemplateType, true, isOptional)
    }

    // Return true if an indexed access with the given object and index types could access an optional property.
    func couldAccessOptionalProperty(_ objectType: Type, _ indexType: Type) -> Bool {
        let indexConstraint = getBaseConstraintOfType(indexType)
        return indexConstraint.exists && getPropertiesOfType(objectType).some({ p in p.flags.has(.optional) && isTypeAssignableTo(getLiteralTypeFromProperty(p, .stringOrNumberLiteralOrUnique, false), indexConstraint) })
    }

    func getTypeOfPropertyOrIndexSignatureOfType(_ t: Type, _ name: Text) -> Type {
        let propType = getTypeOfPropertyOfType(t, name)
        if propType.exists {
            return propType
        }
        let indexInfo = getApplicableIndexInfoForName(t, name)
        if indexInfo.exists {
            return addOptionalityEx(indexInfo.valueType, true, true)
        }
        return .none
    }
}
