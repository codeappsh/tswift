extension Checker {
    func checkTypeOfExpression(_ node: Node) -> Type {
        checkExpression(node.expression)
        return typeofType
    }

    func checkNonNullAssertion(_ node: Node) -> Type {
        if node.flags.has(.optionalChain) {
            // checkNonNullChain checks the same operand expression (node.Expression()),
            // so the child is still visited on this branch.
            return checkNonNullChain(node)  //nolint:customlint // checkNonNullChain checks the operand
        }
        return getNonNullableType(checkExpression(node.expression))
    }

    func checkNonNullChain(_ node: Node) -> Type {
        let leftType = checkExpression(node.expression)
        let nonOptionalType = getOptionalExpressionType(leftType, node.expression)
        return propagateOptionalTypeMarker(getNonNullableType(nonOptionalType), node, nonOptionalType != leftType)
    }

    func checkExpressionWithTypeArguments(_ node: Node) -> Type {
        checkGrammarExpressionWithTypeArguments(node)
        checkSourceElements(node.typeArguments.nodes)
        if node.kind == .expressionWithTypeArguments {
            let parent = walkUpParenthesizedExpressions(node.parent)
            if parent.kind == .binaryExpression && parent.asBinaryExpression.operatorToken.kind == .instanceOfKeyword && isNodeDescendantOf(node, parent.asBinaryExpression.right) {
                error(node, .the_right_hand_side_of_an_instanceof_expression_must_not_be_an_instantiation_expression)
            }
        }
        var exprType: Type = .none
        if node.kind == .expressionWithTypeArguments {
            exprType = checkExpression(node.expression)
        } else {
            let exprName = node.asTypeQueryNode.exprName
            if isThisIdentifier(exprName) {
                exprType = checkThisExpression(node.asTypeQueryNode.exprName)
            } else {
                exprType = checkExpression(node.asTypeQueryNode.exprName)
            }
        }
        return getInstantiationExpressionType(exprType, node)
    }

    func getInstantiationExpressionType(_ exprType: Type, _ node: Node) -> Type {
        let typeArguments = node.typeArguments
        if exprType == silentNeverType || isErrorType(exprType) || typeArguments.isNone {
            return exprType
        }
        let key = InstantiationExpressionKey(nodeId: Int(node.raw), typeId: exprType.id)
        if case let cached = instantiationExpressionTypes[key], cached.exists {
            return cached
        }
        var hasSomeApplicableSignature = false
        var nonApplicableType: Type = .none
        func getInstantiatedSignatures(_ signatures: Slice<Signature>) -> Slice<Signature> {
            let applicableSignatures = signatures.filtered({ sig in !sig.typeParameters.isEmpty && hasCorrectTypeArgumentArity(sig, typeArguments.nodes) })
            return applicableSignatures.sameMapped({ (sig: Signature) -> Signature in
                let typeArgumentTypes = checkTypeArguments(sig, typeArguments.nodes, true, nil)
                if typeArgumentTypes.exists {
                    return getSignatureInstantiation(sig, typeArgumentTypes, sig.declaration.isInJavaScriptFile, .none)
                }
                return sig
            })
        }
        func getInstantiatedType(_ t: Type) -> Type {
            var hasSignatures = false
            var hasApplicableSignature = false
            func getInstantiatedTypePart(_ t: Type) -> Type {
                if t.flags.has(.object) {
                    let resolved = resolveStructuredTypeMembers(t)
                    let callSignatures = getInstantiatedSignatures(resolved.callSignatures)
                    let constructSignatures = getInstantiatedSignatures(resolved.constructSignatures)
                    hasSignatures = hasSignatures || !resolved.callSignatures.isEmpty || !resolved.constructSignatures.isEmpty
                    hasApplicableSignature = hasApplicableSignature || !callSignatures.isEmpty || !constructSignatures.isEmpty
                    if !same(callSignatures, resolved.callSignatures) || !same(constructSignatures, resolved.constructSignatures) {
                        let symbol = newSymbol(.none, SymbolName.instantiationExpression)
                        assert(t.symbol.exists)
                        symbol.declarationList = t.symbol.declarationList
                        let result = newObjectType(.anonymous | .instantiationExpressionType, symbol)
                        setStructuredTypeMembers(result, members(of: resolved), callSignatures, constructSignatures, resolved.indexInfos)
                        result.node = node
                        return result
                    }
                } else if t.flags.has(.instantiableNonPrimitive) {
                    let constraint = getBaseConstraintOfType(t)
                    if constraint.exists {
                        let instantiated = getInstantiatedTypePart(constraint)
                        if instantiated != constraint {
                            return instantiated
                        }
                    }
                } else if t.flags.has(.union) {
                    return mapType(t, getInstantiatedType)
                } else if t.flags.has(.intersection) {
                    return getIntersectionType(t.types.sameMapped(getInstantiatedTypePart))
                }
                return t
            }
            let result = getInstantiatedTypePart(t)
            hasSomeApplicableSignature = hasSomeApplicableSignature || hasApplicableSignature
            if hasSignatures && !hasApplicableSignature {
                if nonApplicableType.isNone {
                    nonApplicableType = t
                }
            }
            return result
        }
        let result = getInstantiatedType(exprType)
        instantiationExpressionTypes[key] = result
        var errorType: Type = .none
        if hasSomeApplicableSignature {
            errorType = nonApplicableType
        } else {
            errorType = exprType
        }
        if errorType.exists {
            let sourceFile = node.sourceFile
            let loc = TextRange(skipTrivia(sourceFile.source, typeArguments.pos), typeArguments.end)
            addDiagnostic(newDiagnostic(sourceFile, loc, .type_0_has_no_signatures_for_which_the_type_argument_list_is_applicable, [.string(typeToString(errorType))]))
        }
        return result
    }

    func checkSatisfiesExpression(_ node: Node) -> Type {
        let typeNode = node.type
        checkSourceElement(typeNode)
        let exprType = checkExpression(node.expression)
        let targetType = getTypeFromTypeNode(typeNode)
        if isErrorType(targetType) {
            return targetType
        }
        checkTypeAssignableToAndOptionallyElaborate(exprType, targetType, node, node.expression, .type_0_does_not_satisfy_the_expected_type_1, nil)
        return exprType
    }

    func checkMetaProperty(_ node: Node) -> Type {
        checkGrammarMetaProperty(node.asMetaProperty)
        switch node.asMetaProperty.keywordToken {
        case .newKeyword:
            return checkNewTargetMetaProperty(node)
        case .importKeyword:
            if isImportPhaseMetaProperty(node) {
                if node.parent.kind == .callExpression {
                    assert(node.parent.expression != node)
                }
                return errorType
            }
            return checkImportMetaProperty(node)
        default:
            break
        }
        fatalError("Unhandled case in checkMetaProperty")
    }

    func checkNewTargetMetaProperty(_ node: Node) -> Type {
        let container = getNewTargetContainer(node)
        if container.isNone {
            error(node, .meta_property_0_is_only_allowed_in_the_body_of_a_function_declaration_function_expression_or_constructor, [.string(Text("new.target"))])
            return errorType
        }
        if container.kind == .constructor {
            let symbol = getSymbolOfDeclaration(container.parent)
            return getTypeOfSymbol(symbol)
        }
        let symbol = getSymbolOfDeclaration(container)
        return getTypeOfSymbol(symbol)
    }

    func checkImportMetaProperty(_ node: Node) -> Type {
        if ModuleKind.node16 <= moduleKind && moduleKind <= .nodeNext {
            let sourceFileMetaData = program.getSourceFileMetaData(node.sourceFile)
            if sourceFileMetaData.impliedNodeFormat != .esNext {
                error(node, .the_import_meta_meta_property_is_not_allowed_in_files_which_will_build_into_CommonJS_output)
            }
        } else if moduleKind < .es2020 && moduleKind != .system {
            error(node, .the_import_meta_meta_property_is_only_allowed_when_the_module_option_is_es2020_es2022_esnext_system_node16_node18_node20_or_nodenext)
        }
        let file = node.sourceFile
        assert(file.flags.has(.possiblyContainsImportMeta))
        if node.name.text == "meta" {
            return getGlobalImportMetaType()
        }
        return errorType
    }

    func checkMetaPropertyKeyword(_ node: Node) -> Type {
        // !!! This is effectively a helper for GetSymbolAtLocation and GetTypeAtLocation
        return errorType
    }

    func checkDeleteExpression(_ node: Node) -> Type {
        checkExpression(node.expression)
        let expr = node.expression.skippingParentheses
        if !isAccessExpression(expr) {
            error(expr, .the_operand_of_a_delete_operator_must_be_a_property_reference)
            return booleanType
        }
        if expr.kind == .propertyAccessExpression && expr.name.kind == .privateIdentifier {
            error(expr, .the_operand_of_a_delete_operator_cannot_be_a_private_identifier)
        }
        let symbol = getExportSymbolOfValueSymbolIfExported(getResolvedSymbolOrNil(expr))
        if symbol.exists {
            if isReadonlySymbol(symbol) {
                error(expr, .the_operand_of_a_delete_operator_cannot_be_a_read_only_property)
            } else {
                checkDeleteExpressionMustBeOptional(expr, symbol)
            }
        }
        return booleanType
    }

    func checkDeleteExpressionMustBeOptional(_ expr: Node, _ symbol: Symbol) {
        let t = getTypeOfSymbol(symbol)
        if strictNullChecks && !t.flags.has(.anyOrUnknown | .never) {
            var isOptional: Bool = false
            if exactOptionalPropertyTypes {
                isOptional = symbol.flags.has(.optional)
            } else {
                isOptional = hasTypeFacts(t, .isUndefined)
            }
            if !isOptional {
                error(expr, .the_operand_of_a_delete_operator_must_be_optional)
            }
        }
    }

    func checkVoidExpression(_ node: Node) -> Type {
        checkNodeDeferred(node)
        return undefinedWideningType
    }

    func checkAwaitExpression(_ node: Node) -> Type {
        checkGrammarAwaitOrAwaitUsing(node)
        let operandType = checkExpression(node.expression)
        let awaitedType = checkAwaitedType(operandType, true, node, .type_of_await_operand_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member)
        if awaitedType == operandType && !isErrorType(awaitedType) && !operandType.flags.has(.anyOrUnknown) {
            addErrorOrSuggestion(false, createDiagnosticForNode(node, .x_await_has_no_effect_on_the_type_of_this_expression))
        }
        return awaitedType
    }

    func checkPrefixUnaryExpression(_ node: Node) -> Type {
        let expr = node.asPrefixUnaryExpression
        let operandType = checkExpression(expr.operand)
        if operandType == silentNeverType {
            return silentNeverType
        }
        switch expr.operand.kind {
        case .numericLiteral:
            switch expr.operatorKind {
            case .minusToken:
                return getFreshTypeOfLiteralType(getNumberLiteralType(-Double(javaScript: expr.operand.text)))
            case .plusToken:
                return getFreshTypeOfLiteralType(getNumberLiteralType(+Double(javaScript: expr.operand.text)))
            default:
                break
            }
        case .bigIntLiteral:
            if expr.operatorKind == .minusToken {
                return getFreshTypeOfLiteralType(getBigIntLiteralType(BigIntText(literal: expr.operand.text, isNegative: true)))
            }
        default:
            break
        }
        switch expr.operatorKind {
        case .plusToken, .minusToken, .tildeToken:
            checkNonNullType(operandType, expr.operand)
            if maybeTypeOfKindConsideringBaseConstraint(operandType, .esSymbolLike) {
                error(expr.operand, .the_0_operator_cannot_be_applied_to_type_symbol, [.string(Text(expr.operatorKind.text))])
            }
            if expr.operatorKind == .plusToken {
                if maybeTypeOfKindConsideringBaseConstraint(operandType, .bigIntLike) {
                    error(expr.operand, .operator_0_cannot_be_applied_to_type_1, [.string(Text(expr.operatorKind.text)), .string(typeToString(getBaseTypeOfLiteralType(operandType)))])
                }
                return numberType
            }
            return getUnaryResultType(operandType)
        case .exclamationToken:
            checkTruthinessOfType(operandType, expr.operand)
            let facts = getTypeFacts(operandType, .truthy | .falsy)
            if facts == .truthy {
                return falseType
            } else if facts == .falsy {
                return trueType
            } else {
                return booleanType
            }
        case .plusPlusToken, .minusMinusToken:
            let ok = checkArithmeticOperandType(expr.operand, checkNonNullType(operandType, expr.operand), .an_arithmetic_operand_must_be_of_type_any_number_bigint_or_an_enum_type, false)
            if ok {
                // run check only if former checks succeeded to avoid reporting cascading errors
                checkReferenceExpression(expr.operand, .the_operand_of_an_increment_or_decrement_operator_must_be_a_variable_or_a_property_access, .the_operand_of_an_increment_or_decrement_operator_may_not_be_an_optional_property_access)
            }
            return getUnaryResultType(operandType)
        default:
            break
        }
        return errorType
    }

    func checkPostfixUnaryExpression(_ node: Node) -> Type {
        let expr = node.asPostfixUnaryExpression
        let operandType = checkExpression(expr.operand)
        if operandType == silentNeverType {
            return silentNeverType
        }
        let ok = checkArithmeticOperandType(expr.operand, checkNonNullType(operandType, expr.operand), .an_arithmetic_operand_must_be_of_type_any_number_bigint_or_an_enum_type, false)
        if ok {
            // run check only if former checks succeeded to avoid reporting cascading errors
            checkReferenceExpression(expr.operand, .the_operand_of_an_increment_or_decrement_operator_must_be_a_variable_or_a_property_access, .the_operand_of_an_increment_or_decrement_operator_may_not_be_an_optional_property_access)
        }
        return getUnaryResultType(operandType)
    }

    func getUnaryResultType(_ operandType: Type) -> Type {
        if maybeTypeOfKind(operandType, .bigIntLike) {
            if isTypeAssignableToKind(operandType, .anyOrUnknown) || maybeTypeOfKind(operandType, .numberLike) {
                return numberOrBigIntType
            }
            return bigintType
        }
        // If it's not a bigint type, implicit coercion will result in a number
        return numberType
    }

    func checkConditionalExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        let cond = node.asConditionalExpression
        let t = checkTruthinessExpression(cond.condition, checkMode)
        checkTestingKnownTruthyCallableOrAwaitableOrEnumMemberType(cond.condition, t, cond.whenTrue)
        let type1 = checkExpressionEx(cond.whenTrue, checkMode)
        let type2 = checkExpressionEx(cond.whenFalse, checkMode)
        return getUnionTypeEx(.of(type1, type2), .subtype, .none, .none)
    }

    @discardableResult
    func checkTruthinessExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        return checkTruthinessOfType(checkExpressionEx(node, checkMode), node)
    }

    func checkSpreadExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        let arrayOrIterableType = checkExpressionEx(node.expression, checkMode)
        return checkIteratedTypeOrElementType(.spread, arrayOrIterableType, undefinedType, node.expression)
    }

    func checkYieldExpression(_ node: Node) -> Type {
        checkGrammarYieldExpression(node)
        // Always check the operand so its identifiers are resolved even when the yield is
        // outside a generator, keeping diagnostics stable regardless of traversal order.
        var yieldExpressionType: Type = .none
        if node.expression.exists {
            yieldExpressionType = checkExpression(node.expression)
        } else {
            yieldExpressionType = undefinedWideningType
        }
        let fn = getContainingFunction(node)
        if fn.isNone {
            return anyType
        }
        let functionFlags = getFunctionFlags(fn)
        if !functionFlags.has(.generator) {
            // If the user's code is syntactically correct, the func should always have a star. After all, we are in a yield context.
            return anyType
        }
        let isAsync = functionFlags.has(.async)
        if node.asYieldExpression.asteriskToken.exists {
            // Async generator functions prior to ES2018 require the __await, __asyncDelegator,
            // and __asyncValues helpers
            if isAsync && languageVersion < languageFeatureMinimumTarget.asyncGenerators {
                checkExternalEmitHelpers(node, .asyncDelegatorIncludes)
            }
        }
        // There is no point in doing an assignability check if the function
        // has no explicit return type because the return type is directly computed
        // from the yield expressions.
        var returnType = getReturnTypeFromAnnotation(fn)
        if returnType.exists && returnType.flags.has(.union) {
            returnType = filterType(returnType, { t in checkGeneratorInstantiationAssignabilityToReturnType(t, functionFlags, .none) })
        }
        var iterationTypes: IterationTypes = IterationTypes()
        if returnType.exists {
            iterationTypes = getIterationTypesOfGeneratorFunctionReturnType(returnType, isAsync)
        }
        let signatureYieldType = iterationTypes.yieldType.or(anyType)
        let signatureNextType = iterationTypes.nextType.or(anyType)
        let yieldedType = getYieldedTypeOfYieldExpression(node, yieldExpressionType, signatureNextType, isAsync)
        if returnType.exists && yieldedType.exists {
            checkTypeAssignableToAndOptionallyElaborate(yieldedType, signatureYieldType, node.expression.or(node), node.expression, nil, nil)
        }
        if node.asYieldExpression.asteriskToken.exists {
            let use: IterationUse = isAsync ? .asyncYieldStar : .yieldStar
            return getIterationTypeOfIterable(use, .return, yieldExpressionType, node.expression).or(anyType)
        }
        if returnType.exists {
            return getIterationTypeOfGeneratorFunctionReturnType(.next, returnType, isAsync).or(anyType)
        }
        var t = getContextualIterationType(.next, fn)
        if t.isNone {
            t = anyType
            if noImplicitAny && !expressionResultIsUnused(node) {
                let contextualType = getContextualType(node, .none)
                if contextualType.isNone || isTypeAny(contextualType) {
                    error(node, .x_yield_expression_implicitly_results_in_an_any_type_because_its_containing_generator_lacks_a_return_type_annotation)
                }
            }
        }
        return t
    }

    func getYieldedTypeOfYieldExpression(_ node: Node, _ expressionType: Type, _ sentType: Type, _ isAsync: Bool) -> Type {
        let errorNode = node.expression.or(node)
        let isYieldStar = node.asYieldExpression.asteriskToken.exists
        // A `yield*` expression effectively yields everything that its operand yields
        var yieldedType = expressionType
        if isYieldStar {
            yieldedType = checkIteratedTypeOrElementType(isAsync ? .asyncYieldStar : .yieldStar, expressionType, sentType, errorNode)
        }
        if !isAsync {
            return yieldedType
        }
        return getAwaitedTypeEx(yieldedType, errorNode, isYieldStar ? .type_of_iterated_elements_of_a_yield_Asterisk_operand_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member : .type_of_yield_operand_in_an_async_generator_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member)
    }

    func checkSyntheticExpression(_ node: Node) -> Type {
        let t = Type(raw: node.asSyntheticExpression.type)
        if node.asSyntheticExpression.isSpread {
            return getIndexedAccessType(t, numberType)
        }
        return t
    }
}
