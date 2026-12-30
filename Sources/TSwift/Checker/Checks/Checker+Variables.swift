extension Checker {
    func checkVariableStatement(_ node: Node) {
        let varStatement = node.asVariableStatement
        let declarationList = varStatement.declarationList
        if !checkGrammarModifiers(node) && !checkGrammarVariableDeclarationList(declarationList.asVariableDeclarationList) {
            checkGrammarForDisallowedBlockScopedVariableStatement(varStatement)
        }
        checkVariableDeclarationList(declarationList)
    }

    func checkVariableDeclarationList(_ node: Node) {
        let blockScopeKind = node.combinedFlags & .blockScoped
        if (blockScopeKind == .using || blockScopeKind == .awaitUsing) && languageVersion < languageFeatureMinimumTarget.usingAndAwaitUsing {
            checkExternalEmitHelpers(node, .addDisposableResourceAndDisposeResources)
        }
        checkSourceElements(node.asVariableDeclarationList.declarations.nodes)
    }

    func checkVariableDeclaration(_ node: Node) {
        checkGrammarVariableDeclaration(node.asVariableDeclaration)
        checkVariableLikeDeclaration(node)
    }

    // Check variable, parameter, or property declaration
    func checkVariableLikeDeclaration(_ node: Node) {
        checkDecorators(node)
        let name = node.name
        if name.isNone {
            return  // Missing array binding elements have no name
        }
        let typeNode = node.type
        let initializer = node.initializer
        if !(node.kind == .bindingElement) {
            checkSourceElement(typeNode)
        }
        // For a computed property, just check the initializer and exit
        // Do not use hasDynamicName here, because that returns false for well known symbols.
        // We want to perform checkComputedPropertyName for all computed properties, including
        // well known symbols.
        if name.kind == .computedPropertyName {
            checkComputedPropertyName(name)
            if initializer.exists {
                checkExpressionCached(initializer)
            }
        }
        if node.kind == .bindingElement {
            let propName = node.propertyName
            if propName.exists && propName.kind == .privateIdentifier {
                grammarErrorOnNode(propName, .private_identifiers_cannot_be_used_in_destructuring_patterns)
            }
            if propName.exists && node.name.kind == .identifier && isPartOfParameterDeclaration(node) && getContainingFunction(node).body.isMissing {
                // type F = ({a: string}) => void;
                //               ^^^^^^
                // variable renaming in function type notation is confusing,
                // so we forbid it even if noUnusedLocals is not enabled
                renamedBindingElementsInTypes.append(node)
                // Still resolve the type like the end of this function does for every other declaration,
                // so implicit any errors are reported by checking instead of by whatever asks for the type later
                getTypeOfSymbol(getSymbolOfDeclaration(node))
                return
            }
            if node.parent.kind == .objectBindingPattern && hasDotDotDotToken(node) && languageVersion < languageFeatureMinimumTarget.objectSpreadRest {
                checkExternalEmitHelpers(node, .rest)
            }
            // check computed properties inside property names of binding elements
            if propName.exists && propName.kind == .computedPropertyName {
                checkComputedPropertyName(propName)
            }
            // check private/protected variable access
            let parent = node.parent.parent
            let parentCheckMode: CheckMode = hasDotDotDotToken(node) ? .restBindingElement : .normal
            let parentType = getTypeForBindingElementParent(parent, parentCheckMode)
            let propNameName = node.propertyNameOrName
            if parentType.exists && !isBindingPattern(propNameName) {
                let exprType = getLiteralTypeFromPropertyName(propNameName)
                if isTypeUsableAsPropertyName(exprType) {
                    let nameText = getPropertyNameFromType(exprType)
                    let property = getPropertyOfType(parentType, nameText)
                    if property.exists {
                        markPropertyAsReferenced(property, .none, false)
                        // A destructuring is never a write-only reference.
                        checkPropertyAccessibility(node, parent.initializer.exists && parent.initializer.kind == .superKeyword, false, parentType, property)
                    }
                }
            }
        }
        // For a binding pattern, check contained binding elements
        if isBindingPattern(name) {
            checkSourceElements(name.elements.nodes)
        }
        // For a parameter declaration with an initializer, error and exit if the containing function doesn't have a body
        if initializer.exists && isPartOfParameterDeclaration(node) && getContainingFunction(node).body.isMissing {
            error(node, .a_parameter_initializer_is_only_allowed_in_a_function_or_constructor_implementation)
            return
        }
        // For a binding pattern, validate the initializer and exit
        if isBindingPattern(name) {
            if TSwift.isInAmbientOrTypeNode(node) {
                return
            }
            let needCheckInitializer = initializer.exists && node.parent.parent.kind != .forInStatement
            let needCheckWidenedType = !name.elements.nodes.some({ n in n.name.exists })
            if needCheckInitializer || needCheckWidenedType {
                // Don't validate for-in initializer as it is already an error
                let widenedType = getWidenedTypeForVariableLikeDeclaration(node, false)
                if needCheckInitializer {
                    let initializerType = checkExpressionCached(initializer)
                    if strictNullChecks && needCheckWidenedType {
                        checkNonNullNonVoidType(initializerType, node)
                    } else {
                        checkTypeAssignableToAndOptionallyElaborate(initializerType, getWidenedTypeForVariableLikeDeclaration(node, false), node, initializer, nil, nil)
                    }
                }
                // check the binding pattern with empty elements
                if needCheckWidenedType {
                    if name.kind == .arrayBindingPattern {
                        checkIteratedTypeOrElementType(.destructuring, widenedType, undefinedType, node)
                    } else if strictNullChecks {
                        checkNonNullNonVoidType(widenedType, node)
                    }
                }
            }
            return
        }
        // For a commonjs `const x = require`, validate the alias and exit
        let symbol = getSymbolOfDeclaration(node)
        if symbol.flags.has(.alias) && isVariableDeclarationInitializedToRequire(node) {
            checkAliasSymbol(node)
            return
        }
        if name.kind == .bigIntLiteral {
            error(name, .a_bigint_literal_cannot_be_used_as_a_property_name)
        }
        let t = convertAutoToAny(getTypeOfSymbol(symbol))
        if node == symbol.valueDeclaration {
            // Node is the primary declaration of the symbol, just validate the initializer
            // Don't validate for-in initializer as it is already an error
            if initializer.exists && !(node.parent.parent.kind == .forInStatement) {
                let initializerType = checkExpressionCached(initializer)
                checkTypeAssignableToAndOptionallyElaborate(initializerType, t, node, initializer, nil, nil)
                let blockScopeKind = getCombinedNodeFlagsCached(node) & .blockScoped
                if blockScopeKind == .awaitUsing {
                    let globalAsyncDisposableType = getGlobalAsyncDisposableType()
                    let globalDisposableType = getGlobalDisposableType()
                    if globalAsyncDisposableType != emptyObjectType && globalDisposableType != emptyObjectType {
                        let optionalDisposableType = getUnionType(.of(globalAsyncDisposableType, globalDisposableType, nullType, undefinedType))
                        checkTypeAssignableTo(widenTypeForVariableLikeDeclaration(initializerType, node, false), optionalDisposableType, initializer, .the_initializer_of_an_await_using_declaration_must_be_either_an_object_with_a_Symbol_asyncDispose_or_Symbol_dispose_method_or_be_null_or_undefined)
                    }
                } else if blockScopeKind == .using {
                    let globalDisposableType = getGlobalDisposableType()
                    if globalDisposableType != emptyObjectType {
                        let optionalDisposableType = getUnionType(.of(globalDisposableType, nullType, undefinedType))
                        let widenedInitializerType = widenTypeForVariableLikeDeclaration(initializerType, node, false)
                        let diags = Out<[Diagnostic]>(.none)
                        if !checkTypeAssignableToEx(widenedInitializerType, optionalDisposableType, initializer, .the_initializer_of_a_using_declaration_must_be_either_an_object_with_a_Symbol_dispose_method_or_be_null_or_undefined, diags) {
                            let globalAsyncDisposableType = getGlobalAsyncDisposableType()
                            let optionalAsyncDisposableType = getUnionType(.of(globalAsyncDisposableType, nullType, undefinedType))
                            if globalAsyncDisposableType != emptyObjectType && isTypeAssignableTo(widenedInitializerType, optionalAsyncDisposableType) {
                                diags.value[0].addMessageChain(newDiagnosticChain(nil, .this_initializer_has_a_Symbol_asyncDispose_method_Did_you_mean_to_use_await_using))
                            }
                            addDiagnostic(diags.value[0])
                        }
                    }
                }
            }
            if symbol.declarationList.count > 1 {
                if symbol.declarationList.some({ d in d != node && isVariableLike(d) && !areDeclarationFlagsIdentical(d, node) }) {
                    error(name, .all_declarations_of_0_must_have_identical_modifiers, [.string(declarationNameToString(name))])
                }
            }
        } else {
            // Node is a secondary declaration, check that type is identical to primary declaration and check that
            // initializer is consistent with type associated with the node
            let declarationType = convertAutoToAny(getWidenedTypeForVariableLikeDeclaration(node, false))
            if !isErrorType(t) && !isErrorType(declarationType) && !isTypeIdenticalTo(t, declarationType) && !symbol.flags.has(.assignment) {
                errorNextVariableOrPropertyDeclarationMustHaveSameType(symbol.valueDeclaration, t, node, declarationType)
            }
            if initializer.exists {
                checkTypeAssignableToAndOptionallyElaborate(checkExpressionCached(initializer), declarationType, node, initializer, nil, nil)
            }
            if symbol.valueDeclaration.exists && !areDeclarationFlagsIdentical(node, symbol.valueDeclaration) {
                error(name, .all_declarations_of_0_must_have_identical_modifiers, [.string(declarationNameToString(name))])
            }
        }
        if !(node.kind == .propertyDeclaration) && !(node.kind == .propertySignature) {
            // We know we don't have a binding pattern or computed name here
            checkExportsOnMergedDeclarations(node)
            if node.kind == .variableDeclaration || node.kind == .bindingElement {
                checkVarDeclaredNamesNotShadowed(node)
            }
            checkCollisionsForDeclarationName(node, node.name)
        }
    }

    func errorNextVariableOrPropertyDeclarationMustHaveSameType(_ firstDeclaration: Node, _ firstType: Type, _ nextDeclaration: Node, _ nextType: Type) {
        let nextDeclarationName = getNameOfDeclaration(nextDeclaration)
        let message: Message! = nextDeclaration.kind == .propertyDeclaration || nextDeclaration.kind == .propertySignature ? .subsequent_property_declarations_must_have_the_same_type_Property_0_must_be_of_type_1_but_here_has_type_2 : .subsequent_variable_declarations_must_have_the_same_type_Variable_0_must_be_of_type_1_but_here_has_type_2
        let declName = declarationNameToString(nextDeclarationName)
        let err: Diagnostic! = error(nextDeclarationName, message, [.string(declName), .string(typeToString(firstType)), .string(typeToString(nextType))])
        if firstDeclaration.exists {
            err.addRelatedInfo(createDiagnosticForNode(firstDeclaration, .x_0_was_also_declared_here, [.string(declName)]))
        }
    }

    func checkVarDeclaredNamesNotShadowed(_ node: Node) {
        // - ScriptBody : StatementList
        // It is a Syntax Error if any element of the LexicallyDeclaredNames of StatementList
        // also occurs in the VarDeclaredNames of StatementList.
        // - Block : { StatementList }
        // It is a Syntax Error if any element of the LexicallyDeclaredNames of StatementList
        // also occurs in the VarDeclaredNames of StatementList.
        // Variable declarations are hoisted to the top of their function scope. They can shadow
        // block scoped declarations, which bind tighter. this will not be flagged as duplicate definition
        // by the binder as the declaration scope is different.
        // A non-initialized declaration is a no-op as the block declaration will resolve before the var
        // declaration. the problem is if the declaration has an initializer. this will act as a write to the
        // block declared value. this is fine for let, but not const.
        // Only consider declarations with initializers, uninitialized const declarations will not
        // step on a let/const variable.
        // Do not consider const and const declarations, as duplicate block-scoped declarations
        // are handled by the binder.
        // We are only looking for const declarations that step on let\const declarations from a
        // different scope. e.g.:
        //      {
        //          const x = 0; // localDeclarationSymbol obtained after name resolution will correspond to this declaration
        //          const x = 0; // symbol for this declaration will be 'symbol'
        //      }
        // skip block-scoped variables and parameters
        if getCombinedNodeFlagsCached(node).has(.blockScoped) || isPartOfParameterDeclaration(node) {
            return
        }
        // NOTE: in ES6 spec initializer is required in variable declarations where name is binding pattern
        // so we'll always treat binding elements as initialized
        let symbol = getSymbolOfDeclaration(node)
        let name = node.name
        if symbol.flags.has(.functionScopedVariable) {
            if !(name.kind == .identifier) {
                fatalError("Identifier expected")
            }
            let localDeclarationSymbol = resolveName(node, name.text, .variable, nil, false, false)
            if localDeclarationSymbol.exists && localDeclarationSymbol != symbol && localDeclarationSymbol.flags.has(.blockScopedVariable) {
                if getDeclarationNodeFlagsFromSymbol(localDeclarationSymbol).has(.blockScoped) {
                    let varDeclList = findAncestorKind(localDeclarationSymbol.valueDeclaration, .variableDeclarationList)
                    var container: Node = .none
                    if varDeclList.parent.kind == .variableStatement && varDeclList.parent.parent.exists {
                        container = varDeclList.parent.parent
                    }
                    // names of block-scoped and function scoped variables can collide only
                    // if block scoped variable is defined in the function\module\source file scope (because of variable hoisting)
                    let namesShareScope = container.exists && (container.kind == .block && container.parent.isFunctionLike || container.kind == .moduleBlock || container.kind == .moduleDeclaration || container.kind == .sourceFile)
                    // here we know that function scoped variable is "shadowed" by block scoped one
                    // a var declaration can't hoist past a lexical declaration and it results in a SyntaxError at runtime
                    if !namesShareScope {
                        let name = symbolToString(localDeclarationSymbol)
                        error(node, .cannot_initialize_outer_scoped_variable_0_in_the_same_scope_as_block_scoped_declaration_1, [.string(name), .string(name)])
                    }
                }
            }
        }
    }

    func checkDecorators(_ node: Node) {
        // skip this check for nodes that cannot have decorators. These should have already had an error reported by
        // checkGrammarModifiers.
        if !canHaveDecorators(node) || !hasDecorators(node) || !nodeCanBeDecorated(legacyDecorators, node, node.parent, node.parent.parent) {
            return
        }
        let firstDecorator = node.modifiers.nodes.find({ $0.kind == .decorator })
        if firstDecorator.isNone {
            return
        }
        if legacyDecorators {
            checkExternalEmitHelpers(firstDecorator, .decorate)
            if node.kind == .parameter {
                checkExternalEmitHelpers(firstDecorator, .param)
            }
        } else if languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators {
            checkExternalEmitHelpers(firstDecorator, .esDecorateAndRunInitializers)
            if node.kind == .classDeclaration {
                if node.name.isNone || getFirstTransformableStaticClassElement(node).exists {
                    checkExternalEmitHelpers(firstDecorator, .setFunctionName)
                }
            } else if !(node.kind == .classExpression) {
                let name = node.name
                if name.kind == .privateIdentifier && (node.kind == .methodDeclaration || isAccessor(node) || isAutoAccessorPropertyDeclaration(node)) {
                    checkExternalEmitHelpers(firstDecorator, .setFunctionName)
                }
                if name.kind == .computedPropertyName {
                    checkExternalEmitHelpers(firstDecorator, .propKey)
                }
            }
        }
        markLinkedReferences(node, .decorator, .none, .none)
        for modifier in node.modifiers.nodes {
            if modifier.kind == .decorator {
                checkDecorator(modifier)
            }
        }
    }

    func checkDecorator(_ node: Node) {
        checkGrammarDecorator(node.asDecorator)
        let signature = getResolvedSignature(node, nil, .normal)
        checkDeprecatedSignature(signature, node)
        let returnType = getReturnTypeOfSignature(signature)
        if returnType.flags.has(.any) {
            return
        }
        // if we fail to get a signature and return type here, we will have already reported a grammar error in `checkDecorators`.
        let decoratorSignature = getDecoratorCallSignature(node)
        if decoratorSignature.isNone || decoratorSignature.returnType.isNone {
            return
        }
        var headMessage: Message!
        let expectedReturnType = decoratorSignature.returnType
        switch node.parent.kind {
        case .classDeclaration, .classExpression:
            headMessage = .decorator_function_return_type_0_is_not_assignable_to_type_1
        case .propertyDeclaration:
            if !legacyDecorators {
                headMessage = .decorator_function_return_type_0_is_not_assignable_to_type_1
                break
            }
            fallthrough
        case .parameter:
            headMessage = .decorator_function_return_type_is_0_but_is_expected_to_be_void_or_any
        case .methodDeclaration, .getAccessor, .setAccessor:
            headMessage = .decorator_function_return_type_0_is_not_assignable_to_type_1
        default:
            fatalError("Unhandled case in checkDecorator")
        }
        checkTypeAssignableTo(returnType, expectedReturnType, node.expression, headMessage)
    }
}
