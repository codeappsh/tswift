extension Checker {
    /**
     * Whoa! Do you really want to use this function?
     *
     * Unless you're trying to get the *non-apparent* type for a
     * value-literal type or you're authoring relevant portions of this algorithm,
     * you probably meant to use 'getApparentTypeOfContextualType'.
     * Otherwise this may not be very useful.
     *
     * In cases where you *are* working on this function, you should understand
     * when it is appropriate to use 'getContextualType' and 'getApparentTypeOfContextualType'.
     *
     *   - Use 'getContextualType' when you are simply going to propagate the result to the expression.
     *   - Use 'getApparentTypeOfContextualType' when you're going to need the members of the type.
     *
     * @param node the expression whose contextual type will be returned.
     * @returns the contextual type of an expression.
     */
    func getContextualType(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        if node.flags.has(.inWithStatement) {
            // We cannot answer semantic questions within a with block, do not proceed any further
            return .none
        }
        // Cached contextual types are obtained with no ContextFlags, so we can only consult them for
        // requests with no ContextFlags.
        let index = findContextualNode(node, contextFlags == .none)
        if index >= 0 {
            return contextualInfos[index].t
        }
        let parent = node.parent
        switch parent.kind {
        case .variableDeclaration, .parameter, .propertyDeclaration, .propertySignature, .bindingElement:
            return getContextualTypeForInitializerExpression(node, contextFlags)
        case .arrowFunction, .returnStatement:
            return getContextualTypeForReturnExpression(node, contextFlags)
        case .yieldExpression:
            return getContextualTypeForYieldOperand(parent, contextFlags)
        case .awaitExpression:
            return getContextualTypeForAwaitOperand(parent, contextFlags)
        case .callExpression, .newExpression:
            return getContextualTypeForArgument(parent, node)
        case .decorator:
            return getContextualTypeForDecorator(parent)
        case .typeAssertionExpression, .asExpression:
            if isConstAssertion(parent) {
                return getContextualType(parent, contextFlags)
            }
            return getTypeFromTypeNode(parent.type)
        case .binaryExpression:
            return getContextualTypeForBinaryOperand(node, contextFlags)
        case .propertyAssignment, .shorthandPropertyAssignment:
            return getContextualTypeForObjectLiteralElement(parent, contextFlags)
        case .spreadAssignment:
            return getContextualType(parent.parent, contextFlags)
        case .arrayLiteralExpression:
            let t = getApparentTypeOfContextualType(parent, contextFlags)
            let elementIndex = indexOfNode(parent.elements.nodes, node)
            if elementIndex < 0 {
                return .none
            }
            let (firstSpreadIndex, lastSpreadIndex) = getSpreadIndices(parent)
            return getContextualTypeForElementExpression(t, elementIndex, parent.elements.nodes.count, firstSpreadIndex, lastSpreadIndex)
        case .conditionalExpression:
            return getContextualTypeForConditionalOperand(node, contextFlags)
        case .templateSpan:
            return getContextualTypeForSubstitutionExpression(parent.parent, node)
        case .parenthesizedExpression:
            return getContextualType(parent, contextFlags)
        case .nonNullExpression:
            return getContextualType(parent, contextFlags)
        case .satisfiesExpression:
            return getTypeFromTypeNode(parent.type)
        case .exportAssignment:
            return tryGetTypeFromTypeNode(parent)
        case .jsxExpression:
            return getContextualTypeForJsxExpression(parent, contextFlags)
        case .jsxAttribute, .jsxSpreadAttribute:
            return getContextualTypeForJsxAttribute(parent, contextFlags)
        case .jsxOpeningElement, .jsxSelfClosingElement:
            return getContextualJsxElementAttributesType(parent, contextFlags)
        case .importAttribute:
            return getContextualImportAttributeType(parent)
        default:
            break
        }
        return .none
    }

    // In a variable, parameter or property declaration with a type annotation,
    // the contextual type of an initializer expression is the type of the variable, parameter or property.
    //
    // Otherwise, in a parameter declaration of a contextually typed function expression,
    // the contextual type of an initializer expression is the contextual type of the parameter.
    //
    // Otherwise, in a variable or parameter declaration with a binding pattern name,
    // the contextual type of an initializer expression is the type implied by the binding pattern.
    //
    // Otherwise, in a binding pattern inside a variable or parameter declaration,
    // the contextual type of an initializer expression is the type annotation of the containing declaration, if present.
    func getContextualTypeForInitializerExpression(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        let declaration = node.parent
        let initializer = declaration.initializer
        if node == initializer {
            let result = getContextualTypeForVariableLikeDeclaration(declaration, contextFlags)
            if result.exists {
                return result
            }
            if !contextFlags.has(.skipBindingPatterns) && isBindingPattern(declaration.name) && !declaration.name.elements.nodes.isEmpty {
                return getTypeFromBindingPattern(declaration.name, true, false)
            }
        }
        return .none
    }

    func getContextualTypeForVariableLikeDeclaration(_ declaration: Node, _ contextFlags: ContextFlags) -> Type {
        let typeNode = declaration.type
        if typeNode.exists {
            return getTypeFromTypeNode(typeNode)
        }
        switch declaration.kind {
        case .parameter:
            return getContextuallyTypedParameterType(declaration)
        case .bindingElement:
            return getContextualTypeForBindingElement(declaration, contextFlags)
        case .propertyDeclaration:
            if isStatic(declaration) {
                return getContextualTypeForStaticPropertyDeclaration(declaration, contextFlags)
            }
        default:
            break
        }
        // By default, do nothing and return nil - only the above cases have context implied by a parent
        return .none
    }

    // Return contextual type of parameter or undefined if no contextual type is available
    func getContextuallyTypedParameterType(_ parameter: Node) -> Type {
        let fn = parameter.parent
        if !isContextSensitiveFunctionOrObjectLiteralMethod(fn) {
            return .none
        }
        let iife = getImmediatelyInvokedFunctionExpression(fn)
        if iife.exists {
            let args = getEffectiveCallArguments(iife)
            let indexOfParameter = fn.parameters.nodes.index(of: parameter)
            if hasDotDotDotToken(parameter) {
                return getSpreadArgumentType(args, indexOfParameter, args.count, anyType, .none, .normal)
            }
            let links = signatureLinks.get(iife)
            let cached = links.resolvedSignature
            links.resolvedSignature = anySignature
            var t: Type = .none
            if indexOfParameter < args.count {
                t = getWidenedLiteralType(checkExpression(args[indexOfParameter]))
            } else if parameter.initializer.exists {
                t = .none
            } else {
                t = undefinedWideningType
            }
            links.resolvedSignature = cached
            return t
        }
        let contextualSignature = getContextualSignature(fn)
        if contextualSignature.exists {
            let index = fn.parameters.nodes.index(of: parameter) - (getThisParameter(fn).exists ? 1 : 0)
            if hasDotDotDotToken(parameter) && fn.parameters.nodes.last == parameter {
                return getRestTypeAtPosition(contextualSignature, index, false)
            }
            return tryGetTypeAtPosition(contextualSignature, index)
        }
        return .none
    }

    func isContextSensitiveFunctionOrObjectLiteralMethod(_ fn: Node) -> Bool {
        return (isFunctionExpressionOrArrowFunction(fn) || isObjectLiteralMethod(fn)) && isContextSensitiveFunctionLikeDeclaration(fn)
    }

    func getSpreadArgumentType(_ args: Slice<Node>, _ index: Int, _ argCount: Int, _ restType: Type, _ context: InferenceContext, _ checkMode: CheckMode) -> Type {
        let inConstContext = isConstTypeVariable(restType, 0)
        if argCount > 0 && index >= argCount - 1 {
            var arg = args[argCount - 1]
            if isSpreadArgument(arg) {
                // We are inferring from a spread expression in the last argument position, i.e. both the parameter
                // and the argument are ...x forms.
                var spreadType: Type = .none
                if arg.kind == .syntheticExpression {
                    spreadType = Type(raw: arg.asSyntheticExpression.type)
                } else {
                    spreadType = checkExpressionWithContextualType(arg.expression, restType, context, checkMode)
                }
                if isArrayLikeType(spreadType) {
                    return getMutableArrayOrTupleType(spreadType)
                }
                if arg.kind == .spreadElement {
                    arg = arg.expression
                }
                return createArrayTypeEx(checkIteratedTypeOrElementType(.spread, spreadType, undefinedType, arg), inConstContext)
            }
        }
        var types: Slice<Type> = .none
        var infos: Slice<TupleElement> = .none
        for i in index..<max(index, argCount) {
            let arg = args[i]
            var t: Type = .none
            let info = TupleElement.make()
            if isSpreadArgument(arg) {
                var spreadType: Type = .none
                if arg.kind == .syntheticExpression {
                    spreadType = Type(raw: arg.asSyntheticExpression.type)
                } else {
                    spreadType = checkExpression(arg.expression)
                }
                if isArrayLikeType(spreadType) {
                    t = spreadType
                    info.flags = .variadic
                } else {
                    if arg.kind == .spreadElement {
                        t = checkIteratedTypeOrElementType(.spread, spreadType, undefinedType, arg.expression)
                    } else {
                        t = checkIteratedTypeOrElementType(.spread, spreadType, undefinedType, arg)
                    }
                    info.flags = .rest
                }
            } else {
                var contextualType: Type = .none
                if isTupleType(restType) {
                    contextualType = getContextualTypeForElementExpression(restType, i - index, argCount - index, -1, -1).or(unknownType)
                } else {
                    contextualType = getIndexedAccessTypeEx(restType, getNumberLiteralType(Double(i - index)), .contextual, .none, .none)
                }
                let argType = checkExpressionWithContextualType(arg, contextualType, context, checkMode)
                let hasPrimitiveContextualType = inConstContext || maybeTypeOfKind(contextualType, .primitive | .index | .templateLiteral | .stringMapping)
                if hasPrimitiveContextualType {
                    t = getRegularTypeOfLiteralType(argType)
                } else {
                    t = getWidenedLiteralType(argType)
                }
                info.flags = .required
            }
            if arg.kind == .syntheticExpression && arg.asSyntheticExpression.tupleNameSource.exists {
                info.labeledDeclaration = arg.asSyntheticExpression.tupleNameSource
            }
            types.append(t)
            infos.append(info)
        }
        return createTupleTypeEx(types, infos, inConstContext && !someType(restType, isMutableArrayLikeType))
    }

    func getMutableArrayOrTupleType(_ t: Type) -> Type {
        if t.flags.has(.union) {
            return mapType(t, getMutableArrayOrTupleType)
        } else if t.flags.has(.any) || isMutableArrayOrTuple(getBaseConstraintOrType(t)) {
            return t
        } else if isTupleType(t) {
            return createTupleTypeEx(getElementTypes(t), t.targetTupleType.elementInfos, false)
        }
        return createTupleTypeEx(.of(t), .of(TupleElement.make(flags: .variadic)), false)
    }

    func getContextualTypeForBindingElement(_ declaration: Node, _ contextFlags: ContextFlags) -> Type {
        let name = declaration.propertyNameOrName
        if isBindingPattern(name) || isComputedNonLiteralName(name) {
            return .none
        }
        let parent = declaration.parent.parent
        var parentType = getContextualTypeForVariableLikeDeclaration(parent, contextFlags)
        if parentType.isNone {
            if !(parent.kind == .bindingElement) && parent.initializer.exists {
                parentType = checkDeclarationInitializer(parent, hasDotDotDotToken(declaration) ? .restBindingElement : .normal, .none)
            }
        }
        if parentType.isNone {
            return .none
        }
        if parent.name.kind == .arrayBindingPattern {
            let index = declaration.parent.elements.nodes.index(of: declaration)
            if index < 0 {
                return .none
            }
            return getContextualTypeForElementExpression(parentType, index, -1, -1, -1)
        }
        let nameType = getLiteralTypeFromPropertyName(name)
        if isTypeUsableAsPropertyName(nameType) {
            return getTypeOfPropertyOfType(parentType, getPropertyNameFromType(nameType))
        }
        return .none
    }

    func getContextualTypeForStaticPropertyDeclaration(_ declaration: Node, _ contextFlags: ContextFlags) -> Type {
        if isExpression(declaration.parent) {
            // Don't contextually type a static property by its own class, its type might still be in-progress and that would cause spurious circularities
            if case let parentType = getContextualType(declaration.parent, contextFlags), parentType.exists, parentType.symbol != getSymbolOfDeclaration(declaration.parent) {
                return getTypeOfPropertyOfContextualType(parentType, getSymbolOfDeclaration(declaration).name)
            }
        }
        return .none
    }

    func getContextualTypeForReturnExpression(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        let fn = getContainingFunction(node)
        if fn.exists {
            var contextualReturnType = getContextualReturnType(fn, contextFlags)
            if contextualReturnType.exists {
                let functionFlags = getFunctionFlags(fn)
                if functionFlags.has(.generator) {
                    let isAsyncGenerator = functionFlags.has(.async)
                    if contextualReturnType.flags.has(.union) {
                        contextualReturnType = filterType(contextualReturnType, { t in getIterationTypeOfGeneratorFunctionReturnType(.return, t, isAsyncGenerator).exists })
                    }
                    let iterationReturnType = getIterationTypeOfGeneratorFunctionReturnType(.return, contextualReturnType, functionFlags.has(.async))
                    if iterationReturnType.isNone {
                        return .none
                    }
                    contextualReturnType = iterationReturnType
                    // falls through to unwrap Promise for AsyncGenerators
                }
                if functionFlags.has(.async) {
                    // Get the awaited type without the `Awaited<T>` alias
                    let contextualAwaitedType = mapType(contextualReturnType, getAwaitedTypeNoAlias)
                    if contextualAwaitedType.isNone {
                        return .none
                    }
                    return getUnionType(.of(contextualAwaitedType, createPromiseLikeType(contextualAwaitedType)))
                }
                // Regular function or Generator function
                return contextualReturnType
            }
        }
        return .none
    }

    func getContextualIterationType(_ kind: IterationTypeKind, _ functionDecl: Node) -> Type {
        let isAsync = getFunctionFlags(functionDecl).has(.async)
        let contextualReturnType = getContextualReturnType(functionDecl, .none)
        if contextualReturnType.exists {
            return getIterationTypeOfGeneratorFunctionReturnType(kind, contextualReturnType, isAsync)
        }
        return .none
    }

    func getContextualReturnType(_ functionDecl: Node, _ contextFlags: ContextFlags) -> Type {
        // If the containing function has a return type annotation, is a constructor, or is a get accessor whose
        // corresponding set accessor has a type annotation, return statements in the function are contextually typed
        let returnType = getReturnTypeFromAnnotation(functionDecl)
        if returnType.exists {
            return returnType
        }
        // Otherwise, if the containing function is contextually typed by a function type with exactly one call signature
        // and that call signature is non-generic, return statements are contextually typed by the return type of the signature
        let signature = getContextualSignatureForFunctionLikeDeclaration(functionDecl)
        if signature.exists && !isResolvingReturnTypeOfSignature(signature) {
            let returnType = getReturnTypeOfSignature(signature)
            let functionFlags = getFunctionFlags(functionDecl)
            if functionFlags.has(.generator) {
                return filterType(returnType, { t in t.flags.has(.anyOrUnknown | .void | .instantiableNonPrimitive) || checkGeneratorInstantiationAssignabilityToReturnType(t, functionFlags, .none) })
            }
            if functionFlags.has(.async) {
                return filterType(returnType, { t in t.flags.has(.anyOrUnknown | .void | .instantiableNonPrimitive) || getAwaitedTypeOfPromise(t).exists })
            }
            return returnType
        }
        let iife = getImmediatelyInvokedFunctionExpression(functionDecl)
        if iife.exists {
            return getContextualType(iife, contextFlags)
        }
        return .none
    }

    @discardableResult
    func checkGeneratorInstantiationAssignabilityToReturnType(_ returnType: Type, _ functionFlags: FunctionFlags, _ errorNode: Node) -> Bool {
        // Naively, one could check that Generator<any, any, any> is assignable to the return type annotation.
        // However, that would not catch the error in the following case.
        //
        //    interface BadGenerator extends Iterable<number>, Iterator<string> { }
        //    function* g(): BadGenerator { } // Iterable and Iterator have different types!
        //
        let generatorYieldType = getIterationTypeOfGeneratorFunctionReturnType(.yield, returnType, functionFlags.has(.async)).or(anyType)
        let generatorReturnType = getIterationTypeOfGeneratorFunctionReturnType(.return, returnType, functionFlags.has(.async)).or(generatorYieldType)
        let generatorNextType = getIterationTypeOfGeneratorFunctionReturnType(.next, returnType, functionFlags.has(.async)).or(unknownType)
        let generatorInstantiation = createGeneratorType(generatorYieldType, generatorReturnType, generatorNextType, functionFlags.has(.async))
        return checkTypeAssignableTo(generatorInstantiation, returnType, errorNode, nil)
    }

    func getContextualSignatureForFunctionLikeDeclaration(_ node: Node) -> Signature {
        // Only function expressions, arrow functions, and object literal methods are contextually typed.
        if isFunctionExpressionOrArrowFunction(node) || isObjectLiteralMethod(node) {
            return getContextualSignature(node)
        }
        return .none
    }

    func getContextualTypeForYieldOperand(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        let fn = getContainingFunction(node)
        if fn.exists {
            let functionFlags = getFunctionFlags(fn)
            var contextualReturnType = getContextualReturnType(fn, contextFlags)
            if contextualReturnType.exists {
                let isAsyncGenerator = functionFlags.has(.async)
                let isYieldStar = node.asYieldExpression.asteriskToken.exists
                if !isYieldStar && contextualReturnType.flags.has(.union) {
                    contextualReturnType = filterType(contextualReturnType, { t in getIterationTypeOfGeneratorFunctionReturnType(.return, t, isAsyncGenerator).exists })
                }
                if isYieldStar {
                    let iterationTypes = getIterationTypesOfGeneratorFunctionReturnType(contextualReturnType, isAsyncGenerator)
                    let yieldType = iterationTypes.yieldType.or(silentNeverType)
                    let returnType = getContextualType(node, contextFlags).or(silentNeverType)
                    let nextType = iterationTypes.nextType.or(unknownType)
                    let generatorType = createGeneratorType(yieldType, returnType, nextType, false)
                    if isAsyncGenerator {
                        let asyncGeneratorType = createGeneratorType(yieldType, returnType, nextType, true)
                        return getUnionType(.of(generatorType, asyncGeneratorType))
                    }
                    return generatorType
                }
                return getIterationTypeOfGeneratorFunctionReturnType(.yield, contextualReturnType, isAsyncGenerator)
            }
        }
        return .none
    }

    func getContextualTypeForAwaitOperand(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        let contextualType = getContextualType(node, contextFlags)
        if contextualType.exists {
            let contextualAwaitedType = getAwaitedTypeNoAlias(contextualType)
            if contextualAwaitedType.exists {
                return getUnionType(.of(contextualAwaitedType, createPromiseLikeType(contextualAwaitedType)))
            }
        }
        return .none
    }

    // In a typed function call, an argument or substitution expression is contextually typed by the type of the corresponding parameter.
    func getContextualTypeForArgument(_ callTarget: Node, _ arg: Node) -> Type {
        let args = getEffectiveCallArguments(callTarget)
        let argIndex = args.index(of: arg)
        // -1 for e.g. the expression of a CallExpression, or the tag of a TaggedTemplateExpression
        if argIndex == -1 {
            return .none
        }
        return getContextualTypeForArgumentAtIndex(callTarget, argIndex)
    }

    func getContextualTypeForArgumentAtIndex(_ callTarget: Node, _ argIndex: Int) -> Type {
        if isImportCall(callTarget) {
            if argIndex == 0 {
                return stringType
            } else if argIndex == 1 {
                return getGlobalImportCallOptionsType()
            } else {
                return anyType
            }
        }
        // If we're already in the process of resolving the given signature, don't resolve again as
        // that could cause infinite recursion. Instead, return anySignature.
        var signature: Signature = .none
        if signatureLinks.get(callTarget).resolvedSignature == resolvingSignature {
            signature = resolvingSignature
            noteOpenCall(callTarget)
        } else {
            signature = getResolvedSignature(callTarget, nil, .normal)
        }
        if isJsxOpeningLikeElement(callTarget) && argIndex == 0 {
            return getEffectiveFirstArgumentForJsxSignature(signature, callTarget)
        }
        let restIndex = signature.parameters.count - 1
        if signatureHasRestParameter(signature) && argIndex >= restIndex {
            return getIndexedAccessTypeEx(getTypeOfSymbol(signature.parameters[restIndex]), getNumberLiteralType(Double(argIndex - restIndex)), .contextual, .none, .none)
        }
        return getTypeAtPosition(signature, argIndex)
    }

    func getContextualTypeForDecorator(_ decorator: Node) -> Type {
        let signature = getDecoratorCallSignature(decorator)
        if signature.exists {
            return getOrCreateTypeFromSignature(signature)
        }
        return .none
    }

    func getContextualTypeForBinaryOperand(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        let binary = node.parent.asBinaryExpression
        if case let t = binary.type, t.exists {
            return getTypeFromTypeNode(t)
        }
        switch binary.operatorToken.kind {
        case .equalsToken, .ampersandAmpersandEqualsToken, .barBarEqualsToken, .questionQuestionEqualsToken:
            // In an assignment expression, the right operand is contextually typed by the type of the left operand
            // unless it's an assignment declaration.
            if node == binary.right {
                let target = getLeftmostExpression(binary.left, false)
                if !(target.kind == .identifier && getResolvedSymbol(target).flags.has(.moduleExports)) {
                    return getContextualTypeForAssignmentExpression(binary)
                }
            }
        case .barBarToken, .questionQuestionToken:
            // When an || expression has a contextual type, the operands are contextually typed by that type, except
            // when that type originates in a binding pattern, the right operand is contextually typed by the type of
            // the left operand. When an || expression has no contextual type, the right operand is contextually typed
            // by the type of the left operand, except for the special case of Javascript declarations of the form
            // `namespace.prop = namespace.prop || {}`.
            let t = getContextualType(binary.node, contextFlags)
            if node == binary.right && (t.isNone || patternForType[t].exists) {
                return getTypeOfExpression(binary.left)
            }
            return t
        case .ampersandAmpersandToken, .commaToken:
            if node == binary.right {
                return getContextualType(binary.node, contextFlags)
            }
        default:
            break
        }
        return .none
    }

    func getContextualTypeForAssignmentExpression(_ binary: BinaryExpression) -> Type {
        let left = binary.left
        if isAccessExpression(left) {
            let expr = left.expression
            switch expr.kind {
            case .identifier:
                let symbol = getExportSymbolOfValueSymbolIfExported(getResolvedSymbol(expr))
                if symbol.flags.has(.moduleExports) {
                    // No contextual type for an expression of the form 'module.exports = expr'.
                    return .none
                }
                if binary.symbol.exists {
                    // We have an assignment declaration (a binary expression with a symbol assigned by the binder) of the form
                    // 'F.id = expr' or 'F[xxx] = expr'. If 'F' is declared as a variable with a type annotation, we can obtain a
                    // contextual type from the annotated type without triggering a circularity. Otherwise, the assignment
                    // declaration has no contextual type.
                    if symbol.valueDeclaration.exists && symbol.valueDeclaration.kind == .variableDeclaration {
                        if case let typeNode = symbol.valueDeclaration.type, typeNode.exists {
                            if left.kind == .propertyAccessExpression {
                                return getTypeOfPropertyOfContextualType(getTypeFromTypeNode(typeNode), left.name.text)
                            }
                            let nameType = checkExpressionCached(left.asElementAccessExpression.argumentExpression)
                            if isTypeUsableAsPropertyName(nameType) {
                                return getTypeOfPropertyOfContextualTypeEx(getTypeFromTypeNode(typeNode), getPropertyNameFromType(nameType), nameType)
                            }
                            return getTypeOfExpression(left)
                        }
                    }
                    return .none
                }
            case .propertyAccessExpression, .elementAccessExpression:
                if binary.symbol.exists {
                    return .none
                }
            case .thisKeyword:
                var symbol: Symbol = .none
                let thisType = getTypeOfExpression(expr)
                if left.kind == .propertyAccessExpression {
                    let name = left.name
                    if name.kind == .privateIdentifier {
                        if thisType.symbol.exists {
                            symbol = getPropertyOfType(thisType, thisType.symbol.privateName(name.text))
                        }
                    } else {
                        symbol = getPropertyOfType(thisType, name.text)
                    }
                } else {
                    let propType = checkExpressionCached(left.asElementAccessExpression.argumentExpression)
                    if isTypeUsableAsPropertyName(propType) {
                        symbol = getPropertyOfType(thisType, getPropertyNameFromType(propType))
                    }
                }
                if symbol.exists {
                    if case let d = symbol.valueDeclaration, d.exists, d.kind == .propertyDeclaration || d.kind == .propertySignature, d.type.isNone, d.initializer.isNone {
                        // No contextual type for 'this.xxx = expr', where xxx is declared as a property with no type annotation or initializer.
                        return .none
                    }
                }
                if binary.symbol.exists && binary.symbol.valueDeclaration.exists && binary.symbol.valueDeclaration.type.isNone {
                    // We have an assignment declaration 'this.xxx = expr' with no (synthetic) type annotation
                    if !isObjectLiteralMethod(getThisContainer(expr, false, false)) {
                        return .none
                    }
                    // and now for one single case of object literal methods
                    let name = getElementOrPropertyAccessName(left)
                    if name.isNone {
                        return .none
                    } else {
                        // !!! contextual typing for `this` in object literals
                        return .none
                    }
                }
            default:
                break
            }
        }
        return getTypeOfExpression(left)
    }

    func getContextualTypeForObjectLiteralElement(_ element: Node, _ contextFlags: ContextFlags) -> Type {
        if case let t = element.type, t.exists, !isObjectLiteralMethod(element) {
            return getTypeFromTypeNode(t)
        }
        let objectLiteral = element.parent
        let t = getApparentTypeOfContextualType(objectLiteral, contextFlags)
        if t.exists {
            if hasBindableName(element) {
                // For a (non-symbol) computed property, there is no reason to look up the name
                // in the type. It will just be "__computed", which does not appear in any
                // SymbolTable.
                let symbol = getSymbolOfDeclaration(element)
                return getTypeOfPropertyOfContextualTypeEx(t, symbol.name, valueSymbolLinks.get(symbol).nameType)
            }
            if hasDynamicName(element) {
                let name = getNameOfDeclaration(element)
                if name.exists && name.kind == .computedPropertyName {
                    let exprType = checkExpression(name.expression)
                    if isTypeUsableAsPropertyName(exprType) {
                        let propType = getTypeOfPropertyOfContextualType(t, getPropertyNameFromType(exprType))
                        if propType.exists {
                            return propType
                        }
                    }
                }
            }
            if element.name.exists {
                let nameType = getLiteralTypeFromPropertyName(element.name)
                // We avoid calling getApplicableIndexInfo here because it performs potentially expensive intersection reduction.
                return mapTypeEx(t, { (t: Type) -> Type in
                    let indexInfo = findApplicableIndexInfo(getIndexInfosOfStructuredType(t), nameType)
                    if indexInfo.isNone {
                        return .none
                    }
                    return indexInfo.valueType
                }, true)
            }
        }
        return .none
    }

    // In an object literal contextually typed by a type T, the contextual type of a property assignment is the type of
    // the matching property in T, if one exists. Otherwise, it is the type of the numeric index signature in T, if one
    // exists. Otherwise, it is the type of the string index signature in T, if one exists.
    func getContextualTypeForObjectLiteralMethod(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        if node.flags.has(.inWithStatement) {
            // We cannot answer semantic questions within a with block, do not proceed any further
            return .none
        }
        return getContextualTypeForObjectLiteralElement(node, contextFlags)
    }

    func getContextualTypeForElementExpression(_ t: Type, _ index: Int, _ length: Int, _ firstSpreadIndex: Int, _ lastSpreadIndex: Int) -> Type {
        if t.isNone {
            return .none
        }
        return mapTypeEx(t, { (t: Type) -> Type in
            if isTupleType(t) {
                // If index is before any spread element and within the fixed part of the contextual tuple type, return
                // the type of the contextual tuple element.
                if (firstSpreadIndex < 0 || index < firstSpreadIndex) && index < t.targetTupleType.fixedLength {
                    return removeMissingType(getTypeArguments(t)[index], t.targetTupleType.elementInfos[index].flags.has(.optional))
                }
                // When the length is known and the index is after all spread elements we compute the offset from the element
                // to the end and the number of ending fixed elements in the contextual tuple type.
                var offset = 0
                if length >= 0 && (lastSpreadIndex < 0 || index > lastSpreadIndex) {
                    offset = length - index
                }
                var fixedEndLength = 0
                if offset > 0 && t.targetTupleType.combinedFlags.has(.variable) {
                    fixedEndLength = getEndElementCount(t.targetTupleType, .fixed)
                }
                // If the offset is within the ending fixed part of the contextual tuple type, return the type of the contextual
                // tuple element.
                if offset > 0 && offset <= fixedEndLength {
                    return getTypeArguments(t)[getTypeReferenceArity(t) - offset]
                }
                // Return a union of the possible contextual element types with no subtype reduction.
                var tupleIndex = t.targetTupleType.fixedLength
                if firstSpreadIndex >= 0 {
                    tupleIndex = min(tupleIndex, firstSpreadIndex)
                }
                var endSkipCount = fixedEndLength
                if length >= 0 && lastSpreadIndex >= 0 {
                    endSkipCount = min(fixedEndLength, length - lastSpreadIndex)
                }
                return getElementTypeOfSliceOfTupleType(t, tupleIndex, endSkipCount, false, true)
            }
            // If element index is known and a contextual property with that name exists, return it. Otherwise return the
            // iterated or element type of the contextual type.
            if firstSpreadIndex < 0 || index < firstSpreadIndex {
                let propType = getTypeOfPropertyOfContextualType(t, Text(number: index))
                if propType.exists {
                    return propType
                }
            }
            return getIteratedTypeOrElementType(.element, t, undefinedType, .none, false)
        }, true)
    }

    // In a contextually typed conditional expression, the true/false expressions are contextually typed by the same type.
    func getContextualTypeForConditionalOperand(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        let conditional = node.parent.asConditionalExpression
        if node == conditional.whenTrue || node == conditional.whenFalse {
            return getContextualType(node.parent, contextFlags)
        }
        return .none
    }

    func getContextualTypeForSubstitutionExpression(_ template: Node, _ substitutionExpression: Node) -> Type {
        if template.parent.kind == .taggedTemplateExpression {
            return getContextualTypeForArgument(template.parent, substitutionExpression)
        }
        return .none
    }

    func getContextualImportAttributeType(_ node: Node) -> Type {
        return getTypeOfPropertyOfContextualType(getGlobalImportAttributesType(), node.name.text)
    }

    func getTypeOfPropertyOfContextualType(_ t: Type, _ name: Text) -> Type {
        return getTypeOfPropertyOfContextualTypeEx(t, name, .none)
    }

    func getTypeOfPropertyOfContextualTypeEx(_ t: Type, _ name: Text, _ nameType: Type) -> Type {
        if !t.flags.has(.union) {
            // Handle non-union types directly to avoid allocating a closure for mapTypeEx.
            if t.flags.has(.never) {
                return t
            }
            return getTypeOfPropertyOfContextualTypeWorker(t, name, nameType)
        }
        return mapTypeEx(t, { t in getTypeOfPropertyOfContextualTypeWorker(t, name, nameType) }, true)
    }

    func getTypeOfPropertyOfContextualTypeWorker(_ t: Type, _ name: Text, _ nameType: Type) -> Type {
        if t.flags.has(.intersection) {
            var types: Slice<Type> = .none
            var indexInfoCandidates: Slice<Type> = .none
            defer { indexInfoCandidates.discard() }
            var ignoreIndexInfos = false
            for constituentType in t.types {
                if !constituentType.flags.has(.object) {
                    continue
                }
                if isGenericMappedType(constituentType) && getMappedTypeNameTypeKind(constituentType) != .remapping {
                    let substitutedType = getIndexedMappedTypeSubstitutedTypeOfContextualType(constituentType, name, nameType)
                    types = appendContextualPropertyTypeConstituent(types, substitutedType)
                    continue
                }
                let propertyType = getTypeOfConcretePropertyOfContextualType(constituentType, name)
                if propertyType.isNone {
                    if !ignoreIndexInfos {
                        indexInfoCandidates.push(constituentType)
                    }
                    continue
                }
                ignoreIndexInfos = true
                indexInfoCandidates.discard()
                indexInfoCandidates = .none
                types = appendContextualPropertyTypeConstituent(types, propertyType)
            }
            for candidate in indexInfoCandidates {
                let indexInfoType = getTypeFromIndexInfosOfContextualType(candidate, name, nameType)
                types = appendContextualPropertyTypeConstituent(types, indexInfoType)
            }
            if types.isEmpty {
                return .none
            }
            if types.count == 1 {
                defer { types.discard() }
                return types[0]
            }
            return getIntersectionType(types)
        }
        if !t.flags.has(.object) {
            return .none
        }
        if isGenericMappedType(t) && getMappedTypeNameTypeKind(t) != .remapping {
            return getIndexedMappedTypeSubstitutedTypeOfContextualType(t, name, nameType)
        }
        let result = getTypeOfConcretePropertyOfContextualType(t, name)
        if result.exists {
            return result
        }
        return getTypeFromIndexInfosOfContextualType(t, name, nameType)
    }

    func getIndexedMappedTypeSubstitutedTypeOfContextualType(_ t: Type, _ name: Text, _ nameType: Type) -> Type {
        var propertyNameType = nameType
        if propertyNameType.isNone {
            propertyNameType = getStringLiteralType(name)
        }
        let constraint = getConstraintTypeFromMappedType(t)
        // special case for conditional types pretending to be negated types
        if t.nameType.exists && isExcludedMappedPropertyName(t.nameType, propertyNameType) || isExcludedMappedPropertyName(constraint, propertyNameType) {
            return .none
        }
        let constraintOfConstraint = getBaseConstraintOrType(constraint)
        if !isTypeAssignableTo(propertyNameType, constraintOfConstraint) {
            return .none
        }
        return substituteIndexedMappedType(t, propertyNameType)
    }

    func isExcludedMappedPropertyName(_ t: Type, _ propertyNameType: Type) -> Bool {
        if t.flags.has(.conditional) {
            return getReducedType(getTrueTypeFromConditionalType(t)).flags.has(.never) && getActualTypeVariable(getFalseTypeFromConditionalType(t)) == getActualTypeVariable(t.checkType) && isTypeAssignableTo(propertyNameType, t.extendsType)
        }
        if t.flags.has(.intersection) {
            return t.types.some({ t in isExcludedMappedPropertyName(t, propertyNameType) })
        }
        return false
    }

    func getTypeOfConcretePropertyOfContextualType(_ t: Type, _ name: Text) -> Type {
        let prop = getPropertyOfType(t, name)
        if prop.isNone || isCircularMappedProperty(prop) {
            return .none
        }
        return removeMissingType(getTypeOfSymbol(prop), prop.flags.has(.optional))
    }

    func getTypeFromIndexInfosOfContextualType(_ t: Type, _ name: Text, _ nameType: Type) -> Type {
        var nameType = nameType
        if isTupleType(t) && TSwift.isNumericName(name) && Double(javaScript: name) >= 0 {
            let restType = getElementTypeOfSliceOfTupleType(t, t.targetTupleType.fixedLength, 0, false, true)
            if restType.exists {
                return restType
            }
        }
        let indexInfos = getIndexInfosOfStructuredType(t)
        if indexInfos.isEmpty {
            return .none
        }
        if nameType.isNone {
            nameType = getStringLiteralType(name)
        }
        let indexInfo = findApplicableIndexInfo(indexInfos, nameType)
        if indexInfo.isNone {
            return .none
        }
        return indexInfo.valueType
    }

    func isCircularMappedProperty(_ symbol: Symbol) -> Bool {
        if symbol.checkFlags.has(.mapped) {
            let links = valueSymbolLinks.get(symbol)
            return links.resolvedType.isNone && findResolutionCycleStartIndex(Entity(symbol), .type) >= 0
        }
        return false
    }

    func appendContextualPropertyTypeConstituent(_ types: Slice<Type>, _ t: Type) -> Slice<Type> {
        // any doesn't provide any contextual information but could spoil the overall result by nullifying contextual information
        // provided by other intersection constituents so it gets replaced with `unknown` as `T & unknown` is just `T` and all
        // types computed based on the contextual information provided by other constituens are still assignable to any
        if t.isNone {
            return types
        }
        if t.flags.has(.any) {
            return types.appending(unknownType)
        }
        return types.appending(t)
    }

    // Return the contextual type for a given expression node. During overload resolution, a contextual type may temporarily
    // be "pushed" onto a node using the contextualType property.
    func getApparentTypeOfContextualType(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        var contextualType: Type = .none
        if isObjectLiteralMethod(node) {
            contextualType = getContextualTypeForObjectLiteralMethod(node, contextFlags)
        } else {
            contextualType = getContextualType(node, contextFlags)
        }
        let instantiatedType = instantiateContextualType(contextualType, node, contextFlags)
        if instantiatedType.exists && !(contextFlags.has(.noConstraints) && instantiatedType.flags.has(.typeVariable)) {
            let apparentType = mapTypeEx(instantiatedType, { (t: Type) -> Type in
                if t.objectFlags.has(.mapped) {
                    return t
                }
                return getApparentType(t)
            }, true)
            if apparentType.flags.has(.union) && node.kind == .objectLiteralExpression {
                return discriminateContextualTypeByObjectMembers(node, apparentType)
            } else if apparentType.flags.has(.union) && node.kind == .jsxAttributes {
                return discriminateContextualTypeByJSXAttributes(node, apparentType)
            } else {
                return apparentType
            }
        }
        return .none
    }

    func discriminateContextualTypeByObjectMembers(_ node: Node, _ contextualType: Type) -> Type {
        let key = DiscriminatedContextualTypeKey(nodeId: Int(node.raw), typeId: contextualType.id)
        if case let discriminated = discriminatedContextualTypes[key], discriminated.exists {
            return discriminated
        }
        var discriminated = getMatchingUnionConstituentForObjectLiteral(contextualType, node)
        if discriminated.isNone {
            let discriminantProperties = node.properties.nodes.filtered({ (p: Node) -> Bool in
                let symbol = p.symbol
                if symbol.isNone {
                    return false
                }
                if p.kind == .propertyAssignment {
                    return isPossiblyDiscriminantValue(p.initializer) && isDiscriminantProperty(contextualType, symbol.name)
                }
                if p.kind == .shorthandPropertyAssignment {
                    return isDiscriminantProperty(contextualType, symbol.name)
                }
                return false
            })
            let discriminantMembers = getLayoutPropertiesOfType(contextualType).filtered({ s in s.flags.has(.optional) && node.symbol.members[s.name].isNone && isDiscriminantProperty(contextualType, s.name) })
            let discriminator: ObjectLiteralDiscriminator! = ObjectLiteralDiscriminator(c: self, props: discriminantProperties, members: discriminantMembers)
            discriminated = discriminateTypeByDiscriminableItems(contextualType, discriminator)
        }
        discriminatedContextualTypes[key] = discriminated
        return discriminated
    }

    func getMatchingUnionConstituentForObjectLiteral(_ unionType: Type, _ node: Node) -> Type {
        let keyPropertyName = getKeyPropertyName(unionType)
        if !keyPropertyName.isEmpty {
            let propNode = node.properties.nodes.find({ p in p.symbol.exists && p.kind == .propertyAssignment && p.symbol.name == keyPropertyName && isPossiblyDiscriminantValue(p.initializer) })
            if propNode.exists {
                let propType = getContextFreeTypeOfExpression(propNode.initializer)
                return getConstituentTypeForKeyType(unionType, propType)
            }
        }
        return .none
    }

    // Return true if the given expression is possibly a discriminant value. We limit the kinds of
    // expressions we check to those that don't depend on their contextual type in order not to cause
    // recursive (and possibly infinite) invocations of getContextualType.
    func isPossiblyDiscriminantValue(_ node: Node) -> Bool {
        switch node.kind {
        case .stringLiteral, .numericLiteral, .bigIntLiteral, .noSubstitutionTemplateLiteral, .templateExpression, .trueKeyword, .falseKeyword, .nullKeyword, .identifier, .undefinedKeyword:
            return true
        case .propertyAccessExpression, .parenthesizedExpression:
            return isPossiblyDiscriminantValue(node.expression)
        case .jsxExpression:
            return node.expression.isNone || isPossiblyDiscriminantValue(node.expression)
        default:
            break
        }
        return false
    }

    // If the given contextual type contains instantiable types and if a mapper representing
    // return type inferences is available, instantiate those types using that mapper.
    func instantiateContextualType(_ contextualType: Type, _ node: Node, _ contextFlags: ContextFlags) -> Type {
        if contextualType.exists && maybeTypeOfKind(contextualType, .instantiable) {
            let inferenceContext = getInferenceContext(node)
            // If no inferences have been made, and none of the type parameters for which we are inferring
            // specify default types, nothing is gained from instantiating as type parameters would just be
            // replaced with their constraints similar to the apparent type.
            if inferenceContext.exists {
                if contextFlags.has(.signature) && inferenceContext.inferences.some(hasInferenceCandidatesOrDefault) {
                    // For contextual signatures we incorporate all inferences made so far, e.g. from return
                    // types as well as arguments to the left in a function call.
                    let t = instantiateInstantiableTypes(contextualType, inferenceContext.nonFixingMapper)
                    if !t.flags.has(.anyOrUnknown) {
                        return t
                    }
                }
                if inferenceContext.returnMapper.exists {
                    // For other purposes (e.g. determining whether to produce literal types) we only
                    // incorporate inferences made from the return type in a function call. We remove
                    // the 'boolean' type from the contextual type such that contextually typed boolean
                    // literals actually end up widening to 'boolean' (see #48363).
                    let t = instantiateInstantiableTypes(contextualType, inferenceContext.returnMapper)
                    if !t.flags.has(.anyOrUnknown | .never) {
                        if t.flags.has(.union) && containsType(t.types, regularFalseType) && containsType(t.types, regularTrueType) {
                            return filterType(t, { t in t != regularFalseType && t != regularTrueType })
                        }
                        return t
                    }
                }
            }
        }
        return contextualType
    }

    // This function is similar to instantiateType, except that (a) it only instantiates types that
    // are classified as instantiable (i.e. it doesn't instantiate object types), and (b) it performs
    // no reductions on instantiated union types.
    func instantiateInstantiableTypes(_ t: Type, _ mapper: Mapper) -> Type {
        if t.flags.has(.instantiable) {
            return instantiateType(t, mapper)
        }
        if t.flags.has(.union) {
            return getUnionTypeEx(t.types.mapped({ t in instantiateInstantiableTypes(t, mapper) }), .none, .none, .none)
        }
        if t.flags.has(.intersection) {
            return getIntersectionType(t.types.mapped({ t in instantiateInstantiableTypes(t, mapper) }))
        }
        return t
    }

    func pushCachedContextualType(_ node: Node) {
        pushContextualType(node, getContextualType(node, .none), true)
    }

    func pushContextualType(_ node: Node, _ t: Type, _ isCache: Bool) {
        contextualInfos.append(ContextualInfo(node: node, t: t, isCache: isCache))
    }

    func popContextualType() {
        let lastIndex = contextualInfos.count - 1
        contextualInfos[lastIndex] = ContextualInfo()
        contextualInfos.removeLast(contextualInfos.count - lastIndex)
    }

    func findContextualNode(_ node: Node, _ includeCaches: Bool) -> Int {
        for (i, info) in contextualInfos.enumerated() {
            if node == info.node && (includeCaches || !info.isCache) {
                return i
            }
        }
        return -1
    }

    // Returns true if the given expression contains (at any level of nesting) a function or arrow expression
    // that is subject to contextual typing.
    func isContextSensitive(_ node: Node) -> Bool {
        switch node.kind {
        case .functionExpression, .arrowFunction, .methodDeclaration, .functionDeclaration:
            return isContextSensitiveFunctionLikeDeclaration(node)
        case .objectLiteralExpression:
            return node.properties.nodes.some(isContextSensitive)
        case .arrayLiteralExpression:
            return node.elements.nodes.some(isContextSensitive)
        case .conditionalExpression:
            return isContextSensitive(node.asConditionalExpression.whenTrue) || isContextSensitive(node.asConditionalExpression.whenFalse)
        case .binaryExpression:
            let binary = node.asBinaryExpression
            return nodeKindIs(binary.operatorToken, .of(.barBarToken, .questionQuestionToken)) && (isContextSensitive(binary.left) || isContextSensitive(binary.right))
        case .propertyAssignment:
            return isContextSensitive(node.initializer)
        case .parenthesizedExpression:
            return isContextSensitive(node.expression)
        case .jsxAttributes:
            return node.properties.nodes.some(isContextSensitive) || node.parent.kind == .jsxOpeningElement && node.parent.parent.children.nodes.some(isContextSensitive)
        case .jsxAttribute:
            // If there is no initializer, JSX attribute has a boolean value of true which is not context sensitive.
            let initializer = node.initializer
            return initializer.exists && isContextSensitive(initializer)
        case .jsxExpression:
            // It is possible to that node.expression is undefined (e.g <div x={} />)
            let expression = node.expression
            return expression.exists && isContextSensitive(expression)
        case .yieldExpression:
            let expression = node.expression
            return expression.exists && isContextSensitive(expression)
        default:
            break
        }
        return false
    }

    func isContextSensitiveFunctionLikeDeclaration(_ node: Node) -> Bool {
        return hasContextSensitiveParameters(node) || hasContextSensitiveReturnExpression(node) || hasContextSensitiveYieldExpression(node)
    }

    func hasContextSensitiveReturnExpression(_ node: Node) -> Bool {
        if node.typeParameters.nodes.exists || node.type.exists {
            return false
        }
        let body = node.body
        if body.isNone {
            return false
        }
        if !(body.kind == .block) {
            return isContextSensitive(body)
        }
        return forEachReturnStatement(body, { statement in statement.expression.exists && isContextSensitive(statement.expression) })
    }

    func hasContextSensitiveYieldExpression(_ node: Node) -> Bool {
        return getFunctionFlags(node).has(.generator) && node.body.exists && forEachYieldExpression(node.body, isContextSensitive)
    }

    func pushInferenceContext(_ node: Node, _ context: InferenceContext) {
        inferenceContextInfos.append(InferenceContextInfo(node: node, context: context))
    }

    func popInferenceContext() {
        let lastIndex = inferenceContextInfos.count - 1
        inferenceContextInfos[lastIndex] = InferenceContextInfo()
        inferenceContextInfos.removeLast(inferenceContextInfos.count - lastIndex)
    }

    func getInferenceContext(_ node: Node) -> InferenceContext {
        for (_, v) in inferenceContextInfos.enumerated().reversed() {
            if isNodeDescendantOf(node, v.node) {
                return v.context
            }
        }
        return .none
    }
}
