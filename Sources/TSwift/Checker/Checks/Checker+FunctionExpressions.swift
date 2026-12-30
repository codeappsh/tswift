extension Checker {
    func checkClassExpression(_ node: Node) -> Type {
        checkClassLikeDeclaration(node)
        checkNodeDeferred(node)
        checkClassExpressionExternalHelpers(node)
        return getTypeOfSymbol(getSymbolOfDeclaration(node))
    }

    func getFirstTransformableStaticClassElement(_ node: Node) -> Node {
        let willTransformStaticElementsOfDecoratedClass = !legacyDecorators && languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators && classOrConstructorParameterIsDecorated(false, node)
        let willTransformPrivateElementsOrClassStaticBlocks = languageVersion < languageFeatureMinimumTarget.privateNamesAndClassStaticBlocks || languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators
        let willTransformInitializers = !emitStandardClassFields
        if willTransformStaticElementsOfDecoratedClass || willTransformPrivateElementsOrClassStaticBlocks {
            for member in node.members.nodes {
                if willTransformStaticElementsOfDecoratedClass && classElementOrClassElementParameterIsDecorated(false, member, node) {
                    if case let firstDecorator = node.decorators.first, firstDecorator.exists {
                        return firstDecorator
                    }
                    return node
                } else if willTransformPrivateElementsOrClassStaticBlocks {
                    if member.kind == .classStaticBlockDeclaration {
                        return member
                    } else if isStatic(member) && (isPrivateIdentifierClassElementDeclaration(member) || willTransformInitializers && isInitializedProperty(member)) {
                        return member
                    }
                }
            }
        }
        return .none
    }

    func checkClassExpressionExternalHelpers(_ node: Node) {
        if node.name.exists {
            return
        }
        let parent = walkUpOuterExpressions(node)
        if !isNamedEvaluationSource(parent) {
            return
        }
        let willTransformESDecorators = !legacyDecorators && languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators
        var location: Node = .none
        if willTransformESDecorators && classOrConstructorParameterIsDecorated(false, node) {
            location = node
            if case let firstDecorator = node.decorators.first, firstDecorator.exists {
                location = firstDecorator
            }
        } else {
            location = getFirstTransformableStaticClassElement(node)
        }
        if location.exists {
            checkExternalEmitHelpers(location, .setFunctionName)
            if (parent.kind == .propertyAssignment || parent.kind == .propertyDeclaration || parent.kind == .bindingElement) && parent.name.kind == .computedPropertyName {
                checkExternalEmitHelpers(location, .propKey)
            }
        }
    }

    func checkClassExpressionDeferred(_ node: Node) {
        checkSourceElements(node.members.nodes)
        checkConstructorDeclaredProperties(node)
        registerForUnusedIdentifiersCheck(node)
    }

    func checkFunctionExpressionOrObjectLiteralMethod(_ node: Node, _ checkMode: CheckMode) -> Type {
        checkNodeDeferred(node)
        if node.functionLikeData.fullSignature.exists {
            checkSourceElement(node.functionLikeData.fullSignature)
        }
        if node.kind == .functionExpression {
            checkCollisionsForDeclarationName(node, node.name)
        }
        if checkMode.has(.skipContextSensitive) && isContextSensitive(node) {
            // Skip parameters, return signature with return type that retains noncontextual parts so inferences can still be drawn in an early stage
            if node.type.isNone && !hasContextSensitiveParameters(node) {
                // Return plain anyFunctionType if there is no possibility we'll make inferences from the return type
                let contextualSignature = getContextualSignature(node)
                if contextualSignature.exists && couldContainTypeVariables(getReturnTypeOfSignature(contextualSignature)) {
                    if case let (cached, ok) = contextFreeTypes.lookup(node), ok {
                        return cached
                    }
                    let returnType = getReturnTypeFromBody(node, checkMode)
                    let returnOnlySignature = newSignature(.isNonInferrable, .none, .none, .none, .none, returnType, .none, 0)
                    let returnOnlyType = newAnonymousType(node.symbol, .none, .of(returnOnlySignature), .none, .none)
                    returnOnlyType.objectFlags |= .nonInferrableType
                    contextFreeTypes[node] = returnOnlyType
                    return returnOnlyType
                }
            }
            return anyFunctionType
        }
        // Grammar checking
        let hasGrammarError = checkGrammarFunctionLikeDeclaration(node)
        if !hasGrammarError && node.kind == .functionExpression {
            checkGrammarForGenerator(node)
        }
        if node.functionLikeData.fullSignature.exists {
            if getContextualCallSignature(getTypeFromTypeNode(node.functionLikeData.fullSignature), node).isNone {
                error(node.functionLikeData.fullSignature, .a_JSDoc_type_tag_on_a_function_must_have_a_signature_with_the_correct_number_of_arguments)
            }
        }
        contextuallyCheckFunctionExpressionOrObjectLiteralMethod(node, checkMode)
        return getTypeOfSymbol(getSymbolOfDeclaration(node))
    }

    func contextuallyCheckFunctionExpressionOrObjectLiteralMethod(_ node: Node, _ checkMode: CheckMode) {
        let links = nodeLinks.get(node)
        // Check if function expression is contextually typed and assign parameter types if so.
        if !links.flags.has(.contextChecked) {
            let contextualSignature = getContextualSignature(node)
            // If a type check is started at a function expression that is an argument of a function call, obtaining the
            // contextual type may recursively get back to here during overload resolution of the call. If so, we will have
            // already assigned contextual types.
            if !links.flags.has(.contextChecked) {
                links.flags |= .contextChecked
                let signature = getSignaturesOfType(getTypeOfSymbol(getSymbolOfDeclaration(node)), .call).first
                if signature.isNone {
                    return
                }
                if isContextSensitive(node) {
                    if contextualSignature.exists {
                        let inferenceContext = getInferenceContext(node)
                        var instantiatedContextualSignature: Signature = .none
                        if checkMode.has(.inferential) {
                            inferFromAnnotatedParametersAndReturn(signature, contextualSignature, inferenceContext)
                            let restType = getEffectiveRestType(contextualSignature)
                            if restType.exists && restType.flags.has(.typeParameter) {
                                instantiatedContextualSignature = instantiateSignature(contextualSignature, inferenceContext.nonFixingMapper)
                            }
                        }
                        if instantiatedContextualSignature.isNone {
                            if inferenceContext.exists {
                                instantiatedContextualSignature = instantiateSignature(contextualSignature, inferenceContext.mapper)
                            } else {
                                instantiatedContextualSignature = contextualSignature
                            }
                        }
                        assignContextualParameterTypes(signature, instantiatedContextualSignature)
                    } else {
                        // Force resolution of all parameter types such that the absence of a contextual type is consistently reflected.
                        assignNonContextualParameterTypes(signature)
                    }
                } else if contextualSignature.exists && node.typeParameters.nodes.isNone && contextualSignature.parameters.count > node.parameters.nodes.count {
                    let inferenceContext = getInferenceContext(node)
                    if checkMode.has(.inferential) {
                        inferFromAnnotatedParametersAndReturn(signature, contextualSignature, inferenceContext)
                    }
                }
                if contextualSignature.exists && getReturnTypeFromAnnotation(node).isNone && signature.returnType.isNone {
                    // resolvedReturnType is cached indefinitely, so the return type here has to be computed without CheckModeSkipContextSensitive;
                    // otherwise anyFunctionType could leak as part of the computed (and cached) return type.
                    let returnType = getReturnTypeFromBody(node, checkMode & ~.skipContextSensitive)
                    if signature.returnType.isNone {
                        signature.returnType = returnType
                    }
                }
                checkSignatureDeclaration(node)
            }
        }
    }

    func checkFunctionExpressionOrObjectLiteralMethodDeferred(_ node: Node) {
        let functionFlags = getFunctionFlags(node)
        let returnType = getReturnTypeFromAnnotation(node)
        checkAllCodePathsInNonVoidFunctionReturnOrThrow(node, returnType)
        let body = node.body
        if body.exists {
            if node.type.isNone {
                // There are some checks that are only performed in getReturnTypeFromBody, that may produce errors
                // we need. An example is the noImplicitAny errors resulting from widening the return expression
                // of a function. Because checking of function expression bodies is deferred, there was never an
                // appropriate time to do this during the main walk of the file (see the comment at the top of
                // checkFunctionExpressionBodies). So it must be done now.
                getReturnTypeOfSignature(getSignatureFromDeclaration(node))
            }
            if body.kind == .block {
                checkSourceElement(body)
            } else {
                // From within an async function you can return either a non-promise value or a promise. Any
                // Promise/A+ compatible implementation will always assimilate any foreign promise, so we
                // should not be checking assignability of a promise to the return type. Instead, we need to
                // check assignability of the awaited type of the expression body against the promised type of
                // its return type annotation.
                let exprType = checkExpression(body)
                if returnType.exists {
                    let returnOrPromisedType = unwrapReturnType(returnType, functionFlags)
                    if returnOrPromisedType.exists {
                        checkReturnExpression(node, returnOrPromisedType, body, body, exprType, false)
                    }
                }
            }
        }
    }

    func inferFromAnnotatedParametersAndReturn(_ sig: Signature, _ context: Signature, _ inferenceContext: InferenceContext) {
        let length = sig.parameters.count - (signatureHasRestParameter(sig) ? 1 : 0)
        for i in 0..<length {
            let declaration = sig.parameters[i].valueDeclaration
            let typeNode = declaration.type
            if typeNode.exists {
                let source = addOptionalityEx(getTypeFromTypeNode(typeNode), false, isOptionalDeclaration(declaration))
                let target = getTypeAtPosition(context, i)
                inferTypes(inferenceContext.inferences, source, target, .none, false)
            }
        }
        if case let declaration = sig.declaration, declaration.exists {
            if case let returnTypeNode = declaration.type, returnTypeNode.exists {
                let source = getTypeFromTypeNode(returnTypeNode)
                let target = getReturnTypeOfSignature(context)
                inferTypes(inferenceContext.inferences, source, target, .none, false)
            }
        }
    }

    // Return the contextual signature for a given expression node. A contextual type provides a
    // contextual signature if it has a single call signature and if that call signature is non-generic.
    // If the contextual type is a union type, get the signature from each type possible and if they are
    // all identical ignoring their return type, the result is same signature but with return type as
    // union type of return types from these signatures
    func getContextualSignature(_ node: Node) -> Signature {
        let t = getApparentTypeOfContextualType(node, .signature)
        if t.isNone {
            return .none
        }
        if !t.flags.has(.union) {
            return getContextualCallSignature(t, node)
        }
        var signatureList: Slice<Signature> = .none
        let types = t.types
        for current in types {
            let signature = getContextualCallSignature(current, node)
            if signature.exists {
                if !signatureList.isEmpty && compareSignaturesIdentical(signatureList[0], signature, false, true, true, compareTypesIdentical) == .false {
                    // Signatures aren't identical, do not use
                    return .none
                }
                // Use this signature for contextual union signature
                signatureList.append(signature)
            }
        }
        switch signatureList.count {
        case 0:
            return .none
        case 1:
            return signatureList[0]
        default:
            break
        }
        // Result is union of signatures collected (return type is union of return types of this signature set)
        return createUnionSignature(signatureList[0], signatureList)
    }

    func createUnionSignature(_ sig: Signature, _ unionSignatures: Slice<Signature>) -> Signature {
        let result = cloneSignature(sig)
        result.composite = CompositeSignature.make(isUnion: true, signatures: unionSignatures)
        result.target = .none
        result.mapper = .none
        return result
    }

    // If the given type is an object or union type with a single signature, and if that signature has at
    // least as many parameters as the given function, return the signature. Otherwise return undefined.
    func getContextualCallSignature(_ t: Type, _ node: Node) -> Signature {
        let signatures = getSignaturesOfType(t, .call)
        let applicableByArity = signatures.filtered({ s in !isAritySmaller(s, node) })
        if applicableByArity.count == 1 {
            return applicableByArity[0]
        }
        return getIntersectedSignatures(applicableByArity)
    }

    func getIntersectedSignatures(_ signatures: Slice<Signature>) -> Signature {
        if !noImplicitAny {
            return .none
        }
        var combined: Signature = .none
        for sig in signatures {
            if combined == sig || combined.isNone {
                combined = sig
            } else if compareTypeParametersIdentical(combined.typeParameters, sig.typeParameters) {
                combined = combineUnionOrIntersectionMemberSignatures(combined, sig, false)
            } else {
                return .none
            }
        }
        return combined
    }

    /** If the contextual signature has fewer parameters than the function expression, do not use it */
    func isAritySmaller(_ signature: Signature, _ target: Node) -> Bool {
        let parameters = target.parameters.nodes
        var targetParameterCount = 0
        while targetParameterCount < parameters.count {
            let param = parameters[targetParameterCount]
            if param.initializer.exists || param.questionToken.exists || hasDotDotDotToken(param) {
                break
            }
            targetParameterCount += 1
        }
        if !parameters.isEmpty && isThisParameter(parameters[0]) {
            targetParameterCount -= 1
        }
        return !hasEffectiveRestParameter(signature) && getParameterCount(signature) < targetParameterCount
    }

    func assignContextualParameterTypes(_ sig: Signature, _ context: Signature) {
        if !context.typeParameters.isEmpty {
            if !sig.typeParameters.isEmpty {
                // This signature has already has a contextual inference performed and cached on it
                return
            }
            sig.typeParameters = context.typeParameters
        }
        if context.thisParameter.exists {
            let parameter = sig.thisParameter
            if parameter.isNone || parameter.valueDeclaration.exists && parameter.valueDeclaration.type.isNone {
                if parameter.isNone {
                    sig.thisParameter = createSymbolWithType(context.thisParameter, .none)
                }
                assignParameterType(sig.thisParameter, getTypeOfSymbol(context.thisParameter))
            }
        }
        let length = sig.parameters.count - (signatureHasRestParameter(sig) ? 1 : 0)
        for i in 0..<length {
            let parameter = sig.parameters[i]
            let declaration = parameter.valueDeclaration
            if declaration.type.isNone {
                var t = tryGetTypeAtPosition(context, i)
                if t.exists && declaration.initializer.exists {
                    var initializerType = checkDeclarationInitializer(declaration, .normal, .none)
                    if !isTypeAssignableTo(initializerType, t) {
                        initializerType = widenTypeInferredFromInitializer(declaration, initializerType)
                        if isTypeAssignableTo(t, initializerType) {
                            t = initializerType
                        }
                    }
                }
                assignParameterType(parameter, t)
            }
        }
        if signatureHasRestParameter(sig) {
            // parameter might be a transient symbol generated by use of `arguments` in the function body.
            let parameter = sig.parameters.last
            if parameter.valueDeclaration.exists && parameter.valueDeclaration.type.isNone || parameter.valueDeclaration.isNone && parameter.checkFlags.has(.deferredType) {
                let contextualParameterType = getRestTypeAtPosition(context, length, false)
                assignParameterType(parameter, contextualParameterType)
            }
        }
    }

    func assignNonContextualParameterTypes(_ signature: Signature) {
        if signature.thisParameter.exists {
            assignParameterType(signature.thisParameter, .none)
        }
        for parameter in signature.parameters {
            assignParameterType(parameter, .none)
        }
    }

    func assignParameterType(_ parameter: Symbol, _ contextualType: Type) {
        let links = valueSymbolLinks.get(parameter)
        if links.resolvedType.exists {
            return
        }
        let declaration = parameter.valueDeclaration
        var t = contextualType
        if t.isNone {
            if declaration.exists {
                t = getWidenedTypeForVariableLikeDeclaration(declaration, true)
            } else {
                t = getTypeOfSymbol(parameter)
            }
        }
        links.resolvedType = addOptionalityEx(t, false, declaration.exists && declaration.initializer.isNone && isOptionalDeclaration(declaration))
        if declaration.exists && !(declaration.name.kind == .identifier) {
            // if inference didn't come up with anything but unknown, fall back to the binding pattern if present.
            if links.resolvedType == unknownType {
                links.resolvedType = getTypeFromBindingPattern(declaration.name, false, false)
            }
            assignBindingElementTypes(declaration.name, links.resolvedType)
        }
    }

    // When contextual typing assigns a type to a parameter that contains a binding pattern, we also need to push
    // the destructured type into the contained binding elements.
    func assignBindingElementTypes(_ pattern: Node, _ parentType: Type) {
        for element in pattern.elements.nodes {
            let name = element.name
            if name.exists {
                let t = getBindingElementTypeFromParentType(element, parentType, false)
                if name.kind == .identifier {
                    valueSymbolLinks.get(getSymbolOfDeclaration(element)).resolvedType = t
                } else {
                    assignBindingElementTypes(name, t)
                }
            }
        }
    }

    func checkCollisionsForDeclarationName(_ node: Node, _ name: Node) {
        if name.isNone {
            return
        }
        checkCollisionWithRequireExportsInGeneratedCode(node, name)
        checkCollisionWithGlobalObjectInGeneratedCode(node, name)
        checkCollisionWithGlobalPromiseInGeneratedCode(node, name)
        recordPotentialCollisionWithWeakMapSetInGeneratedCode(node, name)
        recordPotentialCollisionWithReflectInGeneratedCode(node, name)
        if node.isClassLike {
            checkTypeNameIsReserved(name, .class_name_cannot_be_0)
            if !node.flags.has(.ambient) {
                checkClassNameCollisionWithObject(name)
            }
        } else if node.kind == .enumDeclaration {
            checkTypeNameIsReserved(name, .enum_name_cannot_be_0)
        }
    }

    func checkCollisionWithRequireExportsInGeneratedCode(_ node: Node, _ name: Node) {
        // No need to check for require or exports for ES6 modules and later
        if program.getEmitModuleFormatOfFile(node.sourceFile) >= .es2015 {
            return
        }
        if name.isNone || !needCollisionCheckForIdentifier(node, name, SymbolName.require) && !needCollisionCheckForIdentifier(node, name, SymbolName.exports) {
            return
        }
        // Uninstantiated modules shouldnt do this check
        if node.kind == .moduleDeclaration && getModuleInstanceState(node) != .instantiated {
            return
        }
        // In case of variable declaration, node.parent is variable statement so look at the variable statement's parent
        let parent = getDeclarationContainer(node)
        if parent.kind == .sourceFile && isExternalOrCommonJSModule(parent.asSourceFile) {
            // If the declaration happens to be in external module, report error that require and exports are reserved keywords
            errorSkippedOnNoEmit(name, .duplicate_identifier_0_Compiler_reserves_name_1_in_top_level_scope_of_a_module, [.string(declarationNameToString(name)), .string(declarationNameToString(name))])
        }
    }

    func checkCollisionWithGlobalObjectInGeneratedCode(_ node: Node, _ name: Node) {
        if name.isNone || node.isClassLike || !needCollisionCheckForIdentifier(node, name, SymbolName.objectClass) {
            return
        }
        // Uninstantiated modules shouldn't do this check
        if node.kind == .moduleDeclaration && getModuleInstanceState(node) != .instantiated {
            return
        }
        // In case of variable declaration, node.parent is variable statement so look at the variable statement's parent
        let parent = getDeclarationContainer(node)
        if parent.kind == .sourceFile && isExternalOrCommonJSModule(parent.asSourceFile) && program.getEmitModuleFormatOfFile(parent.asSourceFile) == .commonJS {
            // If the declaration happens to be in external module, report error that Object is a reserved identifier.
            errorSkippedOnNoEmit(name, .duplicate_identifier_0_Compiler_reserves_name_1_in_top_level_scope_of_a_module, [.string(declarationNameToString(name)), .string(declarationNameToString(name))])
        }
    }

    func needCollisionCheckForIdentifier(_ node: Node, _ identifier: Node, _ name: Text) -> Bool {
        if identifier.exists && identifier.text != name {
            return false
        }
        switch node.kind {
        case .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .getAccessor, .setAccessor, .propertyAssignment:
            // it is ok to have member named '_super', '_this', `Promise`, etc. - member access is always qualified
            return false
        default:
            break
        }
        if node.flags.has(.ambient) {
            // ambient context - no codegen impact
            return false
        }
        if node.kind == .importClause || node.kind == .importEqualsDeclaration || node.kind == .importSpecifier {
            // type-only imports do not require collision checks against runtime values.
            if isTypeOnlyImportOrExportDeclaration(node) {
                return false
            }
        }
        let root = node.rootDeclaration
        if root.kind == .parameter && root.parent.body.isMissing {
            // just an overload - no codegen impact
            return false
        }
        return true
    }

    func setNodeLinksForPrivateIdentifierScope(_ node: Node) {
        if case let name = node.name, name.kind == .privateIdentifier {
            if languageVersion < languageFeatureMinimumTarget.privateNamesAndClassStaticBlocks || languageVersion < languageFeatureMinimumTarget.classAndClassElementDecorators || !compilerOptions.getUseDefineForClassFields() {
                var lexicalScope = getEnclosingBlockScopeContainer(node)
                while lexicalScope.exists {
                    nodeLinks.get(lexicalScope).flags |= .containsClassWithPrivateIdentifiers
                    lexicalScope = getEnclosingBlockScopeContainer(lexicalScope)
                }
            }
        }
    }

    func recordPotentialCollisionWithWeakMapSetInGeneratedCode(_ node: Node, _ name: Node) {
        if languageVersion <= .es2021 && (needCollisionCheckForIdentifier(node, name, Text("WeakMap")) || needCollisionCheckForIdentifier(node, name, Text("WeakSet"))) {
            addDeferredDiagnostic({ [self] in
                checkWeakMapSetCollision(node)
            })
        }
    }

    func checkWeakMapSetCollision(_ node: Node) {
        let enclosingBlockScope = getEnclosingBlockScopeContainer(node)
        if nodeLinks.get(enclosingBlockScope).flags.has(.containsClassWithPrivateIdentifiers) {
            let name = node.name
            if name.exists && name.kind == .identifier {
                errorSkippedOnNoEmit(node, .compiler_reserves_name_0_when_emitting_private_identifier_downlevel, [.string(name.text)])
            }
        }
    }

    func checkCollisionWithGlobalPromiseInGeneratedCode(_ node: Node, _ name: Node) {
        if name.isNone || languageVersion >= .es2017 || !needCollisionCheckForIdentifier(node, name, SymbolName.promise) {
            return
        }
        // Uninstantiated modules shouldn't do this check
        if node.kind == .moduleDeclaration && getModuleInstanceState(node) != .instantiated {
            return
        }
        // In case of variable declaration, node.parent is variable statement so look at the variable statement's parent
        let parent = getDeclarationContainer(node)
        if parent.kind == .sourceFile && isExternalOrCommonJSModule(parent.asSourceFile) && parent.flags.has(.hasAsyncFunctions) {
            // If the declaration happens to be in external module, report error that Promise is a reserved identifier.
            errorSkippedOnNoEmit(name, .duplicate_identifier_0_Compiler_reserves_name_1_in_top_level_scope_of_a_module_containing_async_functions, [.string(declarationNameToString(name)), .string(declarationNameToString(name))])
        }
    }

    func recordPotentialCollisionWithReflectInGeneratedCode(_ node: Node, _ name: Node) {
        if name.exists && languageVersion <= .es2021 && needCollisionCheckForIdentifier(node, name, Text("Reflect")) {
            addDeferredDiagnostic({ [self] in
                checkReflectCollision(node)
            })
        }
    }

    func checkReflectCollision(_ node: Node) {
        var hasCollision = false
        if node.kind == .classExpression {
            // ClassExpression names don't contribute to their containers, but do matter for any of their block-scoped members.
            for member in node.members.nodes {
                if nodeLinks.get(member).flags.has(.containsSuperPropertyInStaticInitializer) {
                    hasCollision = true
                    break
                }
            }
        } else if node.kind == .functionExpression {
            // FunctionExpression names don't contribute to their containers, but do matter for their contents
            if nodeLinks.get(node).flags.has(.containsSuperPropertyInStaticInitializer) {
                hasCollision = true
            }
        } else {
            let container = getEnclosingBlockScopeContainer(node)
            if container.exists && nodeLinks.get(container).flags.has(.containsSuperPropertyInStaticInitializer) {
                hasCollision = true
            }
        }
        if hasCollision {
            let name = node.name
            if name.exists && name.kind == .identifier {
                errorSkippedOnNoEmit(node, .duplicate_identifier_0_Compiler_reserves_name_1_when_emitting_super_references_in_static_initializers, [.string(declarationNameToString(name)), .string(Text("Reflect"))])
            }
        }
    }

    func checkClassNameCollisionWithObject(_ name: Node) {
        if name.text == "Object" && program.getEmitModuleFormatOfFile(name.sourceFile) < .es2015 {
            error(name, .class_name_cannot_be_Object_when_targeting_ES5_and_above_with_module_0, [.string(moduleKind.name)])
        }
    }
}
