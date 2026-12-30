extension Checker {
    func getIndexType(_ t: Type) -> Type {
        return getIndexTypeEx(t, .none)
    }

    func getIndexTypeEx(_ t: Type, _ indexFlags: IndexFlags) -> Type {
        var t = t
        t = getReducedType(t)
        if isNoInferType(t) {
            return getNoInferType(getIndexTypeEx(t.baseType, indexFlags))
        } else if shouldDeferIndexType(t, indexFlags) {
            return getIndexTypeForGenericType(t, indexFlags)
        } else if t.flags.has(.union) {
            return getIntersectionType(t.types.mapped({ t in getIndexTypeEx(t, indexFlags) }))
        } else if t.flags.has(.intersection) {
            return getUnionType(t.types.mapped({ t in getIndexTypeEx(t, indexFlags) }))
        } else if t.objectFlags.has(.mapped) {
            return getIndexTypeForMappedType(t, indexFlags)
        } else if t == wildcardType {
            return wildcardType
        } else if t.flags.has(.unknown) {
            return neverType
        } else if t.flags.has(.any | .never) {
            return stringNumberSymbolType
        }
        let include: TypeFlags = (indexFlags.has(.noIndexSignatures) ? .stringLiteral : .stringLike) | (indexFlags.has(.stringsOnly) ? .none : .numberLike | .esSymbolLike)
        return getLiteralTypeFromProperties(t, include, indexFlags == .none)
    }

    func getExtractStringType(_ t: Type) -> Type {
        let extractTypeAlias = getGlobalExtractSymbol()
        if extractTypeAlias.exists {
            return getTypeAliasInstantiation(extractTypeAlias, .of(t, stringType), .none)
        }
        return stringType
    }

    func getLiteralTypeFromProperties(_ t: Type, _ include: TypeFlags, _ includeOrigin: Bool) -> Type {
        let key = PropertiesTypesKey(typeId: t.id, include: include, includeOrigin: includeOrigin)
        if case let (cached, ok) = propertiesTypes.lookup(key), ok {
            return cached
        }
        var origin: Type = .none
        if includeOrigin && t.objectFlags.has(.classOrInterface | .reference) || t.alias.exists {
            origin = newIndexType(t, .none)
        }
        let props = getLayoutPropertiesOfType(t)
        let indexInfos = getIndexInfosOfType(t)
        var types = Slice<Type>(capacity: props.count + indexInfos.count)
        for prop in props {
            types.append(getLiteralTypeFromProperty(prop, include, false))
        }
        for info in indexInfos {
            if info != enumNumberIndexInfo && isKeyTypeIncluded(info.keyType, include) {
                if info.keyType == stringType && include.has(.number) {
                    types.append(stringOrNumberType)
                } else {
                    types.append(info.keyType)
                }
            }
        }
        let result = getUnionTypeEx(types, .literal, .none, origin)
        propertiesTypes[key] = result
        return result
    }

    func getLiteralTypeFromProperty(_ prop: Symbol, _ include: TypeFlags, _ includeNonPublic: Bool) -> Type {
        if includeNonPublic || !getDeclarationModifierFlagsFromSymbol(prop).has(.nonPublicAccessibilityModifier) {
            var t = valueSymbolLinks.get(getLateBoundSymbol(prop)).nameType
            if t.isNone {
                if prop.name == SymbolName.default {
                    t = getStringLiteralType(Text("default"))
                } else {
                    let name = getNameOfDeclaration(prop.valueDeclaration)
                    if name.exists {
                        t = getLiteralTypeFromPropertyName(name)
                    }
                    if t.isNone && !isKnownSymbol(prop) {
                        t = getStringLiteralType(symbolName(prop))
                    }
                }
            }
            if t.exists && t.flags.has(include) {
                return t
            }
        }
        return neverType
    }

    func getLiteralTypeFromPropertyName(_ name: Node) -> Type {
        if name.kind == .privateIdentifier {
            return neverType
        }
        if name.kind == .numericLiteral {
            return getRegularTypeOfLiteralType(checkExpression(name))
        }
        if name.kind == .computedPropertyName {
            return getRegularTypeOfLiteralType(checkComputedPropertyName(name))
        }
        let propertyName = getPropertyNameForPropertyNameNode(name)
        if propertyName != SymbolName.missing {
            return getStringLiteralType(propertyName)
        }
        if isExpression(name) {
            return getRegularTypeOfLiteralType(checkExpression(name))
        }
        return neverType
    }

    func isKeyTypeIncluded(_ keyType: Type, _ include: TypeFlags) -> Bool {
        return keyType.flags.has(include) || keyType.flags.has(.intersection) && keyType.types.some({ t in isKeyTypeIncluded(t, include) })
    }

    @discardableResult
    func checkComputedPropertyName(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            links.resolvedType = circularConstraintType
            if isInvalidComputedPropertyName(node) {
                links.resolvedType = errorType
                return links.resolvedType
            }
            links.resolvedType = getRegularTypeOfLiteralType(checkExpression(node.expression))
            // This will allow types number, string, symbol or any. It will also allow enums, the unknown
            // type, and any union of these types (like string | number).
            if links.resolvedType.flags.has(.nullable) || !isTypeAssignableToKind(links.resolvedType, .stringLike | .numberLike | .esSymbolLike) && !isTypeAssignableTo(links.resolvedType, stringNumberSymbolType) {
                error(node, .a_computed_property_name_must_be_of_type_string_number_symbol_or_any)
            }
        }
        return links.resolvedType
    }

    func isNoInferType(_ t: Type) -> Bool {
        // A NoInfer<T> type is represented as a substitution type with a TypeFlags.Unknown constraint.
        return t.flags.has(.substitution) && t.substitutionConstraint.flags.has(.unknown)
    }

    func getSubstitutionIntersection(_ t: Type) -> Type {
        if isNoInferType(t) {
            return t.baseType
        }
        return getIntersectionType(.of(t.substitutionConstraint, t.baseType))
    }

    func shouldDeferIndexType(_ t: Type, _ indexFlags: IndexFlags) -> Bool {
        return t.flags.has(.instantiableNonPrimitive) || isGenericTupleType(t) || isGenericMappedType(t) && getNameTypeFromMappedType(t).exists || t.flags.has(.union) && !indexFlags.has(.noReducibleCheck) && isGenericReducibleType(t) || t.flags.has(.intersection) && maybeTypeOfKind(t, .instantiable) && t.types.some(isEmptyAnonymousObjectType)
    }

    func getMappedTypeNameTypeKind(_ t: Type) -> MappedTypeNameTypeKind {
        let nameType = getNameTypeFromMappedType(t)
        if nameType.isNone {
            return .none
        }
        if isTypeAssignableTo(nameType, getTypeParameterFromMappedType(t)) {
            return .filtering
        }
        return .remapping
    }

    func getIndexTypeForGenericType(_ t: Type, _ indexFlags: IndexFlags) -> Type {
        let key = CachedTypeKey(kind: indexFlags.has(.stringsOnly) ? .stringIndexType : .indexType, typeId: t.id)
        if case let indexType = cachedTypes[key], indexType.exists {
            return indexType
        }
        let indexType = newIndexType(t, indexFlags & .stringsOnly)
        cachedTypes[key] = indexType
        return indexType
    }

    // This roughly mirrors `resolveMappedTypeMembers` in the nongeneric case, except only reports a union of the keys calculated,
    // rather than manufacturing the properties. We can't just fetch the `constraintType` since that would ignore mappings
    // and mapping the `constraintType` directly ignores how mapped types map _properties_ and not keys (thus ignoring subtype
    // reduction in the constraintType) when possible.
    // @param noIndexSignatures Indicates if _string_ index signatures should be elided. (other index signatures are always reported)
    func getIndexTypeForMappedType(_ t: Type, _ indexFlags: IndexFlags) -> Type {
        let typeParameter = getTypeParameterFromMappedType(t)
        let constraintType = getConstraintTypeFromMappedType(t)
        let nameType = getNameTypeFromMappedType(t.target.or(t))
        if nameType.isNone && !indexFlags.has(.noIndexSignatures) {
            // no mapping and no filtering required, just quickly bail to returning the constraint in the common case
            return constraintType
        }
        var keyTypes: Slice<Type> = .none
        func addMemberForKeyType(_ keyType: Type) {
            var propNameType = keyType
            if nameType.exists {
                propNameType = instantiateType(nameType, appendTypeMapping(t.mapper, typeParameter, keyType))
            }
            // `keyof` currently always returns `string | number` for concrete `string` index signatures - the below ternary keeps that behavior for mapped types
            // See `getLiteralTypeFromProperties` where there's a similar ternary to cause the same behavior.
            keyTypes.append(propNameType == stringType ? stringOrNumberType : propNameType)
        }
        // Calling getApparentType on the `T` of a `keyof T` in the constraint type of a generic mapped type can
        // trigger a circularity. For example, `T extends { [P in keyof T & string as Captitalize<P>]: any }` is
        // a circular definition. For this reason, we only eagerly manifest the keys if the constraint is non-generic.
        if isGenericIndexType(constraintType) {
            if isMappedTypeWithKeyofConstraintDeclaration(t) {
                // We have a generic index and a homomorphic mapping and a key remapping - we need to defer
                // the whole `keyof whatever` for later since it's not safe to resolve the shape of modifier type.
                return getIndexTypeForGenericType(t, indexFlags)
            }
            // Include the generic component in the resulting type.
            forEachType(constraintType, addMemberForKeyType)
        } else if isMappedTypeWithKeyofConstraintDeclaration(t) {
            let modifiersType = getApparentType(getModifiersTypeFromMappedType(t))
            // The 'T' in 'keyof T'
            forEachMappedTypePropertyKeyTypeAndIndexSignatureKeyType(modifiersType, .stringOrNumberLiteralOrUnique, indexFlags.has(.stringsOnly), addMemberForKeyType)
        } else {
            forEachType(getLowerBoundOfKeyType(constraintType), addMemberForKeyType)
        }
        // We had to pick apart the constraintType to potentially map/filter it - compare the final resulting list with the
        // original constraintType, so we can return the union that preserves aliases/origin data if possible.
        var result: Type = .none
        if indexFlags.has(.noIndexSignatures) {
            result = filterType(getUnionType(keyTypes), { t in !t.flags.has(.any | .string) })
        } else {
            result = getUnionType(keyTypes)
        }
        if result.flags.has(.union) && constraintType.flags.has(.union) && getTypeListKey(result.types) == getTypeListKey(constraintType.types) {
            return constraintType
        }
        return result
    }

    func getIndexedAccessType(_ objectType: Type, _ indexType: Type) -> Type {
        return getIndexedAccessTypeEx(objectType, indexType, .none, .none, .none)
    }

    func getIndexedAccessTypeEx(_ objectType: Type, _ indexType: Type, _ accessFlags: AccessFlags, _ accessNode: Node, _ alias: TypeAlias) -> Type {
        var result = getIndexedAccessTypeOrUndefined(objectType, indexType, accessFlags, accessNode, alias)
        if result.isNone {
            result = accessNode.exists ? errorType : unknownType
        }
        return result
    }

    func getIndexedAccessTypeOrUndefined(_ objectType: Type, _ indexType: Type, _ accessFlags: AccessFlags, _ accessNode: Node, _ alias: TypeAlias) -> Type {
        var objectType = objectType
        var indexType = indexType
        var accessFlags = accessFlags
        if objectType == wildcardType || indexType == wildcardType {
            return wildcardType
        }
        objectType = getReducedType(objectType)
        // If the object type has a string index signature and no other members we know that the result will
        // always be the type of that index signature and we can simplify accordingly.
        if isStringIndexSignatureOnlyType(objectType) && !indexType.flags.has(.nullable) && isTypeAssignableToKind(indexType, .string | .number) {
            indexType = stringType
        }
        // In noUncheckedIndexedAccess mode, indexed access operations that occur in an expression in a read position and resolve to
        // an index signature have 'undefined' included in their type.
        if compilerOptions.noUncheckedIndexedAccess == .true && accessFlags.has(.expressionPosition) {
            accessFlags |= .includeUndefined
        }
        // If the index type is generic, or if the object type is generic and doesn't originate in an expression and
        // the operation isn't exclusively indexing the fixed (non-variadic) portion of a tuple type, we are performing
        // a higher-order index access where we cannot meaningfully access the properties of the object type. Note that
        // for a generic T and a non-generic K, we eagerly resolve T[K] if it originates in an expression. This is to
        // preserve backwards compatibility. For example, an element access 'this["foo"]' has always been resolved
        // eagerly using the constraint type of 'this' at the given location.
        if shouldDeferIndexedAccessType(objectType, indexType, accessNode) {
            if objectType.flags.has(.anyOrUnknown) {
                return objectType
            }
            // Defer the operation by creating an indexed access type.
            let persistentAccessFlags = accessFlags & .persistent
            let key = getIndexedAccessKey(objectType, indexType, persistentAccessFlags, alias)
            var t = indexedAccessTypes[key]
            if t.isNone {
                t = newIndexedAccessType(objectType, indexType, persistentAccessFlags)
                t.alias = alias
                indexedAccessTypes[key] = t
            }
            return t
        }
        // In the following we resolve T[K] to the type of the property in T selected by K.
        // We treat boolean as different from other unions to improve errors;
        // skipping straight to getPropertyTypeForIndexType gives errors with 'boolean' instead of 'true'.
        let apparentObjectType = getReducedApparentType(objectType)
        if indexType.flags.has(.union) && !indexType.flags.has(.boolean) {
            var propTypes: Slice<Type> = .none
            var wasMissingProp = false
            for t in indexType.types {
                let propType = getPropertyTypeForIndexType(objectType, apparentObjectType, t, indexType, accessNode, accessFlags | (wasMissingProp ? .suppressNoImplicitAnyError : .none))
                if propType.exists {
                    propTypes.append(propType)
                } else if accessNode.isNone {
                    // If there's no error node, we can immediately stop, since error reporting is off
                    return .none
                } else {
                    // Otherwise we set a flag and return at the end of the loop so we still mark all errors
                    wasMissingProp = true
                }
            }
            if wasMissingProp {
                return .none
            }
            if accessFlags.has(.writing) {
                return getIntersectionTypeEx(propTypes, .none, alias)
            }
            return getUnionTypeEx(propTypes, .literal, alias, .none)
        }
        return getPropertyTypeForIndexType(objectType, apparentObjectType, indexType, indexType, accessNode, accessFlags | .cacheSymbol | .reportDeprecated)
    }

    func getPropertyTypeForIndexType(_ originalObjectType: Type, _ objectType: Type, _ indexType: Type, _ fullIndexType: Type, _ accessNode: Node, _ accessFlags: AccessFlags) -> Type {
        var accessExpression: Node = .none
        if accessNode.exists && accessNode.kind == .elementAccessExpression {
            accessExpression = accessNode
        }
        var propName: Text = .none
        var hasPropName: Bool = false
        if !(accessNode.exists && accessNode.kind == .privateIdentifier) {
            propName = getPropertyNameFromIndex(indexType, accessNode)
            hasPropName = propName != SymbolName.missing
        }
        if hasPropName {
            if accessFlags.has(.contextual) {
                var t = getTypeOfPropertyOfContextualType(objectType, propName)
                if t.isNone {
                    t = anyType
                }
                return t
            }
            let prop = getPropertyOfType(objectType, propName)
            if prop.exists {
                if accessFlags.has(.reportDeprecated) && accessNode.exists && !prop.declarationList.isEmpty && isDeprecatedSymbol(prop) && isUncalledFunctionReference(accessNode, prop) {
                    var deprecatedNode: Node = .none
                    if accessExpression.exists {
                        deprecatedNode = accessExpression.asElementAccessExpression.argumentExpression
                    } else if accessNode.kind == .indexedAccessType {
                        deprecatedNode = accessNode.asIndexedAccessTypeNode.indexType
                    } else {
                        deprecatedNode = accessNode
                    }
                    addDeprecatedSuggestion(deprecatedNode, prop.declarationList, propName)
                }
                if accessExpression.exists {
                    markPropertyAsReferenced(prop, accessExpression, isSelfTypeAccess(accessExpression.expression, objectType.symbol))
                    if isAssignmentToReadonlyEntity(accessExpression, prop, getAssignmentTargetKind(accessExpression)) {
                        error(accessExpression.asElementAccessExpression.argumentExpression, .cannot_assign_to_0_because_it_is_a_read_only_property, [.string(symbolToString(prop))])
                        return .none
                    }
                    if accessFlags.has(.cacheSymbol) {
                        symbolNodeLinks.get(accessNode).resolvedSymbol = prop
                    }
                    if isThisPropertyAccessInConstructor(accessExpression, prop) {
                        return autoType
                    }
                }
                var propType: Type = .none
                if accessFlags.has(.writing) {
                    propType = getWriteTypeOfSymbol(prop)
                } else {
                    propType = getTypeOfSymbol(prop)
                }
                if accessExpression.exists && getAssignmentTargetKind(accessExpression) != .definite {
                    return getFlowTypeOfReference(accessExpression, propType)
                } else if accessNode.exists && accessNode.kind == .indexedAccessType && containsMissingType(propType) {
                    return getUnionType(.of(propType, undefinedType))
                } else {
                    return propType
                }
            }
            if everyType(objectType, isTupleType) && TSwift.isNumericName(propName) {
                let index = Double(javaScript: propName)
                if accessNode.exists && everyType(objectType, { t in !t.targetTupleType.combinedFlags.has(.variable) }) && !accessFlags.has(.allowMissing) {
                    let indexNode = getIndexNodeForAccessExpression(accessNode)
                    if isTupleType(objectType) {
                        if index < 0 {
                            error(indexNode, .a_tuple_type_cannot_be_indexed_with_a_negative_value)
                            return undefinedType
                        }
                        error(indexNode, .tuple_type_0_of_length_1_has_no_element_at_index_2, [.string(typeToString(objectType)), .number(getTypeReferenceArity(objectType)), .string(propName)])
                    } else {
                        error(indexNode, .property_0_does_not_exist_on_type_1, [.string(propName), .string(typeToString(objectType))])
                    }
                }
                if index >= 0 {
                    errorIfWritingToReadonlyIndex(getIndexInfoOfType(objectType, numberType), objectType, accessExpression)
                    return getTupleElementTypeOutOfStartCount(objectType, index, accessFlags.has(.includeUndefined) ? missingType : .none)
                }
            }
        }
        if !indexType.flags.has(.nullable) && isTypeAssignableToKind(indexType, .stringLike | .numberLike | .esSymbolLike) {
            if objectType.flags.has(.any | .never) {
                return objectType
            }
            // If no index signature is applicable, we default to the string index signature. In effect, this means the string
            // index signature applies even when accessing with a symbol-like type.
            var indexInfo = getApplicableIndexInfo(objectType, indexType)
            if indexInfo.isNone {
                indexInfo = getIndexInfoOfType(objectType, stringType)
            }
            if indexInfo.exists {
                if accessFlags.has(.noIndexSignatures) && indexInfo.keyType != numberType {
                    if accessExpression.exists {
                        if accessFlags.has(.writing) {
                            error(accessExpression, .type_0_is_generic_and_can_only_be_indexed_for_reading, [.string(typeToString(originalObjectType))])
                        } else {
                            error(accessExpression, .type_0_cannot_be_used_to_index_type_1, [.string(typeToString(indexType)), .string(typeToString(originalObjectType))])
                        }
                    }
                    return .none
                }
                if accessNode.exists && indexInfo.keyType == stringType && !isTypeAssignableToKind(indexType, .string | .number) {
                    let indexNode = getIndexNodeForAccessExpression(accessNode)
                    error(indexNode, .type_0_cannot_be_used_as_an_index_type, [.string(typeToString(indexType))])
                    if accessFlags.has(.includeUndefined) {
                        return getUnionType(.of(indexInfo.valueType, missingType))
                    } else {
                        return indexInfo.valueType
                    }
                }
                errorIfWritingToReadonlyIndex(indexInfo, objectType, accessExpression)
                // When accessing an enum object with its own type,
                // e.g. E[E.A] for enum E { A }, undefined shouldn't
                // be included in the result type
                if accessFlags.has(.includeUndefined) && !(objectType.symbol.exists && objectType.symbol.flags.has(.regularEnum | .constEnum) && (indexType.symbol.exists && indexType.flags.has(.enumLiteral) && getParentOfSymbol(indexType.symbol) == objectType.symbol)) {
                    return getUnionType(.of(indexInfo.valueType, missingType))
                }
                return indexInfo.valueType
            }
            if indexType.flags.has(.never) {
                return neverType
            }
            if isJSLiteralType(objectType) {
                return anyType
            }
            if accessExpression.exists && !isConstEnumObjectType(objectType) {
                if isObjectLiteralType(objectType) {
                    if noImplicitAny && indexType.flags.has(.stringLiteral | .numberLiteral) {
                        addDiagnostic(createDiagnosticForNode(accessExpression, .property_0_does_not_exist_on_type_1, [indexType.value, .string(typeToString(objectType))]))
                        return undefinedType
                    } else if indexType.flags.has(.number | .string) {
                        let types = properties(of: objectType).mapped({ prop in getTypeOfSymbol(prop) })
                        return getUnionType(types.appending(undefinedType))
                    }
                }
                if objectType.symbol == globalThisSymbol && hasPropName && globalThisSymbol.exports[propName].exists && globalThisSymbol.exports[propName].flags.has(.blockScoped) {
                    error(accessExpression, .property_0_does_not_exist_on_type_1, [.string(propName), .string(typeToString(objectType))])
                } else if noImplicitAny && !accessFlags.has(.suppressNoImplicitAnyError) {
                    if hasPropName && typeHasStaticProperty(propName, objectType) {
                        let typeName = typeToString(objectType)
                        error(accessExpression, .property_0_does_not_exist_on_type_1_Did_you_mean_to_access_the_static_member_2_instead, [.string(propName), .string(typeName), .string(typeName + Text("[") + getTextOfNode(accessExpression.asElementAccessExpression.argumentExpression) + Text("]"))])
                    } else if getIndexTypeOfType(objectType, numberType).exists {
                        error(accessExpression.asElementAccessExpression.argumentExpression, .element_implicitly_has_an_any_type_because_index_expression_is_not_of_type_number)
                    } else {
                        var suggestion: Text = .none
                        if hasPropName {
                            suggestion = getSuggestionForNonexistentProperty(propName, objectType)
                        }
                        if !suggestion.isEmpty {
                            error(accessExpression.asElementAccessExpression.argumentExpression, .property_0_does_not_exist_on_type_1_Did_you_mean_2, [.string(propName), .string(typeToString(objectType)), .string(suggestion)])
                        } else {
                            suggestion = getSuggestionForNonexistentIndexSignature(objectType, accessExpression, indexType)
                            if !suggestion.isEmpty {
                                error(accessExpression, .element_implicitly_has_an_any_type_because_type_0_has_no_index_signature_Did_you_mean_to_call_1, [.string(typeToString(objectType)), .string(suggestion)])
                            } else {
                                var diagnostic: Diagnostic!
                                if indexType.flags.has(.enumLiteral) {
                                    diagnostic = newDiagnosticForNode(accessExpression, .property_0_does_not_exist_on_type_1, [.string(Text("[") + typeToString(indexType) + Text("]")), .string(typeToString(objectType))])
                                } else if indexType.flags.has(.uniqueESSymbol) {
                                    let symbolName = getFullyQualifiedName(indexType.symbol, accessExpression)
                                    diagnostic = newDiagnosticForNode(accessExpression, .property_0_does_not_exist_on_type_1, [.string(Text("[") + symbolName + Text("]")), .string(typeToString(objectType))])
                                } else if indexType.flags.has(.stringLiteral) {
                                    diagnostic = newDiagnosticForNode(accessExpression, .property_0_does_not_exist_on_type_1, [indexType.value, .string(typeToString(objectType))])
                                } else if indexType.flags.has(.numberLiteral) {
                                    diagnostic = newDiagnosticForNode(accessExpression, .property_0_does_not_exist_on_type_1, [indexType.value, .string(typeToString(objectType))])
                                } else if indexType.flags.has(.number | .string) {
                                    diagnostic = newDiagnosticForNode(accessExpression, .no_index_signature_with_a_parameter_of_type_0_was_found_on_type_1, [.string(typeToString(indexType)), .string(typeToString(objectType))])
                                }
                                addDiagnostic(newDiagnosticChainForNode(diagnostic, accessExpression, .element_implicitly_has_an_any_type_because_expression_of_type_0_can_t_be_used_to_index_type_1, [.string(typeToString(fullIndexType)), .string(typeToString(objectType))]))
                            }
                        }
                    }
                }
                return .none
            }
        }
        if accessFlags.has(.allowMissing) && isObjectLiteralType(objectType) {
            return undefinedType
        }
        if isJSLiteralType(objectType) {
            return anyType
        }
        if accessNode.exists {
            let indexNode = getIndexNodeForAccessExpression(accessNode)
            if indexNode.kind != .bigIntLiteral && indexType.flags.has(.stringLiteral | .numberLiteral) {
                error(indexNode, .property_0_does_not_exist_on_type_1, [indexType.value, .string(typeToString(objectType))])
            } else if indexType.flags.has(.string | .number) {
                error(indexNode, .type_0_has_no_matching_index_signature_for_type_1, [.string(typeToString(objectType)), .string(typeToString(indexType))])
            } else {
                var typeString: Text = .none
                if indexNode.kind == .bigIntLiteral {
                    typeString = Text("bigint")
                } else {
                    typeString = typeToString(indexType)
                }
                error(indexNode, .type_0_cannot_be_used_as_an_index_type, [.string(typeString)])
            }
        }
        if isTypeAny(indexType) {
            return indexType
        }
        return .none
    }

    func typeHasStaticProperty(_ propName: Text, _ containingType: Type) -> Bool {
        if containingType.symbol.exists {
            let prop = getPropertyOfType(getTypeOfSymbol(containingType.symbol), propName)
            return prop.exists && prop.valueDeclaration.exists && isStatic(prop.valueDeclaration)
        }
        return false
    }

    func getSuggestionForNonexistentProperty(_ name: Text, _ containingType: Type) -> Text {
        let symbol = getSpellingSuggestionForName(name, getPropertiesOfType(containingType), .value)
        if symbol.exists {
            return symbol.name
        }
        return Text.none
    }

    func getSuggestionForNonexistentIndexSignature(_ objectType: Type, _ expr: Node, _ keyedType: Type) -> Text {
        // check if object type has setter or getter
        func hasProp(_ name: Text) -> Bool {
            let prop = getPropertyOfObjectType(objectType, name)
            if prop.exists {
                let s = getSingleCallSignature(getTypeOfSymbol(prop))
                return s.exists && getMinArgumentCount(s) >= 1 && isTypeAssignableTo(keyedType, getTypeAtPosition(s, 0))
            }
            return false
        }
        let suggestedMethod = isAssignmentTarget(expr) ? Text("set") : Text("get")
        if !hasProp(suggestedMethod) {
            return Text.none
        }
        let suggestion = tryGetPropertyAccessOrIdentifierToString(expr.expression)
        if suggestion.isEmpty {
            return suggestedMethod
        }
        return suggestion + Text(".") + suggestedMethod
    }

    func getSuggestedTypeForNonexistentStringLiteralType(_ source: Type, _ target: Type) -> Type {
        let candidates = target.types.filtered({ t in t.flags.has(.stringLiteral) })
        return spellingSuggestion(for: getStringLiteralValue(source), among: candidates, name: getStringLiteralValue, order: compareTypes, limit: 1000)
    }

    func errorIfWritingToReadonlyIndex(_ indexInfo: IndexInfo, _ objectType: Type, _ accessExpression: Node) {
        if indexInfo.exists && indexInfo.isReadonly && accessExpression.exists && (isAssignmentTarget(accessExpression) || isDeleteTarget(accessExpression)) {
            error(accessExpression, .index_signature_in_type_0_only_permits_reading, [.string(typeToString(objectType))])
        }
    }

    func isSelfTypeAccess(_ name: Node, _ parent: Symbol) -> Bool {
        return name.kind == .thisKeyword || parent.exists && isEntityNameExpression(name) && parent == getResolvedSymbol(getFirstIdentifier(name))
    }

    func isAssignmentToReadonlyEntity(_ expr: Node, _ symbol: Symbol, _ assignmentKind: AssignmentKind) -> Bool {
        if assignmentKind == .none {
            // no assignment means it doesn't matter whether the entity is readonly
            return false
        }
        if isAccessExpression(expr) {
            let node = expr.expression.skippingParentheses
            if node.kind == .identifier {
                let expressionSymbol = getResolvedSymbol(node)
                // CommonJS module.exports is never readonly
                if expressionSymbol.flags.has(.moduleExports) {
                    return false
                }
            }
        }
        if isReadonlySymbol(symbol) {
            // Allow assignments to readonly properties within constructors of the same class declaration.
            if symbol.flags.has(.property) && isAccessExpression(expr) && expr.expression.kind == .thisKeyword {
                // Look for if this is the constructor for the class that `symbol` is a property of.
                let ctor = getControlFlowContainer(expr)
                if ctor.isNone || !(ctor.kind == .constructor) {
                    return true
                }
                if symbol.valueDeclaration.exists {
                    let isAssignmentDeclaration = symbol.valueDeclaration.kind == .binaryExpression
                    let isLocalPropertyDeclaration = ctor.parent == symbol.valueDeclaration.parent
                    let isLocalParameterProperty = ctor == symbol.valueDeclaration.parent
                    let isLocalThisPropertyAssignment = isAssignmentDeclaration && symbol.parent.valueDeclaration == ctor.parent
                    let isLocalThisPropertyAssignmentConstructorFunction = isAssignmentDeclaration && symbol.parent.valueDeclaration == ctor
                    let isWriteableSymbol = isLocalPropertyDeclaration || isLocalParameterProperty || isLocalThisPropertyAssignment || isLocalThisPropertyAssignmentConstructorFunction
                    return !isWriteableSymbol
                }
            }
            return true
        }
        if isAccessExpression(expr) {
            // references through namespace import should be readonly
            let node = expr.expression.skippingParentheses
            if node.kind == .identifier {
                let expressionSymbol = getResolvedSymbol(node)
                if expressionSymbol.flags.has(.alias) {
                    let declaration = getDeclarationOfAliasSymbol(expressionSymbol)
                    return declaration.exists && declaration.kind == .namespaceImport
                }
            }
        }
        return false
    }

    func isThisPropertyAccessInConstructor(_ node: Node, _ prop: Symbol) -> Bool {
        var constructor: Node = .none
        if case let (kind, location) = isConstructorDeclaredThisProperty(prop), kind == .constructor {
            constructor = location
        } else if isThisProperty(node) && isAutoTypedProperty(prop) {
            constructor = getDeclaringConstructor(prop)
        }
        return TSwift.getThisContainer(node, true, false) == constructor
    }

    func isAutoTypedProperty(_ symbol: Symbol) -> Bool {
        // A property is auto-typed when its declaration has no type annotation or initializer and we're in
        // noImplicitAny mode or a .js file.
        let declaration = symbol.valueDeclaration
        return declaration.exists && declaration.kind == .propertyDeclaration && declaration.type.isNone && declaration.initializer.isNone && noImplicitAny
    }

    func getDeclaringConstructor(_ symbol: Symbol) -> Node {
        for declaration in symbol.declarationList {
            let container = TSwift.getThisContainer(declaration, false, false)
            if container.exists && container.kind == .constructor {
                return container
            }
        }
        return .none
    }

    func getPropertyNameFromIndex(_ indexType: Type, _ accessNode: Node) -> Text {
        if isTypeUsableAsPropertyName(indexType) {
            return getPropertyNameFromType(indexType)
        }
        if accessNode.exists && isPropertyName(accessNode) {
            return getPropertyNameForPropertyNameNode(accessNode)
        }
        return SymbolName.missing
    }

    func isStringIndexSignatureOnlyType(_ t: Type) -> Bool {
        return t.flags.has(.object) && !t.objectFlags.has(.classOrInterface | .reference) && !isGenericMappedType(t) && getPropertyCountOfType(t) == 0 && getIndexInfosOfType(t).count == 1 && getIndexInfoOfType(t, stringType).exists || t.flags.has(.unionOrIntersection) && t.types.every(isStringIndexSignatureOnlyType)
    }

    func shouldDeferIndexedAccessType(_ objectType: Type, _ indexType: Type, _ accessNode: Node) -> Bool {
        if isGenericIndexType(indexType) {
            return true
        }
        if accessNode.exists && !(accessNode.kind == .indexedAccessType) {
            return isGenericTupleType(objectType) && !indexTypeLessThan(indexType, getTotalFixedElementCount(objectType.targetTupleType))
        }
        return isGenericObjectType(objectType) && !(isTupleType(objectType) && indexTypeLessThan(indexType, getTotalFixedElementCount(objectType.targetTupleType))) || isGenericReducibleType(objectType)
    }

    func getNoInferType(_ t: Type) -> Type {
        if isNoInferTargetType(t) {
            return getOrCreateSubstitutionType(t, unknownType)
        }
        return t
    }

    func isNoInferTargetType(_ t: Type) -> Bool {
        // This is effectively a more conservative and predictable form of couldContainTypeVariables. We want to
        // preserve NoInfer<T> only for types that could contain type variables, but we don't want to exhaustively
        // examine all object type members.
        return t.flags.has(.unionOrIntersection) && t.types.some(isNoInferTargetType) || t.flags.has(.substitution) && !isNoInferType(t) && isNoInferTargetType(t.baseType) || t.flags.has(.object) && !isEmptyAnonymousObjectType(t) || t.flags.has(.instantiable & ~.substitution) && !isPatternLiteralType(t)
    }

    func getSubstitutionType(_ baseType: Type, _ constraint: Type) -> Type {
        if constraint.flags.has(.anyOrUnknown) || constraint == baseType || baseType.flags.has(.any) {
            return baseType
        }
        return getOrCreateSubstitutionType(baseType, constraint)
    }

    func getOrCreateSubstitutionType(_ baseType: Type, _ constraint: Type) -> Type {
        let key = SubstitutionTypeKey(baseId: baseType.id, constraintId: constraint.id)
        if case let cached = substitutionTypes[key], cached.exists {
            return cached
        }
        let result = newSubstitutionType(baseType, constraint)
        substitutionTypes[key] = result
        return result
    }
}
