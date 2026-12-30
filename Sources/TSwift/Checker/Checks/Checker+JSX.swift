extension Checker {
    func checkJsxElement(_ node: Node, _ checkMode: CheckMode) -> Type {
        checkNodeDeferred(node)
        return getJsxElementTypeAt(node)
    }

    func checkJsxElementDeferred(_ node: Node) {
        let jsxElement = node.asJsxElement
        checkJsxOpeningLikeElementOrOpeningFragment(jsxElement.openingElement)
        // Perform resolution on the closing tag so that rename/go to definition/etc work
        if isJsxIntrinsicTagName(jsxElement.closingElement.tagName) {
            getIntrinsicTagSymbol(jsxElement.closingElement)
        } else {
            checkExpression(jsxElement.closingElement.tagName)
        }
        checkJsxChildren(node, .normal)
    }

    func checkJsxExpression(_ node: Node, _ checkMode: CheckMode) -> Type {
        checkGrammarJsxExpression(node.asJsxExpression)
        if node.expression.isNone {
            return errorType
        }
        let t = checkExpressionEx(node.expression, checkMode)
        if node.asJsxExpression.dotDotDotToken.exists && t != anyType && !isArrayType(t) {
            error(node, .jSX_spread_child_must_be_an_array_type)
        }
        return t
    }

    func checkJsxSelfClosingElement(_ node: Node, _ checkMode: CheckMode) -> Type {
        checkNodeDeferred(node)
        return getJsxElementTypeAt(node)
    }

    func checkJsxSelfClosingElementDeferred(_ node: Node) {
        checkJsxOpeningLikeElementOrOpeningFragment(node)
    }

    func checkJsxFragment(_ node: Node) -> Type {
        checkJsxOpeningLikeElementOrOpeningFragment(node.asJsxFragment.openingFragment)
        // by default, jsx:'react' will use jsxFactory = React.createElement and jsxFragmentFactory = React.Fragment
        // if jsxFactory compiler option is provided, ensure jsxFragmentFactory compiler option or @jsxFrag pragma is provided too
        let nodeSourceFile = node.sourceFile
        if compilerOptions.getJSXTransformEnabled() && (!compilerOptions.jsxFactory.isEmpty || getPragmaFromSourceFile(nodeSourceFile, Text("jsx")) != nil) && compilerOptions.jsxFragmentFactory.isEmpty && getPragmaFromSourceFile(nodeSourceFile, Text("jsxfrag")) == nil {
            let message: Message! = !compilerOptions.jsxFactory.isEmpty ? .the_jsxFragmentFactory_compiler_option_must_be_provided_to_use_JSX_fragments_with_the_jsxFactory_compiler_option : .an_jsxFrag_pragma_is_required_when_using_an_jsx_pragma_with_JSX_fragments
            error(node, message)
        }
        checkJsxChildren(node, .normal)
        let t = getJsxElementTypeAt(node)
        return isErrorType(t) ? anyType : t
    }

    func checkJsxAttributes(_ node: Node, _ checkMode: CheckMode) -> Type {
        checkNodeDeferred(node)
        return createJsxAttributesTypeFromAttributesProperty(node.parent, checkMode)
    }

    func checkJsxOpeningLikeElementOrOpeningFragment(_ node: Node) {
        let isNodeOpeningLikeElement = isJsxOpeningLikeElement(node)
        if isNodeOpeningLikeElement {
            checkGrammarJsxElement(node)
        }
        checkJsxPreconditions(node)
        markJsxAliasReferenced(node)
        let sig = getResolvedSignature(node, nil, .normal)
        checkDeprecatedSignature(sig, node)
        if isNodeOpeningLikeElement {
            let elementTypeConstraint = getJsxElementTypeTypeAt(node)
            if elementTypeConstraint.exists {
                let tagName = node.tagName
                var tagType: Type = .none
                if isJsxIntrinsicTagName(tagName) {
                    tagType = getStringLiteralType(tagName.text)
                } else {
                    tagType = checkExpression(tagName)
                }
                let diags = Out<[Diagnostic]>(.none)
                if !checkTypeRelatedToEx(tagType, elementTypeConstraint, assignableRelation, tagName, .its_type_0_is_not_a_valid_JSX_element_type, diags) {
                    addDiagnostic(newDiagnosticChain(diags.value[0], .x_0_cannot_be_used_as_a_JSX_component, [.string(getTextOfNode(tagName))]))
                }
            } else {
                checkJsxReturnAssignableToAppropriateBound(getJsxReferenceKind(node), getReturnTypeOfSignature(sig), node)
            }
        }
    }

    func checkJsxPreconditions(_ errorNode: Node) {
        // Preconditions for using JSX
        if compilerOptions.jsx == .none {
            error(errorNode, .cannot_use_JSX_unless_the_jsx_flag_is_provided)
        }
        if noImplicitAny && getJsxElementTypeAt(errorNode).isNone {
            error(errorNode, .jSX_element_implicitly_has_type_any_because_the_global_type_JSX_Element_does_not_exist)
        }
    }

    func checkJsxReturnAssignableToAppropriateBound(_ refKind: JsxReferenceKind, _ elemInstanceType: Type, _ openingLikeElement: Node) {
        let diags = Out<[Diagnostic]>(.none)
        switch refKind {
        case .function:
            let sfcReturnConstraint = getJsxStatelessElementTypeAt(openingLikeElement)
            if sfcReturnConstraint.exists {
                checkTypeRelatedToEx(elemInstanceType, sfcReturnConstraint, assignableRelation, openingLikeElement.tagName, .its_return_type_0_is_not_a_valid_JSX_element, diags)
            }
        case .component:
            let classConstraint = getJsxElementClassTypeAt(openingLikeElement)
            if classConstraint.exists {
                // Issue an error if this return type isn't assignable to JSX.ElementClass, failing that
                checkTypeRelatedToEx(elemInstanceType, classConstraint, assignableRelation, openingLikeElement.tagName, .its_instance_type_0_is_not_a_valid_JSX_element, diags)
            }
        default:
            let sfcReturnConstraint = getJsxStatelessElementTypeAt(openingLikeElement)
            let classConstraint = getJsxElementClassTypeAt(openingLikeElement)
            if sfcReturnConstraint.isNone || classConstraint.isNone {
                return
            }
            let combined = getUnionType(.of(sfcReturnConstraint, classConstraint))
            checkTypeRelatedToEx(elemInstanceType, combined, assignableRelation, openingLikeElement.tagName, .its_element_type_0_is_not_a_valid_JSX_element, diags)
        }
        if !diags.value.isEmpty {
            addDiagnostic(newDiagnosticChain(diags.value[0], .x_0_cannot_be_used_as_a_JSX_component, [.string(getTextOfNode(openingLikeElement.tagName))]))
        }
    }

    func inferJsxTypeArguments(_ node: Node, _ signature: Signature, _ checkMode: CheckMode, _ context: InferenceContext) -> Slice<Type> {
        let paramType = getEffectiveFirstArgumentForJsxSignature(signature, node)
        let checkAttrType = checkExpressionWithContextualType(node.attributes, paramType, context, checkMode)
        inferTypes(context.inferences, checkAttrType, paramType, .none, false)
        return getInferredTypes(context)
    }

    func getContextualTypeForJsxExpression(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        if isJsxAttributeLike(node.parent) {
            return getContextualType(node, contextFlags)
        } else if node.parent.kind == .jsxElement {
            return getContextualTypeForChildJsxExpression(node.parent, node, contextFlags)
        }
        return .none
    }

    func getContextualTypeForJsxAttribute(_ attribute: Node, _ contextFlags: ContextFlags) -> Type {
        // When we trying to resolve JsxOpeningLikeElement as a stateless function element, we will already give its attributes a contextual type
        // which is a type of the parameter of the signature we are trying out.
        // If there is no contextual type (e.g. we are trying to resolve stateful component), get attributes type from resolving element's tagName
        if attribute.kind == .jsxAttribute {
            let attributesType = getApparentTypeOfContextualType(attribute.parent, contextFlags)
            if attributesType.isNone || isTypeAny(attributesType) {
                return .none
            }
            return getTypeOfPropertyOfContextualType(attributesType, attribute.name.text)
        }
        return getContextualType(attribute.parent, contextFlags)
    }

    func getContextualJsxElementAttributesType(_ node: Node, _ contextFlags: ContextFlags) -> Type {
        if node.kind == .jsxOpeningElement && contextFlags != .ignoreNodeInferences {
            let index = findContextualNode(node.parent, contextFlags == .none)
            if index >= 0 {
                // Contextually applied type is moved from attributes up to the outer jsx attributes so when walking up from the children they get hit
                // _However_ to hit them from the _attributes_ we must look for them here; otherwise we'll used the declared type
                // (as below) instead!
                return contextualInfos[index].t
            }
        }
        return getContextualTypeForArgumentAtIndex(node, 0)
    }

    func getContextualTypeForChildJsxExpression(_ node: Node, _ child: Node, _ contextFlags: ContextFlags) -> Type {
        let attributesType = getApparentTypeOfContextualType(node.asJsxElement.openingElement.attributes, contextFlags)
        // JSX expression is in children of JSX Element, we will look for an "children" attribute (we get the name from JSX.ElementAttributesProperty)
        let jsxChildrenPropertyName = getJsxElementChildrenPropertyName(getJsxNamespaceAt(node))
        if !(attributesType.exists && !isTypeAny(attributesType) && jsxChildrenPropertyName != SymbolName.missing && !jsxChildrenPropertyName.isEmpty) {
            return .none
        }
        let realChildren = getSemanticJsxChildren(node.children.nodes)
        let childIndex = realChildren.index(of: child)
        let childFieldType = getTypeOfPropertyOfContextualType(attributesType, jsxChildrenPropertyName)
        if childFieldType.isNone {
            return .none
        }
        if realChildren.count == 1 {
            return childFieldType
        }
        return mapTypeEx(childFieldType, { (t: Type) -> Type in
            if isArrayLikeType(t) {
                return getIndexedAccessType(t, getNumberLiteralType(Double(childIndex)))
            }
            return t
        }, true)
    }

    func discriminateContextualTypeByJSXAttributes(_ node: Node, _ contextualType: Type) -> Type {
        let key = DiscriminatedContextualTypeKey(nodeId: Int(node.raw), typeId: contextualType.id)
        if case let discriminated = discriminatedContextualTypes[key], discriminated.exists {
            return discriminated
        }
        let jsxChildrenPropertyName = getJsxElementChildrenPropertyName(getJsxNamespaceAt(node))
        let discriminantProperties = node.properties.nodes.filtered({ (p: Node) -> Bool in
            let symbol = p.symbol
            if symbol.isNone || !(p.kind == .jsxAttribute) {
                return false
            }
            let initializer = p.initializer
            return (initializer.isNone || isPossiblyDiscriminantValue(initializer)) && isDiscriminantProperty(contextualType, symbol.name)
        })
        let discriminantMembers = getPropertiesOfType(contextualType).filtered({ (s: Symbol) -> Bool in
            if !s.flags.has(.optional) || node.symbol.isNone {
                return false
            }
            let element = node.parent.parent
            if s.name == jsxChildrenPropertyName && element.kind == .jsxElement && !getSemanticJsxChildren(element.children.nodes).isEmpty {
                return false
            }
            return node.symbol.members[s.name].isNone && isDiscriminantProperty(contextualType, s.name)
        })
        let discriminator: ObjectLiteralDiscriminator! = ObjectLiteralDiscriminator(c: self, props: discriminantProperties, members: discriminantMembers)
        let discriminated = discriminateTypeByDiscriminableItems(contextualType, discriminator)
        discriminatedContextualTypes[key] = discriminated
        return discriminated
    }

    func elaborateJsxComponents(_ node: Node, _ source: Type, _ target: Type, _ relation: Relation, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        var reportedError = false
        for prop in node.properties.nodes {
            if !(prop.kind == .jsxSpreadAttribute) && !isHyphenatedJsxName(prop.name.text) {
                let nameType = getStringLiteralType(prop.name.text)
                if nameType.exists && !nameType.flags.has(.never) {
                    reportedError = elaborateElement(source, target, relation, prop.name, prop.initializer, nameType, nil, nil, diagnosticOutput) || reportedError
                }
            }
        }
        if node.parent.kind == .jsxOpeningElement && node.parent.parent.kind == .jsxElement {
            let containingElement = node.parent.parent  // Containing JSXElement
            var childrenPropName = getJsxElementChildrenPropertyName(getJsxNamespaceAt(node))
            if childrenPropName == SymbolName.missing {
                childrenPropName = SymbolName.children
            }
            let childrenNameType = getStringLiteralType(childrenPropName)
            let childrenTargetType = getIndexedAccessType(target, childrenNameType)
            let validChildren = getSemanticJsxChildren(containingElement.children.nodes)
            if validChildren.isEmpty {
                return reportedError
            }
            let moreThanOneRealChildren = validChildren.count > 1
            var arrayLikeTargetParts: Type = .none
            var nonArrayLikeTargetParts: Type = .none
            let iterableType = getGlobalIterableType()
            if iterableType != emptyGenericType {
                let anyIterable = createIterableType(anyType)
                arrayLikeTargetParts = filterType(childrenTargetType, { t in isTypeAssignableTo(t, anyIterable) })
                nonArrayLikeTargetParts = filterType(childrenTargetType, { t in !isTypeAssignableTo(t, anyIterable) })
            } else {
                arrayLikeTargetParts = filterType(childrenTargetType, isArrayOrTupleLikeType)
                nonArrayLikeTargetParts = filterType(childrenTargetType, { t in !isArrayOrTupleLikeType(t) })
            }
            var invalidTextDiagnostic: Message!
            var invalidTextDiagnosticArgs: [LiteralValue] = .none
            func getInvalidTextualChildDiagnostic() -> (Message?, [LiteralValue]) {
                if invalidTextDiagnostic == nil {
                    let tagNameText = getTextOfNode(node.parent.tagName)
                    invalidTextDiagnostic = .x_0_components_don_t_accept_text_as_child_elements_Text_in_JSX_has_the_type_string_but_the_expected_type_of_1_is_2
                    invalidTextDiagnosticArgs = .of(.string(tagNameText), .string(childrenPropName), .string(typeToString(childrenTargetType)))
                }
                return (invalidTextDiagnostic, invalidTextDiagnosticArgs)
            }
            if moreThanOneRealChildren {
                if arrayLikeTargetParts != neverType {
                    let realSource = createTupleType(checkJsxChildren(containingElement, .normal))
                    let children = generateJsxChildren(containingElement, getInvalidTextualChildDiagnostic)
                    reportedError = elaborateIterableOrArrayLikeTargetElementwise(children, realSource, arrayLikeTargetParts, relation, diagnosticOutput) || reportedError
                } else if !isTypeRelatedTo(getIndexedAccessType(source, childrenNameType), childrenTargetType, relation) {
                    // arity mismatch
                    let diag: Diagnostic! = error(containingElement.asJsxElement.openingElement.tagName, .this_JSX_tag_s_0_prop_expects_a_single_child_of_type_1_but_multiple_children_were_provided, [.string(childrenPropName), .string(typeToString(childrenTargetType))])
                    reportDiagnostic(diag, diagnosticOutput)
                    reportedError = true
                }
            } else {
                if nonArrayLikeTargetParts != neverType {
                    let child = validChildren[0]
                    let e = getElaborationElementForJsxChild(child, childrenNameType, getInvalidTextualChildDiagnostic)
                    if e.errorNode.exists {
                        reportedError = elaborateElement(source, target, relation, e.errorNode, e.innerExpression, e.nameType, nil, e.createDiagnostic, diagnosticOutput) || reportedError
                    }
                } else if !isTypeRelatedTo(getIndexedAccessType(source, childrenNameType), childrenTargetType, relation) {
                    // arity mismatch
                    let diag: Diagnostic! = error(containingElement.asJsxElement.openingElement.tagName, .this_JSX_tag_s_0_prop_expects_type_1_which_requires_multiple_children_but_only_a_single_child_was_provided, [.string(childrenPropName), .string(typeToString(childrenTargetType))])
                    reportDiagnostic(diag, diagnosticOutput)
                    reportedError = true
                }
            }
        }
        return reportedError
    }

    func generateJsxChildren(_ node: Node, _ getInvalidTextDiagnostic: @escaping () -> (Message?, [LiteralValue])) -> [JsxElaborationElement] {
        var elements: [JsxElaborationElement] = []
        for child in node.children.nodes {
            let nameType = getNumberLiteralType(Double(elements.count))
            let element = getElaborationElementForJsxChild(child, nameType, getInvalidTextDiagnostic)
            if element.errorNode.exists {
                elements.append(element)
            }
        }
        return elements
    }

    func getElaborationElementForJsxChild(_ child: Node, _ nameType: Type, _ getInvalidTextDiagnostic: @escaping () -> (Message?, [LiteralValue])) -> JsxElaborationElement {
        switch child.kind {
        case .jsxExpression:
            // child is of the type of the expression
            return JsxElaborationElement(errorNode: child, innerExpression: child.expression, nameType: nameType)
        case .jsxText:
            if child.asJsxText.containsOnlyTriviaWhiteSpaces {
                // Whitespace only jsx text isn't real jsx text
                return JsxElaborationElement()
            }
            // child is a string
            return JsxElaborationElement(errorNode: child, innerExpression: .none, nameType: nameType, createDiagnostic: { [self] prop in
                let (errorMessage, errorArgs) = getInvalidTextDiagnostic()
                return newDiagnosticForNode(prop, errorMessage, errorArgs)
            })
        case .jsxElement, .jsxSelfClosingElement, .jsxFragment:
            // child is of type JSX.Element
            return JsxElaborationElement(errorNode: child, innerExpression: child, nameType: nameType)
        default:
            break
        }
        fatalError("Unhandled case in getElaborationElementForJsxChild")
    }

    func elaborateIterableOrArrayLikeTargetElementwise(_ iterator: [JsxElaborationElement], _ source: Type, _ target: Type, _ relation: Relation, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        let tupleOrArrayLikeTargetParts = filterType(target, isArrayOrTupleLikeType)
        let nonTupleOrArrayLikeTargetParts = filterType(target, { t in !isArrayOrTupleLikeType(t) })
        // If `nonTupleOrArrayLikeTargetParts` is not `never`, then that should mean `Iterable` is defined.
        var iterationType: Type = .none
        if nonTupleOrArrayLikeTargetParts != neverType {
            iterationType = getIterationTypeOfIterable(.forOf, .yield, nonTupleOrArrayLikeTargetParts, .none)
        }
        var reportedError = false
        for e in iterator {
            let prop = e.errorNode
            let next = e.innerExpression
            let nameType = e.nameType
            var targetPropType = iterationType
            var targetIndexedPropType: Type = .none
            if tupleOrArrayLikeTargetParts != neverType {
                targetIndexedPropType = getBestMatchIndexedAccessTypeOrUndefined(source, tupleOrArrayLikeTargetParts, nameType)
            }
            if targetIndexedPropType.exists && !targetIndexedPropType.flags.has(.indexedAccess) {
                if iterationType.exists {
                    targetPropType = getUnionType(.of(iterationType, targetIndexedPropType))
                } else {
                    targetPropType = targetIndexedPropType
                }
            }
            if targetPropType.isNone {
                continue
            }
            var sourcePropType = getIndexedAccessTypeOrUndefined(source, nameType, .none, .none, .none)
            if sourcePropType.isNone {
                continue
            }
            let propName = getPropertyNameFromIndex(nameType, .none)
            if !checkTypeRelatedTo(sourcePropType, targetPropType, relation, .none) {
                let elaborated = next.exists && elaborateError(next, sourcePropType, targetPropType, relation, nil, diagnosticOutput)
                reportedError = true
                if !elaborated {
                    // Issue error on the prop itself, since the prop couldn't elaborate the error. Use the expression type, if available.
                    var specificSource = sourcePropType
                    if next.exists {
                        specificSource = checkExpressionForMutableLocationWithContextualType(next, sourcePropType)
                    }
                    if e.createDiagnostic != nil {
                        // Use the custom diagnostic factory if provided (e.g., for JSX text children with dynamic error messages)
                        reportDiagnostic(e.createDiagnostic(prop), diagnosticOutput)
                    } else if exactOptionalPropertyTypes && isExactOptionalPropertyMismatch(specificSource, targetPropType) {
                        let diag: Diagnostic! = createDiagnosticForNode(prop, .type_0_is_not_assignable_to_type_1_with_exactOptionalPropertyTypes_Colon_true_Consider_adding_undefined_to_the_type_of_the_target, [.string(typeToString(specificSource)), .string(typeToString(targetPropType))])
                        reportDiagnostic(diag, diagnosticOutput)
                    } else {
                        let targetIsOptional = propName != SymbolName.missing && getPropertyOfType(tupleOrArrayLikeTargetParts, propName).or(unknownSymbol).flags.has(.optional)
                        let sourceIsOptional = propName != SymbolName.missing && getPropertyOfType(source, propName).or(unknownSymbol).flags.has(.optional)
                        targetPropType = removeMissingType(targetPropType, targetIsOptional)
                        sourcePropType = removeMissingType(sourcePropType, targetIsOptional && sourceIsOptional)
                        let result = checkTypeRelatedToEx(specificSource, targetPropType, relation, prop, nil, diagnosticOutput)
                        if result && specificSource != sourcePropType {
                            // If for whatever reason the expression type doesn't yield an error, make sure we still issue an error on the sourcePropType
                            checkTypeRelatedToEx(sourcePropType, targetPropType, relation, prop, nil, diagnosticOutput)
                        }
                    }
                }
            }
        }
        return reportedError
    }

    func getSuggestedSymbolForNonexistentJSXAttribute(_ name: Text, _ containingType: Type) -> Symbol {
        let properties = getPropertiesOfType(containingType)
        var jsxSpecific: Symbol = .none
        switch name {
        case "for":
            jsxSpecific = properties.find({ x in symbolName(x) == "htmlFor" })
        case "class":
            jsxSpecific = properties.find({ x in symbolName(x) == "className" })
        default:
            break
        }
        if jsxSpecific.exists {
            return jsxSpecific
        }
        return getSpellingSuggestionForName(name, properties, .value)
    }

    func getJSXFragmentType(_ node: Node) -> Type {
        // An opening fragment is required in order for `getJsxNamespace` to give the fragment factory
        let links = sourceFileLinks.get(node.sourceFile)
        if links.jsxFragmentType.exists {
            return links.jsxFragmentType
        }
        let jsxFragmentFactoryName = getJsxNamespace(node)
        // #38720/60122, allow null as jsxFragmentFactory
        let shouldResolveFactoryReference = (compilerOptions.jsx == .react || !compilerOptions.jsxFragmentFactory.isEmpty) && jsxFragmentFactoryName != "null"
        if !shouldResolveFactoryReference {
            links.jsxFragmentType = anyType
            return links.jsxFragmentType
        }
        var jsxFactorySymbol = getJsxNamespaceContainerForImplicitImport(node)
        if jsxFactorySymbol.isNone {
            let shouldModuleRefErr = compilerOptions.jsx != .preserve && compilerOptions.jsx != .reactNative
            var flags = SymbolFlags.value
            if !shouldModuleRefErr {
                flags &= ~.enum
            }
            jsxFactorySymbol = resolveName(node, jsxFragmentFactoryName, flags, .using_JSX_fragments_requires_fragment_factory_0_to_be_in_scope_but_it_could_not_be_found, true, false)
        }
        if jsxFactorySymbol.isNone {
            links.jsxFragmentType = errorType
            return links.jsxFragmentType
        }
        if jsxFactorySymbol.name == Text("Fragment") {
            links.jsxFragmentType = getTypeOfSymbol(jsxFactorySymbol)
            return links.jsxFragmentType
        }
        var resolvedAlias = jsxFactorySymbol
        if jsxFactorySymbol.flags.has(.alias) {
            resolvedAlias = resolveAlias(jsxFactorySymbol)
        }
        let reactExports = getExportsOfSymbol(resolvedAlias)
        let typeSymbol = getSymbol(reactExports, Text("Fragment"), .blockScopedVariable)
        if typeSymbol.exists {
            links.jsxFragmentType = getTypeOfSymbol(typeSymbol)
        } else {
            links.jsxFragmentType = errorType
        }
        return links.jsxFragmentType
    }

    func resolveJsxOpeningLikeElement(_ node: Node, _ candidatesOutArray: Out<Slice<Signature>>!, _ checkMode: CheckMode) -> Signature {
        let isJsxOpenFragment = node.kind == .jsxOpeningFragment
        var exprTypes: Type = .none
        if !isJsxOpenFragment {
            if isJsxIntrinsicTagName(node.tagName) {
                let result = getIntrinsicAttributesTypeFromJsxOpeningLikeElement(node)
                let fakeSignature = createSignatureForJSXIntrinsic(node, result)
                checkTypeAssignableToAndOptionallyElaborate(checkExpressionWithContextualType(node.attributes, getEffectiveFirstArgumentForJsxSignature(fakeSignature, node), .none, .normal), result, node.tagName, node.attributes, nil, nil)
                let typeArguments = node.typeArguments.nodes
                if !typeArguments.isEmpty {
                    checkSourceElements(typeArguments)
                    let sourceFile = node.sourceFile
                    let typeArgumentList = node.typeArguments
                    let loc = TextRange(skipTrivia(sourceFile.source, typeArgumentList.loc.pos), typeArgumentList.loc.end)
                    addDiagnostic(newDiagnostic(sourceFile, loc, .expected_0_type_arguments_but_got_1, [.number(0), .number(typeArguments.count)]))
                }
                return fakeSignature
            }
            exprTypes = checkExpression(node.tagName)
        } else {
            exprTypes = getJSXFragmentType(node)
        }
        let apparentType = getApparentType(exprTypes)
        if isErrorType(apparentType) {
            return resolveErrorCall(node)
        }
        let signatures = getUninstantiatedJsxSignaturesOfType(exprTypes, node)
        if isUntypedFunctionCall(exprTypes, apparentType, signatures.count, 0) {
            return resolveUntypedCall(node)
        }
        if signatures.isEmpty {
            // We found no signatures at all, which is an error
            if isJsxOpenFragment {
                error(node, .jSX_element_type_0_does_not_have_any_construct_or_call_signatures, [.string(getTextOfNode(node))])
            } else {
                error(node.tagName, .jSX_element_type_0_does_not_have_any_construct_or_call_signatures, [.string(getTextOfNode(node.tagName))])
            }
            return resolveErrorCall(node)
        }
        return resolveCall(node, signatures, candidatesOutArray, checkMode, .none, nil)
    }

    // Check if the given signature can possibly be a signature called by the JSX opening-like element.
    // @param node a JSX opening-like element we are trying to figure its call signature
    // @param signature a candidate signature we are trying whether it is a call signature
    // @param relation a relationship to check parameter and argument type
    func checkApplicableSignatureForJsxCallLikeElement(_ node: Node, _ signature: Signature, _ relation: Relation, _ checkMode: CheckMode, _ reportErrors: Bool, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        // Stateless function components can have maximum of three arguments: "props", "context", and "updater".
        // However "context" and "updater" are implicit and can't be specify by users. Only the first parameter, props,
        // can be specified by users through attributes property.
        let paramType = getEffectiveFirstArgumentForJsxSignature(signature, node)
        var attributesType: Type = .none
        if node.kind == .jsxOpeningFragment {
            attributesType = createJsxAttributesTypeFromAttributesProperty(node, .normal)
        } else {
            attributesType = checkExpressionWithContextualType(node.attributes, paramType, .none, checkMode)
        }
        var checkAttributesType: Type = .none
        func checkTagNameDoesNotExpectTooManyArguments() -> Bool {
            if getJsxNamespaceContainerForImplicitImport(node).exists {
                return true  // factory is implicitly jsx/jsxdev - assume it fits the bill, since we don't strongly look for the jsx/jsxs/jsxDEV factory APIs anywhere else (at least not yet)
            }
            // We assume fragments have the correct arity since the node does not have attributes
            var tagType: Type = .none
            if (node.kind == .jsxOpeningElement || node.kind == .jsxSelfClosingElement) && !(isJsxIntrinsicTagName(node.tagName) || node.tagName.kind == .jsxNamespacedName) {
                tagType = checkExpression(node.tagName)
            }
            if tagType.isNone {
                return true
            }
            let tagCallSignatures = getSignaturesOfType(tagType, .call)
            if tagCallSignatures.isEmpty {
                return true
            }
            let factory = getJsxFactoryEntity(node)
            if factory.isNone {
                return true
            }
            let factorySymbol = resolveEntityName(factory, .value, true, false, node)
            if factorySymbol.isNone {
                return true
            }
            let factoryType = getTypeOfSymbol(factorySymbol)
            let callSignatures = getSignaturesOfType(factoryType, .call)
            if callSignatures.isEmpty {
                return true
            }
            var hasFirstParamSignatures = false
            var maxParamCount = 0
            // Check that _some_ first parameter expects a FC-like thing, and that some overload of the SFC expects an acceptable number of arguments
            for sig in callSignatures {
                let firstparam = getTypeAtPosition(sig, 0)
                let signaturesOfParam = getSignaturesOfType(firstparam, .call)
                if signaturesOfParam.isEmpty {
                    continue
                }
                for paramSig in signaturesOfParam {
                    hasFirstParamSignatures = true
                    if hasEffectiveRestParameter(paramSig) {
                        return true  // some signature has a rest param, so function components can have an arbitrary number of arguments
                    }
                    let paramCount = getParameterCount(paramSig)
                    if paramCount > maxParamCount {
                        maxParamCount = paramCount
                    }
                }
            }
            if !hasFirstParamSignatures {
                // Not a single signature had a first parameter which expected a signature - for back compat, and
                // to guard against generic factories which won't have signatures directly, do not error
                return true
            }
            var absoluteMinArgCount = Int.max
            for tagSig in tagCallSignatures {
                let tagRequiredArgCount = getMinArgumentCount(tagSig)
                if tagRequiredArgCount < absoluteMinArgCount {
                    absoluteMinArgCount = tagRequiredArgCount
                }
            }
            if absoluteMinArgCount <= maxParamCount {
                return true  // some signature accepts the number of arguments the function component provides
            }
            if reportErrors {
                let tagName = node.tagName
                // We will not report errors in this function for fragments, since we do not check them in this function
                let diag: Diagnostic! = newDiagnosticForNode(tagName, .tag_0_expects_at_least_1_arguments_but_the_JSX_factory_2_provides_at_most_3, [.string(entityNameToString(tagName)), .number(absoluteMinArgCount), .string(entityNameToString(factory)), .number(maxParamCount)])
                let tagNameSymbol = getSymbolAtLocation(tagName, false)
                if tagNameSymbol.exists && tagNameSymbol.valueDeclaration.exists {
                    diag.addRelatedInfo(newDiagnosticForNode(tagNameSymbol.valueDeclaration, .x_0_is_declared_here, [.string(entityNameToString(tagName))]))
                }
                reportDiagnostic(diag, diagnosticOutput)
            }
            return false
        }
        if checkMode.has(.skipContextSensitive) {
            checkAttributesType = getRegularTypeOfObjectLiteral(attributesType)
        } else {
            checkAttributesType = attributesType
        }
        if !checkTagNameDoesNotExpectTooManyArguments() {
            return false
        }
        var errorNode: Node = .none
        if reportErrors {
            if node.kind == .jsxOpeningFragment {
                errorNode = node
            } else {
                errorNode = node.tagName
            }
        }
        var attributes: Node = .none
        if !(node.kind == .jsxOpeningFragment) {
            attributes = node.attributes
        }
        return checkTypeRelatedToAndOptionallyElaborate(checkAttributesType, paramType, relation, errorNode, attributes, nil, diagnosticOutput)
    }

    // Get attributes type of the JSX opening-like element. The result is from resolving "attributes" property of the opening-like element.
    //
    // @param openingLikeElement a JSX opening-like element
    // @param filter a function to remove attributes that will not participate in checking whether attributes are assignable
    // @return an anonymous type (similar to the one returned by checkObjectLiteral) in which its properties are attributes property.
    // @remarks Because this function calls getSpreadType, it needs to use the same checks as checkObjectLiteral,
    // which also calls getSpreadType.
    func createJsxAttributesTypeFromAttributesProperty(_ openingLikeElement: Node, _ checkMode: CheckMode) -> Type {
        var allAttributesTable: SymbolTable = .none
        // A fragment has no attributes.
        let written = openingLikeElement.kind == .jsxOpeningFragment ? .none : openingLikeElement.attributes.properties.nodes
        if strictNullChecks && written.some({ $0.kind == .jsxSpreadAttribute }) {
            allAttributesTable = SymbolTable.make(room: written.count)
        }
        var attributesTable = SymbolTable.make(room: written.count)
        var attributesSymbol: Symbol = .none
        var attributeParent = openingLikeElement
        var spread = emptyJsxObjectType
        var hasSpreadAnyType: Bool = false
        var typeToIntersect: Type = .none
        var explicitlySpecifyChildrenAttribute: Bool = false
        var objectFlags = ObjectFlags.jsxAttributes
        func createJsxAttributesType() -> Type {
            objectFlags |= .freshLiteral
            let result = newAnonymousType(attributesSymbol, attributesTable, .none, .none, .none)
            result.objectFlags |= objectFlags | .objectLiteral | .containsObjectOrArrayLiteral
            return result
        }
        let jsxChildrenPropertyName = getJsxElementChildrenPropertyName(getJsxNamespaceAt(openingLikeElement))
        let isJsxOpenFragment = openingLikeElement.kind == .jsxOpeningFragment
        if !isJsxOpenFragment {
            let attributes = openingLikeElement.attributes
            attributesSymbol = attributes.symbol
            attributeParent = attributes
            let contextualType = getContextualType(attributes, .none)
            // Create anonymous type from given attributes symbol table.
            // @param symbol a symbol of JsxAttributes containing attributes corresponding to attributesTable
            // @param attributesTable a symbol table of attributes property
            for attributeDecl in attributes.properties.nodes {
                let member = attributeDecl.symbol
                if attributeDecl.kind == .jsxAttribute {
                    let exprType = checkJsxAttribute(attributeDecl, checkMode)
                    objectFlags |= exprType.objectFlags & .propagatingFlags
                    let attributeSymbol = newSymbol(.property | member.flags, member.name)
                    attributeSymbol.declarationList = member.declarationList
                    attributeSymbol.parent = member.parent
                    if member.valueDeclaration.exists {
                        attributeSymbol.valueDeclaration = member.valueDeclaration
                    }
                    let links = valueSymbolLinks.get(attributeSymbol)
                    links.resolvedType = exprType
                    links.target = member
                    attributesTable.set(attributeSymbol.name, attributeSymbol)
                    if allAttributesTable.exists {
                        allAttributesTable.set(attributeSymbol.name, attributeSymbol)
                    }
                    if attributeDecl.name.text == jsxChildrenPropertyName {
                        explicitlySpecifyChildrenAttribute = true
                    }
                    if contextualType.exists && checkMode.has(.inferential) && !checkMode.has(.skipContextSensitive) && isContextSensitive(attributeDecl) {
                        let inferenceContext = getInferenceContext(attributes)
                        assert(inferenceContext.exists)
                        // In CheckMode.Inferential we should always have an inference context
                        let inferenceNode = attributeDecl.initializer.expression
                        addIntraExpressionInferenceSite(inferenceContext, inferenceNode, exprType)
                    }
                } else {
                    assert(attributeDecl.kind == .jsxSpreadAttribute)
                    if attributesTable.count != 0 {
                        spread = getSpreadType(spread, createJsxAttributesType(), attributesSymbol, objectFlags, false)
                        attributesTable = SymbolTable.make()
                    }
                    let exprType = getReducedType(checkExpressionEx(attributeDecl.expression, checkMode & .inferential))
                    if isTypeAny(exprType) {
                        hasSpreadAnyType = true
                    }
                    if isValidSpreadType(exprType) {
                        spread = getSpreadType(spread, exprType, attributesSymbol, objectFlags, false)
                        if allAttributesTable.exists {
                            checkSpreadPropOverrides(exprType, allAttributesTable, attributeDecl)
                        }
                    } else {
                        error(attributeDecl.expression, .spread_types_may_only_be_created_from_object_types)
                        if typeToIntersect.exists {
                            typeToIntersect = getIntersectionType(.of(typeToIntersect, exprType))
                        } else {
                            typeToIntersect = exprType
                        }
                    }
                }
            }
            if !hasSpreadAnyType {
                if attributesTable.count != 0 {
                    spread = getSpreadType(spread, createJsxAttributesType(), attributesSymbol, objectFlags, false)
                }
            }
        }
        func parentHasSemanticJsxChildren(_ openingLikeElement: Node) -> Bool {
            // Handle children attribute
            let parent = openingLikeElement.parent
            if parent.isNone {
                return false
            }
            var children: Slice<Node> = .none
            if parent.kind == .jsxElement {
                // We have to check that openingElement of the parent is the one we are visiting as this may not be true for selfClosingElement
                if parent.asJsxElement.openingElement == openingLikeElement {
                    children = parent.children.nodes
                }
            } else if parent.kind == .jsxFragment {
                if parent.asJsxFragment.openingFragment == openingLikeElement {
                    children = parent.children.nodes
                }
            }
            return !getSemanticJsxChildren(children).isEmpty
        }
        if parentHasSemanticJsxChildren(openingLikeElement) {
            let childTypes: Slice<Type> = checkJsxChildren(openingLikeElement.parent, checkMode)
            if !hasSpreadAnyType && jsxChildrenPropertyName != SymbolName.missing && !jsxChildrenPropertyName.isEmpty {
                // Error if there is a attribute named "children" explicitly specified and children element.
                // This is because children element will overwrite the value from attributes.
                // Note: we will not warn "children" attribute overwritten if "children" attribute is specified in object spread.
                if explicitlySpecifyChildrenAttribute {
                    error(attributeParent, .x_0_are_specified_twice_The_attribute_named_0_will_be_overwritten, [.string(jsxChildrenPropertyName)])
                }
                var childrenContextualType: Type = .none
                if openingLikeElement.kind == .jsxOpeningElement {
                    if case let contextualType = getApparentTypeOfContextualType(openingLikeElement.attributes, .none), contextualType.exists {
                        childrenContextualType = getTypeOfPropertyOfContextualType(contextualType, jsxChildrenPropertyName)
                    }
                }
                // If there are children in the body of JSX element, create dummy attribute "children" with the union of children types so that it will pass the attribute checking process
                let childrenPropSymbol = newSymbol(.property, jsxChildrenPropertyName)
                let links = valueSymbolLinks.get(childrenPropSymbol)
                if childTypes.count == 1 {
                    links.resolvedType = childTypes[0]
                } else if childrenContextualType.exists && someType(childrenContextualType, isTupleLikeType) {
                    links.resolvedType = createTupleType(childTypes)
                } else {
                    links.resolvedType = createArrayType(getUnionType(childTypes))
                }
                // Fake up a property declaration for the children
                childrenPropSymbol.valueDeclaration = factory.makePropertySignatureDeclaration(modifiers: .none, name: factory.makeIdentifier(text: jsxChildrenPropertyName), postfixToken: .none, type: .none, initializer: .none)
                childrenPropSymbol.valueDeclaration.parent = attributeParent
                childrenPropSymbol.valueDeclaration.asPropertySignatureDeclaration.symbol = childrenPropSymbol
                let childPropMap = SymbolTable.make()
                childPropMap.set(jsxChildrenPropertyName, childrenPropSymbol)
                spread = getSpreadType(spread, newAnonymousType(attributesSymbol, childPropMap, .none, .none, .none), attributesSymbol, objectFlags | getPropagatingFlagsOfTypes(childTypes, .none), false)
            }
        }
        if hasSpreadAnyType {
            return anyType
        }
        if typeToIntersect.exists {
            if spread != emptyJsxObjectType {
                return getIntersectionType(.of(typeToIntersect, spread))
            }
            return typeToIntersect
        }
        if spread == emptyJsxObjectType {
            return createJsxAttributesType()
        }
        return spread
    }

    func checkJsxAttribute(_ node: Node, _ checkMode: CheckMode) -> Type {
        if node.initializer.exists {
            return checkExpressionForMutableLocation(node.initializer, checkMode)
        }
        // <Elem attr /> is sugar for <Elem attr={true} />
        return trueType
    }

    @discardableResult
    func checkJsxChildren(_ node: Node, _ checkMode: CheckMode) -> Slice<Type> {
        var childTypes: Slice<Type> = .none
        for child in node.children.nodes {
            // In React, JSX text that contains only whitespaces will be ignored so we don't want to type-check that
            // because then type of children property will have constituent of string type.
            if child.kind == .jsxText {
                if !child.asJsxText.containsOnlyTriviaWhiteSpaces {
                    childTypes.append(stringType)
                }
            } else if child.kind == .jsxExpression && child.expression.isNone {
                // empty jsx expressions don't *really* count as present children
                continue
            } else {
                childTypes.append(checkExpressionForMutableLocation(child, checkMode))
            }
        }
        return childTypes
    }

    func getUninstantiatedJsxSignaturesOfType(_ elementType: Type, _ caller: Node) -> Slice<Signature> {
        if elementType.flags.has(.string) {
            return .of(anySignature)
        }
        if elementType.flags.has(.stringLiteral) {
            let intrinsicType = getIntrinsicAttributesTypeFromStringLiteralType(elementType, caller)
            if intrinsicType.isNone {
                error(caller, .property_0_does_not_exist_on_type_1, [.string(getStringLiteralValue(elementType)), .string(Text("JSX.") + JSXNames.intrinsicElements)])
                return .none
            }
            let fakeSignature = createSignatureForJSXIntrinsic(caller, intrinsicType)
            return .of(fakeSignature)
        }
        let apparentElemType = getApparentType(elementType)
        // Resolve the signatures, preferring constructor
        var signatures = getSignaturesOfType(apparentElemType, .construct)
        if signatures.isEmpty {
            // No construct signatures, try call signatures
            signatures = getSignaturesOfType(apparentElemType, .call)
        }
        if signatures.isEmpty && apparentElemType.flags.has(.union) {
            // If each member has some combination of new/call signatures; make a union signature list for those
            signatures = getUnionSignatures(apparentElemType.types.mapped({ t in getUninstantiatedJsxSignaturesOfType(t, caller) }))
        }
        return signatures
    }

    func getEffectiveFirstArgumentForJsxSignature(_ signature: Signature, _ node: Node) -> Type {
        if node.kind == .jsxOpeningFragment || getJsxReferenceKind(node) != .component {
            return getJsxPropsTypeFromCallSignature(signature, node)
        }
        return getJsxPropsTypeFromClassType(signature, node)
    }

    func getJsxPropsTypeFromCallSignature(_ sig: Signature, _ context: Node) -> Type {
        var propsType = getTypeOfFirstParameterOfSignatureWithFallback(sig, unknownType)
        propsType = getJsxManagedAttributesFromLocatedAttributes(context, getJsxNamespaceAt(context), propsType)
        let intrinsicAttribs = getJsxType(JSXNames.intrinsicAttributes, context)
        if !isErrorType(intrinsicAttribs) {
            propsType = intersectTypes(intrinsicAttribs, propsType)
        }
        return propsType
    }

    func getJsxPropsTypeFromClassType(_ sig: Signature, _ context: Node) -> Type {
        let ns = getJsxNamespaceAt(context)
        let forcedLookupLocation = getJsxElementPropertiesName(ns)
        var attributesType: Type = .none
        switch forcedLookupLocation {
        case SymbolName.missing:
            attributesType = getTypeOfFirstParameterOfSignatureWithFallback(sig, unknownType)
        case "":
            attributesType = getReturnTypeOfSignature(sig)
        default:
            attributesType = getJsxPropsTypeForSignatureFromMember(sig, forcedLookupLocation)
            if attributesType.isNone && !context.attributes.properties.nodes.isEmpty {
                // There is no property named 'props' on this instance type
                error(context, .jSX_element_class_does_not_support_attributes_because_it_does_not_have_a_0_property, [.string(forcedLookupLocation)])
            }
        }
        if attributesType.isNone {
            return unknownType
        }
        attributesType = getJsxManagedAttributesFromLocatedAttributes(context, ns, attributesType)
        if isTypeAny(attributesType) {
            // Props is of type 'any' or unknown
            return attributesType
        }
        // Normal case -- add in IntrinsicClassAttributes<T> and IntrinsicAttributes
        var apparentAttributesType = attributesType
        let intrinsicClassAttribs = getJsxType(JSXNames.intrinsicClassAttributes, context)
        if !isErrorType(intrinsicClassAttribs) {
            let typeParams = getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(intrinsicClassAttribs.symbol)
            let hostClassType = getReturnTypeOfSignature(sig)
            var libraryManagedAttributeType: Type = .none
            if typeParams.exists {
                // apply JSX.IntrinsicClassAttributes<hostClassType, ...>
                let inferredArgs = fillMissingTypeArguments(.of(hostClassType), typeParams, getMinTypeArgumentCount(typeParams), context.isInJavaScriptFile)
                libraryManagedAttributeType = instantiateType(intrinsicClassAttribs, newTypeMapper(typeParams, inferredArgs))
            } else {
                libraryManagedAttributeType = intrinsicClassAttribs
            }
            apparentAttributesType = intersectTypes(libraryManagedAttributeType, apparentAttributesType)
        }
        let intrinsicAttribs = getJsxType(JSXNames.intrinsicAttributes, context)
        if !isErrorType(intrinsicAttribs) {
            apparentAttributesType = intersectTypes(intrinsicAttribs, apparentAttributesType)
        }
        return apparentAttributesType
    }

    func getJsxPropsTypeForSignatureFromMember(_ sig: Signature, _ forcedLookupLocation: Text) -> Type {
        if sig.composite.exists {
            // JSX Elements using the legacy `props`-field based lookup (eg, react class components) need to treat the `props` member as an input
            // instead of an output position when resolving the signature. We need to go back to the input signatures of the composite signature,
            // get the type of `props` on each return type individually, and then _intersect them_, rather than union them (as would normally occur
            // for a union signature). It's an unfortunate quirk of looking in the output of the signature for the type we want to use for the input.
            // The default behavior of `getTypeOfFirstParameterOfSignatureWithFallback` when no `props` member name is defined is much more sane.
            var results: Slice<Type> = .none
            for signature in sig.composite.signatures {
                let instance = getReturnTypeOfSignature(signature)
                if isTypeAny(instance) {
                    return instance
                }
                let propType = getTypeOfPropertyOfType(instance, forcedLookupLocation)
                if propType.isNone {
                    return .none
                }
                results.append(propType)
            }
            return getIntersectionType(results)
            // Same result for both union and intersection signatures
        }
        let instanceType = getReturnTypeOfSignature(sig)
        if isTypeAny(instanceType) {
            return instanceType
        }
        return getTypeOfPropertyOfType(instanceType, forcedLookupLocation)
    }

    func getJsxManagedAttributesFromLocatedAttributes(_ context: Node, _ ns: Symbol, _ attributesType: Type) -> Type {
        let managedSym = getJsxLibraryManagedAttributes(ns)
        if managedSym.exists {
            let ctorType = getStaticTypeOfReferencedJsxConstructor(context)
            let result = instantiateAliasOrInterfaceWithDefaults(managedSym, .of(ctorType, attributesType), context.isInJavaScriptFile)
            if result.exists {
                return result
            }
        }
        return attributesType
    }

    func instantiateAliasOrInterfaceWithDefaults(_ managedSym: Symbol, _ typeArguments: Slice<Type>, _ inJavaScript: Bool) -> Type {
        let declaredManagedType = getDeclaredTypeOfSymbol(managedSym)
        // fetches interface type, or initializes symbol links type parameters
        if managedSym.flags.has(.typeAlias) {
            let params = typeAliasLinks.get(managedSym).typeParameters
            if params.count >= typeArguments.count {
                let args = fillMissingTypeArguments(typeArguments, params, typeArguments.count, inJavaScript)
                if args.isEmpty {
                    return declaredManagedType
                }
                return getTypeAliasInstantiation(managedSym, args, .none)
            }
        }
        if declaredManagedType.objectFlags.has(.classOrInterface) && declaredManagedType.typeParameters.count >= typeArguments.count {
            let args = fillMissingTypeArguments(typeArguments, declaredManagedType.typeParameters, typeArguments.count, inJavaScript)
            return createTypeReference(declaredManagedType, args)
        }
        return .none
    }

    func getJsxLibraryManagedAttributes(_ jsxNamespace: Symbol) -> Symbol {
        if jsxNamespace.exists {
            return getSymbol(jsxNamespace.exports, JSXNames.libraryManagedAttributes, .type)
        }
        return .none
    }

    func getJsxElementTypeSymbol(_ jsxNamespace: Symbol) -> Symbol {
        // JSX.ElementType [symbol]
        if jsxNamespace.exists {
            return getSymbol(jsxNamespace.exports, JSXNames.elementType, .type)
        }
        return .none
    }

    // e.g. "props" for React.d.ts,
    // or InternalSymbolNameMissing if ElementAttributesProperty doesn't exist (which means all
    //
    //	non-intrinsic elements' attributes type is 'any'),
    //
    // or "" if it has 0 properties (which means every
    //
    //	non-intrinsic elements' attributes type is the element instance type)
    func getJsxElementPropertiesName(_ jsxNamespace: Symbol) -> Text {
        return getNameFromJsxElementAttributesContainer(JSXNames.elementAttributesProperty, jsxNamespace)
    }

    func getJsxElementChildrenPropertyName(_ jsxNamespace: Symbol) -> Text {
        if compilerOptions.jsx == .reactJSX || compilerOptions.jsx == .reactJSXDev {
            // In these JsxEmit modes the children property is fixed to 'children'
            return SymbolName.children
        }
        return getNameFromJsxElementAttributesContainer(JSXNames.elementChildrenAttribute, jsxNamespace)
    }

    // Look into JSX namespace and then look for container with matching name as nameOfAttribPropContainer.
    // Get a single property from that container if existed. Report an error if there are more than one property.
    //
    // @param nameOfAttribPropContainer a string of value JsxNames.ElementAttributesPropertyNameContainer or JsxNames.ElementChildrenAttributeNameContainer
    //
    //	if other string is given or the container doesn't exist, return undefined.
    func getNameFromJsxElementAttributesContainer(_ nameOfAttribPropContainer: Text, _ jsxNamespace: Symbol) -> Text {
        // JSX.ElementAttributesProperty | JSX.ElementChildrenAttribute [symbol]
        if jsxNamespace.exists {
            let jsxElementAttribPropInterfaceSym = getSymbol(jsxNamespace.exports, nameOfAttribPropContainer, .type)
            if jsxElementAttribPropInterfaceSym.exists {
                let jsxElementAttribPropInterfaceType = getDeclaredTypeOfSymbol(jsxElementAttribPropInterfaceSym)
                let propertiesOfJsxElementAttribPropInterface = getPropertiesOfType(jsxElementAttribPropInterfaceType)
                // Element Attributes has zero properties, so the element attributes type will be the class instance type
                if propertiesOfJsxElementAttribPropInterface.isEmpty {
                    return Text.none
                }
                if propertiesOfJsxElementAttribPropInterface.count == 1 {
                    return propertiesOfJsxElementAttribPropInterface[0].name
                }
                if propertiesOfJsxElementAttribPropInterface.count > 1 && !jsxElementAttribPropInterfaceSym.declarationList.isEmpty {
                    // More than one property on ElementAttributesProperty is an error
                    error(jsxElementAttribPropInterfaceSym.declarationList[0], .the_global_type_JSX_0_may_not_have_more_than_one_property, [.string(nameOfAttribPropContainer)])
                }
            }
        }
        return SymbolName.missing
    }

    func getStaticTypeOfReferencedJsxConstructor(_ context: Node) -> Type {
        if context.kind == .jsxOpeningFragment {
            return getJSXFragmentType(context)
        }
        if isJsxIntrinsicTagName(context.tagName) {
            let result = getIntrinsicAttributesTypeFromJsxOpeningLikeElement(context)
            let fakeSignature = createSignatureForJSXIntrinsic(context, result)
            return getOrCreateTypeFromSignature(fakeSignature)
        }
        let tagType = checkExpressionCached(context.tagName)
        if tagType.flags.has(.stringLiteral) {
            let result = getIntrinsicAttributesTypeFromStringLiteralType(tagType, context)
            if result.isNone {
                return errorType
            }
            let fakeSignature = createSignatureForJSXIntrinsic(context, result)
            return getOrCreateTypeFromSignature(fakeSignature)
        }
        return tagType
    }

    func getIntrinsicAttributesTypeFromStringLiteralType(_ t: Type, _ location: Node) -> Type {
        // If the elemType is a stringLiteral type, we can then provide a check to make sure that the string literal type is one of the Jsx intrinsic element type
        // For example:
        //      var CustomTag: "h1" = "h1";
        //      <CustomTag> Hello World </CustomTag>
        let intrinsicElementsType = getJsxType(JSXNames.intrinsicElements, location)
        if !isErrorType(intrinsicElementsType) {
            let stringLiteralTypeName = getStringLiteralValue(t)
            let intrinsicProp = getPropertyOfType(intrinsicElementsType, stringLiteralTypeName)
            if intrinsicProp.exists {
                return getTypeOfSymbol(intrinsicProp)
            }
            let indexSignatureType = getIndexTypeOfType(intrinsicElementsType, stringType)
            if indexSignatureType.exists {
                return indexSignatureType
            }
            return .none
        }
        // If we need to report an error, we already done so here. So just return any to prevent any more error downstream
        return anyType
    }

    func getJsxReferenceKind(_ node: Node) -> JsxReferenceKind {
        if isJsxIntrinsicTagName(node.tagName) {
            return .mixed
        }
        let tagType = getApparentType(checkExpression(node.tagName))
        if !getSignaturesOfType(tagType, .construct).isEmpty {
            return .component
        }
        if !getSignaturesOfType(tagType, .call).isEmpty {
            return .function
        }
        return .mixed
    }

    func createSignatureForJSXIntrinsic(_ node: Node, _ result: Type) -> Signature {
        var elementType = errorType
        if case let namespace = getJsxNamespaceAt(node), namespace.exists {
            if case let typeSymbol = getSymbol(getExportsOfSymbol(namespace), JSXNames.element, .type), typeSymbol.exists {
                elementType = getDeclaredTypeOfSymbol(typeSymbol)
            }
        }
        // returnNode := typeSymbol && c.nodeBuilder.symbolToEntityName(typeSymbol, ast.SymbolFlagsType, node)
        // declaration := factory.createFunctionTypeNode(nil, []ParameterDeclaration{factory.createParameterDeclaration(nil, nil /*dotDotDotToken*/, "props", nil /*questionToken*/, c.nodeBuilder.typeToTypeNode(result, node))}, ifElse(returnNode != nil, factory.createTypeReferenceNode(returnNode, nil /*typeArguments*/), factory.createKeywordTypeNode(ast.KindAnyKeyword)))
        let parameterSymbol = newSymbol(.functionScopedVariable, Text("props"))
        valueSymbolLinks.get(parameterSymbol).resolvedType = result
        return newSignature(.none, .none, .none, .none, .of(parameterSymbol), elementType, .none, 1)
    }

    // Get attributes type of the given intrinsic opening-like Jsx element by resolving the tag name.
    // The function is intended to be called from a function which has checked that the opening element is an intrinsic element.
    // @param node an intrinsic JSX opening-like element
    func getIntrinsicAttributesTypeFromJsxOpeningLikeElement(_ node: Node) -> Type {
        assert(isJsxIntrinsicTagName(node.tagName))
        let links = jsxElementLinks.get(node)
        if links.resolvedJsxElementAttributesType.exists {
            return links.resolvedJsxElementAttributesType
        }
        let symbol = getIntrinsicTagSymbol(node)
        if links.jsxFlags.has(.intrinsicNamedElement) {
            links.resolvedJsxElementAttributesType = getTypeOfSymbol(symbol).or(errorType)
            return links.resolvedJsxElementAttributesType
        }
        if links.jsxFlags.has(.intrinsicIndexedElement) {
            let indexInfo = getApplicableIndexInfoForName(getJsxType(JSXNames.intrinsicElements, node), node.tagName.text)
            if indexInfo.exists {
                links.resolvedJsxElementAttributesType = indexInfo.valueType
                return links.resolvedJsxElementAttributesType
            }
        }
        links.resolvedJsxElementAttributesType = errorType
        return links.resolvedJsxElementAttributesType
    }

    // Looks up an intrinsic tag name and returns a symbol that either points to an intrinsic
    // property (in which case nodeLinks.jsxFlags will be IntrinsicNamedElement) or an intrinsic
    // string index signature (in which case nodeLinks.jsxFlags will be IntrinsicIndexedElement).
    // May also return unknownSymbol if both of these lookups fail.
    @discardableResult
    func getIntrinsicTagSymbol(_ node: Node) -> Symbol {
        let links = symbolNodeLinks.get(node)
        if links.resolvedSymbol.exists {
            return links.resolvedSymbol
        }
        let intrinsicElementsType = getJsxType(JSXNames.intrinsicElements, node)
        if !isErrorType(intrinsicElementsType) {
            // Property case
            let tagName = node.tagName
            if !(tagName.kind == .identifier) && !(tagName.kind == .jsxNamespacedName) {
                fatalError("Invalid tag name")
            }
            let propName = tagName.text
            let intrinsicProp = getPropertyOfType(intrinsicElementsType, propName)
            if intrinsicProp.exists {
                jsxElementLinks.get(node).jsxFlags |= .intrinsicNamedElement
                links.resolvedSymbol = intrinsicProp
                return links.resolvedSymbol
            }
            // Intrinsic string indexer case
            let indexSymbol = getApplicableIndexSymbol(intrinsicElementsType, getStringLiteralType(propName))
            if indexSymbol.exists {
                jsxElementLinks.get(node).jsxFlags |= .intrinsicIndexedElement
                links.resolvedSymbol = indexSymbol
                return links.resolvedSymbol
            }
            if getTypeOfPropertyOrIndexSignatureOfType(intrinsicElementsType, propName).exists {
                jsxElementLinks.get(node).jsxFlags |= .intrinsicIndexedElement
                links.resolvedSymbol = intrinsicElementsType.symbol
                return links.resolvedSymbol
            }
            // Wasn't found
            error(node, .property_0_does_not_exist_on_type_1, [.string(tagName.text), .string(Text("JSX.") + JSXNames.intrinsicElements)])
            links.resolvedSymbol = unknownSymbol
            return links.resolvedSymbol
        }
        if noImplicitAny {
            error(node, .jSX_element_implicitly_has_type_any_because_no_interface_JSX_0_exists, [.string(JSXNames.intrinsicElements)])
        }
        links.resolvedSymbol = unknownSymbol
        return links.resolvedSymbol
    }

    func getJsxStatelessElementTypeAt(_ location: Node) -> Type {
        let jsxElementType = getJsxElementTypeAt(location)
        if jsxElementType.isNone {
            return .none
        }
        return getUnionType(.of(jsxElementType, nullType))
    }

    func getJsxElementClassTypeAt(_ location: Node) -> Type {
        let t = getJsxType(JSXNames.elementClass, location)
        if isErrorType(t) {
            return .none
        }
        return t
    }

    func getJsxElementTypeAt(_ location: Node) -> Type {
        return getJsxType(JSXNames.element, location)
    }

    func getJsxElementTypeTypeAt(_ location: Node) -> Type {
        let ns = getJsxNamespaceAt(location)
        if ns.isNone {
            return .none
        }
        let sym = getJsxElementTypeSymbol(ns)
        if sym.isNone {
            return .none
        }
        let t = instantiateAliasOrInterfaceWithDefaults(sym, .none, location.isInJavaScriptFile)
        if t.isNone || isErrorType(t) {
            return .none
        }
        return t
    }

    func getJsxType(_ name: Text, _ location: Node) -> Type {
        if case let namespace = getJsxNamespaceAt(location), namespace.exists {
            if case let exports = getExportsOfSymbol(namespace), exports.exists {
                if case let typeSymbol = getSymbol(exports, name, .type), typeSymbol.exists {
                    return getDeclaredTypeOfSymbol(typeSymbol)
                }
            }
        }
        return errorType
    }

    func getJsxNamespaceAt(_ location: Node) -> Symbol {
        var links: JsxElementLinks = .none
        if location.exists {
            links = jsxElementLinks.get(location)
        }
        if links.exists && links.jsxNamespace.exists && links.jsxNamespace != unknownSymbol {
            return links.jsxNamespace
        }
        if links.isNone || links.jsxNamespace != unknownSymbol {
            var resolvedNamespace = getJsxNamespaceContainerForImplicitImport(location)
            if resolvedNamespace.isNone || resolvedNamespace == unknownSymbol {
                let namespaceName = getJsxNamespace(location)
                resolvedNamespace = resolveName(location, namespaceName, .namespace, nil, false, false)
            }
            if resolvedNamespace.exists {
                let candidate = resolveSymbol(getSymbol(getExportsOfSymbol(resolveSymbol(resolvedNamespace)), JSXNames.jsx, .namespace))
                if candidate.exists && candidate != unknownSymbol {
                    if links.exists {
                        links.jsxNamespace = candidate
                    }
                    return candidate
                }
            }
            if links.exists {
                links.jsxNamespace = unknownSymbol
            }
        }
        // JSX global fallback
        let s = resolveSymbol(getGlobalSymbol(JSXNames.jsx, .namespace, nil))
        if s == unknownSymbol {
            return .none
        }
        return s
    }

    func getJsxNamespace(_ location: Node) -> Text {
        if location.exists {
            let file = location.sourceFile
            if file.exists {
                let links = sourceFileLinks.get(file)
                if location.kind == .jsxOpeningFragment {
                    if !links.localJsxFragmentNamespace.isEmpty {
                        return links.localJsxFragmentNamespace
                    }
                    let jsxFragmentPragma: Pragma! = getPragmaFromSourceFile(file, Text("jsxfrag"))
                    if jsxFragmentPragma != nil {
                        links.localJsxFragmentFactory = parseIsolatedEntityName(jsxFragmentPragma.arguments["factory"]?.value)
                        if links.localJsxFragmentFactory.exists {
                            links.localJsxFragmentNamespace = getFirstIdentifier(links.localJsxFragmentFactory).text
                            return links.localJsxFragmentNamespace
                        }
                    }
                    let entity = getJsxFragmentFactoryEntity(location)
                    if entity.exists {
                        links.localJsxFragmentFactory = entity
                        links.localJsxFragmentNamespace = getFirstIdentifier(entity).text
                        return links.localJsxFragmentNamespace
                    }
                } else {
                    let localJsxNamespace = getLocalJsxNamespace(file)
                    if !localJsxNamespace.isEmpty {
                        links.localJsxNamespace = localJsxNamespace
                        return links.localJsxNamespace
                    }
                }
            }
        }
        if _jsxNamespace.isEmpty {
            _jsxNamespace = Text("React")
            if !compilerOptions.jsxFactory.isEmpty {
                _jsxFactoryEntity = parseIsolatedEntityName(compilerOptions.jsxFactory.string)
                if _jsxFactoryEntity.exists {
                    _jsxNamespace = getFirstIdentifier(_jsxFactoryEntity).text
                }
            } else if !compilerOptions.reactNamespace.isEmpty {
                _jsxNamespace = compilerOptions.reactNamespace
            }
        }
        if _jsxFactoryEntity.isNone {
            _jsxFactoryEntity = factory.makeQualifiedName(left: factory.makeIdentifier(text: _jsxNamespace), right: factory.makeIdentifier(text: Text("createElement")))
        }
        return _jsxNamespace
    }

    func getLocalJsxNamespace(_ file: SourceFileNode) -> Text {
        let links = sourceFileLinks.get(file)
        if !links.localJsxNamespace.isEmpty {
            return links.localJsxNamespace
        }
        let jsxPragma: Pragma! = getPragmaFromSourceFile(file, Text("jsx"))
        if jsxPragma != nil {
            links.localJsxFactory = parseIsolatedEntityName(jsxPragma.arguments["factory"]?.value)
            if links.localJsxFactory.exists {
                links.localJsxNamespace = getFirstIdentifier(links.localJsxFactory).text
                return links.localJsxNamespace
            }
        }
        return Text.none
    }

    func getJsxFactoryEntity(_ location: Node) -> Node {
        if location.exists {
            getJsxNamespace(location)
            if case let localJsxFactory = sourceFileLinks.get(location.sourceFile).localJsxFactory, localJsxFactory.exists {
                return localJsxFactory
            }
        }
        return _jsxFactoryEntity
    }

    func getJsxFragmentFactoryEntity(_ location: Node) -> Node {
        if location.exists {
            let file = location.sourceFile
            if file.exists {
                let links = sourceFileLinks.get(file)
                if links.localJsxFragmentFactory.exists {
                    return links.localJsxFragmentFactory
                }
                let jsxFragPragma: Pragma! = getPragmaFromSourceFile(file, Text("jsxfrag"))
                if jsxFragPragma != nil {
                    links.localJsxFragmentFactory = parseIsolatedEntityName(jsxFragPragma.arguments["factory"]?.value)
                    return links.localJsxFragmentFactory
                }
            }
        }
        if !compilerOptions.jsxFragmentFactory.isEmpty {
            return parseIsolatedEntityName(compilerOptions.jsxFragmentFactory.string)
        }
        return .none
    }

    func parseIsolatedEntityName(_ name: String?) -> Node {
        let result = Parser.parseEntityName(name ?? "", cache: scanCache)
        if result.exists {
            markAsSynthetic(result)
        }
        return result
    }

    func getJsxNamespaceContainerForImplicitImport(_ location: Node) -> Symbol {
        let file = location.sourceFile
        let links = jsxElementLinks.get(file.node)
        if links.jsxImplicitImportContainer.exists {
            return links.jsxImplicitImportContainer == unknownSymbol ? .none : links.jsxImplicitImportContainer
        }
        var canonicalErrorTag = links.firstJSXTagInFile
        if canonicalErrorTag.isNone {
            func visit(_ node: Node) -> Bool {
                if node.kind == .jsxElement || node.kind == .jsxSelfClosingElement {
                    links.firstJSXTagInFile = node
                    return true
                }
                if node.kind == .jsxFragment {
                    links.firstJSXTagInFile = node.asJsxFragment.openingFragment  // to match strada, fragments issue errors on the opening fragment instead of the whole tag
                    return true
                }
                return node.forEachChild(visit)
            }
            file.forEachChild(visit)
            canonicalErrorTag = links.firstJSXTagInFile
        }
        let (moduleReference, specifier) = getJSXRuntimeImportSpecifier(file)
        if moduleReference.isEmpty {
            return .none
        }
        let errorMessage: Message! = Message.this_JSX_tag_requires_the_module_path_0_to_exist_but_none_could_be_found_Make_sure_you_have_types_for_the_appropriate_package_installed
        let mod = resolveExternalModule(specifier.or(canonicalErrorTag), moduleReference, errorMessage, canonicalErrorTag, false, .none)
        var result: Symbol = .none
        if mod.exists && mod != unknownSymbol {
            result = getMergedSymbol(resolveSymbol(mod))
        }
        links.jsxImplicitImportContainer = result.or(unknownSymbol)
        return result
    }

    func getJSXRuntimeImportSpecifier(_ file: SourceFileNode) -> (Text, Node) {
        let specifier = program.getJSXRuntimeImportSpecifier(file)
        return (specifier.exists ? specifier.text : .none, specifier)
    }
}

@discardableResult
func markAsSynthetic(_ node: Node) -> Bool {
    node.loc = TextRange(-1, -1)
    node.forEachChild(markAsSynthetic)
    return false
}
