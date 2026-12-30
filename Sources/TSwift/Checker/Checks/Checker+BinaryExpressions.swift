extension Checker {
    func checkBinaryExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        let binary = node.asBinaryExpression
        return checkBinaryLikeExpression(binary.left, binary.operatorToken, binary.right, checkMode, node)
    }

    func checkBinaryLikeExpression(_ left: Node, _ operatorToken: Node, _ right: Node, _ checkMode: CheckMode, _ errorNode: Node) -> Type {
        let `operator` = operatorToken.kind
        if `operator` == .equalsToken && (left.kind == .objectLiteralExpression || left.kind == .arrayLiteralExpression) {
            return checkDestructuringAssignment(left, checkExpressionEx(right, checkMode), checkMode, right.kind == .thisKeyword)
        }
        var leftType = checkExpressionEx(left, checkMode)
        var rightType = checkExpressionEx(right, checkMode)
        if isLogicalOrCoalescingBinaryOperator(`operator`) {
            var parent = left.parent.parent
            while parent.kind == .parenthesizedExpression || isLogicalOrCoalescingBinaryExpression(parent) {
                parent = parent.parent
            }
            if `operator` == .ampersandAmpersandToken || parent.kind == .ifStatement {
                var body: Node = .none
                if parent.kind == .ifStatement {
                    body = parent.asIfStatement.thenStatement
                }
                checkTestingKnownTruthyCallableOrAwaitableOrEnumMemberType(left, leftType, body)
            }
            if isLogicalBinaryOperator(`operator`) {
                checkTruthinessOfType(leftType, left)
            }
        }
        switch `operator` {
        case .asteriskToken, .asteriskAsteriskToken, .asteriskEqualsToken, .asteriskAsteriskEqualsToken, .slashToken, .slashEqualsToken, .percentToken, .percentEqualsToken, .minusToken, .minusEqualsToken, .lessThanLessThanToken, .lessThanLessThanEqualsToken, .greaterThanGreaterThanToken, .greaterThanGreaterThanEqualsToken, .greaterThanGreaterThanGreaterThanToken, .greaterThanGreaterThanGreaterThanEqualsToken, .barToken, .barEqualsToken, .caretToken, .caretEqualsToken, .ampersandToken, .ampersandEqualsToken:
            if leftType == silentNeverType || rightType == silentNeverType {
                return silentNeverType
            }
            leftType = checkNonNullType(leftType, left)
            rightType = checkNonNullType(rightType, right)
            // if a user tries to apply a bitwise operator to 2 boolean operands
            // try and return them a helpful suggestion
            if leftType.flags.has(.booleanLike) && rightType.flags.has(.booleanLike) {
                let suggestedOperator = getSuggestedBooleanOperator(`operator`)
                if suggestedOperator != .unknown {
                    error(operatorToken, .the_0_operator_is_not_allowed_for_boolean_types_Consider_using_1_instead, [.string(Text(operatorToken.kind.text)), .string(Text(suggestedOperator.text))])
                    return numberType
                }
            }
            // otherwise just check each operand separately and report errors as normal
            let leftOk = checkArithmeticOperandType(left, leftType, .the_left_hand_side_of_an_arithmetic_operation_must_be_of_type_any_number_bigint_or_an_enum_type, true)
            let rightOk = checkArithmeticOperandType(right, rightType, .the_right_hand_side_of_an_arithmetic_operation_must_be_of_type_any_number_bigint_or_an_enum_type, true)
            var resultType: Type = .none
            // If both are any or unknown, allow operation; assume it will resolve to number
            if isTypeAssignableToKind(leftType, .anyOrUnknown) && isTypeAssignableToKind(rightType, .anyOrUnknown) || !maybeTypeOfKind(leftType, .bigIntLike) && !maybeTypeOfKind(rightType, .bigIntLike) {
                resultType = numberType
            } else if bothAreBigIntLike(leftType, rightType) {
                switch `operator` {
                case .greaterThanGreaterThanGreaterThanToken, .greaterThanGreaterThanGreaterThanEqualsToken:
                    reportOperatorError(leftType, `operator`, rightType, errorNode, nil)
                case .asteriskAsteriskToken, .asteriskAsteriskEqualsToken:
                    if languageVersion < .es2016 {
                        error(errorNode, .exponentiation_cannot_be_performed_on_bigint_values_unless_the_target_option_is_set_to_es2016_or_later)
                    }
                default:
                    break
                }
                resultType = bigintType
            } else {
                reportOperatorError(leftType, `operator`, rightType, errorNode, bothAreBigIntLike)
                resultType = errorType
            }
            if leftOk && rightOk {
                checkAssignmentOperator(left, `operator`, right, leftType, resultType)
                switch `operator` {
                case .lessThanLessThanToken, .lessThanLessThanEqualsToken, .greaterThanGreaterThanToken, .greaterThanGreaterThanEqualsToken, .greaterThanGreaterThanGreaterThanToken, .greaterThanGreaterThanGreaterThanEqualsToken:
                    let rhsEval = evaluate(right, right)
                    if case let (numValue, ok) = rhsEval.value.numberIfAny, ok, abs(numValue) >= 32 {
                        // Elevate from suggestion to error within an enum member
                        errorOrSuggestion(walkUpParenthesizedExpressions(right.parent.parent).kind == .enumMember, errorNode, .this_operation_can_be_simplified_This_shift_is_identical_to_0_1_2, [.string(getTextOfNode(left)), .string(Text(`operator`.text)), .number(numValue.remainder(32))])
                    }
                default:
                    break
                }
            }
            return resultType
        case .plusToken, .plusEqualsToken:
            if leftType == silentNeverType || rightType == silentNeverType {
                return silentNeverType
            }
            if !isTypeAssignableToKind(leftType, .stringLike) && !isTypeAssignableToKind(rightType, .stringLike) {
                leftType = checkNonNullType(leftType, left)
                rightType = checkNonNullType(rightType, right)
            }
            var resultType: Type = .none
            if isTypeAssignableToKindEx(leftType, .numberLike, true) && isTypeAssignableToKindEx(rightType, .numberLike, true) {
                // Operands of an enum type are treated as having the primitive type Number.
                // If both operands are of the Number primitive type, the result is of the Number primitive type.
                resultType = numberType
            } else if isTypeAssignableToKindEx(leftType, .bigIntLike, true) && isTypeAssignableToKindEx(rightType, .bigIntLike, true) {
                // If both operands are of the BigInt primitive type, the result is of the BigInt primitive type.
                resultType = bigintType
            } else if isTypeAssignableToKindEx(leftType, .stringLike, true) || isTypeAssignableToKindEx(rightType, .stringLike, true) {
                // If one or both operands are of the String primitive type, the result is of the String primitive type.
                resultType = stringType
            } else if isTypeAny(leftType) || isTypeAny(rightType) {
                // Otherwise, the result is of type Any.
                // NOTE: unknown type here denotes error type. Old compiler treated this case as any type so do we.
                if isErrorType(leftType) || isErrorType(rightType) {
                    resultType = errorType
                } else {
                    resultType = anyType
                }
            }
            // Symbols are not allowed at all in arithmetic expressions
            if resultType.exists && !checkForDisallowedESSymbolOperand(left, right, leftType, rightType, `operator`) {
                return resultType
            }
            if resultType.isNone {
                // Types that have a reasonably good chance of being a valid operand type.
                // If both types have an awaited type of one of these, we'll assume the user
                // might be missing an await without doing an exhaustive check that inserting
                // await(s) will actually be a completely valid binary expression.
                let closeEnoughKind = TypeFlags.numberLike | .bigIntLike | .stringLike | .anyOrUnknown
                reportOperatorError(leftType, `operator`, rightType, errorNode, { [self] left, right in isTypeAssignableToKind(left, closeEnoughKind) && isTypeAssignableToKind(right, closeEnoughKind) })
                return anyType
            }
            if `operator` == .plusEqualsToken {
                checkAssignmentOperator(left, `operator`, right, leftType, resultType)
            }
            return resultType
        case .lessThanToken, .greaterThanToken, .lessThanEqualsToken, .greaterThanEqualsToken:
            if checkForDisallowedESSymbolOperand(left, right, leftType, rightType, `operator`) {
                leftType = getBaseTypeOfLiteralTypeForComparison(checkNonNullType(leftType, left))
                rightType = getBaseTypeOfLiteralTypeForComparison(checkNonNullType(rightType, right))
                reportOperatorErrorUnless(leftType, `operator`, rightType, errorNode, { [self] (left: Type, right: Type) -> Bool in
                    if isTypeAny(left) || isTypeAny(right) {
                        return true
                    }
                    let leftAssignableToNumber = isTypeAssignableTo(left, numberOrBigIntType)
                    let rightAssignableToNumber = isTypeAssignableTo(right, numberOrBigIntType)
                    return leftAssignableToNumber && rightAssignableToNumber || !leftAssignableToNumber && !rightAssignableToNumber && areTypesComparable(left, right)
                })
            }
            return booleanType
        case .equalsEqualsToken, .exclamationEqualsToken, .equalsEqualsEqualsToken, .exclamationEqualsEqualsToken:
            // We suppress errors in CheckMode.TypeOnly (meaning the invocation came from getTypeOfExpression). During
            // control flow analysis it is possible for operands to temporarily have narrower types, and those narrower
            // types may cause the operands to not be comparable. We don't want such errors reported (see #46475).
            if !checkMode.has(.typeOnly) {
                if (isLiteralExpressionOfObject(left) || isLiteralExpressionOfObject(right)) && (!left.isInJavaScriptFile || (`operator` == .equalsEqualsEqualsToken || `operator` == .exclamationEqualsEqualsToken)) {
                    let eqType = `operator` == .equalsEqualsToken || `operator` == .equalsEqualsEqualsToken
                    error(errorNode, .this_condition_will_always_return_0_since_JavaScript_compares_objects_by_reference_not_value, [.string(eqType ? Text("false") : Text("true"))])
                }
                checkNaNEquality(errorNode, `operator`, left, right)
                reportOperatorErrorUnless(leftType, `operator`, rightType, errorNode, { [self] left, right in isTypeEqualityComparableTo(left, right) || isTypeEqualityComparableTo(right, left) })
            }
            return booleanType
        case .instanceOfKeyword:
            return checkInstanceOfExpression(left, right, leftType, rightType, checkMode)
        case .inKeyword:
            return checkInExpression(left, right, leftType, rightType)
        case .ampersandAmpersandToken, .ampersandAmpersandEqualsToken:
            var resultType = leftType
            if hasTypeFacts(leftType, .truthy) {
                var t = leftType
                if !strictNullChecks {
                    t = getBaseTypeOfLiteralType(rightType)
                }
                resultType = getUnionType(.of(extractDefinitelyFalsyTypes(t), rightType))
            }
            if `operator` == .ampersandAmpersandEqualsToken {
                checkAssignmentOperator(left, `operator`, right, leftType, rightType)
            }
            return resultType
        case .barBarToken, .barBarEqualsToken:
            var resultType = leftType
            if hasTypeFacts(leftType, .falsy) {
                resultType = getUnionTypeEx(.of(getNonNullableType(removeDefinitelyFalsyTypes(leftType)), rightType), .subtype, .none, .none)
            }
            if `operator` == .barBarEqualsToken {
                checkAssignmentOperator(left, `operator`, right, leftType, rightType)
            }
            return resultType
        case .questionQuestionToken, .questionQuestionEqualsToken:
            if `operator` == .questionQuestionToken {
                checkNullishCoalesceOperands(left, right)
            }
            var resultType = leftType
            if hasTypeFacts(leftType, .eqUndefinedOrNull) {
                resultType = getUnionTypeEx(.of(getNonNullableType(leftType), rightType), .subtype, .none, .none)
            }
            if `operator` == .questionQuestionEqualsToken {
                checkAssignmentOperator(left, `operator`, right, leftType, rightType)
            }
            return resultType
        case .equalsToken:
            checkAssignmentOperator(left, `operator`, right, leftType, rightType)
            return rightType
        case .commaToken:
            if !compilerOptions.allowUnreachableCode.isTrue && isSideEffectFree(left) && !isIndirectCall(left.parent) {
                let sf = left.sourceFile
                let start = skipTrivia(sf.source, left.pos)
                let isInDiag2657 = sf.file.diagnostics.some({ (d: Diagnostic!) -> Bool in
                    if d.message != .jSX_expressions_must_have_one_parent_element {
                        return false
                    }
                    return d.range.pos <= start && start < d.range.end
                })
                if !isInDiag2657 {
                    error(left, .left_side_of_comma_operator_is_unused_and_has_no_side_effects)
                }
            }
            return rightType
        default:
            break
        }
        fatalError("Unhandled case in checkBinaryLikeExpression")
    }

    @discardableResult
    func checkDestructuringAssignment(_ node: Node, _ sourceType: Type, _ checkMode: CheckMode, _ rightIsThis: Bool) -> Type {
        var sourceType = sourceType
        var target: Node = .none
        if node.kind == .shorthandPropertyAssignment {
            let initializer = node.asShorthandPropertyAssignment.objectAssignmentInitializer
            if initializer.exists {
                // In strict null checking mode, if a default value of a non-undefined type is specified, remove
                // undefined from the final type.
                if strictNullChecks && !hasTypeFacts(checkExpression(initializer), .isUndefined) {
                    sourceType = getTypeWithFacts(sourceType, .neUndefined)
                }
                checkBinaryLikeExpression(node.name, node.asShorthandPropertyAssignment.equalsToken, initializer, checkMode, .none)
            }
            target = node.name
        } else {
            target = node
        }
        if target.kind == .binaryExpression && target.asBinaryExpression.operatorToken.kind == .equalsToken {
            checkBinaryExpression(target, checkMode)
            target = target.asBinaryExpression.left
            // A default value is specified, so remove undefined from the final type.
            if strictNullChecks {
                sourceType = getTypeWithFacts(sourceType, .neUndefined)
            }
        }
        if target.kind == .objectLiteralExpression {
            return checkObjectLiteralAssignment(target, sourceType, rightIsThis)
        }
        if target.kind == .arrayLiteralExpression {
            return checkArrayLiteralAssignment(target, sourceType, checkMode)
        }
        return checkReferenceAssignment(target, sourceType, checkMode)
    }

    func checkObjectLiteralAssignment(_ node: Node, _ sourceType: Type, _ rightIsThis: Bool) -> Type {
        let properties = node.properties
        if strictNullChecks && properties.nodes.isEmpty {
            return checkNonNullType(sourceType, node)
        }
        for i in 0..<properties.nodes.count {
            checkObjectLiteralDestructuringPropertyAssignment(node, sourceType, i, properties, rightIsThis)
        }
        return sourceType
    }

    // Note: If property cannot be a SpreadAssignment, then allProperties does not need to be provided
    @discardableResult
    func checkObjectLiteralDestructuringPropertyAssignment(_ node: Node, _ objectLiteralType: Type, _ propertyIndex: Int, _ allProperties: NodeList, _ rightIsThis: Bool) -> Type {
        let properties = node.properties.nodes
        let property = properties[propertyIndex]
        if property.kind == .propertyAssignment || property.kind == .shorthandPropertyAssignment {
            let name = property.name
            if name.exists && name.kind == .privateIdentifier {
                grammarErrorOnNode(name, .private_identifiers_cannot_be_used_in_destructuring_patterns)
            }
            let exprType = getLiteralTypeFromPropertyName(name)
            if isTypeUsableAsPropertyName(exprType) {
                let text = getPropertyNameFromType(exprType)
                let prop = getPropertyOfType(objectLiteralType, text)
                if prop.exists {
                    markPropertyAsReferenced(prop, property, rightIsThis)
                    checkPropertyAccessibility(property, false, true, objectLiteralType, prop)
                }
            }
            let elementType = getIndexedAccessTypeEx(objectLiteralType, exprType, .expressionPosition | (hasDefaultValue(property) ? .allowMissing : .none), name, .none)
            let t = getFlowTypeOfDestructuring(property, elementType)
            var expr = property
            if property.kind == .propertyAssignment {
                expr = property.initializer
            }
            return checkDestructuringAssignment(expr, t, .normal, false)
        }
        if property.kind == .spreadAssignment {
            if propertyIndex < properties.count - 1 {
                error(property, .a_rest_element_must_be_last_in_a_destructuring_pattern)
                return .none
            }
            if languageVersion < languageFeatureMinimumTarget.objectSpreadRest {
                checkExternalEmitHelpers(property, .rest)
            }
            var nonRestNames: Slice<Node> = .none
            if allProperties.exists {
                for otherProperty in allProperties.nodes {
                    if !(otherProperty.kind == .spreadAssignment) {
                        nonRestNames.append(otherProperty.name)
                    }
                }
            }
            let t = getRestType(objectLiteralType, nonRestNames, objectLiteralType.symbol)
            checkGrammarForDisallowedTrailingComma(allProperties, .a_rest_parameter_or_binding_pattern_may_not_have_a_trailing_comma)
            return checkDestructuringAssignment(property.expression, t, .normal, false)
        }
        error(property, .property_assignment_expected)
        return .none
    }

    func checkArrayLiteralAssignment(_ node: Node, _ sourceType: Type, _ checkMode: CheckMode) -> Type {
        let elements = node.elements.nodes
        // This elementType will be used if the specific property corresponding to this index is not
        // present (aka the tuple element property). This call also checks that the parentType is in
        // fact an iterable or array (depending on target language).
        let possiblyOutOfBoundsType = checkIteratedTypeOrElementType(.destructuring | .possiblyOutOfBounds, sourceType, undefinedType, node).or(errorType)
        var inBoundsType = compilerOptions.noUncheckedIndexedAccess == .true ? .none : possiblyOutOfBoundsType
        for i in 0..<elements.count {
            var t = possiblyOutOfBoundsType
            if elements[i].kind == .spreadElement {
                if inBoundsType.isNone {
                    inBoundsType = checkIteratedTypeOrElementType(.destructuring, sourceType, undefinedType, node).or(errorType)
                }
                t = inBoundsType
            }
            checkArrayLiteralDestructuringElementAssignment(node, sourceType, i, t, checkMode)
        }
        return sourceType
    }

    @discardableResult
    func checkArrayLiteralDestructuringElementAssignment(_ node: Node, _ sourceType: Type, _ elementIndex: Int, _ elementType: Type, _ checkMode: CheckMode) -> Type {
        let elements = node.elements
        let element = elements.nodes[elementIndex]
        if !(element.kind == .omittedExpression) {
            if !(element.kind == .spreadElement) {
                let indexType = getNumberLiteralType(Double(elementIndex))
                if isArrayLikeType(sourceType) {
                    // We create a synthetic expression so that getIndexedAccessType doesn't get confused
                    // when the element is a SyntaxKind.ElementAccessExpression.
                    let accessFlags: AccessFlags = AccessFlags.expressionPosition | (hasDefaultValue(element) ? .allowMissing : .none)
                    let elementType = getIndexedAccessTypeOrUndefined(sourceType, indexType, accessFlags, createSyntheticExpression(element, indexType, false, .none), .none).or(errorType)
                    var assignedType = elementType
                    if hasDefaultValue(element) {
                        assignedType = getTypeWithFacts(elementType, .neUndefined)
                    }
                    let t = getFlowTypeOfDestructuring(element, assignedType)
                    return checkDestructuringAssignment(element, t, checkMode, false)
                }
                return checkDestructuringAssignment(element, elementType, checkMode, false)
            }
            if elementIndex < elements.nodes.count - 1 {
                error(element, .a_rest_element_must_be_last_in_a_destructuring_pattern)
            } else {
                let restExpression = element.expression
                if restExpression.kind == .binaryExpression && restExpression.asBinaryExpression.operatorToken.kind == .equalsToken {
                    error(restExpression.asBinaryExpression.operatorToken, .a_rest_element_cannot_have_an_initializer)
                } else {
                    checkGrammarForDisallowedTrailingComma(elements, .a_rest_parameter_or_binding_pattern_may_not_have_a_trailing_comma)
                    var t: Type = .none
                    if everyType(sourceType, isTupleType) {
                        t = mapType(sourceType, { t in sliceTupleType(t, elementIndex, 0) })
                    } else {
                        t = createArrayType(elementType)
                    }
                    return checkDestructuringAssignment(restExpression, t, checkMode, false)
                }
            }
        }
        return .none
    }

    func checkReferenceAssignment(_ target: Node, _ sourceType: Type, _ checkMode: CheckMode) -> Type {
        let targetType = checkExpressionEx(target, checkMode)
        let message: Message! = target.parent.kind == .spreadAssignment ? .the_target_of_an_object_rest_assignment_must_be_a_variable_or_a_property_access : .the_left_hand_side_of_an_assignment_expression_must_be_a_variable_or_a_property_access
        let optionalMessage: Message! = target.parent.kind == .spreadAssignment ? .the_target_of_an_object_rest_assignment_may_not_be_an_optional_property_access : .the_left_hand_side_of_an_assignment_expression_may_not_be_an_optional_property_access
        if checkReferenceExpression(target, message, optionalMessage) {
            checkTypeAssignableToAndOptionallyElaborate(sourceType, targetType, target, target, nil, nil)
        }
        return sourceType
    }

    func reportOperatorError(_ leftType: Type, _ `operator`: Kind, _ rightType: Type, _ errorNode: Node, _ isRelated: ((Type, Type) -> Bool)?) {
        var wouldWorkWithAwait = false
        if isRelated != nil {
            let awaitedLeftType = getAwaitedTypeNoAlias(leftType)
            let awaitedRightType = getAwaitedTypeNoAlias(rightType)
            wouldWorkWithAwait = !(awaitedLeftType == leftType && awaitedRightType == rightType) && awaitedLeftType.exists && awaitedRightType.exists && isRelated!(awaitedLeftType, awaitedRightType)
        }
        var effectiveLeft = leftType
        var effectiveRight = rightType
        if !wouldWorkWithAwait && isRelated != nil {
            (effectiveLeft, effectiveRight) = getBaseTypesIfUnrelated(leftType, rightType, isRelated!)
        }
        let (leftStr, rightStr) = getTypeNamesForErrorDisplay(effectiveLeft, effectiveRight)
        switch `operator` {
        case .equalsEqualsEqualsToken, .equalsEqualsToken, .exclamationEqualsEqualsToken, .exclamationEqualsToken:
            errorAndMaybeSuggestAwait(errorNode, wouldWorkWithAwait, .this_comparison_appears_to_be_unintentional_because_the_types_0_and_1_have_no_overlap, [.string(leftStr), .string(rightStr)])
        default:
            errorAndMaybeSuggestAwait(errorNode, wouldWorkWithAwait, .operator_0_cannot_be_applied_to_types_1_and_2, [.string(Text(`operator`.text)), .string(leftStr), .string(rightStr)])
        }
    }

    func reportOperatorErrorUnless(_ leftType: Type, _ `operator`: Kind, _ rightType: Type, _ errorNode: Node, _ typesAreCompatible: @escaping (Type, Type) -> Bool) {
        if !typesAreCompatible(leftType, rightType) {
            reportOperatorError(leftType, `operator`, rightType, errorNode, typesAreCompatible)
        }
    }

    func getBaseTypesIfUnrelated(_ leftType: Type, _ rightType: Type, _ isRelated: (Type, Type) -> Bool) -> (Type, Type) {
        var effectiveLeft = leftType
        var effectiveRight = rightType
        let leftBase = getBaseTypeOfLiteralType(leftType)
        let rightBase = getBaseTypeOfLiteralType(rightType)
        if !isRelated(leftBase, rightBase) {
            effectiveLeft = leftBase
            effectiveRight = rightBase
        }
        return (effectiveLeft, effectiveRight)
    }

    func checkAssignmentOperator(_ left: Node, _ `operator`: Kind, _ right: Node, _ leftType: Type, _ rightType: Type) {
        var leftType = leftType
        if `operator`.isAssignmentOperator {
            // We ignore assignments of undefined to CommonJS exports when there are multiple assignment declarations
            if isDeclarationNode(left.parent) && getAssignmentDeclarationKind(left.parent) == .exportsProperty {
                if case let symbol = symbolNodeLinks.get(left).resolvedSymbol, symbol.exists, symbol.declarationList.count > 1, rightType.flags.has(.undefined) {
                    return
                }
            }
            // getters can be a subtype of setters, so to check for assignability we use the setter's type instead
            if isCompoundAssignment(`operator`) && left.kind == .propertyAccessExpression {
                leftType = checkPropertyAccessExpression(left, .normal, true)
            }
            if checkReferenceExpression(left, .the_left_hand_side_of_an_assignment_expression_must_be_a_variable_or_a_property_access, .the_left_hand_side_of_an_assignment_expression_may_not_be_an_optional_property_access) {
                var headMessage: Message!
                if exactOptionalPropertyTypes && left.kind == .propertyAccessExpression && maybeTypeOfKind(rightType, .undefined) {
                    let target = getTypeOfPropertyOfType(getTypeOfExpression(left.expression), left.name.text)
                    if isExactOptionalPropertyMismatch(rightType, target) {
                        headMessage = .type_0_is_not_assignable_to_type_1_with_exactOptionalPropertyTypes_Colon_true_Consider_adding_undefined_to_the_type_of_the_target
                    }
                }
                // to avoid cascading errors check assignability only if 'isReference' check succeeded and no errors were reported
                checkTypeAssignableToAndOptionallyElaborate(rightType, leftType, left, right, headMessage, nil)
            }
        }
    }

    func bothAreBigIntLike(_ left: Type, _ right: Type) -> Bool {
        return isTypeAssignableToKind(left, .bigIntLike) && isTypeAssignableToKind(right, .bigIntLike)
    }

    func getSuggestedBooleanOperator(_ `operator`: Kind) -> Kind {
        switch `operator` {
        case .barToken, .barEqualsToken:
            return .barBarToken
        case .caretToken, .caretEqualsToken:
            return .exclamationEqualsEqualsToken
        case .ampersandToken, .ampersandEqualsToken:
            return .ampersandAmpersandToken
        default:
            break
        }
        return .unknown
    }

    func checkArithmeticOperandType(_ operand: Node, _ t: Type, _ diagnostic: Message!, _ isAwaitValid: Bool) -> Bool {
        if !isTypeAssignableTo(t, numberOrBigIntType) {
            var awaitedType: Type = .none
            if isAwaitValid {
                awaitedType = getAwaitedTypeOfPromise(t)
            }
            errorAndMaybeSuggestAwait(operand, awaitedType.exists && isTypeAssignableTo(awaitedType, numberOrBigIntType), diagnostic)
            return false
        }
        return true
    }

    // Return true if there was no error, false if there was an error.
    func checkForDisallowedESSymbolOperand(_ left: Node, _ right: Node, _ leftType: Type, _ rightType: Type, _ `operator`: Kind) -> Bool {
        var offendingSymbolOperand: Node = .none
        if maybeTypeOfKindConsideringBaseConstraint(leftType, .esSymbolLike) {
            offendingSymbolOperand = left
        } else if maybeTypeOfKindConsideringBaseConstraint(rightType, .esSymbolLike) {
            offendingSymbolOperand = right
        }
        if offendingSymbolOperand.exists {
            error(offendingSymbolOperand, .the_0_operator_cannot_be_applied_to_type_symbol, [.string(Text(`operator`.text))])
            return false
        }
        return true
    }

    func checkNaNEquality(_ errorNode: Node, _ `operator`: Kind, _ left: Node, _ right: Node) {
        let isLeftNaN = isGlobalNaN(left.skippingParentheses)
        let isRightNaN = isGlobalNaN(right.skippingParentheses)
        if isLeftNaN || isRightNaN {
            let err: Diagnostic! = error(errorNode, .this_condition_will_always_return_0, [.string(Text((`operator` == .equalsEqualsEqualsToken || `operator` == .equalsEqualsToken ? Kind.falseKeyword : .trueKeyword).text))])
            if isLeftNaN && isRightNaN {
                return
            }
            var operatorString: Text = .none
            if `operator` == .exclamationEqualsEqualsToken || `operator` == .exclamationEqualsToken {
                operatorString = Text(Kind.exclamationToken.text)
            }
            var location = left
            if isLeftNaN {
                location = right
            }
            let expression = location.skippingParentheses
            var entityName = Text("...")
            if isEntityNameExpression(expression) {
                entityName = entityNameToString(expression)
            }
            let suggestion = operatorString + Text("Number.isNaN(") + entityName + Text(")")
            err.addRelatedInfo(createDiagnosticForNode(location, .did_you_mean_0, [.string(suggestion)]))
        }
    }

    func isGlobalNaN(_ expr: Node) -> Bool {
        if expr.kind == .identifier && expr.text == "NaN" {
            let globalNaNSymbol = getGlobalNaNSymbolOrNil()
            return globalNaNSymbol.exists && globalNaNSymbol == getResolvedSymbol(expr)
        }
        return false
    }

    func isTypeEqualityComparableTo(_ source: Type, _ target: Type) -> Bool {
        return target.flags.has(.nullable) || isTypeComparableTo(source, target)
    }

    @discardableResult
    func checkTruthinessOfType(_ t: Type, _ node: Node) -> Type {
        if t.flags.has(.void) {
            error(node, .an_expression_of_type_void_cannot_be_tested_for_truthiness)
            return t
        }
        let semantics = getSyntacticTruthySemantics(node)
        if semantics != .sometimes {
            error(node, semantics == .always ? .this_kind_of_expression_is_always_truthy : .this_kind_of_expression_is_always_falsy)
        }
        return t
    }

    func getSyntacticTruthySemantics(_ node: Node) -> PredicateSemantics {
        var node = node
        node = skipOuterExpressions(node, .all)
        switch node.kind {
        case .numericLiteral:
            // Allow `while(0)` or `while(1)`
            if node.text == "0" || node.text == "1" {
                return .sometimes
            }
            return .always
        case .arrayLiteralExpression, .arrowFunction, .bigIntLiteral, .classExpression, .functionExpression, .jsxElement, .jsxSelfClosingElement, .objectLiteralExpression, .regularExpressionLiteral:
            return .always
        case .voidExpression, .nullKeyword:
            return .never
        case .noSubstitutionTemplateLiteral, .stringLiteral:
            if !node.text.isEmpty {
                return .always
            }
            return .never
        case .conditionalExpression:
            return getSyntacticTruthySemantics(node.asConditionalExpression.whenTrue) | getSyntacticTruthySemantics(node.asConditionalExpression.whenFalse)
        case .identifier:
            if getResolvedSymbol(node) == undefinedSymbol {
                return .never
            }
        default:
            break
        }
        return .sometimes
    }

    func checkNullishCoalesceOperands(_ left: Node, _ right: Node) {
        if left.parent.parent.kind == .binaryExpression {
            let grandparentLeft = left.parent.parent.asBinaryExpression.left
            let grandparentOperatorToken = left.parent.parent.asBinaryExpression.operatorToken
            if grandparentLeft.kind == .binaryExpression && grandparentOperatorToken.kind == .barBarToken {
                grammarErrorOnNode(grandparentLeft, .x_0_and_1_operations_cannot_be_mixed_without_parentheses, [.string(Text(Kind.questionQuestionToken.text)), .string(Text(grandparentOperatorToken.kind.text))])
            }
        } else if left.kind == .binaryExpression {
            let operatorToken = left.asBinaryExpression.operatorToken
            if operatorToken.kind == .barBarToken || operatorToken.kind == .ampersandAmpersandToken {
                grammarErrorOnNode(left, .x_0_and_1_operations_cannot_be_mixed_without_parentheses, [.string(Text(operatorToken.kind.text)), .string(Text(Kind.questionQuestionToken.text))])
            }
        } else if right.kind == .binaryExpression {
            let operatorToken = right.asBinaryExpression.operatorToken
            if operatorToken.kind == .ampersandAmpersandToken {
                grammarErrorOnNode(right, .x_0_and_1_operations_cannot_be_mixed_without_parentheses, [.string(Text(Kind.questionQuestionToken.text)), .string(Text(operatorToken.kind.text))])
            }
        }
        checkNullishCoalesceOperandLeft(left)
    }

    func checkNullishCoalesceOperandLeft(_ left: Node) {
        let leftTarget = skipOuterExpressions(left, .all)
        let nullishSemantics = getSyntacticNullishnessSemantics(leftTarget)
        if nullishSemantics != .sometimes {
            if nullishSemantics == .always {
                error(leftTarget, .this_expression_is_always_nullish)
            } else {
                error(leftTarget, .right_operand_of_is_unreachable_because_the_left_operand_is_never_nullish)
            }
        }
    }

    func getSyntacticNullishnessSemantics(_ node: Node) -> PredicateSemantics {
        var node = node
        node = skipOuterExpressions(node, .all)
        switch node.kind {
        case .awaitExpression, .callExpression, .taggedTemplateExpression, .elementAccessExpression, .metaProperty, .newExpression, .propertyAccessExpression, .yieldExpression, .thisKeyword:
            return .sometimes
        case .binaryExpression:
            // List of operators that can produce null/undefined:
            // || ||= && &&= ?? ??=
            switch node.asBinaryExpression.operatorToken.kind {
            case .barBarToken, .barBarEqualsToken, .ampersandAmpersandToken, .ampersandAmpersandEqualsToken:
                return .sometimes
            // For these operator kinds, the right operand is effectively controlling
            case .commaToken, .equalsToken:
                return getSyntacticNullishnessSemantics(node.asBinaryExpression.right)
            // For nullish coalescing: result is the left operand when left is non-null,
            // or the right operand when left is null/undefined. The nullishness of the
            // result combines both paths: the left's non-null path contributes Never,
            // and when left can be null, the right's semantics are also included.
            case .questionQuestionToken, .questionQuestionEqualsToken:
                let leftSemantics = getSyntacticNullishnessSemantics(node.asBinaryExpression.left)
                // The non-null path (left is non-null): left branch taken, result has Never bit
                var result = leftSemantics & .never
                // The null path (left is null/undefined): right branch taken, result inherits right's semantics
                if leftSemantics.has(.always) {
                    result |= getSyntacticNullishnessSemantics(node.asBinaryExpression.right)
                }
                return result
            default:
                break
            }
            return .never
        case .conditionalExpression:
            return getSyntacticNullishnessSemantics(node.asConditionalExpression.whenTrue) | getSyntacticNullishnessSemantics(node.asConditionalExpression.whenFalse)
        case .nullKeyword:
            return .always
        case .identifier:
            if getResolvedSymbol(node) == undefinedSymbol {
                return .always
            }
            return .sometimes
        default:
            break
        }
        return .never
    }

    /**
     * This is a *shallow* check: An expression is side-effect-free if the
     * evaluation of the expression *itself* cannot produce side effects.
     * For example, x++ / 3 is side-effect free because the / operator
     * does not have side effects.
     * The intent is to "smell test" an expression for correctness in positions where
     * its value is discarded (e.g. the left side of the comma operator).
     */
    func isSideEffectFree(_ node: Node) -> Bool {
        var node = node
        node = node.skippingParentheses
        switch node.kind {
        case .identifier, .stringLiteral, .regularExpressionLiteral, .taggedTemplateExpression, .templateExpression, .noSubstitutionTemplateLiteral, .numericLiteral, .bigIntLiteral, .trueKeyword, .falseKeyword, .nullKeyword, .undefinedKeyword, .functionExpression, .classExpression, .arrowFunction, .arrayLiteralExpression, .objectLiteralExpression, .typeOfExpression, .nonNullExpression, .jsxSelfClosingElement, .jsxElement:
            return true
        case .conditionalExpression:
            return isSideEffectFree(node.asConditionalExpression.whenTrue) && isSideEffectFree(node.asConditionalExpression.whenFalse)
        case .binaryExpression:
            if node.asBinaryExpression.operatorToken.kind.isAssignmentOperator {
                return false
            }
            return isSideEffectFree(node.asBinaryExpression.left) && isSideEffectFree(node.asBinaryExpression.right)
        case .prefixUnaryExpression:
            // Unary operators ~, !, +, and - have no side effects.
            // The rest do.
            switch node.asPrefixUnaryExpression.operatorKind {
            case .exclamationToken, .plusToken, .minusToken, .tildeToken:
                return true
            default:
                break
            }
        default:
            break
        }
        return false
    }

    // Return true for "indirect calls", (i.e. `(0, x.f)(...)` or `(0, eval)(...)`), which prevents passing `this`.
    func isIndirectCall(_ node: Node) -> Bool {
        let left = node.asBinaryExpression.left
        let right = node.asBinaryExpression.right
        return node.parent.kind == .parenthesizedExpression && left.kind == .numericLiteral && left.text == "0" && (node.parent.parent.kind == .callExpression && node.parent.parent.expression == node.parent || node.parent.parent.kind == .taggedTemplateExpression) && (isAccessExpression(right) || right.kind == .identifier && right.text == "eval")
    }

    func checkInstanceOfExpression(_ left: Node, _ right: Node, _ leftType: Type, _ rightType: Type, _ checkMode: CheckMode) -> Type {
        if leftType == silentNeverType || rightType == silentNeverType {
            return silentNeverType
        }
        // TypeScript 1.0 spec (April 2014): 4.15.4
        // The instanceof operator requires the left operand to be of type Any, an object type, or a type parameter type,
        // and the right operand to be of type Any, a subtype of the 'Function' interface type, or have a call or construct signature.
        // The result is always of the Boolean primitive type.
        // NOTE: do not raise error if leftType is unknown as related error was already reported
        if !isTypeAny(leftType) && allTypesAssignableToKind(leftType, .primitive) {
            error(left, .the_left_hand_side_of_an_instanceof_expression_must_be_of_type_any_an_object_type_or_a_type_parameter)
        }
        let signature = getResolvedSignature(left.parent, nil, checkMode)
        if signature == resolvingSignature {
            // CheckMode.SkipGenericFunctions is enabled and this is a call to a generic function that
            // returns a function type. We defer checking and return silentNeverType.
            return silentNeverType
        }
        // If rightType has a `[Symbol.hasInstance]` method that is not `(value: unknown) => boolean`, we
        // must check the expression as if it were a call to `right[Symbol.hasInstance](left)`. The call to
        // `getResolvedSignature`, below, will check that leftType is assignable to the type of the first
        // parameter.
        let returnType = getReturnTypeOfSignature(signature)
        // We also verify that the return type of the `[Symbol.hasInstance]` method is assignable to
        // `boolean`. According to the spec, the runtime will actually perform `ToBoolean` on the result,
        // but this is more type-safe.
        checkTypeAssignableTo(returnType, booleanType, right, .an_object_s_Symbol_hasInstance_method_must_return_a_boolean_value_for_it_to_be_used_on_the_right_hand_side_of_an_instanceof_expression)
        return booleanType
    }

    func checkInExpression(_ left: Node, _ right: Node, _ leftType: Type, _ rightType: Type) -> Type {
        if leftType == silentNeverType || rightType == silentNeverType {
            return silentNeverType
        }
        if left.kind == .privateIdentifier {
            if languageVersion < languageFeatureMinimumTarget.privateNamesAndClassStaticBlocks || languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators || !compilerOptions.getUseDefineForClassFields() {
                checkExternalEmitHelpers(left, .classPrivateFieldIn)
            }
            // Unlike in 'checkPrivateIdentifierExpression' we now have access to the RHS type
            // which provides us with the opportunity to emit more detailed errors
            if symbolNodeLinks.get(left).resolvedSymbol.isNone && left.containingClass.exists {
                let isUncheckedJS = isUncheckedJSSuggestion(left, rightType.symbol, true)
                reportNonexistentProperty(left, rightType, isUncheckedJS)
            }
        } else {
            // The type of the left operand must be assignable to string, number, or symbol.
            checkTypeAssignableTo(checkNonNullType(leftType, left), stringNumberSymbolType, left, nil)
        }
        // The type of the right operand must be assignable to 'object'.
        if checkTypeAssignableTo(checkNonNullType(rightType, right), nonPrimitiveType, right, nil) {
            // The {} type is assignable to the object type, yet {} might represent a primitive type. Here we
            // detect and error on {} that results from narrowing the unknown type, as well as intersections
            // that include {} (we know that the other types in such intersections are assignable to object
            // since we already checked for that).
            if hasEmptyObjectIntersection(rightType) {
                error(right, .type_0_may_represent_a_primitive_value_which_is_not_permitted_as_the_right_operand_of_the_in_operator, [.string(typeToString(rightType))])
            }
        }
        // The result is always of the Boolean primitive type.
        return booleanType
    }

    func hasEmptyObjectIntersection(_ t: Type) -> Bool {
        return someType(t, { t in t == unknownEmptyObjectType || t.flags.has(.intersection) && isEmptyAnonymousObjectType(getBaseConstraintOrType(t)) })
    }

    func getExactOptionalUnassignableProperties(_ source: Type, _ target: Type) -> Slice<Symbol> {
        if isTupleType(source) && isTupleType(target) {
            return .none
        }
        return getPropertiesOfType(target).filtered({ targetProp in isExactOptionalPropertyMismatch(getTypeOfPropertyOfType(source, targetProp.name), getTypeOfSymbol(targetProp)) })
    }

    func isExactOptionalPropertyMismatch(_ source: Type, _ target: Type) -> Bool {
        return source.exists && target.exists && maybeTypeOfKind(source, .undefined) && containsMissingType(target)
    }

    @discardableResult
    func checkReferenceExpression(_ expr: Node, _ invalidReferenceMessage: Message!, _ invalidOptionalChainMessage: Message!) -> Bool {
        // References are combinations of identifiers, parentheses, and property accesses.
        let node = skipOuterExpressions(expr, .assertions | .parentheses)
        if node.kind != .identifier && !isAccessExpression(node) {
            error(expr, invalidReferenceMessage)
            return false
        }
        if node.flags.has(.optionalChain) {
            error(expr, invalidOptionalChainMessage)
            return false
        }
        return true
    }
}
