extension Checker {
    func checkIdentifier(_ node: Node, _ checkMode: CheckMode) -> Type {
        if isThisInTypeQuery(node) {
            return checkThisExpression(node)
        }
        let symbol = getResolvedSymbol(node)
        if symbol == unknownSymbol {
            return errorType
        }
        if symbol == argumentsSymbol {
            if isInPropertyInitializerOrClassStaticBlock(node, true) {
                error(node, .x_arguments_cannot_be_referenced_in_property_initializers_or_class_static_initialization_blocks)
                return errorType
            }
            return getTypeOfSymbol(symbol)
        }
        if shouldMarkIdentifierAliasReferenced(node) {
            markLinkedReferences(node, .identifier, .none, .none)
        }
        let localOrExportSymbol = getExportSymbolOfValueSymbolIfExported(symbol)
        let targetSymbol = resolveAliasWithDeprecationCheck(localOrExportSymbol, node)
        if !targetSymbol.declarationList.isEmpty && isDeprecatedSymbol(targetSymbol) && isUncalledFunctionReference(node, targetSymbol) {
            addDeprecatedSuggestion(node, targetSymbol.declarationList, node.text)
        }
        var declaration = localOrExportSymbol.valueDeclaration
        let immediateDeclaration = declaration
        // If the identifier is declared in a binding pattern for which we're currently computing the implied type and the
        // reference occurs with the same binding pattern, return the non-inferrable any type. This for example occurs in
        // 'const [a, b = a + 1] = [2]' when we're computing the contextual type for the array literal '[2]'.
        if (declaration.exists && declaration.kind == .bindingElement && contextualBindingPatterns.contains(declaration.parent) && findAncestor(node, { parent in parent == declaration.parent }).exists) {
            return nonInferrableAnyType
        }
        var t = getNarrowedTypeOfSymbol(localOrExportSymbol, node)
        let assignmentKind = getAssignmentTargetKind(node)
        if assignmentKind != .none {
            if !localOrExportSymbol.flags.has(.variable) && !(node.isInJavaScriptFile && localOrExportSymbol.flags.has(.valueModule)) {
                var assignmentError: Message!
                if localOrExportSymbol.flags.has(.enum) {
                    assignmentError = .cannot_assign_to_0_because_it_is_an_enum
                } else if localOrExportSymbol.flags.has(.class) {
                    assignmentError = .cannot_assign_to_0_because_it_is_a_class
                } else if localOrExportSymbol.flags.has(.module) {
                    assignmentError = .cannot_assign_to_0_because_it_is_a_namespace
                } else if localOrExportSymbol.flags.has(.function) {
                    assignmentError = .cannot_assign_to_0_because_it_is_a_function
                } else if localOrExportSymbol.flags.has(.alias) {
                    assignmentError = .cannot_assign_to_0_because_it_is_an_import
                } else {
                    assignmentError = .cannot_assign_to_0_because_it_is_not_a_variable
                }
                error(node, assignmentError, [.string(symbolToString(symbol))])
                return errorType
            }
            if isReadonlySymbol(localOrExportSymbol) {
                if localOrExportSymbol.flags.has(.variable) {
                    error(node, .cannot_assign_to_0_because_it_is_a_constant, [.string(symbolToString(symbol))])
                } else {
                    error(node, .cannot_assign_to_0_because_it_is_a_read_only_property, [.string(symbolToString(symbol))])
                }
                return errorType
            }
        }
        let isAlias = localOrExportSymbol.flags.has(.alias)
        // We only narrow variables and parameters occurring in a non-assignment position. For all other
        // entities we simply return the declared type.
        if localOrExportSymbol.flags.has(.variable) {
            if assignmentKind == .definite {
                if isInCompoundLikeAssignment(node) {
                    return getBaseTypeOfLiteralType(t)
                }
                return t
            }
        } else if isAlias {
            declaration = getDeclarationOfAliasSymbol(symbol)
        } else {
            return t
        }
        if declaration.isNone {
            return t
        }
        t = getNarrowableTypeForReference(t, node, checkMode)
        // The declaration container is the innermost function that encloses the declaration of the variable
        // or parameter. The flow container is the innermost function starting with which we analyze the control
        // flow graph to determine the control flow based type.
        let isParameter = declaration.rootDeclaration.kind == .parameter
        let declarationContainer = getControlFlowContainer(declaration)
        var flowContainer = getControlFlowContainer(node)
        let isOuterVariable = flowContainer != declarationContainer
        let isSpreadDestructuringAssignmentTarget = node.parent.exists && node.parent.parent.exists && node.parent.kind == .spreadAssignment && isDestructuringAssignmentTarget(node.parent.parent)
        let isModuleExports = symbol.flags.has(.moduleExports)
        let typeIsAutomatic = t == autoType || t == autoArrayType
        let isAutomaticTypeInNonNull = typeIsAutomatic && node.parent.kind == .nonNullExpression
        // When the control flow originates in a function expression, arrow function, method, or accessor, and
        // we are referencing a closed-over const variable or parameter or mutable local variable past its last
        // assignment, we extend the origin of the control flow analysis to include the immediately enclosing
        // control flow container.
        while flowContainer != declarationContainer && (isFunctionExpressionOrArrowFunction(flowContainer) || isObjectLiteralOrClassExpressionMethodOrAccessor(flowContainer)) && (isConstantVariable(localOrExportSymbol) && t != autoArrayType || isParameterOrMutableLocalVariable(localOrExportSymbol) && isPastLastAssignment(localOrExportSymbol, node)) {
            flowContainer = getControlFlowContainer(flowContainer)
        }
        // We only look for uninitialized variables in strict null checking mode, and only when we can analyze
        // the entire control flow graph from the variable's declaration (i.e. when the flow container and
        // declaration container are the same).
        let isNeverInitialized = immediateDeclaration.exists && immediateDeclaration.kind == .variableDeclaration && !isForInOrOfStatement(immediateDeclaration.parent.parent) && immediateDeclaration.initializer.isNone && immediateDeclaration.asVariableDeclaration.exclamationToken.isNone && isMutableLocalVariableDeclaration(immediateDeclaration) && !isSymbolAssignedDefinitely(symbol)
        let assumeInitialized = isParameter || isAlias || (isOuterVariable && !isNeverInitialized) || isSpreadDestructuringAssignmentTarget || isModuleExports || isSameScopedBindingElement(node, declaration) || t != autoType && t != autoArrayType && (!strictNullChecks || t.flags.has(.anyOrUnknown | .void) || isInTypeQuery(node) || isInAmbientOrTypeNode(node) || node.parent.kind == .exportSpecifier) || node.parent.kind == .nonNullExpression || declaration.kind == .variableDeclaration && declaration.asVariableDeclaration.exclamationToken.exists || declaration.flags.has(.ambient)
        var initialType: Type = .none
        if isAutomaticTypeInNonNull {
            initialType = undefinedType
        } else if assumeInitialized && isParameter {
            initialType = removeOptionalityFromDeclaredType(t, declaration)
        } else if assumeInitialized {
            initialType = t
        } else if typeIsAutomatic {
            initialType = undefinedType
        } else {
            initialType = getOptionalType(t, false)
        }
        var flowType: Type = .none
        if isAutomaticTypeInNonNull {
            flowType = getNonNullableType(getFlowTypeOfReferenceEx(node, t, initialType, flowContainer, .none))
        } else {
            flowType = getFlowTypeOfReferenceEx(node, t, initialType, flowContainer, .none)
        }
        // A variable is considered uninitialized when it is possible to analyze the entire control flow graph
        // from declaration to use, and when the variable's declared type doesn't include undefined but the
        // control flow based type does include undefined.
        if !isEvolvingArrayOperationTarget(node) && (t == autoType || t == autoArrayType) {
            if flowType == autoType || flowType == autoArrayType {
                if noImplicitAny {
                    error(getNameOfDeclaration(declaration), .variable_0_implicitly_has_type_1_in_some_locations_where_its_type_cannot_be_determined, [.string(symbolToString(symbol)), .string(typeToString(flowType))])
                    error(node, .variable_0_implicitly_has_an_1_type, [.string(symbolToString(symbol)), .string(typeToString(flowType))])
                }
                return convertAutoToAny(flowType)
            }
        } else if !assumeInitialized && !containsUndefinedType(t) && containsUndefinedType(flowType) {
            error(node, .variable_0_is_used_before_being_assigned, [.string(symbolToString(symbol))])
            // Return the declared type to reduce follow-on errors
            return t
        }
        if assignmentKind != .none {
            // Identifier is target of a compound assignment
            return getBaseTypeOfLiteralType(flowType)
        }
        return flowType
    }

    func isSameScopedBindingElement(_ node: Node, _ declaration: Node) -> Bool {
        if declaration.kind == .bindingElement {
            let bindingElement = findAncestor(node, { $0.kind == .bindingElement })
            return bindingElement.exists && bindingElement.rootDeclaration == declaration.rootDeclaration
        }
        return false
    }

    // Remove undefined from the annotated type of a parameter when there is an initializer (that doesn't include undefined)
    func removeOptionalityFromDeclaredType(_ declaredType: Type, _ declaration: Node) -> Type {
        let removeUndefined = strictNullChecks && declaration.kind == .parameter && declaration.initializer.exists && hasTypeFacts(declaredType, .isUndefined) && !parameterInitializerContainsUndefined(declaration)
        if removeUndefined {
            return getTypeWithFacts(declaredType, .neUndefined)
        }
        return declaredType
    }

    func parameterInitializerContainsUndefined(_ declaration: Node) -> Bool {
        let links = nodeLinks.get(declaration)
        if !links.flags.has(.initializerIsUndefinedComputed) {
            if !pushTypeResolution(Entity(declaration), .initializerIsUndefined) {
                reportCircularityError(declaration.symbol)
                return true
            }
            let containsUndefined = hasTypeFacts(checkDeclarationInitializer(declaration, .normal, .none), .isUndefined)
            if !popTypeResolution() {
                reportCircularityError(declaration.symbol)
                return true
            }
            if !links.flags.has(.initializerIsUndefinedComputed) {
                links.flags |= .initializerIsUndefinedComputed | (containsUndefined ? .initializerIsUndefined : .none)
            }
        }
        return links.flags.has(.initializerIsUndefined)
    }

    func isInAmbientOrTypeNode(_ node: Node) -> Bool {
        return node.flags.has(.ambient) || findAncestor(node, { n in n.kind == .interfaceDeclaration || n.kind == .typeAliasDeclaration || n.kind == .jsTypeAliasDeclaration || n.kind == .typeLiteral }).exists
    }

    func checkPropertyAccessExpression(_ node: Node, _ checkMode: CheckMode, _ writeOnly: Bool) -> Type {
        if node.flags.has(.optionalChain) {
            return checkPropertyAccessChain(node, checkMode)
        }
        let expr = node.expression
        return checkPropertyAccessExpressionOrQualifiedName(node, expr, checkNonNullExpression(expr), node.asPropertyAccessExpression.name, checkMode, writeOnly)
    }

    func checkPropertyAccessChain(_ node: Node, _ checkMode: CheckMode) -> Type {
        let leftType = checkExpression(node.expression)
        let nonOptionalType = getOptionalExpressionType(leftType, node.expression)
        return propagateOptionalTypeMarker(checkPropertyAccessExpressionOrQualifiedName(node, node.expression, checkNonNullType(nonOptionalType, node.expression), node.name, checkMode, false), node, nonOptionalType != leftType)
    }

    func checkPropertyAccessExpressionOrQualifiedName(_ node: Node, _ left: Node, _ leftType: Type, _ right: Node, _ checkMode: CheckMode, _ writeOnly: Bool) -> Type {
        let parentSymbol = getResolvedSymbolOrNil(left)
        let assignmentKind = getAssignmentTargetKind(node)
        var widenedType = leftType
        if assignmentKind != .none || isMethodAccessForCall(node) {
            widenedType = getWidenedType(leftType)
        }
        let apparentType = getApparentType(widenedType)
        let isAnyLike = isTypeAny(apparentType) || apparentType == silentNeverType
        var prop: Symbol = .none
        if right.kind == .privateIdentifier {
            if languageVersion < languageFeatureMinimumTarget.privateNamesAndClassStaticBlocks || languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators || !compilerOptions.getUseDefineForClassFields() {
                if assignmentKind != .none {
                    checkExternalEmitHelpers(node, .classPrivateFieldSet)
                }
                if assignmentKind != .definite {
                    checkExternalEmitHelpers(node, .classPrivateFieldGet)
                }
            }
            let lexicallyScopedSymbol = lookupSymbolForPrivateIdentifierDeclaration(right.text, right)
            if assignmentKind != .none && lexicallyScopedSymbol.exists && lexicallyScopedSymbol.valueDeclaration.exists && lexicallyScopedSymbol.valueDeclaration.kind == .methodDeclaration {
                grammarErrorOnNode(right, .cannot_assign_to_private_method_0_Private_methods_are_not_writable, [.string(right.text)])
            }
            if isAnyLike {
                if lexicallyScopedSymbol.exists {
                    if isErrorType(apparentType) {
                        return errorType
                    }
                    return apparentType
                }
                if getContainingClassExcludingClassDecorators(right).isNone {
                    grammarErrorOnNode(right, .private_identifiers_are_not_allowed_outside_class_bodies)
                    return anyType
                }
            }
            if lexicallyScopedSymbol.exists {
                prop = getPrivateIdentifierPropertyOfType(leftType, lexicallyScopedSymbol)
            }
            if prop.isNone {
                // Check for private-identifier-specific shadowing and lexical-scoping errors.
                if checkPrivateIdentifierPropertyAccess(leftType, right, lexicallyScopedSymbol) {
                    return errorType
                }
                let containingClass = getContainingClassExcludingClassDecorators(right)
                if containingClass.exists && isPlainJSFile(containingClass.sourceFile, compilerOptions.checkJs) {
                    grammarErrorOnNode(right, .private_field_0_must_be_declared_in_an_enclosing_class, [.string(right.text)])
                }
            } else {
                let isSetonlyAccessor = prop.flags.has(.setAccessor) && !prop.flags.has(.getAccessor)
                if isSetonlyAccessor && assignmentKind != .definite {
                    error(node, .private_accessor_was_defined_without_a_getter)
                }
            }
        } else {
            if isAnyLike {
                if left.kind == .identifier && parentSymbol.exists {
                    markLinkedReferences(node, .property, .none, leftType)
                }
                if isErrorType(apparentType) {
                    return errorType
                }
                return apparentType
            }
            prop = getPropertyOfTypeEx(apparentType, right.text, isConstEnumObjectType(apparentType), node.kind == .qualifiedName)
        }
        markLinkedReferences(node, .property, prop, leftType)
        var propType: Type = .none
        if prop.isNone {
            var indexInfo: IndexInfo = .none
            if !(right.kind == .privateIdentifier) && (assignmentKind == .none || !isGenericObjectType(leftType) || isThisTypeParameter(leftType)) {
                indexInfo = getApplicableIndexInfoForName(apparentType, right.text)
            }
            if indexInfo.isNone {
                let isUncheckedJS = isUncheckedJSSuggestion(node, leftType.symbol, true)
                if !isUncheckedJS && isJSLiteralType(leftType) {
                    return anyType
                }
                if leftType.symbol == globalThisSymbol {
                    let globalSymbol = globalThisSymbol.exports[right.text]
                    if globalSymbol.exists && globalSymbol.flags.has(.blockScoped) {
                        error(right, .property_0_does_not_exist_on_type_1, [.string(right.text), .string(typeToString(leftType))])
                    } else if noImplicitAny {
                        error(right, .element_implicitly_has_an_any_type_because_type_0_has_no_index_signature, [.string(typeToString(leftType))])
                    }
                    return anyType
                }
                if !right.text.isEmpty && !checkAndReportErrorForExtendingInterface(node) {
                    addDeferredDiagnostic({ [self] in
                        // must be deferred because reporting this error can cause us to materialize the containing type completely (to print it), leading to erroneous circularity errors
                        reportNonexistentProperty(right, isThisTypeParameter(leftType) ? apparentType : leftType, isUncheckedJS)
                    })
                }
                return errorType
            }
            if indexInfo.isReadonly && (isAssignmentTarget(node) || isDeleteTarget(node)) {
                error(node, .index_signature_in_type_0_only_permits_reading, [.string(typeToString(apparentType))])
            }
            propType = indexInfo.valueType
            if compilerOptions.noUncheckedIndexedAccess == .true && getAssignmentTargetKind(node) != .definite {
                propType = getUnionType(.of(propType, missingType))
            }
            if compilerOptions.noPropertyAccessFromIndexSignature == .true && node.kind == .propertyAccessExpression {
                error(right, .property_0_comes_from_an_index_signature_so_it_must_be_accessed_with_0, [.string(right.text)])
            }
            if indexInfo.declaration.exists && isDeprecatedDeclaration(indexInfo.declaration) {
                addDeprecatedSuggestion(right, .of(indexInfo.declaration), right.text)
            }
        } else {
            let targetPropSymbol = resolveAliasWithDeprecationCheck(prop, right)
            if isDeprecatedSymbol(targetPropSymbol) && isUncalledFunctionReference(node, targetPropSymbol) && targetPropSymbol.declarationList.exists {
                addDeprecatedSuggestion(right, targetPropSymbol.declarationList, right.text)
            }
            checkPropertyNotUsedBeforeDeclaration(prop, node, right)
            markPropertyAsReferenced(prop, node, isSelfTypeAccess(left, parentSymbol))
            symbolNodeLinks.get(node).resolvedSymbol = prop
            checkPropertyAccessibility(node, left.kind == .superKeyword, isWriteAccess(node), apparentType, prop)
            if isAssignmentToReadonlyEntity(node, prop, assignmentKind) {
                error(right, .cannot_assign_to_0_because_it_is_a_read_only_property, [.string(right.text)])
                return errorType
            }
            if isThisPropertyAccessInConstructor(node, prop) {
                propType = autoType
            } else if writeOnly || isWriteOnlyAccess(node) {
                propType = getWriteTypeOfSymbol(prop)
            } else {
                propType = getTypeOfSymbol(prop)
            }
        }
        return getFlowTypeOfAccessExpression(node, prop, propType, right, checkMode)
    }

    func getFlowTypeOfAccessExpression(_ node: Node, _ prop: Symbol, _ propType: Type, _ errorNode: Node, _ checkMode: CheckMode) -> Type {
        var propType = propType
        // Only compute control flow type if this is a property access expression that isn't an
        // assignment target, and the referenced property was declared as a variable, property,
        // accessor, or optional method.
        let assignmentKind = getAssignmentTargetKind(node)
        if assignmentKind == .definite {
            return removeMissingType(propType, prop.exists && prop.flags.has(.optional))
        }
        if prop.exists && !prop.flags.has(.variable | .property | .accessor) && !(prop.flags.has(.method) && propType.flags.has(.union)) {
            return propType
        }
        if propType == autoType {
            return getFlowTypeOfProperty(node, prop)
        }
        propType = getNarrowableTypeForReference(propType, node, checkMode)
        // If strict null checks and strict property initialization checks are enabled, if we have
        // a this.xxx property access, if the property is an instance property without an initializer,
        // and if we are in a constructor of the same class as the property declaration, assume that
        // the property is uninitialized at the top of the control flow.
        var assumeUninitialized = false
        if strictNullChecks && prop.exists {
            if case let declaration = prop.valueDeclaration, declaration.exists {
                if strictPropertyInitialization && isAccessExpression(node) && node.expression.kind == .thisKeyword {
                    if isPropertyWithoutInitializer(declaration) && !isStatic(declaration) {
                        let flowContainer = getControlFlowContainer(node)
                        if flowContainer.kind == .constructor && flowContainer.parent == declaration.parent && !declaration.flags.has(.ambient) {
                            assumeUninitialized = true
                        }
                    }
                } else if declaration.kind == .binaryExpression && declaration.asBinaryExpression.left.kind == .propertyAccessExpression && getControlFlowContainer(node) == getControlFlowContainer(declaration) {
                    assumeUninitialized = true
                }
            }
        }
        let flowType = getFlowTypeOfReferenceEx(node, propType, addOptionalityEx(propType, false, assumeUninitialized), .none, .none)
        if assumeUninitialized && !containsUndefinedType(propType) && containsUndefinedType(flowType) {
            error(errorNode, .property_0_is_used_before_being_assigned, [.string(symbolToString(prop))])
            // Return the declared type to reduce follow-on errors
            return propType
        }
        if assignmentKind != .none {
            return getBaseTypeOfLiteralType(flowType)
        }
        return flowType
    }

    func getControlFlowContainer(_ node: Node) -> Node {
        return findAncestor(node.parent, { node in node.isFunctionLike && getImmediatelyInvokedFunctionExpression(node).isNone || node.kind == .moduleBlock || node.kind == .sourceFile || node.kind == .propertyDeclaration })
    }

    func getFlowTypeOfProperty(_ reference: Node, _ prop: Symbol) -> Type {
        var initialType = undefinedType
        if prop.exists && prop.valueDeclaration.exists && (!isAutoTypedProperty(prop) || prop.valueDeclaration.modifierFlags.has(.ambient)) {
            if case let baseType = getTypeOfPropertyInBaseClass(prop), baseType.exists {
                initialType = baseType
            }
        }
        return getFlowTypeOfReferenceEx(reference, autoType, initialType, .none, .none)
    }

    // Return the inherited type of the given property or undefined if property doesn't exist in a base class.
    func getTypeOfPropertyInBaseClass(_ property: Symbol) -> Type {
        let classType = getDeclaringClass(property)
        if classType.exists {
            let baseClassTypes = getBaseTypes(classType)
            if !baseClassTypes.isEmpty {
                return getTypeOfPropertyOfType(baseClassTypes[0], property.name)
            }
        }
        return .none
    }

    func isMethodAccessForCall(_ node: Node) -> Bool {
        var node = node
        while node.parent.kind == .parenthesizedExpression {
            node = node.parent
        }
        return isCallOrNewExpression(node.parent) && node.parent.expression == node
    }

    // Lookup the private identifier lexically.
    func lookupSymbolForPrivateIdentifierDeclaration(_ propName: Text, _ location: Node) -> Symbol {
        var containingClass = getContainingClassExcludingClassDecorators(location)
        while containingClass.exists {
            let symbol = containingClass.symbol
            let name = symbol.privateName(propName)
            var prop = symbol.members[name]
            if prop.exists {
                return prop
            }
            prop = symbol.exports[name]
            if prop.exists {
                return prop
            }
            containingClass = containingClass.containingClass
        }
        return .none
    }

    func getPrivateIdentifierPropertyOfType(_ leftType: Type, _ lexicallyScopedIdentifier: Symbol) -> Symbol {
        return getPropertyOfType(leftType, lexicallyScopedIdentifier.name)
    }

    func checkPrivateIdentifierPropertyAccess(_ leftType: Type, _ right: Node, _ lexicallyScopedIdentifier: Symbol) -> Bool {
        // Either the identifier could not be looked up in the lexical scope OR the lexically scoped identifier did not exist on the type.
        // Find a private identifier with the same description on the type.
        let properties = getPropertiesOfType(leftType)
        var propertyOnType: Symbol = .none
        for symbol in properties {
            let decl = symbol.valueDeclaration
            if decl.exists && decl.name.exists && decl.name.kind == .privateIdentifier && decl.name.text == right.text {
                propertyOnType = symbol
                break
            }
        }
        let diagName = declarationNameToString(right)
        if propertyOnType.exists {
            let typeValueDecl = propertyOnType.valueDeclaration
            let typeClass = typeValueDecl.containingClass
            // We found a private identifier property with the same description.
            // Either:
            // - There is a lexically scoped private identifier AND it shadows the one we found on the type.
            // - It is an attempt to access the private identifier outside of the class.
            if lexicallyScopedIdentifier.exists && lexicallyScopedIdentifier.valueDeclaration.exists {
                let lexicalValueDecl = lexicallyScopedIdentifier.valueDeclaration
                let lexicalClass = lexicalValueDecl.containingClass
                if (findAncestor(lexicalClass, { n in typeClass == n }).exists) {
                    let diagnostic: Diagnostic! = error(right, .the_property_0_cannot_be_accessed_on_type_1_within_this_class_because_it_is_shadowed_by_another_private_identifier_with_the_same_spelling, [.string(diagName), .string(typeToString(leftType))])
                    diagnostic.addRelatedInfo(createDiagnosticForNode(lexicalValueDecl, .the_shadowing_declaration_of_0_is_defined_here, [.string(diagName)]))
                    diagnostic.addRelatedInfo(createDiagnosticForNode(typeValueDecl, .the_declaration_of_0_that_you_probably_intended_to_use_is_defined_here, [.string(diagName)]))
                    return true
                }
            }
            error(right, .property_0_is_not_accessible_outside_class_1_because_it_has_a_private_identifier, [.string(diagName), .string(symbolToString(typeClass.symbol))])
            return true
        }
        return false
    }

    func reportNonexistentProperty(_ propNode: Node, _ containingType: Type, _ isUncheckedJS: Bool) {
        let key = NonExistentPropertyKey(propNode: propNode, containingType: containingType, isUncheckedJS: isUncheckedJS)
        if nonExistentProperties.contains(key) {
            return
        }
        nonExistentProperties.insert(key)
        let links = nodeLinks.get(propNode)
        if links.flags.has(.typeChecked) {
            return  // error already made/in progress
        }
        links.flags |= .typeChecked
        if isJSDocNameReferenceContext(propNode) {
            return
        }
        var diagnostic: Diagnostic!
        if !(propNode.kind == .privateIdentifier) && containingType.flags.has(.union) && !containingType.flags.has(.primitive) {
            for subtype in containingType.types {
                if getPropertyOfType(subtype, propNode.text).isNone && getApplicableIndexInfoForName(subtype, propNode.text).isNone {
                    diagnostic = newDiagnosticChainForNode(diagnostic, propNode, .property_0_does_not_exist_on_type_1, [.string(declarationNameToString(propNode)), .string(typeToString(subtype))])
                    break
                }
            }
        }
        if typeHasStaticProperty(propNode.text, containingType) {
            let propName = declarationNameToString(propNode)
            let typeName = typeToString(containingType)
            diagnostic = newDiagnosticChainForNode(diagnostic, propNode, .property_0_does_not_exist_on_type_1_Did_you_mean_to_access_the_static_member_2_instead, [.string(propName), .string(typeName), .string(typeName + Text(".") + propName)])
        } else {
            let promisedType = getPromisedTypeOfPromise(containingType)
            if promisedType.exists && getPropertyOfType(promisedType, propNode.text).exists {
                diagnostic = newDiagnosticChainForNode(diagnostic, propNode, .property_0_does_not_exist_on_type_1, [.string(declarationNameToString(propNode)), .string(typeToString(containingType))])
                diagnostic.addRelatedInfo(newDiagnosticForNode(propNode, .did_you_forget_to_use_await))
            } else {
                let missingProperty = declarationNameToString(propNode)
                let container = typeToString(containingType)
                let libSuggestion = getSuggestedLibForNonExistentProperty(missingProperty, containingType)
                if !libSuggestion.isEmpty {
                    diagnostic = newDiagnosticChainForNode(diagnostic, propNode, .property_0_does_not_exist_on_type_1_Do_you_need_to_change_your_target_library_Try_changing_the_lib_compiler_option_to_2_or_later, [.string(missingProperty), .string(container), .string(libSuggestion)])
                } else {
                    let suggestion = getSuggestedSymbolForNonexistentProperty(propNode, containingType)
                    if suggestion.exists {
                        let suggestedName = symbolName(suggestion)
                        let message: Message! = isUncheckedJS ? .property_0_may_not_exist_on_type_1_Did_you_mean_2 : .property_0_does_not_exist_on_type_1_Did_you_mean_2
                        diagnostic = newDiagnosticChainForNode(diagnostic, propNode, message, [.string(missingProperty), .string(container), .string(suggestedName)])
                        if suggestion.valueDeclaration.exists {
                            diagnostic.addRelatedInfo(newDiagnosticForNode(suggestion.valueDeclaration, .x_0_is_declared_here, [.string(suggestedName)]))
                        }
                    } else {
                        diagnostic = elaborateNeverIntersection(diagnostic, propNode, containingType)
                        var message: Message!
                        if containerSeemsToBeEmptyDomElement(containingType) {
                            message = .property_0_does_not_exist_on_type_1_Try_changing_the_lib_compiler_option_to_include_dom
                        } else {
                            message = .property_0_does_not_exist_on_type_1
                        }
                        diagnostic = newDiagnosticChainForNode(diagnostic, propNode, message, [.string(missingProperty), .string(container)])
                    }
                }
            }
        }
        addErrorOrSuggestion(!isUncheckedJS || diagnostic.message != .property_0_may_not_exist_on_type_1_Did_you_mean_2, diagnostic)
    }

    func getSuggestedLibForNonExistentProperty(_ missingProperty: Text, _ containingType: Type) -> Text {
        let container = getApparentType(containingType).symbol
        if container.exists {
            return LibraryFeature.library(of: missingProperty, in: container.name)
        }
        return Text.none
    }

    func getSuggestedSymbolForNonexistentProperty(_ name: Node, _ containingType: Type) -> Symbol {
        var props = getPropertiesOfType(containingType)
        let parent = name.parent
        if parent.kind == .propertyAccessExpression {
            props = props.filtered({ prop in isValidPropertyAccessForCompletions(parent, containingType, prop) })
        }
        return getSpellingSuggestionForName(name.text, props, .value)
    }

    // Checks if an existing property access is valid for completions purposes.
    // @param node a property access-like node where we want to check if we can access a property.
    // This node does not need to be an access of the property we are checking.
    // e.g. in completions, this node will often be an incomplete property access node, as in `foo.`.
    // Besides providing a location (i.e. scope) used to check property accessibility, we use this node for
    // computing whether this is a `super` property access.
    // @param type the type whose property we are checking.
    // @param property the accessed property's symbol.
    func isValidPropertyAccessForCompletions(_ node: Node, _ t: Type, _ property: Symbol) -> Bool {
        return isPropertyAccessible(node, node.kind == .propertyAccessExpression && node.expression.kind == .superKeyword, false, t, property)
        // Previously we validated the 'this' type of methods but this adversely affected performance. See #31377 for more context.
    }

    // Checks if a property can be accessed in a location.
    // The location is given by the `node` parameter.
    // The node does not need to be a property access.
    // @param node location where to check property accessibility
    // @param isSuper whether to consider this a `super` property access, e.g. `super.foo`.
    // @param isWrite whether this is a write access, e.g. `++foo.x`.
    // @param containingType type where the property comes from.
    // @param property property symbol.
    func isPropertyAccessible(_ node: Node, _ isSuper: Bool, _ isWrite: Bool, _ containingType: Type, _ property: Symbol) -> Bool {
        // Short-circuiting for improved performance.
        if isTypeAny(containingType) {
            return true
        }
        // A #private property access in an optional chain is an error dealt with by the parser.
        // The checker does not check for it, so we need to do our own check here.
        if property.valueDeclaration.exists && isPrivateIdentifierClassElementDeclaration(property.valueDeclaration) {
            let declClass = property.valueDeclaration.containingClass
            return !node.isOptionalChain && isNodeDescendantOf(node, declClass)
        }
        return checkPropertyAccessibilityAtLocation(node, isSuper, isWrite, containingType, property, .none)
    }

    func containerSeemsToBeEmptyDomElement(_ containingType: Type) -> Bool {
        return !compilerOptions.lib.contains { StandardLibrary.fileName(for: $0.string) == "lib.dom.d.ts" } && everyContainedType(containingType, hasCommonDomTypeName) && isEmptyObjectType(containingType)
    }

    func checkAndReportErrorForExtendingInterface(_ errorLocation: Node) -> Bool {
        let expression = getEntityNameForExtendingInterface(errorLocation)
        if expression.exists && resolveEntityName(expression, .interface, true, false, .none).exists {
            error(errorLocation, .cannot_extend_an_interface_0_Did_you_mean_implements, [.string(getTextOfNode(expression))])
            return true
        }
        return false
    }

    /**
     * Climbs up parents to a heritage clause element and returns its entity name.
     */
    func getEntityNameForExtendingInterface(_ node: Node) -> Node {
        switch node.kind {
        case .identifier, .qualifiedName, .propertyAccessExpression:
            if node.parent.exists {
                return getEntityNameForExtendingInterface(node.parent)
            }
        case .typeReference:
            return node.asTypeReferenceNode.typeName
        case .expressionWithTypeArguments:
            if isEntityNameExpression(node.expression) {
                return node.expression
            }
        default:
            break
        }
        return .none
    }

    func isUncalledFunctionReference(_ node: Node, _ symbol: Symbol) -> Bool {
        if symbol.flags.has(.function | .method) {
            var parent = findAncestor(node.parent, { n in !isAccessExpression(n) })
            if parent.isNone {
                parent = node.parent
            }
            if isCallLikeExpression(parent) {
                return isCallOrNewExpression(parent) && node.kind == .identifier && hasMatchingArgument(parent, node)
            }
            return symbol.declarationList.every({ d in !d.isFunctionLike || isDeprecatedDeclaration(d) })
        }
        return true
    }

    func checkPropertyNotUsedBeforeDeclaration(_ prop: Symbol, _ node: Node, _ right: Node) {
        let valueDeclaration = prop.valueDeclaration
        if valueDeclaration.isNone {
            return
        }
        // Only these two cases can be wrong. Going up to the file, twice, costs more than finding that out.
        let isInInitializer = isInPropertyInitializerOrClassStaticBlock(node, false)
        if !isInInitializer && valueDeclaration.kind != .classDeclaration || node.sourceFile.isDeclarationFile {
            return
        }
        var diagnostic: Diagnostic!
        let declarationName = right.text
        if isInInitializer && !isOptionalPropertyDeclaration(valueDeclaration) && !(isAccessExpression(node) && isAccessExpression(node.expression)) && !isBlockScopedNameDeclaredBeforeUse(valueDeclaration, right) && !(valueDeclaration.kind == .methodDeclaration && getCombinedModifierFlagsCached(valueDeclaration).has(.static)) && (compilerOptions.getUseDefineForClassFields() || !isPropertyDeclaredInAncestorClass(prop)) {
            diagnostic = error(right, .property_0_is_used_before_its_initialization, [.string(declarationName)])
        } else if valueDeclaration.kind == .classDeclaration && !(node.parent.kind == .typeReference) && !valueDeclaration.flags.has(.ambient) && !isBlockScopedNameDeclaredBeforeUse(valueDeclaration, right) {
            diagnostic = error(right, .class_0_used_before_its_declaration, [.string(declarationName)])
        }
        if diagnostic != nil {
            diagnostic.addRelatedInfo(newDiagnosticForNode(valueDeclaration, .x_0_is_declared_here, [.string(declarationName)]))
        }
    }

    func isOptionalPropertyDeclaration(_ node: Node) -> Bool {
        return node.kind == .propertyDeclaration && !hasAccessorModifier(node) && isQuestionToken(node.postfixToken)
    }

    func isPropertyDeclaredInAncestorClass(_ prop: Symbol) -> Bool {
        if prop.parent.flags.has(.class) {
            if case let baseTypes = getBaseTypes(getDeclaredTypeOfSymbol(prop.parent)), !baseTypes.isEmpty {
                let superProperty = getPropertyOfType(baseTypes[0], prop.name)
                return superProperty.exists && superProperty.valueDeclaration.exists
            }
        }
        return false
    }

    /**
     * Check whether the requested property access is valid.
     * Returns true if node is a valid property access, and false otherwise.
     * @param node The node to be checked.
     * @param isSuper True if the access is from `super.`.
     * @param type The type of the object whose property is being accessed. (Not the type of the property.)
     * @param prop The symbol for the property being accessed.
     */
    @discardableResult
    func checkPropertyAccessibility(_ node: Node, _ isSuper: Bool, _ writing: Bool, _ t: Type, _ prop: Symbol) -> Bool {
        return checkPropertyAccessibilityEx(node, isSuper, writing, t, prop, true)
    }

    func checkPropertyAccessibilityEx(_ node: Node, _ isSuper: Bool, _ writing: Bool, _ t: Type, _ prop: Symbol, _ reportError: Bool) -> Bool {
        var errorNode: Node = .none
        if reportError {
            switch node.kind {
            case .propertyAccessExpression:
                errorNode = node.asPropertyAccessExpression.name
            case .qualifiedName:
                errorNode = node.asQualifiedName.right
            case .importType:
                errorNode = node
            case .bindingElement:
                errorNode = getBindingElementPropertyName(node)
            default:
                errorNode = node.name
            }
        }
        return checkPropertyAccessibilityAtLocation(node, isSuper, writing, t, prop, errorNode)
    }

    /**
     * Check whether the requested property can be accessed at the requested location.
     * Returns true if node is a valid property access, and false otherwise.
     * @param location The location node where we want to check if the property is accessible.
     * @param isSuper True if the access is from `super.`.
     * @param writing True if this is a write property access, false if it is a read property access.
     * @param containingType The type of the object whose property is being accessed. (Not the type of the property.)
     * @param prop The symbol for the property being accessed.
     * @param errorNode The node where we should report an invalid property access error, or undefined if we should not report errors.
     */
    func checkPropertyAccessibilityAtLocation(_ location: Node, _ isSuper: Bool, _ writing: Bool, _ containingType: Type, _ prop: Symbol, _ errorNode: Node) -> Bool {
        var containingType = containingType
        let flags = getDeclarationModifierFlagsFromSymbolEx(prop, writing)
        if isSuper {
            // TS 1.0 spec (April 2014): 4.8.2
            // - In a constructor, instance member function, instance member accessor, or
            //   instance member variable initializer where this references a derived class instance,
            //   a super property access is permitted and must specify a public instance member function of the base class.
            // - In a static member function or static member accessor
            //   where this references the constructor function object of a derived class,
            //   a super property access is permitted and must specify a public static member function of the base class.
            if flags.has(.abstract) {
                // A method cannot be accessed in a super property access if the method is abstract.
                // This error could mask a private property access error. But, a member
                // cannot simultaneously be private and abstract, so this will trigger an
                // additional error elsewhere.
                if errorNode.exists {
                    error(errorNode, .abstract_method_0_in_class_1_cannot_be_accessed_via_super_expression, [.string(symbolToString(prop)), .string(typeToString(getDeclaringClass(prop)))])
                }
                return false
            }
            // A class field cannot be accessed via super.* from a derived class.
            // This is true for both [[Set]] (old) and [[Define]] (ES spec) semantics.
            if !flags.has(.static) && prop.declarationList.some(isClassInstanceProperty) {
                if errorNode.exists {
                    error(errorNode, .class_field_0_defined_by_the_parent_class_is_not_accessible_in_the_child_class_via_super, [.string(symbolToString(prop))])
                }
                return false
            }
        }
        // Referencing abstract properties within their own constructors is not allowed
        if flags.has(.abstract) && symbolHasNonMethodDeclaration(prop) && (isThisProperty(location) || isThisInitializedObjectBindingExpression(location) || location.parent.kind == .objectBindingPattern && isThisInitializedDeclaration(location.parent.parent)) {
            let parentSymbol = getParentOfSymbol(prop)
            if parentSymbol.exists && parentSymbol.flags.has(.class) && isNodeUsedDuringClassInitialization(location) {
                if errorNode.exists {
                    error(errorNode, .abstract_property_0_in_class_1_cannot_be_accessed_in_the_constructor, [.string(symbolToString(prop)), .string(symbolToString(parentSymbol))])
                }
                return false
            }
        }
        // Public properties are otherwise accessible.
        if !flags.has(.nonPublicAccessibilityModifier) {
            return true
        }
        // Property is known to be private or protected at this point
        // Private property is accessible if the property is within the declaring class
        if flags.has(.private) {
            var declaringClassDeclaration: Node = .none
            if case let parent = getParentOfSymbol(prop), parent.exists {
                declaringClassDeclaration = getClassLikeDeclarationOfSymbol(parent)
            }
            if declaringClassDeclaration.isNone || !isNodeWithinClass(location, declaringClassDeclaration) {
                if errorNode.exists {
                    let `class` = getDeclaringClass(prop).or(containingType)
                    error(errorNode, .property_0_is_private_and_only_accessible_within_class_1, [.string(symbolToString(prop)), .string(typeToString(`class`))])
                }
                return false
            }
            return true
        }
        // Property is known to be protected at this point
        // All protected properties of a supertype are accessible in a super access
        if isSuper {
            return true
        }
        // Find the first enclosing class that has the declaring classes of the protected constituents
        // of the property as base classes
        var enclosingClass: Type = .none
        var container = location.containingClass
        while container.exists {
            let `class` = getDeclaredTypeOfSymbol(getSymbolOfDeclaration(container))
            if isClassDerivedFromDeclaringClasses(`class`, prop, writing) {
                enclosingClass = `class`
                break
            }
            container = container.containingClass
        }
        // A protected property is accessible if the property is within the declaring class or classes derived from it
        if enclosingClass.isNone {
            // allow PropertyAccessibility if context is in function with this parameter
            // static member access is disallowed
            let `class` = getEnclosingClassFromThisParameter(location)
            if `class`.exists && isClassDerivedFromDeclaringClasses(`class`, prop, writing) {
                enclosingClass = `class`
            }
            if flags.has(.static) || enclosingClass.isNone {
                if errorNode.exists {
                    let `class` = getDeclaringClass(prop).or(containingType)
                    error(errorNode, .property_0_is_protected_and_only_accessible_within_class_1_and_its_subclasses, [.string(symbolToString(prop)), .string(typeToString(`class`))])
                }
                return false
            }
        }
        // No further restrictions for static properties
        if flags.has(.static) {
            return true
        }
        if containingType.flags.has(.typeParameter) {
            // get the original type -- represented as the type constraint of the 'this' type
            if containingType.isThisType {
                containingType = getConstraintOfTypeParameter(containingType)
            } else {
                containingType = getBaseConstraintOfType(containingType)
            }
        }
        if containingType.isNone || !hasBaseType(containingType, enclosingClass) {
            if errorNode.exists && containingType.exists {
                error(errorNode, .property_0_is_protected_and_only_accessible_through_an_instance_of_class_1_This_is_an_instance_of_class_2, [.string(symbolToString(prop)), .string(typeToString(enclosingClass)), .string(typeToString(containingType))])
            }
            return false
        }
        return true
    }

    func symbolHasNonMethodDeclaration(_ symbol: Symbol) -> Bool {
        return forEachProperty(symbol, { prop in !prop.flags.has(.method) })
    }

    // Invoke the callback for each underlying property symbol of the given symbol and return the first
    // value that isn't undefined.
    func forEachProperty(_ prop: Symbol, _ callback: (Symbol) -> Bool) -> Bool {
        if !prop.checkFlags.has(.synthetic) {
            return callback(prop)
        }
        for t in valueSymbolLinks.get(prop).containingType.types {
            let p = getPropertyOfType(t, prop.name)
            if p.exists && forEachProperty(p, callback) {
                return true
            }
        }
        return false
    }

    // Return the declaring class type of a property or undefined if property not declared in class
    func getDeclaringClass(_ prop: Symbol) -> Type {
        if prop.parent.exists && prop.parent.flags.has(.class) {
            return getDeclaredTypeOfSymbol(getParentOfSymbol(prop))
        }
        return .none
    }

    // Return true if source property is a valid override of protected parts of target property.
    func isValidOverrideOf(_ sourceProp: Symbol, _ targetProp: Symbol) -> Bool {
        return !forEachProperty(targetProp, { (tp: Symbol) -> Bool in
            if getDeclarationModifierFlagsFromSymbol(tp).has(.protected) {
                return !isPropertyInClassDerivedFrom(sourceProp, getDeclaringClass(tp))
            }
            return false
        })
    }

    // Return true if some underlying source property is declared in a class that derives
    // from the given base class.
    func isPropertyInClassDerivedFrom(_ prop: Symbol, _ baseClass: Type) -> Bool {
        return forEachProperty(prop, { (sp: Symbol) -> Bool in
            let sourceClass = getDeclaringClass(sp)
            if sourceClass.exists {
                return hasBaseType(sourceClass, baseClass)
            }
            return false
        })
    }

    func isNodeUsedDuringClassInitialization(_ node: Node) -> Bool {
        return findAncestorOrQuit(node, { (element: Node) -> FindAncestorResult in
            if element.kind == .constructor && element.body.isPresent || element.kind == .propertyDeclaration {
                return .true
            } else if element.isClassLike || isFunctionLikeDeclaration(element) {
                return .quit
            }
            return .false
        }).exists
    }

    func isNodeWithinClass(_ node: Node, _ classDeclaration: Node) -> Bool {
        return forEachEnclosingClass(node, { n in n == classDeclaration })
    }

    func forEachEnclosingClass(_ node: Node, _ callback: (Node) -> Bool) -> Bool {
        var containingClass = node.containingClass
        while containingClass.exists {
            let result = callback(containingClass)
            if result {
                return true
            }
            containingClass = containingClass.containingClass
        }
        return false
    }

    // Return true if the given class derives from each of the declaring classes of the protected
    // constituents of the given property.
    func isClassDerivedFromDeclaringClasses(_ checkClass: Type, _ prop: Symbol, _ writing: Bool) -> Bool {
        return !forEachProperty(prop, { (p: Symbol) -> Bool in
            if getDeclarationModifierFlagsFromSymbolEx(p, writing).has(.protected) {
                return !hasBaseType(checkClass, getDeclaringClass(p))
            }
            return false
        })
    }

    func getEnclosingClassFromThisParameter(_ node: Node) -> Type {
        // 'this' type for a node comes from, in priority order...
        // 1. The type of a syntactic 'this' parameter in the enclosing function scope
        let thisParameter = getThisParameterFromNodeContext(node)
        var thisType: Type = .none
        if thisParameter.exists && thisParameter.type.exists {
            thisType = getTypeFromTypeNode(thisParameter.type)
        }
        if thisType.exists {
            // 2. The constraint of a type parameter used for an explicit 'this' parameter
            if thisType.flags.has(.typeParameter) {
                thisType = getConstraintOfTypeParameter(thisType)
            }
        } else {
            // 3. The 'this' parameter of a contextual type
            let thisContainer = TSwift.getThisContainer(node, false, false)
            if thisContainer.exists && thisContainer.isFunctionLike {
                thisType = getContextualThisParameterType(thisContainer)
            }
        }
        if thisType.exists && thisType.objectFlags.has(.classOrInterface | .reference) {
            return TSwift.getTargetType(thisType)
        }
        return .none
    }

    func getContextualThisParameterType(_ fn: Node) -> Type {
        if fn.kind == .arrowFunction {
            return .none
        }
        if isContextSensitiveFunctionOrObjectLiteralMethod(fn) {
            let contextualSignature = getContextualSignature(fn)
            if contextualSignature.exists {
                let thisParameter = contextualSignature.thisParameter
                if thisParameter.exists {
                    return getTypeOfSymbol(thisParameter)
                }
            }
        }
        let inJs = fn.isInJavaScriptFile
        if noImplicitThis || inJs {
            let containingLiteral = getContainingObjectLiteral(fn)
            if containingLiteral.exists {
                // We have an object literal method. Check if the containing object literal has a contextual type
                // that includes a ThisType<T>. If so, T is the contextual type for 'this'. We continue looking in
                // any directly enclosing object literals.
                let contextualType = getApparentTypeOfContextualType(containingLiteral, .none)
                var thisType = getThisTypeOfObjectLiteralFromContextualType(containingLiteral, contextualType)
                if thisType.exists {
                    return instantiateType(thisType, getMapperFromContext(getInferenceContext(containingLiteral)))
                }
                // There was no contextual ThisType<T> for the containing object literal, so the contextual type
                // for 'this' is the non-null form of the contextual type for the containing object literal or
                // the type of the object literal itself.
                if contextualType.exists {
                    thisType = getNonNullableType(contextualType)
                } else {
                    thisType = checkExpressionCached(containingLiteral)
                }
                return getWidenedType(thisType)
            }
            // In an assignment of the form 'obj.xxx = function(...)' or 'obj[xxx] = function(...)', the
            // contextual type for 'this' is 'obj'.
            let parent = walkUpParenthesizedExpressions(fn.parent)
            if isAssignmentExpression(parent, false) {
                let target = parent.asBinaryExpression.left
                if isAccessExpression(target) {
                    let expression = target.expression
                    // Don't contextually type `this` as `exports` in `exports.Point = function(x, y) { this.x = x; this.y = y; }`
                    if inJs && expression.kind == .identifier {
                        let sourceFile = parent.sourceFile
                        if sourceFile.commonJSModuleIndicator.exists && getResolvedSymbol(expression).flags.has(.moduleExports) {
                            return .none
                        }
                    }
                    return getWidenedType(checkExpressionCached(expression))
                }
            }
        }
        return .none
    }

    func checkThisExpression(_ node: Node) -> Type {
        // Stop at the first arrow function so that we can
        // tell whether 'this' needs to be captured.
        var container = TSwift.getThisContainer(node, true, true)
        var capturedByArrowFunction = false
        var thisInComputedPropertyName = false
        if container.kind == .constructor {
            checkThisBeforeSuper(node, container, .x_super_must_be_called_before_accessing_this_in_the_constructor_of_a_derived_class)
        }
        while true {
            // Now skip arrow functions to get the "real" owner of 'this'.
            if container.kind == .arrowFunction {
                container = TSwift.getThisContainer(container, false, !thisInComputedPropertyName)
                capturedByArrowFunction = true
            }
            if container.kind == .computedPropertyName {
                container = TSwift.getThisContainer(container, !capturedByArrowFunction, false)
                thisInComputedPropertyName = true
                continue
            }
            break
        }
        checkThisInStaticClassFieldInitializerInDecoratedClass(node, container)
        if thisInComputedPropertyName {
            error(node, .x_this_cannot_be_referenced_in_a_computed_property_name)
        } else {
            switch container.kind {
            case .moduleDeclaration:
                error(node, .x_this_cannot_be_referenced_in_a_module_or_namespace_body)
            // do not return here so in case if lexical this is captured - it will be reflected in flags on NodeLinks
            case .enumDeclaration:
                error(node, .x_this_cannot_be_referenced_in_current_location)
            default:
                break
            }
        }
        let t = tryGetThisTypeAtEx(node, true, container)
        if noImplicitThis {
            let globalThisType = getTypeOfSymbol(globalThisSymbol)
            if t == globalThisType && capturedByArrowFunction {
                error(node, .the_containing_arrow_function_captures_the_global_value_of_this)
            } else if t.isNone {
                // With noImplicitThis, functions may not reference 'this' if it has type 'any'
                let diag: Diagnostic! = error(node, .x_this_implicitly_has_type_any_because_it_does_not_have_a_type_annotation)
                if !(container.kind == .sourceFile) {
                    let outsideThis = tryGetThisTypeAt(container)
                    if outsideThis.exists && outsideThis != globalThisType {
                        diag.addRelatedInfo(createDiagnosticForNode(container, .an_outer_value_of_this_is_shadowed_by_this_container))
                    }
                }
            }
        }
        if t.isNone {
            return anyType
        }
        return t
    }

    func tryGetThisTypeAt(_ node: Node) -> Type {
        return tryGetThisTypeAtEx(node, true, .none)
    }

    func tryGetThisTypeAtEx(_ node: Node, _ includeGlobalThis: Bool, _ container: Node) -> Type {
        var container = container
        if container.isNone {
            container = getThisContainer(node, false, false)
        }
        if container.isFunctionLike && (!isInParameterInitializerBeforeContainingFunction(node) || getThisParameter(container).exists) {
            var sig = getSignatureOfFullSignatureType(container)
            if sig.isNone {
                sig = getSignatureFromDeclaration(container)
            }
            var thisType = getThisTypeOfSignature(sig)
            // Note: a parameter initializer should refer to class-this unless function-this is explicitly annotated.
            // If this is a function in a JS file, it might be a class method.
            if thisType.isNone {
                thisType = getContextualThisParameterType(container)
            }
            if thisType.exists {
                return getFlowTypeOfReference(node, thisType)
            }
        }
        if container.parent.exists && container.parent.isClassLike {
            let symbol = getSymbolOfDeclaration(container.parent)
            var t: Type = .none
            if isStatic(container) {
                t = getTypeOfSymbol(symbol)
            } else {
                t = getDeclaredTypeOfSymbol(symbol).thisType
            }
            return getFlowTypeOfReference(node, t)
        }
        if container.kind == .sourceFile {
            // look up in the source file's locals or exports
            if container.asSourceFile.externalModuleIndicator.exists {
                // TODO: Maybe issue a better error than 'object is possibly undefined'
                return undefinedType
            }
            if includeGlobalThis {
                return getTypeOfSymbol(globalThisSymbol)
            }
        }
        return .none
    }

    func getThisContainer(_ node: Node, _ includeArrowFunctions: Bool, _ includeClassComputedPropertyName: Bool) -> Node {
        var node = node
        while true {
            node = node.parent
            if node.isNone {
                // If we never pass in a SourceFile, this should be unreachable, since we'll stop when we reach that.
                fatalError("No parent in getThisContainer")
            }
            switch node.kind {
            case .computedPropertyName:
                // If the grandparent node is an object literal (as opposed to a class),
                // then the computed property is not a 'this' container.
                // A computed property name in a class needs to be a this container
                // so that we can error on it.
                if includeClassComputedPropertyName && node.parent.parent.isClassLike {
                    return node
                }
                // If this is a computed property, then the parent should not
                // make it a this container. The parent might be a property
                // in an object literal, like a method or accessor. But in order for
                // such a parent to be a this container, the reference must be in
                // the *body* of the container.
                node = node.parent.parent
            case .decorator:
                // Decorators are always applied outside of the body of a class or method.
                if node.parent.kind == .parameter && isClassElement(node.parent.parent) {
                    // If the decorator's parent is a Parameter, we resolve the this container from
                    // the grandparent class declaration.
                    node = node.parent.parent
                } else if isClassElement(node.parent) {
                    // If the decorator's parent is a class element, we resolve the 'this' container
                    // from the parent class declaration.
                    node = node.parent
                }
            case .arrowFunction:
                if !includeArrowFunctions {
                    continue
                }
                fallthrough
            case .functionDeclaration, .functionExpression, .moduleDeclaration, .classStaticBlockDeclaration, .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .constructor, .getAccessor, .setAccessor, .callSignature, .constructSignature, .indexSignature, .enumDeclaration, .sourceFile:
                return node
            default:
                break
            }
        }
    }

    func isInParameterInitializerBeforeContainingFunction(_ node: Node) -> Bool {
        var node = node
        var inBindingInitializer = false
        while node.parent.exists && !node.parent.isFunctionLike {
            if node.parent.kind == .parameter {
                if inBindingInitializer || node.parent.initializer == node {
                    return true
                }
            }
            if node.parent.kind == .bindingElement && node.parent.initializer == node {
                inBindingInitializer = true
            }
            node = node.parent
        }
        return false
    }

    func checkThisInStaticClassFieldInitializerInDecoratedClass(_ thisExpression: Node, _ container: Node) {
        if container.kind == .propertyDeclaration && hasStaticModifier(container) && legacyDecorators {
            let initializer = container.initializer
            if initializer.exists && initializer.loc.containsInclusive(thisExpression.pos) && hasDecorators(container.parent) {
                error(thisExpression, .cannot_use_this_in_a_static_property_initializer_of_a_decorated_class)
            }
        }
    }

    func checkThisBeforeSuper(_ node: Node, _ container: Node, _ diagnosticMessage: Message!) {
        let containingClassDecl = container.parent
        let baseTypeNode = getClassExtendsHeritageElement(containingClassDecl)
        // If a containing class does not have extends clause or the class extends null
        // skip checking whether super statement is called before "this" accessing.
        if baseTypeNode.exists && !classDeclarationExtendsNull(containingClassDecl) {
            if node.flowNodeData.exists && !isPostSuperFlowNode(node.flowNodeData.flowNode, false) {
                error(node, diagnosticMessage)
            }
        }
    }

    /**
     * Check if the given class-declaration extends null then return true.
     * Otherwise, return false
     * @param classDecl a class declaration to check if it extends null
     */
    func classDeclarationExtendsNull(_ classDecl: Node) -> Bool {
        let classSymbol = getSymbolOfDeclaration(classDecl)
        let classInstanceType = getDeclaredTypeOfSymbol(classSymbol)
        let baseConstructorType = getBaseConstructorTypeOfClass(classInstanceType)
        return baseConstructorType == nullWideningType
    }

    func checkAssertion(_ node: Node, _ checkMode: CheckMode) -> Type {
        if node.kind == .typeAssertionExpression {
            let file = node.sourceFile
            if file.exists && file.fileName.hasExtension(among: [FileExtension.mts, FileExtension.cts]) {
                grammarErrorOnNode(node, .this_syntax_is_reserved_in_files_with_the_mts_or_cts_extension_Use_an_as_expression_instead)
            }
            if shouldCheckErasableSyntax(node) {
                addDiagnostic(newDiagnostic(node.sourceFile, TextRange(skipTrivia(node.sourceFile.source, node.pos), node.expression.pos), .this_syntax_is_not_allowed_when_erasableSyntaxOnly_is_enabled))
            }
        }
        let typeNode = node.type
        let exprType = checkExpressionEx(node.expression, checkMode)
        // Always check the type node so its identifiers are resolved. resolveName knows not
        // to resolve (or report an error for) the `const` in a `const` assertion, so this is
        // safe even for `x as const` and keeps diagnostics stable regardless of traversal order.
        checkSourceElement(typeNode)
        if isConstTypeReference(typeNode) {
            if !isValidConstAssertionArgument(node.expression) {
                error(node.expression, .a_const_assertion_can_only_be_applied_to_references_to_enum_members_or_string_number_boolean_array_or_object_literals)
            }
            return getRegularTypeOfLiteralType(exprType)
        }
        let links = assertionLinks.get(node)
        links.exprType = exprType
        checkNodeDeferred(node)
        return getTypeFromTypeNode(typeNode)
    }

    func checkAssertionDeferred(_ node: Node) {
        let typeNode = node.type
        let exprType = getRegularTypeOfObjectLiteral(getBaseTypeOfLiteralType(assertionLinks.get(node).exprType))
        let targetType = getTypeFromTypeNode(typeNode)
        if !isErrorType(targetType) {
            let widenedType = getWidenedType(exprType)
            if !isTypeComparableTo(targetType, widenedType) {
                var errNode = node
                if typeNode.flags.has(.reparsed) {
                    errNode = typeNode
                }
                checkTypeComparableTo(exprType, targetType, errNode, .conversion_of_type_0_to_type_1_may_be_a_mistake_because_neither_type_sufficiently_overlaps_with_the_other_If_this_was_intentional_convert_the_expression_to_unknown_first)
            }
        }
    }
}
