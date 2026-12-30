extension Checker {
    // Check if a parameter or catch variable (or their bindings elements) is assigned anywhere
    func isSomeSymbolAssigned(_ rootDeclaration: Node) -> Bool {
        return isSomeSymbolAssignedWorker(rootDeclaration.name)
    }

    func isSomeSymbolAssignedWorker(_ node: Node) -> Bool {
        if node.kind == .identifier {
            return isSymbolAssigned(getSymbolOfDeclaration(node.parent))
        }
        return node.elements.nodes.some({ e in e.name.exists && isSomeSymbolAssignedWorker(e.name) })
    }

    func getTargetType(_ t: Type) -> Type {
        if t.objectFlags.has(.reference) {
            return t.target
        }
        return t
    }

    func getNarrowableTypeForReference(_ t: Type, _ reference: Node, _ checkMode: CheckMode) -> Type {
        var t = t
        if isNoInferType(t) {
            t = t.baseType
        }
        // When the type of a reference is or contains an instantiable type with a union type constraint, and
        // when the reference is in a constraint position (where it is known we'll obtain the apparent type) or
        // has a contextual type containing no top-level instantiables (meaning constraints will determine
        // assignability), we substitute constraints for all instantiables in the type of the reference to give
        // control flow analysis an opportunity to narrow it further. For example, for a reference of a type
        // parameter type 'T extends string | undefined' with a contextual type 'string', we substitute
        // 'string | undefined' to give control flow analysis the opportunity to narrow to type 'string'.
        let substituteConstraints = !checkMode.has(.inferential) && someType(t, isGenericTypeWithUnionConstraint) && (isConstraintPosition(t, reference) || hasContextualTypeWithNoGenericTypes(reference, checkMode))
        if substituteConstraints {
            return mapType(t, getBaseConstraintOrType)
        }
        return t
    }

    func isConstraintPosition(_ t: Type, _ node: Node) -> Bool {
        let parent = node.parent
        // In an element access obj[x], we consider obj to be in a constraint position, except when obj is of
        // a generic type without a nullable constraint and x is a generic type. This is because when both obj
        // and x are of generic types T and K, we want the resulting type to be T[K].
        return parent.kind == .propertyAccessExpression || parent.kind == .qualifiedName || (parent.kind == .callExpression || parent.kind == .newExpression) && parent.expression == node || parent.kind == .elementAccessExpression && parent.expression == node && !(someType(t, isGenericTypeWithoutNullableConstraint) && isGenericIndexType(getTypeOfExpression(parent.asElementAccessExpression.argumentExpression)))
    }

    func isGenericTypeWithUnionConstraint(_ t: Type) -> Bool {
        if t.flags.has(.intersection) {
            return t.types.some(isGenericTypeWithUnionConstraint)
        }
        return t.flags.has(.instantiable) && getBaseConstraintOrType(t).flags.has(.nullable | .union)
    }

    func isGenericTypeWithoutNullableConstraint(_ t: Type) -> Bool {
        if t.flags.has(.intersection) {
            return t.types.some(isGenericTypeWithoutNullableConstraint)
        }
        return t.flags.has(.instantiable) && !maybeTypeOfKind(getBaseConstraintOrType(t), .nullable)
    }

    func hasContextualTypeWithNoGenericTypes(_ node: Node, _ checkMode: CheckMode) -> Bool {
        // Computing the contextual type for a child of a JSX element involves resolving the type of the
        // element's tag name, so we exclude that here to avoid circularities.
        // If check mode has `CheckMode.RestBindingElement`, we skip binding pattern contextual types,
        // as we want the type of a rest element to be generic when possible.
        if (node.kind == .identifier || node.kind == .propertyAccessExpression || node.kind == .elementAccessExpression) && !((node.parent.kind == .jsxOpeningElement || node.parent.kind == .jsxSelfClosingElement) && node.parent.tagName == node) {
            let contextualType = getContextualType(node, checkMode.has(.restBindingElement) ? .skipBindingPatterns : .none)
            if contextualType.exists {
                return !isGenericType(contextualType)
            }
        }
        return false
    }

    func getNonUndefinedType(_ t: Type) -> Type {
        var typeOrConstraint = t
        if someType(t, isGenericTypeWithUndefinedConstraint) {
            typeOrConstraint = mapType(t, { (t: Type) -> Type in
                if t.flags.has(.instantiable) {
                    return getBaseConstraintOrType(t)
                }
                return t
            })
        }
        return getTypeWithFacts(typeOrConstraint, .neUndefined)
    }

    func isGenericTypeWithUndefinedConstraint(_ t: Type) -> Bool {
        if t.flags.has(.instantiable) {
            let constraint = getBaseConstraintOfType(t)
            if constraint.exists {
                return maybeTypeOfKind(constraint, .undefined)
            }
        }
        return false
    }

    func getActualTypeVariable(_ t: Type) -> Type {
        if t.flags.has(.substitution) {
            return getActualTypeVariable(t.baseType)
        }
        if t.flags.has(.indexedAccess) {
            let objectType = getActualTypeVariable(t.objectType)
            let indexType = getActualTypeVariable(t.indexType)
            if objectType != t.objectType || indexType != t.indexType {
                return getIndexedAccessType(objectType, indexType)
            }
        }
        return getNonDistributedTypeParameter(t)
    }

    // Returns the symbol associated with a given AST node. Do *not* use this function in the checker itself! It should
    // be used only by the language service and external tools. The semantics of the function are deliberately "fuzzy"
    // and aim to just return *some* symbol for the node. To obtain the symbol associated with a node for type checking
    // purposes, use appropriate function for the context, e.g. `getResolvedSymbol` for an expression identifier,
    // `getSymbolOfDeclaration` for a declaration, etc.
    func getSymbolAtLocation(_ node: Node, _ ignoreErrors: Bool) -> Symbol {
        if node.kind == .sourceFile {
            if isExternalOrCommonJSModule(node.asSourceFile) {
                return getMergedSymbol(node.symbol)
            }
            return .none
        }
        let parent = node.parent
        let grandParent = parent.parent
        if node.flags.has(.inWithStatement) {
            // We cannot answer semantic questions within a with block, do not proceed any further
            return .none
        }
        if isDeclarationNameOrImportPropertyName(node) {
            // This is a declaration, call getSymbolOfNode
            let parentSymbol = getSymbolOfDeclaration(parent)
            if isImportOrExportSpecifier(parent) && parent.propertyName == node {
                return getImmediateAliasedSymbol(parentSymbol)
            }
            return parentSymbol
        } else if isLiteralComputedPropertyDeclarationName(node) {
            return getSymbolOfDeclaration(grandParent)
        }
        if node.kind == .identifier {
            if isInRightSideOfImportOrExportAssignment(node) {
                return getSymbolOfNameOrPropertyAccessExpression(node)
            } else if parent.kind == .bindingElement && grandParent.kind == .objectBindingPattern && node == parent.propertyName {
                let typeOfPattern = getTypeOfNode(grandParent)
                if case let propertyDeclaration = getPropertyOfType(typeOfPattern, node.text), propertyDeclaration.exists {
                    return propertyDeclaration
                }
            } else if parent.kind == .metaProperty && parent.name == node {
                let metaProp = parent.asMetaProperty
                if metaProp.keywordToken == .newKeyword && node.text == "target" {
                    // `target` in `new.target`
                    return checkNewTargetMetaProperty(parent).symbol
                }
                // The `meta` in `import.meta` could be given `getTypeOfNode(parent).symbol` (the `ImportMeta` interface symbol), but
                // we have a fake expression type made for other reasons already, whose transient `meta`
                // member should more exactly be the kind of (declarationless) symbol we want.
                // (See #44364 and #45031 for relevant implementation PRs)
                if metaProp.keywordToken == .importKeyword && node.text == "meta" {
                    return member(Text("meta"), of: getGlobalImportMetaExpressionType())
                }
                // no other meta properties are valid syntax, thus no others should have symbols
                return .none
            } else if parent.kind == .jsDocParameterTag && parent.name == node {
                if case let fn = getNodeAtPosition(node.sourceFile, node.pos, false), fn.exists, fn.isFunctionLike {
                    for param in fn.parameters.nodes {
                        if param.name.kind == .identifier && param.name.text == node.text {
                            return getSymbolOfNode(param)
                        }
                    }
                }
            }
        }
        switch node.kind {
        case .identifier, .privateIdentifier, .propertyAccessExpression, .qualifiedName:
            if !isThisInTypeQuery(node) {
                return getSymbolOfNameOrPropertyAccessExpression(node)
            }
            fallthrough
        case .thisKeyword:
            let container = getThisContainer(node, false, false)
            if container.isFunctionLike {
                let sig = getSignatureFromDeclaration(container)
                if sig.thisParameter.exists {
                    return sig.thisParameter
                }
            }
            if isInExpressionContext(node) {
                return checkExpression(node).symbol
            }
            fallthrough
        case .thisType:
            return getTypeFromThisTypeNode(node).symbol
        case .superKeyword:
            return checkExpression(node).symbol
        case .constructorKeyword:
            // constructor keyword for an overload, should take us to the definition if it exist
            let constructorDeclaration = parent
            if constructorDeclaration.exists && constructorDeclaration.kind == .constructor {
                return constructorDeclaration.parent.symbol
            }
            return .none
        case .stringLiteral, .noSubstitutionTemplateLiteral:
            // 1). import x = require("./mo/*gotToDefinitionHere*/d")
            // 2). External module name in an import declaration
            // 3). Require in Javascript
            // 4). type A = import("./f/*gotToDefinitionHere*/oo")
            if (isExternalModuleImportEqualsDeclaration(grandParent) && getExternalModuleImportEqualsDeclarationExpression(grandParent) == node) || ((parent.kind == .importDeclaration || parent.kind == .jsImportDeclaration || parent.kind == .exportDeclaration) && getExternalModuleName(parent) == node) || isVariableDeclarationInitializedToRequire(grandParent) || isImportCall(parent) || (parent.kind == .literalType && isLiteralImportTypeNode(grandParent) && grandParent.asImportTypeNode.argument == parent) {
                return resolveExternalModuleName(node, node, ignoreErrors, getImportAttributesTypeForModuleSpecifier(node))
            }
            if parent.kind == .callExpression && isBindableObjectDefinePropertyCall(parent) && parent.arguments.nodes[1] == node {
                return getSymbolOfDeclaration(parent)
            }
            fallthrough
        case .numericLiteral:
            // index access
            var objectType: Type = .none
            if parent.kind == .elementAccessExpression {
                if parent.asElementAccessExpression.argumentExpression == node {
                    objectType = getTypeOfExpression(parent.expression)
                }
            } else if parent.kind == .literalType && grandParent.kind == .indexedAccessType {
                objectType = getTypeFromTypeNode(grandParent.asIndexedAccessTypeNode.objectType)
            }
            if objectType.exists {
                return getPropertyOfType(objectType, node.text)
            }
            return .none
        case .defaultKeyword, .functionKeyword, .equalsGreaterThanToken, .classKeyword:
            return getSymbolOfNode(node.parent)
        case .importType:
            if isLiteralImportTypeNode(node) {
                return getSymbolAtLocation(node.asImportTypeNode.argument.asLiteralTypeNode.literal, ignoreErrors)
            }
            return .none
        case .exportKeyword:
            if parent.kind == .exportAssignment {
                if parent.symbol.isNone {
                    fatalError("Symbol should be defined")
                }
                return parent.symbol
            }
            return .none
        case .importKeyword:
            if isImportPhaseMetaProperty(node.parent) {
                return .none
            }
            fallthrough
        case .newKeyword:
            if parent.kind == .metaProperty {
                return checkMetaPropertyKeyword(parent).symbol
            }
            return .none
        case .instanceOfKeyword:
            if parent.kind == .binaryExpression {
                let t = getTypeOfExpression(parent.asBinaryExpression.right)
                let hasInstanceMethodType = getSymbolHasInstanceMethodOfObjectType(t)
                if hasInstanceMethodType.exists && hasInstanceMethodType.symbol.exists {
                    return hasInstanceMethodType.symbol
                }
                return t.symbol
            }
            return .none
        case .metaProperty:
            return checkExpression(node).symbol
        case .jsxNamespacedName:
            if isJsxTagName(node) && isJsxIntrinsicTagName(node) {
                let symbol = getIntrinsicTagSymbol(node.parent)
                if symbol == unknownSymbol {
                    return .none
                }
                return symbol
            }
            fallthrough
        default:
            return .none
        }
    }

    func getIndexSignaturesAtLocation(_ node: Node) -> Slice<Node> {
        var signatures: Slice<Node> = .none
        if node.kind == .identifier && node.parent.kind == .propertyAccessExpression && node.parent.name == node {
            let keyType = getLiteralTypeFromPropertyName(node)
            let objectType = getTypeOfExpression(node.parent.expression)
            for t in objectType.distributed {
                for info in getApplicableIndexInfos(t, keyType) {
                    if info.declaration.exists {
                        signatures = signatures.appendingIfUnique(info.declaration)
                    }
                }
            }
        }
        return signatures
    }

    func getSymbolOfNameOrPropertyAccessExpression(_ name: Node) -> Symbol {
        var name = name
        if isDeclarationName(name) {
            return getSymbolOfNode(name.parent)
        }
        if name.parent.kind == .exportAssignment && isEntityNameExpression(name) {
            // Even an entity name expression that doesn't resolve as an entityname may still typecheck as a property access expression
            let success = resolveEntityName(name, .value | .type | .namespace | .alias, true, false, .none)
            if success.exists && success != unknownSymbol {
                return success
            }
        } else if isEntityName(name) && isInRightSideOfImportOrExportAssignment(name) {
            // Since we already checked for ExportAssignment, this really could only be an Import
            let importEqualsDeclaration = findAncestorKind(name, .importEqualsDeclaration)
            if importEqualsDeclaration.isNone {
                fatalError("ImportEqualsDeclaration should be defined")
            }
            return getSymbolOfPartOfRightHandSideOfImportEquals(name)
        }
        if isEntityName(name) {
            let possibleImportNode = isImportTypeQualifierPart(name)
            if possibleImportNode.exists {
                getTypeFromTypeNode(possibleImportNode)
                let sym = getResolvedSymbolOrNil(name)
                return sym == unknownSymbol ? .none : sym
            }
        }
        while isRightSideOfQualifiedNameOrPropertyAccess(name) {
            name = name.parent
        }
        if isInNameOfExpressionWithTypeArgumentsOrHeritageTypeReference(name) {
            var meaning: SymbolFlags = .none
            if name.parent.kind == .expressionWithTypeArguments || name.parent.kind == .typeReference {
                // A heritage element name may appear in type space, value space, or both;
                // ensure the meaning matches its context.
                meaning = isPartOfTypeNode(name) ? .type : .value
                // In a class 'extends' clause we are also looking for a value.
                if isExpressionWithTypeArgumentsInClassExtendsClause(name.parent) {
                    meaning = meaning | .value
                }
            } else {
                meaning = .namespace
            }
            meaning = meaning | .alias
            var entityNameSymbol: Symbol = .none
            if isEntityNameExpression(name) {
                entityNameSymbol = resolveEntityName(name, meaning, true, false, .none)
            }
            if entityNameSymbol.exists {
                return entityNameSymbol
            }
        }
        if isExpressionNode(name) {
            if name.isMissing {
                // Missing entity name.
                return .none
            }
            let isJSDoc = isJSDocNameReferenceContext(name)
            if name.kind == .identifier {
                if isJsxTagName(name) && isJsxIntrinsicTagName(name) {
                    let symbol = getIntrinsicTagSymbol(name.parent)
                    return symbol == unknownSymbol ? .none : symbol
                }
                let meaning: SymbolFlags = isJSDoc ? .value | .type | .namespace : .value
                var location: Node = .none
                if isJSDoc {
                    location = getHostSignatureFromJSDoc(name)
                }
                var result = resolveEntityName(name, meaning, true, true, location)
                if result.isNone && isJSDoc {
                    if case let container = findAncestor(name, isClassOrInterfaceLike), container.exists {
                        let symbol = getSymbolOfDeclaration(container)
                        // Handle unqualified references to class static members and class or interface instance members
                        result = getMergedSymbol(getSymbol(getExportsOfSymbol(symbol), name.text, meaning))
                        if result.isNone {
                            result = getPropertyOfType(getDeclaredTypeOfSymbol(symbol), name.text)
                        }
                    }
                }
                return result
            } else if name.kind == .privateIdentifier {
                return getSymbolForPrivateIdentifierExpression(name)
            } else if name.kind == .propertyAccessExpression || name.kind == .qualifiedName {
                let links = symbolNodeLinks.get(name)
                if links.resolvedSymbol.exists {
                    return links.resolvedSymbol
                }
                if name.kind == .propertyAccessExpression {
                    checkPropertyAccessExpression(name, .normal, false)
                    if links.resolvedSymbol.isNone && !(name.name.kind == .privateIdentifier) {
                        links.resolvedSymbol = getApplicableIndexSymbol(checkExpressionCached(name.expression), getLiteralTypeFromPropertyName(name.name))
                    }
                } else {
                    checkQualifiedName(name, .normal)
                }
                if links.resolvedSymbol.isNone && isJSDoc && name.kind == .qualifiedName {
                    return resolveJSDocMemberName(name)
                }
                return links.resolvedSymbol
            }
        } else if isEntityName(name) && isTypeReferenceIdentifier(name) {
            let meaning: SymbolFlags = name.parent.kind == .typeReference ? .type : .namespace
            let symbol = resolveEntityName(name, meaning, true, true, .none)
            if symbol.exists && symbol != unknownSymbol {
                return symbol
            }
            if isNameOfHeritageClauseTypeReference(name) {
                return .none
            }
            return getUnresolvedSymbolForEntityName(name)
        }
        if name.parent.kind == .typePredicate {
            return resolveEntityName(name, .functionScopedVariable, true, false, .none)
        }
        return .none
    }

    func isThisPropertyAndThisTyped(_ node: Node) -> Bool {
        if node.expression.kind == .thisKeyword {
            let container = getThisContainer(node, false, false)
            if container.isFunctionLike {
                let containingLiteral = getContainingObjectLiteral(container)
                if containingLiteral.exists {
                    let contextualType = getApparentTypeOfContextualType(containingLiteral, .none)
                    let t = getThisTypeOfObjectLiteralFromContextualType(containingLiteral, contextualType)
                    return t.exists && !isTypeAny(t)
                }
            }
        }
        return false
    }

    func getTypeOfNode(_ node: Node) -> Type {
        if node.kind == .sourceFile && !isExternalOrCommonJSModule(node.asSourceFile) {
            return errorType
        }
        if node.flags.has(.inWithStatement) {
            // We cannot answer semantic questions within a with block, do not proceed any further
            return errorType
        }
        let (classDecl, isImplements) = tryGetClassImplementingOrExtendingHeritageClauseElement(node)
        var classType: Type = .none
        if classDecl.exists {
            classType = getDeclaredTypeOfClassOrInterface(getSymbolOfDeclaration(classDecl))
        }
        if isPartOfTypeNode(node) {
            let typeFromTypeNode = getTypeFromTypeNode(node)
            if classType.exists {
                return getTypeWithThisArgument(typeFromTypeNode, classType.thisType, false)
            }
            return typeFromTypeNode
        }
        if isExpressionNode(node) {
            return getRegularTypeOfExpression(node)
        }
        if classType.exists && !isImplements {
            // A SyntaxKind.ExpressionWithTypeArguments is considered a type node, except when it occurs in the
            // extends clause of a class. We handle that case here.
            let baseType = getBaseTypes(classType).first
            if baseType.exists {
                return getTypeWithThisArgument(baseType, classType.thisType, false)
            }
            return errorType
        }
        if isTypeDeclaration(node) {
            // In this case, we call getSymbolOfDeclaration instead of getSymbolAtLocation because it is a declaration
            let symbol = getSymbolOfDeclaration(node)
            return getDeclaredTypeOfSymbol(symbol)
        }
        if isTypeDeclarationName(node) {
            let symbol = getSymbolAtLocation(node, false)
            if symbol.exists {
                return getDeclaredTypeOfSymbol(symbol)
            }
            return errorType
        }
        if node.kind == .bindingElement {
            let t = getTypeForVariableLikeDeclaration(node, true, .normal)
            if t.exists {
                return t
            }
            return errorType
        }
        if isDeclaration(node) {
            // In this case, we call getSymbolOfDeclaration instead of getSymbolLAtocation because it is a declaration
            let symbol = getSymbolOfDeclaration(node)
            if symbol.exists {
                return getTypeOfSymbol(symbol)
            }
            return errorType
        }
        if isDeclarationNameOrImportPropertyName(node) {
            let symbol = getSymbolAtLocation(node, false)
            if symbol.exists {
                return getTypeOfSymbol(symbol)
            }
            return errorType
        }
        if isBindingPattern(node) {
            let t = getTypeForVariableLikeDeclaration(node.parent, true, .normal)
            if t.exists {
                return t
            }
            return errorType
        }
        if isInRightSideOfImportOrExportAssignment(node) {
            let symbol = getSymbolAtLocation(node, false)
            if symbol.exists {
                let declaredType = getDeclaredTypeOfSymbol(symbol)
                if !isErrorType(declaredType) {
                    return declaredType
                }
                return getTypeOfSymbol(symbol)
            }
        }
        if node.parent.kind == .metaProperty && node.parent.asMetaProperty.keywordToken == node.kind {
            return checkMetaPropertyKeyword(node.parent)
        }
        if node.kind == .importAttributes {
            return checkImportAttributesExpression(node)
        }
        return errorType
    }

    func getThisTypeOfObjectLiteralFromContextualType(_ containingLiteral: Node, _ contextualType: Type) -> Type {
        var literal = containingLiteral
        var t = contextualType
        while t.exists {
            let thisType = getThisTypeFromContextualType(t)
            if thisType.exists {
                return thisType
            }
            if literal.parent.kind != .propertyAssignment {
                break
            }
            literal = literal.parent.parent
            t = getApparentTypeOfContextualType(literal, .none)
        }
        return .none
    }

    func getThisTypeFromContextualType(_ t: Type) -> Type {
        return mapType(t, { (t: Type) -> Type in
            if t.flags.has(.intersection) {
                for t in t.types {
                    let typeArg = getThisTypeArgument(t)
                    if typeArg.exists {
                        return typeArg
                    }
                }
                return .none
            } else {
                return getThisTypeArgument(t)
            }
        })
    }

    func getThisTypeArgument(_ t: Type) -> Type {
        if t.objectFlags.has(.reference) && t.target == globalThisType {
            return getTypeArguments(t)[0]
        }
        return .none
    }

    func getApplicableIndexInfos(_ t: Type, _ keyType: Type) -> Slice<IndexInfo> {
        return getIndexInfosOfType(t).filtered({ info in isApplicableIndexType(keyType, info.keyType) })
    }

    func getApplicableIndexSymbol(_ t: Type, _ keyType: Type) -> Symbol {
        if case let info = getApplicableIndexInfo(t, keyType), info.exists, info != anyBaseTypeIndexInfo {
            if info.indexSymbol.isNone {
                var declarations: Slice<Node> = .none
                if info.declaration.exists {
                    declarations = .of(info.declaration)
                } else {
                    for info in getIndexInfosOfType(t) {
                        if info.declaration.exists && isApplicableIndexType(keyType, info.keyType) {
                            declarations.append(info.declaration)
                        }
                    }
                }
                if !declarations.isEmpty {
                    let symbol = newSymbol(.property, SymbolName.index)
                    symbol.checkFlags = symbol.checkFlags | .indexSymbol
                    symbol.declarationList = declarations
                    symbol.valueDeclaration = declarations[0]
                    symbol.parent = t.symbol
                    let links = valueSymbolLinks.get(symbol)
                    links.resolvedType = info.valueType
                    info.indexSymbol = symbol
                }
            }
            return info.indexSymbol
        }
        return .none
    }

    func getRegularTypeOfExpression(_ expr: Node) -> Type {
        var expr = expr
        if isRightSideOfQualifiedNameOrPropertyAccess(expr) {
            expr = expr.parent
        }
        return getRegularTypeOfLiteralType(getTypeOfExpression(expr))
    }

    func containsArgumentsReference(_ node: Node) -> Bool {
        if node.body.isNone {
            return false
        }
        if case let (containsArguments, ok) = cachedArgumentsReferenced.lookup(node), ok {
            return containsArguments
        }
        func visit(_ node: Node) -> Bool {
            if node.isNone {
                return false
            }
            switch node.kind {
            case .identifier:
                return node.text == argumentsSymbol.name && getResolvedSymbol(node) == argumentsSymbol
            case .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor:
                if node.name.kind == .computedPropertyName {
                    return visit(node.name)
                }
            case .propertyAccessExpression, .elementAccessExpression:
                return visit(node.expression)
            case .propertyAssignment:
                return visit(node.initializer)
            default:
                break
            }
            if nodeStartsNewLexicalEnvironment(node) || isPartOfTypeNode(node) {
                return false
            }
            return node.forEachChild(visit)
        }
        let containsArguments = visit(node.body)
        cachedArgumentsReferenced[node] = containsArguments
        return containsArguments
    }

    func getTypeAtLocation(_ node: Node) -> Type {
        return getTypeOfNode(getReparsedNodeForNode(node))
    }

    func getAliasedSymbol(_ symbol: Symbol) -> Symbol {
        return resolveAlias(symbol)
    }
}
