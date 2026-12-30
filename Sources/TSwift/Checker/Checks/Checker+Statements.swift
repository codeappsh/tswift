extension Checker {
    func checkBlock(_ node: Node) {
        // Grammar checking for SyntaxKind.Block
        if node.kind == .block {
            checkGrammarStatementInAmbientContext(node)
        }
        if isFunctionOrModuleBlock(node) {
            let saveFlowAnalysisDisabled = flowAnalysisDisabled
            checkSourceElements(node.statements.nodes)
            flowAnalysisDisabled = saveFlowAnalysisDisabled
        } else {
            checkSourceElements(node.statements.nodes)
        }
        if node.locals.count != 0 {
            registerForUnusedIdentifiersCheck(node)
        }
    }

    func checkIfStatement(_ node: Node) {
        checkGrammarStatementInAmbientContext(node)
        let t = checkTruthinessExpression(node.expression, .normal)
        let data = node.asIfStatement
        checkTestingKnownTruthyCallableOrAwaitableOrEnumMemberType(node.expression, t, data.thenStatement)
        checkSourceElement(data.thenStatement)
        if data.thenStatement.kind == .emptyStatement {
            error(data.thenStatement, .the_body_of_an_if_statement_cannot_be_the_empty_statement)
        }
        checkSourceElement(data.elseStatement)
    }

    func checkTestingKnownTruthyCallableOrAwaitableOrEnumMemberType(_ condExpr: Node, _ condType: Type, _ body: Node) {
        if !strictNullChecks {
            return
        }
        checkTestingKnownTruthyTypes(condExpr, condType, body)
    }

    func checkTestingKnownTruthyTypes(_ condExpr: Node, _ condType: Type, _ body: Node) {
        var condExpr = condExpr
        condExpr = condExpr.skippingParentheses
        checkTestingKnownTruthyType(condExpr, condType, body)
        while condExpr.kind == .binaryExpression && (condExpr.asBinaryExpression.operatorToken.kind == .barBarToken || condExpr.asBinaryExpression.operatorToken.kind == .questionQuestionToken) {
            condExpr = condExpr.asBinaryExpression.left.skippingParentheses
            checkTestingKnownTruthyType(condExpr, condType, body)
        }
    }

    func checkTestingKnownTruthyType(_ condExpr: Node, _ condType: Type, _ body: Node) {
        var location = condExpr
        if isLogicalOrCoalescingBinaryExpression(condExpr) {
            location = condExpr.asBinaryExpression.right.skippingParentheses
        }
        if isModuleExportsAccessExpression(location) {
            return
        }
        if isLogicalOrCoalescingBinaryExpression(location) {
            checkTestingKnownTruthyTypes(location, condType, body)
            return
        }
        var t = condType
        if location != condExpr {
            t = checkExpression(location)
        }
        if t.flags.has(.enumLiteral) && location.kind == .propertyAccessExpression && getResolvedSymbolOrNil(location.expression).or(unknownSymbol).flags.has(.enum) {
            // EnumLiteral type at condition with known value is always truthy or always falsy, likely an error
            error(location, .this_condition_will_always_return_0, [.string(t.value.isTruthy ? Text("true") : Text("false"))])
            return
        }
        let isPropertyExpressionCast = location.kind == .propertyAccessExpression && isTypeAssertion(location.expression)
        if !hasTypeFacts(t, .truthy) || isPropertyExpressionCast {
            return
        }
        // While it technically should be invalid for any known-truthy value
        // to be tested, we de-scope to functions and Promises unreferenced in
        // the block as a heuristic to identify the most common bugs. There
        // are too many false positives for values sourced from type
        // definitions without strictNullChecks otherwise.
        let callSignatures = getSignaturesOfType(t, .call)
        let isPromise = getAwaitedTypeOfPromise(t).exists
        if callSignatures.isEmpty && !isPromise {
            return
        }
        var testedNode: Node = .none
        if location.kind == .identifier {
            testedNode = location
        } else if location.kind == .propertyAccessExpression {
            testedNode = location.name
        }
        var testedSymbol: Symbol = .none
        if testedNode.exists {
            testedSymbol = getSymbolAtLocation(testedNode, false)
        }
        if testedSymbol.isNone && !isPromise {
            return
        }
        let isUsed = testedSymbol.exists && condExpr.parent.kind == .binaryExpression && isSymbolUsedInBinaryExpressionChain(condExpr.parent, testedSymbol) || testedSymbol.exists && body.exists && isSymbolUsedInConditionBody(condExpr, body, testedNode, testedSymbol)
        if !isUsed {
            if isPromise {
                errorAndMaybeSuggestAwait(location, true, .this_condition_will_always_return_true_since_this_0_is_always_defined, [.string(getTypeNameForErrorDisplay(t))])
            } else {
                error(location, .this_condition_will_always_return_true_since_this_function_is_always_defined_Did_you_mean_to_call_it_instead)
            }
        }
    }

    func isSymbolUsedInBinaryExpressionChain(_ node: Node, _ testedSymbol: Symbol) -> Bool {
        var node = node
        func visit(_ child: Node) -> Bool {
            if child.kind == .identifier {
                let symbol = getSymbolAtLocation(child, false)
                if symbol.exists && symbol == testedSymbol {
                    return true
                }
            }
            return child.forEachChild(visit)
        }
        while node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind == .ampersandAmpersandToken {
            let isUsed = node.asBinaryExpression.right.forEachChild(visit)
            if isUsed {
                return true
            }
            node = node.parent
        }
        return false
    }

    func isSymbolUsedInConditionBody(_ expr: Node, _ body: Node, _ testedNode: Node, _ testedSymbol: Symbol) -> Bool {
        func visit(_ childNode: Node) -> Bool {
            if childNode.kind == .identifier {
                let childSymbol = getSymbolAtLocation(childNode, false)
                if childSymbol.exists && childSymbol == testedSymbol {
                    // If the test was a simple identifier, the above check is sufficient
                    if expr.kind == .identifier || testedNode.kind == .identifier && testedNode.parent.kind == .binaryExpression {
                        return true
                    }
                    // Otherwise we need to ensure the symbol is called on the same target
                    var testedExpression = testedNode.parent
                    var childExpression = childNode.parent
                    while testedExpression.exists && childExpression.exists {
                        if testedExpression.kind == .identifier && childExpression.kind == .identifier || testedExpression.kind == .thisKeyword && childExpression.kind == .thisKeyword {
                            return getSymbolAtLocation(testedExpression, false) == getSymbolAtLocation(childExpression, false)
                        } else if testedExpression.kind == .propertyAccessExpression && childExpression.kind == .propertyAccessExpression {
                            if getSymbolAtLocation(testedExpression.name, false) != getSymbolAtLocation(childExpression.name, false) {
                                return false
                            }
                            childExpression = childExpression.expression
                            testedExpression = testedExpression.expression
                        } else if testedExpression.kind == .callExpression && childExpression.kind == .callExpression {
                            childExpression = childExpression.expression
                            testedExpression = testedExpression.expression
                        } else {
                            return false
                        }
                    }
                }
            }
            return childNode.forEachChild(visit)
        }
        return body.forEachChild(visit)
    }

    func checkDoStatement(_ node: Node) {
        checkGrammarStatementInAmbientContext(node)
        checkSourceElement(node.statement)
        checkTruthinessExpression(node.expression, .normal)
    }

    func checkWhileStatement(_ node: Node) {
        checkGrammarStatementInAmbientContext(node)
        checkTruthinessExpression(node.expression, .normal)
        checkSourceElement(node.statement)
    }

    func checkForStatement(_ node: Node) {
        if !checkGrammarStatementInAmbientContext(node) {
            if case let initial = node.initializer, initial.exists, initial.kind == .variableDeclarationList {
                checkGrammarVariableDeclarationList(initial.asVariableDeclarationList)
            }
        }
        let data = node.asForStatement
        if data.initializer.exists {
            if data.initializer.kind == .variableDeclarationList {
                checkVariableDeclarationList(data.initializer)
            } else {
                checkExpression(data.initializer)
            }
        }
        if data.condition.exists {
            checkTruthinessExpression(data.condition, .normal)
        }
        if data.incrementor.exists {
            checkExpression(data.incrementor)
        }
        checkSourceElement(data.statement)
        if node.locals.exists {
            registerForUnusedIdentifiersCheck(node)
        }
    }

    func checkForInStatement(_ node: Node) {
        let data = node.asForInOrOfStatement
        checkGrammarForInOrForOfStatement(data)
        let rightType = getNonNullableTypeIfNeeded(checkExpression(data.expression))
        // TypeScript 1.0 spec (April 2014): 5.4
        // In a 'for-in' statement of the form
        // for (let VarDecl in Expr) Statement
        //   VarDecl must be a variable declaration without a type annotation that declares a variable of type Any,
        //   and Expr must be an expression of type Any, an object type, or a type parameter type.
        if data.initializer.kind == .variableDeclarationList {
            let declarations = data.initializer.asVariableDeclarationList.declarations.nodes
            if !declarations.isEmpty && isBindingPattern(declarations[0].name) {
                error(declarations[0].name, .the_left_hand_side_of_a_for_in_statement_cannot_be_a_destructuring_pattern)
            }
            checkVariableDeclarationList(data.initializer)
        } else {
            // In a 'for-in' statement of the form
            // for (Var in Expr) Statement
            //   Var must be an expression classified as a reference of type Any or the String primitive type,
            //   and Expr must be an expression of type Any, an object type, or a type parameter type.
            let varExpr = data.initializer
            let leftType = checkExpression(varExpr)
            if varExpr.kind == .arrayLiteralExpression || varExpr.kind == .objectLiteralExpression {
                error(varExpr, .the_left_hand_side_of_a_for_in_statement_cannot_be_a_destructuring_pattern)
            } else if !isTypeAssignableTo(getIndexTypeOrString(rightType), leftType) {
                error(varExpr, .the_left_hand_side_of_a_for_in_statement_must_be_of_type_string_or_any)
            } else {
                // run check only former check succeeded to avoid cascading errors
                checkReferenceExpression(varExpr, .the_left_hand_side_of_a_for_in_statement_must_be_a_variable_or_a_property_access, .the_left_hand_side_of_a_for_in_statement_may_not_be_an_optional_property_access)
            }
        }
        // unknownType is returned i.e. if node.expression is identifier whose name cannot be resolved
        // in this case error about missing name is already reported - do not report extra one
        if rightType == neverType || !isTypeAssignableToKind(rightType, .nonPrimitive | .instantiableNonPrimitive) {
            error(data.expression, .the_right_hand_side_of_a_for_in_statement_must_be_of_type_any_an_object_type_or_a_type_parameter_but_here_has_type_0, [.string(typeToString(rightType))])
        }
        checkSourceElement(data.statement)
        if node.locals.exists {
            registerForUnusedIdentifiersCheck(node)
        }
    }

    func getIndexTypeOrString(_ t: Type) -> Type {
        let indexType = getExtractStringType(getIndexType(t))
        return indexType.flags.has(.never) ? stringType : indexType
    }

    func checkForOfStatement(_ node: Node) {
        let data = node.asForInOrOfStatement
        checkGrammarForInOrForOfStatement(data)
        let container = getContainingFunctionOrClassStaticBlock(node)
        if data.awaitModifier.exists {
            if container.exists && container.kind == .classStaticBlockDeclaration {
                grammarErrorOnNode(data.awaitModifier, .x_for_await_loops_cannot_be_used_inside_a_class_static_block)
            } else {
                let functionFlags = getFunctionFlags(container)
                if functionFlags & (.invalid | .async) == .async && languageVersion < languageFeatureMinimumTarget.forAwaitOf {
                    // for..await..of in an async function or async generator function prior to ESNext requires the __asyncValues helper
                    checkExternalEmitHelpers(node, .forAwaitOfIncludes)
                }
            }
        }  // Check the LHS and RHS
        // If the LHS is a declaration, just check it as a variable declaration, which will in turn check the RHS
        // via checkRightHandSideOfForOf.
        // If the LHS is an expression, check the LHS, as a destructuring assignment or as a reference.
        // Then check that the RHS is assignable to it.
        if data.initializer.kind == .variableDeclarationList {
            checkVariableDeclarationList(data.initializer)
        } else {
            let varExpr = data.initializer
            let iteratedType = checkRightHandSideOfForOf(node)
            // There may be a destructuring assignment on the left side
            if varExpr.kind == .arrayLiteralExpression || varExpr.kind == .objectLiteralExpression {
                // iteratedType may be undefined. In this case, we still want to check the structure of
                // varExpr, in particular making sure it's a valid LeftHandSideExpression. But we'd like
                // to short circuit the type relation checking as much as possible, so we pass the unknownType.
                checkDestructuringAssignment(varExpr, iteratedType.or(errorType), .normal, false)
            } else {
                let leftType = checkExpression(varExpr)
                checkReferenceExpression(varExpr, .the_left_hand_side_of_a_for_of_statement_must_be_a_variable_or_a_property_access, .the_left_hand_side_of_a_for_of_statement_may_not_be_an_optional_property_access)
                // iteratedType will be undefined if the rightType was missing properties/signatures
                // required to get its iteratedType (like [Symbol.iterator] or next). This may be
                // because we accessed properties from anyType, or it may have led to an error inside
                // getElementTypeOfIterable.
                if iteratedType.exists {
                    checkTypeAssignableToAndOptionallyElaborate(iteratedType, leftType, varExpr, data.expression, nil, nil)
                }
            }
        }
        checkSourceElement(data.statement)
        if node.locals.exists {
            registerForUnusedIdentifiersCheck(node)
        }
    }

    func checkBreakOrContinueStatement(_ node: Node) {
        if !checkGrammarStatementInAmbientContext(node) {
            checkGrammarBreakOrContinueStatement(node)
        }
    }

    func checkReturnStatement(_ node: Node) {
        // Always check the return expression so its identifiers are resolved even when the
        // return statement is misplaced (grammar error), keeping diagnostics stable
        // regardless of traversal order.
        let exprNode = node.expression
        var exprType = undefinedType
        if exprNode.exists {
            exprType = checkExpressionCached(exprNode)
        }
        if checkGrammarStatementInAmbientContext(node) {
            return
        }
        let container = getContainingFunctionOrClassStaticBlock(node)
        if container.exists && container.kind == .classStaticBlockDeclaration {
            grammarErrorOnFirstToken(node, .a_return_statement_cannot_be_used_inside_a_class_static_block)
            return
        }
        if container.isNone {
            grammarErrorOnFirstToken(node, .a_return_statement_can_only_be_used_within_a_function_body)
            return
        }
        let signature = getSignatureFromDeclaration(container)
        let returnType = getReturnTypeOfSignature(signature)
        let functionFlags = getFunctionFlags(container)
        if strictNullChecks || exprNode.exists || returnType.flags.has(.never) {
            if container.kind == .setAccessor {
                if exprNode.exists {
                    error(node, .setters_cannot_return_a_value)
                }
            } else if container.kind == .constructor {
                if exprNode.exists && !checkTypeAssignableToAndOptionallyElaborate(exprType, returnType, node, exprNode, nil, nil) {
                    error(node, .return_type_of_constructor_signature_must_be_assignable_to_the_instance_type_of_the_class)
                }
            } else if getReturnTypeFromAnnotation(container).exists {
                let unwrappedReturnType = unwrapReturnType(returnType, functionFlags).or(returnType)
                checkReturnExpression(container, unwrappedReturnType, node, node.expression, exprType, false)
            }
        } else if !(container.kind == .constructor) && compilerOptions.noImplicitReturns.isTrue && !isUnwrappedReturnTypeUndefinedVoidOrAny(container, returnType) {
            // The function has a return type, but the return statement doesn't have an expression.
            error(node, .not_all_code_paths_return_a_value)
        }
    }

    // When checking an arrow expression such as `(x) => exp`, then `node` is the expression `exp`.
    // Otherwise, `node` is a return statement.
    func checkReturnExpression(_ container: Node, _ unwrappedReturnType: Type, _ node: Node, _ expr: Node, _ exprType: Type, _ inConditionalExpression: Bool) {
        var unwrappedExprType = exprType
        let functionFlags = getFunctionFlags(container)
        if expr.exists {
            let unwrappedExpr = expr.skippingParentheses
            if unwrappedExpr.kind == .conditionalExpression {
                let whenTrue = unwrappedExpr.asConditionalExpression.whenTrue
                let whenFalse = unwrappedExpr.asConditionalExpression.whenFalse
                checkReturnExpression(container, unwrappedReturnType, node, whenTrue, checkExpression(whenTrue), true)
                checkReturnExpression(container, unwrappedReturnType, node, whenFalse, checkExpression(whenFalse), true)
                return
            }
        }
        let inReturnStatement = node.kind == .returnStatement
        if functionFlags.has(.async) {
            unwrappedExprType = checkAwaitedType(exprType, false, node, .the_return_type_of_an_async_function_must_either_be_a_valid_promise_or_must_not_contain_a_callable_then_member)
        }
        var effectiveExpr = expr  // The effective expression for diagnostics purposes.
        if expr.exists {
            effectiveExpr = getEffectiveCheckNode(expr)
        }
        let errorNode = inReturnStatement && !inConditionalExpression ? node : effectiveExpr
        checkTypeAssignableToAndOptionallyElaborate(unwrappedExprType, unwrappedReturnType, errorNode, effectiveExpr, nil, nil)
    }

    func checkWithStatement(_ node: Node) {
        if !checkGrammarStatementInAmbientContext(node) {
            if node.flags.has(.awaitContext) {
                grammarErrorOnFirstToken(node, .x_with_statements_are_not_allowed_in_an_async_function_block)
            }
        }
        checkExpression(node.expression)
        let sourceFile = node.sourceFile
        if !hasParseDiagnostics(sourceFile) {
            let start = skipTrivia(sourceFile.source, node.pos)
            let end = node.statement.pos
            grammarErrorAtPos(sourceFile.node, start, end - start, .the_with_statement_is_not_supported_All_symbols_in_a_with_block_will_have_type_any)
        }
    }

    func checkSwitchStatement(_ node: Node) {
        // Grammar checking
        checkGrammarStatementInAmbientContext(node)
        var firstDefaultClause: Node = .none
        var hasDuplicateDefaultClause = false
        let expressionType = checkExpression(node.expression)
        let caseBlock = node.asSwitchStatement.caseBlock
        for clause in caseBlock.asCaseBlock.clauses.nodes {
            // Grammar check for duplicate default clauses, skip if we already report duplicate default clause
            if clause.kind == .defaultClause && !hasDuplicateDefaultClause {
                if firstDefaultClause.isNone {
                    firstDefaultClause = clause
                } else {
                    grammarErrorOnNode(clause, .a_default_clause_cannot_appear_more_than_once_in_a_switch_statement)
                    hasDuplicateDefaultClause = true
                }
            }
            if clause.kind == .caseClause {
                let caseType = checkExpression(clause.expression)
                if !isTypeEqualityComparableTo(expressionType, caseType) {
                    // expressionType is not comparable to caseType, try the reversed check and report errors if it fails
                    checkTypeComparableTo(caseType, expressionType, clause.expression, nil)
                }
            }
            checkSourceElements(clause.statements.nodes)
            if compilerOptions.noFallthroughCasesInSwitch.isTrue {
                if case let flowNode = clause.fallthroughFlowNode, flowNode.exists, isReachableFlowNode(flowNode) {
                    error(clause, .fallthrough_case_in_switch)
                }
            }
        }
        if caseBlock.locals.exists {
            registerForUnusedIdentifiersCheck(caseBlock)
        }
    }

    func checkLabeledStatement(_ node: Node) {
        let labeledStatement = node.asLabeledStatement
        let labelNode = labeledStatement.label
        let labelText = labelNode.text
        if !checkGrammarStatementInAmbientContext(node) {
            var current = node.parent
            while current.exists && !current.isFunctionLike {
                if current.kind == .labeledStatement && current.label.text == labelText {
                    grammarErrorOnNode(labelNode, .duplicate_label_0, [.string(labelText)])
                    break
                }
                current = current.parent
            }
        }
        if labelNode.flags.has(.unreachable) && compilerOptions.allowUnusedLabels != .true {
            errorOrSuggestion(compilerOptions.allowUnusedLabels == .false, labelNode, .unused_label)
        }
        checkSourceElement(labeledStatement.statement)
    }

    func checkThrowStatement(_ node: Node) {
        let throwExpr = node.expression
        if !checkGrammarStatementInAmbientContext(node) {
            if throwExpr.kind == .identifier && throwExpr.text.isEmpty {
                grammarErrorAtPos(node, throwExpr.pos, 0, .line_break_not_permitted_here)
            }
        }
        checkExpression(throwExpr)
    }

    func checkTryStatement(_ node: Node) {
        checkGrammarStatementInAmbientContext(node)
        let data = node.asTryStatement
        checkBlock(data.tryBlock)
        if data.catchClause.exists {
            checkCatchClause(data.catchClause)
        }
        if data.finallyBlock.exists {
            checkBlock(data.finallyBlock)
        }
    }

    func checkCatchClause(_ node: Node) {
        let declaration = node.asCatchClause.variableDeclaration
        if declaration.exists {
            checkVariableLikeDeclaration(declaration)
            let typeNode = declaration.type
            if typeNode.exists {
                let t = getTypeFromTypeNode(typeNode)
                if t.exists && !t.flags.has(.anyOrUnknown) {
                    grammarErrorOnFirstToken(typeNode, .catch_clause_variable_type_annotation_must_be_any_or_unknown_if_specified)
                }
            } else if declaration.initializer.exists {
                grammarErrorOnFirstToken(declaration.initializer, .catch_clause_variable_cannot_have_an_initializer)
            } else {
                let blockLocals = node.asCatchClause.block.locals
                if blockLocals.exists {
                    for (caughtName, _) in node.locals {
                        if case let blockLocal = blockLocals[caughtName], blockLocal.exists, blockLocal.valueDeclaration.exists, blockLocal.flags.has(.blockScopedVariable) {
                            grammarErrorOnNode(blockLocal.valueDeclaration, .cannot_redeclare_identifier_0_in_catch_clause, [.string(caughtName)])
                        }
                    }
                }
            }
        }
        checkBlock(node.asCatchClause.block)
    }
}
