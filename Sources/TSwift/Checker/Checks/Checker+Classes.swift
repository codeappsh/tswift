extension Checker {
    func checkBindingElement(_ node: Node) {
        checkGrammarBindingElement(node.asBindingElement)
        checkVariableLikeDeclaration(node)
    }

    func checkClassDeclaration(_ node: Node) {
        let firstDecorator = node.modifiers.nodes.find({ $0.kind == .decorator })
        if legacyDecorators && firstDecorator.exists && node.members.nodes.some({ p in hasStaticModifier(p) && isPrivateIdentifierClassElementDeclaration(p) }) {
            grammarErrorOnNode(firstDecorator, .class_decorators_can_t_be_used_with_static_private_identifier_Consider_removing_the_experimental_decorator)
        }
        if node.name.isNone && !hasSyntacticModifier(node, .default) {
            grammarErrorOnFirstToken(node, .a_class_declaration_without_the_default_modifier_must_have_a_name)
        }
        if !containerAllowsBlockScopedVariable(node.parent) {
            grammarErrorOnNode(node, .x_0_declarations_can_only_be_declared_inside_a_block, [.string(Text("class"))])
        }
        checkClassLikeDeclaration(node)
        checkSourceElements(node.members.nodes)
        checkConstructorDeclaredProperties(node)
        registerForUnusedIdentifiersCheck(node)
    }

    func checkConstructorDeclaredProperties(_ node: Node) {
        if !node.isInJavaScriptFile {
            return
        }
        let classType = getDeclaredTypeOfSymbol(getSymbolOfDeclaration(node))
        for property in getPropertiesOfType(classType) {
            if case let (kind, constructor) = isConstructorDeclaredThisProperty(property), kind == .constructor, constructor.parent == node {
                getTypeOfSymbol(property)
            }
        }
    }

    func checkClassLikeDeclaration(_ node: Node) {
        checkGrammarClassLikeDeclaration(node)
        checkDecorators(node)
        checkCollisionsForDeclarationName(node, node.name)
        checkTypeParameters(node.typeParameters.nodes)
        checkExportsOnMergedDeclarations(node)
        let symbol = getSymbolOfDeclaration(node)
        let classType = getDeclaredTypeOfSymbol(symbol)
        let classTypeData = classType
        let typeWithThis = getTypeWithThisArgument(classType, .none, false)
        let staticType = getTypeOfSymbol(symbol)
        checkTypeParameterListsIdentical(symbol)
        checkFunctionOrConstructorSymbol(symbol)
        checkObjectTypeForDuplicateDeclarations(node, true)
        // Only check for reserved static identifiers on non-ambient context.
        let nodeInAmbientContext = node.flags.has(.ambient)
        if !nodeInAmbientContext {
            checkClassForStaticPropertyNameConflicts(node)
        }
        let baseTypeNode = getClassExtendsHeritageElement(node)
        if baseTypeNode.exists {
            checkSourceElements(baseTypeNode.typeArguments.nodes)
            let baseTypes = getBaseTypes(classType)
            if !baseTypes.isEmpty {
                let baseType = baseTypes[0]
                let baseConstructorType = getBaseConstructorTypeOfClass(classType)
                checkJSDocAugmentsTagMatchesExtends(node, baseTypeNode, baseType)
                let staticBaseType = getApparentType(baseConstructorType)
                checkBaseTypeAccessibility(staticBaseType, baseTypeNode)
                checkSourceElement(baseTypeNode.expression)
                if !baseTypeNode.typeArguments.nodes.isEmpty {
                    checkSourceElements(baseTypeNode.typeArguments.nodes)
                    for constructor in getConstructorsForTypeArguments(staticBaseType, baseTypeNode.typeArguments.nodes, baseTypeNode) {
                        if !checkTypeArgumentConstraints(baseTypeNode, constructor.typeParameters) {
                            break
                        }
                    }
                }
                let baseWithThis = getTypeWithThisArgument(baseType, classTypeData.thisType, false)
                if !checkTypeAssignableTo(typeWithThis, baseWithThis, .none, nil) {
                    issueMemberSpecificError(node, typeWithThis, baseWithThis, .class_0_incorrectly_extends_base_class_1)
                } else {
                    // Report static side error only when instance type is assignable
                    checkTypeAssignableTo(staticType, getTypeWithoutSignatures(staticBaseType), node.name.or(node), .class_static_side_0_incorrectly_extends_base_class_static_side_1)
                }
                if baseConstructorType.flags.has(.typeVariable) {
                    if !isMixinConstructorType(staticType) {
                        error(node.name.or(node), .a_mixin_class_must_have_a_constructor_with_a_single_rest_parameter_of_type_any)
                    } else {
                        let constructSignatures = getSignaturesOfType(baseConstructorType, .construct)
                        if constructSignatures.some({ signature in signature.flags.has(.abstract) }) && !hasSyntacticModifier(node, .abstract) {
                            error(node.name.or(node), .a_mixin_class_that_extends_from_a_type_variable_containing_an_abstract_construct_signature_must_also_be_declared_abstract)
                        }
                    }
                }
                if !(staticBaseType.symbol.exists && staticBaseType.symbol.flags.has(.class)) && !baseConstructorType.flags.has(.typeVariable) {
                    // When the static base type is a "class-like" constructor function (but not actually a class), we verify
                    // that all instantiated base constructor signatures return the same type.
                    let constructors = getInstantiatedConstructorsForTypeArguments(staticBaseType, baseTypeNode.typeArguments.nodes, baseTypeNode)
                    if !constructors.every({ sig in isTypeIdenticalTo(getReturnTypeOfSignature(sig), baseType) }) {
                        error(baseTypeNode.expression, .base_constructors_must_all_have_the_same_return_type)
                    }
                }
                checkKindsOfPropertyMemberOverrides(classType, baseType)
            }
        }
        checkMembersForOverrideModifier(node, classType, typeWithThis, staticType)
        let implementedTypeNodes = getImplementsHeritageClauseElements(node)
        for typeRefNode in implementedTypeNodes {
            if typeRefNode.kind == .expressionWithTypeArguments {
                let expr = typeRefNode.expression
                if !isEntityNameExpression(expr) || expr.isOptionalChain {
                    error(expr, .a_class_can_only_implement_an_identifier_Slashqualified_name_with_optional_type_arguments)
                }
            }
            checkTypeReferenceNode(typeRefNode)
            let t = getReducedType(getTypeFromTypeNode(typeRefNode))
            if !isErrorType(t) {
                if isValidBaseType(t) {
                    let genericDiag: Message! = t.symbol.exists && t.symbol.flags.has(.class) ? .class_0_incorrectly_implements_class_1_Did_you_mean_to_extend_1_and_inherit_its_members_as_a_subclass : .class_0_incorrectly_implements_interface_1
                    let baseWithThis = getTypeWithThisArgument(t, classType.thisType, false)
                    if !checkTypeAssignableTo(typeWithThis, baseWithThis, .none, nil) {
                        issueMemberSpecificError(node, typeWithThis, baseWithThis, genericDiag)
                    }
                } else {
                    error(typeRefNode, .a_class_can_only_implement_an_object_type_or_intersection_of_object_types_with_statically_known_members)
                }
            }
        }
        checkIndexConstraints(classType, symbol, false)
        checkIndexConstraints(staticType, symbol, true)
        checkClassOrInterfaceForDuplicateIndexSignatures(node)
        checkPropertyInitialization(node)
    }

    func checkClassForStaticPropertyNameConflicts(_ node: Node) {
        if compilerOptions.getUseDefineForClassFields() {
            return
        }
        for member in node.members.nodes {
            let memberNameNode = member.name
            let isStaticMember = isStatic(member)
            if isStaticMember && memberNameNode.exists {
                let (memberName, _) = getEffectivePropertyNameForPropertyNameNode(memberNameNode)
                switch memberName {
                case "name", "length", "caller", "arguments":
                    error(memberNameNode, .static_property_0_conflicts_with_built_in_property_Function_0_of_constructor_function_1, [.string(memberName), .string(symbolToString(getSymbolOfDeclaration(node)))])
                default:
                    break
                }
            }
        }
    }

    // Check that type parameter lists are identical across multiple declarations
    func checkTypeParameterListsIdentical(_ symbol: Symbol) {
        if symbol.declarationList.count == 1 {
            return
        }
        let links = declaredTypeLinks.get(symbol)
        if !links.typeParametersChecked {
            links.typeParametersChecked = true
            let declarations = getClassOrInterfaceDeclarationsOfSymbol(symbol)
            if declarations.count <= 1 {
                return
            }
            let t = getDeclaredTypeOfSymbol(symbol)
            if !areTypeParametersIdentical(declarations, t.localTypeParameters, { $0.typeParameters.nodes }) {
                // Report an error on every conflicting declaration.
                let name = symbolToString(symbol)
                for declaration in declarations {
                    error(declaration.name, .all_declarations_of_0_must_have_identical_type_parameters, [.string(name)])
                }
            }
        }
    }

    func getClassOrInterfaceDeclarationsOfSymbol(_ symbol: Symbol) -> Slice<Node> {
        return symbol.declarationList.filtered({ d in d.kind == .classDeclaration || d.kind == .interfaceDeclaration })
    }

    func areTypeParametersIdentical(_ declarations: Slice<Node>, _ targetParameters: Slice<Type>, _ getTypeParameterDeclarations: (Node) -> Slice<Node>) -> Bool {
        let maxTypeArgumentCount = targetParameters.count
        let minTypeArgumentCount = getMinTypeArgumentCount(targetParameters)
        for declaration in declarations {
            // If this declaration has too few or too many type parameters, we report an error
            let sourceParameters = getTypeParameterDeclarations(declaration)
            if sourceParameters.count < minTypeArgumentCount || sourceParameters.count > maxTypeArgumentCount {
                return false
            }
            for (i, source) in sourceParameters.enumerated() {
                let target = targetParameters[i]
                // If the type parameter node does not have the same name as the resolved type
                // parameter at this position, we report an error.
                if source.name.text != target.symbol.name {
                    return false
                }
                // If the type parameter node does not have an identical constraintNode as the resolved
                // type parameter at this position, we report an error.
                let constraintNode = source.asTypeParameterDeclaration.constraint
                let targetConstraint = getConstraintOfTypeParameter(target)
                // relax check if later interface augmentation has no constraint, it's more broad and is OK to merge with
                // a more constrained interface (this could be generalized to a full hierarchy check, but that's maybe overkill)
                if constraintNode.exists && targetConstraint.exists && !isTypeIdenticalTo(getTypeFromTypeNode(constraintNode), targetConstraint) {
                    return false
                }
                // If the type parameter node has a default and it is not identical to the default
                // for the type parameter at this position, we report an error.
                let defaultNode = source.asTypeParameterDeclaration.defaultType
                let targetDefault = getDefaultFromTypeParameter(target)
                if defaultNode.exists && targetDefault.exists && !isTypeIdenticalTo(getTypeFromTypeNode(defaultNode), targetDefault) {
                    return false
                }
            }
        }
        return true
    }

    func checkBaseTypeAccessibility(_ t: Type, _ node: Node) {
        let signatures = getSignaturesOfType(t, .construct)
        let accessibilityError = getConstructorAccessibilityError(node, signatures, .private)
        if accessibilityError.exists {
            error(node, .cannot_extend_a_class_0_Class_constructor_is_marked_as_private, [.string(getFullyQualifiedName(accessibilityError.declaringClass.symbol, .none))])
        }
    }

    func issueMemberSpecificError(_ node: Node, _ typeWithThis: Type, _ baseWithThis: Type, _ broadDiag: Message!) {
        // iterate over all implemented properties and issue errors on each one which isn't compatible, rather than the class as a whole, if possible
        var issuedMemberError = false
        for member in node.members.nodes {
            if isStatic(member) {
                continue
            }
            if case let declaredProp = getSymbolOfDeclaration(member), declaredProp.exists, declaredProp.name != SymbolName.computed {
                let prop = getPropertyOfType(typeWithThis, declaredProp.name)
                let baseProp = getPropertyOfType(baseWithThis, declaredProp.name)
                if prop.exists && baseProp.exists {
                    let diags = Out<[Diagnostic]>(.none)
                    if !checkTypeAssignableToEx(getTypeOfSymbol(prop), getTypeOfSymbol(baseProp), member.name.or(member), nil, diags) {
                        addDiagnostic(newDiagnosticChain(diags.value[0], .property_0_in_type_1_is_not_assignable_to_the_same_property_in_base_type_2, [.string(symbolToString(declaredProp)), .string(typeToString(typeWithThis)), .string(typeToString(baseWithThis))]))
                        issuedMemberError = true
                    }
                }
            }
        }
        if !issuedMemberError {
            // check again with diagnostics to generate a less-specific error
            checkTypeAssignableTo(typeWithThis, baseWithThis, node.name.or(node), broadDiag)
        }
    }

    func getTypeWithoutSignatures(_ t: Type) -> Type {
        if t.flags.has(.object) {
            let resolved = resolveStructuredTypeMembers(t)
            if !resolved.signatures.isEmpty {
                let result = newObjectType(.anonymous, t.symbol)
                result.objectFlags |= .membersResolved
                result.members = members(of: resolved)
                result.properties = properties(of: resolved)
                return result
            }
        } else if t.flags.has(.intersection) {
            return getIntersectionType(t.types.mapped(getTypeWithoutSignatures))
        }
        return t
    }

    func checkKindsOfPropertyMemberOverrides(_ t: Type, _ baseType: Type) {
        // TypeScript 1.0 spec (April 2014): 8.2.3
        // A derived class inherits all members from its base class it doesn't override.
        // Inheritance means that a derived class implicitly contains all non - overridden members of the base class.
        // Both public and private property members are inherited, but only public property members can be overridden.
        // A property member in a derived class is said to override a property member in a base class
        // when the derived class property member has the same name and kind(instance or static)
        // as the base class property member.
        // The type of an overriding property member must be assignable(section 3.8.4)
        // to the type of the overridden property member, or otherwise a compile - time error occurs.
        // Base class instance member functions can be overridden by derived class instance member functions,
        // but not by other kinds of members.
        // Base class instance member variables and accessors can be overridden by
        // derived class instance member variables and accessors, but not by other kinds of members.
        // NOTE: assignability is checked in checkClassDeclaration
        var notImplementedInfo: Map<Node, MemberInfo> = .none
        basePropertyCheck: for baseProperty in getPropertiesOfType(baseType) {
            let base = getTargetSymbol(baseProperty)
            if base.flags.has(.prototype) {
                continue
            }
            let baseSymbol = getPropertyOfObjectType(t, base.name)
            if baseSymbol.isNone {
                continue
            }
            let derived = getTargetSymbol(baseSymbol)
            let baseDeclarationFlags = getDeclarationModifierFlagsFromSymbol(base)
            // In order to resolve whether the inherited method was overridden in the base class or not,
            // we compare the Symbols obtained. Since getTargetSymbol returns the symbol on the *uninstantiated*
            // type declaration, derived and base resolve to the same symbol even in the case of generic classes.
            if derived == base {
                // derived class inherits base without override/redeclaration.
                if baseDeclarationFlags.has(.abstract) {
                    // It is an error to inherit an abstract member without implementing it or being declared abstract.
                    // If there is no declaration for the derived class (as in the case of class expressions),
                    // then the class cannot be declared abstract.
                    let derivedClassDecl = getClassLikeDeclarationOfSymbol(t.symbol)
                    if derivedClassDecl.isNone || !hasSyntacticModifier(derivedClassDecl, .abstract) {
                        // Searches other base types for a declaration that would satisfy the inherited abstract member.
                        // (The class may have more than one base type via declaration merging with an interface with the
                        // same name.)
                        for otherBaseType in getBaseTypes(t) {
                            if otherBaseType == baseType {
                                continue
                            }
                            if case let baseSymbol = getPropertyOfObjectType(otherBaseType, base.name), baseSymbol.exists, base != getTargetSymbol(baseSymbol) {
                                // Derived property exists elsewhere.
                                continue basePropertyCheck
                            }
                        }
                        let baseTypeName = typeToString(baseType)
                        let typeName = typeToString(t)
                        let missedProperties = notImplementedInfo[derivedClassDecl].missedProperties.appending(symbolToString(baseProperty))
                        if notImplementedInfo.isNone {
                            notImplementedInfo = Map<Node, MemberInfo>.make()
                        }
                        notImplementedInfo[derivedClassDecl] = MemberInfo.make(missedProperties: missedProperties, baseTypeName: baseTypeName, typeName: typeName)
                    }
                }
            } else {
                // derived overrides base.
                let derivedDeclarationFlags = getDeclarationModifierFlagsFromSymbol(derived)
                if baseDeclarationFlags.has(.private) || derivedDeclarationFlags.has(.private) {
                    // either base or derived property is private - not override, skip it
                    continue
                }
                var errorMessage: Message!
                let basePropertyFlags = base.flags & .propertyOrAccessor
                let derivedPropertyFlags = derived.flags & .propertyOrAccessor
                if !basePropertyFlags.isEmpty && !derivedPropertyFlags.isEmpty {
                    // property/accessor is overridden with property/accessor
                    if base.checkFlags.has(.mapped) || derived.valueDeclaration.exists && derived.valueDeclaration.kind == .binaryExpression || arePropertiesAbstractOrInterface(base, baseDeclarationFlags) {
                        // when the base property is abstract or from an interface, base/derived flags don't need to match
                        // for intersection properties, this must be true of *any* of the declarations, for others it must be true of *all*
                        // same when the derived property is from an assignment
                        continue
                    }
                    let overriddenInstanceProperty = basePropertyFlags != .property && derivedPropertyFlags == .property
                    let overriddenInstanceAccessor = basePropertyFlags == .property && derivedPropertyFlags != .property
                    if overriddenInstanceProperty || overriddenInstanceAccessor {
                        let errorMessage: Message! = overriddenInstanceProperty ? .x_0_is_defined_as_an_accessor_in_class_1_but_is_overridden_here_in_2_as_an_instance_property : .x_0_is_defined_as_a_property_in_class_1_but_is_overridden_here_in_2_as_an_accessor
                        error(getNameOfDeclaration(derived.valueDeclaration).or(derived.valueDeclaration), errorMessage, [.string(symbolToString(base)), .string(typeToString(baseType)), .string(typeToString(t))])
                    } else if compilerOptions.getUseDefineForClassFields() {
                        let uninitialized = derived.declarationList.find({ d in d.kind == .propertyDeclaration && d.initializer.isNone })
                        if uninitialized.exists && !derived.flags.has(.transient) && !baseDeclarationFlags.has(.abstract) && !derivedDeclarationFlags.has(.abstract) && !derived.declarationList.some({ d in d.flags.has(.ambient) }) {
                            let constructor = findConstructorDeclaration(getClassLikeDeclarationOfSymbol(t.symbol))
                            let propName = uninitialized.name
                            if isExclamationToken(uninitialized.postfixToken) || constructor.isNone || !(propName.kind == .identifier) || !strictNullChecks || !isPropertyInitializedInConstructor(propName, t, constructor) {
                                let errorMessage: Message! = Message.property_0_will_overwrite_the_base_property_in_1_If_this_is_intentional_add_an_initializer_Otherwise_add_a_declare_modifier_or_remove_the_redundant_declaration
                                error(getNameOfDeclaration(derived.valueDeclaration).or(derived.valueDeclaration), errorMessage, [.string(symbolToString(base)), .string(typeToString(baseType))])
                            }
                        }
                    }
                    // correct case
                    continue
                } else if isPrototypeProperty(base) {
                    if isPrototypeProperty(derived) || derived.flags.has(.property) {
                        // method is overridden with method or property -- correct case
                        continue
                    } else {
                        errorMessage = .class_0_defines_instance_member_function_1_but_extended_class_2_defines_it_as_instance_member_accessor
                    }
                } else if base.flags.has(.accessor) {
                    errorMessage = .class_0_defines_instance_member_accessor_1_but_extended_class_2_defines_it_as_instance_member_function
                } else {
                    errorMessage = .class_0_defines_instance_member_property_1_but_extended_class_2_defines_it_as_instance_member_function
                }
                error(getNameOfDeclaration(derived.valueDeclaration).or(derived.valueDeclaration), errorMessage, [.string(typeToString(baseType)), .string(symbolToString(base)), .string(typeToString(t))])
            }
        }
        for (errorNode, memberInfo) in notImplementedInfo {
            if memberInfo.missedProperties.count == 1 {
                let missedProperty = memberInfo.missedProperties[0]
                if errorNode.kind == .classExpression {
                    error(errorNode, .non_abstract_class_expression_does_not_implement_inherited_abstract_member_0_from_class_1, [.string(missedProperty), .string(memberInfo.baseTypeName)])
                } else {
                    error(errorNode, .non_abstract_class_0_does_not_implement_inherited_abstract_member_1_from_class_2, [.string(memberInfo.typeName), .string(missedProperty), .string(memberInfo.baseTypeName)])
                }
            } else if memberInfo.missedProperties.count > 5 {
                let missedProperties = quotedAndCommaSeparated(memberInfo.missedProperties.prefix(4))
                let remainingMissedProperties = memberInfo.missedProperties.count - 4
                if errorNode.kind == .classExpression {
                    error(errorNode, .non_abstract_class_expression_is_missing_implementations_for_the_following_members_of_0_Colon_1_and_2_more, [.string(memberInfo.baseTypeName), .string(missedProperties), .number(remainingMissedProperties)])
                } else {
                    error(errorNode, .non_abstract_class_0_is_missing_implementations_for_the_following_members_of_1_Colon_2_and_3_more, [.string(memberInfo.typeName), .string(memberInfo.baseTypeName), .string(missedProperties), .number(remainingMissedProperties)])
                }
            } else {
                let missedProperties = quotedAndCommaSeparated(memberInfo.missedProperties)
                if errorNode.kind == .classExpression {
                    error(errorNode, .non_abstract_class_expression_is_missing_implementations_for_the_following_members_of_0_Colon_1, [.string(memberInfo.baseTypeName), .string(missedProperties)])
                } else {
                    error(errorNode, .non_abstract_class_0_is_missing_implementations_for_the_following_members_of_1_Colon_2, [.string(memberInfo.typeName), .string(memberInfo.baseTypeName), .string(missedProperties)])
                }
            }
        }
    }

    func arePropertiesAbstractOrInterface(_ base: Symbol, _ baseDeclarationFlags: ModifierFlags) -> Bool {
        if base.checkFlags.has(.synthetic) {
            return base.declarationList.some({ d in isPropertyAbstractOrInterface(d, baseDeclarationFlags) })
        }
        return base.declarationList.every({ d in isPropertyAbstractOrInterface(d, baseDeclarationFlags) })
    }

    func isPropertyAbstractOrInterface(_ declaration: Node, _ baseDeclarationFlags: ModifierFlags) -> Bool {
        return declaration.parent.kind == .interfaceDeclaration || baseDeclarationFlags.has(.abstract) && (!(declaration.kind == .propertyDeclaration) || declaration.initializer.isNone)
    }

    func checkMembersForOverrideModifier(_ node: Node, _ t: Type, _ typeWithThis: Type, _ staticType: Type) {
        var baseWithThis: Type = .none
        let baseTypeNode = getClassExtendsHeritageElement(node)
        if baseTypeNode.exists {
            let baseTypes = getBaseTypes(t)
            if !baseTypes.isEmpty {
                baseWithThis = getTypeWithThisArgument(baseTypes.first, t.thisType, false)
            }
        }
        let baseStaticType = getBaseConstructorTypeOfClass(t)
        for member in node.members.nodes {
            if !hasAmbientModifier(member) {
                if member.kind == .constructor {
                    for param in member.parameters.nodes {
                        if isParameterPropertyDeclaration(param, member) {
                            checkMemberForOverrideModifier(node, staticType, baseStaticType, baseWithThis, t, typeWithThis, param)
                        }
                    }
                } else {
                    checkMemberForOverrideModifier(node, staticType, baseStaticType, baseWithThis, t, typeWithThis, member)
                }
            }
        }
    }

    func checkMemberForOverrideModifier(_ node: Node, _ staticType: Type, _ baseStaticType: Type, _ baseWithThis: Type, _ t: Type, _ typeWithThis: Type, _ member: Node) {
        let symbol = getSymbolOfDeclaration(member)
        if symbol.isNone {
            return
        }
        checkMemberForOverrideModifierWorker(node, staticType, baseStaticType, baseWithThis, t, typeWithThis, hasOverrideModifier(member), hasAbstractModifier(member), isStatic(member), member.kind == .parameter, symbol, member)
    }

    func getMemberOverrideModifierStatus(_ node: Node, _ member: Node, _ memberSymbol: Symbol) -> MemberOverrideStatus {
        if member.name.isNone || memberSymbol.isNone {
            return .none
        }
        let classSymbol = getSymbolOfDeclaration(node)
        if classSymbol.isNone {
            return .none
        }
        let t = getDeclaredTypeOfSymbol(classSymbol)
        let typeWithThis = getTypeWithThisArgument(t, .none, false)
        let staticType = getTypeOfSymbol(classSymbol)
        var baseWithThis: Type = .none
        if getClassExtendsHeritageElement(node).exists {
            let baseTypes = getBaseTypes(t)
            if !baseTypes.isEmpty {
                baseWithThis = getTypeWithThisArgument(baseTypes[0], t.thisType, false)
            }
        }
        return checkMemberForOverrideModifierWorker(node, staticType, getBaseConstructorTypeOfClass(t), baseWithThis, t, typeWithThis, hasSyntacticModifier(member, .override), hasAbstractModifier(member), isStatic(member), false, memberSymbol, .none)
    }

    @discardableResult
    func checkMemberForOverrideModifierWorker(_ node: Node, _ staticType: Type, _ baseStaticType: Type, _ baseWithThis: Type, _ t: Type, _ typeWithThis: Type, _ memberHasOverrideModifier: Bool, _ memberHasAbstractModifier: Bool, _ memberIsStatic: Bool, _ memberIsParameterProperty: Bool, _ member: Symbol, _ errorNode: Node) -> MemberOverrideStatus {
        let isJs = node.isInJavaScriptFile
        if memberHasOverrideModifier && member.valueDeclaration.exists && isClassElement(member.valueDeclaration) && member.valueDeclaration.name.exists && isNonBindableDynamicName(member.valueDeclaration.name) {
            if errorNode.exists {
                error(errorNode, isJs ? .this_member_cannot_have_a_JSDoc_comment_with_an_override_tag_because_its_name_is_dynamic : .this_member_cannot_have_an_override_modifier_because_its_name_is_dynamic)
            }
            return .hasInvalidOverride
        }
        if baseWithThis.exists && (memberHasOverrideModifier || compilerOptions.noImplicitOverride.isTrue) {
            let thisType = memberIsStatic ? staticType : typeWithThis
            let baseType = memberIsStatic ? baseStaticType : baseWithThis
            let prop = getPropertyOfType(thisType, member.name)
            let baseProp = getPropertyOfType(baseType, member.name)
            if prop.exists && baseProp.isNone && memberHasOverrideModifier {
                if errorNode.exists {
                    let suggestion = getSuggestedSymbolForNonexistentClassMember(symbolName(member), baseType)
                    if suggestion.exists {
                        error(errorNode, isJs ? .this_member_cannot_have_a_JSDoc_comment_with_an_override_tag_because_it_is_not_declared_in_the_base_class_0_Did_you_mean_1 : .this_member_cannot_have_an_override_modifier_because_it_is_not_declared_in_the_base_class_0_Did_you_mean_1, [.string(typeToString(baseWithThis)), .string(symbolToString(suggestion))])
                    } else {
                        error(errorNode, isJs ? .this_member_cannot_have_a_JSDoc_comment_with_an_override_tag_because_it_is_not_declared_in_the_base_class_0 : .this_member_cannot_have_an_override_modifier_because_it_is_not_declared_in_the_base_class_0, [.string(typeToString(baseWithThis))])
                    }
                }
                return .hasInvalidOverride
            }
            if prop.exists && baseProp.exists && !baseProp.declarationList.isEmpty && compilerOptions.noImplicitOverride.isTrue && !node.flags.has(.ambient) {
                let baseHasAbstract = baseProp.declarationList.some(hasAbstractModifier)
                if memberHasOverrideModifier {
                    return .none
                }
                if !baseHasAbstract {
                    if errorNode.exists {
                        let message: Message! = memberIsParameterProperty ? (isJs ? .this_parameter_property_must_have_a_JSDoc_comment_with_an_override_tag_because_it_overrides_a_member_in_the_base_class_0 : .this_parameter_property_must_have_an_override_modifier_because_it_overrides_a_member_in_base_class_0) : isJs ? .this_member_must_have_a_JSDoc_comment_with_an_override_tag_because_it_overrides_a_member_in_the_base_class_0 : .this_member_must_have_an_override_modifier_because_it_overrides_a_member_in_the_base_class_0
                        error(errorNode, message, [.string(typeToString(baseWithThis))])
                    }
                    return .needsOverride
                }
                if memberHasAbstractModifier {
                    if errorNode.exists {
                        error(errorNode, .this_member_must_have_an_override_modifier_because_it_overrides_an_abstract_method_that_is_declared_in_the_base_class_0, [.string(typeToString(baseWithThis))])
                    }
                    return .needsOverride
                }
            }
        } else if memberHasOverrideModifier {
            if errorNode.exists {
                error(errorNode, isJs ? .this_member_cannot_have_a_JSDoc_comment_with_an_override_tag_because_its_containing_class_0_does_not_extend_another_class : .this_member_cannot_have_an_override_modifier_because_its_containing_class_0_does_not_extend_another_class, [.string(typeToString(t))])
            }
            return .hasInvalidOverride
        }
        return .none
    }

    func getSuggestedSymbolForNonexistentClassMember(_ name: Text, _ baseType: Type) -> Symbol {
        return getSpellingSuggestionForName(name, getPropertiesOfType(baseType), .classMember)
    }

    func checkIndexConstraints(_ t: Type, _ symbol: Symbol, _ isStaticIndex: Bool) {
        let indexInfos = getIndexInfosOfType(t)
        if indexInfos.isEmpty {
            return
        }
        for prop in getPropertiesOfObjectType(t) {
            if !(isStaticIndex && prop.flags.has(.prototype)) {
                checkIndexConstraintForProperty(t, prop, getLiteralTypeFromProperty(prop, .stringOrNumberLiteralOrUnique, true), getNonMissingTypeOfSymbol(prop))
            }
        }
        let typeDeclaration = symbol.valueDeclaration
        if typeDeclaration.exists && typeDeclaration.isClassLike {
            for member in typeDeclaration.members.nodes {
                // Only process instance properties against instance index signatures and static properties against static index signatures
                if isStatic(member) == isStaticIndex && !hasBindableName(member) {
                    let symbol = getSymbolOfDeclaration(member)
                    checkIndexConstraintForProperty(t, symbol, getTypeOfExpression(member.name.expression), getNonMissingTypeOfSymbol(symbol))
                }
            }
        }
        if indexInfos.count > 1 {
            for info in indexInfos {
                checkIndexConstraintForIndexSignature(t, info)
            }
        }
    }

    func checkIndexConstraintForProperty(_ t: Type, _ prop: Symbol, _ propNameType: Type, _ propType: Type) {
        let declaration = prop.valueDeclaration
        let name = getNameOfDeclaration(declaration)
        if name.exists && name.kind == .privateIdentifier {
            return
        }
        let indexInfos = getApplicableIndexInfos(t, propNameType)
        if indexInfos.isEmpty {
            return
        }
        var interfaceDeclaration: Node = .none
        if t.objectFlags.has(.interface) {
            interfaceDeclaration = getDeclarationOfKind(t.symbol, .interfaceDeclaration)
        }
        var propDeclaration: Node = .none
        if declaration.exists && declaration.kind == .binaryExpression || name.exists && name.kind == .computedPropertyName {
            propDeclaration = declaration
        }
        var localPropDeclaration: Node = .none
        if getParentOfSymbol(prop) == t.symbol {
            localPropDeclaration = declaration
        }
        for info in indexInfos {
            var localIndexDeclaration: Node = .none
            if info.declaration.exists && getParentOfSymbol(getSymbolOfDeclaration(info.declaration)) == t.symbol {
                localIndexDeclaration = info.declaration
            }
            // We check only when (a) the property is declared in the containing type, or (b) the applicable index signature is declared
            // in the containing type, or (c) the containing type is an interface and no base interface contains both the property and
            // the index signature (i.e. property and index signature are declared in separate inherited interfaces).
            var errorNode = localPropDeclaration.or(localIndexDeclaration)
            if errorNode.isNone && interfaceDeclaration.exists && !getBaseTypes(t).some({ base in getPropertyOfObjectType(base, prop.name).exists && getIndexTypeOfType(base, info.keyType).exists }) {
                errorNode = interfaceDeclaration
            }
            if errorNode.exists && !isTypeAssignableTo(propType, info.valueType) {
                let diagnostic: Diagnostic! = newDiagnosticForNode(errorNode, .property_0_of_type_1_is_not_assignable_to_2_index_type_3, [.string(symbolToString(prop)), .string(typeToString(propType)), .string(typeToString(info.keyType)), .string(typeToString(info.valueType))])
                if propDeclaration.exists && errorNode != propDeclaration {
                    diagnostic.addRelatedInfo(newDiagnosticForNode(propDeclaration, .x_0_is_declared_here, [.string(symbolToString(prop))]))
                }
                addDiagnostic(diagnostic)
            }
        }
    }

    func checkIndexConstraintForIndexSignature(_ t: Type, _ checkInfo: IndexInfo) {
        let declaration = checkInfo.declaration
        let indexInfos = getApplicableIndexInfos(t, checkInfo.keyType)
        if indexInfos.isEmpty {
            return
        }
        var interfaceDeclaration: Node = .none
        if t.objectFlags.has(.interface) {
            interfaceDeclaration = getDeclarationOfKind(t.symbol, .interfaceDeclaration)
        }
        var localCheckDeclaration: Node = .none
        if declaration.exists && getParentOfSymbol(getSymbolOfDeclaration(declaration)) == t.symbol {
            localCheckDeclaration = declaration
        }
        for info in indexInfos {
            if info == checkInfo {
                continue
            }
            var localIndexDeclaration: Node = .none
            if info.declaration.exists && getParentOfSymbol(getSymbolOfDeclaration(info.declaration)) == t.symbol {
                localIndexDeclaration = info.declaration
            }
            // We check only when (a) the check index signature is declared in the containing type, or (b) the applicable index
            // signature is declared in the containing type, or (c) the containing type is an interface and no base interface contains
            // both index signatures (i.e. the index signatures are declared in separate inherited interfaces).
            var errorNode = localCheckDeclaration.or(localIndexDeclaration)
            if errorNode.isNone && interfaceDeclaration.exists && !getBaseTypes(t).some({ base in getIndexInfoOfType(base, checkInfo.keyType).exists && getIndexTypeOfType(base, info.keyType).exists }) {
                errorNode = interfaceDeclaration
            }
            if errorNode.exists && !isTypeAssignableTo(checkInfo.valueType, info.valueType) {
                error(errorNode, .x_0_index_type_1_is_not_assignable_to_2_index_type_3, [.string(typeToString(checkInfo.keyType)), .string(typeToString(checkInfo.valueType)), .string(typeToString(info.keyType)), .string(typeToString(info.valueType))])
            }
        }
    }

    func checkClassOrInterfaceForDuplicateIndexSignatures(_ node: Node) {
        // Only check the type once
        if case let links = declaredTypeLinks.get(getSymbolOfDeclaration(node)), !links.indexSignaturesChecked {
            links.indexSignaturesChecked = true
            checkTypeForDuplicateIndexSignatures(node)
        }
    }

    func checkTypeForDuplicateIndexSignatures(_ node: Node) {
        // TypeScript 1.0 spec (April 2014)
        // 3.7.4: An object type can contain at most one string index signature and one numeric index signature.
        // 8.5: A class declaration can have at most one string index member declaration and one numeric index member declaration
        let indexSymbol = getIndexSymbol(getSymbolOfDeclaration(node))
        if indexSymbol.isNone || indexSymbol.declarationList.count <= 1 {
            return
        }
        let indexSignatureMap = Map<Type, Slice<Node>>.make()
        for declaration in indexSymbol.declarationList {
            if declaration.kind == .indexSignature {
                let parameters = declaration.parameters.nodes
                if parameters.count == 1 && parameters[0].type.exists {
                    for t in getTypeFromTypeNode(parameters[0].type).distributed {
                        indexSignatureMap[t].append(declaration)
                    }
                }
            }
            // Do nothing for late-bound index signatures: allow these to duplicate one another and explicit indexes
        }
        for (t, declarations) in indexSignatureMap {
            if declarations.count > 1 {
                for declaration in declarations {
                    error(declaration, .duplicate_index_signature_for_type_0, [.string(typeToString(t))])
                }
            }
        }
    }

    func checkPropertyInitialization(_ node: Node) {
        if !strictNullChecks || !strictPropertyInitialization || node.flags.has(.ambient) {
            return
        }
        let constructor = findConstructorDeclaration(node)
        for member in node.members.nodes {
            if member.modifierFlags.has(.ambient) {
                continue
            }
            if !isStatic(member) && isPropertyWithoutInitializer(member) {
                let propName = member.name
                if propName.kind == .identifier || propName.kind == .privateIdentifier || propName.kind == .computedPropertyName {
                    let t = getTypeOfSymbol(getSymbolOfDeclaration(member))
                    if !(t.flags.has(.anyOrUnknown) || containsUndefinedType(t)) {
                        if constructor.isNone || !isPropertyInitializedInConstructor(propName, t, constructor) {
                            error(member.name, .property_0_has_no_initializer_and_is_not_definitely_assigned_in_the_constructor, [.string(declarationNameToString(propName))])
                        }
                    }
                }
            }
        }
    }

    func isPropertyWithoutInitializer(_ node: Node) -> Bool {
        return node.kind == .propertyDeclaration && !hasAbstractModifier(node) && !isExclamationToken(node.postfixToken) && node.initializer.isNone
    }

    func isPropertyInitializedInStaticBlocks(_ propName: Node, _ propType: Type, _ staticBlocks: Slice<Node>, _ startPos: Int, _ endPos: Int) -> Bool {
        for staticBlock in staticBlocks {
            // static block must be within the provided range as they are evaluated in document order (unlike constructors)
            if staticBlock.pos >= startPos && staticBlock.pos <= endPos {
                let reference = factory.makePropertyAccessExpression(expression: factory.makeKeywordExpression(.thisKeyword), questionDotToken: .none, name: propName)
                reference.expression.parent = reference
                reference.parent = staticBlock
                reference.flowNodeData.flowNode = staticBlock.asClassStaticBlockDeclaration.returnFlowNode
                let flowType = getFlowTypeOfReferenceEx(reference, propType, getOptionalType(propType, false), .none, .none)
                if !containsUndefinedType(flowType) {
                    return true
                }
            }
        }
        return false
    }

    func isPropertyInitializedInConstructor(_ propName: Node, _ propType: Type, _ constructor: Node) -> Bool {
        var reference: Node = .none
        if propName.kind == .computedPropertyName {
            reference = factory.makeElementAccessExpression(expression: factory.makeKeywordExpression(.thisKeyword), questionDotToken: .none, argumentExpression: propName.expression)
        } else {
            reference = factory.makePropertyAccessExpression(expression: factory.makeKeywordExpression(.thisKeyword), questionDotToken: .none, name: propName)
        }
        reference.expression.parent = reference
        reference.parent = constructor
        reference.flowNodeData.flowNode = constructor.asConstructorDeclaration.returnFlowNode
        let flowType = getFlowTypeOfReferenceEx(reference, propType, getOptionalType(propType, false), .none, .none)
        return !containsUndefinedType(flowType)
    }

    func checkInterfaceDeclaration(_ node: Node) {
        if !checkGrammarModifiers(node) {
            checkGrammarInterfaceDeclaration(node.asInterfaceDeclaration)
        }
        if !containerAllowsBlockScopedVariable(node.parent) {
            grammarErrorOnNode(node, .x_0_declarations_can_only_be_declared_inside_a_block, [.string(Text("interface"))])
        }
        checkTypeParameters(node.typeParameters.nodes)
        checkTypeNameIsReserved(node.name, .interface_name_cannot_be_0)
        checkExportsOnMergedDeclarations(node)
        let symbol = getSymbolOfDeclaration(node)
        checkTypeParameterListsIdentical(symbol)
        // Check once per checker, but report on the first interface declaration,
        // independently of which declaration is checked first.
        if case let links = declaredTypeLinks.get(symbol), !links.interfaceChecked {
            links.interfaceChecked = true
            let firstInterfaceDeclaration = getDeclarationOfKind(symbol, .interfaceDeclaration)
            let t = getDeclaredTypeOfSymbol(symbol)
            let typeWithThis = getTypeWithThisArgument(t, .none, false)
            // run subsequent checks only if first set succeeded
            if checkInheritedPropertiesAreIdentical(t, firstInterfaceDeclaration.name) {
                for baseType in getBaseTypes(t) {
                    var message: Message! = Message.interface_0_incorrectly_extends_interface_1
                    if baseType.flags.has(.typeParameter) {
                        message = .interface_0_cannot_extend_type_parameter_1
                    }
                    checkTypeAssignableTo(typeWithThis, getTypeWithThisArgument(baseType, t.thisType, false), firstInterfaceDeclaration.name, message)
                }
                checkIndexConstraints(t, symbol, false)
            }
        }
        checkObjectTypeForDuplicateDeclarations(node, false)
        for heritageElement in getExtendsHeritageClauseElements(node) {
            if heritageElement.kind == .expressionWithTypeArguments {
                let expr = heritageElement.expression
                if !isEntityNameExpression(expr) || expr.isOptionalChain {
                    error(expr, .an_interface_can_only_extend_an_identifier_Slashqualified_name_with_optional_type_arguments)
                }
            }
            checkTypeReferenceNode(heritageElement)
        }
        checkSourceElements(node.members.nodes)
        checkClassOrInterfaceForDuplicateIndexSignatures(node)
        registerForUnusedIdentifiersCheck(node)
    }

    func checkInheritedPropertiesAreIdentical(_ t: Type, _ typeNode: Node) -> Bool {
        let baseTypes = getBaseTypes(t)
        if baseTypes.count < 2 {
            return true
        }
        let seen = Map<Text, InheritanceInfo>.make()
        for (id, p) in resolveDeclaredMembers(t).declaredMembers {
            if isNamedMember(p, id) {
                seen[p.name] = InheritanceInfo.make(prop: p, containingType: t)
            }
        }
        var identical = true
        for base in baseTypes {
            let properties = getPropertiesOfType(getTypeWithThisArgument(base, t.thisType, false))
            for prop in properties {
                let (existing, ok) = seen.lookup(prop.name)
                if !ok {
                    seen[prop.name] = InheritanceInfo.make(prop: prop, containingType: base)
                } else {
                    let isInheritedProperty = existing.containingType != t
                    if isInheritedProperty && !isPropertyIdenticalTo(existing.prop, prop) {
                        identical = false
                        let typeName1 = typeToString(existing.containingType)
                        let typeName2 = typeToString(base)
                        let errorInfo: Diagnostic! = newDiagnosticForNode(typeNode, .named_property_0_of_types_1_and_2_are_not_identical, [.string(symbolToString(prop)), .string(typeName1), .string(typeName2)])
                        addDiagnostic(newDiagnosticChain(errorInfo, .interface_0_cannot_simultaneously_extend_types_1_and_2, [.string(typeToString(t)), .string(typeName1), .string(typeName2)]))
                    }
                }
            }
        }
        return identical
    }

    func isPropertyIdenticalTo(_ sourceProp: Symbol, _ targetProp: Symbol) -> Bool {
        return compareProperties(sourceProp, targetProp, compareTypesIdentical) != .false
    }

    func checkEnumDeclaration(_ node: Node) {
        checkGrammarModifiers(node)
        checkCollisionsForDeclarationName(node, node.name)
        checkExportsOnMergedDeclarations(node)
        checkSourceElements(node.members.nodes)
        if shouldCheckErasableSyntax(node) && !node.flags.has(.ambient) {
            error(node, .this_syntax_is_not_allowed_when_erasableSyntaxOnly_is_enabled)
        }
        computeEnumMemberValues(node)
        // Spec 2014 - Section 9.3:
        // It isn't possible for one enum declaration to continue the automatic numbering sequence of another,
        // and when an enum type has multiple declarations, only one declaration is permitted to omit a value
        // for the first member.
        //
        // Only perform this check once per symbol
        let enumSymbol = getSymbolOfDeclaration(node)
        if case let links = declaredTypeLinks.get(enumSymbol), !links.enumChecked {
            links.enumChecked = true
            if enumSymbol.declarationList.count > 1 {
                let firstEnumDeclaration = getDeclarationOfKind(enumSymbol, .enumDeclaration)
                let enumIsConst = isEnumConst(firstEnumDeclaration)
                // check that const is placed\omitted on all enum declarations
                for decl in enumSymbol.declarationList {
                    if decl.kind == .enumDeclaration && isEnumConst(decl) != enumIsConst {
                        error(getNameOfDeclaration(decl), .enum_declarations_must_all_be_const_or_non_const)
                    }
                }
            }
            var seenEnumMissingInitialInitializer = false
            for declaration in enumSymbol.declarationList {
                // return true if we hit a violation of the rule, false otherwise
                if declaration.kind != .enumDeclaration {
                    continue
                }
                let members = declaration.members.nodes
                if members.isEmpty {
                    continue
                }
                let firstEnumMember = members[0]
                if firstEnumMember.initializer.isNone {
                    if seenEnumMissingInitialInitializer {
                        error(firstEnumMember.name, .in_an_enum_with_multiple_declarations_only_one_declaration_can_omit_an_initializer_for_its_first_enum_element)
                    } else {
                        seenEnumMissingInitialInitializer = true
                    }
                }
            }
        }
    }

    func checkEnumMember(_ node: Node) {
        if node.name.kind == .privateIdentifier {
            error(node, .an_enum_member_cannot_be_named_with_a_private_identifier)
        }
        if node.name.kind == .computedPropertyName {
            checkExpression(node.name.expression)
        }
        if node.initializer.exists {
            checkExpression(node.initializer)
        }
    }
}
