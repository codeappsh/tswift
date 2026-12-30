extension Checker {
    func tryGetTypeFromTypeNode(_ node: Node) -> Type {
        let typeNode = node.type
        if typeNode.exists {
            return getTypeFromTypeNode(typeNode)
        }
        return .none
    }

    @discardableResult
    func getTypeFromTypeNode(_ node: Node) -> Type {
        return getConditionalFlowTypeOfType(getTypeFromTypeNodeWorker(node), node)
    }

    func getTypeFromTypeNodeWorker(_ node: Node) -> Type {
        switch node.kind {
        case .anyKeyword, .jsDocAllType:
            return anyType
        case .jsDocNonNullableType:
            return getTypeFromTypeNode(node.type)
        case .jsDocNullableType:
            let t = getTypeFromTypeNode(node.type)
            if strictNullChecks {
                return getNullableType(t, .null)
            } else {
                return t
            }
        case .jsDocVariadicType:
            return createArrayType(getTypeFromTypeNode(node.asJSDocVariadicType.type))
        case .jsDocOptionalType:
            return addOptionality(getTypeFromTypeNode(node.type))
        case .unknownKeyword:
            return unknownType
        case .stringKeyword:
            return stringType
        case .numberKeyword:
            return numberType
        case .bigIntKeyword:
            return bigintType
        case .booleanKeyword:
            return booleanType
        case .symbolKeyword:
            return esSymbolType
        case .voidKeyword:
            return voidType
        case .undefinedKeyword:
            return undefinedType
        case .nullKeyword:
            return nullType
        case .neverKeyword:
            return neverType
        case .objectKeyword:
            return nonPrimitiveType
        case .intrinsicKeyword:
            return intrinsicMarkerType
        case .thisType, .thisKeyword:
            return getTypeFromThisTypeNode(node)
        case .literalType:
            return getTypeFromLiteralTypeNode(node)
        case .typeReference, .expressionWithTypeArguments:
            return getTypeFromTypeReference(node)
        case .typePredicate:
            if node.asTypePredicateNode.assertsModifier.exists {
                return voidType
            }
            return booleanType
        case .typeQuery:
            return getTypeFromTypeQueryNode(node)
        case .arrayType, .tupleType:
            return getTypeFromArrayOrTupleTypeNode(node)
        case .optionalType:
            return getTypeFromOptionalTypeNode(node)
        case .unionType:
            return getTypeFromUnionTypeNode(node)
        case .intersectionType:
            return getTypeFromIntersectionTypeNode(node)
        case .namedTupleMember:
            return getTypeFromNamedTupleTypeNode(node)
        case .parenthesizedType:
            return getTypeFromTypeNode(node.type)
        case .restType:
            return getTypeFromRestTypeNode(node)
        case .functionType, .constructorType, .typeLiteral:
            return getTypeFromTypeLiteralOrFunctionOrConstructorTypeNode(node)
        case .typeOperator:
            return getTypeFromTypeOperatorNode(node)
        case .indexedAccessType:
            return getTypeFromIndexedAccessTypeNode(node)
        case .templateLiteralType:
            return getTypeFromTemplateTypeNode(node)
        case .mappedType:
            return getTypeFromMappedTypeNode(node)
        case .conditionalType:
            return getTypeFromConditionalTypeNode(node)
        case .inferType:
            return getTypeFromInferTypeNode(node)
        case .importType:
            return getTypeFromImportTypeNode(node)
        case .identifier, .qualifiedName, .propertyAccessExpression:
            // These aren't valid TypeNodes, but we treat them as such because `IsPartOfTypeNode` returns `true` for them
            // when they name a type. Callers should first ensure the node is a type expression by calling `IsPartOfTypeNode`.
            let symbol = getSymbolAtLocation(node, false)
            if symbol.exists {
                return getDeclaredTypeOfSymbol(symbol)
            }
            return errorType
        default:
            return errorType
        }
    }

    @discardableResult
    func getTypeFromThisTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            links.resolvedType = getThisType(node)
        }
        return links.resolvedType
    }

    func getThisType(_ node: Node) -> Type {
        let container = TSwift.getThisContainer(node, false, false)
        if container.exists {
            let parent = container.parent
            if parent.exists && (parent.isClassLike || parent.kind == .interfaceDeclaration) {
                if !isStatic(container) && (!(container.kind == .constructor) || isNodeDescendantOf(node, container.body)) {
                    return getDeclaredTypeOfClassOrInterface(getSymbolOfDeclaration(parent)).thisType.or(errorType)
                }
            }
        }
        error(node, .a_this_type_is_available_only_in_a_non_static_member_of_a_class_or_interface)
        return errorType
    }

    func getTypeFromLiteralTypeNode(_ node: Node) -> Type {
        if node.asLiteralTypeNode.literal.kind == .nullKeyword {
            return nullType
        }
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            links.resolvedType = getRegularTypeOfLiteralType(checkExpression(node.asLiteralTypeNode.literal))
        }
        return links.resolvedType
    }

    func getTypeFromTypeLiteralOrFunctionOrConstructorTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            // Deferred resolution of members is handled by resolveObjectTypeMembers
            let alias = getAliasForTypeNode(node)
            if case let sym = node.symbol, sym.isNone || getMembersOfSymbol(sym).count == 0 && alias.isNone {
                links.resolvedType = emptyTypeLiteralType
            } else {
                let t = newObjectType(.anonymous, node.symbol)
                t.alias = alias
                links.resolvedType = t
            }
        }
        return links.resolvedType
    }

    func getTypeFromIndexedAccessTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let objectType = getTypeFromTypeNode(node.asIndexedAccessTypeNode.objectType)
            let indexType = getTypeFromTypeNode(node.asIndexedAccessTypeNode.indexType)
            let potentialAlias = getAliasForTypeNode(node)
            links.resolvedType = getIndexedAccessTypeEx(objectType, indexType, .none, node, potentialAlias)
        }
        return links.resolvedType
    }

    func getTypeFromTypeOperatorNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let argType = node.type
            switch node.asTypeOperatorNode.operatorKind {
            case .keyOfKeyword:
                links.resolvedType = getIndexType(getTypeFromTypeNode(argType))
            case .uniqueKeyword:
                if argType.kind == .symbolKeyword {
                    links.resolvedType = getESSymbolLikeTypeForNode(walkUpParenthesizedTypes(node.parent))
                } else {
                    links.resolvedType = errorType
                }
            case .readonlyKeyword:
                links.resolvedType = getTypeFromTypeNode(argType)
            default:
                fatalError("Unhandled case in getTypeFromTypeOperatorNode")
            }
        }
        return links.resolvedType
    }

    func getESSymbolLikeTypeForNode(_ node: Node) -> Type {
        if isValidESSymbolDeclaration(node) {
            let symbol = getSymbolOfNode(node)
            if symbol.exists {
                var uniqueType = uniqueESSymbolTypes[symbol]
                if uniqueType.isNone {
                    var name = TextBuilder()
                    name.append(SymbolName.internalPrefix)
                    name.append("@")
                    name.append(symbol.name)
                    name.append("@\(symbol.raw)")
                    uniqueType = newUniqueESSymbolType(symbol, name.text)
                    uniqueESSymbolTypes[symbol] = uniqueType
                }
                return uniqueType
            }
        }
        return esSymbolType
    }

    func getTypeFromTypeReference(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            // Cache both the resolved symbol and the resolved type. The resolved symbol is needed when we check the
            // type reference in checkTypeReferenceNode.
            // handle LS queries on the `const` in `x as const` by resolving to the type of `x`
            if isConstTypeReference(node) && isAssertionExpression(node.parent) {
                links.resolvedType = checkExpressionCached(node.parent.expression)
            } else if case let t = getIntendedTypeFromJSDocTypeReference(node), t.exists {
                links.resolvedType = t
            } else {
                links.resolvedType = getDistributedTypeParameter(node, getTypeReferenceType(node, getSymbolFromTypeReference(node)))
            }
        }
        return links.resolvedType
    }

    func getDistributedTypeParameter(_ node: Node, _ t: Type) -> Type {
        if t.flags.has(.typeParameter) && !t.isDistributed && isInDistributiveContext(node, t.symbol) {
            // If node is contained in a distributive conditional type for the given type parameter,
            // return the distributed form of the type parameter.
            return getDistributedTypeFromTypeParameter(t)
        }
        return t
    }

    // Returns true if the node is, or is contained in, a distributive conditional type for the given type
    // parameter symbol, or for any type parameter when symbol is nil. Types declared in such a context may
    // reference distributed type parameters, so their identity instantiation isn't the declared type itself
    // (instantiation maps distributed type parameters back to their non-distributed form).
    func isInDistributiveContext(_ node: Node, _ symbol: Symbol) -> Bool {
        var n = node
        while n.exists && !isStatement(n) {
            if n.kind == .conditionalType {
                if case let checkTypeNode = n.asConditionalTypeNode.checkType, isSimpleIdentifierTypeReference(checkTypeNode) {
                    if case let s = getSymbolFromTypeReference(checkTypeNode), s.exists, s.flags.has(.typeParameter), symbol.isNone || s == symbol {
                        return true
                    }
                }
            }
            n = n.parent
        }
        return false
    }

    func getDistributedTypeFromTypeParameter(_ t: Type) -> Type {
        let tp = t
        if tp.distributedType.isNone {
            tp.distributedType = newTypeParameter(t.symbol)
            tp.distributedType.isDistributed = true
            tp.distributedType.constraint = t
        }
        return tp.distributedType
    }

    // Returns the given conditional type with references to the distributed form of its check type parameter
    // mapped back to the non-distributed form. This is the identity instantiation of the conditional type,
    // which is cached in the instantiation map of the conditional type's root.
    func getNonDistributedConditionalType(_ t: Type) -> Type {
        let checkType = t.checkType
        let typeParameter = getNonDistributedTypeParameter(checkType)
        if typeParameter == checkType {
            return t
        }
        let key = CachedTypeKey(kind: .nonDistributedConditionalType, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached
        }
        let result = instantiateType(t, newSimpleTypeMapper(typeParameter, typeParameter))
        assert(result.flags.has(.conditional))
        cachedTypes[key] = result
        return result
    }

    func getIntendedTypeFromJSDocTypeReference(_ node: Node) -> Type {
        if node.flags.has(.jsDoc) && node.kind == .typeReference && !isHeritageTypeReference(node) {
            let typeName = node.asTypeReferenceNode.typeName
            if typeName.kind == .identifier {
                let typeArgs = node.typeArguments.nodes
                switch typeName.text {
                case "String":
                    checkNoTypeArguments(node, .none)
                    return stringType
                case "Number":
                    checkNoTypeArguments(node, .none)
                    return numberType
                case "BigInt":
                    checkNoTypeArguments(node, .none)
                    return bigintType
                case "Boolean":
                    checkNoTypeArguments(node, .none)
                    return booleanType
                case "Void":
                    checkNoTypeArguments(node, .none)
                    return voidType
                case "Undefined":
                    checkNoTypeArguments(node, .none)
                    return undefinedType
                case "Null":
                    checkNoTypeArguments(node, .none)
                    return nullType
                case "Function", "function":
                    checkNoTypeArguments(node, .none)
                    return globalFunctionType
                case "array":
                    if typeArgs.isEmpty && !noImplicitAny {
                        return anyArrayType
                    }
                case "promise":
                    if typeArgs.isEmpty && !noImplicitAny {
                        return createPromiseType(anyType)
                    }
                case "Object":
                    if typeArgs.count == 2 {
                        if case let recordSymbol = getGlobalRecordSymbol(), recordSymbol.exists {
                            if case let indexType = getTypeFromTypeNode(typeArgs[0]), isValidIndexKeyType(indexType) {
                                return getTypeAliasInstantiation(recordSymbol, .of(indexType, getTypeFromTypeNode(typeArgs[1])), .none)
                            }
                        }
                        return anyType
                    }
                    if !noImplicitAny {
                        checkNoTypeArguments(node, .none)
                        return anyType
                    }
                default:
                    break
                }
            }
        }
        return .none
    }

    func getSymbolFromTypeReference(_ node: Node) -> Symbol {
        let links = symbolNodeLinks.get(node)
        if links.resolvedSymbol.isNone {
            // The `const` in a `const` assertion resolves to nothing; resolveName knows not to
            // report an error for it, so no special-casing is needed here.
            links.resolvedSymbol = resolveTypeReferenceName(node, .type, false)
        }
        return links.resolvedSymbol
    }

    func resolveTypeReferenceName(_ typeReference: Node, _ meaning: SymbolFlags, _ ignoreErrors: Bool) -> Symbol {
        let name = getTypeReferenceName(typeReference)
        if name.isNone {
            return unknownSymbol
        }
        let symbol = resolveEntityName(name, meaning, ignoreErrors, false, .none)
        if symbol.exists && symbol != unknownSymbol {
            return symbol
        }
        if ignoreErrors {
            return unknownSymbol
        }
        return getUnresolvedSymbolForEntityName(name)
    }

    func getUnresolvedSymbolForEntityName(_ name: Node) -> Symbol {
        var identifier: Node = .none
        switch name.kind {
        case .qualifiedName:
            identifier = name.asQualifiedName.right
        case .propertyAccessExpression:
            identifier = name.name
        default:
            identifier = name
        }
        let text = identifier.text
        if !text.isEmpty {
            var parentSymbol: Symbol = .none
            switch name.kind {
            case .qualifiedName:
                parentSymbol = getUnresolvedSymbolForEntityName(name.asQualifiedName.left)
            case .propertyAccessExpression:
                parentSymbol = getUnresolvedSymbolForEntityName(name.expression)
            default:
                break
            }
            var path: Text = .none
            if parentSymbol.exists {
                path = getSymbolPath(parentSymbol) + Text(".") + text
            } else {
                path = text
            }
            var result = unresolvedSymbols[path]
            if result.isNone {
                result = newSymbolEx(.typeAlias, text, .unresolved)
                unresolvedSymbols[path] = result
                result.parent = parentSymbol
                typeAliasLinks.get(result).declaredType = unresolvedType
            }
            return result
        }
        return unknownSymbol
    }

    func getTypeReferenceType(_ node: Node, _ symbol: Symbol) -> Type {
        if symbol == unknownSymbol {
            return errorType
        }
        if symbol.flags.has(.class | .interface) {
            return getTypeFromClassOrInterfaceReference(node, symbol)
        }
        if symbol.flags.has(.typeAlias) {
            return getTypeFromTypeAliasReference(node, symbol)
        }
        // Get type from reference to named type that cannot be generic (enum or type parameter)
        let res = tryGetDeclaredTypeOfSymbol(symbol)
        if res.exists && checkNoTypeArguments(node, symbol) {
            return getRegularTypeOfLiteralType(res)
        }
        // !!! Resolving values as types for JS
        return errorType
    }

    /**
     * Get type from type-reference that reference to class or interface
     */
    func getTypeFromClassOrInterfaceReference(_ node: Node, _ symbol: Symbol) -> Type {
        let t = getDeclaredTypeOfClassOrInterface(getMergedSymbol(symbol))
        let d = t
        let typeParameters = d.localTypeParameters
        if !typeParameters.isEmpty {
            let numTypeArguments = node.typeArguments.nodes.count
            let minTypeArgumentCount = getMinTypeArgumentCount(typeParameters)
            let isJs = node.isInJavaScriptFile
            let isJsImplicitAny = !noImplicitAny && isJs
            if !isJsImplicitAny && (numTypeArguments < minTypeArgumentCount || numTypeArguments > typeParameters.count) {
                var message: Message!
                let missingAugmentsTag = isJs && node.kind == .expressionWithTypeArguments
                if missingAugmentsTag {
                    message = .expected_0_type_arguments_provide_these_with_an_extends_tag
                    if minTypeArgumentCount < typeParameters.count {
                        message = .expected_0_1_type_arguments_provide_these_with_an_extends_tag
                    }
                } else {
                    message = .generic_type_0_requires_1_type_argument_s
                    if minTypeArgumentCount < typeParameters.count {
                        message = .generic_type_0_requires_between_1_and_2_type_arguments
                    }
                }
                let typeStr = typeToStringEx(t, .none, .writeArrayAsGenericType)
                error(node, message, [.string(typeStr), .number(minTypeArgumentCount), .number(typeParameters.count)])
                if !isJs {
                    // TODO: Adopt same permissive behavior in TS as in JS to reduce follow-on editing experience failures (requires editing fillMissingTypeArguments)
                    return errorType
                }
            }
            if node.kind == .typeReference && isDeferredTypeReferenceNode(node, numTypeArguments != typeParameters.count) {
                return createDeferredTypeReference(t, node, .none, .none)
            }
            // In a type reference, the outer type parameters of the referenced class or interface are automatically
            // supplied as type arguments and the type reference only specifies arguments for the local type parameters
            // of the class or interface.
            let localTypeArguments = fillMissingTypeArguments(getTypeArgumentsFromNode(node), typeParameters, minTypeArgumentCount, isJs)
            let typeArguments = d.outerTypeParameters.appending(contentsOf: localTypeArguments)
            return createTypeReferenceEx(t, typeArguments, .fromTypeNode)
        }
        if checkNoTypeArguments(node, symbol) {
            return t
        }
        return errorType
    }

    func getTypeArgumentsFromNode(_ node: Node) -> Slice<Type> {
        return node.typeArguments.nodes.mapped(getTypeFromTypeNode)
    }

    @discardableResult
    func checkNoTypeArguments(_ node: Node, _ symbol: Symbol) -> Bool {
        if !node.typeArguments.nodes.isEmpty {
            var typeName: Text = .none
            if symbol.exists {
                typeName = symbolToString(symbol)
            } else {
                typeName = declarationNameToString(node.asTypeReferenceNode.typeName)
            }
            error(node, .type_0_is_not_generic, [.string(typeName)])
            return false
        }
        return true
    }

    // Return true if the given type reference node is directly aliased or if it needs to be deferred
    // because it is possibly contained in a circular chain of eagerly resolved types.
    func isDeferredTypeReferenceNode(_ node: Node, _ hasDefaultTypeArguments: Bool) -> Bool {
        if getAliasSymbolForTypeNode(node).exists {
            return true
        }
        if isResolvedByTypeAlias(node) {
            switch node.kind {
            case .arrayType:
                return mayResolveTypeAlias(node.asArrayTypeNode.elementType)
            case .tupleType:
                return node.elements.nodes.some(mayResolveTypeAlias)
            case .typeReference:
                return hasDefaultTypeArguments || node.typeArguments.nodes.some(mayResolveTypeAlias)
            default:
                break
            }
            fatalError("Unhandled case in isDeferredTypeReferenceNode")
        }
        return false
    }

    // Return true when the given node is transitively contained in type constructs that eagerly
    // resolve their constituent types. We include SyntaxKind.TypeReference because type arguments
    // of type aliases are eagerly resolved.
    func isResolvedByTypeAlias(_ node: Node) -> Bool {
        let parent = node.parent
        switch parent.kind {
        case .parenthesizedType, .namedTupleMember, .typeReference, .unionType, .intersectionType, .indexedAccessType, .conditionalType, .typeOperator, .arrayType, .tupleType:
            return isResolvedByTypeAlias(parent)
        case .typeAliasDeclaration, .jsTypeAliasDeclaration:
            return true
        default:
            break
        }
        return false
    }

    // Return true if resolving the given node (i.e. getTypeFromTypeNode) possibly causes resolution
    // of a type alias.
    func mayResolveTypeAlias(_ node: Node) -> Bool {
        switch node.kind {
        case .typeReference:
            return resolveTypeReferenceName(node, .type, false).flags.has(.typeAlias)
        case .typeQuery:
            return true
        case .typeOperator:
            return node.asTypeOperatorNode.operatorKind != .uniqueKeyword && mayResolveTypeAlias(node.type)
        case .parenthesizedType, .optionalType, .namedTupleMember:
            return mayResolveTypeAlias(node.type)
        case .restType:
            return node.type.kind != .arrayType || mayResolveTypeAlias(node.type.asArrayTypeNode.elementType)
        case .unionType:
            return node.asUnionTypeNode.types.nodes.some(mayResolveTypeAlias)
        case .intersectionType:
            return node.asIntersectionTypeNode.types.nodes.some(mayResolveTypeAlias)
        case .indexedAccessType:
            return mayResolveTypeAlias(node.asIndexedAccessTypeNode.objectType) || mayResolveTypeAlias(node.asIndexedAccessTypeNode.indexType)
        case .conditionalType:
            return mayResolveTypeAlias(node.asConditionalTypeNode.checkType) || mayResolveTypeAlias(node.asConditionalTypeNode.extendsType) || mayResolveTypeAlias(node.asConditionalTypeNode.trueType) || mayResolveTypeAlias(node.asConditionalTypeNode.falseType)
        default:
            break
        }
        return false
    }

    func createNormalizedTypeReference(_ target: Type, _ typeArguments: Slice<Type>) -> Type {
        if target.objectFlags.has(.tuple) {
            return createNormalizedTupleType(target, typeArguments)
        }
        return createTypeReference(target, typeArguments)
    }

    func createNormalizedTupleTypeEx(_ target: Type, _ elementTypes: Slice<Type>, _ objectFlags: ObjectFlags) -> Type {
        let d = target
        if !d.combinedFlags.has(.nonRequired) {
            // No need to normalize when we only have regular required elements
            return createTypeReferenceEx(target, elementTypes, objectFlags)
        }
        if d.combinedFlags.has(.variadic) {
            for (i, e) in elementTypes.enumerated() {
                if i < d.elementInfos.count && d.elementInfos[i].flags.has(.variadic) && e.flags.has(.never | .union) {
                    // Transform [A, ...(X | Y | Z)] into [A, ...X] | [A, ...Y] | [A, ...Z]
                    let checkTypes = elementTypes.mappedWithIndex({ (t: Type, i: Int) -> Type in
                        if i < d.elementInfos.count && d.elementInfos[i].flags.has(.variadic) {
                            return t
                        }
                        return unknownType
                    })
                    if checkCrossProductUnion(checkTypes) {
                        return mapType(e, { t in createNormalizedTupleTypeEx(target, elementTypes.replacing(i, with: t), objectFlags) })
                    }
                }
            }
        }
        // We have optional, rest, or variadic elements that may need normalizing. Normalization ensures that all variadic
        // elements are generic and that the tuple type has one of the following layouts, disregarding variadic elements:
        // (1) Zero or more required elements, followed by zero or more optional elements, followed by zero or one rest element.
        // (2) Zero or more required elements, followed by a rest element, followed by zero or more required elements.
        // In either layout, zero or more generic variadic elements may be present at any location.
        // Note that the element types may contain an extra 'this' type argument that we want to ignore during normalization
        // and then just append to the normalized element types.
        let n: TupleNormalizer! = TupleNormalizer()
        if !n.normalize(self, elementTypes.prefix(d.elementInfos.count), d.elementInfos) {
            return errorType
        }
        if elementTypes.count > d.elementInfos.count {
            n.types.append(elementTypes[d.elementInfos.count])
        }
        let tupleTarget = getTupleTargetType(n.infos, d.isReadonlyTuple)
        if tupleTarget == emptyGenericType {
            return emptyObjectType
        } else if !n.types.isEmpty {
            return createTypeReferenceEx(tupleTarget, n.types, objectFlags)
        }
        return tupleTarget
    }

    func createNormalizedTupleType(_ target: Type, _ elementTypes: Slice<Type>) -> Type {
        return createNormalizedTupleTypeEx(target, elementTypes, .none)
    }

    func getElementTypes(_ t: Type) -> Slice<Type> {
        let typeArguments = getTypeArguments(t)
        let arity = getTypeReferenceArity(t)
        if typeArguments.count == arity {
            return typeArguments
        }
        return typeArguments.slice(0, arity)
    }

    func getTypeReferenceArity(_ t: Type) -> Int {
        return t.targetInterfaceType.typeParameters.count
    }

    func isArrayType(_ t: Type) -> Bool {
        return t.objectFlags.has(.reference) && (t.target == globalArrayType || t.target == globalReadonlyArrayType)
    }

    func isReadonlyArrayType(_ t: Type) -> Bool {
        return t.objectFlags.has(.reference) && t.target == globalReadonlyArrayType
    }

    func isArrayOrTupleType(_ t: Type) -> Bool {
        return isArrayType(t) || isTupleType(t)
    }

    func isMutableArrayOrTuple(_ t: Type) -> Bool {
        return isArrayType(t) && !isReadonlyArrayType(t) || isTupleType(t) && !t.targetTupleType.isReadonlyTuple
    }

    func getElementTypeOfArrayType(_ t: Type) -> Type {
        if isArrayType(t) {
            return getTypeArguments(t)[0]
        }
        return .none
    }

    func isArrayLikeType(_ t: Type) -> Bool {
        // A type is array-like if it is a reference to the global Array or global ReadonlyArray type,
        // or if it is not the undefined or null type and if it is assignable to ReadonlyArray<any>
        return isArrayType(t) || !t.flags.has(.nullable) && isTypeAssignableTo(t, anyReadonlyArrayType)
    }

    func isMutableArrayLikeType(_ t: Type) -> Bool {
        // A type is mutable-array-like if it is a reference to the global Array type, or if it is not the
        // any, undefined, null or never type and if it is assignable to Array<any>
        return isMutableArrayOrTuple(t) || !t.flags.has(.any | .nullable | .never) && isTypeAssignableTo(t, anyArrayType)
    }

    func isEmptyArrayLiteralType(_ t: Type) -> Bool {
        let elementType = getElementTypeOfArrayType(t)
        return elementType.exists && isEmptyLiteralType(elementType)
    }

    func isEmptyLiteralType(_ t: Type) -> Bool {
        if strictNullChecks {
            return t == implicitNeverType
        }
        return t == undefinedWideningType
    }

    func isTupleLikeType(_ t: Type) -> Bool {
        if isTupleType(t) || getPropertyOfType(t, SymbolName.zero).exists {
            return true
        }
        if isArrayLikeType(t) {
            if case let lengthType = getTypeOfPropertyOfType(t, SymbolName.length), lengthType.exists {
                return everyType(lengthType, { t in t.flags.has(.numberLiteral) })
            }
        }
        return false
    }

    func isArrayOrTupleLikeType(_ t: Type) -> Bool {
        return isArrayLikeType(t) || isTupleLikeType(t)
    }

    func isArrayOrTupleOrIntersection(_ t: Type) -> Bool {
        return t.flags.has(.intersection) && t.types.every(isArrayOrTupleType)
    }

    func getTupleElementType(_ t: Type, _ index: Int) -> Type {
        let propType = getTypeOfPropertyOfType(t, Text(number: index))
        if propType.exists {
            return propType
        }
        if everyType(t, isTupleType) {
            return getTupleElementTypeOutOfStartCount(t, Double(index), compilerOptions.noUncheckedIndexedAccess == .true ? undefinedType : .none)
        }
        return .none
    }

    /**
     * Get type from reference to type alias. When a type alias is generic, the declared type of the type alias may include
     * references to the type parameters of the alias. We replace those with the actual type arguments by instantiating the
     * declared type. Instantiations are cached using the type identities of the type arguments as the key.
     */
    func getTypeFromTypeAliasReference(_ node: Node, _ symbol: Symbol) -> Type {
        let typeArguments = node.typeArguments.nodes
        if symbol.checkFlags.has(.unresolved) {
            let alias = TypeAlias.make(symbol: symbol, typeArguments: typeArguments.mapped(getTypeFromTypeNode))
            let key = getAliasKey(alias)
            var errorType = errorTypes[key]
            if errorType.isNone {
                errorType = newIntrinsicType(.any, Text("error"))
                errorType.alias = alias
                errorTypes[key] = errorType
            }
            return errorType
        }
        let t = getDeclaredTypeOfSymbol(symbol)
        let typeParameters = typeAliasLinks.get(symbol).typeParameters
        if !typeParameters.isEmpty {
            let numTypeArguments = typeArguments.count
            let minTypeArgumentCount = getMinTypeArgumentCount(typeParameters)
            if numTypeArguments < minTypeArgumentCount || numTypeArguments > typeParameters.count {
                let message: Message! = minTypeArgumentCount == typeParameters.count ? .generic_type_0_requires_1_type_argument_s : .generic_type_0_requires_between_1_and_2_type_arguments
                error(node, message, [.string(symbolToString(symbol)), .number(minTypeArgumentCount), .number(typeParameters.count)])
                return errorType
            }
            // We refrain from associating a local type alias with an instantiation of a top-level type alias
            // because the local alias may end up being referenced in an inferred return type where it is not
            // accessible--which in turn may lead to a large structural expansion of the type when generating
            // a .d.ts file. See #43622 for an example.
            let aliasSymbol = getAliasSymbolForTypeNode(node)
            var newAliasSymbol: Symbol = .none
            if aliasSymbol.exists && (isLocalTypeAlias(symbol) || !isLocalTypeAlias(aliasSymbol)) {
                newAliasSymbol = aliasSymbol
            }
            var aliasTypeArguments: Slice<Type> = .none
            if newAliasSymbol.exists {
                aliasTypeArguments = getTypeArgumentsForAliasSymbol(newAliasSymbol)
            } else if isTypeReferenceType(node) {
                let aliasSymbol = resolveTypeReferenceName(node, .alias, true)
                // refers to an alias import/export/reexport - by making sure we use the target as an aliasSymbol,
                // we ensure the exported symbol is used to refer to the type when it is reserialized later
                if aliasSymbol.exists && aliasSymbol != unknownSymbol {
                    let resolved = resolveAlias(aliasSymbol)
                    if resolved.exists && resolved.flags.has(.typeAlias) {
                        newAliasSymbol = resolved
                        aliasTypeArguments = getTypeArgumentsFromNode(node)
                    }
                }
            }
            var newAlias: TypeAlias = .none
            if newAliasSymbol.exists {
                newAlias = TypeAlias.make(symbol: newAliasSymbol, typeArguments: aliasTypeArguments)
            }
            return getTypeAliasInstantiation(symbol, getTypeArgumentsFromNode(node), newAlias)
        }
        if checkNoTypeArguments(node, symbol) {
            return t
        }
        return errorType
    }

    func getTypeAliasInstantiation(_ symbol: Symbol, _ typeArguments: Slice<Type>, _ alias: TypeAlias) -> Type {
        let t = getDeclaredTypeOfSymbol(symbol)
        if t == intrinsicMarkerType {
            if case let (typeKind, ok) = intrinsicTypeKinds.lookup(symbol.name), ok, typeArguments.count == 1 {
                switch typeKind {
                case .noInfer:
                    return getNoInferType(typeArguments[0])
                default:
                    return getStringMappingType(symbol, typeArguments[0])
                }
            }
        }
        let links = typeAliasLinks.get(symbol)
        let typeParameters = links.typeParameters
        let key = getTypeAliasInstantiationKey(typeArguments, alias)
        var instantiation = links.instantiations[key]
        if instantiation.isNone {
            let mapper = newTypeMapper(typeParameters, fillMissingTypeArguments(typeArguments, typeParameters, getMinTypeArgumentCount(typeParameters), symbol.valueDeclaration.isInJavaScriptFile))
            instantiation = instantiateTypeWithAlias(t, mapper, alias)
            links.instantiations[key] = instantiation
        }
        return instantiation
    }

    @discardableResult
    func getDeclaredTypeOfSymbol(_ symbol: Symbol) -> Type {
        var result = tryGetDeclaredTypeOfSymbol(symbol)
        if result.isNone {
            result = errorType
        }
        return result
    }

    func tryGetDeclaredTypeOfSymbol(_ symbol: Symbol) -> Type {
        if symbol.flags.has(.class | .interface) {
            return getDeclaredTypeOfClassOrInterface(symbol)
        } else if symbol.flags.has(.typeParameter) {
            return getDeclaredTypeOfTypeParameter(symbol)
        } else if symbol.flags.has(.typeAlias) {
            return getDeclaredTypeOfTypeAlias(symbol)
        } else if symbol.flags.has(.enum) {
            return getDeclaredTypeOfEnum(symbol)
        } else if symbol.flags.has(.enumMember) {
            return getDeclaredTypeOfEnumMember(symbol)
        } else if symbol.flags.has(.alias) {
            return getDeclaredTypeOfAlias(symbol)
        }
        return .none
    }

    func getAliasForTypeNode(_ node: Node) -> TypeAlias {
        let symbol = getAliasSymbolForTypeNode(node)
        if symbol.exists {
            return TypeAlias.make(symbol: symbol, typeArguments: getTypeArgumentsForAliasSymbol(symbol))
        }
        return .none
    }

    func getAliasSymbolForTypeNode(_ node: Node) -> Symbol {
        var host = node.parent
        while host.kind == .parenthesizedType || host.kind == .typeOperator && host.asTypeOperatorNode.operatorKind == .readonlyKeyword {
            host = host.parent
        }
        if isTypeAlias(host) {
            return getSymbolOfDeclaration(host)
        }
        return .none
    }

    func getTypeArgumentsForAliasSymbol(_ symbol: Symbol) -> Slice<Type> {
        if symbol.exists {
            return getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(symbol)
        }
        return .none
    }

    func getOuterTypeParametersOfClassOrInterface(_ symbol: Symbol) -> Slice<Type> {
        let declaration = getClassOrInterfaceLikeDeclaration(symbol)
        assert(declaration.exists)
        return getOuterTypeParameters(declaration, false)
    }

    // Returns the declaration used to obtain a class, interface, or function symbol's outer type parameters.
    func getClassOrInterfaceLikeDeclaration(_ symbol: Symbol) -> Node {
        if symbol.flags.has(.class | .function) {
            return symbol.valueDeclaration
        }
        return symbol.declarationList.find({ (d: Node) -> Bool in
            if d.kind == .interfaceDeclaration {
                return true
            }
            if !(d.kind == .variableDeclaration) {
                return false
            }
            let initializer = d.initializer
            return initializer.exists && isFunctionExpressionOrArrowFunction(initializer)
        })
    }

    func canGetTypeParametersOfClassOrInterface(_ symbol: Symbol) -> Bool {
        return getClassOrInterfaceLikeDeclaration(symbol).exists
    }

    // Return the outer type parameters of a node or undefined if the node has no outer type parameters.
    func getOuterTypeParameters(_ node: Node, _ includeThisTypes: Bool) -> Slice<Type> {
        var node = node
        while true {
            node = node.parent
            if node.isNone {
                return .none
            }
            let kind = node.kind
            switch kind {
            case .classDeclaration, .classExpression, .interfaceDeclaration, .callSignature, .constructSignature, .methodSignature, .functionType, .constructorType, .functionDeclaration, .methodDeclaration, .functionExpression, .arrowFunction, .typeAliasDeclaration, .jsTypeAliasDeclaration, .mappedType, .conditionalType:
                let outerTypeParameters = getOuterTypeParameters(node, includeThisTypes)
                if (kind == .functionExpression || kind == .arrowFunction || isObjectLiteralMethod(node)) && isContextSensitive(node) {
                    let signature = getSignaturesOfType(getTypeOfSymbol(getSymbolOfDeclaration(node)), .call).first
                    if signature.exists && !signature.typeParameters.isEmpty {
                        return outerTypeParameters.appending(contentsOf: signature.typeParameters)
                    }
                }
                if kind == .mappedType {
                    return outerTypeParameters.appending(getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(node.asMappedTypeNode.typeParameter)))
                }
                if kind == .conditionalType {
                    return outerTypeParameters.appending(contentsOf: getInferTypeParameters(node))
                }
                let outerAndOwnTypeParameters = appendTypeParameters(outerTypeParameters, node.typeParameters.nodes)
                var thisType: Type = .none
                if includeThisTypes && (kind == .classDeclaration || kind == .classExpression || kind == .interfaceDeclaration) {
                    thisType = getDeclaredTypeOfClassOrInterface(getSymbolOfDeclaration(node)).thisType
                }
                if thisType.exists {
                    return outerAndOwnTypeParameters.appending(thisType)
                }
                return outerAndOwnTypeParameters
            default:
                break
            }
        }
    }

    func getInferTypeParameters(_ node: Node) -> Slice<Type> {
        var result: Slice<Type> = .none
        for (_, symbol) in node.locals {
            if symbol.flags.has(.typeParameter) {
                result.append(getDeclaredTypeOfSymbol(symbol))
            }
        }
        result.sort(compareTypes)
        return result
    }

    // The local type parameters are the combined set of type parameters from all declarations of the class,
    // interface, or type alias.
    func getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(_ symbol: Symbol) -> Slice<Type> {
        return appendLocalTypeParametersOfClassOrInterfaceOrTypeAlias(.none, symbol)
    }

    func appendLocalTypeParametersOfClassOrInterfaceOrTypeAlias(_ types: Slice<Type>, _ symbol: Symbol) -> Slice<Type> {
        var types = types
        for node in symbol.declarationList {
            if nodeKindIs(node, .of(.interfaceDeclaration, .classDeclaration, .classExpression)) || isTypeAlias(node) {
                types = appendTypeParameters(types, node.typeParameters.nodes)
            }
        }
        return types
    }

    // Appends the type parameters given by a list of declarations to a set of type parameters and returns the resulting set.
    // The function allocates a new array if the input type parameter set is undefined, but otherwise it modifies the set
    // in-place and returns the same array.
    func appendTypeParameters(_ typeParameters: Slice<Type>, _ declarations: Slice<Node>) -> Slice<Type> {
        var typeParameters = typeParameters
        for declaration in declarations {
            typeParameters = typeParameters.appendingIfUnique(getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(declaration)))
        }
        return typeParameters
    }

    func getDeclaredTypeOfTypeParameter(_ symbol: Symbol) -> Type {
        let links = declaredTypeLinks.get(symbol)
        if links.declaredType.isNone {
            links.declaredType = newTypeParameter(symbol)
        }
        return links.declaredType
    }

    func getDeclaredTypeOfTypeAlias(_ symbol: Symbol) -> Type {
        let links = typeAliasLinks.get(symbol)
        if links.declaredType.isNone {
            // Note that we use the links object as the target here because the symbol object is used as the unique
            // identity for resolution of the 'type' property in SymbolLinks.
            if !pushTypeResolution(Entity(symbol), .declaredType) {
                return errorType
            }
            let declaration = symbol.declarationList.find(isTypeOrJSTypeAliasDeclaration)
            let typeNode = declaration.type
            var t = getTypeFromTypeNode(typeNode)
            if popTypeResolution() {
                let typeParameters = getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(symbol)
                if !typeParameters.isEmpty {
                    // Initialize the instantiation cache for generic type aliases. The declared type corresponds to
                    // an instantiation of the type alias with the type parameters supplied as type arguments.
                    links.typeParameters = typeParameters
                    links.instantiations = Map<TypeKey, Type>.make()
                    links.instantiations[getTypeListKey(typeParameters)] = t
                }
                if t == intrinsicMarkerType && symbol.name == "BuiltinIteratorReturn" {
                    t = getBuiltinIteratorReturnType()
                }
            } else {
                var errorNode = declaration.name
                if errorNode.isNone {
                    errorNode = declaration
                }
                error(errorNode, .type_alias_0_circularly_references_itself, [.string(symbolToString(symbol))])
                t = errorType
            }
            if links.declaredType.isNone {
                links.declaredType = t
            }
        }
        return links.declaredType
    }

    func getDeclaredTypeOfEnum(_ symbol: Symbol) -> Type {
        let links = declaredTypeLinks.get(symbol)
        if !links.declaredType.exists {
            var memberTypeList: Slice<Type> = .none
            for declaration in symbol.declarationList {
                if declaration.kind == .enumDeclaration {
                    for member in declaration.members.nodes {
                        if !hasDynamicName(member) {
                            let memberSymbol = getSymbolOfDeclaration(member)
                            let value = getEnumMemberValue(member).value
                            var memberType: Type = .none
                            if value.exists {
                                memberType = getEnumLiteralType(value, symbol, memberSymbol)
                            } else {
                                memberType = createComputedEnumType(memberSymbol)
                            }
                            declaredTypeLinks.get(memberSymbol).declaredType = getFreshTypeOfLiteralType(memberType)
                            memberTypeList.append(memberType)
                        }
                    }
                }
            }
            var enumType: Type = .none
            if !memberTypeList.isEmpty {
                enumType = getUnionTypeEx(memberTypeList, .literal, TypeAlias.make(symbol: symbol), .none)
            } else {
                enumType = createComputedEnumType(symbol)
            }
            if enumType.flags.has(.union) {
                enumType.flags |= .enumLiteral
                enumType.symbol = symbol
            }
            links.declaredType = enumType
        }
        return links.declaredType
    }

    func getEnumMemberValue(_ node: Node) -> EvaluationResult {
        computeEnumMemberValues(node.parent)
        return enumMemberLinks.get(node).value
    }

    func createComputedEnumType(_ symbol: Symbol) -> Type {
        let regularType = newLiteralType(.enum, .none, .none)
        regularType.symbol = symbol
        let freshType = newLiteralType(.enum, .none, regularType)
        freshType.symbol = symbol
        regularType.freshType = freshType
        freshType.freshType = freshType
        return regularType
    }

    func getDeclaredTypeOfEnumMember(_ symbol: Symbol) -> Type {
        let links = declaredTypeLinks.get(symbol)
        if !links.declaredType.exists {
            let enumType = getDeclaredTypeOfEnum(getParentOfSymbol(symbol))
            if links.declaredType.isNone {
                links.declaredType = enumType
            }
        }
        return links.declaredType
    }

    func computeEnumMemberValues(_ node: Node) {
        let nodeLinks = nodeLinks.get(node)
        if !nodeLinks.flags.has(.enumValuesComputed) {
            nodeLinks.flags |= .enumValuesComputed
            var autoValue: Double? = 0
            var previous: Node = .none
            for member in node.members.nodes {
                let result = computeEnumMemberValue(member, autoValue, previous)
                enumMemberLinks.get(member).value = result
                if case let (value, isNumber) = result.value.numberIfAny, isNumber {
                    autoValue = value + 1
                } else {
                    autoValue = nil
                }
                previous = member
            }
        }
    }

    func computeEnumMemberValue(_ member: Node, _ autoValue: Double?, _ previous: Node) -> EvaluationResult {
        if isComputedNonLiteralName(member.name) {
            error(member.name, .computed_property_names_are_not_allowed_in_enums)
        } else if member.name.kind == .bigIntLiteral {
            error(member.name, .an_enum_member_cannot_have_a_numeric_name)
        } else {
            let text = getTextOfPropertyName(member.name)
            if TSwift.isNumericName(text) && !isInfinityOrNaNString(text) {
                error(member.name, .an_enum_member_cannot_have_a_numeric_name)
            }
        }
        if member.initializer.exists {
            return computeConstantEnumMemberValue(member)
        }
        // In ambient non-const numeric enum declarations, enum members without initializers are
        // considered computed members (as opposed to having auto-incremented values).
        if member.parent.flags.has(.ambient) && !isEnumConst(member.parent) {
            return EvaluationResult()
        }
        // If the member declaration specifies no value, the member is considered a constant enum member.
        // If the member is the first member in the enum declaration, it is assigned the value zero.
        // Otherwise, it is assigned the value of the immediately preceding member plus one, and an error
        // occurs if the immediately preceding member is not a constant enum member.
        if autoValue == nil {
            error(member.name, .enum_member_must_have_initializer)
            return EvaluationResult()
        }
        if compilerOptions.getIsolatedModules() && previous.exists && previous.initializer.exists {
            let prevValue = getEnumMemberValue(previous)
            let (_, prevIsNum) = prevValue.value.numberIfAny
            if !prevIsNum || prevValue.resolvedOtherFiles {
                error(member.name, .enum_member_following_a_non_literal_numeric_member_must_have_an_initializer_when_isolatedModules_is_enabled)
            }
        }
        return EvaluationResult(value: .number(autoValue!))
    }

    func computeConstantEnumMemberValue(_ member: Node) -> EvaluationResult {
        let isConstEnum = isEnumConst(member.parent)
        let initializer = member.initializer
        let result = evaluate(initializer, member)
        if result.value.exists {
            if isConstEnum {
                if case let (numValue, isNumber) = result.value.numberIfAny, isNumber, numValue.isInfinite || numValue.isNaN {
                    error(initializer, numValue.isNaN ? .x_const_enum_member_initializer_was_evaluated_to_disallowed_value_NaN : .x_const_enum_member_initializer_was_evaluated_to_a_non_finite_value)
                }
            }
            if compilerOptions.getIsolatedModules() {
                if case let (_, isString) = result.value.textIfAny, isString, !result.isSyntacticallyString {
                    let memberName = member.parent.name.text + Text(".") + member.name.text
                    error(initializer, .x_0_has_a_string_type_but_must_have_syntactically_recognizable_string_syntax_when_isolatedModules_is_enabled, [.string(memberName)])
                }
            }
        } else if isConstEnum {
            error(initializer, .x_const_enum_member_initializers_must_be_constant_expressions)
        } else if member.parent.flags.has(.ambient) {
            error(initializer, .in_ambient_enum_declarations_member_initializer_must_be_constant_expression)
        } else {
            checkTypeAssignableTo(checkExpression(initializer), numberType, initializer, .type_0_is_not_assignable_to_type_1_as_required_for_computed_enum_member_values)
        }
        return result
    }

    func evaluateEntity(_ expr: Node, _ location: Node) -> EvaluationResult {
        switch expr.kind {
        case .identifier, .propertyAccessExpression:
            let symbol = resolveEntityName(expr, .value, true, false, .none)
            if symbol.isNone {
                return EvaluationResult()
            }
            if expr.kind == .identifier {
                if isInfinityOrNaNString(expr.text) && (symbol == getGlobalSymbol(expr.text, .value, nil)) {
                    // Technically we resolved a global lib file here, but the decision to treat this as numeric
                    // is more predicated on the fact that the single-file resolution *didn't* resolve to a
                    // different meaning of `Infinity` or `NaN`. Transpilers handle this no problem.
                    return EvaluationResult(value: .number(Double(javaScript: expr.text)))
                }
            }
            if symbol.flags.has(.enumMember) {
                if location.exists {
                    return evaluateEnumMember(expr, symbol, location)
                }
                return getEnumMemberValue(symbol.valueDeclaration)
            }
            if isConstantVariable(symbol) {
                let declaration = symbol.valueDeclaration
                if declaration.exists && declaration.kind == .variableDeclaration && declaration.type.isNone && declaration.initializer.exists && (location.isNone || declaration != location && isBlockScopedNameDeclaredBeforeUse(declaration, location)) {
                    let result = evaluate(declaration.initializer, declaration)
                    if location.exists && location.sourceFile != declaration.sourceFile {
                        return EvaluationResult(value: result.value, resolvedOtherFiles: true, hasExternalReferences: true)
                    }
                    return EvaluationResult(value: result.value, isSyntacticallyString: result.isSyntacticallyString, resolvedOtherFiles: result.resolvedOtherFiles, hasExternalReferences: true)
                }
            }
            return EvaluationResult()
        case .elementAccessExpression:
            let root = expr.expression
            if isEntityNameExpression(root) && expr.asElementAccessExpression.argumentExpression.isStringLiteralLike {
                let rootSymbol = resolveEntityName(root, .value, true, false, .none)
                if rootSymbol.exists && rootSymbol.flags.has(.enum) {
                    let name = expr.asElementAccessExpression.argumentExpression.text
                    let member = rootSymbol.exports[name]
                    if member.exists && member.flags.has(.enumMember) {
                        if location.exists {
                            return evaluateEnumMember(expr, member, location)
                        }
                        return getEnumMemberValue(member.valueDeclaration)
                    }
                }
            }
            return EvaluationResult()
        default:
            break
        }
        fatalError("Unhandled case in evaluateEntity")
    }

    func evaluateEnumMember(_ expr: Node, _ symbol: Symbol, _ location: Node) -> EvaluationResult {
        let declaration = symbol.valueDeclaration
        if declaration.isNone || declaration == location {
            error(expr, .property_0_is_used_before_being_assigned, [.string(symbolToString(symbol))])
            return EvaluationResult()
        }
        if !isBlockScopedNameDeclaredBeforeUse(declaration, location) {
            error(expr, .a_member_initializer_in_a_enum_declaration_cannot_reference_members_declared_after_it_including_members_defined_in_other_enums)
            return EvaluationResult(value: .number(0))
        }
        let value = getEnumMemberValue(declaration)
        if location.parent != declaration.parent {
            return EvaluationResult(value: value.value, isSyntacticallyString: value.isSyntacticallyString, resolvedOtherFiles: value.resolvedOtherFiles, hasExternalReferences: true)
        }
        return value
    }

    func getDeclaredTypeOfAlias(_ symbol: Symbol) -> Type {
        let links = declaredTypeLinks.get(symbol)
        if links.declaredType.isNone {
            links.declaredType = getDeclaredTypeOfSymbol(resolveAlias(symbol))
        }
        return links.declaredType
    }

    @discardableResult
    func getTypeFromTypeQueryNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            // TypeScript 1.0 spec (April 2014): 3.6.3
            // The expression is processed as an identifier expression (section 4.3)
            // or property access expression(section 4.10),
            // the widened type(section 3.9) of which becomes the result.
            let t = checkExpressionWithTypeArguments(node)
            links.resolvedType = getRegularTypeOfLiteralType(getWidenedType(t))
        }
        return links.resolvedType
    }

    func getTypeFromArrayOrTupleTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let target = getArrayOrTupleTargetType(node)
            if target == emptyGenericType {
                links.resolvedType = emptyObjectType
            } else if !(node.kind == .tupleType && node.elements.nodes.some(isVariadicTupleElement)) && isDeferredTypeReferenceNode(node, false) {
                if node.kind == .tupleType && node.elements.nodes.isEmpty {
                    links.resolvedType = target
                } else {
                    links.resolvedType = createDeferredTypeReference(target, node, .none, .none)
                }
            } else {
                var elementTypes: Slice<Type> = .none
                if node.kind == .arrayType {
                    elementTypes = .of(getTypeFromTypeNode(node.asArrayTypeNode.elementType))
                } else {
                    elementTypes = node.elements.nodes.mapped(getTypeFromTypeNode)
                }
                if target.objectFlags.has(.tuple) {
                    links.resolvedType = createNormalizedTupleTypeEx(target, elementTypes, .fromTypeNode)
                } else {
                    links.resolvedType = createTypeReferenceEx(target, elementTypes, .fromTypeNode)
                }
            }
        }
        return links.resolvedType
    }

    func isVariadicTupleElement(_ node: Node) -> Bool {
        return getTupleElementFlags(node).has(.variadic)
    }

    func getArrayOrTupleTargetType(_ node: Node) -> Type {
        let readonly = isReadonlyTypeOperator(node.parent)
        let elementType = getArrayElementTypeNode(node)
        if elementType.exists {
            if readonly {
                return globalReadonlyArrayType
            }
            return globalArrayType
        }
        return getTupleTargetType(node.elements.nodes.mapped(getTupleElementInfo), readonly)
    }

    func isReadonlyTypeOperator(_ node: Node) -> Bool {
        return node.kind == .typeOperator && node.asTypeOperatorNode.operatorKind == .readonlyKeyword
    }

    func getTypeFromNamedTupleTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            if node.asNamedTupleMember.dotDotDotToken.exists {
                links.resolvedType = getTypeFromRestTypeNode(node)
            } else {
                links.resolvedType = addOptionalityEx(getTypeFromTypeNode(node.type), true, node.questionToken.exists)
            }
        }
        return links.resolvedType
    }

    func getTypeFromRestTypeNode(_ node: Node) -> Type {
        var typeNode = node.type
        let elementTypeNode = getArrayElementTypeNode(typeNode)
        if elementTypeNode.exists {
            typeNode = elementTypeNode
        }
        return getTypeFromTypeNode(typeNode)
    }

    func getArrayElementTypeNode(_ node: Node) -> Node {
        var node = node
        switch node.kind {
        case .parenthesizedType:
            return getArrayElementTypeNode(node.type)
        case .tupleType:
            if node.elements.nodes.count == 1 {
                node = node.elements.nodes[0]
                if node.kind == .restType {
                    return getArrayElementTypeNode(node.type)
                }
                if node.kind == .namedTupleMember && node.asNamedTupleMember.dotDotDotToken.exists {
                    return getArrayElementTypeNode(node.type)
                }
            }
        case .arrayType:
            return node.asArrayTypeNode.elementType
        default:
            break
        }
        return .none
    }

    func getTypeFromOptionalTypeNode(_ node: Node) -> Type {
        return addOptionalityEx(getTypeFromTypeNode(node.type), true, true)
    }

    func getTypeFromUnionTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let alias = getAliasForTypeNode(node)
            links.resolvedType = getUnionTypeEx(node.asUnionTypeNode.types.nodes.mapped(getTypeFromTypeNode), .literal, alias, .none)
        }
        return links.resolvedType
    }

    func getTypeFromIntersectionTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let alias = getAliasForTypeNode(node)
            let types = node.asIntersectionTypeNode.types.nodes.mapped(getTypeFromTypeNode)
            // We perform no supertype reduction for X & {} or {} & X, where X is one of string, number, bigint,
            // or a pattern literal template type. This enables union types like "a" | "b" | string & {} or
            // "aa" | "ab" | `a${string}` which preserve the literal types for purposes of statement completion.
            var noSupertypeReduction = false
            if types.count == 2 {
                let emptyIndex = types.index(of: emptyTypeLiteralType)
                if emptyIndex >= 0 {
                    let t = types[1 - emptyIndex]
                    noSupertypeReduction = t.flags.has(.string | .number | .bigInt) || t.flags.has(.templateLiteral) && isPatternLiteralType(t)
                }
            }
            links.resolvedType = getIntersectionTypeEx(types, noSupertypeReduction ? .noSupertypeReduction : .none, alias)
        }
        return links.resolvedType
    }

    func getTypeFromTemplateTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let spans = node.asTemplateLiteralTypeNode.templateSpans
            let texts = Slice<Text>(zeros: spans.nodes.count + 1)
            let types = Slice<Type>(zeros: spans.nodes.count)
            texts[0] = node.asTemplateLiteralTypeNode.head.text
            for (i, span) in spans.nodes.enumerated() {
                texts[i + 1] = span.asTemplateLiteralTypeSpan.literal.text
                types[i] = getTypeFromTypeNode(span.type)
            }
            links.resolvedType = getTemplateLiteralType(texts, types)
        }
        return links.resolvedType
    }

    func getTypeFromMappedTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let t = newObjectType(.mapped, node.symbol)
            t.declaration = node
            t.alias = getAliasForTypeNode(node)
            links.resolvedType = t
            // Eagerly resolve the constraint type which forces an error if the constraint type circularly
            // references itself through one or more type aliases.
            getConstraintTypeFromMappedType(t)
        }
        return links.resolvedType
    }

    func getTypeFromConditionalTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let checkType = getTypeFromTypeNode(node.asConditionalTypeNode.checkType)
            let alias = getAliasForTypeNode(node)
            let allOuterTypeParameters = getOuterTypeParameters(node, true)
            var outerTypeParameters: Slice<Type> = .none
            if alias.exists && !alias.typeArguments.isEmpty {
                outerTypeParameters = allOuterTypeParameters
            } else {
                outerTypeParameters = allOuterTypeParameters.filtered({ tp in isTypeParameterPossiblyReferenced(tp, node) })
            }
            let root = ConditionalRoot.make(node: node, checkType: checkType, extendsType: getTypeFromTypeNode(node.asConditionalTypeNode.extendsType), isDistributive: checkType.flags.has(.typeParameter), inferTypeParameters: getInferTypeParameters(node), outerTypeParameters: outerTypeParameters, instantiations: .none, alias: alias)
            links.resolvedType = getConditionalType(root, .none, false, .none)
            if outerTypeParameters.exists {
                root.instantiations = Map<TypeKey, Type>.make()
                // The identity instantiation isn't the declared type itself when the type is declared in a
                // distributive context, as instantiation maps distributed type parameters back to their
                // non-distributed form.
                if !isInDistributiveContext(node, .none) {
                    root.instantiations[getConditionalTypeKey(outerTypeParameters, .none, false)] = links.resolvedType
                }
            }
        }
        return links.resolvedType
    }

    func getConditionalType(_ root: ConditionalRoot, _ mapper: Mapper, _ forConstraint: Bool, _ alias: TypeAlias) -> Type {
        var root = root
        var mapper = mapper
        var alias = alias
        var result: Type = .none
        var extraTypes: Slice<Type> = .none
        var tailCount = 0
        // We loop here for an immediately nested conditional type in the false position, effectively treating
        // types of the form 'A extends B ? X : C extends D ? Y : E extends F ? Z : ...' as a single construct for
        // purposes of resolution. We also loop here when resolution of a conditional type ends in resolution of
        // another (or, through recursion, possibly the same) conditional type. In the potentially tail-recursive
        // cases we increment the tail recursion counter and stop after 1000 iterations.
        while true {
            if tailCount == 1000 {
                error(currentNode, .type_instantiation_is_excessively_deep_and_possibly_infinite)
                return errorType
            }
            let checkType = instantiateType(getActualTypeVariable(root.checkType), mapper)
            let extendsType = instantiateType(root.extendsType, mapper)
            if checkType == errorType || extendsType == errorType {
                return errorType
            }
            if checkType == wildcardType || extendsType == wildcardType {
                return wildcardType
            }
            let checkTypeNode = skipTypeParentheses(root.node.checkType)
            let extendsTypeNode = skipTypeParentheses(root.node.extendsType)
            // When the check and extends types are simple tuple types of the same arity, we defer resolution of the
            // conditional type when any tuple elements are generic. This is such that non-distributable conditional
            // types can be written `[X] extends [Y] ? ...` and be deferred similarly to `X extends Y ? ...`.
            let checkTuples = isSimpleTupleType(checkTypeNode) && isSimpleTupleType(extendsTypeNode) && checkTypeNode.elements.nodes.count == extendsTypeNode.elements.nodes.count
            let checkTypeDeferred = isDeferredType(checkType, checkTuples)
            var combinedMapper: Mapper = .none
            if !root.inferTypeParameters.isEmpty {
                // When we're looking at making an inference for an infer type, when we get its constraint, it'll automagically be
                // instantiated with the context, so it doesn't need the mapper for the inference context - however the constraint
                // may refer to another _root_, _uncloned_ `infer` type parameter [1], or to something mapped by `mapper` [2].
                // [1] Eg, if we have `Foo<T, U extends T>` and `Foo<number, infer B>` - `B` is constrained to `T`, which, in turn, has been instantiated
                // as `number`
                // Conversely, if we have `Foo<infer A, infer B>`, `B` is still constrained to `T` and `T` is instantiated as `A`
                // [2] Eg, if we have `Foo<T, U extends T>` and `Foo<Q, infer B>` where `Q` is mapped by `mapper` into `number` - `B` is constrained to `T`
                // which is in turn instantiated as `Q`, which is in turn instantiated as `number`.
                // So we need to:
                //    * combine `context.nonFixingMapper` with `mapper` so their constraints can be instantiated in the context of `mapper` (otherwise they'd only get inference context information)
                //    * incorporate all of the component mappers into the combined mapper for the true and false members
                // This means we have two mappers that need applying:
                //    * The original `mapper` used to create this conditional
                //    * The mapper that maps the infer type parameter to its inference result (`context.mapper`)
                let context = newInferenceContext(root.inferTypeParameters, .none, .none, nil)
                if mapper.exists {
                    context.nonFixingMapper = combineTypeMappers(context.nonFixingMapper, mapper)
                }
                if !checkTypeDeferred {
                    // We don't want inferences from constraints as they may cause us to eagerly resolve the
                    // conditional type instead of deferring resolution. Also, we always want strict function
                    // types rules (i.e. proper contravariance) for inferences.
                    inferTypes(context.inferences, checkType, extendsType, .noConstraints | .alwaysStrict, false)
                }
                // It's possible for 'infer T' type parameters to be given uninstantiated constraints when the
                // those type parameters are used in type references (see getInferredTypeParameterConstraint). For
                // that reason we need context.mapper to be first in the combined mapper. See #42636 for examples.
                if mapper.exists {
                    combinedMapper = combineTypeMappers(context.mapper, mapper)
                } else {
                    combinedMapper = context.mapper
                }
            }
            // Instantiate the extends type including inferences for 'infer T' type parameters
            var inferredExtendsType: Type = .none
            if combinedMapper.exists {
                inferredExtendsType = instantiateType(root.extendsType, combinedMapper)
            } else {
                inferredExtendsType = extendsType
            }
            // We attempt to resolve the conditional type only when the check and extends types are non-generic
            if !checkTypeDeferred && !isDeferredType(inferredExtendsType, checkTuples) {
                // Return falseType for a definitely false extends check. We check an instantiations of the two
                // types with type parameters mapped to the wildcard type, the most permissive instantiations
                // possible (the wildcard type is assignable to and from all types). If those are not related,
                // then no instantiations will be and we can just return the false branch type.
                if !inferredExtendsType.flags.has(.anyOrUnknown) && (checkType.flags.has(.any) || !isTypeAssignableTo(getPermissiveInstantiation(checkType), getPermissiveInstantiation(inferredExtendsType))) {
                    // Return union of trueType and falseType for 'any' since it matches anything. Furthermore, for a
                    // distributive conditional type applied to the constraint of a type variable, include trueType if
                    // there are possible values of the check type that are also possible values of the extends type.
                    // We use a reverse assignability check as it is less expensive than the comparable relationship
                    // and avoids false positives of a non-empty intersection check.
                    if checkType.flags.has(.any) || forConstraint && !inferredExtendsType.flags.has(.never) && someType(getPermissiveInstantiation(inferredExtendsType), { t in isTypeAssignableTo(t, getPermissiveInstantiation(checkType)) }) {
                        extraTypes.append(instantiateType(getTypeFromTypeNode(root.node.trueType), combinedMapper.or(mapper)))
                    }
                    // If falseType is an immediately nested conditional type that isn't distributive or has an
                    // identical checkType, switch to that type and loop.
                    let falseType = getTypeFromTypeNode(root.node.falseType)
                    if falseType.flags.has(.conditional) {
                        var newRoot = falseType.root
                        if newRoot.node.parent == root.node && (!newRoot.isDistributive || newRoot.checkType == root.checkType) {
                            root = newRoot
                            continue
                        }
                        if case let (newRoot, newRootMapper) = getTailRecursionRoot(falseType, mapper), newRoot.exists {
                            root = newRoot
                            mapper = newRootMapper
                            alias = .none
                            if newRoot.alias.exists {
                                tailCount += 1
                            }
                            continue
                        }
                    }
                    result = instantiateType(falseType, mapper)
                    break
                }
                // Return trueType for a definitely true extends check. We check instantiations of the two
                // types with type parameters mapped to their restrictive form, i.e. a form of the type parameter
                // that has no constraint. This ensures that, for example, the type
                //   type Foo<T extends { x: any }> = T extends { x: string } ? string : number
                // doesn't immediately resolve to 'string' instead of being deferred.
                if inferredExtendsType.flags.has(.anyOrUnknown) || isTypeAssignableTo(getRestrictiveInstantiation(checkType), getRestrictiveInstantiation(inferredExtendsType)) {
                    let trueType = getTypeFromTypeNode(root.node.trueType)
                    let trueMapper = combinedMapper.or(mapper)
                    if case let (newRoot, newRootMapper) = getTailRecursionRoot(trueType, trueMapper), newRoot.exists {
                        root = newRoot
                        mapper = newRootMapper
                        alias = .none
                        if newRoot.alias.exists {
                            tailCount += 1
                        }
                        continue
                    }
                    result = instantiateType(trueType, trueMapper)
                    break
                }
            }
            // Return a deferred type for a check that is neither definitely true nor definitely false
            result = newConditionalType(root, mapper, combinedMapper)
            if alias.exists {
                result.alias = alias
            } else {
                result.alias = instantiateTypeAlias(root.alias, mapper)
            }
            break
        }
        if extraTypes.exists {
            return getUnionType(extraTypes.appending(result))
        }
        return result
    }

    // We tail-recurse for generic conditional types that (a) have not already been evaluated and cached, and
    // (b) are non distributive, have a check type that is unaffected by instantiation, or have a non-union check
    // type. Note that recursion is possible only through aliased conditional types, so we only increment the tail
    // recursion counter for those.
    func getTailRecursionRoot(_ newType: Type, _ newMapper: Mapper) -> (ConditionalRoot, Mapper) {
        if newType.flags.has(.conditional) && newMapper.exists {
            let newRoot = newType.root
            if !newRoot.outerTypeParameters.isEmpty {
                let typeParamMapper = combineTypeMappers(newType.mapper, newMapper)
                let typeArguments = newRoot.outerTypeParameters.mapped({ map($0, with: typeParamMapper) })
                let newRootMapper = newTypeMapper(newRoot.outerTypeParameters, typeArguments)
                var newCheckType: Type = .none
                if newRoot.isDistributive {
                    newCheckType = getMappedType(newRoot.checkType, newRootMapper)
                }
                if newCheckType.isNone || newCheckType == newRoot.checkType || !newCheckType.flags.has(.union | .never) {
                    return (newRoot, newRootMapper)
                }
            }
        }
        return (.none, .none)
    }

    func isSimpleTupleType(_ node: Node) -> Bool {
        return node.kind == .tupleType && !node.elements.nodes.isEmpty && !node.elements.nodes.some({ e in e.kind == .optionalType || e.kind == .restType || e.kind == .namedTupleMember && (e.questionToken.exists || e.asNamedTupleMember.dotDotDotToken.exists) })
    }

    func isDeferredType(_ t: Type, _ checkTuples: Bool) -> Bool {
        return isGenericType(t) || checkTuples && isTupleType(t) && getElementTypes(t).some(isGenericType)
    }

    func getPermissiveInstantiation(_ t: Type) -> Type {
        if t.flags.has(.primitive | .anyOrUnknown | .never) {
            return t
        }
        let key = CachedTypeKey(kind: .permissiveInstantiation, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached
        }
        let result = instantiateType(t, permissiveMapper)
        cachedTypes[key] = result
        return result
    }

    func getRestrictiveInstantiation(_ t: Type) -> Type {
        if t.flags.has(.primitive | .anyOrUnknown | .never) {
            return t
        }
        let key = CachedTypeKey(kind: .restrictiveInstantiation, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached
        }
        let result = instantiateType(t, restrictiveMapper)
        cachedTypes[key] = result
        // We set the following so we don't attempt to set the restrictive instance of a restrictive instance
        // which is redundant - we'll produce new type identities, but all type params have already been mapped.
        // This also gives us a way to detect restrictive instances upon comparisons and _disable_ the "distributeive constraint"
        // assignability check for them, which is distinctly unsafe, as once you have a restrctive instance, all the type parameters
        // are constrained to `unknown` and produce tons of false positives/negatives!
        cachedTypes[CachedTypeKey(kind: .restrictiveInstantiation, typeId: result.id)] = result
        return result
    }

    func getRestrictiveTypeParameter(_ t: Type) -> Type {
        if t.constraint.isNone && getConstraintDeclaration(t).isNone || t.constraint == noConstraintType {
            return t
        }
        let key = CachedTypeKey(kind: .restrictiveTypeParameter, typeId: t.id)
        if case let cached = cachedTypes[key], cached.exists {
            return cached
        }
        let result = newTypeParameter(t.symbol)
        result.constraint = noConstraintType
        cachedTypes[key] = result
        return result
    }

    func restrictiveMapperWorker(_ t: Type) -> Type {
        if t.flags.has(.typeParameter) {
            return getRestrictiveTypeParameter(t)
        }
        return t
    }

    func permissiveMapperWorker(_ t: Type) -> Type {
        if t.flags.has(.typeParameter) {
            return wildcardType
        }
        return t
    }

    func getTrueTypeFromConditionalType(_ t: Type) -> Type {
        let d = t
        if d.trueType.isNone {
            d.trueType = instantiateType(getTypeFromTypeNode(d.root.node.trueType), d.mapper)
        }
        return d.trueType
    }

    func getFalseTypeFromConditionalType(_ t: Type) -> Type {
        let d = t
        if d.falseType.isNone {
            d.falseType = instantiateType(getTypeFromTypeNode(d.root.node.falseType), d.mapper)
        }
        return d.falseType
    }

    func getInferredTrueTypeFromConditionalType(_ t: Type) -> Type {
        let d = t
        if d.inferredTrueType.isNone {
            if d.combinedMapper.exists {
                d.inferredTrueType = instantiateType(getTypeFromTypeNode(d.root.node.trueType), d.combinedMapper)
            } else {
                d.inferredTrueType = getTrueTypeFromConditionalType(t)
            }
        }
        return d.inferredTrueType
    }

    func getTypeFromInferTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            links.resolvedType = getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(node.asInferTypeNode.typeParameter))
        }
        return links.resolvedType
    }

    func getTypeFromImportTypeNode(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let n = node.asImportTypeNode
            if !isLiteralImportTypeNode(node) {
                error(n.argument, .string_literal_expected)
                symbolNodeLinks.get(node).resolvedSymbol = unknownSymbol
                links.resolvedType = errorType
                return links.resolvedType
            }
            let targetMeaning: SymbolFlags = n.isTypeOf ? .value : .type
            // TODO: Future work: support unions/generics/whatever via a deferred import-type
            let innerModuleSymbol = resolveExternalModuleName(node, n.argument.asLiteralTypeNode.literal, false, getTypeFromImportAttributes(getImportAttributes(node)))
            if innerModuleSymbol.isNone {
                symbolNodeLinks.get(node).resolvedSymbol = unknownSymbol
                links.resolvedType = errorType
                return links.resolvedType
            }
            let moduleSymbol = resolveExternalModuleSymbol(innerModuleSymbol, false)
            if !n.qualifier.isMissing {
                let nameChain = getIdentifierChain(n.qualifier)
                var currentNamespace = moduleSymbol
                for (i, current) in nameChain.enumerated() {
                    var meaning = SymbolFlags.namespace
                    if i == nameChain.count - 1 {
                        meaning = targetMeaning
                    }
                    // typeof a.b.c is normally resolved using `checkExpression` which in turn defers to `checkQualifiedName`
                    // That, in turn, ultimately uses `getPropertyOfType` on the type of the symbol, which differs slightly from
                    // the `exports` lookup process that only looks up namespace members which is used for most type references
                    let mergedResolvedSymbol = getMergedSymbol(resolveSymbol(currentNamespace))
                    var symbolFromVariable: Symbol = .none
                    var symbolFromModule: Symbol = .none
                    if n.isTypeOf {
                        symbolFromVariable = getPropertyOfTypeEx(getTypeOfSymbol(mergedResolvedSymbol), current.text, false, true)
                    } else {
                        symbolFromModule = getSymbol(getExportsOfSymbol(mergedResolvedSymbol), current.text, meaning)
                        if symbolFromModule.isNone {
                            // a CommonJS module might have typedefs exported alongside an export=
                            // !!!
                            let immediateModuleSymbol = resolveExternalModuleSymbol(innerModuleSymbol, true)
                            if immediateModuleSymbol.exists && immediateModuleSymbol.declarationList.some({ d in getAssignmentDeclarationKind(d) == .moduleExports }) {
                                symbolFromModule = getSymbol(getExportsOfSymbol(immediateModuleSymbol.parent), current.text, meaning)
                            }
                        }
                    }
                    let next = symbolFromModule.or(symbolFromVariable)
                    if next.isNone {
                        error(current, .namespace_0_has_no_exported_member_1, [.string(getFullyQualifiedName(currentNamespace, .none)), .string(declarationNameToString(current))])
                        links.resolvedType = errorType
                        return links.resolvedType
                    }
                    symbolNodeLinks.get(current).resolvedSymbol = next
                    symbolNodeLinks.get(current.parent).resolvedSymbol = next
                    currentNamespace = next
                }
                links.resolvedType = resolveImportSymbolType(node, currentNamespace, targetMeaning)
            } else {
                if getSymbolFlags(moduleSymbol).has(targetMeaning) {
                    links.resolvedType = resolveImportSymbolType(node, moduleSymbol, targetMeaning)
                } else {
                    let message: Message! = targetMeaning == .value ? .module_0_does_not_refer_to_a_value_but_is_used_as_a_value_here : .module_0_does_not_refer_to_a_type_but_is_used_as_a_type_here_Did_you_mean_typeof_import_0
                    error(node, message, [.string(n.argument.asLiteralTypeNode.literal.text)])
                    symbolNodeLinks.get(node).resolvedSymbol = unknownSymbol
                    links.resolvedType = errorType
                }
            }
        }
        return links.resolvedType
    }

    func getIdentifierChain(_ node: Node) -> Slice<Node> {
        if node.kind == .identifier {
            return .of(node)
        }
        return getIdentifierChain(node.asQualifiedName.left).appending(node.asQualifiedName.right)
    }

    func resolveImportSymbolType(_ node: Node, _ symbol: Symbol, _ meaning: SymbolFlags) -> Type {
        let resolvedSymbol = resolveSymbol(symbol)
        symbolNodeLinks.get(node).resolvedSymbol = resolvedSymbol
        if meaning == .value {
            // intentionally doesn't use resolved symbol so type is cached as expected on the alias
            return getInstantiationExpressionType(getTypeOfSymbol(symbol), node)
        }
        // getTypeReferenceType doesn't handle aliases - it must get the resolved symbol
        return getTypeReferenceType(node, resolvedSymbol)
    }
}
