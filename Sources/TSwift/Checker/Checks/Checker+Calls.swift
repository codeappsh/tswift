extension Checker {
    /**
     * Resolve a signature of a given call-like expression.
     * @param node a call-like expression to try resolve a signature for
     * @param candidatesOutArray an array of signature to be filled in by the function. It is passed by signature help in the language service;
     *    the function will fill it up with appropriate candidate signatures
     * @return a signature of the call-like expression or undefined if one can't be found
     */
    func getResolvedSignature(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        let links = signatureLinks.get(node)
        // If getResolvedSignature has already been called, we will have cached the resolvedSignature.
        // However, it is possible that either candidatesOutArray was not passed in the first time,
        // or that a different candidatesOutArray was passed in. Therefore, we need to redo the work
        // to correctly fill the candidatesOutArray.
        let cached = links.resolvedSignature
        if cached.exists && cached != resolvingSignature && candidatesOutArray == nil {
            return cached
        }
        let saveResolutionStart = resolutionStart
        if cached.isNone {
            // If we haven't already done so, temporarily reset the resolution stack. This allows us to
            // handle "inverted" situations where, for example, an API client asks for the type of a symbol
            // containined in a function call argument whose contextual type depends on the symbol itself
            // through resolution of the containing function call. By resetting the resolution stack we'll
            // retry the symbol type resolution with the resolvingSignature marker in place to suppress
            // the contextual type circularity.
            resolutionStart = typeResolutions.count
        }
        links.resolvedSignature = resolvingSignature
        startCall(node, cached)
        var result = resolveSignature(node, candidatesOutArray, checkMode)
        finishCall()
        resolutionStart = saveResolutionStart
        // When CheckMode.SkipGenericFunctions is set we use resolvingSignature to indicate that call
        // resolution should be deferred.
        if result != resolvingSignature {
            // if the signature resolution originated on a node that itself depends on the contextual type
            // then it's possible that the resolved signature might not be the same as the one that would be computed in source order
            // since resolving such signature leads to resolving the potential outer signature, its arguments and thus the very same signature
            // it's possible that this inner resolution sets the resolvedSignature first.
            // In such a case we ignore the local result and reuse the correct one that was cached.
            if links.resolvedSignature != resolvingSignature {
                result = links.resolvedSignature
            }
            // If signature resolution originated in control flow type analysis (for example to compute the
            // assigned type in a flow assignment) we don't cache the result as it may be based on temporary
            // types from the control flow analysis.
            if flowLoopStack.isEmpty {
                links.resolvedSignature = result
            } else {
                links.resolvedSignature = cached
            }
        }
        return result
    }

    func resolveSignature(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        switch node.kind {
        case .callExpression:
            return resolveCallExpression(node, candidatesOutArray, checkMode)
        case .newExpression:
            return resolveNewExpression(node, candidatesOutArray, checkMode)
        case .taggedTemplateExpression:
            return resolveTaggedTemplateExpression(node, candidatesOutArray, checkMode)
        case .decorator:
            return resolveDecorator(node, candidatesOutArray, checkMode)
        case .jsxOpeningFragment, .jsxOpeningElement, .jsxSelfClosingElement:
            return resolveJsxOpeningLikeElement(node, candidatesOutArray, checkMode)
        case .binaryExpression:
            return resolveInstanceofExpression(node, candidatesOutArray, checkMode)
        default:
            break
        }
        fatalError("Unhandled case in resolveSignature")
    }

    func resolveCallExpression(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        if node.expression.kind == .superKeyword {
            let superType = checkSuperExpression(node.expression)
            if isTypeAny(superType) {
                for arg in node.arguments.nodes {
                    // Still visit arguments so they get marked for visibility, etc
                    checkExpression(arg)
                }
                return anySignature
            }
            if !isErrorType(superType) {
                // In super call, the candidate signatures are the matching arity signatures of the base constructor function instantiated
                // with the type arguments specified in the extends clause.
                let baseTypeNode = getClassExtendsHeritageElement(node.containingClass)
                if baseTypeNode.exists {
                    let baseConstructors = getInstantiatedConstructorsForTypeArguments(superType, baseTypeNode.typeArguments.nodes, baseTypeNode)
                    return resolveCall(node, baseConstructors, candidatesOutArray, checkMode, .none, nil)
                }
            }
            return resolveUntypedCall(node)
        }
        if isImportCall(node) {
            return resolveUntypedCall(node)
        }
        var callChainFlags: SignatureFlags = .none
        var funcType = checkExpression(node.expression)
        if isCallChain(node) {
            let nonOptionalType = getOptionalExpressionType(funcType, node.expression)
            if nonOptionalType == funcType {
                callChainFlags = .none
            } else if isOutermostOptionalChain(node) {
                callChainFlags = .isOuterCallChain
            } else {
                callChainFlags = .isInnerCallChain
            }
            funcType = nonOptionalType
        } else {
            callChainFlags = .none
        }
        funcType = checkNonNullTypeWithReporter(funcType, node.expression, { $0!.reportCannotInvokePossiblyNullOrUndefinedError($1, $2) })
        if funcType == silentNeverType {
            return silentNeverSignature
        }
        let apparentType = getApparentType(funcType)
        if isErrorType(apparentType) {
            // Another error has already been reported
            return resolveErrorCall(node)
        }
        // Technically, this signatures list may be incomplete. We are taking the apparent type,
        // but we are not including call signatures that may have been added to the Object or
        // Function interface, since they have none by default. This is a bit of a leap of faith
        // that the user will not add any.
        let callSignatures = getSignaturesOfType(apparentType, .call)
        let numConstructSignatures = getSignaturesOfType(apparentType, .construct).count
        // TS 1.0 Spec: 4.12
        // In an untyped function call no TypeArgs are permitted, Args can be any argument list, no contextual
        // types are provided for the argument expressions, and the result is always of type Any.
        if isUntypedFunctionCall(funcType, apparentType, callSignatures.count, numConstructSignatures) {
            // The unknownType indicates that an error already occurred (and was reported).  No
            // need to report another error in this case.
            if !isErrorType(funcType) && node.typeArguments.nodes.exists {
                error(node, .untyped_function_calls_may_not_accept_type_arguments)
            }
            return resolveUntypedCall(node)
        }
        // If FuncExpr's apparent type(section 3.8.1) is a function type, the call is a typed function call.
        // TypeScript employs overload resolution in typed function calls in order to support functions
        // with multiple call signatures.
        if callSignatures.isEmpty {
            if numConstructSignatures != 0 {
                error(node, .value_of_type_0_is_not_callable_Did_you_mean_to_include_new, [.string(typeToString(funcType))])
            } else {
                var relatedInformation: Diagnostic!
                if node.arguments.nodes.count == 1 {
                    let source = node.sourceFile.source
                    let next = Trivia.skip(source, node.expression.end, stopAfterLineBreak: true)
                    if [0x0A, 0x0D].contains(source.byte(next - 1)) {
                        relatedInformation = createDiagnosticForNode(node.expression, .are_you_missing_a_semicolon)
                    }
                }
                invocationError(node.expression, apparentType, .call, relatedInformation)
            }
            return resolveErrorCall(node)
        }
        // When a call to a generic function is an argument to an outer call to a generic function for which
        // inference is in process, we have a choice to make. If the inner call relies on inferences made from
        // its contextual type to its return type, deferring the inner call processing allows the best possible
        // contextual type to accumulate. But if the outer call relies on inferences made from the return type of
        // the inner call, the inner call should be processed early. There's no sure way to know which choice is
        // right (only a full unification algorithm can determine that), so we resort to the following heuristic:
        // If no type arguments are specified in the inner call and at least one call signature is generic and
        // returns a function type, we choose to defer processing. This narrowly permits function composition
        // operators to flow inferences through return types, but otherwise processes calls right away. We
        // use the resolvingSignature singleton to indicate that we deferred processing. This result will be
        // propagated out and eventually turned into silentNeverType (a type that is assignable to anything and
        // from which we never make inferences).
        if checkMode.has(.skipGenericFunctions) && node.typeArguments.nodes.isEmpty && callSignatures.some(isGenericFunctionReturningFunction) {
            skippedGenericFunction(node, checkMode)
            return resolvingSignature
        }
        return resolveCall(node, callSignatures, candidatesOutArray, checkMode, callChainFlags, nil)
    }

    func resolveNewExpression(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        var expressionType = checkNonNullExpression(node.expression)
        if expressionType == silentNeverType {
            return silentNeverSignature
        }
        // If expressionType's apparent type(section 3.8.1) is an object type with one or
        // more construct signatures, the expression is processed in the same manner as a
        // function call, but using the construct signatures as the initial set of candidate
        // signatures for overload resolution. The result type of the function call becomes
        // the result type of the operation.
        expressionType = getApparentType(expressionType)
        if isErrorType(expressionType) {
            // Another error has already been reported
            return resolveErrorCall(node)
        }
        // TS 1.0 spec: 4.11
        // If expressionType is of type Any, Args can be any argument
        // list and the result of the operation is of type Any.
        if isTypeAny(expressionType) {
            if !node.typeArguments.nodes.isEmpty {
                error(node, .untyped_function_calls_may_not_accept_type_arguments)
            }
            return resolveUntypedCall(node)
        }
        // Technically, this signatures list may be incomplete. We are taking the apparent type,
        // but we are not including construct signatures that may have been added to the Object or
        // Function interface, since they have none by default. This is a bit of a leap of faith
        // that the user will not add any.
        let constructSignatures = getSignaturesOfType(expressionType, .construct)
        if !constructSignatures.isEmpty {
            let accessibilityError = getConstructorAccessibilityError(node, constructSignatures, .nonPublicAccessibilityModifier)
            if accessibilityError.exists {
                if accessibilityError.kind.has(.private) {
                    error(node, .constructor_of_class_0_is_private_and_only_accessible_within_the_class_declaration, [.string(typeToString(accessibilityError.declaringClass))])
                }
                if accessibilityError.kind.has(.protected) {
                    error(node, .constructor_of_class_0_is_protected_and_only_accessible_within_the_class_declaration, [.string(typeToString(accessibilityError.declaringClass))])
                }
                return resolveErrorCall(node)
            }
            // If the expression is a class of abstract type, or an abstract construct signature,
            // then it cannot be instantiated.
            // In the case of a merged class-module or class-interface declaration,
            // only the class declaration node will have the Abstract flag set.
            if someSignature(constructSignatures, { sig in sig.flags.has(.abstract) }) {
                error(node, .cannot_create_an_instance_of_an_abstract_class)
                return resolveErrorCall(node)
            }
            if expressionType.symbol.exists {
                let valueDecl = getClassLikeDeclarationOfSymbol(expressionType.symbol)
                if valueDecl.exists && hasModifier(valueDecl, .abstract) {
                    error(node, .cannot_create_an_instance_of_an_abstract_class)
                    return resolveErrorCall(node)
                }
            }
            return resolveCall(node, constructSignatures, candidatesOutArray, checkMode, .none, nil)
        }
        // If expressionType's apparent type is an object type with no construct signatures but
        // one or more call signatures, the expression is processed as a function call. A compile-time
        // error occurs if the result of the function call is not Void. The type of the result of the
        // operation is Any. It is an error to have a Void this type.
        let callSignatures = getSignaturesOfType(expressionType, .call)
        if !callSignatures.isEmpty {
            let signature = resolveCall(node, callSignatures, candidatesOutArray, checkMode, .none, nil)
            if !noImplicitAny {
                if signature.declaration.exists && getReturnTypeOfSignature(signature) != voidType {
                    error(node, .only_a_void_function_can_be_called_with_the_new_keyword)
                }
                if getThisTypeOfSignature(signature) == voidType {
                    error(node, .a_function_that_is_called_with_the_new_keyword_cannot_have_a_this_type_that_is_void)
                }
            }
            return signature
        }
        invocationError(node.expression, expressionType, .construct, nil)
        return resolveErrorCall(node)
    }

    func getConstructorAccessibilityError(_ node: Node, _ signatures: Slice<Signature>, _ modifiersMask: ModifierFlags) -> ConstructorAccessibilityError {
        for signature in signatures {
            if signature.declaration.isNone {
                continue
            }
            let declaration = signature.declaration
            let modifiers = getSelectedModifierFlags(declaration, modifiersMask)
            // (1) Public constructors and (2) constructor functions are always accessible.
            if modifiers.isEmpty || !(declaration.kind == .constructor) {
                continue
            }
            let declaringClassDeclaration = getClassLikeDeclarationOfSymbol(declaration.parent.symbol)
            // A private or protected constructor can only be instantiated within its own class (or a subclass, for protected)
            if !isNodeWithinClass(node, declaringClassDeclaration) {
                let containingClass = node.containingClass
                if containingClass.exists && modifiers.has(.protected) {
                    let containingType = getTypeOfNode(containingClass)
                    if typeHasProtectedAccessibleBase(declaration.parent.symbol, containingType) {
                        continue
                    }
                }
                return ConstructorAccessibilityError.make(kind: modifiers, declaringClass: getDeclaredTypeOfSymbol(declaration.parent.symbol))
            }
        }
        return .none
    }

    func typeHasProtectedAccessibleBase(_ target: Symbol, _ t: Type) -> Bool {
        let baseTypes = getBaseTypes(getTargetType(t))
        if baseTypes.isEmpty {
            return false
        }
        let firstBase = baseTypes[0]
        if firstBase.flags.has(.intersection) {
            let types = firstBase.types
            let (mixinFlags, _) = findMixins(types)
            for (i, intersectionMember) in firstBase.types.enumerated() {
                // We want to ignore mixin ctors
                if !mixinFlags[i] {
                    if intersectionMember.objectFlags.has(.class | .interface) {
                        if intersectionMember.symbol == target {
                            return true
                        }
                        if typeHasProtectedAccessibleBase(target, intersectionMember) {
                            return true
                        }
                    }
                }
            }
            return false
        }
        if firstBase.symbol == target {
            return true
        }
        return typeHasProtectedAccessibleBase(target, firstBase)
    }

    func resolveTaggedTemplateExpression(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        let tag = node.asTaggedTemplateExpression.tag
        let tagType = checkExpression(tag)
        let apparentType = getApparentType(tagType)
        if isErrorType(apparentType) {
            // Another error has already been reported
            return resolveErrorCall(node)
        }
        let callSignatures = getSignaturesOfType(apparentType, .call)
        let numConstructSignatures = getSignaturesOfType(apparentType, .construct).count
        if isUntypedFunctionCall(tagType, apparentType, callSignatures.count, numConstructSignatures) {
            return resolveUntypedCall(node)
        }
        if callSignatures.isEmpty {
            if node.parent.kind == .arrayLiteralExpression {
                error(tag, .it_is_likely_that_you_are_missing_a_comma_to_separate_these_two_template_expressions_They_form_a_tagged_template_expression_which_cannot_be_invoked)
                return resolveErrorCall(node)
            }
            invocationError(tag, apparentType, .call, nil)
            return resolveErrorCall(node)
        }
        return resolveCall(node, callSignatures, candidatesOutArray, checkMode, .none, nil)
    }

    func resolveDecorator(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        if !canHaveDecorators(node.parent) {
            return resolveErrorCall(node)
        }
        let funcType = checkExpression(node.expression)
        let apparentType = getApparentType(funcType)
        if isErrorType(apparentType) {
            return resolveErrorCall(node)
        }
        let callSignatures = getSignaturesOfType(apparentType, .call)
        let numConstructSignatures = getSignaturesOfType(apparentType, .construct).count
        if isUntypedFunctionCall(funcType, apparentType, callSignatures.count, numConstructSignatures) {
            return resolveUntypedCall(node)
        }
        if isPotentiallyUncalledDecorator(node, callSignatures) && !(node.expression.kind == .parenthesizedExpression) {
            let nodeStr = getTextOfNode(node.expression)
            error(node, .x_0_accepts_too_few_arguments_to_be_used_as_a_decorator_here_Did_you_mean_to_call_it_first_and_write_0, [.string(nodeStr)])
            return resolveErrorCall(node)
        }
        let headMessage: Message! = getDiagnosticHeadMessageForDecoratorResolution(node)
        if callSignatures.isEmpty {
            var diag: Diagnostic! = newDiagnosticChain(invocationErrorDetails(node.expression, apparentType, .call), headMessage)
            diag = addDiagnostic(diag)
            invocationErrorRecovery(apparentType, .call, diag)
            return resolveErrorCall(node)
        }
        let decoratorSignature = getDecoratorCallSignature(node)
        if decoratorSignature.isNone {
            return resolveErrorCall(node)
        }
        return resolveCall(node, callSignatures, candidatesOutArray, checkMode, .none, headMessage)
    }

    // Sometimes, we have a decorator that could accept zero arguments,
    // but is receiving too many arguments as part of the decorator invocation.
    // In those cases, a user may have meant to *call* the expression before using it as a decorator.
    func isPotentiallyUncalledDecorator(_ decorator: Node, _ signatures: Slice<Signature>) -> Bool {
        return !signatures.isEmpty && signatures.every({ sig in sig.minArgumentCount == 0 && !signatureHasRestParameter(sig) && sig.parameters.count < getDecoratorArgumentCount(decorator, sig) })
    }

    // Gets the localized diagnostic head message to use for errors when resolving a decorator as a call expression.
    func getDiagnosticHeadMessageForDecoratorResolution(_ node: Node) -> Message! {
        switch node.parent.kind {
        case .classDeclaration, .classExpression:
            return .unable_to_resolve_signature_of_class_decorator_when_called_as_an_expression
        case .parameter:
            return .unable_to_resolve_signature_of_parameter_decorator_when_called_as_an_expression
        case .propertyDeclaration:
            return .unable_to_resolve_signature_of_property_decorator_when_called_as_an_expression
        case .methodDeclaration, .getAccessor, .setAccessor:
            return .unable_to_resolve_signature_of_method_decorator_when_called_as_an_expression
        default:
            break
        }
        fatalError("Unhandled case in getDiagnosticHeadMessageForDecoratorResolution")
    }

    func resolveInstanceofExpression(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        // if rightType is an object type with a custom `[Symbol.hasInstance]` method, then it is potentially
        // valid on the right-hand side of the `instanceof` operator. This allows normal `object` types to
        // participate in `instanceof`, as per Step 2 of https://tc39.es/ecma262/#sec-instanceofoperator.
        let right = node.asBinaryExpression.right
        let rightType = checkExpression(right)
        if !isTypeAny(rightType) {
            let hasInstanceMethodType = getSymbolHasInstanceMethodOfObjectType(rightType)
            if hasInstanceMethodType.exists {
                let apparentType = getApparentType(hasInstanceMethodType)
                if isErrorType(apparentType) {
                    return resolveErrorCall(node)
                }
                let callSignatures = getSignaturesOfType(apparentType, .call)
                let constructSignatures = getSignaturesOfType(apparentType, .construct)
                if isUntypedFunctionCall(hasInstanceMethodType, apparentType, callSignatures.count, constructSignatures.count) {
                    return resolveUntypedCall(node)
                }
                if !callSignatures.isEmpty {
                    return resolveCall(node, callSignatures, candidatesOutArray, checkMode, .none, nil)
                }
            } else if !(typeHasCallOrConstructSignatures(rightType) || isTypeSubtypeOf(rightType, globalFunctionType)) {
                error(right, .the_right_hand_side_of_an_instanceof_expression_must_be_either_of_type_any_a_class_function_or_other_type_assignable_to_the_Function_interface_type_or_an_object_type_with_a_Symbol_hasInstance_method)
                return resolveErrorCall(node)
            }
        }
        // fall back to a default signature
        return anySignature
    }

    func resolveCall(_ node: Node, _ signatures: Slice<Signature>, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode, _ callChainFlags: SignatureFlags, _ headMessage: Message!) -> Signature {
        var headMessage: Message! = headMessage
        let isTaggedTemplate = node.kind == .taggedTemplateExpression
        let isDecorator = node.kind == .decorator
        let isJsxOpeningOrSelfClosingElement = isJsxOpeningLikeElement(node)
        let isInstanceof = node.kind == .binaryExpression
        let reportErrors = !isInferencePartiallyBlocked && candidatesOutArray == nil
        let s = CallState.make()
        defer { s.discard() }
        s.node = node
        if !isDecorator && !isInstanceof && !isSuperCall(node) && !(node.kind == .jsxOpeningFragment) {
            s.typeArguments = node.typeArguments.nodes
            // We already perform checking on the type arguments on the class declaration itself.
            if isTaggedTemplate || isJsxOpeningOrSelfClosingElement || node.expression.kind != .superKeyword {
                checkSourceElements(s.typeArguments)
            }
        }
        s.candidates = reorderCandidates(signatures, callChainFlags)
        if candidatesOutArray != nil {
            candidatesOutArray.value = s.candidates
        }
        if s.candidates.isEmpty {
            // In Strada we would error here, but no known repro doesn't have at least
            // one other error in this codepath. Just return instead. See #54442
            return unknownSignature
        }
        s.args = getEffectiveCallArguments(node)
        // The excludeArgument array contains true for each context sensitive argument (an argument
        // is context sensitive it is susceptible to a one-time permanent contextual typing).
        //
        // The idea is that we will perform type argument inference & assignability checking once
        // without using the susceptible parameters that are functions, and once more for those
        // parameters, contextually typing each as we go along.
        //
        // For a tagged template, then the first argument be 'undefined' if necessary because it
        // represents a TemplateStringsArray.
        //
        // For a decorator, no arguments are susceptible to contextual typing due to the fact
        // decorators are applied to a declaration by the emitter, and not to an expression.
        s.isSingleNonGenericCandidate = s.candidates.count == 1 && s.candidates[0].typeParameters.isEmpty
        if !isDecorator && !s.isSingleNonGenericCandidate && s.args.some(isContextSensitive) {
            s.argCheckMode = .skipContextSensitive
        } else {
            s.argCheckMode = .normal
        }
        // The following variables are captured and modified by calls to chooseOverload.
        // If overload resolution or type argument inference fails, we want to report the
        // best error possible. The best error is one which says that an argument was not
        // assignable to a parameter. This implies that everything else about the overload
        // was fine. So if there is any overload that is only incorrect because of an
        // argument, we will report an error on that one.
        //
        //     function foo(s: string): void;
        //     function foo(n: number): void; // Report argument error on this overload
        //     function foo(): void;
        //     foo(true);
        //
        // If none of the overloads even made it that far, there are two possibilities.
        // There was a problem with type arguments for some overload, in which case
        // report an error on that. Or none of the overloads even had correct arity,
        // in which case give an arity error.
        //
        //     function foo<T extends string>(x: T): void; // Report type argument error
        //     function foo(): void;
        //     foo<number>(0);
        //
        // If we are in signature help, a trailing comma indicates that we intend to provide another argument,
        // so we will only accept overloads with arity at least 1 higher than the current number of provided arguments.
        s.signatureHelpTrailingComma = checkMode.has(.isForSignatureHelp) && node.kind == .callExpression && node.arguments.hasTrailingComma
        // Section 4.12.1:
        // if the candidate list contains one or more signatures for which the type of each argument
        // expression is a subtype of each corresponding parameter type, the return type of the first
        // of those signatures becomes the return type of the function call.
        // Otherwise, the return type of the first signature in the candidate list becomes the return
        // type of the function call.
        //
        // Whether the call is an error is determined by assignability of the arguments. The subtype pass
        // is just important for choosing the best signature. So in the case where there is only one
        // signature, the subtype pass is useless. So skipping it is an optimization.
        var result: Signature = .none
        s.recursiveResolution = callResolutionStack.contains(s.node)
        callResolutionStack.append(s.node)
        if s.candidates.count > 1 {
            result = chooseOverload(s, subtypeRelation)
        }
        if result.isNone {
            result = chooseOverload(s, assignableRelation)
        }
        callResolutionStack.removeLast()
        if result.exists {
            if candidatesOutArray == nil { s.candidates.discard() }
            return result
        }
        result = getCandidateForOverloadFailure(s.node, s.candidates, s.args, candidatesOutArray != nil, checkMode)
        // Preemptively cache the result; getResolvedSignature will do this after we return, but
        // we need to ensure that the result is present for the error checks below so that if
        // this signature is encountered again, we handle the circularity (rather than producing a
        // different result which may produce no errors and assert). Callers of getResolvedSignature
        // don't hit this issue because they only observe this result after it's had a chance to
        // be cached, but the error reporting code below executes before getResolvedSignature sets
        // resolvedSignature.
        signatureLinks.get(node).resolvedSignature = result
        // No signatures were applicable. Now report errors based on the last applicable signature with
        // no arguments excluded from assignability checks.
        // If candidate is undefined, it means that no candidates had a suitable arity. In that case,
        // skip the checkApplicableSignature check.
        if reportErrors {
            // If the call expression is a synthetic call to a `[Symbol.hasInstance]` method then we will produce a head
            // message when reporting diagnostics that explains how we got to `right[Symbol.hasInstance](left)` from
            // `left instanceof right`, as it pertains to "Argument" related messages reported for the call.
            if headMessage == nil && isInstanceof {
                headMessage = .the_left_hand_side_of_an_instanceof_expression_must_be_assignable_to_the_first_argument_of_the_right_hand_side_s_Symbol_hasInstance_method
            }
            reportCallResolutionErrors(node, s, signatures, headMessage)
        }
        return result
    }

    func reorderCandidates(_ signatures: Slice<Signature>, _ callChainFlags: SignatureFlags) -> Slice<Signature> {
        var lastParent: Node = .none
        var lastSymbol: Symbol = .none
        var index: Int = 0
        var cutoffIndex: Int = 0
        var spliceIndex: Int = 0
        var specializedIndex = -1
        var result = Slice<Signature>(capacity: signatures.count)
        for var signature in signatures {
            var symbol: Symbol = .none
            var parent: Node = .none
            if signature.declaration.exists {
                symbol = getSymbolOfDeclaration(signature.declaration)
                parent = signature.declaration.parent
            }
            if lastSymbol.isNone || symbol == lastSymbol {
                if lastParent.exists && parent == lastParent {
                    index = index + 1
                } else {
                    lastParent = parent
                    index = cutoffIndex
                }
            } else {
                // current declaration belongs to a different symbol
                // set cutoffIndex so re-orderings in the future won't change result set from 0 to cutoffIndex
                index = result.count
                cutoffIndex = result.count
                lastParent = parent
            }
            lastSymbol = symbol
            // specialized signatures always need to be placed before non-specialized signatures regardless
            // of the cutoff position; see GH#1133
            if signatureHasLiteralTypes(signature) {
                specializedIndex += 1
                spliceIndex = specializedIndex
                // The cutoff index always needs to be greater than or equal to the specialized signature index
                // in order to prevent non-specialized signatures from being added before a specialized
                // signature.
                cutoffIndex += 1
            } else {
                spliceIndex = index
            }
            if !callChainFlags.isEmpty {
                signature = getOptionalCallSignature(signature, callChainFlags)
            }
            result = result.inserting(signature, at: spliceIndex)
        }
        return result
    }

    func getOptionalCallSignature(_ signature: Signature, _ callChainFlags: SignatureFlags) -> Signature {
        if signature.flags & .callChainFlags == callChainFlags {
            return signature
        }
        let key = CachedSignatureKey(sig: signature, key: callChainFlags == .isInnerCallChain ? signatureKeyInner : signatureKeyOuter)
        if case let cached = cachedSignatures[key], cached.exists {
            return cached
        }
        let result = cloneSignature(signature)
        result.flags |= callChainFlags
        cachedSignatures[key] = result
        return result
    }

    func chooseOverload(_ s: CallState, _ relation: Relation) -> Signature {
        s.candidatesForArgumentError = .none
        s.candidateForArgumentArityError = .none
        s.candidateForTypeArgumentError = .none
        if s.isSingleNonGenericCandidate {
            let candidate = s.candidates[0]
            if !s.typeArguments.isEmpty || !hasCorrectArity(s.node, s.args, candidate, s.signatureHelpTrailingComma) {
                return .none
            }
            if !isSignatureApplicable(s.node, s.args, candidate, relation, .normal, false, nil) {
                s.candidatesForArgumentError = .of(candidate)
                return .none
            }
            return candidate
        }
        for (candidateIndex, candidate) in s.candidates.enumerated() {
            if !hasCorrectTypeArgumentArity(candidate, s.typeArguments) || !hasCorrectArity(s.node, s.args, candidate, s.signatureHelpTrailingComma) {
                continue
            }
            var checkCandidate: Signature = .none
            var inferenceContext: InferenceContext = .none
            if !candidate.typeParameters.isEmpty {
                var typeArgumentTypes: Slice<Type> = .none
                if !s.typeArguments.isEmpty {
                    typeArgumentTypes = checkTypeArguments(candidate, s.typeArguments, false, nil)
                    if typeArgumentTypes.isNone {
                        s.candidateForTypeArgumentError = candidate
                        continue
                    }
                } else {
                    // When we are recursively resolving a call with a single candidate, we skip constraints checks during
                    // type inference to avoid circularity errors. For example, see #64192.
                    let inferenceFlags: InferenceFlags = (s.recursiveResolution && s.candidates.count == 1 ? .noConstraintChecks : .none) | (s.node.isInJavaScriptFile ? .anyDefault : .none)
                    inferenceContext = newInferenceContext(candidate.typeParameters, candidate, inferenceFlags, nil)
                    typeArgumentTypes = inferTypeArguments(s.node, candidate, s.args, s.argCheckMode | .skipGenericFunctions, inferenceContext)
                    if inferenceContext.flags.has(.skippedGenericFunction) {
                        s.argCheckMode |= .skipGenericFunctions
                    }
                }
                var inferredTypeParameters: Slice<Type> = .none
                if inferenceContext.exists {
                    inferredTypeParameters = inferenceContext.inferredTypeParameters
                }
                checkCandidate = getSignatureInstantiation(candidate, typeArgumentTypes, candidate.declaration.isInJavaScriptFile, inferredTypeParameters)
                // If the original signature has a generic rest type, instantiation may produce a
                // signature with different arity and we need to perform another arity check.
                if getNonArrayRestType(candidate).exists && !hasCorrectArity(s.node, s.args, checkCandidate, s.signatureHelpTrailingComma) {
                    s.candidateForArgumentArityError = checkCandidate
                    continue
                }
            } else {
                checkCandidate = candidate
            }
            if !isSignatureApplicable(s.node, s.args, checkCandidate, relation, s.argCheckMode, false, nil) {
                // Give preference to error candidates that have no rest parameters (as they are more specific)
                s.candidatesForArgumentError.append(checkCandidate)
                continue
            }
            if !s.argCheckMode.isEmpty {
                // If one or more context sensitive arguments were excluded, we start including
                // them now (and keeping do so for any subsequent candidates) and perform a second
                // round of type inference and applicability checking for this particular candidate.
                s.argCheckMode = .normal
                if inferenceContext.exists {
                    let typeArgumentTypes = inferTypeArguments(s.node, candidate, s.args, s.argCheckMode, inferenceContext)
                    checkCandidate = getSignatureInstantiation(candidate, typeArgumentTypes, candidate.declaration.isInJavaScriptFile, inferenceContext.inferredTypeParameters)
                    // If the original signature has a generic rest type, instantiation may produce a
                    // signature with different arity and we need to perform another arity check.
                    if getNonArrayRestType(candidate).exists && !hasCorrectArity(s.node, s.args, checkCandidate, s.signatureHelpTrailingComma) {
                        s.candidateForArgumentArityError = checkCandidate
                        continue
                    }
                }
                if !isSignatureApplicable(s.node, s.args, checkCandidate, relation, s.argCheckMode, false, nil) {
                    // Give preference to error candidates that have no rest parameters (as they are more specific)
                    s.candidatesForArgumentError.append(checkCandidate)
                    continue
                }
            }
            s.candidates[candidateIndex] = checkCandidate
            return checkCandidate
        }
        return .none
    }

    func hasCorrectArity(_ node: Node, _ args: Slice<Node>, _ signature: Signature, _ signatureHelpTrailingComma: Bool) -> Bool {
        if node.kind == .jsxOpeningFragment {
            return true
        }
        var argCount: Int = 0
        var callIsIncomplete = false
        // In incomplete call we want to be lenient when we have too few arguments
        var effectiveParameterCount = getParameterCount(signature)
        var effectiveMinimumArguments = getMinArgumentCount(signature)
        if node.kind == .taggedTemplateExpression {
            argCount = args.count
            let template = node.asTaggedTemplateExpression.template
            if template.kind == .templateExpression {
                // If a tagged template expression lacks a tail literal, the call is incomplete.
                // Specifically, a template only can end in a TemplateTail or a Missing literal.
                let lastSpan = template.asTemplateExpression.templateSpans.nodes.last
                // we should always have at least one span.
                callIsIncomplete = lastSpan.asTemplateSpan.literal.isMissing || isUnterminatedLiteral(lastSpan.asTemplateSpan.literal)
            } else {
                // If the template didn't end in a backtick, or its beginning occurred right prior to EOF,
                // then this might actually turn out to be a TemplateHead in the future;
                // so we consider the call to be incomplete.
                callIsIncomplete = isUnterminatedLiteral(template)
            }
        } else if node.kind == .decorator {
            argCount = getDecoratorArgumentCount(node, signature)
        } else if node.kind == .binaryExpression {
            argCount = 1
        } else if isJsxOpeningLikeElement(node) {
            callIsIncomplete = node.attributes.end == node.end
            if callIsIncomplete {
                return true
            }
            argCount = effectiveMinimumArguments == 0 ? args.count : 1
            effectiveParameterCount = args.isEmpty ? effectiveParameterCount : 1  // class may have argumentless ctor functions - still resolve ctor and compare vs props member type
            effectiveMinimumArguments = min(effectiveMinimumArguments, 1)
        } else if node.kind == .newExpression && node.arguments.isNone {
            // This only happens when we have something of the form: 'new C'
            return getMinArgumentCount(signature) == 0
        } else {
            if signatureHelpTrailingComma {
                argCount = args.count + 1
            } else {
                argCount = args.count
            }
            // If we are missing the close parenthesis, the call is incomplete.
            callIsIncomplete = node.arguments.end == node.end
            // If a spread argument is present, check that it corresponds to a rest parameter or at least that it's in the valid range.
            let spreadArgIndex = getSpreadArgumentIndex(args)
            if spreadArgIndex >= 0 {
                return spreadArgIndex >= getMinArgumentCount(signature) && (hasEffectiveRestParameter(signature) || spreadArgIndex < getParameterCount(signature))
            }
        }
        // Too many arguments implies incorrect arity.
        if !hasEffectiveRestParameter(signature) && argCount > effectiveParameterCount {
            return false
        }
        // If the call is incomplete, we should skip the lower bound check.
        // JSX signatures can have extra parameters provided by the library which we don't check
        if callIsIncomplete || argCount >= effectiveMinimumArguments {
            return true
        }
        for i in argCount..<max(argCount, effectiveMinimumArguments) {
            let t = getTypeAtPosition(signature, i)
            if filterType(t, acceptsVoid).flags.has(.never) {
                return false
            }
        }
        return true
    }

    func getDecoratorArgumentCount(_ node: Node, _ signature: Signature) -> Int {
        if compilerOptions.experimentalDecorators.isTrue {
            return getLegacyDecoratorArgumentCount(node, signature)
        }
        return min(max(getParameterCount(signature), 1), 2)
    }

    /**
     * Returns the argument count for a decorator node that works like a function invocation.
     */
    func getLegacyDecoratorArgumentCount(_ node: Node, _ signature: Signature) -> Int {
        switch node.parent.kind {
        case .classDeclaration, .classExpression:
            return 1
        case .propertyDeclaration:
            if hasAccessorModifier(node.parent) {
                return 3
            }
            return 2
        case .methodDeclaration, .getAccessor, .setAccessor:
            // For decorators with only two parameters we supply only two arguments
            if getParameterCount(signature) <= 2 {
                return 2
            }
            return 3
        case .parameter:
            return 3
        default:
            break
        }
        fatalError("Unhandled case in getLegacyDecoratorArgumentCount")
    }

    func hasCorrectTypeArgumentArity(_ signature: Signature, _ typeArguments: Slice<Node>) -> Bool {
        // If the user supplied type arguments, but the number of type arguments does not match
        // the declared number of type parameters, the call has an incorrect arity.
        let numTypeParameters = signature.typeParameters.count
        let minTypeArgumentCount = getMinTypeArgumentCount(signature.typeParameters)
        return typeArguments.isEmpty || typeArguments.count >= minTypeArgumentCount && typeArguments.count <= numTypeParameters
    }

    func checkTypeArguments(_ signature: Signature, _ typeArgumentNodes: Slice<Node>, _ reportErrors: Bool, _ headMessage: Message!) -> Slice<Type> {
        let isJavaScript = signature.declaration.isInJavaScriptFile
        let typeParameters = signature.typeParameters
        let typeArgumentTypes = fillMissingTypeArguments(typeArgumentNodes.mapped(getTypeFromTypeNode), typeParameters, getMinTypeArgumentCount(typeParameters), isJavaScript)
        var mapper: Mapper = .none
        for i in 0..<typeArgumentNodes.count {
            assert(typeParameters[i].exists)
            let constraint = getConstraintOfTypeParameter(typeParameters[i])
            if constraint.exists {
                let typeArgumentHeadMessage: Message! = headMessage ?? .type_0_does_not_satisfy_the_constraint_1
                if mapper.isNone {
                    mapper = newTypeMapper(typeParameters, typeArgumentTypes)
                }
                let typeArgument = typeArgumentTypes[i]
                var errorNode: Node = .none
                if reportErrors {
                    errorNode = typeArgumentNodes[i]
                }
                let diags = Out<[Diagnostic]>(.none)
                let instantiatedConstraint = getTypeWithThisArgument(instantiateType(constraint, mapper), typeArgument, false)
                if !checkTypeAssignableToEx(typeArgument, instantiatedConstraint, errorNode, typeArgumentHeadMessage, diags) {
                    if !diags.value.isEmpty {
                        var diagnostic: Diagnostic! = diags.value[0]
                        if headMessage != nil {
                            diagnostic = newDiagnosticChain(diagnostic, .type_0_does_not_satisfy_the_constraint_1, [.string(typeToString(typeArgument, .none)), .string(typeToString(instantiatedConstraint, .none))])
                        }
                        addDiagnostic(diagnostic)
                    }
                    return .none
                }
            }
        }
        return typeArgumentTypes
    }

    func isSignatureApplicable(_ node: Node, _ args: Slice<Node>, _ signature: Signature, _ relation: Relation, _ checkMode: CheckMode, _ reportErrors: Bool, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        if isJsxCallLike(node) {
            return checkApplicableSignatureForJsxCallLikeElement(node, signature, relation, checkMode, reportErrors, diagnosticOutput)
        }
        let thisType = getThisTypeOfSignature(signature)
        if thisType.exists && thisType != voidType && !(node.kind == .newExpression || node.kind == .callExpression && isSuperProperty(node.expression)) {
            // If the called expression is not of the form `x.f` or `x["f"]`, then sourceType = voidType
            // If the signature's 'this' type is voidType, then the check is skipped -- anything is compatible.
            // If the expression is a new expression or super call expression, then the check is skipped.
            let thisArgumentNode = getThisArgumentOfCall(node)
            let thisArgumentType = getThisArgumentType(thisArgumentNode)
            var errorNode: Node = .none
            if reportErrors {
                errorNode = thisArgumentNode
                if errorNode.isNone {
                    errorNode = node
                }
            }
            let headMessage: Message! = Message.the_this_context_of_type_0_is_not_assignable_to_method_s_this_of_type_1
            if !checkTypeRelatedToEx(thisArgumentType, thisType, relation, errorNode, headMessage, diagnosticOutput) {
                return false
            }
        }
        let headMessage: Message! = Message.argument_of_type_0_is_not_assignable_to_parameter_of_type_1
        let restType = getNonArrayRestType(signature)
        var argCount: Int = 0
        if restType.exists {
            argCount = min(getParameterCount(signature) - 1, args.count)
        } else {
            argCount = args.count
        }
        for i in 0..<argCount {
            let arg = args[i]
            if !(arg.kind == .omittedExpression) {
                let paramType = getTypeAtPosition(signature, i)
                let argType = checkExpressionWithContextualType(arg, paramType, .none, checkMode)
                // If one or more arguments are still excluded (as indicated by CheckMode.SkipContextSensitive),
                // we obtain the regular type of any object literal arguments because we may not have inferred complete
                // parameter types yet and therefore excess property checks may yield false positives (see #17041).
                var checkArgType: Type = .none
                if checkMode.has(.skipContextSensitive) {
                    checkArgType = getRegularTypeOfObjectLiteral(argType)
                } else {
                    checkArgType = argType
                }
                let effectiveCheckArgumentNode = getEffectiveCheckNode(arg)
                if !checkTypeRelatedToAndOptionallyElaborate(checkArgType, paramType, relation, reportErrors ? effectiveCheckArgumentNode : .none, effectiveCheckArgumentNode, headMessage, diagnosticOutput) {
                    maybeAddMissingAwaitInfo(arg, checkArgType, paramType, relation, reportErrors, diagnosticOutput)
                    return false
                }
            }
        }
        if restType.exists {
            let spreadType = getSpreadArgumentType(args, argCount, args.count, restType, .none, checkMode)
            let restArgCount = args.count - argCount
            var errorNode: Node = .none
            if reportErrors {
                switch restArgCount {
                case 0:
                    errorNode = node
                case 1:
                    errorNode = getEffectiveCheckNode(args[argCount])
                default:
                    errorNode = createSyntheticExpression(node, spreadType, false, .none)
                    errorNode.loc = TextRange(args[argCount].pos, args[args.count - 1].end)
                }
            }
            if !checkTypeRelatedToEx(spreadType, restType, relation, errorNode, headMessage, diagnosticOutput) {
                maybeAddMissingAwaitInfo(errorNode, spreadType, restType, relation, reportErrors, diagnosticOutput)
                return false
            }
        }
        return true
    }

    func maybeAddMissingAwaitInfo(_ errorNode: Node, _ source: Type, _ target: Type, _ relation: Relation, _ reportErrors: Bool, _ diagnosticOutput: Out<[Diagnostic]>!) {
        if errorNode.exists && reportErrors && diagnosticOutput != nil && !diagnosticOutput.value.isEmpty {
            // Bail if target is Promise-like---something else is wrong
            if getAwaitedTypeOfPromise(target).exists {
                return
            }
            let awaitedTypeOfSource = getAwaitedTypeOfPromise(source)
            if awaitedTypeOfSource.exists && isTypeRelatedTo(awaitedTypeOfSource, target, relation) {
                diagnosticOutput.value[0].addRelatedInfo(newDiagnosticForNode(errorNode, .did_you_forget_to_use_await))
            }
        }
    }

    // Returns the `this` argument node in calls like `x.f(...)` and `x[f](...)`. `nil` otherwise.
    func getThisArgumentOfCall(_ node: Node) -> Node {
        if node.kind == .binaryExpression {
            return node.asBinaryExpression.right
        }
        var expression: Node = .none
        if node.kind == .callExpression {
            expression = node.expression
        } else if node.kind == .taggedTemplateExpression {
            expression = node.asTaggedTemplateExpression.tag
        } else if node.kind == .decorator && !legacyDecorators {
            expression = node.expression
        }
        if expression.exists {
            let callee = skipOuterExpressions(expression, .all)
            if isAccessExpression(callee) {
                return callee.expression
            }
        }
        return .none
    }

    func getThisArgumentType(_ node: Node) -> Type {
        if node.isNone {
            return voidType
        }
        let thisArgumentType = checkExpression(node)
        if isOptionalChainRoot(node.parent) {
            return getNonNullableType(thisArgumentType)
        } else if node.parent.isOptionalChain {
            return removeOptionalTypeMarker(thisArgumentType)
        }
        return thisArgumentType
    }

    func getEffectiveCheckNode(_ argument: Node) -> Node {
        let flags: OuterExpressionKinds = argument.isInJavaScriptFile ? .parentheses | .satisfies | .excludeJSDocTypeAssertion : .parentheses | .satisfies
        return skipOuterExpressions(argument, flags)
    }

    func inferTypeArguments(_ node: Node, _ signature: Signature, _ args: Slice<Node>, _ checkMode: CheckMode, _ context: InferenceContext) -> Slice<Type> {
        if isJsxOpeningLikeElement(node) {
            return inferJsxTypeArguments(node, signature, checkMode, context)
        }
        // If a contextual type is available, infer from that type to the return type of the call expression. For
        // example, given a 'function wrap<T, U>(cb: (x: T) => U): (x: T) => U' and a call expression
        // 'let f: (x: string) => number = wrap(s => s.length)', we infer from the declared type of 'f' to the
        // return type of 'wrap'.
        if !(node.kind == .decorator) && !(node.kind == .binaryExpression) {
            let skipBindingPatterns = signature.typeParameters.every({ p in getDefaultFromTypeParameter(p).exists })
            let contextualType = getContextualType(node, skipBindingPatterns ? .skipBindingPatterns : .none)
            if contextualType.exists {
                let inferenceTargetType = getReturnTypeOfSignature(signature)
                if couldContainTypeVariables(inferenceTargetType) {
                    let outerContext = getInferenceContext(node)
                    let isFromBindingPattern = !skipBindingPatterns && getContextualType(node, .skipBindingPatterns) != contextualType
                    // A return type inference from a binding pattern can be used in instantiating the contextual
                    // type of an argument later in inference, but cannot stand on its own as the final return type.
                    // It is incorporated into `context.returnMapper` which is used in `instantiateContextualType`,
                    // but doesn't need to go into `context.inferences`. This allows a an array binding pattern to
                    // produce a tuple for `T` in
                    //   declare function f<T>(cb: () => T): T;
                    //   const [e1, e2, e3] = f(() => [1, "hi", true]);
                    // but does not produce any inference for `T` in
                    //   declare function f<T>(): T;
                    //   const [e1, e2, e3] = f();
                    if !isFromBindingPattern {
                        // We clone the inference context to avoid disturbing a resolution in progress for an
                        // outer call expression. Effectively we just want a snapshot of whatever has been
                        // inferred for any outer call expression so far.
                        let outerMapper = getMapperFromContext(cloneInferenceContext(outerContext, .noDefault))
                        let instantiatedType = instantiateType(contextualType, outerMapper)
                        // If the contextual type is a generic function type with a single call signature, we
                        // instantiate the type with its own type parameters and type arguments. This ensures that
                        // the type parameters are not erased to type any during type inference such that they can
                        // be inferred as actual types from the contextual type. For example:
                        //   declare function arrayMap<T, U>(f: (x: T) => U): (a: T[]) => U[];
                        //   const boxElements: <A>(a: A[]) => { value: A }[] = arrayMap(value => ({ value }));
                        // Above, the type of the 'value' parameter is inferred to be 'A'.
                        let contextualSignature = getSingleCallSignature(instantiatedType)
                        var inferenceSourceType: Type = .none
                        if contextualSignature.exists && !contextualSignature.typeParameters.isEmpty {
                            inferenceSourceType = getOrCreateTypeFromSignature(getSignatureInstantiationWithoutFillingInTypeArguments(contextualSignature, contextualSignature.typeParameters))
                        } else {
                            inferenceSourceType = instantiatedType
                        }
                        // Inferences made from return types have lower priority than all other inferences.
                        inferTypes(context.inferences, inferenceSourceType, inferenceTargetType, .returnType, false)
                    }
                    // Create a type mapper for instantiating generic contextual types using the inferences made
                    // from the return type. We need a separate inference pass here because (a) instantiation of
                    // the source type uses the outer context's return mapper (which excludes inferences made from
                    // outer arguments), and (b) we don't want any further inferences going into this context.
                    // We use `createOuterReturnMapper` to ensure that all occurrences of outer type parameters are
                    // replaced with inferences produced from the outer return type or preceding outer arguments.
                    // This protects against circular inferences, i.e. avoiding situations where inferences reference
                    // type parameters for which the inferences are being made.
                    let returnContext = newInferenceContext(signature.typeParameters, signature, context.flags, nil)
                    var outerReturnMapper: Mapper = .none
                    if outerContext.exists {
                        outerReturnMapper = createOuterReturnMapper(outerContext)
                    }
                    let returnSourceType = instantiateType(contextualType, outerReturnMapper)
                    inferTypes(returnContext.inferences, returnSourceType, inferenceTargetType, .returnType, false)
                    if returnContext.inferences.some(hasInferenceCandidates) {
                        context.returnMapper = getMapperFromContext(cloneInferredPartOfContext(returnContext))
                    } else {
                        context.returnMapper = .none
                    }
                }
            }
        }
        let restType = getNonArrayRestType(signature)
        var argCount = args.count
        if restType.exists {
            argCount = min(getParameterCount(signature) - 1, argCount)
        }
        if restType.exists && restType.flags.has(.typeParameter) {
            let info = context.inferences.find({ info in info.typeParameter == restType })
            if info.exists {
                if args.dropFirst(argCount).findIndex(isSpreadArgument) < 0 {
                    info.impliedArity = args.count - argCount
                }
            }
        }
        let thisType = getThisTypeOfSignature(signature)
        if thisType.exists && couldContainTypeVariables(thisType) {
            let thisArgumentNode = getThisArgumentOfCall(node)
            inferTypes(context.inferences, getThisArgumentType(thisArgumentNode), thisType, .none, false)
        }
        for i in 0..<argCount {
            let arg = args[i]
            if arg.kind != .omittedExpression {
                let paramType = getTypeAtPosition(signature, i)
                if couldContainTypeVariables(paramType) {
                    let argType = checkExpressionWithContextualType(arg, paramType, context, checkMode)
                    inferTypes(context.inferences, argType, paramType, .none, false)
                }
            }
        }
        if restType.exists && couldContainTypeVariables(restType) {
            let spreadType = getSpreadArgumentType(args, argCount, args.count, restType, context, checkMode)
            inferTypes(context.inferences, spreadType, restType, .none, false)
        }
        return getInferredTypes(context)
    }

    // No signature was applicable. We have already reported the errors for the invalid signature.
    func getCandidateForOverloadFailure(_ node: Node, _ candidates: Slice<Signature>, _ args: Slice<Node>, _ hasCandidatesOutArray: Bool, _ checkMode: CheckMode) -> Signature {
        // Else should not have called this.
        checkNodeDeferred(node)
        // Normally we will combine overloads. Skip this if they have type parameters since that's hard to combine.
        // Don't do this if there is a `candidatesOutArray`,
        // because then we want the chosen best candidate to be one of the overloads, not a combination.
        if hasCandidatesOutArray || candidates.count == 1 || candidates.some({ s in !s.typeParameters.isEmpty }) {
            return pickLongestCandidateSignature(node, candidates, args, checkMode)
        }
        return createUnionOfSignaturesForOverloadFailure(candidates)
    }

    func pickLongestCandidateSignature(_ node: Node, _ candidates: Slice<Signature>, _ args: Slice<Node>, _ checkMode: CheckMode) -> Signature {
        // Pick the longest signature. This way we can get a contextual type for cases like:
        //     declare function f(a: { xa: number; xb: number; }, b: number);
        //     f({ |
        // Also, use explicitly-supplied type arguments if they are provided, so we can get a contextual signature in cases like:
        //     declare function f<T>(k: keyof T);
        //     f<Foo>("
        var argCount = args.count
        if apparentArgumentCount != nil {
            argCount = apparentArgumentCount.value
        }
        let bestIndex = getLongestCandidateIndex(candidates, argCount)
        let candidate = candidates[bestIndex]
        let typeParameters = candidate.typeParameters
        if typeParameters.isEmpty {
            return candidate
        }
        var typeArgumentNodes: Slice<Node> = .none
        if callLikeExpressionMayHaveTypeArguments(node) {
            typeArgumentNodes = node.typeArguments.nodes
        }
        var instantiated: Signature = .none
        if !typeArgumentNodes.isEmpty {
            instantiated = createSignatureInstantiation(candidate, getTypeArgumentsFromNodes(typeArgumentNodes, typeParameters))
        } else {
            instantiated = inferSignatureInstantiationForOverloadFailure(node, typeParameters, candidate, args, checkMode)
        }
        candidates[bestIndex] = instantiated
        return instantiated
    }

    func getLongestCandidateIndex(_ candidates: Slice<Signature>, _ argsCount: Int) -> Int {
        var maxParamsIndex = -1
        var maxParams = -1
        for (i, candidate) in candidates.enumerated() {
            let paramCount = getParameterCount(candidate)
            if hasEffectiveRestParameter(candidate) || paramCount >= argsCount {
                return i
            }
            if paramCount > maxParams {
                maxParams = paramCount
                maxParamsIndex = i
            }
        }
        return maxParamsIndex
    }

    func getTypeArgumentsFromNodes(_ typeArgumentNodes: Slice<Node>, _ typeParameters: Slice<Type>) -> Slice<Type> {
        var typeArgumentNodes = typeArgumentNodes
        if typeArgumentNodes.count > typeParameters.count {
            typeArgumentNodes = typeArgumentNodes.prefix(typeParameters.count)
        }
        var typeArguments = typeArgumentNodes.mapped(getTypeFromTypeNode)
        while typeArguments.count < typeParameters.count {
            var t = getDefaultFromTypeParameter(typeParameters[typeArguments.count])
            if t.isNone {
                t = getConstraintOfTypeParameter(typeParameters[typeArguments.count])
                if t.isNone {
                    t = unknownType
                }
            }
            typeArguments.append(t)
        }
        return typeArguments
    }

    func inferSignatureInstantiationForOverloadFailure(_ node: Node, _ typeParameters: Slice<Type>, _ candidate: Signature, _ args: Slice<Node>, _ checkMode: CheckMode) -> Signature {
        let inferenceContext = newInferenceContext(typeParameters, candidate, node.isInJavaScriptFile ? .anyDefault : .none, nil)
        let typeArgumentTypes = inferTypeArguments(node, candidate, args, checkMode | .skipContextSensitive | .skipGenericFunctions, inferenceContext)
        return createSignatureInstantiation(candidate, typeArgumentTypes)
    }

    func createUnionOfSignaturesForOverloadFailure(_ candidates: Slice<Signature>) -> Signature {
        let thisParameters = candidates.mappedNonNil({ c in c.thisParameter })
        var thisParameter: Symbol = .none
        if !thisParameters.isEmpty {
            thisParameter = createCombinedSymbolFromTypes(thisParameters, thisParameters.mapped(getTypeOfParameter))
        }
        let (minArgumentCount, maxNonRestParam) = minAndMax(candidates, getNonRestParameterCount)
        var parameters = Slice<Symbol>(capacity: maxNonRestParam)
        for i in 0..<maxNonRestParam {
            let symbols = candidates.mappedNonNil({ (s: Signature) -> Symbol in
                if signatureHasRestParameter(s) {
                    if i < s.parameters.count - 1 {
                        return s.parameters[i]
                    }
                    return s.parameters.last
                }
                if i < s.parameters.count {
                    return s.parameters[i]
                }
                return .none
            })
            parameters.append(createCombinedSymbolFromTypes(symbols, candidates.mappedNonNil({ s in tryGetTypeAtPosition(s, i) })))
        }
        let restParameterSymbols = candidates.mappedNonNil({ (s: Signature) -> Symbol in
            if signatureHasRestParameter(s) {
                return s.parameters.last
            }
            return .none
        })
        var flags = SignatureFlags.isSignatureCandidateForOverloadFailure
        if !restParameterSymbols.isEmpty {
            let t = createArrayType(getUnionTypeEx(candidates.mappedNonNil(tryGetRestTypeOfSignature), .subtype, .none, .none))
            parameters.append(createCombinedSymbolForOverloadFailure(restParameterSymbols, t))
            flags |= .hasRestParameter
        }
        if candidates.some(signatureHasLiteralTypes) {
            flags |= .hasLiteralTypes
        }
        return newSignature(flags, candidates[0].declaration, .none, thisParameter, parameters, getIntersectionType(candidates.mapped(getReturnTypeOfSignature)), .none, minArgumentCount)
    }

    func createCombinedSymbolFromTypes(_ sources: Slice<Symbol>, _ types: Slice<Type>) -> Symbol {
        return createCombinedSymbolForOverloadFailure(sources, getUnionTypeEx(types, .subtype, .none, .none))
    }

    func createCombinedSymbolForOverloadFailure(_ sources: Slice<Symbol>, _ t: Type) -> Symbol {
        // This function is currently only used for erroneous overloads, so it's good enough to just use the first source.
        return createSymbolWithType(sources.first, t)
    }

    func getRestTypeOfSignature(_ signature: Signature) -> Type {
        return tryGetRestTypeOfSignature(signature).or(anyType)
    }

    func tryGetRestTypeOfSignature(_ signature: Signature) -> Type {
        if !signatureHasRestParameter(signature) {
            return .none
        }
        var restType = getTypeOfSymbol(signature.parameters[signature.parameters.count - 1])
        if isTupleType(restType) {
            restType = getRestTypeOfTupleType(restType)
            if restType.isNone {
                return .none
            }
        }
        return getIndexTypeOfType(restType, numberType)
    }

    func reportCallResolutionErrors(_ node: Node, _ s: CallState, _ signatures: Slice<Signature>, _ headMessage: Message!) {
        if !s.candidatesForArgumentError.isEmpty {
            let last = s.candidatesForArgumentError[s.candidatesForArgumentError.count - 1]
            let diags = Out<[Diagnostic]>(.none)
            isSignatureApplicable(s.node, s.args, last, assignableRelation, .normal, true, diags)
            for var diagnostic in diags.value {
                if s.candidatesForArgumentError.count > 1 {
                    diagnostic = newDiagnosticChain(diagnostic, .the_last_overload_gave_the_following_error)
                    diagnostic = newDiagnosticChain(diagnostic, .no_overload_matches_this_call)
                }
                if headMessage != nil {
                    diagnostic = newDiagnosticChain(diagnostic, headMessage)
                }
                if last.declaration.exists && s.candidatesForArgumentError.count > 1 {
                    diagnostic.addRelatedInfo(newDiagnosticForNode(last.declaration, .the_last_overload_is_declared_here))
                }
                addImplementationSuccessElaboration(s, last, diagnostic)
                addDiagnostic(diagnostic)
            }
        } else if s.candidateForArgumentArityError.exists {
            addDiagnostic(getArgumentArityError(s.node, .of(s.candidateForArgumentArityError), s.args, headMessage))
        } else if s.candidateForTypeArgumentError.exists {
            checkTypeArguments(s.candidateForTypeArgumentError, s.node.typeArguments.nodes, true, headMessage)
        } else if !(node.kind == .jsxOpeningFragment) {
            let signaturesWithCorrectTypeArgumentArity = signatures.filtered({ sig in hasCorrectTypeArgumentArity(sig, s.typeArguments) })
            if signaturesWithCorrectTypeArgumentArity.isEmpty {
                addDiagnostic(getTypeArgumentArityError(s.node, signatures, s.typeArguments, headMessage))
            } else {
                addDiagnostic(getArgumentArityError(s.node, signaturesWithCorrectTypeArgumentArity, s.args, headMessage))
            }
        }
    }

    func addImplementationSuccessElaboration(_ s: CallState, _ failed: Signature, _ diagnostic: Diagnostic!) {
        if failed.declaration.exists && failed.declaration.symbol.exists {
            let declarations = failed.declaration.symbol.declarationList
            if declarations.count > 1 {
                let implementation = declarations.find({ d in isFunctionLikeDeclaration(d) && d.body.isPresent })
                if implementation.exists {
                    let candidate = getSignatureFromDeclaration(implementation)
                    let localState = CallState.make(
                        node: s.node, typeArguments: s.typeArguments, args: s.args, argCheckMode: s.argCheckMode,
                        signatureHelpTrailingComma: s.signatureHelpTrailingComma, recursiveResolution: s.recursiveResolution)
                    localState.candidates = .of(candidate)
                    localState.isSingleNonGenericCandidate = candidate.typeParameters.isEmpty
                    if chooseOverload(localState, assignableRelation).exists {
                        diagnostic.addRelatedInfo(newDiagnosticForNode(implementation, .the_call_would_have_succeeded_against_this_implementation_but_implementation_signatures_of_overloads_are_not_externally_visible))
                    }
                }
            }
        }
    }

    func getArgumentArityError(_ node: Node, _ signatures: Slice<Signature>, _ args: Slice<Node>, _ headMessage: Message!) -> Diagnostic! {
        let spreadIndex = getSpreadArgumentIndex(args)
        if spreadIndex > -1 {
            return newDiagnosticForNode(args[spreadIndex], .a_spread_argument_must_either_have_a_tuple_type_or_be_passed_to_a_rest_parameter)
        }
        var minCount = Int.max  // smallest parameter count
        var maxCount = Int.min  // largest parameter count
        var maxBelow = Int.min  // largest parameter count that is smaller than the number of arguments
        var minAbove = Int.max  // smallest parameter count that is larger than the number of arguments
        var closestSignature: Signature = .none
        for sig in signatures {
            let minParameter = getMinArgumentCount(sig)
            let maxParameter = getParameterCount(sig)
            // smallest/largest parameter counts
            if minParameter < minCount {
                minCount = minParameter
                closestSignature = sig
            }
            maxCount = max(maxCount, maxParameter)
            // shortest parameter count *longer than the call*/longest parameter count *shorter than the call*
            if minParameter < args.count && minParameter > maxBelow {
                maxBelow = minParameter
            }
            if args.count < maxParameter && maxParameter < minAbove {
                minAbove = maxParameter
            }
        }
        let hasRestParameter = signatures.some(hasEffectiveRestParameter)
        var parameterRange: Text = .none
        if hasRestParameter {
            parameterRange = Text(number: minCount)
        } else if minCount < maxCount {
            parameterRange = Text(number: minCount) + Text("-") + Text(number: maxCount)
        } else {
            parameterRange = Text(number: minCount)
        }
        let isVoidPromiseError = !hasRestParameter && parameterRange == "1" && args.isEmpty && isPromiseResolveArityError(node)
        let errorNode = getErrorNodeForCallNode(node)
        if isVoidPromiseError && node.isInJavaScriptFile {
            return newDiagnosticForNode(errorNode, .expected_1_argument_but_got_0_new_Promise_needs_a_JSDoc_hint_to_produce_a_resolve_that_can_be_called_without_arguments)
        }
        var message: Message!
        if node.kind == .decorator {
            if hasRestParameter {
                message = .the_runtime_will_invoke_the_decorator_with_1_arguments_but_the_decorator_expects_at_least_0
            } else {
                message = .the_runtime_will_invoke_the_decorator_with_1_arguments_but_the_decorator_expects_0
            }
        } else if hasRestParameter {
            message = .expected_at_least_0_arguments_but_got_1
        } else if isVoidPromiseError {
            message = .expected_0_arguments_but_got_1_Did_you_forget_to_include_void_in_your_type_argument_to_Promise
        } else {
            message = .expected_0_arguments_but_got_1
        }
        if minCount < args.count && args.count < maxCount {
            // between min and max, but with no matching overload
            var diagnostic: Diagnostic! = newDiagnosticForNode(errorNode, .no_overload_expects_0_arguments_but_overloads_do_exist_that_expect_either_1_or_2_arguments, [.number(args.count), .number(maxBelow), .number(minAbove)])
            if headMessage != nil {
                diagnostic = newDiagnosticChain(diagnostic, headMessage)
            }
            return diagnostic
        } else if args.count < minCount {
            // too short: put the error span on the call expression, not any of the args
            var diagnostic: Diagnostic! = newDiagnosticForNode(errorNode, message, [.string(parameterRange), .number(args.count)])
            if headMessage != nil {
                diagnostic = newDiagnosticChain(diagnostic, headMessage)
            }
            var parameter: Node = .none
            if closestSignature.exists && closestSignature.declaration.exists {
                parameter = closestSignature.declaration.parameters.nodes.element(at: args.count + (closestSignature.thisParameter.exists ? 1 : 0))
            }
            if parameter.exists {
                var related: Diagnostic!
                if isBindingPattern(parameter.name) {
                    related = newDiagnosticForNode(parameter, .an_argument_matching_this_binding_pattern_was_not_provided)
                } else if isRestParameter(parameter) {
                    related = newDiagnosticForNode(parameter, .arguments_for_the_rest_parameter_0_were_not_provided, [.string(parameter.name.text)])
                } else {
                    related = newDiagnosticForNode(parameter, .an_argument_for_0_was_not_provided, [.string(parameter.name.text)])
                }
                diagnostic.addRelatedInfo(related)
            }
            return diagnostic
        } else {
            // Guard against out-of-bounds access when maxCount >= len(args).
            // This can happen when we reach this fallback error path but the argument
            // count actually matches the parameter count (e.g., due to trailing commas
            // causing signature resolution to fail for other reasons).
            if maxCount >= args.count {
                var diagnostic: Diagnostic! = newDiagnosticForNode(errorNode, message, [.string(parameterRange), .number(args.count)])
                if headMessage != nil {
                    diagnostic = newDiagnosticChain(diagnostic, headMessage)
                }
                return diagnostic
            }
            let sourceFile = node.sourceFile
            var pos = args[maxCount].pos
            var end = args[args.count - 1].end
            if end == pos {
                end += 1
            }
            pos = skipTrivia(sourceFile.source, pos)
            if end < pos {
                end = pos
            }
            var diagnostic: Diagnostic! = newDiagnostic(sourceFile, TextRange(pos, end), message, [.string(parameterRange), .number(args.count)])
            if headMessage != nil {
                diagnostic = newDiagnosticChain(diagnostic, headMessage)
            }
            return diagnostic
        }
    }

    func isPromiseResolveArityError(_ node: Node) -> Bool {
        if !(node.kind == .callExpression) || !(node.expression.kind == .identifier) {
            return false
        }
        let symbol = resolveName(node.expression, node.expression.text, .value, nil, false, false)
        if symbol.isNone {
            return false
        }
        let decl = symbol.valueDeclaration
        if decl.isNone || !(decl.kind == .parameter) || !isFunctionExpressionOrArrowFunction(decl.parent) || !(decl.parent.parent.kind == .newExpression) || !(decl.parent.parent.expression.kind == .identifier) {
            return false
        }
        let globalPromiseSymbol = getGlobalPromiseConstructorSymbolOrNil()
        if globalPromiseSymbol.isNone {
            return false
        }
        let constructorSymbol = getResolvedSymbol(decl.parent.parent.expression)
        return constructorSymbol == globalPromiseSymbol
    }

    func getTypeArgumentArityError(_ node: Node, _ signatures: Slice<Signature>, _ typeArguments: Slice<Node>, _ headMessage: Message!) -> Diagnostic! {
        var diagnostic: Diagnostic!
        let argCount = typeArguments.count
        let sourceFile = node.sourceFile
        let typeArgumentList = node.typeArguments
        let loc = TextRange(skipTrivia(sourceFile.source, typeArgumentList.loc.pos), typeArgumentList.loc.end)
        if signatures.count == 1 {
            // No overloads exist
            let sig = signatures[0]
            let minCount = getMinTypeArgumentCount(sig.typeParameters)
            let maxCount = sig.typeParameters.count
            var expected = Text(number: minCount)
            if minCount < maxCount {
                expected = expected + Text("-") + Text(number: maxCount)
            }
            diagnostic = newDiagnostic(sourceFile, loc, .expected_0_type_arguments_but_got_1, [.string(expected), .number(argCount)])
        } else {
            // Overloads exist
            var belowArgCount = Int.min
            var aboveArgCount = Int.max
            for sig in signatures {
                let minCount = getMinTypeArgumentCount(sig.typeParameters)
                let maxCount = sig.typeParameters.count
                if minCount > argCount {
                    aboveArgCount = min(aboveArgCount, minCount)
                } else if maxCount < argCount {
                    belowArgCount = max(belowArgCount, maxCount)
                }
            }
            if belowArgCount != Int.min && aboveArgCount != Int.max {
                diagnostic = newDiagnostic(sourceFile, loc, .no_overload_expects_0_type_arguments_but_overloads_do_exist_that_expect_either_1_or_2_type_arguments, [.number(argCount), .number(belowArgCount), .number(aboveArgCount)])
            } else {
                diagnostic = newDiagnostic(sourceFile, loc, .expected_0_type_arguments_but_got_1, [.number(belowArgCount == Int.min ? aboveArgCount : belowArgCount), .number(argCount)])
            }
        }
        if headMessage != nil {
            diagnostic = newDiagnosticChain(diagnostic, headMessage)
        }
        return diagnostic
    }

    func reportCannotInvokePossiblyNullOrUndefinedError(_ node: Node, _ facts: TypeFacts) {
        error(node, facts.has(.isUndefined) ? (facts.has(.isNull) ? .cannot_invoke_an_object_which_is_possibly_null_or_undefined : .cannot_invoke_an_object_which_is_possibly_undefined) : .cannot_invoke_an_object_which_is_possibly_null)
    }

    @discardableResult
    func resolveUntypedCall(_ node: Node) -> Signature {
        if callLikeExpressionMayHaveTypeArguments(node) {
            // Check type arguments even though we will give an error that untyped calls may not accept type arguments.
            // This gets us diagnostics for the type arguments and marks them as referenced.
            checkSourceElements(node.typeArguments.nodes)
        }
        switch node.kind {
        case .taggedTemplateExpression:
            checkExpression(node.asTaggedTemplateExpression.template)
        case .jsxOpeningElement, .jsxSelfClosingElement:
            checkExpression(node.attributes)
        case .binaryExpression:
            checkExpression(node.asBinaryExpression.left)
        case .callExpression, .newExpression:
            for argument in node.arguments.nodes {
                checkExpression(argument)
            }
        default:
            break
        }
        return anySignature
    }

    func resolveErrorCall(_ node: Node) -> Signature {
        resolveUntypedCall(node)
        return unknownSignature
    }

    /**
     * TS 1.0 spec: 4.12
     * If FuncExpr is of type Any, or of an object type that has no call or construct signatures
     * but is a subtype of the Function interface, the call is an untyped function call.
     */
    func isUntypedFunctionCall(_ funcType: Type, _ apparentFuncType: Type, _ numCallSignatures: Int, _ numConstructSignatures: Int) -> Bool {
        // We exclude union types because we may have a union of function types that happen to have no common signatures.
        return isTypeAny(funcType) || isTypeAny(apparentFuncType) && funcType.flags.has(.typeParameter) || numCallSignatures == 0 && numConstructSignatures == 0 && !apparentFuncType.flags.has(.union) && !getReducedType(apparentFuncType).flags.has(.never) && isTypeAssignableTo(funcType, globalFunctionType)
    }

    func invocationErrorDetails(_ errorTarget: Node, _ apparentType: Type, _ kind: SignatureKind) -> Diagnostic! {
        var diagnostic: Diagnostic!
        let isCall = kind == .call
        let awaitedType = getAwaitedType(apparentType)
        let maybeMissingAwait = awaitedType.exists && !getSignaturesOfType(awaitedType, kind).isEmpty
        var target = errorTarget
        if errorTarget.kind == .propertyAccessExpression && errorTarget.parent.kind == .callExpression {
            target = errorTarget.name
        }
        if apparentType.flags.has(.union) {
            let types = apparentType.types
            var hasSignatures = false
            for constituent in types {
                let signatures = getSignaturesOfType(constituent, kind)
                if !signatures.isEmpty {
                    hasSignatures = true
                    if diagnostic != nil {
                        // Bail early if we already have an error, no chance of "No constituent of type is callable"
                        break
                    }
                } else {
                    // Error on the first non callable constituent only
                    if diagnostic == nil {
                        diagnostic = newDiagnosticForNode(target, isCall ? .type_0_has_no_call_signatures : .type_0_has_no_construct_signatures, [.string(typeToString(constituent))])
                        diagnostic = newDiagnosticChainForNode(diagnostic, target, isCall ? .not_all_constituents_of_type_0_are_callable : .not_all_constituents_of_type_0_are_constructable, [.string(typeToString(apparentType))])
                    }
                    if hasSignatures {
                        // Bail early if we already found a signature, no chance of "No constituent of type is callable"
                        break
                    }
                }
            }
            if !hasSignatures {
                diagnostic = newDiagnosticForNode(target, isCall ? .no_constituent_of_type_0_is_callable : .no_constituent_of_type_0_is_constructable, [.string(typeToString(apparentType))])
            }
            if diagnostic == nil {
                diagnostic = newDiagnosticForNode(target, isCall ? .each_member_of_the_union_type_0_has_signatures_but_none_of_those_signatures_are_compatible_with_each_other : .each_member_of_the_union_type_0_has_construct_signatures_but_none_of_those_signatures_are_compatible_with_each_other, [.string(typeToString(apparentType))])
            }
        } else {
            diagnostic = newDiagnosticChainForNode(diagnostic, target, isCall ? .type_0_has_no_call_signatures : .type_0_has_no_construct_signatures, [.string(typeToString(apparentType))])
        }
        var headMessage: Message! = isCall ? .this_expression_is_not_callable : .this_expression_is_not_constructable
        // Diagnose get accessors incorrectly called as functions
        if errorTarget.parent.kind == .callExpression && errorTarget.parent.arguments.nodes.isEmpty {
            let resolvedSymbol = getResolvedSymbolOrNil(errorTarget)
            if resolvedSymbol.exists && resolvedSymbol.flags.has(.getAccessor) {
                headMessage = .this_expression_is_not_callable_because_it_is_a_get_accessor_Did_you_mean_to_use_it_without
            }
        }
        diagnostic = newDiagnosticChainForNode(diagnostic, target, headMessage)
        if maybeMissingAwait {
            diagnostic.addRelatedInfo(newDiagnosticForNode(errorTarget, .did_you_forget_to_use_await))
        }
        return diagnostic
    }

    func invocationError(_ errorTarget: Node, _ apparentType: Type, _ kind: SignatureKind, _ relatedInformation: Diagnostic!) {
        var diagnostic: Diagnostic! = invocationErrorDetails(errorTarget, apparentType, kind)
        if relatedInformation != nil {
            diagnostic.addRelatedInfo(relatedInformation)
        }
        diagnostic = addDiagnostic(diagnostic)
        invocationErrorRecovery(apparentType, kind, diagnostic)
    }

    func invocationErrorRecovery(_ apparentType: Type, _ kind: SignatureKind, _ diagnostic: Diagnostic!) {
        if apparentType.symbol.isNone {
            return
        }
        let importNode = exportTypeLinks.get(apparentType.symbol).originatingImport
        // Create a diagnostic on the originating import if possible onto which we can attach a quickfix
        //  An import call expression cannot be rewritten into another form to correct the error - the only solution is to use `.default` at the use-site
        if importNode.exists && !isImportCall(importNode) {
            let sigs = getSignaturesOfType(getTypeOfSymbol(exportTypeLinks.get(apparentType.symbol).target), kind)
            if sigs.isEmpty {
                return
            }
            diagnostic.addRelatedInfo(newDiagnosticForNode(importNode, .type_originates_at_this_import_A_namespace_style_import_cannot_be_called_or_constructed_and_will_cause_a_failure_at_runtime_Consider_using_a_default_import_or_import_require_here_instead))
        }
    }

    func isGenericFunctionReturningFunction(_ signature: Signature) -> Bool {
        return !signature.typeParameters.isEmpty && isFunctionType(getReturnTypeOfSignature(signature))
    }

    func skippedGenericFunction(_ node: Node, _ checkMode: CheckMode) {
        if checkMode.has(.inferential) {
            // We have skipped a generic function during inferential typing. Obtain the inference context and
            // indicate this has occurred such that we know a second pass of inference is be needed.
            let context = getInferenceContext(node)
            context.flags |= .skippedGenericFunction
        }
    }

    func checkTaggedTemplateExpression(_ node: Node) -> Type {
        if !checkGrammarTaggedTemplateChain(node.asTaggedTemplateExpression) {
            checkGrammarTypeArguments(node, node.typeArguments)
        }
        let signature = getResolvedSignature(node, nil, .normal)
        checkDeprecatedSignature(signature, node)
        return getReturnTypeOfSignature(signature)
    }

    func checkParenthesizedExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        return checkExpressionEx(node.expression, checkMode)
    }
}
