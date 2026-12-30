extension Checker {
    func checkTypeParameter(_ node: Node) {
        // Grammar Checking
        checkGrammarModifiers(node)
        if case let expr = node.asTypeParameterDeclaration.expression, expr.exists {
            grammarErrorOnFirstToken(expr, .type_expected)
        }
        let tpNode = node.asTypeParameterDeclaration
        checkSourceElement(tpNode.constraint)
        checkSourceElement(tpNode.defaultType)
        let typeParameter = getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(node))
        // Resolve base constraint to reveal circularity errors
        getBaseConstraintOfType(typeParameter)
        if getResolvedTypeParameterDefault(typeParameter) == circularConstraintType {
            error(tpNode.defaultType, .type_parameter_0_has_a_circular_default, [.string(typeToString(typeParameter))])
        }
        let constraintType = getConstraintOfTypeParameter(typeParameter)
        let defaultType = getDefaultFromTypeParameter(typeParameter)
        if constraintType.exists && defaultType.exists {
            checkTypeAssignableTo(defaultType, getTypeWithThisArgument(instantiateType(constraintType, newSimpleTypeMapper(typeParameter, defaultType)), defaultType, false), tpNode.defaultType, .type_0_does_not_satisfy_the_constraint_1)
        }
        checkTypeNameIsReserved(node.name, .type_parameter_name_cannot_be_0)
        checkNodeDeferred(node)
    }

    func checkTypeParameterDeferred(_ node: Node) {
        if node.parent.kind == .interfaceDeclaration || node.parent.isClassLike || isTypeOrJSTypeAliasDeclaration(node.parent) {
            let typeParameter = getDeclaredTypeOfTypeParameter(getSymbolOfDeclaration(node))
            let modifiers = getTypeParameterModifiers(typeParameter) & (.in | .out)
            if !modifiers.isEmpty {
                let symbol = getSymbolOfDeclaration(node.parent)
                if isTypeOrJSTypeAliasDeclaration(node.parent) && !getDeclaredTypeOfSymbol(symbol).objectFlags.has(.anonymous | .mapped) {
                    error(node, .variance_annotations_are_only_supported_in_type_aliases_for_object_function_constructor_and_mapped_types)
                } else if modifiers == .in || modifiers == .out {
                    let source = createMarkerType(symbol, typeParameter, modifiers == .out ? markerSubTypeForCheck : markerSuperTypeForCheck)
                    let target = createMarkerType(symbol, typeParameter, modifiers == .out ? markerSuperTypeForCheck : markerSubTypeForCheck)
                    let saveVarianceTypeParameter = varianceTypeParameter
                    varianceTypeParameter = typeParameter
                    checkTypeAssignableTo(source, target, node, .type_0_is_not_assignable_to_type_1_as_implied_by_variance_annotation)
                    varianceTypeParameter = saveVarianceTypeParameter
                }
            }
        }
    }

    func shouldCheckErasableSyntax(_ node: Node) -> Bool {
        return compilerOptions.erasableSyntaxOnly.isTrue && !node.isInJavaScriptFile
    }

    func checkParameter(_ node: Node) {
        // Grammar checking
        // It is a SyntaxError if the Identifier "eval" or the Identifier "arguments" occurs as the
        // Identifier in a PropertySetParameterList of a PropertyAssignment that is contained in strict code
        // or if its FunctionBody is strict code(11.1.5).
        checkGrammarModifiers(node)
        checkVariableLikeDeclaration(node)
        let fn = getContainingFunction(node)
        var paramName: Text = .none
        if node.name.exists && node.name.kind == .identifier {
            paramName = node.name.text
        }
        if hasSyntacticModifier(node, .parameterPropertyModifier) {
            if shouldCheckErasableSyntax(node) {
                error(node, .this_syntax_is_not_allowed_when_erasableSyntaxOnly_is_enabled)
            }
            if !(fn.kind == .constructor && fn.body.isPresent) {
                error(node, .a_parameter_property_is_only_allowed_in_a_constructor_implementation)
            }
            if fn.kind == .constructor && paramName == "constructor" {
                error(node.name, .x_constructor_cannot_be_used_as_a_parameter_property_name)
            }
        }
        if node.initializer.isNone && isOptionalDeclaration(node) && isBindingPattern(node.name) && fn.body.exists {
            error(node, .a_binding_pattern_parameter_cannot_be_optional_in_an_implementation_signature)
        }
        if paramName == "this" || paramName == "new" {
            if fn.parameters.nodes.index(of: node) != 0 {
                error(node, .a_0_parameter_must_be_the_first_parameter, [.string(paramName)])
            }
            if fn.kind == .constructor || fn.kind == .constructSignature || fn.kind == .constructorType {
                error(node, .a_constructor_cannot_have_a_this_parameter)
            }
            if fn.kind == .arrowFunction {
                error(node, .an_arrow_function_cannot_have_a_this_parameter)
            }
            if isAccessor(fn) {
                error(node, .x_get_and_set_accessors_cannot_declare_this_parameters)
            }
        }
        // Only check rest parameter type if it's not a binding pattern. Since binding patterns are
        // not allowed in a rest parameter, we already have an error from checkGrammarParameterList.
        if hasDotDotDotToken(node) && !isBindingPattern(node.name) && !isTypeAssignableTo(getReducedType(getTypeOfSymbol(node.symbol)), anyReadonlyArrayType) {
            error(node, .a_rest_parameter_must_be_of_an_array_type)
        }
    }

    func checkPropertyDeclaration(_ node: Node) {
        // Grammar checking
        if !checkGrammarModifiers(node) && !checkGrammarProperty(node) {
            checkGrammarComputedPropertyName(node.name)
        }
        checkVariableLikeDeclaration(node)
        setNodeLinksForPrivateIdentifierScope(node)
        // property signatures already report "initializer not allowed in ambient context" elsewhere
        if hasSyntacticModifier(node, .abstract) && node.kind == .propertyDeclaration {
            if node.initializer.exists {
                error(node, .property_0_cannot_have_an_initializer_because_it_is_marked_abstract, [.string(declarationNameToString(node.name))])
            }
        }
    }

    func checkPropertySignature(_ node: Node) {
        if node.asPropertySignatureDeclaration.name.kind == .privateIdentifier {
            error(node, .private_identifiers_are_not_allowed_outside_class_bodies)
        }
        checkPropertyDeclaration(node)
    }

    func checkSignatureDeclaration(_ node: Node) {
        // Grammar checking
        switch node.kind {
        case .indexSignature:
            checkGrammarIndexSignature(node.asIndexSignatureDeclaration)
        case .functionType, .functionDeclaration, .constructorType, .callSignature, .constructor, .constructSignature:
            checkGrammarFunctionLikeDeclaration(node)
        default:
            break
        }
        let functionFlags = getFunctionFlags(node)
        if !functionFlags.has(.invalid) {
            // Async generators prior to ES2018 require the __await and __asyncGenerator helpers
            if functionFlags & .asyncGenerator == .asyncGenerator && languageVersion < languageFeatureMinimumTarget.asyncGenerators {
                checkExternalEmitHelpers(node, .asyncGeneratorIncludes)
            }
            if functionFlags & .asyncGenerator == .async && languageVersion < languageFeatureMinimumTarget.asyncFunctions {
                checkExternalEmitHelpers(node, .awaiter)
            }
        }
        checkTypeParameters(node.typeParameters.nodes)
        checkUnmatchedJSDocParameters(node)
        checkSourceElements(node.parameters.nodes)
        let returnTypeNode = node.type
        if returnTypeNode.exists {
            checkSourceElement(returnTypeNode)
        }
        if noImplicitAny && returnTypeNode.isNone {
            switch node.kind {
            case .constructSignature:
                error(node, .construct_signature_which_lacks_return_type_annotation_implicitly_has_an_any_return_type)
            case .callSignature:
                error(node, .call_signature_which_lacks_return_type_annotation_implicitly_has_an_any_return_type)
            case .indexSignature:
                error(node, .index_signature_which_lacks_type_annotation_implicitly_has_an_any_type)
            default:
                break
            }
        }
        if returnTypeNode.exists {
            if (functionFlags & (.invalid | .generator)) == .generator {
                let returnType = getTypeFromTypeNode(returnTypeNode)
                if returnType == voidType {
                    error(returnTypeNode, .a_generator_cannot_have_a_void_type_annotation)
                } else {
                    checkGeneratorInstantiationAssignabilityToReturnType(returnType, functionFlags, returnTypeNode)
                }
            } else if (functionFlags & .asyncGenerator) == .async {
                checkAsyncFunctionReturnType(node, returnTypeNode)
            }
        }
        if !(node.kind == .indexSignature) {
            registerForUnusedIdentifiersCheck(node)
        }
    }

    // Checks the return type of an async function to ensure it is a compatible
    // Promise implementation.
    //
    // This checks that an async function has a valid Promise-compatible return type.
    // An async function has a valid Promise-compatible return type if the resolved value
    // of the return type has a construct signature that takes in an `initializer` function
    // that in turn supplies a `resolve` function as one of its arguments and results in an
    // object with a callable `then` signature.
    func checkAsyncFunctionReturnType(_ node: Node, _ returnTypeNode: Node) {
        let returnType = getTypeFromTypeNode(returnTypeNode)
        if isErrorType(returnType) {
            return
        }
        let globalPromiseType = getGlobalPromiseTypeChecked()
        if globalPromiseType != emptyGenericType && !isReferenceToType(returnType, globalPromiseType) {
            // The promise type was not a valid type reference to the global promise type, so we
            // report an error and return the unknown type.
            error(returnTypeNode, .the_return_type_of_an_async_function_or_method_must_be_the_global_Promise_T_type_Did_you_mean_to_write_Promise_0, [.string(typeToString(getAwaitedTypeNoAlias(returnType).or(voidType)))])
            return
        }
        checkAwaitedType(returnType, false, node, .the_return_type_of_an_async_function_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member)
    }

    func checkMethodDeclaration(_ node: Node) {
        // Grammar checking
        if !checkGrammarMethod(node) {
            checkGrammarComputedPropertyName(node.name)
            if node.kind == .methodDeclaration && node.asMethodDeclaration.asteriskToken.exists && node.name.kind == .identifier && node.name.text == "constructor" {
                error(node.name, .class_constructor_may_not_be_a_generator)
            }
        }
        // Grammar checking for modifiers is done inside the function checkGrammarFunctionLikeDeclaration
        checkFunctionOrMethodDeclaration(node)
        // method signatures already report "implementation not allowed in ambient context" elsewhere
        if hasSyntacticModifier(node, .abstract) && node.kind == .methodDeclaration && node.body.exists {
            error(node, .method_0_cannot_have_an_implementation_because_it_is_marked_abstract, [.string(declarationNameToString(node.name))])
        }
        // Private named methods are only allowed in class declarations
        if node.name.kind == .privateIdentifier && node.containingClass.isNone {
            error(node, .private_identifiers_are_not_allowed_outside_class_bodies)
        }
        setNodeLinksForPrivateIdentifierScope(node)
    }

    func checkClassStaticBlockDeclaration(_ node: Node) {
        // Grammar checking
        checkGrammarModifiers(node)
        node.forEachChild(checkSourceElement)
        if node.locals.count != 0 {
            registerForUnusedIdentifiersCheck(node)
        }
    }

    func checkConstructorDeclaration(_ node: Node) {
        // Grammar check on signature of constructor and modifier of the constructor is done in checkSignatureDeclaration function.
        checkSignatureDeclaration(node)
        // Grammar check for checking only related to constructorDeclaration
        let ctor = node.asConstructorDeclaration
        if !checkGrammarConstructorTypeParameters(ctor) {
            checkGrammarConstructorTypeAnnotation(ctor)
        }
        checkSourceElement(node.body)
        let symbol = getSymbolOfDeclaration(node)
        checkFunctionOrConstructorSymbol(symbol)
        // exit early in the case of signature - super checks are not relevant to them
        if node.body.isMissing {
            return
        }
        // TS 1.0 spec (April 2014): 8.3.2
        // Constructors of classes with no extends clause may not contain super calls, whereas
        // constructors of derived classes must contain at least one super call somewhere in their function body.
        let containingClassDecl = node.parent
        if getClassExtendsHeritageElement(containingClassDecl).isNone {
            return
        }
        let classExtendsNull = classDeclarationExtendsNull(containingClassDecl)
        let superCall = findFirstSuperCall(node.body)
        if superCall.exists {
            if classExtendsNull {
                error(superCall, .a_constructor_cannot_contain_a_super_call_when_its_class_extends_null)
            }
            // A super call must be root-level in a constructor if both of the following are true:
            // - The containing class is a derived class.
            // - The constructor declares parameter properties
            //   or the containing class declares instance member variables with initializers.
            let superCallShouldBeRootLevel = !emitStandardClassFields && (node.parent.members.nodes.some(isInstancePropertyWithInitializerOrPrivateIdentifierProperty) || node.parameters.nodes.some({ p in hasSyntacticModifier(p, .parameterPropertyModifier) }))
            if superCallShouldBeRootLevel {
                // Until we have better flow analysis, it is an error to place the super call within any kind of block or conditional
                // See GH #8277
                if !superCallIsRootLevelInConstructor(superCall, node.body) {
                    error(superCall, .a_super_call_must_be_a_root_level_statement_within_a_constructor_of_a_derived_class_that_contains_initialized_properties_parameter_properties_or_private_identifiers)
                } else {
                    var superCallStatement: Node = .none
                    for statement in node.body.statements.nodes {
                        if statement.kind == .expressionStatement && isSuperCall(skipOuterExpressions(statement.expression, .all)) {
                            superCallStatement = statement
                            break
                        }
                        if nodeImmediatelyReferencesSuperOrThis(statement) {
                            break
                        }
                    }
                    // Until we have better flow analysis, it is an error to place the super call within any kind of block or conditional
                    // See GH #8277
                    if superCallStatement.isNone {
                        error(node, .a_super_call_must_be_the_first_statement_in_the_constructor_to_refer_to_super_or_this_when_a_derived_class_contains_initialized_properties_parameter_properties_or_private_identifiers)
                    }
                }
            }
        } else if !classExtendsNull {
            error(node, .constructors_for_derived_classes_must_contain_a_super_call)
        }
    }

    func findFirstSuperCall(_ node: Node) -> Node {
        var superCall: Node = .none
        func visit(_ node: Node) -> Bool {
            if isSuperCall(node) {
                superCall = node
                return true
            } else if node.isFunctionLike {
                return false
            }
            return node.forEachChild(visit)
        }
        visit(node)
        return superCall
    }

    func checkAccessorDeclaration(_ node: Node) {
        // Grammar checking accessors
        if !checkGrammarFunctionLikeDeclaration(node) && !checkGrammarAccessor(node) {
            checkGrammarComputedPropertyName(node.name)
        }
        let name = node.name
        if name.kind == .identifier && name.text == "constructor" && node.parent.isClassLike {
            error(node.name, .class_constructor_may_not_be_an_accessor)
        }
        checkDecorators(node)
        checkSignatureDeclaration(node)
        if node.kind == .getAccessor {
            if !node.flags.has(.ambient) && node.body.isPresent && node.flags.has(.hasImplicitReturn) {
                if !node.flags.has(.hasExplicitReturn) {
                    error(name, .a_get_accessor_must_return_a_value)
                }
            }
        }
        // Do not use hasDynamicName here, because that returns false for well known symbols.
        // We want to perform checkComputedPropertyName for all computed properties, including
        // well known symbols.
        if name.kind == .computedPropertyName {
            checkComputedPropertyName(name)
        }
        if hasBindableName(node) {
            // TypeScript 1.0 spec (April 2014): 8.4.3
            // Accessors for the same member name must specify the same accessibility.
            let symbol = getSymbolOfDeclaration(node)
            let getter = getDeclarationOfKind(symbol, .getAccessor)
            let setter = getDeclarationOfKind(symbol, .setAccessor)
            if getter.exists && setter.exists && !nodeLinks.get(getter).flags.has(.typeChecked) {
                nodeLinks.get(getter).flags |= .typeChecked
                let getterFlags = getter.modifierFlags
                let setterFlags = setter.modifierFlags
                if (getterFlags & .abstract) != (setterFlags & .abstract) {
                    error(getter.name, .accessors_must_both_be_abstract_or_non_abstract)
                    error(setter.name, .accessors_must_both_be_abstract_or_non_abstract)
                }
                if (getterFlags.has(.protected) && !setterFlags.has(.protected | .private)) || (getterFlags.has(.private) && !setterFlags.has(.private)) {
                    error(getter.name, .a_get_accessor_must_be_at_least_as_accessible_as_the_setter)
                    error(setter.name, .a_get_accessor_must_be_at_least_as_accessible_as_the_setter)
                }
            }
        }
        let returnType = getTypeOfAccessors(getSymbolOfDeclaration(node))
        if node.kind == .getAccessor {
            checkAllCodePathsInNonVoidFunctionReturnOrThrow(node, returnType)
        }
        checkSourceElement(node.body)
        setNodeLinksForPrivateIdentifierScope(node)
    }

    func checkTypeReferenceNode(_ node: Node) {
        checkGrammarTypeArguments(node, node.typeArguments)
        if node.kind == .typeReference && !node.flags.has(.jsDoc) {
            let data = node.asTypeReferenceNode
            // One character between them is the `<`. Looking at the text would mean to read most files again.
            if data.typeArguments.exists && data.typeArguments.pos - data.typeName.end > 1 {
                // If there was a token between the type name and the type arguments, check if it was a DotToken
                let sourceFile = node.sourceFile
                if sourceFile.kindOfToken(at: data.typeName.end) == .dotToken {
                    grammarErrorAtPos(node, skipTrivia(sourceFile.source, data.typeName.end), 1, .jSDoc_types_can_only_be_used_inside_documentation_comments)
                }
            }
        }
        checkSourceElements(node.typeArguments.nodes)
        if !(isConstTypeReference(node) && isAssertionExpression(node.parent)) {
            checkTypeReferenceOrImport(node)
        }
    }

    func checkTypeReferenceOrImport(_ node: Node) {
        let t = getTypeFromTypeNode(node)
        if !isErrorType(t) {
            if !node.typeArguments.nodes.isEmpty {
                let typeParameters = getTypeParametersForTypeReferenceOrImport(node)
                if !typeParameters.isEmpty {
                    checkTypeArgumentConstraints(node, typeParameters)
                }
            }
            let symbol = getResolvedSymbolOrNil(node)
            if symbol.exists && makesSuggestions {
                if symbol.declarationList.some({ d in isTypeDeclaration(d) && isDeprecatedDeclaration(d) }) {
                    addDeprecatedSuggestion(getDeprecatedSuggestionNode(node), symbol.declarationList, symbol.name)
                }
            }
        }
    }

    @discardableResult
    func checkTypeArgumentConstraints(_ node: Node, _ typeParameters: Slice<Type>) -> Bool {
        var typeArguments: Slice<Type> = .none
        var mapper: Mapper = .none
        var result = true
        for (i, typeParameter) in typeParameters.enumerated() {
            let constraint = getConstraintOfTypeParameter(typeParameter)
            if constraint.exists {
                if typeArguments.isNone {
                    typeArguments = getEffectiveTypeArguments(node, typeParameters)
                    mapper = newTypeMapper(typeParameters, typeArguments)
                }
                result = result && checkTypeAssignableTo(typeArguments[i], instantiateType(constraint, mapper), node.typeArguments.nodes.element(at: i), .type_0_does_not_satisfy_the_constraint_1)
            }
        }
        return result
    }

    func getDeprecatedSuggestionNode(_ node: Node) -> Node {
        var node = node
        node = node.skippingParentheses
        switch node.kind {
        case .callExpression, .decorator, .newExpression:
            return getDeprecatedSuggestionNode(node.expression)
        case .taggedTemplateExpression:
            return getDeprecatedSuggestionNode(node.asTaggedTemplateExpression.tag)
        case .jsxOpeningElement, .jsxSelfClosingElement:
            return getDeprecatedSuggestionNode(node.tagName)
        case .elementAccessExpression:
            return node.asElementAccessExpression.argumentExpression
        case .propertyAccessExpression:
            return node.name
        case .typeReference:
            let typeName = node.asTypeReferenceNode.typeName
            if typeName.kind == .qualifiedName {
                return typeName.asQualifiedName.right
            }
        default:
            break
        }
        return node
    }

    func checkTypePredicate(_ node: Node) {
        // Always check the predicate's type so nested type errors are reported even when the
        // predicate is in an invalid position, keeping diagnostics stable.
        checkSourceElement(node.type)
        let parent = getTypePredicateParent(node)
        if parent.isNone {
            // The parent must not be valid.
            error(node, .a_type_predicate_is_only_allowed_in_return_type_position_for_functions_and_methods)
            return
        }
        let signature = getSignatureFromDeclaration(parent)
        let typePredicate = getTypePredicateOfSignature(signature)
        if typePredicate.isNone {
            return
        }
        let parameterName = node.asTypePredicateNode.parameterName
        if typePredicate.kind != .this && typePredicate.kind != .assertsThis {
            if typePredicate.parameterIndex >= 0 {
                if signatureHasRestParameter(signature) && typePredicate.parameterIndex == signature.parameters.count - 1 {
                    error(parameterName, .a_type_predicate_cannot_reference_a_rest_parameter)
                } else {
                    if typePredicate.type.exists {
                        let diags = Out<[Diagnostic]>(.none)
                        if !checkTypeAssignableToEx(typePredicate.type, getTypeOfSymbol(signature.parameters[typePredicate.parameterIndex]), node.type, nil, diags) {
                            addDiagnostic(newDiagnosticChain(diags.value[0], .a_type_predicate_s_type_must_be_assignable_to_its_parameter_s_type))
                        }
                    }
                }
            } else if parameterName.exists {
                var hasReportedError = false
                for param in parent.parameters.nodes {
                    let name = param.name
                    if isBindingPattern(name) && checkIfTypePredicateVariableIsDeclaredInBindingPattern(name, parameterName, typePredicate.parameterName) {
                        hasReportedError = true
                        break
                    }
                }
                if !hasReportedError {
                    error(parameterName, .cannot_find_parameter_0, [.string(typePredicate.parameterName)])
                }
            }
        }
    }

    func getTypePredicateParent(_ node: Node) -> Node {
        let parent = node.parent
        switch parent.kind {
        case .arrowFunction, .callSignature, .functionDeclaration, .functionExpression, .functionType, .methodDeclaration, .methodSignature:
            if node == parent.type {
                return parent
            }
        default:
            break
        }
        return .none
    }

    func checkIfTypePredicateVariableIsDeclaredInBindingPattern(_ pattern: Node, _ predicateVariableNode: Node, _ predicateVariableName: Text) -> Bool {
        for element in pattern.elements.nodes {
            let name = element.name
            if name.isNone {
                continue
            }
            if name.kind == .identifier && name.text == predicateVariableName {
                error(predicateVariableNode, .a_type_predicate_cannot_reference_element_0_in_a_binding_pattern, [.string(predicateVariableName)])
                return true
            }
            if name.kind == .arrayBindingPattern || name.kind == .objectBindingPattern {
                if checkIfTypePredicateVariableIsDeclaredInBindingPattern(name, predicateVariableNode, predicateVariableName) {
                    return true
                }
            }
        }
        return false
    }

    func checkTypeQuery(_ node: Node) {
        getTypeFromTypeQueryNode(node)
    }

    func checkTypeLiteral(_ node: Node) {
        checkSourceElements(node.members.nodes)
        let t = getTypeFromTypeLiteralOrFunctionOrConstructorTypeNode(node)
        checkIndexConstraints(t, t.symbol, false)
        checkTypeForDuplicateIndexSignatures(node)
        checkObjectTypeForDuplicateDeclarations(node, false)
    }

    func checkObjectTypeForDuplicateDeclarations(_ node: Node, _ checkPrivateNames: Bool) {
        var instanceNames: Map<Text, Int> = .none
        var staticNames: Map<Text, Int> = .none
        var privateNames: Map<Text, Int> = .none
        let nodeInAmbientContext = node.flags.has(.ambient)
        func checkPropertyOrAccessor(_ symbol: Symbol, _ kind: Int, _ isStatic: Bool) {
            if symbol.declarationList.count > 1 {
                var names: Map<Text, Int> = .none
                if isStatic {
                    if staticNames.isNone {
                        staticNames = Map<Text, Int>.make()
                    }
                    names = staticNames
                } else {
                    if instanceNames.isNone {
                        instanceNames = Map<Text, Int>.make()
                    }
                    names = instanceNames
                }
                let state = names[symbol.name]
                if state == 0 {
                    // On first occurrence just record the kind
                    names[symbol.name] = kind
                } else if state == 1 || state == 2 && kind != 2 {
                    // Error on second property or combination of property and accessor
                    reportDuplicateMemberErrors(node, symbol.name, true, isStatic, .duplicate_identifier_0)
                    // Record that errors have been reported
                    names[symbol.name] = 3
                }
            }
        }
        for member in node.members.nodes {
            if member.kind == .constructor {
                for param in member.parameters.nodes {
                    if isParameterPropertyDeclaration(param, member) && !isBindingPattern(param.name) {
                        checkPropertyOrAccessor(getSymbolOfDeclaration(param), 1, false)
                    }
                }
            } else {
                let symbol = getSymbolOfDeclaration(member)
                let isStatic = hasStaticModifier(member)
                // In non-ambient contexts, check that static members are not named 'prototype'.
                if !nodeInAmbientContext && isStatic && symbol.exists && symbol.name == "prototype" {
                    error(member.name, .static_property_0_conflicts_with_built_in_property_Function_0_of_constructor_function_1, [.string(symbol.name), .string(symbolToString(getSymbolOfDeclaration(node)))])
                }
                // Check that this object type declaration doesn't contain multiple declarations of the same property,
                // or accessor and property declarations with the same name.
                if member.kind == .propertyDeclaration && !hasAccessorModifier(member) || member.kind == .propertySignature {
                    checkPropertyOrAccessor(symbol, 1, isStatic)
                } else if isAccessor(member) || member.kind == .propertyDeclaration && hasAccessorModifier(member) {
                    checkPropertyOrAccessor(symbol, 2, isStatic)
                }
                // Check that each private identifier is used only for instance members or only for static members. It is an
                // error for an instance and a static member to have the same private identifier.
                if checkPrivateNames && member.name.exists && member.name.kind == .privateIdentifier {
                    var flags = privateNames[symbol.name]
                    if flags != 3 {
                        flags |= TSwift.isStatic(member) ? 2 : 1
                        if privateNames.isNone {
                            privateNames = Map<Text, Int>.make()
                        }
                        privateNames[symbol.name] = flags
                        if flags == 3 {
                            reportDuplicateMemberErrors(node, symbol.name, false, false, .duplicate_identifier_0_Static_and_instance_elements_cannot_share_the_same_private_name)
                        }
                    }
                }
            }
        }
    }

    func reportDuplicateMemberErrors(_ node: Node, _ name: Text, _ checkStatic: Bool, _ isStatic: Bool, _ message: Message!) {
        for member in node.members.nodes {
            if member.kind == .constructor {
                for param in member.parameters.nodes {
                    if isParameterPropertyDeclaration(param, member) && !isBindingPattern(param.name) {
                        if case let symbol = getSymbolOfDeclaration(param), symbol.name == name {
                            error(param.name, message, [.string(symbolToString(symbol))])
                        }
                    }
                }
            } else if case let symbol = getSymbolOfDeclaration(member), symbol.exists, symbol.name == name, !checkStatic || isStatic == TSwift.isStatic(member) {
                error(member.name, message, [.string(symbolToString(symbol))])
            }
        }
    }

    func checkArrayType(_ node: Node) {
        checkSourceElement(node.asArrayTypeNode.elementType)
    }

    func checkTupleType(_ node: Node) {
        var seenOptionalElement = false
        var seenRestElement = false
        let elements = node.elements.nodes
        for e in elements {
            var flags = getTupleElementFlags(e)
            if flags.has(.variadic) {
                let t = getTypeFromTypeNode(e.type)
                if !isArrayLikeType(t) {
                    error(e, .a_rest_element_type_must_be_an_array_type)
                    break
                }
                if isArrayType(t) || isTupleType(t) && t.targetTupleType.combinedFlags.has(.rest) {
                    flags |= .rest
                }
            }
            if flags.has(.rest) {
                if seenRestElement {
                    grammarErrorOnNode(e, .a_rest_element_cannot_follow_another_rest_element)
                    break
                }
                seenRestElement = true
            } else if flags.has(.optional) {
                if seenRestElement {
                    grammarErrorOnNode(e, .an_optional_element_cannot_follow_a_rest_element)
                    break
                }
                seenOptionalElement = true
            } else if flags.has(.required) && seenOptionalElement {
                grammarErrorOnNode(e, .a_required_element_cannot_follow_an_optional_element)
                break
            }
        }
        checkSourceElements(elements)
        getTypeFromTypeNode(node)
    }

    func checkUnionOrIntersectionType(_ node: Node) {
        node.forEachChild(checkSourceElement)
        getTypeFromTypeNode(node)
    }

    func checkThisType(_ node: Node) {
        getTypeFromThisTypeNode(node)
    }

    func checkTypeOperator(_ node: Node) {
        checkGrammarTypeOperatorNode(node.asTypeOperatorNode)
        checkSourceElement(node.type)
    }

    func checkConditionalType(_ node: Node) {
        node.forEachChild(checkSourceElement)
    }

    func checkInferType(_ node: Node) {
        if (findAncestor(node, { n in n.parent.exists && n.parent.kind == .conditionalType && n.parent.asConditionalTypeNode.extendsType == n }).isNone) {
            grammarErrorOnNode(node, .x_infer_declarations_are_only_permitted_in_the_extends_clause_of_a_conditional_type)
        }
        let typeParameterDeclarationNode = node.asInferTypeNode.typeParameter
        checkSourceElement(typeParameterDeclarationNode)
        let symbol = getSymbolOfDeclaration(typeParameterDeclarationNode)
        if symbol.declarationList.count > 1 {
            let links = declaredTypeLinks.get(symbol)
            if !links.typeParametersChecked {
                links.typeParametersChecked = true
                let typeParameter = getDeclaredTypeOfTypeParameter(symbol)
                let declarations = getDeclarationsOfKind(symbol, .typeParameter)
                if !areTypeParametersIdentical(declarations, .of(typeParameter), { decl in .of(decl) }) {
                    // Report an error on every conflicting declaration.
                    let name = symbolToString(symbol)
                    for declaration in declarations {
                        error(declaration.name, .all_declarations_of_0_must_have_identical_constraints, [.string(name)])
                    }
                }
            }
        }
        registerForUnusedIdentifiersCheck(node)
    }

    func checkTemplateLiteralType(_ node: Node) {
        for span in node.asTemplateLiteralTypeNode.templateSpans.nodes {
            checkSourceElement(span.type)
            let t = getTypeFromTypeNode(span.type)
            checkTypeAssignableTo(t, templateConstraintType, span.type, nil)
        }
        getTypeFromTypeNode(node)
    }

    func checkImportType(_ node: Node) {
        checkSourceElement(node.asImportTypeNode.argument)
        if case let attributes = node.asImportTypeNode.attributes, attributes.exists {
            let importAttributes = attributes.asImportAttributes
            checkGrammarImportAttributeValues(importAttributes)
            getResolutionModeOverride(importAttributes, true)
        }
        checkTypeReferenceOrImport(node)
        checkImportAttributes(node)
    }

    /// What `with { "resolution-mode": … }` asks for, if anything.
    @discardableResult
    func getResolutionModeOverride(_ node: ImportAttributes, _ reportErrors: Bool) -> ModuleKind {
        let mode = node.resolutionModeOverride
        if mode == .none, reportErrors, let value = node.resolutionModeValue {
            grammarErrorOnNode(value, .x_resolution_mode_should_be_either_require_or_import)
        }
        return mode
    }

    func checkNamedTupleMember(_ node: Node) {
        let tupleMember = node.asNamedTupleMember
        if tupleMember.dotDotDotToken.exists && tupleMember.questionToken.exists {
            grammarErrorOnNode(node, .a_tuple_member_cannot_be_both_optional_and_rest)
        }
        if tupleMember.type.kind == .optionalType {
            grammarErrorOnNode(tupleMember.type, .a_labeled_tuple_element_is_declared_as_optional_with_a_question_mark_after_the_name_and_before_the_colon_rather_than_after_the_type)
        }
        if tupleMember.type.kind == .restType {
            grammarErrorOnNode(tupleMember.type, .a_labeled_tuple_element_is_declared_as_rest_with_a_before_the_name_rather_than_before_the_type)
        }
        checkSourceElement(node.type)
        getTypeFromTypeNode(node)
    }

    func checkIndexedAccessType(_ node: Node) {
        node.forEachChild(checkSourceElement)
        checkIndexedAccessIndexType(getTypeFromIndexedAccessTypeNode(node), node)
    }

    func checkMappedType(_ node: Node) {
        let mappedTypeNode = node.asMappedTypeNode
        checkGrammarMappedType(mappedTypeNode)
        checkSourceElement(mappedTypeNode.typeParameter)
        checkSourceElement(mappedTypeNode.nameType)
        checkSourceElement(mappedTypeNode.type)
        if mappedTypeNode.type.isNone {
            reportImplicitAny(node, anyType, .normal)
        }
        let t = getTypeFromMappedTypeNode(node)
        let nameType = getNameTypeFromMappedType(t)
        if nameType.exists {
            checkTypeAssignableTo(nameType, stringNumberSymbolType, mappedTypeNode.nameType, nil)
        } else {
            let constraintType = getConstraintTypeFromMappedType(t)
            checkTypeAssignableTo(constraintType, stringNumberSymbolType, mappedTypeNode.typeParameter.asTypeParameterDeclaration.constraint, nil)
        }
    }

    func checkFunctionDeclaration(_ node: Node) {
        checkFunctionOrMethodDeclaration(node)
        checkGrammarForGenerator(node)
        checkCollisionsForDeclarationName(node, node.name)
    }

    func checkFunctionOrMethodDeclaration(_ node: Node) {
        checkDecorators(node)
        checkSignatureDeclaration(node)
        let functionFlags = getFunctionFlags(node)
        // Do not use hasDynamicName here, because that returns false for well known symbols.
        // We want to perform checkComputedPropertyName for all computed properties, including
        // well known symbols.
        if node.name.exists && node.name.kind == .computedPropertyName {
            // This check will account for methods in class/interface declarations,
            // as well as accessors in classes/object literals
            checkComputedPropertyName(node.name)
        }
        if hasBindableName(node) {
            // first we want to check the local symbol that contain this declaration
            // - if node.localSymbol !== undefined - this is current declaration is exported and localSymbol points to the local symbol
            // - if node.localSymbol === undefined - this node is non-exported so we can just pick the result of getSymbolOfNode
            let symbol = getSymbolOfDeclaration(node)
            let localSymbol = node.localSymbol.or(symbol)
            // Since the javascript won't do semantic analysis like typescript, ignore javascript function
            // declarations so that redeclaring a function in a JS file is not reported as a duplicate.
            if !node.flags.has(.javaScriptFile) {
                checkFunctionOrConstructorSymbol(localSymbol)
            }
            if symbol.parent.exists {
                // run check on export symbol to check that modifiers agree across all exported declarations
                checkFunctionOrConstructorSymbol(symbol)
            }
        }
        let body = node.body
        checkSourceElement(body)
        checkAllCodePathsInNonVoidFunctionReturnOrThrow(node, getReturnTypeFromAnnotation(node))
        if node.functionLikeData.fullSignature.exists {
            checkSourceElement(node.functionLikeData.fullSignature)
            if getContextualCallSignature(getTypeFromTypeNode(node.functionLikeData.fullSignature), node).isNone {
                error(node.functionLikeData.fullSignature, .a_JSDoc_type_tag_on_a_function_must_have_a_signature_with_the_correct_number_of_arguments)
            }
        }
        if node.type.isNone {
            // Report an implicit any error if there is no body, no explicit return type, and node is not a private method
            // in an ambient context
            if body.isMissing && !isPrivateWithinAmbient(node) {
                reportImplicitAny(node, anyType, .normal)
            }
            if functionFlags.has(.generator) && body.isPresent {
                // A generator with a body and no type annotation can still cause errors. It can error if the
                // yielded values have no common supertype, or it can give an implicit any error if it has no
                // yielded values. The only way to trigger these errors is to try checking its return type.
                getReturnTypeOfSignature(getSignatureFromDeclaration(node))
            }
        }
    }

    func checkFunctionOrConstructorSymbol(_ symbol: Symbol) {
        // Only check the symbol once
        if constructorOrFunctionChecked.insert(symbol) {
            checkFunctionOrConstructorSymbolWorker(symbol)
        }
    }

    func checkFunctionOrConstructorSymbolWorker(_ symbol: Symbol) {
        let flagsToCheck = ModifierFlags.export | .ambient | .private | .protected | .abstract
        var someNodeFlags = ModifierFlags.none
        var allNodeFlags = flagsToCheck
        var someHaveQuestionToken = false
        var allHaveQuestionToken = true
        var hasOverloads = false
        var bodyDeclaration: Node = .none
        var lastSeenNonAmbientDeclaration: Node = .none
        var previousDeclaration: Node = .none
        let declarations = symbol.declarationList
        let isConstructor = symbol.flags.has(.constructor)
        var duplicateFunctionDeclaration = false
        var multipleConstructorImplementation = false
        var hasNonAmbientClass = false
        var functionDeclarations: Slice<Node> = .none
        func getCanonicalOverload(_ overloads: Slice<Node>, _ implementation: Node) -> Node {
            // Consider the canonical set of flags to be the flags of the bodyDeclaration or the first declaration
            // Error on all deviations from this canonical set of flags
            // The caveat is that if some overloads are defined in lib.d.ts, we don't want to
            // report the errors on those. To achieve this, we will say that the implementation is
            // the canonical signature only if it is in the same container as the first overload
            let implementationSharesContainerWithFirstOverload = implementation.exists && implementation.parent == overloads[0].parent
            if implementationSharesContainerWithFirstOverload {
                return implementation
            }
            return overloads[0]
        }
        func checkFlagAgreementBetweenOverloads(_ overloads: Slice<Node>, _ implementation: Node, _ flagsToCheck: ModifierFlags, _ someOverloadFlags: ModifierFlags, _ allOverloadFlags: ModifierFlags) {
            // Error if some overloads have a flag that is not shared by all overloads. To find the
            // deviations, we XOR someOverloadFlags with allOverloadFlags
            let someButNotAllOverloadFlags = someOverloadFlags ^ allOverloadFlags
            if !someButNotAllOverloadFlags.isEmpty {
                let canonicalFlags = getEffectiveDeclarationFlags(getCanonicalOverload(overloads, implementation), flagsToCheck)
                let groups = Map<SourceFileNode, Slice<Node>>.make()
                for overload in overloads {
                    let sourceFile = overload.sourceFile
                    groups[sourceFile].append(overload)
                }
                for (_, overloadsInFile) in groups {
                    let canonicalFlagsForFile = getEffectiveDeclarationFlags(getCanonicalOverload(overloadsInFile, implementation), flagsToCheck)
                    for overload in overloadsInFile {
                        let deviation = getEffectiveDeclarationFlags(overload, flagsToCheck) ^ canonicalFlags
                        let deviationInFile = getEffectiveDeclarationFlags(overload, flagsToCheck) ^ canonicalFlagsForFile
                        if deviationInFile.has(.export) {
                            // Overloads in different files need not all have export modifiers. This is ok:
                            //   // lib.d.ts
                            //   declare function foo(s: number): string;
                            //   declare function foo(s: string): number;
                            //   export { foo };
                            //
                            //   // app.ts
                            //   declare module "lib" {
                            //     export function foo(s: boolean): boolean;
                            //   }
                            error(getNameOfDeclaration(overload), .overload_signatures_must_all_be_exported_or_non_exported)
                        } else if deviationInFile.has(.ambient) {
                            // Though rare, a module augmentation (necessarily ambient) is allowed to add overloads
                            // to a non-ambient function in an implementation file.
                            error(getNameOfDeclaration(overload), .overload_signatures_must_all_be_ambient_or_non_ambient)
                        } else if deviation.has(.private | .protected) {
                            error(getNameOfDeclaration(overload).or(overload), .overload_signatures_must_all_be_public_private_or_protected)
                        } else if deviation.has(.abstract) {
                            error(getNameOfDeclaration(overload), .overload_signatures_must_all_be_abstract_or_non_abstract)
                        }
                    }
                }
            }
        }
        func checkQuestionTokenAgreementBetweenOverloads(_ overloads: Slice<Node>, _ implementation: Node, _ someHaveQuestionToken: Bool, _ allHaveQuestionToken: Bool) {
            if someHaveQuestionToken != allHaveQuestionToken {
                let canonicalHasQuestionToken = isOptionalDeclaration(getCanonicalOverload(overloads, implementation))
                for o in overloads {
                    if isOptionalDeclaration(o) != canonicalHasQuestionToken {
                        error(getNameOfDeclaration(o), .overload_signatures_must_all_be_optional_or_required)
                    }
                }
            }
        }
        func reportImplementationExpectedError(_ node: Node) {
            let name = node.name
            if name.exists && name.isMissing {
                return
            }
            var seen = false
            var subsequentNode: Node = .none
            node.parent.forEachChild({ (child: Node) -> Bool in
                if seen {
                    subsequentNode = child
                    return true
                }
                seen = child == node
                return false
            })
            // We may be here because of some extra nodes between overloads that could not be parsed into a valid node.
            // In this case the subsequent node is not really consecutive (.pos !== node.end), and we must ignore it here.
            if subsequentNode.exists && subsequentNode.pos == node.end {
                if subsequentNode.kind == node.kind {
                    let subsequentName = subsequentNode.name
                    let errorNode = subsequentName.or(subsequentNode)
                    if name.exists && subsequentName.exists && (name.kind == .privateIdentifier && subsequentName.kind == .privateIdentifier && name.text == subsequentName.text || name.kind == .computedPropertyName && subsequentName.kind == .computedPropertyName && isTypeIdenticalTo(checkComputedPropertyName(name), checkComputedPropertyName(subsequentName)) || isPropertyNameLiteral(name) && isPropertyNameLiteral(subsequentName) && name.text == subsequentName.text) {
                        let reportError = (node.kind == .methodDeclaration || node.kind == .methodSignature) && isStatic(node) != isStatic(subsequentNode)
                        // we can get here in two cases
                        // 1. mixed static and instance class members
                        // 2. something with the same name was defined before the set of overloads that prevents them from merging
                        // here we'll report error only for the first case since for second we should already report error in binder
                        if reportError {
                            let diagnostic: Message! = isStatic(node) ? .function_overload_must_be_static : .function_overload_must_not_be_static
                            error(errorNode, diagnostic)
                        }
                        return
                    }
                    // Abstract methods can't have an implementation in the same class, so the next method can't be a misnamed one.
                    if subsequentNode.body.isPresent && !hasSyntacticModifier(node, .abstract) {
                        error(errorNode, .function_implementation_name_must_be_0, [.string(declarationNameToString(name))])
                        return
                    }
                }
            }
            let errorNode = name.or(node)
            if isConstructor {
                error(errorNode, .constructor_implementation_is_missing)
            } else {
                // Report different errors regarding non-consecutive blocks of declarations depending on whether
                // the node in question is abstract.
                if hasSyntacticModifier(node, .abstract) {
                    error(errorNode, .all_declarations_of_an_abstract_method_must_be_consecutive)
                } else {
                    error(errorNode, .function_implementation_is_missing_or_not_immediately_following_the_declaration)
                }
            }
        }
        for node in declarations {
            let inAmbientContext = node.flags.has(.ambient)
            let inAmbientContextOrInterface = inAmbientContext || node.parent.exists && (node.parent.kind == .interfaceDeclaration || node.parent.kind == .typeLiteral)
            if inAmbientContextOrInterface {
                // check if declarations are consecutive only if they are non-ambient
                // 1. ambient declarations can be interleaved
                // i.e. this is legal
                //     declare function foo();
                //     declare function bar();
                //     declare function foo();
                // 2. mixing ambient and non-ambient declarations is a separate error that will be reported - do not want to report an extra one
                previousDeclaration = .none
            }
            if node.isClassLike && !inAmbientContext {
                hasNonAmbientClass = true
            }
            if node.kind == .functionDeclaration || node.kind == .methodDeclaration || node.kind == .methodSignature || node.kind == .constructor {
                functionDeclarations.append(node)
                let currentNodeFlags = getEffectiveDeclarationFlags(node, flagsToCheck)
                someNodeFlags |= currentNodeFlags
                allNodeFlags &= currentNodeFlags
                someHaveQuestionToken = someHaveQuestionToken || isOptionalDeclaration(node)
                allHaveQuestionToken = allHaveQuestionToken && isOptionalDeclaration(node)
                let bodyIsPresent = node.body.isPresent
                if bodyIsPresent && bodyDeclaration.exists {
                    if isConstructor {
                        multipleConstructorImplementation = true
                    } else {
                        duplicateFunctionDeclaration = true
                    }
                } else if previousDeclaration.exists && previousDeclaration.parent == node.parent && previousDeclaration.end != node.pos && !previousDeclaration.flags.has(.reparsed) {
                    reportImplementationExpectedError(previousDeclaration)
                }
                if bodyIsPresent {
                    if bodyDeclaration.isNone {
                        bodyDeclaration = node
                    }
                } else {
                    hasOverloads = true
                }
                previousDeclaration = node
                if !inAmbientContextOrInterface {
                    lastSeenNonAmbientDeclaration = node
                }
            }
        }
        if multipleConstructorImplementation {
            for declaration in functionDeclarations {
                error(declaration, .multiple_constructor_implementations_are_not_allowed)
            }
        }
        if duplicateFunctionDeclaration {
            for declaration in functionDeclarations {
                error(getNameOfDeclaration(declaration).or(declaration), .duplicate_function_implementation)
            }
        }
        if hasNonAmbientClass && !isConstructor && symbol.flags.has(.function) && !declarations.isEmpty {
            var relatedDiagnostics: [Diagnostic] = .none
            for declaration in declarations {
                if declaration.kind == .classDeclaration {
                    relatedDiagnostics.append(createDiagnosticForNode(declaration, .consider_adding_a_declare_modifier_to_this_class))
                }
            }
            for declaration in declarations {
                var diagnostic: Message!
                switch declaration.kind {
                case .classDeclaration:
                    diagnostic = .class_declaration_cannot_implement_overload_list_for_0
                case .functionDeclaration:
                    diagnostic = .function_with_bodies_can_only_merge_with_classes_that_are_ambient
                default:
                    break
                }
                if diagnostic != nil {
                    error(getNameOfDeclaration(declaration).or(declaration), diagnostic, [.string(symbol.name)]).setRelatedInfo(relatedDiagnostics)
                }
            }
        }
        // Abstract methods can't have an implementation -- in particular, they don't need one.
        if lastSeenNonAmbientDeclaration.exists && lastSeenNonAmbientDeclaration.body.isNone && !hasSyntacticModifier(lastSeenNonAmbientDeclaration, .abstract) && !isOptionalDeclaration(lastSeenNonAmbientDeclaration) {
            reportImplementationExpectedError(lastSeenNonAmbientDeclaration)
        }
        if hasOverloads {
            checkFlagAgreementBetweenOverloads(declarations, bodyDeclaration, flagsToCheck, someNodeFlags, allNodeFlags)
            checkQuestionTokenAgreementBetweenOverloads(declarations, bodyDeclaration, someHaveQuestionToken, allHaveQuestionToken)
            if bodyDeclaration.exists {
                let signatures = getSignaturesOfSymbol(symbol)
                let bodySignature = getSignatureFromDeclaration(bodyDeclaration)
                for signature in signatures {
                    if !isImplementationCompatibleWithOverload(bodySignature, signature) {
                        let errorNode = signature.declaration
                        error(errorNode, .this_overload_signature_is_not_compatible_with_its_implementation_signature).addRelatedInfo(createDiagnosticForNode(bodyDeclaration, .the_implementation_signature_is_declared_here))
                        break
                    }
                }
            }
        }
    }

    func getEffectiveDeclarationFlags(_ n: Node, _ flagsToCheck: ModifierFlags) -> ModifierFlags {
        var flags = getCombinedModifierFlagsCached(n)
        // children of classes (even ambient classes) should not be marked as ambient or export
        // because those flags have no useful semantics there.
        if !(n.parent.kind == .interfaceDeclaration) && !(n.parent.kind == .classDeclaration) && !(n.parent.kind == .classExpression) && n.flags.has(.ambient) {
            let container = getEnclosingContainer(n)
            if container.exists && container.flags.has(.exportContext) && !flags.has(.ambient) && !(n.parent.kind == .moduleBlock && isGlobalScopeAugmentation(n.parent.parent)) {
                // It is nested in an ambient export context, which means it is automatically exported
                flags |= .export
            }
            flags |= .ambient
        }
        return flags & flagsToCheck
    }

    func isImplementationCompatibleWithOverload(_ implementation: Signature, _ overload: Signature) -> Bool {
        let erasedSource = getErasedSignature(implementation)
        let erasedTarget = getErasedSignature(overload)
        // First see if the return types are compatible in either direction.
        let sourceReturnType = getReturnTypeOfSignature(erasedSource)
        let targetReturnType = getReturnTypeOfSignature(erasedTarget)
        if targetReturnType == voidType || isTypeRelatedTo(targetReturnType, sourceReturnType, assignableRelation) || isTypeRelatedTo(sourceReturnType, targetReturnType, assignableRelation) {
            return isSignatureAssignableTo(erasedSource, erasedTarget, true)
        }
        return false
    }

    func checkAllCodePathsInNonVoidFunctionReturnOrThrow(_ fn: Node, _ returnType: Type) {
        let functionFlags = getFunctionFlags(fn)
        var t: Type = .none
        if returnType.exists {
            t = unwrapReturnType(returnType, functionFlags)
        }
        // Functions with an explicitly specified return type that includes `void` or is exactly `any` or `undefined` don't
        // need any return statements.
        if t.exists && (maybeTypeOfKind(t, .void) || t.flags.has(.any | .undefined)) {
            return
        }
        // If all we have is a function signature, or an arrow function with an expression body, then there is nothing to check.
        // also if HasImplicitReturn flag is not set this means that all codepaths in function body end with return or throw
        if fn.kind == .methodSignature || fn.body.isMissing || !(fn.body.kind == .block) || !functionHasImplicitReturn(fn) {
            return
        }
        let hasExplicitReturn = fn.flags.has(.hasExplicitReturn)
        var errorNode = fn.type
        if errorNode.isNone {
            if case let data = fn.functionLikeData, data.exists, data.fullSignature.exists {
                errorNode = data.fullSignature
            }
        }
        if errorNode.isNone {
            errorNode = fn
        }
        if t.exists && t.flags.has(.never) {
            error(errorNode, .a_function_returning_never_cannot_have_a_reachable_end_point)
        } else if t.exists && !hasExplicitReturn {
            // minimal check: function has syntactic return type annotation and no explicit return statements in the body
            // this function does not conform to the specification.
            error(errorNode, .a_function_whose_declared_type_is_neither_undefined_void_nor_any_must_return_a_value)
        } else if t.exists && strictNullChecks && !isTypeAssignableTo(undefinedType, t) {
            error(errorNode, .function_lacks_ending_return_statement_and_return_type_does_not_include_undefined)
        } else if compilerOptions.noImplicitReturns == .true {
            if t.isNone {
                // If return type annotation is omitted check if function has any explicit return statements.
                // If it does not have any - its inferred return type is void - don't do any checks.
                // Otherwise get inferred return type from function body and report error only if it is not void / anytype
                if !hasExplicitReturn {
                    return
                }
                let inferredReturnType = getReturnTypeOfSignature(getSignatureFromDeclaration(fn))
                if isUnwrappedReturnTypeUndefinedVoidOrAny(fn, inferredReturnType) {
                    return
                }
            }
            error(errorNode, .not_all_code_paths_return_a_value)
        }
    }

    func isUnwrappedReturnTypeUndefinedVoidOrAny(_ fn: Node, _ returnType: Type) -> Bool {
        let t = unwrapReturnType(returnType, getFunctionFlags(fn))
        return t.exists && (maybeTypeOfKind(t, .void) || t.flags.has(.any | .undefined))
    }
}
