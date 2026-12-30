extension Checker {
    /**
     * Push an entry on the type resolution stack. If an entry with the given target and the given property name
     * is already on the stack, and no entries in between already have a type, then a circularity has occurred.
     * In this case, the result values of the existing entry and all entries pushed after it are changed to false,
     * and the value false is returned. Otherwise, the new entry is just pushed onto the stack, and true is returned.
     * In order to see if the same query has already been done before, the target object and the propertyName both
     * must match the one passed in.
     *
     * @param target The symbol, type, or signature whose type is being queried
     * @param propertyName The property name that should be used to query the target for its type
     */
    func pushTypeResolution(_ target: Entity, _ propertyName: TypeSystemPropertyName) -> Bool {
        let resolutionCycleStartIndex = findResolutionCycleStartIndex(target, propertyName)
        if resolutionCycleStartIndex >= 0 {
            // A cycle was found
            circularityCount += 1
            var i = resolutionCycleStartIndex
            while i < typeResolutions.count {
                typeResolutions[i].result = false
                i += 1
            }
            return false
        }
        typeResolutions.append(TypeResolution(target: target, propertyName: propertyName, result: true))
        return true
    }

    /**
     * Pop an entry from the type resolution stack and return its associated result value. The result value will
     * be true if no circularities were detected, or false if a circularity was found.
     */
    func popTypeResolution() -> Bool {
        let lastIndex = typeResolutions.count - 1
        let result = typeResolutions[lastIndex].result
        typeResolutions.removeLast()
        return result
    }

    func findResolutionCycleStartIndex(_ target: Entity, _ propertyName: TypeSystemPropertyName) -> Int {
        var i = typeResolutions.count - 1
        while i >= resolutionStart {
            let resolution = typeResolutions[i]
            if typeResolutionHasProperty(resolution) {
                return -1
            }
            if resolution.target == target && resolution.propertyName == propertyName {
                return i
            }
            i -= 1
        }
        return -1
    }

    func typeResolutionHasProperty(_ r: TypeResolution) -> Bool {
        switch r.propertyName {
        case .type:
            return valueSymbolLinks.get(r.target.symbol).resolvedType.exists
        case .declaredType:
            return typeAliasLinks.get(r.target.symbol).declaredType.exists
        case .resolvedTypeArguments:
            return r.target.type.typeArguments.exists
        case .resolvedBaseTypes:
            return r.target.type.baseTypesResolved
        case .resolvedBaseConstructorType:
            return r.target.type.baseConstructorType.exists
        case .resolvedReturnType:
            return r.target.signature.returnType.exists
        case .resolvedBaseConstraint:
            return r.target.type.baseConstraint.exists
        case .initializerIsUndefined:
            return nodeLinks.get(r.target.node).flags.has(.initializerIsUndefinedComputed)
        case .writeType:
            return valueSymbolLinks.get(r.target.symbol).writeType.exists
        case .aliasTarget:
            return aliasSymbolLinks.get(r.target.symbol).aliasTarget.exists
        default:
            break
        }
        fatalError("Unhandled case in typeResolutionHasProperty")
    }

    @discardableResult
    func reportCircularityError(_ symbol: Symbol) -> Type {
        let declaration = symbol.valueDeclaration
        // Check if variable has type annotation that circularly references the variable itself
        if declaration.exists {
            if declaration.type.exists {
                error(symbol.valueDeclaration, .x_0_is_referenced_directly_or_indirectly_in_its_own_type_annotation, [.string(symbolToString(symbol))])
                return errorType
            }
            // Check if variable has initializer that circularly references the variable itself
            if noImplicitAny && (!(declaration.kind == .parameter) || declaration.initializer.exists) {
                error(symbol.valueDeclaration, .x_0_implicitly_has_type_any_because_it_does_not_have_a_type_annotation_and_is_referenced_directly_or_indirectly_in_its_own_initializer, [.string(symbolToString(symbol))])
            }
        } else if symbol.flags.has(.alias) {
            let node = getDeclarationOfAliasSymbol(symbol)
            if node.exists {
                error(node, .circular_definition_of_import_alias_0, [.string(symbolToString(symbol))])
            }
        }
        // Circularities could also result from parameters in function expressions that end up
        // having themselves as contextual types following type argument inference. In those cases
        // we have already reported an implicit any error so we don't report anything here.
        return anyType
    }

    func getPropertiesOfType(_ t: Type) -> Slice<Symbol> {
        var t = t
        t = getReducedApparentType(t)
        if t.flags.has(.unionOrIntersection) {
            return getPropertiesOfUnionOrIntersectionType(t)
        }
        return getPropertiesOfObjectType(t)
    }

    func getPropertiesOfObjectType(_ t: Type) -> Slice<Symbol> {
        if t.flags.has(.object) {
            return properties(of: resolveStructuredTypeMembers(t))
        }
        return .none
    }

    // For classes and interfaces, the layout properties of the type are uninstantiated symbols from
    // the shared member layout. When operations only process the declaration, flags, and/or name
    // of members (and not their type), using the layout properties helps defer instantiation of
    // the members. For example, `keyof T` can be computed entirely from layout properties.
    func getLayoutPropertiesOfType(_ t: Type) -> Slice<Symbol> {
        var t = t
        t = getReducedApparentType(t)
        let lazy = getLazyStateOfType(t)
        if lazy.isNone {
            return getPropertiesOfType(t)
        }
        let layout = lazy.layout
        if layout.layoutProperties.isNone {
            layout.layoutProperties = layout.members.symbols
        }
        return layout.layoutProperties
    }

    func getPropertyCountOfType(_ t: Type) -> Int {
        var t = t
        t = getReducedApparentType(t)
        if case let lazy = getLazyStateOfType(t), lazy.exists {
            return lazy.layout.members.count
        }
        return getPropertiesOfType(t).count
    }

    func getLazyStateOfType(_ t: Type) -> LazyState {
        if t.flags.has(.object) {
            return resolveStructuredTypeMembers(t).lazyState
        }
        return .none
    }

    func getPropertiesOfUnionOrIntersectionType(_ t: Type) -> Slice<Symbol> {
        let d = t
        if d.resolvedProperties.isNone {
            var props = Slice<Symbol>.empty
            var types = d.types
            if t.flags.has(.union) {
                // Find the constituent type of the union with the fewest properties and no index signature. This type will be used
                // as the representative for checking properties of the union, as all properties must be present in all constituent types.
                var smallestType: Type = .none
                var smallestPropertyCount: Int = 0
                for current in d.types {
                    if getIndexInfosOfType(current).isEmpty {
                        if case let count = getPropertyCountOfType(current), smallestType.isNone || count < smallestPropertyCount {
                            smallestType = current
                            smallestPropertyCount = count
                            if count == 0 {
                                break
                            }
                        }
                    }
                }
                if smallestType.exists {
                    types = .of(smallestType)
                }
            }
            withPropertyCounter { checked in
                for current in types {
                    for prop in getPropertiesOfType(current) where checked.add(prop.name) {
                        let combinedProp = getPropertyOfUnionOrIntersectionType(t, prop.name, t.flags.has(.intersection))
                        if combinedProp.exists { props.push(combinedProp) }
                    }
                }
            }
            d.resolvedProperties = props.trimmed()
        }
        return d.resolvedProperties
    }

    func getPropertyOfType(_ t: Type, _ name: Text) -> Symbol {
        return getPropertyOfTypeEx(t, name, false, false)
    }

    /**
     * Return the symbol for the property with the given name in the given type. Creates synthetic union properties when
     * necessary, maps primitive types and type parameters are to their apparent types, and augments with properties from
     * Object and Function as appropriate.
     *
     * @param type a type to look up property from
     * @param name a name of property to look up in a given type
     */
    func getPropertyOfTypeEx(_ t: Type, _ name: Text, _ skipObjectFunctionPropertyAugment: Bool, _ includeTypeOnlyMembers: Bool) -> Symbol {
        var t = t
        t = getReducedApparentType(t)
        if t.flags.has(.object) {
            if !t.objectFlags.has(.membersResolved) && !resolvingObjectTypeStack.isEmpty {
                if case let symbol = getDeclaredPropertyOfResolvingType(t, name), symbol.exists {
                    return symbol
                }
            }
            let resolved = resolveStructuredTypeMembers(t)
            var symbol = member(name, of: resolved)
            if symbol.exists {
                if !includeTypeOnlyMembers && t.symbol.exists && t.symbol.flags.has(.valueModule) && moduleSymbolLinks.get(t.symbol).typeOnlyExportStarMap[name].exists {
                    // If this is the type of a module, `resolved.members.get(name)` might have effectively skipped over
                    // an `export type * from './foo'`, leaving `symbolIsValue` unable to see that the symbol is being
                    // viewed through a type-only export.
                    return .none
                }
                if symbolIsValueEx(symbol, includeTypeOnlyMembers) {
                    return symbol
                }
            }
            if skipObjectFunctionPropertyAugment {
                return .none
            }
            var functionType: Type = .none
            if t == anyFunctionType {
                functionType = globalFunctionType
            } else if !resolved.callSignatures.isEmpty {
                functionType = globalCallableFunctionType
            } else if !resolved.constructSignatures.isEmpty {
                functionType = globalNewableFunctionType
            }
            if functionType.exists {
                symbol = getPropertyOfObjectType(functionType, name)
                if symbol.exists {
                    return symbol
                }
            }
            return getPropertyOfObjectType(globalObjectType, name)
        } else if t.flags.has(.intersection) {
            let prop = getPropertyOfUnionOrIntersectionType(t, name, true)
            if prop.exists {
                return prop
            }
            if !skipObjectFunctionPropertyAugment {
                return getPropertyOfUnionOrIntersectionType(t, name, skipObjectFunctionPropertyAugment)
            }
            return .none
        } else if t.flags.has(.union) {
            return getPropertyOfUnionOrIntersectionType(t, name, skipObjectFunctionPropertyAugment)
        }
        return .none
    }

    // We allow accessing declared members of a class or interface while building its member layout. This
    // means that base classes of a class or interface can access members declared in the class or interface
    // during its resolution without causing a circularity error. Members resolved by this function are
    // eventually propagated into the resolved members of the class or interface.
    func getDeclaredPropertyOfResolvingType(_ t: Type, _ name: Text) -> Symbol {
        var i = resolvingObjectTypeStack.count - 1
        while i >= 0 {
            if resolvingObjectTypeStack[i].t == t {
                var resolved = resolvingObjectTypeStack[i].resolvedMembers[name]
                if resolved.isNone {
                    let symbol = resolveDeclaredMembers(TSwift.getTargetType(t)).declaredMembers[name]
                    if symbol.exists && isNamedMember(symbol, name) {
                        resolved = instantiateSymbol(symbol, resolvingObjectTypeStack[i].mapper)
                    } else {
                        for baseType in resolvingObjectTypeStack[i].baseTypes {
                            if case let symbol = getPropertyOfTypeEx(baseType, name, true, false), symbol.exists, !isStaticPrivateIdentifierProperty(symbol) {
                                resolved = symbol
                                break
                            }
                        }
                    }
                    if resolved.exists {
                        if resolvingObjectTypeStack[i].resolvedMembers.isNone {
                            resolvingObjectTypeStack[i].resolvedMembers = SymbolTable.make()
                        }
                        resolvingObjectTypeStack[i].resolvedMembers.set(name, resolved)
                    }
                }
                return resolved
            }
            i -= 1
        }
        return .none
    }

    // Return the type of the given property in the given type, or nil if no such property exists
    func getTypeOfPropertyOfType(_ t: Type, _ name: Text) -> Type {
        let prop = getPropertyOfType(t, name)
        if prop.exists {
            return getTypeOfSymbol(prop)
        }
        return .none
    }

    func getSignaturesOfType(_ t: Type, _ kind: SignatureKind) -> Slice<Signature> {
        return getSignaturesOfStructuredType(getReducedApparentType(t), kind)
    }

    func getSignaturesOfStructuredType(_ t: Type, _ kind: SignatureKind) -> Slice<Signature> {
        if !t.flags.has(.structuredType) || t.objectFlags.has(.mapped | .reverseMapped) {
            return .none
        }
        let resolved = resolveStructuredTypeMembers(t)
        return kind == .call ? resolved.callSignatures : resolved.constructSignatures
    }

    func getIndexInfosOfType(_ t: Type) -> Slice<IndexInfo> {
        return getIndexInfosOfStructuredType(getReducedApparentType(t))
    }

    func getIndexInfosOfStructuredType(_ t: Type) -> Slice<IndexInfo> {
        if t.flags.has(.structuredType) {
            return resolveStructuredTypeMembers(t).indexInfos
        }
        return .none
    }

    // Return the indexing info of the given kind in the given type. Creates synthetic union index types when necessary and
    // maps primitive types and type parameters are to their apparent types.
    func getIndexInfoOfType(_ t: Type, _ keyType: Type) -> IndexInfo {
        return TSwift.findIndexInfo(getIndexInfosOfType(t), keyType)
    }

    // Return the index type of the given kind in the given type. Creates synthetic union index types when necessary and
    // maps primitive types and type parameters are to their apparent types.
    func getIndexTypeOfType(_ t: Type, _ keyType: Type) -> Type {
        let info = getIndexInfoOfType(t, keyType)
        if info.exists {
            return info.valueType
        }
        return .none
    }

    func getIndexTypeOfTypeEx(_ t: Type, _ keyType: Type, _ defaultType: Type) -> Type {
        if case let result = getIndexTypeOfType(t, keyType), result.exists {
            return result
        }
        return defaultType
    }

    func getApplicableIndexInfo(_ t: Type, _ keyType: Type) -> IndexInfo {
        return findApplicableIndexInfo(getIndexInfosOfType(t), keyType)
    }

    func getApplicableIndexInfoForName(_ t: Type, _ name: Text) -> IndexInfo {
        let indexInfos = getIndexInfosOfType(t)
        // Most types have no index signatures, so avoid creating a literal type for the name.
        if indexInfos.isEmpty {
            return .none
        }
        if isLateBoundName(name) {
            return findApplicableIndexInfo(indexInfos, esSymbolType)
        }
        return findApplicableIndexInfo(indexInfos, getStringLiteralType(name))
    }

    func findApplicableIndexInfo(_ indexInfos: Slice<IndexInfo>, _ keyType: Type) -> IndexInfo {
        // Index signatures for type 'string' are considered only when no other index signatures apply.
        var stringIndexInfo: IndexInfo = .none
        var applicableInfo: IndexInfo = .none
        // Value types of all applicable index signatures, collected only when there is more than one.
        var applicableTypes: Slice<Type> = .none
        var isReadonly = true
        for info in indexInfos {
            if info.keyType == stringType {
                stringIndexInfo = info
            } else if isApplicableIndexType(keyType, info.keyType) {
                if applicableInfo.isNone {
                    applicableInfo = info
                } else {
                    if applicableTypes.isNone {
                        applicableTypes = Slice<Type>(capacity: indexInfos.count).appending(applicableInfo.valueType)
                    }
                    applicableTypes.append(info.valueType)
                }
                if !info.isReadonly {
                    isReadonly = false
                }
            }
        }
        if applicableInfo.isNone {
            if stringIndexInfo.exists && isApplicableIndexType(keyType, stringType) {
                return stringIndexInfo
            }
            return .none
        }
        if applicableTypes.isNone {
            return applicableInfo
        }
        // When more than one index signature is applicable we create a synthetic IndexInfo. Instead of computing
        // the intersected key type, we just use unknownType for the key type as nothing actually depends on the
        // keyType property of the returned IndexInfo.
        return newIndexInfo(unknownType, getIntersectionType(applicableTypes), isReadonly, .none, .none)
    }

    func isApplicableIndexType(_ source: Type, _ target: Type) -> Bool {
        // A 'string' index signature applies to types assignable to 'string' or 'number', and a 'number' index
        // signature applies to types assignable to 'number', `${number}` and numeric string literal types.
        return isTypeAssignableTo(source, target) || target == stringType && isTypeAssignableTo(source, numberType) || target == numberType && (source == numericStringType || source.flags.has(.stringLiteral) && TSwift.isNumericName(getStringLiteralValue(source)))
    }

    @discardableResult
    func resolveStructuredTypeMembers(_ t: Type) -> Type {
        if !t.objectFlags.has(.membersResolved) {
            if t.flags.has(.object) {
                if t.objectFlags.has(.classOrInterface | .reference) {
                    resolveObjectTypeMembers(t)
                } else if t.objectFlags.has(.reverseMapped) {
                    resolveReverseMappedTypeMembers(t)
                } else if t.objectFlags.has(.anonymous) {
                    resolveAnonymousTypeMembers(t)
                } else if t.objectFlags.has(.mapped) {
                    resolveMappedTypeMembers(t)
                } else {
                    fatalError("Unhandled case in resolveStructuredTypeMembers")
                }
            } else if t.flags.has(.union) {
                resolveUnionTypeMembers(t)
            } else if t.flags.has(.intersection) {
                resolveIntersectionTypeMembers(t)
            } else {
                fatalError("Unhandled case in resolveStructuredTypeMembers")
            }
        }
        return t
    }

    func resolveObjectTypeMembers(_ t: Type) {
        var mapper: Mapper = .none
        var typeParameters: Slice<Type> = .none
        var typeArguments: Slice<Type> = .none
        var callSignatures: Slice<Signature> = .none
        var constructSignatures: Slice<Signature> = .none
        var indexInfos: Slice<IndexInfo> = .none
        let source = getTargetType(t)
        if t.objectFlags.has(.reference) {
            typeParameters = source.allTypeParameters
            typeArguments = getTypeArguments(t)
            if typeArguments.count == typeParameters.count - 1 {
                typeArguments = typeArguments.concatenated(with: .of(t))
            }
        }
        let resolved = resolveDeclaredMembers(source)
        if typeParameters.elementsEqual(typeArguments) {
            callSignatures = resolved.declaredCallSignatures
            constructSignatures = resolved.declaredConstructSignatures
            indexInfos = resolved.declaredIndexInfos
        } else {
            mapper = newTypeMapper(typeParameters, typeArguments)
            callSignatures = instantiateSignatures(resolved.declaredCallSignatures, mapper)
            constructSignatures = instantiateSignatures(resolved.declaredConstructSignatures, mapper)
            indexInfos = instantiateIndexInfos(resolved.declaredIndexInfos, mapper)
        }
        let baseTypes = getBaseTypes(source)
        // Declared members are available while the base types are instantiated,
        // as their type arguments can refer back to this type.
        resolvingObjectTypeStack.append(ResolvingObjectType(t: t, mapper: mapper))
        var instantiatedBaseTypes = baseTypes
        let thisArgument = typeArguments.last
        if !baseTypes.isEmpty && thisArgument.exists {
            instantiatedBaseTypes = Slice<Type>(zeros: baseTypes.count)
            for (i, baseType) in baseTypes.enumerated() {
                instantiatedBaseTypes[i] = getTypeWithThisArgument(instantiateType(baseType, mapper), thisArgument, false)
            }
        }
        resolvingObjectTypeStack[resolvingObjectTypeStack.count - 1].baseTypes = instantiatedBaseTypes
        // Member layout must be computed before inherited signatures, which may circularly depend on it
        let layout = getMemberLayout(t, instantiatedBaseTypes)
        for instantiatedBaseType in instantiatedBaseTypes {
            callSignatures = callSignatures.concatenated(with: getSignaturesOfType(instantiatedBaseType, .call))
            constructSignatures = constructSignatures.concatenated(with: getSignaturesOfType(instantiatedBaseType, .construct))
            var inheritedIndexInfos: Slice<IndexInfo> = .none
            if instantiatedBaseType != anyType {
                inheritedIndexInfos = getIndexInfosOfType(instantiatedBaseType)
            } else {
                inheritedIndexInfos = .of(anyBaseTypeIndexInfo)
            }
            indexInfos = indexInfos.concatenated(with: inheritedIndexInfos.filtered({ info in TSwift.findIndexInfo(indexInfos, info.keyType).isNone }))
        }
        setStructuredTypeMembers(t, .none, callSignatures, constructSignatures, indexInfos)
        let lazyState = LazyState.make()
        lazyState.layout = layout
        lazyState.mapper = mapper
        lazyState.baseTypes = instantiatedBaseTypes
        t.lazy = lazyState
        propagateResolvedDeclaredMembers()
        resolvingObjectTypeStack.removeLast()
    }

    // Propagate members resolved by getDeclaredPropertyOfResolvingType
    func propagateResolvedDeclaredMembers() {
        let s = resolvingObjectTypeStack[resolvingObjectTypeStack.count - 1].t
        for (_, symbol) in resolvingObjectTypeStack[resolvingObjectTypeStack.count - 1].resolvedMembers {
            if case let index = s.lazy.layout.members.position(of: symbol.name), index >= 0 {
                if s.properties.isNone {
                    s.properties = Slice<Symbol>(zeros: s.lazy.layout.members.count)
                }
                s.properties[index] = symbol
            }
        }
        resolvingObjectTypeStack[resolvingObjectTypeStack.count - 1].resolvedMembers = .none
    }

    func getMemberLayout(_ t: Type, _ baseTypes: Slice<Type>) -> MemberLayout {
        if !t.objectFlags.has(.reference) {
            return createMemberLayout(t, baseTypes)
        }
        let source = getTargetType(t)
        let key = getMemberLayoutKey(source, baseTypes)
        var layout = memberLayoutCache[key]
        if layout.isNone {
            layout = createMemberLayout(source, baseTypes)
            if memberLayoutCache.isNone {
                memberLayoutCache = Map<TypeKey, MemberLayout>.make()
            }
            memberLayoutCache[key] = layout
        }
        return layout
    }

    func getMemberLayoutKey(_ t: Type, _ baseTypes: Slice<Type>) -> TypeKey {
        var b = TypeKey()
        b.add(t)
        // Late binding may add new declared members, so include the declared member count in the key
        b.add(t.declaredMembers.count)
        b.add(baseTypes.count)
        for baseType in baseTypes {
            if baseType.objectFlags.has(.reference) {
                resolveStructuredTypeMembers(baseType)
                b.add(UInt32(0x2b))
                b.add(baseType.lazy.layout.id)
            } else {
                b.add(UInt32(0x2d))
                b.add(baseType)
            }
        }
        return b
    }

    func createMemberLayout(_ t: Type, _ baseTypes: Slice<Type>) -> MemberLayout {
        var layoutMembers: SymbolTable = .none
        // Its room is used again for the next layout.
        var layoutBaseIndices = layoutBaseIndices
        self.layoutBaseIndices = .none
        // Those of the largest base type that is resolved already. Others mostly repeat them.
        let inheritedCount = baseTypes.reduce(0) { max($0, $1.objectFlags.has(.reference) ? $1.lazy.layout.members.count : 0) }
        func addMember(_ symbol: Symbol, _ baseIndex: Int) {
            if layoutMembers.isNone {
                layoutMembers = SymbolTable.make(room: t.declaredMembers.count + inheritedCount)
            }
            if layoutMembers.addIfAbsent(symbol.name, symbol) {
                layoutBaseIndices.append(baseIndex)
            }
        }
        // Add declared members
        for (id, symbol) in t.declaredMembers {
            if isNamedMember(symbol, id) {
                addMember(symbol, -1)
            }
        }
        // Add inherited members
        for (baseIndex, baseType) in baseTypes.enumerated() {
            if baseType.objectFlags.has(.reference | .classOrInterface) {
                resolveStructuredTypeMembers(baseType)
                for (_, symbol) in baseType.lazy.layout.members {
                    if !isStaticPrivateIdentifierProperty(symbol) {
                        addMember(symbol, baseIndex)
                    }
                }
            } else {
                for symbol in getPropertiesOfType(baseType) {
                    if !isStaticPrivateIdentifierProperty(symbol) {
                        addMember(symbol, baseIndex)
                    }
                }
            }
        }
        let layout = MemberLayout.make()
        layout.id = Int(memberLayoutCount)
        layout.members = layoutMembers
        layout.baseIndices = layoutBaseIndices.cloned()
        memberLayoutCount += 1
        self.layoutBaseIndices = layoutBaseIndices.emptied
        return layout
    }

    func getBaseTypes(_ t: Type) -> Slice<Type> {
        if !t.objectFlags.has(.classOrInterface | .tuple) {
            return .none
        }
        let data = t
        if !data.baseTypesResolved {
            if !pushTypeResolution(Entity(t), .resolvedBaseTypes) {
                return data.baseTypes
            }
            if t.objectFlags.has(.tuple) {
                data.baseTypes = .of(getTupleBaseType(t))
            } else if t.symbol.flags.has(.class | .interface) {
                if t.symbol.flags.has(.class) {
                    resolveBaseTypesOfClass(t)
                }
                if t.symbol.flags.has(.interface) {
                    resolveBaseTypesOfInterface(t)
                }
            } else {
                fatalError("Unhandled case in getBaseTypes")
            }
            if !popTypeResolution() && t.symbol.declarationList.exists {
                for declaration in t.symbol.declarationList {
                    if declaration.kind == .classDeclaration || declaration.kind == .interfaceDeclaration {
                        reportCircularBaseType(declaration, t)
                    }
                }
            }
            // In general, base type resolution always precedes member resolution. However, it is possible
            // for resolution of type parameter defaults to cause circularity errors, possibly leaving
            // members partially resolved. Here we ensure any such partial resolution is reset.
            // See https://github.com/microsoft/TypeScript/issues/16861 for an example.
            t.objectFlags &= ~.membersResolved
            data.baseTypesResolved = true
        }
        return data.baseTypes
    }

    func getTupleBaseType(_ t: Type) -> Type {
        let typeParameters = t.typeParameters
        let elementInfos = t.elementInfos
        let elementTypes = Slice<Type>(zeros: typeParameters.count)
        for (i, tp) in typeParameters.enumerated() {
            if elementInfos[i].flags.has(.variadic) {
                elementTypes[i] = getIndexedAccessType(tp, numberType)
            } else {
                elementTypes[i] = tp
            }
        }
        return createArrayTypeEx(getUnionType(elementTypes), t.isReadonlyTuple)
    }

    func resolveBaseTypesOfClass(_ t: Type) {
        let baseConstructorType = getApparentType(getBaseConstructorTypeOfClass(t))
        if !baseConstructorType.flags.has(.object | .intersection | .any) {
            return
        }
        let baseTypeNode = getBaseTypeNodeOfClass(t)
        var baseType: Type = .none
        var originalBaseType: Type = .none
        if baseConstructorType.symbol.exists {
            originalBaseType = getDeclaredTypeOfSymbol(baseConstructorType.symbol)
        }
        if baseConstructorType.symbol.exists && baseConstructorType.symbol.flags.has(.class) && areAllOuterTypeParametersApplied(originalBaseType) {
            // When base constructor type is a class with no captured type arguments we know that the constructors all have the same type parameters as the
            // class and all return the instance type of the class. There is no need for further checks and we can apply the
            // type arguments in the same manner as a type reference to get the same error reporting experience.
            baseType = getTypeFromClassOrInterfaceReference(baseTypeNode, baseConstructorType.symbol)
        } else if baseConstructorType.flags.has(.any) {
            baseType = baseConstructorType
        } else {
            // The class derives from a "class-like" constructor function, check that we have at least one construct signature
            // with a matching number of type parameters and use the return type of the first instantiated signature. Elsewhere
            // we check that all instantiated signatures return the same type.
            let constructors = getInstantiatedConstructorsForTypeArguments(baseConstructorType, baseTypeNode.typeArguments.nodes, baseTypeNode)
            if constructors.isEmpty {
                error(baseTypeNode.expression, .no_base_constructor_has_the_specified_number_of_type_arguments)
                return
            }
            baseType = getReturnTypeOfSignature(constructors[0])
        }
        if isErrorType(baseType) {
            return
        }
        let reducedBaseType = getReducedType(baseType)
        if !isValidBaseType(reducedBaseType) {
            let errorNode = baseTypeNode.expression
            var diagnostic: Diagnostic! = elaborateNeverIntersection(nil, errorNode, baseType)
            diagnostic = newDiagnosticChainForNode(diagnostic, errorNode, .base_constructor_return_type_0_is_not_an_object_type_or_intersection_of_object_types_with_statically_known_members, [.string(typeToString(reducedBaseType))])
            addDiagnostic(diagnostic)
            return
        }
        if t == reducedBaseType || hasBaseType(reducedBaseType, t) {
            error(t.symbol.valueDeclaration, .type_0_recursively_references_itself_as_a_base_type, [.string(typeToString(t))])
            return
        }
        t.baseTypes = .of(reducedBaseType)
    }

    func getInstantiatedConstructorsForTypeArguments(_ t: Type, _ typeArgumentNodes: Slice<Node>, _ location: Node) -> Slice<Signature> {
        let signatures = getConstructorsForTypeArguments(t, typeArgumentNodes, location)
        let typeArguments = typeArgumentNodes.mapped(getTypeFromTypeNode)
        return signatures.sameMapped({ (sig: Signature) -> Signature in
            if !sig.typeParameters.isEmpty {
                return getSignatureInstantiation(sig, typeArguments, location.isInJavaScriptFile, .none)
            }
            return sig
        })
    }

    func getConstructorsForTypeArguments(_ t: Type, _ typeArgumentNodes: Slice<Node>, _ location: Node) -> Slice<Signature> {
        let typeArgCount = typeArgumentNodes.count
        return getSignaturesOfType(t, .construct).filtered({ sig in typeArgCount >= getMinTypeArgumentCount(sig.typeParameters) && typeArgCount <= sig.typeParameters.count })
    }

    func getSignatureInstantiation(_ sig: Signature, _ typeArguments: Slice<Type>, _ isJavaScript: Bool, _ inferredTypeParameters: Slice<Type>) -> Signature {
        let instantiatedSignature = getSignatureInstantiationWithoutFillingInTypeArguments(sig, fillMissingTypeArguments(typeArguments, sig.typeParameters, getMinTypeArgumentCount(sig.typeParameters), isJavaScript))
        if !inferredTypeParameters.isEmpty {
            let returnSignature = getSingleCallOrConstructSignature(getReturnTypeOfSignature(instantiatedSignature))
            if returnSignature.exists {
                let newReturnSignature = cloneSignature(returnSignature)
                newReturnSignature.typeParameters = inferredTypeParameters
                let newReturnType = getOrCreateTypeFromSignature(newReturnSignature)
                newReturnType.mapper = instantiatedSignature.mapper
                let newInstantiatedSignature = cloneSignature(instantiatedSignature)
                newInstantiatedSignature.returnType = newReturnType
                return newInstantiatedSignature
            }
        }
        return instantiatedSignature
    }

    func cloneSignature(_ sig: Signature) -> Signature {
        let result = newSignature(sig.flags & .propagatingFlags, sig.declaration, sig.typeParameters, sig.thisParameter, sig.parameters, .none, .none, sig.minArgumentCount)
        result.target = sig.target
        result.mapper = sig.mapper
        result.composite = sig.composite
        return result
    }

    func getSignatureInstantiationWithoutFillingInTypeArguments(_ sig: Signature, _ typeArguments: Slice<Type>) -> Signature {
        let key = CachedSignatureKey(sig: sig, key: getTypeListKey(typeArguments))
        var instantiation = cachedSignatures[key]
        if instantiation.isNone {
            instantiation = createSignatureInstantiation(sig, typeArguments)
            cachedSignatures[key] = instantiation
        }
        return instantiation
    }

    func createSignatureInstantiation(_ sig: Signature, _ typeArguments: Slice<Type>) -> Signature {
        return instantiateSignatureEx(sig, createSignatureTypeMapper(sig, typeArguments), true)
    }

    func createSignatureTypeMapper(_ sig: Signature, _ typeArguments: Slice<Type>) -> Mapper {
        return newTypeMapper(getTypeParametersForMapper(sig), typeArguments)
    }

    func getTypeParametersForMapper(_ sig: Signature) -> Slice<Type> {
        return sig.typeParameters.sameMapped({ tp in instantiateType(tp, tp.mapper) })
    }

    // If type has a single call signature and no other members, return that signature. Otherwise, return nil.
    func getSingleCallSignature(_ t: Type) -> Signature {
        return getSingleSignature(t, .call, false)
    }

    func getSingleCallOrConstructSignature(_ t: Type) -> Signature {
        let callSig = getSingleSignature(t, .call, false)
        if callSig.exists {
            return callSig
        }
        return getSingleSignature(t, .construct, false)
    }

    func getSingleSignature(_ t: Type, _ kind: SignatureKind, _ allowMembers: Bool) -> Signature {
        if t.flags.has(.object) {
            let resolved = resolveStructuredTypeMembers(t)
            if allowMembers || !resolved.hasProperties && resolved.indexInfos.isEmpty {
                if kind == .call && resolved.callSignatures.count == 1 && resolved.constructSignatures.isEmpty {
                    return resolved.callSignatures[0]
                }
                if kind == .construct && resolved.constructSignatures.count == 1 && resolved.callSignatures.isEmpty {
                    return resolved.constructSignatures[0]
                }
            }
        }
        return .none
    }

    func getOrCreateTypeFromSignature(_ sig: Signature) -> Type {
        // There are two ways to declare a construct signature, one is by declaring a class constructor
        // using the constructor keyword, and the other is declaring a bare construct signature in an
        // object type literal or interface (using the new keyword). Each way of declaring a constructor
        // will result in a different declaration kind.
        if sig.isolatedType.isNone {
            var kind: Kind = .unknown
            if sig.declaration.exists {
                kind = sig.declaration.kind
            }
            // If declaration is undefined, it is likely to be the signature of the default constructor.
            let isConstructor = kind == .unknown || kind == .constructor || kind == .constructSignature || kind == .constructorType
            var symbol: Symbol = .none
            if sig.declaration.exists {
                symbol = sig.declaration.symbol
            }
            let t = newObjectType(.anonymous | .singleSignatureType, symbol)
            if isConstructor {
                setStructuredTypeMembers(t, .none, .none, .of(sig), .none)
            } else {
                setStructuredTypeMembers(t, .none, .of(sig), .none, .none)
            }
            sig.isolatedType = t
        }
        return sig.isolatedType
    }

    func getErasedSignature(_ signature: Signature) -> Signature {
        if signature.typeParameters.isEmpty {
            return signature
        }
        let key = CachedSignatureKey(sig: signature, key: signatureKeyErased)
        var erased = cachedSignatures[key]
        if erased.isNone {
            erased = instantiateSignatureEx(signature, newArrayToSingleTypeMapper(signature.typeParameters, anyType), true)
            cachedSignatures[key] = erased
        }
        return erased
    }

    func getCanonicalSignature(_ signature: Signature) -> Signature {
        if signature.typeParameters.isEmpty {
            return signature
        }
        let key = CachedSignatureKey(sig: signature, key: signatureKeyCanonical)
        var canonical = cachedSignatures[key]
        if canonical.isNone {
            canonical = createCanonicalSignature(signature)
            cachedSignatures[key] = canonical
        }
        return canonical
    }

    func createCanonicalSignature(_ signature: Signature) -> Signature {
        // Create an instantiation of the signature where each unconstrained type parameter is replaced with
        // its original. When a generic class or interface is instantiated, each generic method in the class or
        // interface is instantiated with a fresh set of cloned type parameters (which we need to handle scenarios
        // where different generations of the same type parameter are in scope). This leads to a lot of new type
        // identities, and potentially a lot of work comparing those identities, so here we create an instantiation
        // that uses the original type identities for all unconstrained type parameters.
        let typeArguments = signature.typeParameters.mapped({ (tp: Type) -> Type in
            if tp.target.exists && getConstraintOfTypeParameter(tp.target).isNone {
                return tp.target
            }
            return tp
        })
        return getSignatureInstantiation(signature, typeArguments, signature.declaration.isInJavaScriptFile, .none)
    }

    func getBaseSignature(_ signature: Signature) -> Signature {
        let typeParameters = signature.typeParameters
        if typeParameters.isEmpty {
            return signature
        }
        let key = CachedSignatureKey(sig: signature, key: signatureKeyBase)
        if case let cached = cachedSignatures[key], cached.exists {
            return cached
        }
        let baseConstraintMapper = newTypeMapper(typeParameters, typeParameters.mapped({ tp in getConstraintOfTypeParameter(tp).or(unknownType) }))
        var baseConstraints = typeParameters.mapped({ tp in instantiateType(tp, baseConstraintMapper) })
        // Run the immediate constraint mapper N-1 times so non-circular interdependent type parameters
        // resolve to their external dependencies without adding an extra expansion step for self-recursive constraints.
        for _ in 0..<max(0, typeParameters.count - 1) {
            baseConstraints = instantiateTypes(baseConstraints, baseConstraintMapper)
        }
        // and then apply a type eraser to remove any remaining circularly dependent type parameters
        baseConstraints = instantiateTypes(baseConstraints, newArrayToSingleTypeMapper(typeParameters, anyType))
        let result = instantiateSignatureEx(signature, newTypeMapper(typeParameters, baseConstraints), true)
        cachedSignatures[key] = result
        return result
    }

    // Instantiate a generic signature in the context of a non-generic signature (section 3.8.5 in TypeScript spec)
    func instantiateSignatureInContextOf(_ signature: Signature, _ contextualSignature: Signature, _ inferenceContext: InferenceContext, _ compareTypes: TypeComparer?) -> Signature {
        let context = newInferenceContext(getTypeParametersForMapper(signature), signature, .none, compareTypes)
        // We clone the inferenceContext to avoid fixing. For example, when the source signature is <T>(x: T) => T[] and
        // the contextual signature is (...args: A) => B, we want to infer the element type of A's constraint (say 'any')
        // for T but leave it possible to later infer '[any]' back to A.
        let restType = getEffectiveRestType(contextualSignature)
        var mapper: Mapper = .none
        if inferenceContext.exists {
            if restType.exists && restType.flags.has(.typeParameter) {
                mapper = inferenceContext.nonFixingMapper
            } else {
                mapper = inferenceContext.mapper
            }
        }
        var sourceSignature: Signature = .none
        if mapper.exists {
            sourceSignature = instantiateSignature(contextualSignature, mapper)
        } else {
            sourceSignature = contextualSignature
        }
        applyToParameterTypes(sourceSignature, signature, { (source: Type, target: Type) -> Void in
            // Type parameters from outer context referenced by source type are fixed by instantiation of the source type
            inferTypes(context.inferences, source, target, .none, false)
        })
        if inferenceContext.isNone {
            applyToReturnTypes(contextualSignature, signature, { (source: Type, target: Type) -> Void in
                inferTypes(context.inferences, source, target, .returnType, false)
            })
        }
        return getSignatureInstantiation(signature, getInferredTypes(context), contextualSignature.declaration.isInJavaScriptFile, .none)
    }

    func resolveBaseTypesOfInterface(_ t: Type) {
        let data = t
        for declaration in t.symbol.declarationList {
            if declaration.kind == .interfaceDeclaration {
                for node in getExtendsHeritageClauseElements(declaration) {
                    let baseType = getReducedType(getTypeFromTypeNode(node))
                    if !isErrorType(baseType) {
                        if isValidBaseType(baseType) {
                            if t != baseType && !hasBaseType(baseType, t) {
                                data.baseTypes.append(baseType)
                            } else {
                                reportCircularBaseType(declaration, t)
                            }
                        } else {
                            error(node, .an_interface_can_only_extend_an_object_type_or_intersection_of_object_types_with_statically_known_members)
                        }
                    }
                }
            }
        }
    }

    func areAllOuterTypeParametersApplied(_ t: Type) -> Bool {
        // An unapplied type parameter has its symbol still the same as the matching argument symbol.
        // Since parameters are applied outer-to-inner, only the last outer parameter needs to be checked.
        let outerTypeParameters = t.outerTypeParameters
        if !outerTypeParameters.isEmpty {
            let last = outerTypeParameters.count - 1
            let typeArguments = getTypeArguments(t)
            return outerTypeParameters[last].symbol != typeArguments[last].symbol
        }
        return true
    }

    func reportCircularBaseType(_ node: Node, _ t: Type) {
        error(node, .type_0_recursively_references_itself_as_a_base_type, [.string(typeToStringEx(t, .none, .writeArrayAsGenericType))])
    }

    // A valid base type is `any`, an object type or intersection of object types.
    func isValidBaseType(_ t: Type) -> Bool {
        if t.flags.has(.typeParameter) {
            let constraint = getBaseConstraintOfType(t)
            if constraint.exists {
                return isValidBaseType(constraint)
            }
        }
        // TODO: Given that we allow type parameters here now, is this `!isGenericMappedType(type)` check really needed?
        // There's no reason a `T` should be allowed while a `Readonly<T>` should not.
        return t.flags.has(.object | .nonPrimitive | .any) && !isGenericMappedType(t) || t.flags.has(.intersection) && t.types.every(isValidBaseType)
    }

    // TODO: GH#18217 If `checkBase` is undefined, we should not call this because this will always return false.
    func hasBaseType(_ t: Type, _ checkBase: Type) -> Bool {
        // Paths through base types only branch at types with several base types and at
        // intersections. Searching each of those once keeps shared base types from making
        // the search exponential, and single inheritance allocates nothing.
        var visited: HandleSet<Type> = .none
        func check(_ t: Type) -> Bool {
            if t.objectFlags.has(.classOrInterface | .reference) {
                let target = TSwift.getTargetType(t)
                if target == checkBase {
                    return true
                }
                let baseTypes = getBaseTypes(target)
                return (baseTypes.count < 2 || visited.insert(target)) && baseTypes.some(check)
            }
            if t.flags.has(.intersection) {
                return visited.insert(t) && t.types.some(check)
            }
            return false
        }
        return check(t)
    }

    func getTypeWithThisArgument(_ t: Type, _ thisArgument: Type, _ needApparentType: Bool) -> Type {
        var thisArgument = thisArgument
        if t.objectFlags.has(.reference) {
            let target = t.target
            let typeArguments = getTypeArguments(t)
            if target.typeParameters.count == typeArguments.count {
                if thisArgument.isNone {
                    thisArgument = target.thisType
                }
                return createTypeReference(target, fresh: typeArguments.adding(thisArgument))
            }
            return t
        } else if t.flags.has(.intersection) {
            let types = t.types
            let newTypes = types.sameMapped({ t in getTypeWithThisArgument(t, thisArgument, needApparentType) })
            if same(newTypes, types) {
                return t
            }
            return getIntersectionType(newTypes)
        }
        if needApparentType {
            return getApparentType(t)
        }
        return t
    }

    func addInheritedMembers(_ symbols: SymbolTable, _ baseSymbols: Slice<Symbol>) -> SymbolTable {
        var symbols = symbols
        for base in baseSymbols {
            if isInheritedMember(symbols, base) {
                if symbols.isNone {
                    symbols = SymbolTable.make()
                }
                symbols.set(base.name, base)
            }
        }
        return symbols
    }

    func resolveDeclaredMembers(_ t: Type) -> Type {
        let d = t
        if !d.declaredMembersResolved {
            let members = getMembersOfSymbol(t.symbol)
            d.declaredMembersResolved = true
            d.declaredMembers = members
            d.declaredCallSignatures = getSignaturesOfSymbol(d.declaredMembers[SymbolName.call])
            d.declaredConstructSignatures = getSignaturesOfSymbol(d.declaredMembers[SymbolName.new])
            d.declaredIndexInfos = getIndexInfosOfSymbol(t.symbol)
        }
        return d
    }

    func getIndexInfosOfSymbol(_ symbol: Symbol) -> Slice<IndexInfo> {
        let indexSymbol = getIndexSymbol(symbol)
        if indexSymbol.exists {
            return getIndexInfosOfIndexSymbol(indexSymbol, getMembersOfSymbol(symbol).symbols)
        }
        return .none
    }

    // note intentional similarities to index signature building in `checkObjectLiteral` for parity
    func getIndexInfosOfIndexSymbol(_ indexSymbol: Symbol, _ siblingSymbols: Slice<Symbol>) -> Slice<IndexInfo> {
        var indexInfos: Slice<IndexInfo> = .none
        var hasComputedStringProperty = false
        var hasComputedNumberProperty = false
        var hasComputedSymbolProperty = false
        var readonlyComputedStringProperty = true
        var readonlyComputedNumberProperty = true
        var readonlyComputedSymbolProperty = true
        var propertySymbols: Slice<Symbol> = .none
        for declaration in indexSymbol.declarationList {
            if declaration.kind == .indexSignature {
                let parameters = declaration.parameters.nodes
                let returnTypeNode = declaration.type
                if parameters.count == 1 {
                    let typeNode = parameters[0].type
                    if typeNode.exists {
                        var valueType = anyType
                        if returnTypeNode.exists {
                            valueType = getTypeFromTypeNode(returnTypeNode)
                        }
                        forEachType(getTypeFromTypeNode(typeNode), { (keyType: Type) -> Void in
                            if isValidIndexKeyType(keyType) && TSwift.findIndexInfo(indexInfos, keyType).isNone {
                                let indexInfo = newIndexInfo(keyType, valueType, hasModifier(declaration, .readonly), declaration, .none)
                                indexInfos.append(indexInfo)
                            }
                        })
                    }
                }
            } else if hasLateBindableIndexSignature(declaration) {
                var declName: Node = .none
                if declaration.kind == .binaryExpression {
                    declName = declaration.asBinaryExpression.left
                } else {
                    declName = declaration.name
                }
                var keyType: Type = .none
                if declName.kind == .elementAccessExpression {
                    keyType = checkExpressionCached(declName.asElementAccessExpression.argumentExpression)
                } else {
                    keyType = checkComputedPropertyName(declName)
                }
                if TSwift.findIndexInfo(indexInfos, keyType).exists {
                    continue
                    // Explicit index for key type takes priority
                }
                if isTypeAssignableTo(keyType, stringNumberSymbolType) {
                    if isTypeAssignableTo(keyType, numberType) {
                        hasComputedNumberProperty = true
                        if !hasReadonlyModifier(declaration) {
                            readonlyComputedNumberProperty = false
                        }
                    } else if isTypeAssignableTo(keyType, esSymbolType) {
                        hasComputedSymbolProperty = true
                        if !hasReadonlyModifier(declaration) {
                            readonlyComputedSymbolProperty = false
                        }
                    } else {
                        hasComputedStringProperty = true
                        if !hasReadonlyModifier(declaration) {
                            readonlyComputedStringProperty = false
                        }
                    }
                    propertySymbols.append(declaration.symbol)
                }
            }
        }
        if hasComputedStringProperty || hasComputedNumberProperty || hasComputedSymbolProperty {
            for sym in siblingSymbols {
                if sym != indexSymbol {
                    propertySymbols.append(sym)
                }
            }
            // aggregate similar index infos implied to be the same key to the same combined index info
            if hasComputedStringProperty && TSwift.findIndexInfo(indexInfos, stringType).isNone {
                indexInfos.append(getObjectLiteralIndexInfo(readonlyComputedStringProperty, propertySymbols, stringType))
            }
            if hasComputedNumberProperty && TSwift.findIndexInfo(indexInfos, numberType).isNone {
                indexInfos.append(getObjectLiteralIndexInfo(readonlyComputedNumberProperty, propertySymbols, numberType))
            }
            if hasComputedSymbolProperty && TSwift.findIndexInfo(indexInfos, esSymbolType).isNone {
                indexInfos.append(getObjectLiteralIndexInfo(readonlyComputedSymbolProperty, propertySymbols, esSymbolType))
            }
        }
        return indexInfos
    }

    // NOTE: currently does not make pattern literal indexers, eg `${number}px`
    func getObjectLiteralIndexInfo(_ isReadonly: Bool, _ properties: Slice<Symbol>, _ keyType: Type) -> IndexInfo {
        var propTypes: Slice<Type> = .none
        var components: Slice<Node> = .none
        for prop in properties {
            if keyType == stringType && !isSymbolWithSymbolName(prop) || keyType == numberType && isSymbolWithNumericName(prop) || keyType == esSymbolType && isSymbolWithSymbolName(prop) {
                propTypes.append(getTypeOfSymbol(prop))
                if isSymbolWithComputedName(prop) {
                    components.append(prop.declarationList[0])
                }
            }
        }
        var unionType = undefinedType
        if !propTypes.isEmpty {
            unionType = getUnionTypeEx(propTypes, .subtype, .none, .none)
        }
        return newIndexInfo(keyType, unionType, isReadonly, .none, components)
    }

    func isSymbolWithSymbolName(_ symbol: Symbol) -> Bool {
        if isKnownSymbol(symbol) {
            return true
        }
        if !symbol.declarationList.isEmpty {
            let name = symbol.declarationList[0].name
            return name.exists && name.kind == .computedPropertyName && isTypeAssignableToKind(checkComputedPropertyName(name), .esSymbol)
        }
        return false
    }

    func isSymbolWithNumericName(_ symbol: Symbol) -> Bool {
        if TSwift.isNumericName(symbol.name) {
            return true
        }
        if !symbol.declarationList.isEmpty {
            let name = symbol.declarationList[0].name
            return name.exists && isNumericName(name)
        }
        return false
    }

    func isSymbolWithComputedName(_ symbol: Symbol) -> Bool {
        if !symbol.declarationList.isEmpty {
            let name = symbol.declarationList[0].name
            return name.exists && name.kind == .computedPropertyName
        }
        return false
    }

    func isNumericName(_ name: Node) -> Bool {
        switch name.kind {
        case .computedPropertyName:
            return isNumericComputedName(name)
        case .identifier, .numericLiteral, .stringLiteral:
            return TSwift.isNumericName(name.text)
        default:
            break
        }
        return false
    }

    func isNumericComputedName(_ name: Node) -> Bool {
        // It seems odd to consider an expression of type Any to result in a numeric name,
        // but this behavior is consistent with checkIndexedAccess
        return isTypeAssignableToKind(checkComputedPropertyName(name), .numberLike)
    }

    func isValidIndexKeyType(_ t: Type) -> Bool {
        return t.flags.has(.string | .number | .esSymbol) || isPatternLiteralType(t) || t.flags.has(.intersection) && !isGenericType(t) && t.types.some(isValidIndexKeyType)
    }

    func findIndexInfo(_ indexInfos: Slice<IndexInfo>, _ keyType: Type) -> IndexInfo {
        for info in indexInfos {
            if info.keyType == keyType {
                return info
            }
        }
        return .none
    }

    func getIndexSymbol(_ symbol: Symbol) -> Symbol {
        return getMembersOfSymbol(symbol)[SymbolName.index]
    }

    func getSignaturesOfSymbol(_ symbol: Symbol) -> Slice<Signature> {
        if symbol.isNone {
            return .none
        }
        var result: Slice<Signature> = .none
        for (i, decl) in symbol.declarationList.enumerated() {
            if !decl.isFunctionLike {
                continue
            }
            // Don't include signature if node is the implementation of an overloaded function. A node is considered
            // an implementation node if it has a body and the previous node is of the same kind and immediately
            // precedes the implementation node (i.e. has the same parent and ends where the implementation starts).
            if i > 0 && decl.body.exists {
                let previous = symbol.declarationList[i - 1]
                if decl.parent == previous.parent && decl.kind == previous.kind && (decl.pos == previous.end || previous.flags.has(.reparsed)) {
                    continue
                }
            }
            // If this is a function or method declaration, get the signature from the @type tag for the sake of optional parameters.
            // Exclude contextually-typed kinds because we already apply the @type tag to the context, plus applying it here to the initializer would suppress checks that the two are compatible.
            var sig = getSignatureOfFullSignatureType(decl)
            if sig.isNone {
                sig = getSignatureFromDeclaration(decl)
            }
            result.append(sig)
        }
        return result
    }
}
