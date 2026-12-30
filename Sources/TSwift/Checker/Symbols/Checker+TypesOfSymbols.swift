extension Checker {
    func getTypeOfSymbolWithDeferredType(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            let deferred = deferredSymbolLinks.get(symbol)
            if deferred.parent.flags.has(.union) {
                links.resolvedType = getUnionType(deferred.constituents)
            } else {
                links.resolvedType = getIntersectionType(deferred.constituents)
            }
        }
        return links.resolvedType
    }

    func getWriteTypeOfSymbolWithDeferredType(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.writeType.isNone {
            let deferred = deferredSymbolLinks.get(symbol)
            if !deferred.writeConstituents.isEmpty {
                if deferred.parent.flags.has(.union) {
                    links.writeType = getUnionType(deferred.writeConstituents)
                } else {
                    links.writeType = getIntersectionType(deferred.writeConstituents)
                }
            } else {
                links.writeType = getTypeOfSymbolWithDeferredType(symbol)
            }
        }
        return links.writeType
    }

    // Distinct write types come only from set accessors, but synthetic union and intersection
    // properties deriving from set accessors will either pre-compute or defer the union or
    // intersection of the writeTypes of their constituents.
    func getWriteTypeOfSymbol(_ symbol: Symbol) -> Type {
        if symbol.checkFlags.has(.syntheticProperty) {
            if symbol.checkFlags.has(.deferredType) {
                return getWriteTypeOfSymbolWithDeferredType(symbol)
            }
            let links = valueSymbolLinks.get(symbol)
            return links.writeType.or(links.resolvedType)
        }
        if symbol.flags.has(.property) {
            return removeMissingType(getTypeOfSymbol(symbol), symbol.flags.has(.optional))
        }
        if symbol.flags.has(.accessor) {
            if symbol.checkFlags.has(.instantiated) {
                return getWriteTypeOfInstantiatedSymbol(symbol)
            }
            return getWriteTypeOfAccessors(symbol)
        }
        return getTypeOfSymbol(symbol)
    }

    func getTypeOfSymbolAtLocation(_ symbol: Symbol, _ location: Node) -> Type {
        var symbol = symbol
        var location = location
        symbol = getExportSymbolOfValueSymbolIfExported(symbol)
        if location.exists {
            // If we have an identifier or a property access at the given location, if the location is
            // an dotted name expression, and if the location is not an assignment target, obtain the type
            // of the expression (which will reflect control flow analysis). If the expression indeed
            // resolved to the given symbol, return the narrowed type.
            if (location.kind == .identifier || location.kind == .privateIdentifier) && !(isJsxTagName(location) || location.parent.kind == .jsxAttribute || location.parent.kind == .jsxNamespacedName) {
                if isRightSideOfQualifiedNameOrPropertyAccess(location) {
                    location = location.parent
                }
                if isExpressionNode(location) && (!isAssignmentTarget(location) || isWriteAccess(location)) {
                    var t: Type = .none
                    if isWriteAccess(location) && location.kind == .propertyAccessExpression {
                        t = checkPropertyAccessExpression(location, .normal, true)
                    } else {
                        t = getTypeOfExpression(location)
                    }
                    if getExportSymbolOfValueSymbolIfExported(symbolNodeLinks.get(location).resolvedSymbol) == symbol {
                        return removeOptionalTypeMarker(t)
                    }
                }
            }
            if isDeclarationName(location) && location.parent.kind == .setAccessor && getAnnotatedAccessorTypeNode(location.parent).exists {
                return getWriteTypeOfAccessors(location.parent.symbol)
            }
            // The location isn't a reference to the given symbol, meaning we're being asked
            // a hypothetical question of what type the symbol would have if there was a reference
            // to it at the given location. Since we have no control flow information for the
            // hypothetical reference (control flow information is created and attached by the
            // binder), we simply return the declared type of the symbol.
            if isRightSideOfAccessExpression(location) && isWriteAccess(location.parent) {
                return getWriteTypeOfSymbol(symbol)
            }
        }
        return getNonMissingTypeOfSymbol(symbol)
    }

    @discardableResult
    func getTypeOfSymbol(_ symbol: Symbol) -> Type {
        if symbol.checkFlags.has(.deferredType) {
            return getTypeOfSymbolWithDeferredType(symbol)
        }
        if symbol.checkFlags.has(.instantiated) {
            return getTypeOfInstantiatedSymbol(symbol)
        }
        if symbol.checkFlags.has(.mapped) {
            return getTypeOfMappedSymbol(symbol)
        }
        if symbol.checkFlags.has(.reverseMapped) {
            return getTypeOfReverseMappedSymbol(symbol)
        }
        if symbol.flags.has(.accessor) {
            return getTypeOfAccessors(symbol)
        }
        if symbol.flags.has(.variable | .property) {
            return getTypeOfVariableOrParameterOrProperty(symbol)
        }
        if symbol.flags.has(.function | .method | .class | .enum | .valueModule) {
            return getTypeOfFuncClassEnumModule(symbol)
        }
        if symbol.flags.has(.enumMember) {
            return getTypeOfEnumMember(symbol)
        }
        if symbol.flags.has(.alias) {
            return getTypeOfAlias(symbol)
        }
        return errorType
    }

    func getNonMissingTypeOfSymbol(_ symbol: Symbol) -> Type {
        return removeMissingType(getTypeOfSymbol(symbol), symbol.flags.has(.optional))
    }

    func getTypeOfInstantiatedSymbol(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            links.resolvedType = instantiateType(getTypeOfSymbol(links.target), links.mapper)
        }
        return links.resolvedType
    }

    func getWriteTypeOfInstantiatedSymbol(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.writeType.isNone {
            links.writeType = instantiateType(getWriteTypeOfSymbol(links.target), links.mapper)
        }
        return links.writeType
    }

    func getTypeOfVariableOrParameterOrProperty(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            let t = findTypeOfVariableOrParameterOrProperty(symbol)
            if t.isNone {
                fatalError("Unexpected nil type")
            }
            // For a contextually typed parameter it is possible that a type has already
            // been assigned (in assignTypeToParameterAndFixTypeParameters), and we want
            // to preserve this type. In fact, we need to _prefer_ that type, but it won't
            // be assigned until contextual typing is complete, so we need to defer in
            // cases where contextual typing may take place.
            if links.resolvedType.isNone && !isParameterOfContextSensitiveSignature(symbol) {
                links.resolvedType = t
            }
            return t
        }
        return links.resolvedType
    }

    func isParameterOfContextSensitiveSignature(_ symbol: Symbol) -> Bool {
        var decl = symbol.valueDeclaration
        if decl.isNone {
            return false
        }
        if decl.kind == .bindingElement {
            decl = walkUpBindingElementsAndPatterns(decl)
        }
        if decl.kind == .parameter {
            return isContextSensitiveFunctionOrObjectLiteralMethod(decl.parent)
        }
        return false
    }

    func getTypeOfVariableOrParameterOrPropertyWorker(_ symbol: Symbol) -> Type {
        // Handle prototype property
        if symbol.flags.has(.prototype) {
            return getTypeOfPrototypeProperty(symbol)
        }
        // CommonsJS require and module both have type any.
        if symbol == requireSymbol {
            return anyType
        }
        assert(symbol.valueDeclaration.exists)
        let declaration = symbol.valueDeclaration
        if declaration.kind == .sourceFile && isJsonSourceFile(declaration.asSourceFile) {
            let statements = declaration.statements.nodes
            if statements.isEmpty {
                return emptyObjectType
            }
            return getWidenedType(getWidenedLiteralType(checkExpression(statements[0].expression)))
        }
        // Handle variable, parameter or property
        if !pushTypeResolution(Entity(symbol), .type) {
            return reportCircularityError(symbol)
        }
        if symbol.flags.has(.moduleExports) {
            if symbol.name == "exports" {
                return getTypeOfSymbol(resolveExternalModuleSymbol(symbol.valueDeclaration.symbol, false))
            }
            return newAnonymousType(symbol, symbol.members, .none, .none, .none)
        }
        var result: Type = .none
        switch declaration.kind {
        case .parameter, .propertyDeclaration, .propertySignature, .variableDeclaration, .bindingElement:
            result = getWidenedTypeForVariableLikeDeclaration(declaration, !isParameterOfContextSensitiveSignature(symbol))
        case .propertyAssignment:
            result = checkPropertyAssignment(declaration, .normal)
        case .shorthandPropertyAssignment:
            result = checkShorthandPropertyAssignment(declaration, true, .normal)
        case .methodDeclaration:
            result = checkObjectLiteralMethod(declaration, .normal)
        case .exportAssignment:
            if declaration.type.exists {
                result = getTypeFromTypeNode(declaration.type)
            } else {
                result = widenTypeForVariableLikeDeclaration(checkExpressionCached(declaration.expression), declaration, false)
            }
        case .binaryExpression, .callExpression:
            result = getWidenedTypeForAssignmentDeclaration(symbol)
        case .jsxAttribute:
            result = checkJsxAttribute(declaration, .normal)
        case .enumMember:
            result = getTypeOfEnumMember(symbol)
        default:
            fatalError("\(Text("Unhandled case in getTypeOfVariableOrParameterOrPropertyWorker: ") + Text(declaration.kind.text))")
        }
        if !popTypeResolution() {
            return reportCircularityError(symbol)
        }
        return result
    }

    // Return the type associated with a variable, parameter, or property declaration. In the simple case this is the type
    // specified in a type annotation or inferred from an initializer. However, in the case of a destructuring declaration it
    // is a bit more involved. For example:
    //
    //	var [x, s = ""] = [1, "one"];
    //
    // Here, the array literal [1, "one"] is contextually typed by the type [any, string], which is the implied type of the
    // binding pattern [x, s = ""]. Because the contextual type is a tuple type, the resulting type of [1, "one"] is the
    // tuple type [number, string]. Thus, the type inferred for 'x' is number and the type inferred for 's' is string.
    func getWidenedTypeForVariableLikeDeclaration(_ declaration: Node, _ reportErrors: Bool) -> Type {
        return widenTypeForVariableLikeDeclaration(getTypeForVariableLikeDeclaration(declaration, true, .normal), declaration, reportErrors)
    }

    // Return the inferred type for a variable, parameter, or property declaration
    func getTypeForVariableLikeDeclaration(_ declaration: Node, _ includeOptionality: Bool, _ checkMode: CheckMode) -> Type {
        // A variable declared in a for..in statement is of type string, or of type keyof T when the
        // right hand expression is of a type parameter type.
        if declaration.kind == .variableDeclaration {
            let grandParent = declaration.parent.parent
            switch grandParent.kind {
            case .forInStatement:
                let indexType = getIndexType(getNonNullableTypeIfNeeded(checkExpressionEx(grandParent.expression, checkMode)))
                if indexType.flags.has(.typeParameter | .index) {
                    return getExtractStringType(indexType)
                }
                return stringType
            case .forOfStatement:
                // checkRightHandSideOfForOf will return undefined if the for-of expression type was
                // missing properties/signatures required to get its iteratedType (like
                // [Symbol.iterator] or next). This may be because we accessed properties from anyType,
                // or it may have led to an error inside getElementTypeOfIterable.
                return checkRightHandSideOfForOf(grandParent)
            default:
                break
            }
        } else if declaration.kind == .bindingElement {
            return getTypeForBindingElement(declaration)
        }
        let isProperty = declaration.kind == .propertyDeclaration && !hasAccessorModifier(declaration) || declaration.kind == .propertySignature
        let isOptional = includeOptionality && isOptionalDeclaration(declaration)
        // Use type from type annotation if one is present
        let declaredType = tryGetTypeFromTypeNode(declaration)
        if isCatchClauseVariableDeclarationOrBindingElement(declaration) {
            if declaredType.exists {
                // If the catch clause is explicitly annotated with any or unknown, accept it, otherwise error.
                if declaredType.flags.has(.anyOrUnknown) {
                    return declaredType
                }
                return errorType
            }
            // If the catch clause is not explicitly annotated, treat it as though it were explicitly
            // annotated with unknown or any, depending on useUnknownInCatchVariables.
            if useUnknownInCatchVariables {
                return unknownType
            } else {
                return anyType
            }
        }
        if declaredType.exists {
            return addOptionalityEx(declaredType, isProperty, isOptional)
        }
        if noImplicitAny && declaration.kind == .variableDeclaration && !isBindingPattern(declaration.name) && !getCombinedModifierFlagsCached(declaration).has(.export) && !declaration.flags.has(.ambient) {
            // If --noImplicitAny is on or the declaration is in a Javascript file,
            // use control flow tracked 'any' type for non-ambient, non-exported var or let variables with no
            // initializer or a 'null' or 'undefined' initializer.
            let initializer = declaration.initializer
            if !getCombinedNodeFlagsCached(declaration).has(.constant) && (initializer.isNone || isNullOrUndefined(initializer)) {
                return autoType
            }
            // Use control flow tracked 'any[]' type for non-ambient, non-exported variables with an empty array
            // literal initializer.
            if initializer.exists && isEmptyArrayLiteral(initializer) {
                return autoArrayType
            }
        }
        if declaration.kind == .parameter {
            if declaration.symbol.isNone {
                // parameters of function types defined in JSDoc in TS files don't have symbols
                return .none
            }
            let fn = declaration.parent
            // For a parameter of a set accessor, use the type of the get accessor if one is present
            if fn.kind == .setAccessor && hasBindableName(fn) {
                let getter = getDeclarationOfKind(getSymbolOfDeclaration(declaration.parent), .getAccessor)
                if getter.exists {
                    let getterSignature = getSignatureFromDeclaration(getter)
                    let thisParameter = getAccessorThisParameter(fn)
                    if thisParameter.exists && declaration == thisParameter {
                        // Use the type from the *getter*
                        assert(thisParameter.type.isNone)
                        return getTypeOfSymbol(getterSignature.thisParameter)
                    }
                    return getReturnTypeOfSignature(getterSignature)
                }
            }
            if case let t = getParameterTypeOfFullSignature(fn, declaration), t.exists {
                return t
            }
            // Use contextual parameter type if one is available
            var t: Type = .none
            if declaration.symbol.name == SymbolName.this {
                t = getContextualThisParameterType(fn)
            } else {
                t = getContextuallyTypedParameterType(declaration)
            }
            if t.exists {
                return addOptionalityEx(t, false, isOptional)
            }
        }
        // Use the type of the initializer expression if one is present and the declaration is
        // not a parameter of a contextually typed function
        if declaration.initializer.exists {
            let t = widenTypeInferredFromInitializer(declaration, checkDeclarationInitializer(declaration, checkMode, .none))
            return addOptionalityEx(t, isProperty, isOptional)
        }
        if noImplicitAny && declaration.kind == .propertyDeclaration {
            // We have a property declaration with no type annotation or initializer, in noImplicitAny mode or a .js file.
            // Use control flow analysis of this.xxx assignments in the constructor or static block to determine the type of the property.
            if !hasStaticModifier(declaration) {
                let constructor = findConstructorDeclaration(declaration.parent)
                var t: Type = .none
                if constructor.exists {
                    t = getFlowTypeInConstructor(declaration.symbol, constructor)
                } else if declaration.modifierFlags.has(.ambient) {
                    t = getTypeOfPropertyInBaseClass(declaration.symbol)
                }
                if t.isNone {
                    return .none
                }
                return addOptionalityEx(t, true, isOptional)
            } else {
                let staticBlocks = declaration.parent.members.nodes.filtered({ $0.kind == .classStaticBlockDeclaration })
                var t: Type = .none
                if !staticBlocks.isEmpty {
                    t = getFlowTypeInStaticBlocks(declaration.symbol, staticBlocks)
                } else if declaration.modifierFlags.has(.ambient) {
                    t = getTypeOfPropertyInBaseClass(declaration.symbol)
                }
                if t.isNone {
                    return .none
                }
                return addOptionalityEx(t, true, isOptional)
            }
        }
        if declaration.kind == .jsxAttribute {
            // if JSX attribute doesn't have initializer, by default the attribute will have boolean value of true.
            // I.e <Elem attr /> is sugar for <Elem attr={true} />
            return trueType
        }
        // If the declaration specifies a binding pattern and is not a parameter of a contextually
        // typed function, use the type implied by the binding pattern
        if isBindingPattern(declaration.name) {
            return getTypeFromBindingPattern(declaration.name, false, true)
        }
        // No type specified and nothing can be inferred
        return .none
    }

    func checkDeclarationInitializer(_ declaration: Node, _ checkMode: CheckMode, _ contextualType: Type) -> Type {
        let initializer = declaration.initializer
        var t = getQuickTypeOfExpression(initializer)
        if t.isNone {
            if contextualType.exists {
                t = checkExpressionWithContextualType(initializer, contextualType, .none, checkMode)
            } else {
                t = checkExpressionCachedEx(initializer, checkMode)
            }
        }
        if declaration.rootDeclaration.kind == .parameter {
            let name = declaration.name
            switch name.kind {
            case .objectBindingPattern:
                if isObjectLiteralType(t) {
                    return padObjectLiteralType(t, name)
                }
            case .arrayBindingPattern:
                if isTupleType(t) {
                    return padTupleType(t, name)
                }
            default:
                break
            }
        }
        return t
    }

    func padObjectLiteralType(_ t: Type, _ pattern: Node) -> Type {
        var missingElements: Slice<Node> = .none
        for e in pattern.elements.nodes {
            if e.initializer.exists {
                let name = getPropertyNameFromBindingElement(e)
                if name != SymbolName.missing && getPropertyOfType(t, name).isNone {
                    missingElements.append(e)
                }
            }
        }
        if missingElements.isEmpty {
            return t
        }
        let members = SymbolTable.make()
        for prop in getPropertiesOfObjectType(t) {
            members.set(prop.name, prop)
        }
        for e in missingElements {
            let symbol = newSymbol(.property | .optional, getPropertyNameFromBindingElement(e))
            valueSymbolLinks.get(symbol).resolvedType = getTypeFromBindingElement(e, false, false)
            members.set(symbol.name, symbol)
        }
        let result = newAnonymousType(t.symbol, members, .none, .none, getIndexInfosOfType(t))
        result.objectFlags = t.objectFlags
        return result
    }

    func getPropertyNameFromBindingElement(_ e: Node) -> Text {
        let exprType = getLiteralTypeFromPropertyName(e.propertyNameOrName)
        if isTypeUsableAsPropertyName(exprType) {
            return getPropertyNameFromType(exprType)
        }
        return SymbolName.missing
    }

    func padTupleType(_ t: Type, _ pattern: Node) -> Type {
        let patternElements = pattern.elements.nodes
        if t.targetTupleType.combinedFlags.has(.variable) || getTypeReferenceArity(t) >= patternElements.count {
            return t
        }
        var elementTypes = getElementTypes(t).cloned()
        var elementInfos = t.targetTupleType.elementInfos.cloned()
        for i in getTypeReferenceArity(t)..<max(getTypeReferenceArity(t), patternElements.count) {
            let e = patternElements[i]
            if i < patternElements.count - 1 || !(e.kind == .bindingElement && hasDotDotDotToken(e)) {
                var elementType = anyType
                if !(e.kind == .omittedExpression) && hasDefaultValue(e) {
                    elementType = getTypeFromBindingElement(e, false, false)
                }
                elementTypes.append(elementType)
                elementInfos.append(TupleElement.make(flags: .optional))
                if !(e.kind == .omittedExpression) && !hasDefaultValue(e) {
                    reportImplicitAny(e, anyType, .normal)
                }
            }
        }
        return createTupleTypeEx(elementTypes, elementInfos, t.targetTupleType.isReadonlyTuple)
    }

    func widenTypeInferredFromInitializer(_ declaration: Node, _ t: Type) -> Type {
        let widened = getWidenedLiteralTypeForInitializer(declaration, t)
        if declaration.isInJavaScriptFile {
            if isEmptyLiteralType(widened) {
                reportImplicitAny(declaration, anyType, .normal)
                return anyType
            }
            if isEmptyArrayLiteralType(widened) {
                reportImplicitAny(declaration, anyArrayType, .normal)
                return anyArrayType
            }
        }
        return widened
    }

    func getWidenedLiteralTypeForInitializer(_ declaration: Node, _ t: Type) -> Type {
        if getCombinedNodeFlagsCached(declaration).has(.constant) || isDeclarationReadonly(declaration) {
            return t
        }
        return getWidenedLiteralType(t)
    }

    func getTypeOfFuncClassEnumModule(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            links.resolvedType = getTypeOfFuncClassEnumModuleWorker(symbol)
        }
        return links.resolvedType
    }

    func getTypeOfFuncClassEnumModuleWorker(_ symbol: Symbol) -> Type {
        if symbol.flags.has(.module) && isShorthandAmbientModuleSymbol(symbol) {
            return anyType
        } else if symbol.flags.has(.valueModule) && symbol.valueDeclaration.exists && symbol.valueDeclaration.kind == .sourceFile && symbol.valueDeclaration.asSourceFile.commonJSModuleIndicator.exists {
            let resolvedModule = resolveExternalModuleSymbol(symbol, false)
            if resolvedModule != symbol {
                return getTypeOfSymbol(resolvedModule)
            }
        }
        let t = newObjectType(.anonymous, symbol)
        if symbol.flags.has(.class) {
            let baseTypeVariable = getBaseTypeVariableOfClass(symbol)
            if baseTypeVariable.exists {
                return getIntersectionType(.of(t, baseTypeVariable))
            }
            return t
        }
        if strictNullChecks && symbol.flags.has(.optional) {
            return getOptionalType(t, true)
        }
        return t
    }

    func getBaseTypeVariableOfClass(_ symbol: Symbol) -> Type {
        let baseConstructorType = getBaseConstructorTypeOfClass(getDeclaredTypeOfClassOrInterface(symbol))
        if baseConstructorType.flags.has(.typeVariable) {
            return baseConstructorType
        } else if baseConstructorType.flags.has(.intersection) {
            return baseConstructorType.types.find({ t in t.flags.has(.typeVariable) })
        }
        return .none
    }

    /**
     * The base constructor of a class can resolve to
     * * undefinedType if the class has no extends clause,
     * * errorType if an error occurred during resolution of the extends expression,
     * * nullType if the extends expression is the null value,
     * * anyType if the extends expression has type any, or
     * * an object type with at least one construct signature.
     */
    func getBaseConstructorTypeOfClass(_ t: Type) -> Type {
        let data = t
        if data.baseConstructorType.exists {
            return data.baseConstructorType
        }
        let baseTypeNode = getBaseTypeNodeOfClass(t)
        if baseTypeNode.isNone {
            data.baseConstructorType = undefinedType
            return data.baseConstructorType
        }
        if !pushTypeResolution(Entity(t), .resolvedBaseConstructorType) {
            return errorType
        }
        let baseConstructorType = checkExpression(baseTypeNode.expression)
        if baseConstructorType.flags.has(.object | .intersection) {
            // Resolving the members of a class requires us to resolve the base class of that class.
            // We force resolution here such that we catch circularities now.
            resolveStructuredTypeMembers(baseConstructorType)
        }
        if !popTypeResolution() {
            error(t.symbol.valueDeclaration, .x_0_is_referenced_directly_or_indirectly_in_its_own_base_expression, [.string(symbolToString(t.symbol))])
            if data.baseConstructorType.isNone {
                data.baseConstructorType = errorType
            }
            return data.baseConstructorType
        }
        if !baseConstructorType.flags.has(.any) && baseConstructorType != nullWideningType && !isConstructorType(baseConstructorType) {
            let err: Diagnostic! = error(baseTypeNode.expression, .type_0_is_not_a_constructor_function_type, [.string(typeToString(baseConstructorType))])
            if baseConstructorType.flags.has(.typeParameter) {
                let constraint = getConstraintFromTypeParameter(baseConstructorType)
                var ctorReturn: Type = unknownType
                if constraint.exists {
                    let ctorSigs = getSignaturesOfType(constraint, .construct)
                    if !ctorSigs.isEmpty {
                        ctorReturn = getReturnTypeOfSignature(ctorSigs[0])
                    }
                }
                if baseConstructorType.symbol.declarationList.exists {
                    err.addRelatedInfo(createDiagnosticForNode(baseConstructorType.symbol.declarationList[0], .did_you_mean_for_0_to_be_constrained_to_type_new_args_Colon_any_1, [.string(symbolToString(baseConstructorType.symbol)), .string(typeToString(ctorReturn))]))
                }
            }
            if data.baseConstructorType.isNone {
                data.baseConstructorType = errorType
            }
            return data.baseConstructorType
        }
        if data.baseConstructorType.isNone {
            data.baseConstructorType = baseConstructorType
        }
        return data.baseConstructorType
    }

    func isFunctionType(_ t: Type) -> Bool {
        return t.flags.has(.object) && !getSignaturesOfType(t, .call).isEmpty
    }

    func isConstructorType(_ t: Type) -> Bool {
        if !getSignaturesOfType(t, .construct).isEmpty {
            return true
        }
        if t.flags.has(.typeVariable) {
            let constraint = getBaseConstraintOfType(t)
            return constraint.exists && isMixinConstructorType(constraint)
        }
        return false
    }

    // A type is a mixin constructor if it has a single construct signature taking no type parameters and a single
    // rest parameter of type any[].
    func isMixinConstructorType(_ t: Type) -> Bool {
        let signatures = getSignaturesOfType(t, .construct)
        if signatures.count == 1 {
            let s = signatures[0]
            if s.typeParameters.isEmpty && s.parameters.count == 1 && signatureHasRestParameter(s) {
                let paramType = getTypeOfParameter(s.parameters[0])
                return isTypeAny(paramType) || getElementTypeOfArrayType(paramType) == anyType
            }
        }
        return false
    }

    func getTypeOfParameter(_ symbol: Symbol) -> Type {
        let declaration = symbol.valueDeclaration
        return addOptionalityEx(getTypeOfSymbol(symbol), false, declaration.exists && (declaration.initializer.exists || isOptionalDeclaration(declaration)))
    }

    func getConstraintOfType(_ t: Type) -> Type {
        if t.flags.has(.typeParameter) {
            return getConstraintOfTypeParameter(t)
        } else if t.flags.has(.indexedAccess) {
            return getConstraintOfIndexedAccess(t)
        } else if t.flags.has(.conditional) {
            return getConstraintOfConditionalType(t)
        }
        return getBaseConstraintOfType(t)
    }

    func getConstraintOfTypeParameter(_ typeParameter: Type) -> Type {
        if hasNonCircularBaseConstraint(typeParameter) {
            return getConstraintFromTypeParameter(typeParameter)
        }
        return .none
    }

    func hasNonCircularBaseConstraint(_ t: Type) -> Bool {
        return getResolvedBaseConstraint(t, .none) != circularConstraintType
    }

    // This is a worker function. Use getConstraintOfTypeParameter which guards against circular constraints
    func getConstraintFromTypeParameter(_ t: Type) -> Type {
        if !t.flags.has(.typeParameter) {
            return .none
        }
        let tp = t
        if tp.constraint.isNone {
            var constraint: Type = .none
            if tp.target.exists {
                constraint = instantiateType(getConstraintOfTypeParameter(tp.target), tp.mapper)
            } else {
                let constraintDeclaration = getConstraintDeclaration(t)
                if constraintDeclaration.exists {
                    constraint = getTypeFromTypeNode(constraintDeclaration)
                    if constraint.flags.has(.any) && !isErrorType(constraint) {
                        // use stringNumberSymbolType as the base constraint for mapped type key constraints (unknown isn;t assignable to that, but `any` was),
                        // use unknown otherwise
                        if constraintDeclaration.parent.parent.kind == .mappedType {
                            constraint = stringNumberSymbolType
                        } else {
                            constraint = unknownType
                        }
                    }
                } else {
                    constraint = getInferredTypeParameterConstraint(t, false)
                }
            }
            if constraint.isNone {
                constraint = noConstraintType
            }
            tp.constraint = constraint
        }
        if tp.constraint != noConstraintType {
            return tp.constraint
        }
        return .none
    }

    func getConstraintOrUnknownFromTypeParameter(_ t: Type) -> Type {
        let result = getConstraintFromTypeParameter(t)
        return result.exists ? result : unknownType
    }

    func getInferredTypeParameterConstraint(_ t: Type, _ omitTypeReferences: Bool) -> Type {
        var inferences: Slice<Type> = .none
        if t.symbol.exists && !t.symbol.declarationList.isEmpty {
            for declaration in t.symbol.declarationList {
                if declaration.parent.kind == .inferType {
                    // When an 'infer T' declaration is immediately contained in a type reference node
                    // (such as 'Foo<infer T>'), T's constraint is inferred from the constraint of the
                    // corresponding type parameter in 'Foo'. When multiple 'infer T' declarations are
                    // present, we form an intersection of the inferred constraint types.
                    var child = declaration.parent
                    var parent = child.parent
                    while parent.exists && parent.kind == .parenthesizedType {
                        child = parent
                        parent = child.parent
                    }
                    if parent.kind == .typeReference && !omitTypeReferences {
                        let typeParameters = getTypeParametersForTypeReferenceOrImport(parent)
                        if typeParameters.exists {
                            let index = parent.typeArguments.nodes.index(of: child)
                            if index >= 0 && index < typeParameters.count {
                                let declaredConstraint = getConstraintOfTypeParameter(typeParameters[index])
                                if declaredConstraint.exists {
                                    // Type parameter constraints can reference other type parameters so
                                    // constraints need to be instantiated. If instantiation produces the
                                    // type parameter itself, we discard that inference. For example, in
                                    //   type Foo<T extends string, U extends T> = [T, U];
                                    //   type Bar<T> = T extends Foo<infer X, infer X> ? Foo<X, X> : T;
                                    // the instantiated constraint for U is X, so we discard that inference.
                                    let mapper = newDeferredTypeMapper(typeParameters, typeParameters.indices.map { index in { [self] in getEffectiveTypeArgumentAtIndex(parent, typeParameters, index) } })
                                    let constraint = instantiateType(declaredConstraint, mapper)
                                    if constraint != t {
                                        inferences.append(constraint)
                                    }
                                }
                            }
                        }
                    } else if parent.kind == .parameter && parent.asParameterDeclaration.dotDotDotToken.exists || parent.kind == .restType || parent.kind == .namedTupleMember && parent.asNamedTupleMember.dotDotDotToken.exists {
                        inferences.append(createArrayType(unknownType))
                    } else if parent.kind == .templateLiteralTypeSpan {
                        inferences.append(stringType)
                    } else if parent.kind == .typeParameter && parent.parent.kind == .mappedType {
                        inferences.append(stringNumberSymbolType)
                    } else if parent.kind == .mappedType && parent.type.exists && parent.type.skippingParentheses == declaration.parent && parent.parent.kind == .conditionalType && parent.parent.asConditionalTypeNode.extendsType == parent && parent.parent.asConditionalTypeNode.checkType.kind == .mappedType && parent.parent.asConditionalTypeNode.checkType.type.exists {
                        let checkMappedType = parent.parent.asConditionalTypeNode.checkType
                        let nodeType = getTypeFromTypeNode(checkMappedType.type)
                        let checkMappedTypeParameter = checkMappedType.asMappedTypeNode.typeParameter
                        let mapper = newSimpleTypeMapper(getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(checkMappedTypeParameter)), checkMappedTypeParameter.asTypeParameterDeclaration.constraint.exists ? getTypeFromTypeNode(checkMappedTypeParameter.asTypeParameterDeclaration.constraint) : stringNumberSymbolType)
                        inferences.append(instantiateType(nodeType, mapper))
                    }
                }
            }
        }
        if !inferences.isEmpty {
            return getIntersectionType(inferences)
        }
        return .none
    }

    func getTypeParametersForTypeReferenceOrImport(_ node: Node) -> Slice<Type> {
        let t = getTypeFromTypeNode(node)
        if !isErrorType(t) {
            let symbol = getResolvedSymbolOrNil(node)
            if symbol.exists {
                return getTypeParametersForTypeAndSymbol(t, symbol)
            }
        }
        return .none
    }

    func getTypeParametersForTypeAndSymbol(_ t: Type, _ symbol: Symbol) -> Slice<Type> {
        if !isErrorType(t) {
            if symbol.flags.has(.typeAlias) {
                if case let typeParameters = typeAliasLinks.get(symbol).typeParameters, !typeParameters.isEmpty {
                    return typeParameters
                }
            }
            if t.objectFlags.has(.reference) {
                return t.target.localTypeParameters
            }
        }
        return .none
    }

    func getEffectiveTypeArgumentAtIndex(_ node: Node, _ typeParameters: Slice<Type>, _ index: Int) -> Type {
        let typeArguments = node.typeArguments.nodes
        if index < typeArguments.count {
            return getTypeFromTypeNode(typeArguments[index])
        }
        return getEffectiveTypeArguments(node, typeParameters)[index]
    }

    func getConstraintOfIndexedAccess(_ t: Type) -> Type {
        if hasNonCircularBaseConstraint(t) {
            return getConstraintFromIndexedAccess(t)
        }
        return .none
    }

    func getConstraintFromIndexedAccess(_ t: Type) -> Type {
        let d = t
        if d.resolvedConstraint.isNone {
            // The constraint is cached because it can be expensive to compute (e.g. when the index type is constrained
            // to a large union) and type relations may request it many times, such as once per constituent of a target union.
            d.resolvedConstraint = computeConstraintFromIndexedAccess(t).or(noConstraintType)
        }
        if d.resolvedConstraint != noConstraintType {
            return d.resolvedConstraint
        }
        return .none
    }

    func computeConstraintFromIndexedAccess(_ t: Type) -> Type {
        let d = t
        if isMappedTypeGenericIndexedAccess(t) {
            // For indexed access types of the form { [P in K]: E }[X], where K is non-generic and X is generic,
            // we substitute an instantiation of E where P is replaced with X.
            return substituteIndexedMappedType(d.objectType, d.indexType)
        }
        let indexConstraint = getSimplifiedTypeOrConstraint(d.indexType)
        if indexConstraint.exists && indexConstraint != d.indexType {
            let indexedAccess = getIndexedAccessTypeOrUndefined(d.objectType, indexConstraint, d.accessFlags, .none, .none)
            if indexedAccess.exists {
                return indexedAccess
            }
        }
        let objectConstraint = getSimplifiedTypeOrConstraint(d.objectType)
        if objectConstraint.exists && objectConstraint != d.objectType {
            return getIndexedAccessTypeOrUndefined(objectConstraint, d.indexType, d.accessFlags, .none, .none)
        }
        return .none
    }

    func getConstraintOfConditionalType(_ t: Type) -> Type {
        if hasNonCircularBaseConstraint(t) {
            return getConstraintFromConditionalType(t)
        }
        return .none
    }

    func getConstraintFromConditionalType(_ t: Type) -> Type {
        let constraint = getConstraintOfDistributiveConditionalType(t)
        if constraint.exists {
            return constraint
        }
        return getDefaultConstraintOfConditionalType(t)
    }

    func getDefaultConstraintOfConditionalType(_ t: Type) -> Type {
        let d = t
        if d.defaultConstraint.isNone {
            // An `any` branch of a conditional type would normally be viral - specifically, without special handling here,
            // a conditional type with a single branch of type `any` would be assignable to anything, since it's constraint would simplify to
            // just `any`. This result is _usually_ unwanted - so instead here we elide an `any` branch from the constraint type,
            // in effect treating `any` like `never` rather than `unknown` in this location.
            let trueConstraint = getInferredTrueTypeFromConditionalType(t)
            let falseConstraint = getFalseTypeFromConditionalType(t)
            if isTypeAny(trueConstraint) {
                d.defaultConstraint = falseConstraint
            } else if isTypeAny(falseConstraint) {
                d.defaultConstraint = trueConstraint
            } else {
                d.defaultConstraint = getUnionType(.of(trueConstraint, falseConstraint))
            }
        }
        return d.defaultConstraint
    }

    func getConstraintOfDistributiveConditionalType(_ t: Type) -> Type {
        let d = t
        if d.distributiveConstraint.isNone {
            // Check if we have a conditional type of the form 'T extends U ? X : Y', where T is a constrained
            // type parameter. If so, create an instantiation of the conditional type where T is replaced
            // with its constraint. We do this because if the constraint is a union type it will be distributed
            // over the conditional type and possibly reduced. For example, 'T extends undefined ? never : T'
            // removes 'undefined' from T.
            // We skip returning a distributive constraint for a restrictive instantiation of a conditional type
            // as the constraint for all type params (check type included) have been replace with `unknown`, which
            // is going to produce even more false positive/negative results than the distribute constraint already does.
            // Please note: the distributive constraint is a kludge for emulating what a negated type could to do filter
            // a union - once negated types exist and are applied to the conditional false branch, this "constraint"
            // likely doesn't need to exist.
            if d.root.isDistributive && cachedTypes[CachedTypeKey(kind: .restrictiveInstantiation, typeId: t.id)] != t {
                var constraint = getSimplifiedType(d.checkType, false)
                if constraint == d.checkType {
                    constraint = getConstraintOfType(constraint)
                }
                if constraint.exists && constraint != d.checkType {
                    let instantiated = getConditionalTypeInstantiation(t, prependTypeMapping(d.root.checkType, constraint, d.mapper), true, .none)
                    if !instantiated.flags.has(.never) {
                        d.distributiveConstraint = instantiated
                        return instantiated
                    }
                }
            }
            d.distributiveConstraint = noConstraintType
        }
        if d.distributiveConstraint != noConstraintType {
            return d.distributiveConstraint
        }
        return .none
    }

    func getDeclaredTypeOfClassOrInterface(_ symbol: Symbol) -> Type {
        let links = declaredTypeLinks.get(symbol)
        if links.declaredType.isNone {
            let kind: ObjectFlags = symbol.flags.has(.class) ? .class : .interface
            let t = newObjectType(kind, symbol)
            links.declaredType = t
            let outerTypeParameters = getOuterTypeParametersOfClassOrInterface(symbol)
            let typeParameters = appendLocalTypeParametersOfClassOrInterfaceOrTypeAlias(outerTypeParameters, symbol)
            // A class or interface is generic if it has type parameters or a "this" type. We always give classes a "this" type
            // because it is not feasible to analyze all members to determine if the "this" type escapes the class (in particular,
            // property types inferred from initializers and method return types inferred from return statements are very hard
            // to exhaustively analyze). We give interfaces a "this" type if we can't definitely determine that they are free of
            // "this" references.
            if typeParameters.exists || kind == .class || !isThislessInterface(symbol) {
                t.objectFlags |= .reference
                let d = t
                d.thisType = newTypeParameter(symbol)
                d.thisType.isThisType = true
                d.thisType.constraint = t
                d.allTypeParameters = typeParameters.appending(d.thisType)
                d.outerTypeParameterCount = outerTypeParameters.count
                d.typeArguments = d.typeParameters
                d.instantiations = Map<TypeKey, Type>.make()
                d.instantiations[getTypeListKey(d.typeArguments)] = t
                d.target = t
            }
        }
        return links.declaredType
    }

    /**
     * Returns true if the interface given by the symbol is free of "this" references.
     *
     * Specifically, the result is true if the interface itself contains no references
     * to "this" in its body, if all base types are interfaces,
     * and if none of the base interfaces have a "this" type.
     */
    func isThislessInterface(_ symbol: Symbol) -> Bool {
        for declaration in symbol.declarationList {
            if declaration.kind == .interfaceDeclaration {
                if declaration.flags.has(.containsThis) {
                    return false
                }
                let baseTypeNodes = getExtendsHeritageClauseElements(declaration)
                for node in baseTypeNodes {
                    let name = getHeritageClauseElementName(node)
                    if isEntityName(name) || isEntityNameExpression(name) {
                        let baseSymbol = resolveEntityName(name, .type, true, false, .none)
                        if baseSymbol.isNone || !baseSymbol.flags.has(.interface) || getDeclaredTypeOfClassOrInterface(baseSymbol).thisType.exists {
                            return false
                        }
                    }
                }
            }
        }
        return true
    }

    func isNullOrUndefined(_ node: Node) -> Bool {
        let expr = node.skippingParentheses
        switch expr.kind {
        case .nullKeyword:
            return true
        case .identifier:
            return getResolvedSymbol(expr) == undefinedSymbol
        default:
            break
        }
        return false
    }

    func checkRightHandSideOfForOf(_ statement: Node) -> Type {
        let use: IterationUse = statement.asForInOrOfStatement.awaitModifier.exists ? .forAwaitOf : .forOf
        return checkIteratedTypeOrElementType(use, checkNonNullExpression(statement.expression), undefinedType, statement.expression)
    }

    // Return the inferred type for a binding element
    func getTypeForBindingElement(_ declaration: Node) -> Type {
        let checkMode: CheckMode = hasDotDotDotToken(declaration) ? .restBindingElement : .normal
        let parentType = getTypeForBindingElementParent(declaration.parent.parent, checkMode)
        if parentType.exists {
            return getBindingElementTypeFromParentType(declaration, parentType, false)
        }
        return .none
    }

    // Return the type of a binding element parent. We check SymbolLinks first to see if a type has been
    // assigned by contextual typing.
    func getTypeForBindingElementParent(_ node: Node, _ checkMode: CheckMode) -> Type {
        if checkMode == .normal {
            // We can use a cached resolved type if no optionality was included in that type.
            if case let symbol = getSymbolOfDeclaration(node), symbol.exists {
                if case let resolvedType = valueSymbolLinks.get(symbol).resolvedType, resolvedType.exists, !(strictNullChecks && isOptionalDeclaration(node)) {
                    return resolvedType
                }
            }
        }
        return getTypeForVariableLikeDeclaration(node, false, checkMode)
    }

    func getBindingElementTypeFromParentType(_ declaration: Node, _ parentType: Type, _ noTupleBoundsCheck: Bool) -> Type {
        var parentType = parentType
        // If an any type was inferred for parent, infer that for the binding element
        if isTypeAny(parentType) {
            return parentType
        }
        let pattern = declaration.parent
        // Relax null check on ambient destructuring parameters, since the parameters have no implementation and are just documentation
        if strictNullChecks && declaration.flags.has(.ambient) && isPartOfParameterDeclaration(declaration) {
            parentType = getNonNullableType(parentType)
        } else if strictNullChecks && pattern.parent.initializer.exists && !hasTypeFacts(getTypeOfInitializer(pattern.parent.initializer), .eqUndefined) {
            parentType = getTypeWithFacts(parentType, .neUndefined)
        }
        let accessFlags: AccessFlags = AccessFlags.expressionPosition | (noTupleBoundsCheck || hasDefaultValue(declaration) ? .allowMissing : .none)
        var t: Type = .none
        switch pattern.kind {
        case .objectBindingPattern:
            if hasDotDotDotToken(declaration) {
                parentType = getReducedType(parentType)
                if parentType.flags.has(.unknown) || !isValidSpreadType(parentType) {
                    error(declaration, .rest_types_may_only_be_created_from_object_types)
                    return errorType
                }
                let elements = pattern.elements.nodes
                var literalMembers = Slice<Node>(capacity: elements.count)
                for element in elements {
                    if !hasDotDotDotToken(element) {
                        let name = element.propertyNameOrName
                        literalMembers.append(name)
                    }
                }
                t = getRestType(parentType, literalMembers, declaration.symbol)
            } else {
                // Use explicitly specified property name ({ p: xxx } form), or otherwise the implied name ({ p } form)
                let name = declaration.propertyNameOrName
                let indexType = getLiteralTypeFromPropertyName(name)
                let declaredType = getIndexedAccessTypeEx(parentType, indexType, accessFlags, name, .none)
                t = getFlowTypeOfDestructuring(declaration, declaredType)
            }
        case .arrayBindingPattern:
            // This elementType will be used if the specific property corresponding to this index is not
            // present (aka the tuple element property). This call also checks that the parentType is in
            // fact an iterable or array (depending on target language).
            let elementType = checkIteratedTypeOrElementType(.destructuring | (hasDotDotDotToken(declaration) ? .none : .possiblyOutOfBounds), parentType, undefinedType, pattern)
            let index = pattern.elements.nodes.index(of: declaration)
            if hasDotDotDotToken(declaration) {
                // If the parent is a tuple type, the rest element has a tuple type of the
                // remaining tuple element types. Otherwise, the rest element has an array type with same
                // element type as the parent type.
                let baseConstraint = mapType(parentType, { (t: Type) -> Type in
                    if t.flags.has(.instantiableNonPrimitive) {
                        return getBaseConstraintOrType(t)
                    }
                    return t
                })
                if everyType(baseConstraint, isTupleType) {
                    t = mapType(baseConstraint, { t in sliceTupleType(t, index, 0) })
                } else {
                    t = createArrayType(elementType)
                }
            } else if isArrayLikeType(parentType) {
                let indexType = getNumberLiteralType(Double(index))
                let declaredType = getIndexedAccessTypeOrUndefined(parentType, indexType, accessFlags, declaration.name, .none).or(errorType)
                t = getFlowTypeOfDestructuring(declaration, declaredType)
            } else {
                t = elementType
            }
        default:
            fatalError("Unhandled case in getBindingElementTypeFromParentType")
        }
        if declaration.initializer.isNone {
            return t
        }
        if walkUpBindingElementsAndPatterns(declaration).type.exists {
            // In strict null checking mode, if a default value of a non-undefined type is specified, remove
            // undefined from the final type.
            if strictNullChecks && !hasTypeFacts(checkDeclarationInitializer(declaration, .normal, .none), .isUndefined) {
                return getNonUndefinedType(t)
            }
            return t
        }
        return widenTypeInferredFromInitializer(declaration, getUnionTypeEx(.of(getNonUndefinedType(t), checkDeclarationInitializer(declaration, .normal, .none)), .subtype, .none, .none))
    }

    func getRestType(_ source: Type, _ properties: Slice<Node>, _ symbol: Symbol) -> Type {
        var source = source
        source = filterType(source, { t in !t.flags.has(.nullable) })
        if source.flags.has(.never) {
            return emptyObjectType
        }
        if source.flags.has(.union) {
            return mapType(source, { t in getRestType(t, properties, symbol) })
        }
        var omitKeyType = getUnionType(properties.mapped(getLiteralTypeFromPropertyName))
        var spreadableProperties: Slice<Symbol> = .none
        var unspreadableToRestKeys: Slice<Type> = .none
        for prop in getPropertiesOfType(source) {
            let literalTypeFromProperty = getLiteralTypeFromProperty(prop, .stringOrNumberLiteralOrUnique, false)
            if !isTypeAssignableTo(literalTypeFromProperty, omitKeyType) && !getDeclarationModifierFlagsFromSymbol(prop).has(.private | .protected) && isSpreadableProperty(prop) {
                spreadableProperties.append(prop)
            } else {
                unspreadableToRestKeys.append(literalTypeFromProperty)
            }
        }
        if isGenericObjectType(source) || isGenericIndexType(omitKeyType) {
            if !unspreadableToRestKeys.isEmpty {
                // If the type we're spreading from has properties that cannot
                // be spread into the rest type (e.g. getters, methods), ensure
                // they are explicitly omitted, as they would in the non-generic case.
                omitKeyType = getUnionType(.of(omitKeyType).appending(contentsOf: unspreadableToRestKeys))
            }
            if omitKeyType.flags.has(.never) {
                return source
            }
            let omitTypeAlias = getGlobalOmitSymbol()
            if omitTypeAlias.isNone {
                return errorType
            }
            return getTypeAliasInstantiation(omitTypeAlias, .of(source, omitKeyType), .none)
        }
        let members = SymbolTable.make(room: spreadableProperties.count)
        for prop in spreadableProperties {
            members.set(prop.name, getSpreadSymbol(prop, false))
        }
        let result = newAnonymousType(symbol, members, .none, .none, getIndexInfosOfType(source))
        result.objectFlags |= .objectRestType
        return result
    }

    // Determine the control flow type associated with a destructuring declaration or assignment. The following
    // forms of destructuring are possible:
    //
    //	let { x } = obj;  // BindingElement
    //	let [ x ] = obj;  // BindingElement
    //	{ x } = obj;      // ShorthandPropertyAssignment
    //	{ x: v } = obj;   // PropertyAssignment
    //	[ x ] = obj;      // Expression
    //
    // We construct a synthetic element access expression corresponding to 'obj.x' such that the control
    // flow analyzer doesn't have to handle all the different syntactic forms.
    func getFlowTypeOfDestructuring(_ node: Node, _ declaredType: Type) -> Type {
        let reference = getSyntheticElementAccess(node)
        if reference.exists {
            return getFlowTypeOfReference(reference, declaredType)
        }
        return declaredType
    }

    func getSyntheticElementAccess(_ node: Node) -> Node {
        let parentAccess = getParentElementAccess(node)
        if parentAccess.exists && getFlowNodeOfNode(parentAccess).exists {
            if case let (propName, ok) = getDestructuringPropertyName(node), ok {
                let literal = factory.makeStringLiteral(text: propName, tokenFlags: .none)
                literal.loc = node.loc
                var lhsExpr = parentAccess
                if !isLeftHandSideExpression(parentAccess) {
                    lhsExpr = factory.makeParenthesizedExpression(expression: parentAccess)
                    lhsExpr.loc = node.loc
                }
                let result = factory.makeElementAccessExpression(expression: lhsExpr, questionDotToken: .none, argumentExpression: literal)
                result.loc = node.loc
                literal.parent = result
                result.parent = node
                if lhsExpr != parentAccess {
                    lhsExpr.parent = result
                }
                result.flowNodeData.flowNode = getFlowNodeOfNode(parentAccess)
                return result
            }
        }
        return .none
    }

    func getParentElementAccess(_ node: Node) -> Node {
        let ancestor = node.parent.parent
        switch ancestor.kind {
        case .bindingElement, .propertyAssignment:
            return getSyntheticElementAccess(ancestor)
        case .arrayLiteralExpression:
            return getSyntheticElementAccess(node.parent)
        case .variableDeclaration:
            return ancestor.initializer
        case .binaryExpression:
            return ancestor.asBinaryExpression.right
        default:
            break
        }
        return .none
    }

    // Return the type implied by a binding pattern. This is the type implied purely by the binding pattern itself
    // and without regard to its context (i.e. without regard any type annotation or initializer associated with the
    // declaration in which the binding pattern is contained). For example, the implied type of [x, y] is [any, any]
    // and the implied type of { x, y: z = 1 } is { x: any; y: number; }. The type implied by a binding pattern is
    // used as the contextual type of an initializer associated with the binding pattern. Also, for a destructuring
    // parameter with no type annotation or initializer, the type implied by the binding pattern becomes the type of
    // the parameter.
    func getTypeFromBindingPattern(_ pattern: Node, _ includePatternInType: Bool, _ reportErrors: Bool) -> Type {
        if includePatternInType {
            contextualBindingPatterns.append(pattern)
        }
        var result: Type = .none
        if pattern.kind == .objectBindingPattern {
            result = getTypeFromObjectBindingPattern(pattern, includePatternInType, reportErrors)
        } else {
            result = getTypeFromArrayBindingPattern(pattern, includePatternInType, reportErrors)
        }
        if includePatternInType {
            contextualBindingPatterns.removeLast()
        }
        return result
    }

    // Return the type implied by an object binding pattern
    func getTypeFromObjectBindingPattern(_ pattern: Node, _ includePatternInType: Bool, _ reportErrors: Bool) -> Type {
        let members = SymbolTable.make()
        var stringIndexInfo: IndexInfo = .none
        var objectFlags = ObjectFlags.objectLiteral | .containsObjectOrArrayLiteral
        for e in pattern.elements.nodes {
            let name = e.propertyNameOrName
            if hasDotDotDotToken(e) {
                stringIndexInfo = newIndexInfo(stringType, anyType, false, .none, .none)
                continue
            }
            let exprType = getLiteralTypeFromPropertyName(name)
            if !isTypeUsableAsPropertyName(exprType) {
                // do not include computed properties in the implied type
                objectFlags |= .objectLiteralPatternWithComputedProperties
                continue
            }
            let text = getPropertyNameFromType(exprType)
            let flags: SymbolFlags = SymbolFlags.property | (e.initializer.exists ? .optional : .none)
            let symbol = newSymbol(flags, text)
            valueSymbolLinks.get(symbol).resolvedType = getTypeFromBindingElement(e, includePatternInType, reportErrors)
            members.set(symbol.name, symbol)
        }
        var indexInfos: Slice<IndexInfo> = .none
        if stringIndexInfo.exists {
            indexInfos = .of(stringIndexInfo)
        }
        let result = newAnonymousType(.none, members, .none, .none, indexInfos)
        result.objectFlags |= objectFlags
        if includePatternInType {
            patternForType[result] = pattern
            result.objectFlags |= .containsObjectOrArrayLiteral
        }
        return result
    }

    // Return the type implied by an array binding pattern
    func getTypeFromArrayBindingPattern(_ pattern: Node, _ includePatternInType: Bool, _ reportErrors: Bool) -> Type {
        let elements = pattern.elements.nodes
        let lastElement = elements.last
        var restElement: Node = .none
        if lastElement.exists && lastElement.kind == .bindingElement && hasDotDotDotToken(lastElement) {
            restElement = lastElement
        }
        if elements.isEmpty || elements.count == 1 && restElement.exists {
            // TODO: remove ScriptTargetES2015
            if languageVersion >= .es2015 {
                return createIterableType(anyType)
            }
            return anyArrayType
        }
        let minLength = elements.findLastIndex({ e in !(e == restElement || e.name.isNone || hasDefaultValue(e)) }) + 1
        let elementTypes = Slice<Type>(zeros: elements.count)
        let elementInfos = Slice<TupleElement>(zeros: elements.count)
        for (i, e) in elements.enumerated() {
            var t: Type = .none
            if e.name.isNone {
                t = anyType
            } else {
                t = getTypeFromBindingElement(e, includePatternInType, reportErrors)
            }
            var flags: ElementFlags = .none
            if e == restElement {
                flags = .rest
            } else if i >= minLength {
                flags = .optional
            } else {
                flags = .required
            }
            elementTypes[i] = t
            elementInfos[i] = TupleElement.make(flags: flags)
        }
        var result = createTupleTypeEx(elementTypes, elementInfos, false)
        if includePatternInType {
            result = cloneTypeReference(result)
            patternForType[result] = pattern
            result.objectFlags |= .containsObjectOrArrayLiteral
        }
        return result
    }

    // Return the type implied by a binding pattern element. This is the type of the initializer of the element if
    // one is present. Otherwise, if the element is itself a binding pattern, it is the type implied by the binding
    // pattern. Otherwise, it is the type any.
    func getTypeFromBindingElement(_ element: Node, _ includePatternInType: Bool, _ reportErrors: Bool) -> Type {
        if element.initializer.exists {
            // The type implied by a binding pattern is independent of context, so we check the initializer with no
            // contextual type or, if the element itself is a binding pattern, with the type implied by that binding
            // pattern.
            var contextualType = unknownType
            if isBindingPattern(element.name) {
                contextualType = getTypeFromBindingPattern(element.name, true, false)
            }
            return addOptionality(getWidenedLiteralTypeForInitializer(element, checkDeclarationInitializer(element, .normal, contextualType)))
        }
        if isBindingPattern(element.name) {
            return getTypeFromBindingPattern(element.name, includePatternInType, reportErrors)
        }
        if reportErrors && !declarationBelongsToPrivateAmbientMember(element) {
            reportImplicitAny(element, anyType, .normal)
        }
        // When we're including the pattern in the type (an indication we're obtaining a contextual type), we
        // use a non-inferrable any type. Inference will never directly infer this type, but it is possible
        // to infer a type that contains it, e.g. for a binding pattern like [foo] or { foo }. In such cases,
        // widening of the binding pattern type substitutes a regular any for the non-inferrable any.
        if includePatternInType {
            return nonInferrableAnyType
        }
        return anyType
    }

    func declarationBelongsToPrivateAmbientMember(_ declaration: Node) -> Bool {
        var memberDeclaration = declaration.rootDeclaration
        if memberDeclaration.kind == .parameter {
            memberDeclaration = memberDeclaration.parent
        }
        return isPrivateWithinAmbient(memberDeclaration)
    }

    func getTypeOfPrototypeProperty(_ prototype: Symbol) -> Type {
        // TypeScript 1.0 spec (April 2014): 8.4
        // Every class automatically contains a static property member named 'prototype',
        // the type of which is an instantiation of the class type with type Any supplied as a type argument for each type parameter.
        // It is an error to explicitly declare a static property member with the name 'prototype'.
        let classType = getDeclaredTypeOfSymbol(getParentOfSymbol(prototype))
        let typeParameters = classType.typeParameters
        if !typeParameters.isEmpty {
            return createTypeReference(classType, typeParameters.mapped({ _ in anyType }))
        }
        return classType
    }

    func getWidenedTypeForAssignmentDeclaration(_ symbol: Symbol) -> Type {
        var t: Type = .none
        let (kind, location) = isConstructorDeclaredThisProperty(symbol)
        switch kind {
        case .typed:
            if location.isNone {
                fatalError("location should not be nil when this assignment has a type.")
            }
            t = getTypeFromTypeNode(location)
        case .constructor:
            if location.isNone {
                fatalError("constructor should not be nil when this assignment is in a constructor.")
            }
            t = getFlowTypeInConstructor(symbol, location)
        case .method:
            t = getTypeOfPropertyInBaseClass(symbol)
        default:
            break
        }
        if t.isNone {
            var types: Slice<Type> = .none
            for (i, declaration) in symbol.declarationList.enumerated() {
                if declaration.kind == .binaryExpression && declaration.type.exists {
                    t = getTypeFromTypeNode(declaration.type)
                    break
                }
                if case let assignedType = getAssignmentDeclarationInitializerType(declaration), assignedType.exists {
                    // We ignore initial assignments of undefined to CommonJS exports when there are multiple assignment declarations
                    if getAssignmentDeclarationKind(declaration) != .exportsProperty || i != 0 || symbol.declarationList.count == 1 || !assignedType.flags.has(.undefined) {
                        types = types.appendingIfUnique(assignedType)
                    }
                }
            }
            if kind == .method && !types.isEmpty {
                if strictNullChecks {
                    types = types.appendingIfUnique(undefinedOrMissingType)
                }
            }
            if t.isNone {
                t = anyType
                if !types.isEmpty {
                    t = getUnionType(types)
                }
            }
        }
        t = getWidenedType(t)
        // report an all-nullable or empty union as an implicit any in JS files
        if (symbol.valueDeclaration.exists && symbol.valueDeclaration.isInJavaScriptFile && filterType(t, { c in c.flags.has(~.nullable) }) == neverType) {
            reportImplicitAny(symbol.valueDeclaration, anyType, .normal)
            return anyType
        }
        return t
    }

    func getAssignmentDeclarationInitializerType(_ node: Node) -> Type {
        if node.kind == .binaryExpression {
            var t: Type = .none
            switch getAssignmentDeclarationKind(node) {
            case .moduleExports, .exportsProperty:
                t = getRegularTypeOfLiteralType(checkExpressionCached(getRightMostAssignedExpression(node)))
            case .thisProperty:
                if containsSameNamedThisProperty(node.asBinaryExpression.left, node.asBinaryExpression.right) {
                    return .none
                }
                fallthrough
            default:
                t = checkExpressionForMutableLocation(node.asBinaryExpression.right, .normal)
            }
            if isEmptyArrayLiteralType(t) && !hasParentWithTypeAnnotation(node.symbol) {
                reportImplicitAny(node, anyArrayType, .normal)
                return anyArrayType
            }
            return t
        }
        if node.kind == .callExpression {
            return getTypeFromPropertyDescriptor(node.arguments.nodes[2])
        }
        return .none
    }

    // Return true if the parent symbol of the given assignment declaration symbol has declaration with a type
    // annotation. For example, returns true for the symbol associated with `f.a` below:
    //
    //	const f: { (): void, a: string[] } = () => {};
    //	f.a = [];
    func hasParentWithTypeAnnotation(_ symbol: Symbol) -> Bool {
        if symbol.parent.exists && symbol.parent.valueDeclaration.exists && isFunctionExpressionOrArrowFunction(symbol.parent.valueDeclaration) {
            if case let possiblyAnnotatedSymbol = getSymbolOfNode(symbol.parent.valueDeclaration.parent), possiblyAnnotatedSymbol.exists, possiblyAnnotatedSymbol.valueDeclaration.exists {
                return possiblyAnnotatedSymbol.valueDeclaration.type.exists
            }
        }
        return false
    }

    func containsSameNamedThisProperty(_ thisProperty: Node, _ expression: Node) -> Bool {
        func visit(_ node: Node) -> Bool {
            if isMatchingReference(thisProperty, node) {
                return true
            }
            if node.isFunctionLike {
                return false
            }
            return node.forEachChild(visit)
        }
        return visit(expression)
    }

    func getTypeFromPropertyDescriptor(_ node: Node) -> Type {
        let objectLiteralType = checkExpressionCached(node)
        if case let valueType = getTypeOfPropertyOfType(objectLiteralType, SymbolName.value), valueType.exists {
            return valueType
        }
        if case let getFunc = getTypeOfPropertyOfType(objectLiteralType, Text("get")), getFunc.exists {
            if case let getSig = getSingleCallSignature(getFunc), getSig.exists {
                return getReturnTypeOfSignature(getSig)
            }
        }
        if case let setFunc = getTypeOfPropertyOfType(objectLiteralType, Text("set")), setFunc.exists {
            if case let setSig = getSingleCallSignature(setFunc), setSig.exists {
                return getTypeOfFirstParameterOfSignature(setSig)
            }
        }
        return anyType
    }

    // A property is considered a constructor declared property when all declaration sites are this.xxx assignments,
    // when no declaration sites have JSDoc type annotations, and when at least one declaration site is in the body of
    // a class constructor.
    func isConstructorDeclaredThisProperty(_ symbol: Symbol) -> (ThisAssignmentDeclarationKind, Node) {
        if symbol.valueDeclaration.isNone || !(symbol.valueDeclaration.kind == .binaryExpression) {
            return (.none, .none)
        }
        if case let (kind, ok) = thisExpandoKinds.lookup(symbol), ok {
            let (location, ok2) = thisExpandoLocations.lookup(symbol)
            if !ok2 {
                fatalError("location should be cached whenever this expando symbol is cached")
            }
            return (kind, location)
        }
        var allThis = true
        var typeAnnotation: Node = .none
        for declaration in symbol.declarationList {
            if !(declaration.kind == .binaryExpression) {
                allThis = false
                break
            }
            let bin = declaration.asBinaryExpression
            if getAssignmentDeclarationKind(declaration) == .thisProperty && (bin.left.kind != .elementAccessExpression || isStringOrNumericLiteralLike(bin.left.asElementAccessExpression.argumentExpression)) {
                if bin.type.exists {
                    typeAnnotation = bin.type
                }
            } else {
                allThis = false
                break
            }
        }
        var location: Node = .none
        var kind = ThisAssignmentDeclarationKind.none
        if allThis {
            if typeAnnotation.exists {
                location = typeAnnotation
                kind = .typed
            } else {
                location = getDeclaringConstructor(symbol)
                kind = location.isNone ? .method : .constructor
            }
        }
        thisExpandoKinds[symbol] = kind
        thisExpandoLocations[symbol] = location
        return (kind, location)
    }

    func isGlobalSymbolConstructor(_ node: Node) -> Bool {
        let symbol = getSymbolOfNode(node)
        let globalSymbol = getGlobalESSymbolConstructorTypeSymbolOrNil()
        return globalSymbol.exists && symbol == globalSymbol
    }

    func widenTypeForVariableLikeDeclaration(_ t: Type, _ declaration: Node, _ reportErrors: Bool) -> Type {
        var t = t
        if t.exists {
            // This special case is required for backwards compatibility with libraries that merge a `symbol` property into `SymbolConstructor`.
            // See https://github.com/microsoft/TypeScript/tsc/issues/1212
            if t.flags.has(.esSymbol) && isGlobalSymbolConstructor(declaration.parent) {
                t = getESSymbolLikeTypeForNode(declaration)
            }
            if reportErrors {
                reportErrorsFromWidening(declaration, t, .normal)
            }
            // always widen a 'unique symbol' type if the type was created for a different declaration.
            if t.flags.has(.uniqueESSymbol) && (declaration.kind == .bindingElement || declaration.type.isNone) && t.symbol != getSymbolOfDeclaration(declaration) {
                t = esSymbolType
            }
            return getWidenedType(t)
        }
        // Rest parameters default to type any[], other parameters default to type any
        if declaration.kind == .parameter && declaration.asParameterDeclaration.dotDotDotToken.exists {
            t = anyArrayType
        } else {
            t = anyType
        }
        // Report implicit any errors unless this is a private property within an ambient declaration
        if reportErrors {
            if !TSwift.declarationBelongsToPrivateAmbientMember(declaration) {
                reportImplicitAny(declaration, t, .normal)
            }
        }
        return t
    }

    func reportImplicitAny(_ declaration: Node, _ t: Type, _ wideningKind: WideningKind) {
        if declaration.isInJavaScriptFile && !isCheckJSEnabledForFile(declaration.sourceFile, compilerOptions) {
            // Only report implicit any errors/suggestions in TS and ts-check JS files
            return
        }
        let typeAsString = typeToString(getWidenedType(t))
        var diagnostic: Message!
        switch declaration.kind {
        case .binaryExpression, .propertyDeclaration, .propertySignature:
            diagnostic = noImplicitAny ? .member_0_implicitly_has_an_1_type : .member_0_implicitly_has_an_1_type_but_a_better_type_may_be_inferred_from_usage
        case .parameter:
            let param = declaration.asParameterDeclaration
            if param.name.kind == .identifier {
                let name = param.name.asIdentifier
                let originalKeywordKind = WellKnown.kind(of: name.text)
                if (declaration.parent.kind == .callSignature || declaration.parent.kind == .methodSignature || declaration.parent.kind == .functionType) && declaration.parent.parameters.nodes.contains(declaration) && (isTypeNodeKind(originalKeywordKind) || resolveName(declaration, name.text, .type, nil, true, false).exists) {
                    let newName = Text("arg\(declaration.parent.parameters.nodes.index(of: declaration))")
                    let typeName = declarationNameToString(param.name) + (param.dotDotDotToken.exists ? Text("[]") : Text.none)
                    errorOrSuggestion(noImplicitAny, declaration, .parameter_has_a_name_but_no_type_Did_you_mean_0_Colon_1, [.string(newName), .string(typeName)])
                    return
                }
            }
            if param.dotDotDotToken.exists {
                if noImplicitAny {
                    diagnostic = .rest_parameter_0_implicitly_has_an_any_type
                } else {
                    diagnostic = .rest_parameter_0_implicitly_has_an_any_type_but_a_better_type_may_be_inferred_from_usage
                }
            } else if noImplicitAny {
                diagnostic = .parameter_0_implicitly_has_an_1_type
            } else {
                diagnostic = .parameter_0_implicitly_has_an_1_type_but_a_better_type_may_be_inferred_from_usage
            }
        case .bindingElement:
            diagnostic = .binding_element_0_implicitly_has_an_1_type
            if !noImplicitAny {
                // Don't issue a suggestion for binding elements since the codefix doesn't yet support them.
                return
            }
        case .functionDeclaration, .methodDeclaration, .methodSignature, .getAccessor, .setAccessor, .functionExpression, .arrowFunction:
            if noImplicitAny && declaration.name.isNone {
                if wideningKind == .generatorYield {
                    error(declaration, .generator_implicitly_has_yield_type_0_Consider_supplying_a_return_type_annotation, [.string(typeAsString)])
                } else {
                    error(declaration, .function_expression_which_lacks_return_type_annotation_implicitly_has_an_0_return_type, [.string(typeAsString)])
                }
                return
            }
            if !noImplicitAny {
                diagnostic = .x_0_implicitly_has_an_1_return_type_but_a_better_type_may_be_inferred_from_usage
            } else if declaration.flags.has(.reparsed) {
                if case let name = declarationNameToString(getNameOfDeclaration(declaration)), !name.isEmpty {
                    error(declaration, .x_0_which_lacks_return_type_annotation_implicitly_has_an_1_return_type, [.string(name), .string(typeAsString)])
                } else {
                    error(declaration, .this_overload_implicitly_returns_the_type_0_because_it_lacks_a_return_type_annotation, [.string(typeAsString)])
                }
                return
            } else if wideningKind == .generatorYield {
                diagnostic = .x_0_which_lacks_return_type_annotation_implicitly_has_an_1_yield_type
            } else {
                diagnostic = .x_0_which_lacks_return_type_annotation_implicitly_has_an_1_return_type
            }
        case .mappedType:
            if noImplicitAny {
                error(declaration, .mapped_object_type_implicitly_has_an_any_template_type)
            }
            return
        default:
            if noImplicitAny {
                diagnostic = .variable_0_implicitly_has_an_1_type
            } else {
                diagnostic = .variable_0_implicitly_has_an_1_type_but_a_better_type_may_be_inferred_from_usage
            }
        }
        errorOrSuggestion(noImplicitAny, declaration, diagnostic, [.string(declarationNameToString(getNameOfDeclaration(declaration))), .string(typeAsString)])
    }

    func getWidenedType(_ t: Type) -> Type {
        return getWidenedTypeWithContext(t, .none)
    }

    func getWidenedTypeWithContext(_ t: Type, _ context: WideningContext) -> Type {
        if t.objectFlags.has(.requiresWidening) {
            if context.isNone {
                if case let cached = cachedTypes[CachedTypeKey(kind: .widened, typeId: t.id)], cached.exists {
                    return cached
                }
            }
            var result: Type = .none
            if t.flags.has(.any | .nullable) {
                result = anyType
            } else if isObjectLiteralType(t) {
                result = getWidenedTypeOfObjectLiteral(t, context)
            } else if t.flags.has(.union) {
                var unionContext = context
                if unionContext.isNone {
                    unionContext = WideningContext.make(siblings: t.types)
                }
                let widenedTypes = t.types.sameMapped({ (t: Type) -> Type in
                    if t.flags.has(.nullable) {
                        return t
                    }
                    return getWidenedTypeWithContext(t, unionContext)
                })
                // Widening an empty object literal transitions from a highly restrictive type to
                // a highly inclusive one. For that reason we perform subtype reduction here if the
                // union includes empty object types (e.g. reducing {} | string to just {}).
                result = getUnionTypeEx(widenedTypes, widenedTypes.some(isEmptyObjectType) ? .subtype : .literal, .none, .none)
            } else if t.flags.has(.intersection) {
                result = getIntersectionType(t.types.sameMapped(getWidenedType))
            } else if isArrayOrTupleType(t) {
                result = createTypeReference(t.target, getTypeArguments(t).sameMapped(getWidenedType))
            }
            if result.exists && context.isNone {
                cachedTypes[CachedTypeKey(kind: .widened, typeId: t.id)] = result
            }
            return result.or(t)
        }
        return t
    }

    func getWidenedTypeOfObjectLiteral(_ t: Type, _ context: WideningContext) -> Type {
        if context.exists {
            if case let cached = context.widenedTypes[t], cached.exists {
                return cached
            }
        }
        let properties = getPropertiesOfObjectType(t)
        let members = SymbolTable.make(room: properties.count)
        for prop in properties {
            members.set(prop.name, getWidenedProperty(prop, context))
        }
        if context.exists {
            for prop in getPropertiesOfContext(context) {
                if case let (_, ok) = members.lookup(prop.name), !ok {
                    members.set(prop.name, getUndefinedProperty(prop))
                }
            }
        }
        let result = newAnonymousType(t.symbol, members, .none, .none, getIndexInfosOfType(t).sameMapped({ info in newIndexInfo(info.keyType, getWidenedType(info.valueType), info.isReadonly, info.declaration, info.components) }))
        // Retain js literal flag through widening
        result.objectFlags |= t.objectFlags & (.jsLiteral | .nonInferrableType)
        // Only cache in child contexts since the root context never widens a particular object literal type more than once
        if context.exists && context.parent.exists {
            if context.widenedTypes.isNone {
                context.widenedTypes = Map<Type, Type>.make()
            }
            context.widenedTypes[t] = result
        }
        return result
    }

    func getWidenedProperty(_ prop: Symbol, _ context: WideningContext) -> Symbol {
        if !prop.flags.has(.property) {
            // Since get accessors already widen their return value there is no need to
            // widen accessor based properties here.
            return prop
        }
        let original = getTypeOfSymbol(prop)
        var propContext: WideningContext = .none
        if context.exists {
            propContext = context.getChildContext(prop.name)
        }
        let widened = getWidenedTypeWithContext(original, propContext)
        if widened == original {
            return prop
        }
        return createSymbolWithType(prop, widened)
    }

    func getPropertiesOfContext(_ context: WideningContext) -> Slice<Symbol> {
        if context.resolvedProperties.isNone {
            var names = OrderedMap<Text, Symbol>.none
            for t in getSiblingsOfContext(context) {
                if isObjectLiteralType(t) && !t.objectFlags.has(.containsSpread) {
                    for prop in getPropertiesOfType(t) {
                        names.set(prop.name, prop)
                    }
                }
            }
            context.resolvedProperties = names.values
        }
        return context.resolvedProperties
    }

    func getSiblingsOfContext(_ context: WideningContext) -> Slice<Type> {
        if context.siblings.isNone {
            var siblings = Slice<Type>.empty
            for t in getSiblingsOfContext(context.parent) {
                if isObjectLiteralType(t) {
                    let prop = getPropertyOfObjectType(t, context.propertyName)
                    if prop.exists {
                        siblings.append(contentsOf: getTypeOfSymbol(prop).distributed)
                    }
                }
            }
            context.siblings = siblings
        }
        return context.siblings
    }

    func getUndefinedProperty(_ prop: Symbol) -> Symbol {
        if case let cached = undefinedProperties[prop], cached.exists {
            return cached
        }
        let result = createSymbolWithType(prop, undefinedOrMissingType)
        result.flags = result.flags | .optional
        undefinedProperties[prop] = result
        return result
    }

    func getTypeOfEnumMember(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            links.resolvedType = getDeclaredTypeOfEnumMember(symbol)
        }
        return links.resolvedType
    }

    func getTypeOfAccessors(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            if !pushTypeResolution(Entity(symbol), .type) {
                return errorType
            }
            let getter = getDeclarationOfKind(symbol, .getAccessor)
            let setter = getDeclarationOfKind(symbol, .setAccessor)
            let accessor = symbol.declarationList.find(isAutoAccessorPropertyDeclaration)
            // We try to resolve a getter type annotation, a setter type annotation, or a getter function
            // body return type inference, in that order.
            var t = getAnnotatedAccessorType(getter)
            if t.isNone {
                t = getAnnotatedAccessorType(setter)
            }
            if t.isNone {
                t = getAnnotatedAccessorType(accessor)
            }
            if t.isNone && getter.exists {
                if case let body = getter.body, body.exists {
                    t = shared(getter, isReturned: true) { getReturnTypeFromBody(getter, .normal) }
                }
            }
            if t.isNone && accessor.exists {
                t = getWidenedTypeForVariableLikeDeclaration(accessor, true)
            }
            if t.isNone {
                if setter.exists && !isPrivateWithinAmbient(setter) {
                    errorOrSuggestion(noImplicitAny, setter, .property_0_implicitly_has_type_any_because_its_set_accessor_lacks_a_parameter_type_annotation, [.string(symbolToString(symbol))])
                } else if getter.exists && !isPrivateWithinAmbient(getter) {
                    errorOrSuggestion(noImplicitAny, getter, .property_0_implicitly_has_type_any_because_its_get_accessor_lacks_a_return_type_annotation, [.string(symbolToString(symbol))])
                } else if accessor.exists && !isPrivateWithinAmbient(accessor) {
                    errorOrSuggestion(noImplicitAny, accessor, .member_0_implicitly_has_an_1_type, [.string(symbolToString(symbol)), .string(Text("any"))])
                }
                t = anyType
            }
            if !popTypeResolution() {
                if getAnnotatedAccessorTypeNode(getter).exists {
                    error(getter, .x_0_is_referenced_directly_or_indirectly_in_its_own_type_annotation, [.string(symbolToString(symbol))])
                } else if getAnnotatedAccessorTypeNode(setter).exists {
                    error(setter, .x_0_is_referenced_directly_or_indirectly_in_its_own_type_annotation, [.string(symbolToString(symbol))])
                } else if getAnnotatedAccessorTypeNode(accessor).exists {
                    error(setter, .x_0_is_referenced_directly_or_indirectly_in_its_own_type_annotation, [.string(symbolToString(symbol))])
                } else if getter.exists && noImplicitAny {
                    error(getter, .x_0_implicitly_has_return_type_any_because_it_does_not_have_a_return_type_annotation_and_is_referenced_directly_or_indirectly_in_one_of_its_return_expressions, [.string(symbolToString(symbol))])
                }
                t = anyType
            }
            if links.resolvedType.isNone {
                links.resolvedType = t
            }
        }
        return links.resolvedType
    }

    func getWriteTypeOfAccessors(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.writeType.isNone {
            if !pushTypeResolution(Entity(symbol), .writeType) {
                return errorType
            }
            var setter = getDeclarationOfKind(symbol, .setAccessor)
            if setter.isNone {
                let propDeclaration = getDeclarationOfKind(symbol, .propertyDeclaration)
                if propDeclaration.exists && isAutoAccessorPropertyDeclaration(propDeclaration) {
                    setter = propDeclaration
                }
            }
            var writeType = getAnnotatedAccessorType(setter)
            if !popTypeResolution() {
                if getAnnotatedAccessorTypeNode(setter).exists {
                    error(setter, .x_0_is_referenced_directly_or_indirectly_in_its_own_type_annotation, [.string(symbolToString(symbol))])
                }
                writeType = anyType
            }
            // Absent an explicit setter type annotation we use the read type of the accessor.
            if links.writeType.isNone {
                if writeType.exists {
                    links.writeType = writeType
                } else {
                    links.writeType = getTypeOfAccessors(symbol)
                }
            }
        }
        return links.writeType
    }

    func getTypeOfAlias(_ symbol: Symbol) -> Type {
        let links = valueSymbolLinks.get(symbol)
        if links.resolvedType.isNone {
            if !pushTypeResolution(Entity(symbol), .type) {
                return errorType
            }
            let targetSymbol = resolveAlias(symbol)
            let exportSymbol = getTargetOfAliasDeclaration(getDeclarationOfAliasSymbol(symbol), false)
            // It only makes sense to get the type of a value symbol. If the result of resolving
            // the alias is not a value, then it has no type. To get the type associated with a
            // type symbol, call getDeclaredTypeOfSymbol.
            // This check is important because without it, a call to getTypeOfSymbol could end
            // up recursively calling getTypeOfAlias, causing a stack overflow.
            if links.resolvedType.isNone {
                if getSymbolFlags(targetSymbol).has(.value) {
                    links.resolvedType = getTypeOfSymbol(targetSymbol)
                } else {
                    links.resolvedType = errorType
                }
            }
            if !popTypeResolution() {
                reportCircularityError(exportSymbol.or(symbol))
                if links.resolvedType.isNone {
                    links.resolvedType = errorType
                }
                return links.resolvedType
            }
        }
        return links.resolvedType
    }

    func addOptionality(_ t: Type) -> Type {
        return addOptionalityEx(t, false, true)
    }

    func addOptionalityEx(_ t: Type, _ isProperty: Bool, _ isOptional: Bool) -> Type {
        if strictNullChecks && isOptional {
            return getOptionalType(t, isProperty)
        }
        return t
    }

    func getOptionalType(_ t: Type, _ isProperty: Bool) -> Type {
        assert(strictNullChecks)
        let missingOrUndefined = isProperty ? undefinedOrMissingType : undefinedType
        if t == missingOrUndefined || t.flags.has(.union) && t.types[0] == missingOrUndefined {
            return t
        }
        return getUnionType(.of(t, missingOrUndefined))
    }

    // Add undefined or null or both to a type if they are missing.
    func getNullableType(_ t: Type, _ flags: TypeFlags) -> Type {
        let missing = (flags & ~t.flags) & (.undefined | .null)
        if missing.isEmpty {
            return t
        } else if missing == .undefined {
            return getUnionType(.of(t, undefinedType))
        } else if missing == .null {
            return getUnionType(.of(t, nullType))
        }
        return getUnionType(.of(t, undefinedType, nullType))
    }

    func getNonNullableType(_ t: Type) -> Type {
        if strictNullChecks {
            return getAdjustedTypeWithFacts(t, .neUndefinedOrNull)
        }
        return t
    }

    func isNullableType(_ t: Type) -> Bool {
        return hasTypeFacts(t, .isUndefinedOrNull)
    }

    func getNonNullableTypeIfNeeded(_ t: Type) -> Type {
        if isNullableType(t) {
            return getNonNullableType(t)
        }
        return t
    }

    func getDeclarationNodeFlagsFromSymbol(_ s: Symbol) -> NodeFlags {
        if s.valueDeclaration.exists {
            return getCombinedNodeFlagsCached(s.valueDeclaration)
        }
        return .none
    }

    func getCombinedNodeFlagsCached(_ node: Node) -> NodeFlags {
        // we hold onto the last node and result to speed up repeated lookups against the same node.
        if lastGetCombinedNodeFlagsNode == node {
            return lastGetCombinedNodeFlagsResult
        }
        lastGetCombinedNodeFlagsNode = node
        lastGetCombinedNodeFlagsResult = node.combinedFlags
        return lastGetCombinedNodeFlagsResult
    }

    func isVarConstLike(_ node: Node) -> Bool {
        let blockScopeKind = getCombinedNodeFlagsCached(node) & .blockScoped
        return blockScopeKind == .const || blockScopeKind == .using || blockScopeKind == .awaitUsing
    }

    func getEffectivePropertyNameForPropertyNameNode(_ node: Node) -> (Text, Bool) {
        var name = getPropertyNameForPropertyNameNode(node)
        if name != SymbolName.missing {
            return (name, true)
        } else if node.kind == .computedPropertyName {
            // This is cached so `getTypeOfExpression` isn't constantly reinvoked for every property name lookup
            let links = computedNameLinks.get(node)
            if links.exists && !links.hasName.isUnknown {
                return (links.name, links.hasName.isTrue)
            }
            let (name, exists) = tryGetNameFromType(getTypeOfExpression(node.expression))
            links.name = name
            links.hasName = boolToTristate(exists)
            return (name, exists)
        }
        return (Text.none, false)
    }

    func tryGetNameFromType(_ t: Type) -> (Text, Bool) {
        var name: Text = .none
        var ok: Bool = false
        if t.flags.has(.uniqueESSymbol) {
            return (t.name, true)
        } else if t.flags.has(.stringLiteral) {
            let s = getStringLiteralValue(t)
            return (s, true)
        } else if t.flags.has(.numberLiteral) {
            let s = Text(number: getNumberLiteralValue(t))
            return (s, true)
        } else {
            return (Text.none, false)
        }
    }

    func getCombinedModifierFlagsCached(_ node: Node) -> ModifierFlags {
        // we hold onto the last node and result to speed up repeated lookups against the same node.
        if lastGetCombinedModifierFlagsNode == node {
            return lastGetCombinedModifierFlagsResult
        }
        lastGetCombinedModifierFlagsNode = node
        lastGetCombinedModifierFlagsResult = node.combinedModifierFlags
        return lastGetCombinedModifierFlagsResult
    }
}
