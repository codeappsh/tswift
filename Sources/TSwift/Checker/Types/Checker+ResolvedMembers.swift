extension Checker {
    func resolveAnonymousTypeMembers(_ t: Type) {
        let d = t
        if d.target.exists {
            setStructuredTypeMembers(t, .none, .none, .none, .none)
            let members = createInstantiatedSymbolTable(getPropertiesOfObjectType(d.target), d.mapper)
            let callSignatures = instantiateSignatures(getSignaturesOfType(d.target, .call), d.mapper)
            let constructSignatures = instantiateSignatures(getSignaturesOfType(d.target, .construct), d.mapper)
            let indexInfos = instantiateIndexInfos(getIndexInfosOfType(d.target), d.mapper)
            setStructuredTypeMembers(t, members, callSignatures, constructSignatures, indexInfos)
            return
        }
        let symbol = getMergedSymbol(t.symbol)
        if symbol.flags.has(.typeLiteral) {
            setStructuredTypeMembers(t, .none, .none, .none, .none)
            let members = getMembersOfSymbol(symbol)
            let callSignatures = getSignaturesOfSymbol(members[SymbolName.call])
            let constructSignatures = getSignaturesOfSymbol(members[SymbolName.new])
            let indexInfos = getIndexInfosOfSymbol(symbol)
            setStructuredTypeMembers(t, members, callSignatures, constructSignatures, indexInfos)
            return
        }
        // Combinations of function, class, enum and module
        var members = getExportsOfSymbol(symbol)
        if symbol == globalThisSymbol {
            let varsOnly = SymbolTable.make()
            for (_, p) in members {
                if !p.flags.has(.blockScoped) && !(p.flags.has(.valueModule) && !p.declarationList.isEmpty && p.declarationList.every(isAmbientModule)) {
                    varsOnly.set(p.name, p)
                }
            }
            members = varsOnly
        }
        var baseConstructorIndexInfo: IndexInfo = .none
        if symbol.flags.has(.class) {
            let classType = getDeclaredTypeOfClassOrInterface(symbol)
            let baseConstructorType = getBaseConstructorTypeOfClass(classType)
            if baseConstructorType.flags.has(.object | .intersection | .typeVariable) {
                // Base static members are usually all shadowed (e.g. 'prototype'), in which case
                // the exports table can be used as is.
                let baseProps = getPropertiesOfType(baseConstructorType)
                if case let i = baseProps.findIndex({ base in isInheritedMember(members, base) }), i >= 0 {
                    members = members.cloned()
                    addInheritedMembers(members, baseProps.dropFirst(i))
                }
            } else if baseConstructorType == anyType {
                baseConstructorIndexInfo = anyBaseTypeIndexInfo
            }
        }
        setStructuredTypeMembers(t, members, .none, .none, .none)
        var indexInfos: Slice<IndexInfo> = .none
        if case let indexSymbol = members[SymbolName.index], indexSymbol.exists {
            indexInfos = getIndexInfosOfIndexSymbol(indexSymbol, members.symbols)
        } else {
            if baseConstructorIndexInfo.exists {
                indexInfos.append(baseConstructorIndexInfo)
            }
            if symbol.flags.has(.enum) && (getDeclaredTypeOfSymbol(symbol).flags.has(.enum) || properties(of: d).some({ prop in getTypeOfSymbol(prop).flags.has(.numberLike) })) {
                indexInfos.append(enumNumberIndexInfo)
            }
        }
        if !indexInfos.isEmpty {
            d.indexInfos = indexInfos
        }
        // We resolve the members before computing the signatures because a signature may use
        // typeof with a qualified name expression that circularly references the type we are
        // in the process of resolving (see issue #6072). The temporarily empty signature list
        // will never be observed because a qualified name can't reference signatures.
        if symbol.flags.has(.function | .method) {
            let signatures = getSignaturesOfSymbol(symbol)
            if !signatures.isEmpty {
                let extra = d
                extra.signatures = signatures
                extra.callSignatureCount = signatures.count
            }
        }
        // And likewise for construct signatures for classes
        if symbol.flags.has(.class) {
            let classType = getDeclaredTypeOfClassOrInterface(symbol)
            var constructSignatures = getSignaturesOfSymbol(symbol.members[SymbolName.constructor])
            if constructSignatures.isEmpty {
                constructSignatures = getDefaultConstructSignatures(classType)
            }
            if !constructSignatures.isEmpty {
                let extra = d
                extra.signatures.append(contentsOf: constructSignatures)
            }
        }
    }

    func createInstantiatedSymbolTable(_ symbols: Slice<Symbol>, _ m: Mapper) -> SymbolTable {
        if symbols.isEmpty {
            return .none
        }
        let result = SymbolTable.make(room: symbols.count)
        for symbol in symbols {
            result.set(symbol.name, instantiateSymbol(symbol, m))
        }
        return result
    }

    func instantiateSymbol(_ symbol: Symbol, _ m: Mapper) -> Symbol {
        var symbol = symbol
        var m = m
        if symbol.isNone || m.isNone {
            return symbol
        }
        let links = valueSymbolLinks.get(symbol)
        if m.mapsThisOnly && isThisless(symbol) {
            return symbol
        }
        // If the type of the symbol is already resolved, and if that type could not possibly
        // be affected by instantiation, simply return the symbol itself.
        if links.resolvedType.exists && !couldContainTypeVariables(links.resolvedType) {
            if !symbol.flags.has(.setAccessor) {
                return symbol
            }
            // If we're a setter, check writeType.
            if links.writeType.exists && !couldContainTypeVariables(links.writeType) {
                return symbol
            }
        }
        if symbol.checkFlags.has(.instantiated) {
            // If symbol being instantiated is itself a instantiation, fetch the original target and combine the
            // type mappers. This ensures that original type identities are properly preserved and that aliases
            // always reference a non-aliases.
            symbol = links.target
            m = combineTypeMappers(links.mapper, m)
        }
        // Create a new transient symbol that shares the underlying data with the original symbol.
        let result = newSharedDataSymbol(symbol)
        result.checkFlags = .instantiated | symbol.checkFlags & (.readonly | .late | .optionalParameter | .restParameter)
        let resultLinks = valueSymbolLinks.get(result)
        resultLinks.target = symbol
        resultLinks.mapper = m
        resultLinks.nameType = links.nameType
        return result
    }

    func getDefaultConstructSignatures(_ classType: Type) -> Slice<Signature> {
        let baseConstructorType = getBaseConstructorTypeOfClass(classType)
        let baseSignatures = getSignaturesOfType(baseConstructorType, .construct)
        let declaration = getClassLikeDeclarationOfSymbol(classType.symbol)
        let isAbstract = declaration.exists && hasSyntacticModifier(declaration, .abstract)
        if baseSignatures.isEmpty {
            let flags: SignatureFlags = isAbstract ? .construct | .abstract : .construct
            return .of(newSignature(flags, .none, classType.localTypeParameters, .none, .none, classType, .none, 0))
        }
        let baseTypeNode = getBaseTypeNodeOfClass(classType)
        let isJavaScript = declaration.exists && declaration.isInJavaScriptFile
        let typeArguments = getTypeArgumentsFromNode(baseTypeNode)
        let typeArgCount = typeArguments.count
        var result: Slice<Signature> = .none
        for baseSig in baseSignatures {
            let minTypeArgumentCount = getMinTypeArgumentCount(baseSig.typeParameters)
            let typeParamCount = baseSig.typeParameters.count
            if isJavaScript || typeArgCount >= minTypeArgumentCount && typeArgCount <= typeParamCount {
                var sig: Signature = .none
                if typeParamCount != 0 {
                    sig = createSignatureInstantiation(baseSig, fillMissingTypeArguments(typeArguments, baseSig.typeParameters, minTypeArgumentCount, isJavaScript))
                } else {
                    sig = cloneSignature(baseSig)
                }
                sig.typeParameters = classType.localTypeParameters
                sig.returnType = classType
                if isAbstract {
                    sig.flags |= .abstract
                } else {
                    sig.flags &= ~.abstract
                }
                result.append(sig)
            }
        }
        return result
    }

    func resolveMappedTypeMembers(_ t: Type) {
        let members = SymbolTable.make()
        var indexInfos: Slice<IndexInfo> = .none
        // Resolve upfront such that recursive references see an empty object type.
        setStructuredTypeMembers(t, .none, .none, .none, .none)
        // In { [P in K]: T }, we refer to P as the type parameter type, K as the constraint type,
        // and T as the template type.
        let typeParameter = getTypeParameterFromMappedType(t)
        let constraintType = getConstraintTypeFromMappedType(t)
        let mappedType = t.target.or(t)
        let nameType = getNameTypeFromMappedType(mappedType)
        let shouldLinkPropDeclarations = getMappedTypeNameTypeKind(mappedType) != .remapping
        let templateType = getTemplateTypeFromMappedType(mappedType)
        let modifiersType = getApparentType(getModifiersTypeFromMappedType(t))
        // The 'T' in 'keyof T'
        let templateModifiers = getMappedTypeModifiers(t)
        let include = TypeFlags.stringOrNumberLiteralOrUnique
        func addMemberForKeyTypeWorker(_ keyType: Type, _ propNameType: Type) {
            // If the current iteration type constituent is a string literal type, create a property.
            // Otherwise, for type string create a string index signature.
            if isTypeUsableAsPropertyName(propNameType) {
                let propName = getPropertyNameFromType(propNameType)
                // String enum members from separate enums with identical values
                // are distinct types with the same property name. Make the resulting
                // property symbol's name type be the union of those enum member types.
                if case let existingProp = members[propName], existingProp.exists {
                    let valueLinks = valueSymbolLinks.get(existingProp)
                    valueLinks.nameType = getUnionType(.of(valueLinks.nameType, propNameType))
                    let mappedLinks = mappedSymbolLinks.get(existingProp)
                    mappedLinks.keyType = getUnionType(.of(mappedLinks.keyType, keyType))
                } else {
                    var modifiersProp: Symbol = .none
                    if isTypeUsableAsPropertyName(keyType) {
                        modifiersProp = getPropertyOfType(modifiersType, getPropertyNameFromType(keyType))
                    }
                    let isOptional = templateModifiers.has(.includeOptional) || !templateModifiers.has(.excludeOptional) && modifiersProp.exists && modifiersProp.flags.has(.optional)
                    let isReadonly = templateModifiers.has(.includeReadonly) || !templateModifiers.has(.excludeReadonly) && modifiersProp.exists && isReadonlySymbol(modifiersProp)
                    let stripOptional = strictNullChecks && !isOptional && modifiersProp.exists && modifiersProp.flags.has(.optional)
                    var lateFlag: CheckFlags = .none
                    if modifiersProp.exists {
                        lateFlag = modifiersProp.checkFlags & .late
                    }
                    let prop = newSymbol(.property | (isOptional ? .optional : .none), propName)
                    prop.checkFlags = lateFlag | .mapped | (isReadonly ? .readonly : .none) | (stripOptional ? .stripOptional : .none)
                    let valueLinks = valueSymbolLinks.get(prop)
                    valueLinks.containingType = t
                    if propNameType != keyType { valueLinks.nameType = propNameType }
                    let mappedLinks = mappedSymbolLinks.get(prop)
                    mappedLinks.keyType = keyType
                    if modifiersProp.exists {
                        mappedLinks.syntheticOrigin = modifiersProp
                        if shouldLinkPropDeclarations {
                            prop.declarationList = modifiersProp.declarationList
                        }
                    }
                    members.set(propName, prop)
                }
            } else if isValidIndexKeyType(propNameType) || propNameType.flags.has(.any | .enum) {
                var indexKeyType = propNameType
                if propNameType.flags.has(.any | .string) {
                    indexKeyType = stringType
                } else if propNameType.flags.has(.number | .enum) {
                    indexKeyType = numberType
                }
                let propType = instantiateType(templateType, appendTypeMapping(t.mapper, typeParameter, keyType))
                let modifiersIndexInfo = getApplicableIndexInfo(modifiersType, propNameType)
                let isReadonly = templateModifiers.has(.includeReadonly) || !templateModifiers.has(.excludeReadonly) && modifiersIndexInfo.exists && modifiersIndexInfo.isReadonly
                let indexInfo = newIndexInfo(indexKeyType, propType, isReadonly, .none, .none)
                indexInfos = appendIndexInfo(indexInfos, indexInfo, true)
            }
        }
        func addMemberForKeyType(_ keyType: Type) {
            var propNameType = keyType
            if nameType.exists {
                propNameType = instantiateType(nameType, appendTypeMapping(t.mapper, typeParameter, keyType))
            }
            forEachType(propNameType, { (t: Type) -> Void in
                addMemberForKeyTypeWorker(keyType, t)
            })
        }
        if isMappedTypeWithKeyofConstraintDeclaration(t) {
            // We have a { [P in keyof T]: X }
            forEachMappedTypePropertyKeyTypeAndIndexSignatureKeyType(modifiersType, include, false, addMemberForKeyType)
        } else {
            forEachType(getLowerBoundOfKeyType(constraintType), addMemberForKeyType)
        }
        setStructuredTypeMembers(t, members, .none, .none, indexInfos)
    }

    func getTypeOfMappedSymbol(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            let mappedType = links.containingType
            if !pushTypeResolution(Entity(symbol), .type) {
                mappedType.containsError = true
                return errorType
            }
            let templateType = getTemplateTypeFromMappedType(mappedType.target.or(mappedType))
            let mapper = appendTypeMapping(mappedType.mapper, getTypeParameterFromMappedType(mappedType), mappedSymbolLinks.get(symbol).keyType)
            var propType = instantiateType(templateType, mapper)
            // When creating an optional property in strictNullChecks mode, if 'undefined' isn't assignable to the
            // type, we include 'undefined' in the type. Similarly, when creating a non-optional property in strictNullChecks
            // mode, if the underlying property is optional we remove 'undefined' from the type.
            if strictNullChecks && symbol.flags.has(.optional) && !maybeTypeOfKind(propType, .undefined | .void) {
                propType = getOptionalType(propType, true)
            } else if symbol.checkFlags.has(.stripOptional) {
                propType = removeMissingOrUndefinedType(propType)
            }
            if popTypeResolution() {
                if links.resolvedType.isNone {
                    links.resolvedType = propType
                }
            } else {
                if links.resolvedType.isNone {
                    links.resolvedType = errorType
                }
                error(currentNode, .type_of_property_0_circularly_references_itself_in_mapped_type_1, [.string(symbolToString(symbol)), .string(typeToString(mappedType))])
            }
        }
        return links.resolvedType
    }

    // Return the lower bound of the key type in a mapped type. Intuitively, the lower
    // bound includes those keys that are known to always be present, for example because
    // because of constraints on type parameters (e.g. 'keyof T' for a constrained T).
    func getLowerBoundOfKeyType(_ t: Type) -> Type {
        if t.flags.has(.index) {
            let t = getApparentType(t.target)
            if isGenericTupleType(t) {
                return getKnownKeysOfTupleType(t)
            }
            return getIndexType(t)
        } else if t.flags.has(.conditional) {
            if t.root.isDistributive {
                let checkType = t.checkType
                let constraint = getLowerBoundOfKeyType(checkType)
                if constraint != checkType {
                    return getConditionalTypeInstantiation(t, prependTypeMapping(t.root.checkType, constraint, t.mapper), false, .none)
                }
            }
            return t
        } else if t.flags.has(.union) {
            return mapTypeEx(t, getLowerBoundOfKeyType, true)
        } else if t.flags.has(.intersection) {
            // Similarly to getTypeFromIntersectionTypeNode, we preserve the special string & {}, number & {},
            // and bigint & {} intersections that are used to prevent subtype reduction in union types.
            let types = t.types
            if types.count == 2 && types[0].flags.has(.string | .number | .bigInt) && types[1] == emptyTypeLiteralType {
                return t
            }
            return getIntersectionType(t.types.sameMapped(getLowerBoundOfKeyType))
        }
        return t
    }

    func resolveUnionTypeMembers(_ t: Type) {
        // The members and properties collections are empty for union types. To get all properties of a union
        // type use getPropertiesOfType (only the language service uses this).
        var callSignatures = getUnionSignatures(t.types.mapped({ (t: Type) -> Slice<Signature> in
            if t == globalFunctionType {
                return .of(unknownSignature)
            }
            return getSignaturesOfType(t, .call)
        }))
        if callSignatures.isEmpty {
            callSignatures = getArrayMemberCallSignatures(t)
        }
        let constructSignatures = getUnionSignatures(t.types.mapped({ t in getSignaturesOfType(t, .construct) }))
        let indexInfos = getUnionIndexInfos(t.types)
        setStructuredTypeMembers(t, .none, callSignatures, constructSignatures, indexInfos)
    }

    func getArrayMemberCallSignatures(_ t: Type) -> Slice<Signature> {
        // Check if union is exclusively instantiations of a member of the global Array or ReadonlyArray type.
        var memberName: Text = .none
        for (i, t) in t.types.enumerated() {
            if !t.objectFlags.has(.instantiated) || t.symbol.isNone || t.symbol.parent.isNone || !isArrayOrTupleSymbol(t.symbol.parent) {
                return .none
            }
            if i == 0 {
                memberName = t.symbol.name
            } else if memberName != t.symbol.name {
                return .none
            }
        }
        // Transform the type from `(A[] | B[])["member"]` to `(A | B)[]["member"]` (since we pretend array is covariant anyway).
        let arrayArg = mapType(t, { t in getMappedType((isReadonlyArraySymbol(t.symbol.parent) ? globalReadonlyArrayType : globalArrayType).typeParameters[0], t.mapper) })
        let arrayType = createArrayTypeEx(arrayArg, someType(t, { t in isReadonlyArraySymbol(t.symbol.parent) }))
        return getSignaturesOfType(getTypeOfPropertyOfType(arrayType, memberName), .call)
    }

    func isArrayOrTupleSymbol(_ symbol: Symbol) -> Bool {
        if symbol.isNone || globalArrayType.symbol.isNone || globalReadonlyArrayType.symbol.isNone {
            return false
        }
        return getSymbolIfSameReference(symbol, globalArrayType.symbol).exists || getSymbolIfSameReference(symbol, globalReadonlyArrayType.symbol).exists
    }

    func isReadonlyArraySymbol(_ symbol: Symbol) -> Bool {
        if symbol.isNone || globalReadonlyArrayType.symbol.isNone {
            return false
        }
        return getSymbolIfSameReference(symbol, globalReadonlyArrayType.symbol).exists
    }

    // The signatures of a union type are those signatures that are present in each of the constituent types.
    // Generic signatures must match exactly, but non-generic signatures are allowed to have extra optional
    // parameters and may differ in return types. When signatures differ in return types, the resulting return
    // type is the union of the constituent return types.
    func getUnionSignatures(_ signatureLists: Slice<Slice<Signature>>) -> Slice<Signature> {
        var result: Slice<Signature> = .none
        var indexWithLengthOverOne: Int = 0
        var countLengthOverOne: Int = 0
        for i in 0..<signatureLists.count {
            if signatureLists[i].isEmpty {
                return .none
            }
            if signatureLists[i].count > 1 {
                indexWithLengthOverOne = i
                countLengthOverOne += 1
            }
            for signature in signatureLists[i] {
                // Only process signatures with parameter lists that aren't already in the result list
                if result.isNone || findMatchingSignature(result, signature, false, false, true).isNone {
                    let unionSignatures = findMatchingSignatures(signatureLists, signature, i)
                    if unionSignatures.exists {
                        var s = signature
                        // Union the result types when more than one signature matches
                        if unionSignatures.count > 1 {
                            var thisParameter = signature.thisParameter
                            let firstThisParameterOfUnionSignatures = unionSignatures.firstNonNil({ sig in sig.thisParameter })
                            if firstThisParameterOfUnionSignatures.exists {
                                let thisType = getIntersectionType(unionSignatures.mappedNonNil({ (sig: Signature) -> Type in
                                    if sig.thisParameter.exists {
                                        return getTypeOfSymbol(sig.thisParameter)
                                    }
                                    return .none
                                }))
                                thisParameter = createSymbolWithType(firstThisParameterOfUnionSignatures, thisType)
                            }
                            s = createUnionSignature(signature, unionSignatures)
                            s.thisParameter = thisParameter
                        }
                        result.append(s)
                    }
                }
            }
        }
        if result.isEmpty && countLengthOverOne <= 1 {
            // No sufficiently similar signature existed to subsume all the other signatures in the union - time to see if we can make a single
            // signature that handles all of them. We only do this when there are overloads in only one constituent. (Overloads are conditional in
            // nature and having overloads in multiple constituents would necessitate making a power set of signatures from the type, whose
            // ordering would be non-obvious)
            let masterList = signatureLists[indexWithLengthOverOne]
            var results: Slice<Signature> = masterList.cloned()
            for signatures in signatureLists {
                if !same(signatures, masterList) {
                    let signature = signatures[0]
                    assert(signature.exists)
                    if !signature.typeParameters.isEmpty && results.some({ s in !s.typeParameters.isEmpty && !compareTypeParametersIdentical(signature.typeParameters, s.typeParameters) }) {
                        results = .none
                    } else {
                        results = results.mapped({ sig in combineUnionOrIntersectionMemberSignatures(sig, signature, true) })
                    }
                    if results.isNone {
                        break
                    }
                }
            }
            result = results
        }
        return result
    }

    func combineUnionOrIntersectionMemberSignatures(_ left: Signature, _ right: Signature, _ isUnion: Bool) -> Signature {
        var typeParams = left.typeParameters
        if typeParams.isEmpty {
            typeParams = right.typeParameters
        }
        var paramMapper: Mapper = .none
        if !left.typeParameters.isEmpty && !right.typeParameters.isEmpty {
            // We just use the type parameter defaults from the first signature
            paramMapper = newTypeMapper(right.typeParameters, left.typeParameters)
        }
        var flags = (left.flags | right.flags) & (.propagatingFlags & ~.hasRestParameter)
        let declaration = left.declaration
        let params = combineUnionOrIntersectionParameters(left, right, paramMapper, isUnion)
        let lastParam = params.last
        if lastParam.exists && lastParam.checkFlags.has(.restParameter) {
            flags |= .hasRestParameter
        }
        let thisParam = combineUnionOrIntersectionThisParam(left.thisParameter, right.thisParameter, paramMapper, isUnion)
        let minArgCount = max(left.minArgumentCount, right.minArgumentCount)
        let result = newSignature(flags, declaration, typeParams, thisParam, params, .none, .none, minArgCount)
        var leftSignatures: Slice<Signature> = .none
        if left.composite.exists && left.composite.isUnion {
            leftSignatures = left.composite.signatures
        } else {
            leftSignatures = .of(left)
        }
        result.composite = CompositeSignature.make(isUnion: isUnion, signatures: leftSignatures.appending(right))
        if paramMapper.exists {
            if left.composite.exists && left.composite.isUnion == isUnion && left.mapper.exists {
                result.mapper = combineTypeMappers(left.mapper, paramMapper)
            } else {
                result.mapper = paramMapper
            }
        } else if left.composite.exists && left.composite.isUnion == isUnion {
            result.mapper = left.mapper
        }
        return result
    }

    func combineUnionOrIntersectionParameters(_ left: Signature, _ right: Signature, _ mapper: Mapper, _ isUnion: Bool) -> Slice<Symbol> {
        let leftCount = getParameterCount(left)
        let rightCount = getParameterCount(right)
        var longestCount: Int = 0
        var longest: Signature = .none
        var shorter: Signature = .none
        if leftCount >= rightCount {
            (longestCount, longest, shorter) = (leftCount, left, right)
        } else {
            (longestCount, longest, shorter) = (rightCount, right, left)
        }
        let eitherHasEffectiveRest = hasEffectiveRestParameter(left) || hasEffectiveRestParameter(right)
        let needsExtraRestElement = eitherHasEffectiveRest && !hasEffectiveRestParameter(longest)
        let params = Slice<Symbol>(zeros: longestCount + (needsExtraRestElement ? 1 : 0))
        for i in 0..<longestCount {
            var longestParamType = tryGetTypeAtPosition(longest, i)
            if longest == right {
                longestParamType = instantiateType(longestParamType, mapper)
            }
            var shorterParamType = tryGetTypeAtPosition(shorter, i).or(unknownType)
            if shorter == right {
                shorterParamType = instantiateType(shorterParamType, mapper)
            }
            let combinedParamType = getUnionOrIntersectionType(.of(longestParamType, shorterParamType), !isUnion, .literal)
            let isRestParam = eitherHasEffectiveRest && !needsExtraRestElement && i == (longestCount - 1)
            let isOptional = i >= getMinArgumentCount(longest) && i >= getMinArgumentCount(shorter)
            var leftName: Text = .none
            var rightName: Text = .none
            if i < leftCount {
                leftName = getParameterNameAtPosition(left, i)
            }
            if i < rightCount {
                rightName = getParameterNameAtPosition(right, i)
            }
            var paramName: Text = .none
            if leftName == rightName {
                paramName = leftName
            } else if leftName.isEmpty {
                paramName = rightName
            } else if rightName.isEmpty {
                paramName = leftName
            }
            if paramName.isEmpty {
                paramName = Text("arg") + Text(number: i)
            }
            let paramSymbol = newSymbolEx(.functionScopedVariable | (isOptional && !isRestParam ? .optional : .none), paramName, isRestParam ? .restParameter : isOptional ? .optionalParameter : .none)
            let links = valueSymbolLinks.get(paramSymbol)
            if isRestParam {
                links.resolvedType = createArrayType(combinedParamType)
            } else {
                links.resolvedType = combinedParamType
            }
            params[i] = paramSymbol
        }
        if needsExtraRestElement {
            let restParamSymbol = newSymbolEx(.functionScopedVariable, Text("args"), .restParameter)
            let links = valueSymbolLinks.get(restParamSymbol)
            links.resolvedType = createArrayType(getTypeAtPosition(shorter, longestCount))
            if shorter == right {
                links.resolvedType = instantiateType(links.resolvedType, mapper)
            }
            params[longestCount] = restParamSymbol
        }
        return params
    }

    func combineUnionOrIntersectionThisParam(_ left: Symbol, _ right: Symbol, _ mapper: Mapper, _ isUnion: Bool) -> Symbol {
        if left.isNone {
            return right
        }
        if right.isNone {
            return left
        }
        // A signature `this` type might be a read or a write position... It's very possible that it should be invariant
        // and we should refuse to merge signatures if there are `this` types and they do not match. However, so as to be
        // permissive when calling, for now, we'll intersect the `this` types just like we do for param types in union signatures.
        let thisType = getUnionOrIntersectionType(.of(getTypeOfSymbol(left), instantiateType(getTypeOfSymbol(right), mapper)), !isUnion, .literal)
        return createSymbolWithType(left, thisType)
    }

    func resolveIntersectionTypeMembers(_ t: Type) {
        // The members and properties collections are empty for intersection types. To get all properties of an
        // intersection type use getPropertiesOfType (only the language service uses this).
        var callSignatures: Slice<Signature> = .none
        var constructSignatures: Slice<Signature> = .none
        var indexInfos: Slice<IndexInfo> = .none
        let types = t.types
        let (mixinFlags, mixinCount) = findMixins(types)
        for (i, t) in types.enumerated() {
            // When an intersection type contains mixin constructor types, the construct signatures from
            // those types are discarded and their return types are mixed into the return types of all
            // other construct signatures in the intersection type. For example, the intersection type
            // '{ new(...args: any[]) => A } & { new(s: string) => B }' has a single construct signature
            // 'new(s: string) => A & B'.
            if !mixinFlags[i] {
                var signatures = getSignaturesOfType(t, .construct)
                if !signatures.isEmpty && mixinCount > 0 {
                    signatures = signatures.mapped({ (s: Signature) -> Signature in
                        let clone = cloneSignature(s)
                        clone.returnType = includeMixinType(getReturnTypeOfSignature(s), types, mixinFlags, i)
                        return clone
                    })
                }
                constructSignatures = appendSignatures(constructSignatures, signatures)
            }
            callSignatures = appendSignatures(callSignatures, getSignaturesOfType(t, .call))
            for info in getIndexInfosOfType(t) {
                indexInfos = appendIndexInfo(indexInfos, info, false)
            }
        }
        setStructuredTypeMembers(t, .none, callSignatures, constructSignatures, indexInfos)
    }

    func appendSignatures(_ signatures: Slice<Signature>, _ newSignatures: Slice<Signature>) -> Slice<Signature> {
        var signatures = signatures
        for sig in newSignatures {
            if signatures.isEmpty || signatures.every({ s in compareSignaturesIdentical(s, sig, false, false, false, compareTypesIdentical) == .false }) {
                signatures.append(sig)
            }
        }
        return signatures
    }

    func appendIndexInfo(_ indexInfos: Slice<IndexInfo>, _ newInfo: IndexInfo, _ union: Bool) -> Slice<IndexInfo> {
        for (i, info) in indexInfos.enumerated() {
            if info.keyType == newInfo.keyType {
                var valueType: Type = .none
                var isReadonly: Bool = false
                if union {
                    valueType = getUnionType(.of(info.valueType, newInfo.valueType))
                    isReadonly = info.isReadonly || newInfo.isReadonly
                } else {
                    valueType = getIntersectionType(.of(info.valueType, newInfo.valueType))
                    isReadonly = info.isReadonly && newInfo.isReadonly
                }
                indexInfos[i] = newIndexInfo(info.keyType, valueType, isReadonly, .none, .none)
                return indexInfos
            }
        }
        return indexInfos.appending(newInfo)
    }

    func findMixins(_ types: Slice<Type>) -> (Slice<Bool>, Int) {
        let mixinFlags = types.mapped(isMixinConstructorType)
        var constructorTypeCount: Int = 0
        var mixinCount: Int = 0
        var firstMixinIndex = -1
        for (i, t) in types.enumerated() {
            if !getSignaturesOfType(t, .construct).isEmpty {
                constructorTypeCount += 1
            }
            if mixinFlags[i] {
                if firstMixinIndex < 0 {
                    firstMixinIndex = i
                }
                mixinCount += 1
            }
        }
        if constructorTypeCount > 0 && constructorTypeCount == mixinCount {
            mixinFlags[firstMixinIndex] = false
            mixinCount -= 1
        }
        return (mixinFlags, mixinCount)
    }

    func includeMixinType(_ t: Type, _ types: Slice<Type>, _ mixinFlags: Slice<Bool>, _ index: Int) -> Type {
        var mixedTypes: Slice<Type> = .none
        for i in 0..<types.count {
            if i == index {
                mixedTypes.append(t)
            } else if mixinFlags[i] {
                mixedTypes.append(getReturnTypeOfSignature(getSignaturesOfType(types[i], .construct)[0]))
            }
        }
        return getIntersectionType(mixedTypes)
    }

    /**
     * If the given type is an object type and that type has a property by the given name,
     * return the symbol for that property. Otherwise return undefined.
     */
    func getPropertyOfObjectType(_ t: Type, _ name: Text) -> Symbol {
        if t.flags.has(.object) {
            let resolved = resolveStructuredTypeMembers(t)
            let symbol = member(name, of: resolved)
            if symbol.exists && symbolIsValue(symbol) {
                return symbol
            }
        }
        return .none
    }

    func getPropertyOfUnionOrIntersectionType(_ t: Type, _ name: Text, _ skipObjectFunctionPropertyAugment: Bool) -> Symbol {
        let prop = getUnionOrIntersectionProperty(t, name, skipObjectFunctionPropertyAugment)
        // We need to filter out partial properties in union types
        if prop.exists && prop.checkFlags.has(.readPartial) {
            return .none
        }
        return prop
    }

    // Return the symbol for a given property in a union or intersection type, or undefined if the property
    // does not exist in any constituent type. Note that the returned property may only be present in some
    // constituents, in which case the isPartial flag is set when the containing type is union type. We need
    // these partial properties when identifying discriminant properties, but otherwise they are filtered out
    // and do not appear to be present in the union type.
    func getUnionOrIntersectionProperty(_ t: Type, _ name: Text, _ skipObjectFunctionPropertyAugment: Bool) -> Symbol {
        let data = t
        if skipObjectFunctionPropertyAugment {
            if case let prop = data.plainPropertyCache[name], prop.exists {
                return prop
            }
        } else {
            if case let prop = data.propertyCache[name], prop.exists {
                return prop
            }
            // Complete non-augmented properties are also valid for augmented
            // lookup. Share the entry instead of retaining it in both tables.
            if case let prop = data.plainPropertyCache[name], prop.exists, !prop.checkFlags.has(.partial) {
                return prop
            }
        }
        let prop = createUnionOrIntersectionProperty(t, name, skipObjectFunctionPropertyAugment)
        if prop.exists {
            if skipObjectFunctionPropertyAugment {
                tableForAdding(&data.plainPropertyCache).set(name, prop)
            } else {
                tableForAdding(&data.propertyCache).set(name, prop)
            }
        }
        return prop
    }

    func createUnionOrIntersectionProperty(_ containingType: Type, _ name: Text, _ skipObjectFunctionPropertyAugment: Bool) -> Symbol {
        var propFlags = SymbolFlags.none
        var singleProp: Symbol = .none
        var propSet: HandleSet<Symbol> = .none
        var indexTypes: Slice<Type> = .none
        defer { propSet.discard(); indexTypes.discard() }
        let isUnion = containingType.flags.has(.union)
        // Flags we want to propagate to the result if they exist in all source symbols
        var checkFlags: CheckFlags = .none
        var optionalFlag: SymbolFlags = .none
        if !isUnion {
            checkFlags = .readonly
            optionalFlag = .optional
        }
        var syntheticFlag = CheckFlags.syntheticMethod
        var mergedInstantiations = false
        for current in containingType.types {
            var t = current
            var prop: Symbol = .none
            if case let (member, ok) = getValueMemberOfResolvedObjectType(current, name, skipObjectFunctionPropertyAugment), ok {
                prop = member
            } else {
                t = getApparentType(current)
                if isErrorType(t) || t.flags.has(.never) {
                    continue
                }
                prop = getPropertyOfTypeEx(t, name, skipObjectFunctionPropertyAugment, false)
            }
            var modifiers: ModifierFlags = .none
            if prop.exists {
                modifiers = getDeclarationModifierFlagsFromSymbol(prop)
                let writeModifiers = getDeclarationModifierFlagsFromSymbolEx(prop, true)
                if prop.flags.has(.classMember) {
                    if isUnion {
                        optionalFlag |= prop.flags & .optional
                    } else {
                        optionalFlag &= prop.flags
                    }
                }
                if singleProp.isNone {
                    singleProp = prop
                    propFlags = prop.flags.has(.accessor) ? prop.flags & .accessor : .property
                } else if prop != singleProp {
                    let isInstantiation = getTargetSymbol(prop) == getTargetSymbol(singleProp)
                    // If the symbols are instances of one another with identical types - consider the symbols
                    // equivalent and just use the first one, which thus allows us to avoid eliding private
                    // members when intersecting a (this-)instantiations of a class with its raw base or another instance
                    if isInstantiation && compareProperties(singleProp, prop, compareTypesEqual) == .true {
                        // If we merged instantiations of a generic type, we replicate the symbol parent resetting behavior we used
                        // to do when we recorded multiple distinct symbols so that we still get, eg, `Array<T>.length` printed
                        // back and not `Array<string>.length` when we're looking at a `.length` access on a `string[] | number[]`
                        mergedInstantiations = singleProp.parent.exists && !getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(singleProp.parent).isEmpty
                    } else {
                        if propSet.count == 0 {
                            propSet.insert(singleProp)
                        }
                        propSet.insert(prop)
                    }
                    // classes created by mixins are represented as intersections
                    // and overriding a property in a derived class redefines it completely at runtime
                    // so a get accessor can't be merged with a set accessor in a base class,
                    // for that reason the accessor flags are only used when they are the same in all constituents
                    if propFlags.has(.accessor) && (prop.flags & .accessor != (propFlags & .accessor)) {
                        propFlags = (propFlags & ~.accessor) | .property
                    }
                }
                if isUnion && isReadonlySymbol(prop) {
                    checkFlags |= .readonly
                } else if !isUnion && !isReadonlySymbol(prop) {
                    checkFlags &= ~.readonly
                }
                if modifiers.has(.protected) && !modifiers.has(.public) {
                    checkFlags |= .containsProtected
                } else if modifiers.has(.private) && !modifiers.has(.public) {
                    checkFlags |= .containsPrivate
                } else {
                    checkFlags |= .containsPublic
                }
                if writeModifiers.has(.protected) && !writeModifiers.has(.public) {
                    checkFlags |= .containsWriteProtected
                } else if writeModifiers.has(.private) && !writeModifiers.has(.public) {
                    checkFlags |= .containsWritePrivate
                } else {
                    checkFlags |= .containsWritePublic
                }
                if modifiers.has(.static) {
                    checkFlags |= .containsStatic
                }
                if !isPrototypeProperty(prop) {
                    syntheticFlag = .syntheticProperty
                }
            } else if isUnion {
                var indexInfo: IndexInfo = .none
                if !isLateBoundName(name) {
                    indexInfo = getApplicableIndexInfoForName(t, name)
                }
                if indexInfo.exists {
                    propFlags = propFlags & ~.accessor | .property
                    checkFlags |= .writePartial | (indexInfo.isReadonly ? .readonly : .none)
                    if isTupleType(t) {
                        var indexType = getRestTypeOfTupleType(t)
                        if indexType.isNone {
                            indexType = undefinedType
                        }
                        indexTypes.append(indexType)
                    } else {
                        indexTypes.append(indexInfo.valueType)
                    }
                } else if isObjectLiteralType(t) && !t.objectFlags.has(.containsSpread) {
                    checkFlags |= .writePartial
                    indexTypes.append(undefinedType)
                } else {
                    checkFlags |= .readPartial
                }
            }
        }
        if singleProp.isNone {
            // No property was found
            return .none
        }
        if isUnion && (propSet.count != 0 || checkFlags.has(.partial)) && checkFlags.has(.containsPrivate | .containsProtected | .containsWritePrivate | .containsWriteProtected) && !(propSet.count != 0 && hasCommonDeclaration(propSet)) {
            // A property in a union has a private or protected declaration in one constituent, but is missing
            // or has a different declaration in another constituent. If the private or protected declaration is
            // for reading, we don't create a property.
            if checkFlags.has(.containsPrivate | .containsProtected) {
                return .none
            }
            // Otherwise, if the private or protected declaration is for writing, reduce accessibility to that of
            // the most restricted constituent.
            if checkFlags.has(.containsWritePrivate) {
                checkFlags &= ~(.containsWritePublic | .containsWriteProtected)
            } else if checkFlags.has(.containsWriteProtected) {
                checkFlags &= ~.containsWritePublic
            }
        }
        if propSet.count == 0 && !checkFlags.has(.readPartial) && indexTypes.isEmpty {
            if !mergedInstantiations {
                return singleProp
            }
            // No symbol from a union/intersection should have a `.parent` set (since unions/intersections don't act as symbol parents)
            // Unless that parent is "reconstituted" from the "first value declaration" on the symbol (which is likely different than its instantiated parent!)
            // They also have a `.containingType` set, which affects some services endpoints behavior, like `getRootSymbol`
            var singlePropType: Type = .none
            var singlePropMapper: Mapper = .none
            if singleProp.flags.has(.transient) {
                let links = valueSymbolLinks.get(singleProp)
                singlePropType = links.resolvedType
                singlePropMapper = links.mapper
            }
            let clone = createSymbolWithType(singleProp, singlePropType)
            if singleProp.valueDeclaration.exists {
                clone.parent = singleProp.valueDeclaration.symbol.parent
            }
            let links = valueSymbolLinks.get(clone)
            links.containingType = containingType
            links.mapper = singlePropMapper
            links.writeType = getWriteTypeOfSymbol(singleProp)
            return clone
        }
        if propSet.count == 0 {
            propSet.insert(singleProp)
        }
        var declarations: Slice<Node> = .none
        var hasOwnDeclarations = false
        var firstType: Type = .none
        var nameType: Type = .none
        var propTypes: Slice<Type> = .none
        var writeTypes: Slice<Type> = .none
        var firstValueDeclaration: Node = .none
        var hasNonUniformValueDeclaration: Bool = false
        for prop in propSet {
            if firstValueDeclaration.isNone {
                firstValueDeclaration = prop.valueDeclaration
            } else if prop.valueDeclaration.exists && prop.valueDeclaration != firstValueDeclaration {
                hasNonUniformValueDeclaration = true
            }
            // Mostly, all of them come from the same declarations.
            if declarations.isEmpty {
                declarations = prop.declarationList
            } else {
                for declaration in prop.declarationList where !declarations.contains(declaration) {
                    if !hasOwnDeclarations {
                        declarations = declarations.copied()
                        hasOwnDeclarations = true
                    }
                    declarations.push(declaration)
                }
            }
            let t = getTypeOfSymbol(prop)
            if firstType.isNone {
                firstType = t
                nameType = valueSymbolLinks.get(prop).nameType
            }
            let writeType = getWriteTypeOfSymbol(prop)
            if writeTypes.exists || writeType != t {
                if writeTypes.isNone {
                    writeTypes = propTypes.cloned()
                }
                writeTypes.append(writeType)
            }
            if t != firstType {
                checkFlags |= .hasNonUniformType
            }
            if isLiteralType(t) || isPatternLiteralType(t) {
                checkFlags |= .hasLiteralType
            }
            if t.flags.has(.never) && t != uniqueLiteralType {
                checkFlags |= .hasNeverType
            }
            propTypes.push(t)
        }
        for type in indexTypes { propTypes.push(type) }
        let result = newSymbolEx(propFlags | optionalFlag, name, checkFlags | syntheticFlag)
        result.declarationList = hasOwnDeclarations ? declarations.trimmed() : declarations
        if !hasNonUniformValueDeclaration && firstValueDeclaration.exists {
            result.valueDeclaration = firstValueDeclaration
            // Inherit information about parent type.
            result.parent = firstValueDeclaration.symbol.parent
        }
        let links = valueSymbolLinks.get(result)
        links.containingType = containingType
        links.nameType = nameType
        if propTypes.count > 2 {
            // When `propTypes` has the potential to explode in size when normalized, defer normalization until absolutely needed
            result.checkFlags = result.checkFlags | .deferredType
            let deferred = deferredSymbolLinks.get(result)
            deferred.parent = containingType
            deferred.constituents = propTypes
            deferred.writeConstituents = writeTypes
            return result
        }
        if isUnion {
            links.resolvedType = getUnionType(propTypes)
        } else {
            links.resolvedType = getIntersectionType(propTypes)
        }
        if writeTypes.exists {
            if isUnion {
                links.writeType = getUnionType(writeTypes)
            } else {
                links.writeType = getIntersectionType(writeTypes)
            }
        }
        propTypes.discard()
        writeTypes.discard()
        return result
    }

    func getTargetSymbol(_ s: Symbol) -> Symbol {
        // if symbol is instantiated its flags are not copied from the 'target'
        // so we'll need to get back original 'target' symbol to work with correct set of flags
        if s.exists && s.checkFlags.has(.instantiated) {
            return valueSymbolLinks.get(s).target
        }
        return s
    }

    func hasCommonDeclaration(_ symbols: HandleSet<Symbol>) -> Bool {
        var commonDeclarations: HandleSet<Node> = .none
        for symbol in symbols {
            if symbol.declarationList.isEmpty {
                return false
            }
            if commonDeclarations.count == 0 {
                for d in symbol.declarationList {
                    commonDeclarations.insert(d)
                }
                continue
            }
            for d in commonDeclarations {
                if !symbol.declarationList.contains(d) {
                    commonDeclarations.remove(d)
                }
            }
            if commonDeclarations.count == 0 {
                return false
            }
        }
        return commonDeclarations.count != 0
    }

    func createSymbolWithType(_ source: Symbol, _ t: Type) -> Symbol {
        let symbol = newSymbolEx(source.flags, source.name, source.checkFlags & .readonly)
        symbol.declarationList = source.declarationList
        symbol.parent = source.parent
        symbol.valueDeclaration = source.valueDeclaration
        let links = valueSymbolLinks.get(symbol)
        links.resolvedType = t
        links.target = source
        links.nameType = valueSymbolLinks.get(source).nameType
        return symbol
    }

    func isMappedTypeGenericIndexedAccess(_ t: Type) -> Bool {
        if t.flags.has(.indexedAccess) {
            let objectType = t.objectType
            return objectType.objectFlags.has(.mapped) && !isGenericMappedType(objectType) && isGenericIndexType(t.indexType) && !getMappedTypeModifiers(objectType).has(.excludeOptional) && objectType.declaration.nameType.isNone
        }
        return false
    }

    /**
     * For a type parameter, return the base constraint of the type parameter. For the string, number,
     * boolean, and symbol primitive types, return the corresponding object types. Otherwise return the
     * type itself.
     */
    func getApparentType(_ t: Type) -> Type {
        // Object types other than mapped types are their own apparent types. Checking this here
        // keeps the common case cheap enough to inline.
        if t.flags.has(.object) && !t.objectFlags.has(.mapped) {
            return t
        }
        return getApparentTypeWorker(t)
    }

    func getApparentTypeWorker(_ t: Type) -> Type {
        var t = t
        let originalType = t
        if t.flags.has(.instantiable) {
            t = getBaseConstraintOfType(t)
            if t.isNone {
                t = unknownType
            }
        }
        if t.objectFlags.has(.mapped) {
            return getApparentTypeOfMappedType(t)
        } else if t.objectFlags.has(.reference) && t != originalType {
            return getTypeWithThisArgument(t, originalType, false)
        } else if t.flags.has(.intersection) {
            return getApparentTypeOfIntersectionType(t, originalType)
        } else if t.flags.has(.stringLike) {
            return globalStringType
        } else if t.flags.has(.numberLike) {
            return globalNumberType
        } else if t.flags.has(.bigIntLike) {
            return getGlobalBigIntType()
        } else if t.flags.has(.booleanLike) {
            return globalBooleanType
        } else if t.flags.has(.esSymbolLike) {
            return getGlobalESSymbolType()
        } else if t.flags.has(.nonPrimitive) {
            return emptyObjectType
        } else if t.flags.has(.index) {
            return stringNumberSymbolType
        } else if t.flags.has(.unknown) && !strictNullChecks {
            return emptyObjectType
        }
        return t
    }

    func getApparentTypeOfMappedType(_ t: Type) -> Type {
        let m = t
        if m.apparentType.isNone {
            m.apparentType = getResolvedApparentTypeOfMappedType(t)
        }
        return m.apparentType
    }

    func getResolvedApparentTypeOfMappedType(_ t: Type) -> Type {
        let target = t.target.or(t)
        let typeVariable = getHomomorphicTypeVariable(target)
        if typeVariable.exists && target.declaration.nameType.isNone {
            // We have a homomorphic mapped type or an instantiation of a homomorphic mapped type, i.e. a type
            // of the form { [P in keyof T]: X }. Obtain the modifiers type (the T of the keyof T), and if it is
            // another generic mapped type, recursively obtain its apparent type. Otherwise, obtain its base
            // constraint. Then, if every constituent of the base constraint is an array or tuple type, apply
            // this mapped type to the base constraint. It is safe to recurse when the modifiers type is a
            // mapped type because we protect again circular constraints in getTypeFromMappedTypeNode.
            let modifiersType = getModifiersTypeFromMappedType(t)
            var baseConstraint: Type = .none
            if isGenericMappedType(modifiersType) {
                baseConstraint = getApparentTypeOfMappedType(modifiersType)
            } else {
                baseConstraint = getBaseConstraintOfType(modifiersType)
            }
            if baseConstraint.exists && everyType(baseConstraint, { t in isArrayOrTupleType(t) || isArrayOrTupleOrIntersection(t) }) {
                return instantiateType(target, prependTypeMapping(typeVariable, baseConstraint, t.mapper))
            }
        }
        return t
    }

    func getApparentTypeOfIntersectionType(_ t: Type, _ thisArgument: Type) -> Type {
        if t == thisArgument {
            let d = t
            if d.intersectionApparentType.isNone {
                d.intersectionApparentType = getTypeWithThisArgument(t, thisArgument, true)
            }
            return d.intersectionApparentType
        }
        let key = CachedTypeKey(kind: .apparentType, typeId: thisArgument.id)
        var result = cachedTypes[key]
        if result.isNone {
            result = getTypeWithThisArgument(t, thisArgument, true)
            cachedTypes[key] = result
        }
        return result
    }

    /**
     * Return the reduced form of the given type. For a union type, it is a union of the normalized constituent types.
     * For an intersection of types containing one or more mututally exclusive discriminant properties, it is 'never'.
     * For all other types, it is simply the type itself. Discriminant properties are considered mutually exclusive when
     * no constituent property has type 'never', but the intersection of the constituent property types is 'never'.
     */
    func getReducedType(_ t: Type) -> Type {
        // Only unions and intersections can reduce. Checking this here keeps the common case
        // cheap enough to inline.
        if !t.flags.has(.union | .intersection) {
            return t
        }
        return getReducedTypeWorker(t)
    }

    func getReducedTypeWorker(_ t: Type) -> Type {
        if t.flags.has(.union) {
            if t.objectFlags.has(.containsIntersections) {
                if case let reducedType = t.reducedType, reducedType.exists {
                    return reducedType
                }
                let reducedType = getReducedUnionType(t)
                t.reducedType = reducedType
                return reducedType
            }
        } else if t.flags.has(.intersection) {
            if !t.objectFlags.has(.isNeverIntersectionComputed) {
                t.objectFlags |= .isNeverIntersectionComputed
                if !isMappingOfSameObjectType(t.types) && somePropertyReducesToNever(t) {
                    t.objectFlags |= .isNeverIntersection
                }
            }
            if t.objectFlags.has(.isNeverIntersection) {
                return neverType
            }
        }
        return t
    }

    func isMappingOfSameObjectType(_ types: Slice<Type>) -> Bool {
        if !types.isEmpty && types[0].objectFlags.has(.mapped) {
            if case let firstType = getModifiersTypeFromMappedType(types[0]), firstType.flags.has(.object) {
                for t in types.dropFirst(1) {
                    if !t.objectFlags.has(.mapped) || getModifiersTypeFromMappedType(t) != firstType {
                        return false
                    }
                }
                return true
            }
        }
        return false
    }

    /// Whether a property that several parts of an intersection have can never have a value.
    func somePropertyReducesToNever(_ t: Type) -> Bool {
        withPropertyCounter { counter in
            for part in t.types {
                for property in getLayoutPropertiesOfType(part) { counter.add(property.name) }
            }
            // In the order they were found, so that combined properties are always made in the same order.
            for index in 0..<counter.count where counter.count(at: index) > 1 {
                let property = getPropertyOfUnionOrIntersectionType(t, counter.name(at: index), true)
                if property.exists && isNeverReducedProperty(property) { return true }
            }
            return false
        }
    }

    func getReducedUnionType(_ unionType: Type) -> Type {
        let reducedTypes = unionType.types.sameMapped(getReducedType)
        if same(reducedTypes, unionType.types) {
            return unionType
        }
        let reduced = getUnionType(reducedTypes)
        if reduced.flags.has(.union) {
            reduced.reducedType = reduced
        }
        return reduced
    }

    func isNeverReducedProperty(_ prop: Symbol) -> Bool {
        return isDiscriminantWithNeverType(prop) || isConflictingPrivateProperty(prop)
    }

    func getReducedApparentType(_ t: Type) -> Type {
        // Since getApparentType may return a non-reduced union or intersection type, we need to perform
        // type reduction both before and after obtaining the apparent type. For example, given a type parameter
        // 'T extends A | B', the type 'T & X' becomes 'A & X | B & X' after obtaining the apparent type, and
        // that type may need further reduction to remove empty intersections.
        if t.flags.has(.object) && !t.objectFlags.has(.mapped) {
            // Neither reduces nor has a different apparent type.
            return t
        }
        return getReducedType(getApparentType(getReducedType(t)))
    }

    func elaborateNeverIntersection(_ chain: Diagnostic!, _ node: Node, _ t: Type) -> Diagnostic! {
        if t.flags.has(.intersection) && t.objectFlags.has(.isNeverIntersection) {
            let neverProp = getPropertiesOfUnionOrIntersectionType(t).find(isDiscriminantWithNeverType)
            if neverProp.exists {
                return newDiagnosticChainForNode(chain, node, .the_intersection_0_was_reduced_to_never_because_property_1_has_conflicting_types_in_some_constituents, [.string(typeToStringEx(t, .none, .noTypeReduction)), .string(symbolToString(neverProp))])
            }
            let privateProp = getPropertiesOfUnionOrIntersectionType(t).find(isConflictingPrivateProperty)
            if privateProp.exists {
                return newDiagnosticChainForNode(chain, node, .the_intersection_0_was_reduced_to_never_because_property_1_exists_in_multiple_constituents_and_is_private_in_some, [.string(typeToStringEx(t, .none, .noTypeReduction)), .string(symbolToString(privateProp))])
            }
        }
        return chain
    }

    func isDiscriminantWithNeverType(_ prop: Symbol) -> Bool {
        // Return true for a synthetic non-optional property with non-uniform types, where at least one is
        // a literal type and none is never, that reduces to never.
        return !prop.flags.has(.optional) && prop.checkFlags & (.nonUniformAndLiteral | .hasNeverType) == .nonUniformAndLiteral && getTypeOfSymbol(prop).flags.has(.never)
    }

    func getTypeArguments(_ t: Type) -> Slice<Type> {
        let d = t
        if d.typeArguments.isNone {
            let n = d.target
            if !pushTypeResolution(Entity(t), .resolvedTypeArguments) {
                return Slice<Type>.of(errorType).repeated(n.typeParameters.count)
            }
            var typeArguments: Slice<Type> = .none
            let node = t.node
            if node.exists {
                switch node.kind {
                case .typeReference:
                    typeArguments = n.outerTypeParameters.appending(contentsOf: getEffectiveTypeArguments(node, n.localTypeParameters))
                case .arrayType:
                    typeArguments = .of(getTypeFromTypeNode(node.asArrayTypeNode.elementType))
                case .tupleType:
                    typeArguments = node.elements.nodes.mapped(getTypeFromTypeNode)
                default:
                    fatalError("Unhandled case in getTypeArguments")
                }
            }
            if popTypeResolution() {
                if d.typeArguments.isNone {
                    d.typeArguments = instantiateTypes(typeArguments, d.mapper)
                }
            } else {
                if d.typeArguments.isNone {
                    d.typeArguments = Slice<Type>.of(errorType).repeated(n.typeParameters.count)
                }
                let errorNode = node.exists ? node : currentNode
                if d.target.symbol.exists {
                    error(errorNode, .type_arguments_for_0_circularly_reference_themselves, [.string(symbolToString(d.target.symbol))])
                } else {
                    error(errorNode, .tuple_type_arguments_circularly_reference_themselves)
                }
            }
        }
        return d.typeArguments
    }

    func getEffectiveTypeArguments(_ node: Node, _ typeParameters: Slice<Type>) -> Slice<Type> {
        return fillMissingTypeArguments(node.typeArguments.nodes.mapped(getTypeFromTypeNode), typeParameters, getMinTypeArgumentCount(typeParameters), node.isInJavaScriptFile)
    }

    // Gets the minimum number of type arguments needed to satisfy all non-optional type parameters.
    func getMinTypeArgumentCount(_ typeParameters: Slice<Type>) -> Int {
        var minTypeArgumentCount = 0
        for (i, typeParameter) in typeParameters.enumerated() {
            if !hasTypeParameterDefault(typeParameter) {
                minTypeArgumentCount = i + 1
            }
        }
        return minTypeArgumentCount
    }

    func hasTypeParameterDefault(_ t: Type) -> Bool {
        return t.symbol.exists && t.symbol.declarationList.some({ d in d.kind == .typeParameter && d.asTypeParameterDeclaration.defaultType.exists })
    }

    func fillMissingTypeArguments(_ typeArguments: Slice<Type>, _ typeParameters: Slice<Type>, _ minTypeArgumentCount: Int, _ isJavaScriptImplicitAny: Bool) -> Slice<Type> {
        let numTypeParameters = typeParameters.count
        if numTypeParameters == 0 {
            return .none
        }
        let numTypeArguments = typeArguments.count
        if isJavaScriptImplicitAny || numTypeArguments < numTypeParameters {
            let result = Slice<Type>(zeros: numTypeParameters)
            result.copy(from: typeArguments)
            // Map invalid forward references in default types to the error type
            for i in numTypeArguments..<max(numTypeArguments, numTypeParameters) {
                result[i] = errorType
            }
            let baseDefaultType = getDefaultTypeArgumentType(isJavaScriptImplicitAny)
            for i in numTypeArguments..<max(numTypeArguments, numTypeParameters) {
                var defaultType = getDefaultFromTypeParameter(typeParameters[i])
                if isJavaScriptImplicitAny && defaultType.exists && (isTypeIdenticalTo(defaultType, unknownType) || isTypeIdenticalTo(defaultType, emptyObjectType)) {
                    defaultType = anyType
                }
                if defaultType.exists {
                    result[i] = instantiateType(defaultType, newTypeMapper(typeParameters, result))
                } else {
                    result[i] = baseDefaultType
                }
            }
            return result
        }
        return typeArguments
    }

    func getDefaultTypeArgumentType(_ isInJavaScriptFile: Bool) -> Type {
        if isInJavaScriptFile {
            return anyType
        }
        return unknownType
    }

    // Gets the default type for a type parameter. If the type parameter is the result of an instantiation,
    // this gets the instantiated default type of its target. If the type parameter has no default type or
    // the default is circular, `undefined` is returned.
    func getDefaultFromTypeParameter(_ t: Type) -> Type {
        if !t.flags.has(.typeParameter) {
            return .none
        }
        let defaultType = getResolvedTypeParameterDefault(t)
        if defaultType != noConstraintType && defaultType != circularConstraintType {
            return defaultType
        }
        return .none
    }

    func getResolvedTypeParameterDefault(_ t: Type) -> Type {
        let d = t
        if d.defaultType.isNone {
            if d.target.exists {
                let targetDefault = getResolvedTypeParameterDefault(d.target)
                if targetDefault.exists {
                    d.defaultType = instantiateType(targetDefault, d.mapper)
                } else {
                    d.defaultType = noConstraintType
                }
            } else {
                // To block recursion, set the initial value to the resolvingDefaultType.
                d.defaultType = resolvingDefaultType
                var defaultType = noConstraintType
                if t.symbol.exists {
                    let defaultDeclaration = t.symbol.declarationList.firstNonNil({ (decl: Node) -> Node in
                        if decl.kind == .typeParameter {
                            return decl.asTypeParameterDeclaration.defaultType
                        }
                        return .none
                    })
                    if defaultDeclaration.exists {
                        defaultType = getTypeFromTypeNode(defaultDeclaration)
                    }
                }
                if d.defaultType == resolvingDefaultType {
                    // If we have not been called recursively, set the correct default type.
                    d.defaultType = defaultType
                }
            }
        } else if d.defaultType == resolvingDefaultType {
            // If we are called recursively for this type parameter, mark the default as circular.
            d.defaultType = circularConstraintType
        }
        return d.defaultType
    }

    func getDefaultOrUnknownFromTypeParameter(_ t: Type) -> Type {
        let result = getDefaultFromTypeParameter(t)
        return result.exists ? result : unknownType
    }

    func getNamedMembers(_ members: SymbolTable) -> Slice<Symbol> {
        if members.count == 0 {
            return .none
        }
        var result = Slice<Symbol>(capacity: members.count)
        for (id, symbol) in members {
            if isNamedMember(symbol, id) {
                result.append(symbol)
            }
        }
        sortSymbols(result)
        return result
    }

    func isNamedMember(_ symbol: Symbol, _ id: Text) -> Bool {
        return !isReservedMemberName(id) && symbolIsValue(symbol)
    }

    func symbolIsValue(_ symbol: Symbol) -> Bool {
        return symbolIsValueEx(symbol, false)
    }

    func symbolIsValueEx(_ symbol: Symbol, _ includeTypeOnlyMembers: Bool) -> Bool {
        return symbol.flags.has(.value) || symbol.flags.has(.alias) && getSymbolFlagsEx(symbol, !includeTypeOnlyMembers, false).has(.value)
    }
}
