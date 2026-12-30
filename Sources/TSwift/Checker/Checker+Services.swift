/// What an editor asks a checker about the code around the cursor.
extension Checker {
    func tryGetMemberInModuleExportsAndProperties(_ memberName: Text, _ moduleSymbol: Symbol) -> Symbol {
        let symbol = tryGetMemberInModuleExports(memberName, moduleSymbol)
        if symbol.exists {
            return symbol
        }
        let exportEquals = resolveExternalModuleSymbol(moduleSymbol, false)
        if exportEquals == moduleSymbol {
            return .none
        }
        let t = getTypeOfSymbol(exportEquals)
        if shouldTreatPropertiesOfExternalModuleAsExports(t) {
            return getPropertyOfType(t, memberName)
        }
        return .none
    }

    // Returns all the properties of the Jsx.IntrinsicElements interface.
    func getJsxIntrinsicTagNamesAt(_ location: Node) -> Slice<Symbol> {
        let intrinsics = getJsxType(JSXNames.intrinsicElements, location)
        if intrinsics.isNone {
            return .none
        }
        return getPropertiesOfType(intrinsics)
    }

    func getApparentProperties(_ t: Type) -> Slice<Symbol> {
        return getAugmentedPropertiesOfType(t)
    }

    // Originally from services.ts
    func getNonOptionalType(_ t: Type) -> Type {
        return removeOptionalTypeMarker(t)
    }

    func getCallSignatures(_ t: Type) -> Slice<Signature> {
        return getSignaturesOfType(t, .call)
    }

    func isArgumentsSymbol(_ symbol: Symbol) -> Bool {
        return symbol == argumentsSymbol
    }

    func getNumberIndexType(_ t: Type) -> Type {
        return getIndexTypeOfType(t, numberType)
    }

    // Unlike `getExportsOfModule`, this includes properties of an `export =` value.
    func getExportsAndPropertiesOfModule(_ moduleSymbol: Symbol) -> Slice<Symbol> {
        var exports = getExportsOfModuleAsArray(moduleSymbol)
        let exportEquals = resolveExternalModuleSymbol(moduleSymbol, false)
        if exportEquals != moduleSymbol {
            let t = getTypeOfSymbol(exportEquals)
            if shouldTreatPropertiesOfExternalModuleAsExports(t) {
                exports.append(contentsOf: getPropertiesOfType(t))
            }
        }
        return exports
    }

    func getStringIndexType(_ t: Type) -> Type {
        return getIndexTypeOfType(t, stringType)
    }

    func getConstantValue(_ node: Node) -> LiteralValue {
        if node.kind == .enumMember {
            return getEnumMemberValue(node).value
        }
        if symbolNodeLinks.get(node).resolvedSymbol.isNone {
            checkExpressionCached(node)  // ensure cached resolved symbol is set
        }
        var symbol = symbolNodeLinks.get(node).resolvedSymbol
        if symbol.isNone && isEntityNameExpression(node) {
            symbol = resolveEntityName(node, .value, true, false, .none)
        }
        if symbol.exists && symbol.flags.has(.enumMember) {
            // inline property\index accesses only for const enums
            let member = symbol.valueDeclaration
            if isEnumConst(member.parent) {
                return getEnumMemberValue(member).value
            }
        }
        return .none
    }

    func shouldTreatPropertiesOfExternalModuleAsExports(_ resolvedExternalModuleType: Type) -> Bool {
        return !resolvedExternalModuleType.flags.has(.primitive) || resolvedExternalModuleType.objectFlags.has(.class) || isArrayType(resolvedExternalModuleType) || isTupleType(resolvedExternalModuleType)
    }

    func tryGetMemberInModuleExports(_ memberName: Text, _ moduleSymbol: Symbol) -> Symbol {
        let symbolTable = getExportsOfModule(moduleSymbol)
        return symbolTable[memberName]
    }

    // GetContextualTypeForArrayLiteralAtPosition returns the contextual type for an element at the given position
    // in an array with the given contextual type.
    func getContextualTypeForArrayLiteralAtPosition(_ contextualArrayType: Type, _ arrayLiteral: Node, _ position: Int) -> Type {
        if contextualArrayType.isNone {
            return .none
        }
        var firstSpreadIndex = -1
        var lastSpreadIndex = -1
        var elementIndex = 0
        let elements = arrayLiteral.elements.nodes
        for (i, elem) in elements.enumerated() {
            if elem.pos < position {
                elementIndex += 1
            }
            if elem.kind == .spreadElement {
                if firstSpreadIndex == -1 {
                    firstSpreadIndex = i
                }
                lastSpreadIndex = i
            }
        }
        // The array may be incomplete, so we don't know its final length.
        return getContextualTypeForElementExpression(contextualArrayType, elementIndex, -1, firstSpreadIndex, lastSpreadIndex)
    }

    func getAugmentedPropertiesOfType(_ t: Type) -> Slice<Symbol> {
        var t = t
        t = getApparentType(t)
        var propsByName = createSymbolTable(getPropertiesOfType(t))
        var functionType: Type = .none
        if !getSignaturesOfType(t, .call).isEmpty {
            functionType = globalCallableFunctionType
        } else if !getSignaturesOfType(t, .construct).isEmpty {
            functionType = globalNewableFunctionType
        }
        if propsByName.isNone {
            propsByName = SymbolTable.make()
        }
        if functionType.exists {
            for p in getPropertiesOfType(functionType) {
                if case let (_, ok) = propsByName.lookup(p.name), !ok {
                    propsByName.set(p.name, p)
                }
            }
        }
        return getNamedMembers(propsByName)
    }

    func getAllPossiblePropertiesOfTypes(_ types: Slice<Type>) -> Slice<Symbol> {
        let unionType = getUnionType(types)
        if !unionType.flags.has(.union) {
            return getAugmentedPropertiesOfType(unionType)
        }
        let props = SymbolTable.make()
        for memberType in types {
            let augmentedProps = getAugmentedPropertiesOfType(memberType)
            for p in augmentedProps {
                if case let (_, ok) = props.lookup(p.name), !ok {
                    let prop = createUnionOrIntersectionProperty(unionType, p.name, false)
                    // May be undefined if the property is private
                    if prop.exists {
                        props.set(p.name, prop)
                    }
                }
            }
        }
        return props.symbols
    }

    func getExportsOfModuleAsArray(_ moduleSymbol: Symbol) -> Slice<Symbol> {
        return symbolsToArray(getExportsOfModule(moduleSymbol))
    }

    func getExportSymbolOfSymbol(_ symbol: Symbol) -> Symbol {
        return getMergedSymbol(symbol.exportSymbol.exists ? symbol.exportSymbol : symbol)
    }

    func isTypeInvalidDueToUnionDiscriminant(_ contextualType: Type, _ obj: Node) -> Bool {
        let properties = obj.properties.nodes
        return properties.some({ (property: Node) -> Bool in
            var nameType: Type = .none
            let propertyName = property.name
            if propertyName.exists {
                if propertyName.kind == .jsxNamespacedName {
                    nameType = getStringLiteralType(propertyName.text)
                } else {
                    nameType = getLiteralTypeFromPropertyName(propertyName)
                }
            }
            var name: Text = .none
            if nameType.exists && isTypeUsableAsPropertyName(nameType) {
                name = getPropertyNameFromType(nameType)
            }
            var expected: Type = .none
            if !name.isEmpty {
                expected = getTypeOfPropertyOfType(contextualType, name)
            }
            return expected.exists && isLiteralType(expected) && !isTypeAssignableTo(getTypeOfNode(property), expected)
        })
    }

    func isUnknownSymbol(_ symbol: Symbol) -> Bool {
        return symbol == unknownSymbol
    }

    func getRootSymbols(_ symbol: Symbol) -> Slice<Symbol> {
        let roots = getImmediateRootSymbols(symbol)
        if roots.isEmpty {
            return .of(symbol)
        }
        var result: Slice<Symbol> = .none
        for root in roots {
            result.append(contentsOf: getRootSymbols(root))
        }
        return result
    }

    func isUndefinedSymbol(_ symbol: Symbol) -> Bool {
        return symbol == undefinedSymbol
    }

    func getCandidateSignaturesForStringLiteralCompletions(_ call: Node, _ editingArgument: Node) -> Slice<Signature> {
        // first, get candidates when inference is blocked from the source node.
        var candidates = runWithInferenceBlockedFromSourceNode(editingArgument, { () -> Slice<Signature> in
            let (_, blockedInferenceCandidates) = getResolvedSignatureWorker(call, .normal, 0)
            return blockedInferenceCandidates
        })
                // next, get candidates where the source node is considered for inference.
        let otherCandidates = runWithoutResolvedSignatureCaching(editingArgument, { () -> Slice<Signature> in
            let (_, inferenceCandidates) = getResolvedSignatureWorker(call, .normal, 0)
            return inferenceCandidates
        })
        for candidate in otherCandidates where !candidates.contains(candidate) {
            candidates.append(candidate)
        }
        return candidates
    }

    func getTypeParameterAtPosition(_ s: Signature, _ pos: Int) -> Type {
        let t = getTypeAtPosition(s, pos)
        if t.isIndex && isThisTypeParameter(t.target) {
            let constraint = getBaseConstraintOfType(t.target)
            if constraint.exists {
                return getIndexType(constraint)
            }
        }
        return t
    }

    func getImmediateRootSymbols(_ symbol: Symbol) -> Slice<Symbol> {
        if symbol.checkFlags.has(.synthetic) {
            return valueSymbolLinks.get(symbol).containingType.types.mappedNonNil({ t in getPropertyOfType(t, symbol.name) })
        }
        if symbol.flags.has(.transient) {
            if spreadLinks.has(symbol) {
                let leftSpread = spreadLinks.get(symbol).leftSpread
                let rightSpread = spreadLinks.get(symbol).rightSpread
                if leftSpread.exists {
                    return .of(leftSpread, rightSpread)
                }
            }
            if mappedSymbolLinks.has(symbol) {
                let syntheticOrigin = mappedSymbolLinks.get(symbol).syntheticOrigin
                if syntheticOrigin.exists {
                    return .of(syntheticOrigin)
                }
            }
            let target = tryGetTarget(symbol)
            if target.exists {
                return .of(target)
            }
        }
        return .none
    }

    /// The type a node should have. With `ignoreNodeInferences`, what is typed there does not count.
    func contextualType(_ node: Node, _ flags: ContextFlags) -> Type {
        guard flags.has(.ignoreNodeInferences) else { return getContextualType(node, flags) }
        return runWithInferenceBlockedFromSourceNode(node) { getContextualType(node, flags) }
    }

    func runWithInferenceBlockedFromSourceNode<T>(_ node: Node, _ fn: () -> T) -> T {
        let containingCall = findAncestor(node, isCallLikeExpression)
        if containingCall.exists {
            var toMarkSkip = node
            while true {
                skipDirectInferenceNodes.insert(toMarkSkip)
                toMarkSkip = toMarkSkip.parent
                if toMarkSkip.isNone || toMarkSkip == containingCall {
                    break
                }
            }
        }
        isInferencePartiallyBlocked = true
        let result = runWithoutResolvedSignatureCaching(node, fn)
        isInferencePartiallyBlocked = false
        skipDirectInferenceNodes.removeAll()
        return result
    }

    func getResolvedSignatureWorker(_ node: Node, _ checkMode: CheckMode, _ argumentCount: Int) -> (Signature, Slice<Signature>) {
        apparentArgumentCount = Out(argumentCount)
        let candidatesOutArray = Out(Slice<Signature>.empty)
        var res: Signature = .none
        if node.exists && isParseTreeNode(node) {
            res = getResolvedSignature(node, candidatesOutArray, checkMode)
        }
        apparentArgumentCount = nil
        return (res, candidatesOutArray.value)
    }

    func runWithoutResolvedSignatureCaching<T>(_ node: Node, _ fn: () -> T) -> T {
        func isCallOrFunction(_ node: Node) -> Bool { isCallLikeExpression(node) || isFunctionExpressionOrArrowFunction(node) }
        var signatures: [(node: Node, signature: Signature)] = []
        var types: [(symbol: Symbol, type: Type)] = []
        var ancestor = findAncestor(node, isCallOrFunction)
        while ancestor.exists {
            let links = signatureLinks.get(ancestor)
            signatures.append((ancestor, links.resolvedSignature))
            links.resolvedSignature = .none
            if isFunctionExpressionOrArrowFunction(ancestor) {
                let symbol = getSymbolOfDeclaration(ancestor)
                let links = valueSymbolLinks.get(symbol)
                types.append((symbol, links.resolvedType))
                links.resolvedType = .none
            }
            ancestor = findAncestor(ancestor.parent, isCallOrFunction)
        }
        defer {
            for (node, signature) in signatures { signatureLinks.get(node).resolvedSignature = signature }
            for (symbol, type) in types { valueSymbolLinks.get(symbol).resolvedType = type }
        }
        return fn()
    }

    func tryGetTarget(_ symbol: Symbol) -> Symbol {
        var target: Symbol = .none
        var next = symbol
        while true {
            if valueSymbolLinks.has(next) {
                next = valueSymbolLinks.get(next).target
            } else if exportTypeLinks.has(next) {
                next = exportTypeLinks.get(next).target
            } else {
                next = .none
            }
            if next.isNone {
                break
            }
            target = next
        }
        return target
    }

    func getSymbolsInScope(_ location: Node, _ meaning: SymbolFlags) -> Slice<Symbol> {
        var location = location
        if location.flags.has(.inWithStatement) {
            // We cannot answer semantic questions within a with block, do not proceed any further
            return .none
        }
        let symbols = SymbolTable.make()
        var isStaticSymbol = false
        // Copy the given symbol into symbol tables if the symbol has the given meaning
        // and it doesn't already exists in the symbol table.
        func copySymbol(_ symbol: Symbol, _ meaning: SymbolFlags) {
            if symbol.combinedLocalAndExportSymbolFlags.has(meaning) {
                let id = symbol.name
                // We will copy all symbol regardless of its reserved name because
                // symbolsToArray will check whether the key is a reserved name and
                // it will not copy symbol with reserved name to the array
                if case let (_, ok) = symbols.lookup(id), !ok {
                    symbols.set(id, symbol)
                }
            }
        }
        func copySymbols(_ source: SymbolTable, _ meaning: SymbolFlags) {
            if !meaning.isEmpty {
                for (_, symbol) in source {
                    copySymbol(symbol, meaning)
                }
            }
        }
        func copyLocallyVisibleExportSymbols(_ source: SymbolTable, _ meaning: SymbolFlags) {
            if !meaning.isEmpty {
                for (_, symbol) in source {
                    // Similar condition as in `resolveNameHelper`
                    if getDeclarationOfKind(symbol, .exportSpecifier).isNone && getDeclarationOfKind(symbol, .namespaceExport).isNone && symbol.name != SymbolName.default {
                        copySymbol(symbol, meaning)
                    }
                }
            }
        }
        func populateSymbols() {
            var lastLocation: Node = .none
            while location.exists {
                if location.kind == .moduleDeclaration && location.asModuleDeclaration.attributes.exists && lastLocation == location.asModuleDeclaration.attributes {
                    // Module declaration is not in scope inside its attributes.
                    lastLocation = location
                    location = location.parent
                    continue
                }
                if canHaveLocals(location) && location.locals.exists && !isGlobalSourceFile(location) {
                    copySymbols(location.locals, meaning)
                }
                switch location.kind {
                case .sourceFile:
                    if !location.asSourceFile.isExternalModule {
                        break
                    }
                    fallthrough
                case .moduleDeclaration:
                    copyLocallyVisibleExportSymbols(getSymbolOfDeclaration(location).exports, meaning & .moduleMember)
                case .enumDeclaration:
                    copySymbols(getSymbolOfDeclaration(location).exports, meaning & .enumMember)
                case .classExpression:
                    let className = location.asClassExpression.name
                    if className.exists {
                        copySymbol(location.symbol, meaning)
                    }
                    // this fall-through is necessary because we would like to handle
                    // type parameter inside class expression similar to how we handle it in classDeclaration and interface Declaration.
                    fallthrough
                case .classDeclaration, .interfaceDeclaration:
                    // If we didn't come from static member of class or interface,
                    // add the type parameters into the symbol table
                    // (type parameters of classDeclaration/classExpression and interface are in member property of the symbol.
                    // Note: that the memberFlags come from previous iteration.
                    if !isStaticSymbol {
                        copySymbols(getMembersOfSymbol(getSymbolOfDeclaration(location)), meaning & .type)
                    }
                case .functionExpression:
                    let funcName = location.name
                    if funcName.exists {
                        copySymbol(location.symbol, meaning)
                    }
                default:
                    break
                }
                if introducesArgumentsExoticObject(location) {
                    copySymbol(argumentsSymbol, meaning)
                }
                isStaticSymbol = isStatic(location)
                lastLocation = location
                location = location.parent
            }
            copySymbols(globals, meaning)
        }
        populateSymbols()
        // `this` is a keyword, not a symbol.
        return symbolsToArray(symbols).filtered { $0.name != SymbolName.this }
    }

    func getTypeArgumentConstraint(_ node: Node) -> Type {
        var typeArgumentPosition: Int = -1
        if node.parent.canHaveTypeArguments {
            let typeArgs = node.parent.typeArguments.nodes
            for (i, arg) in typeArgs.enumerated() {
                if arg == node {
                    typeArgumentPosition = i
                    break
                }
            }
        }
        if typeArgumentPosition >= 0 {
            // The node could be a type argument of a call, a `new` expression, a decorator, an
            // instantiation expression, or a generic type instantiation.
            if isCallLikeExpression(node.parent) {
                return getTypeParameterConstraintForPositionAcrossSignatures(getUninstantiatedSignatures(node.parent), typeArgumentPosition)
            }
            if node.parent.parent.kind == .decorator {
                return getTypeParameterConstraintForPositionAcrossSignatures(getUninstantiatedSignatures(node.parent.parent), typeArgumentPosition)
            }
            if node.parent.kind == .expressionWithTypeArguments && node.parent.parent.kind == .expressionStatement {
                let uninstantiatedType = checkExpression(node.parent.expression)
                let callConstraint = getTypeParameterConstraintForPositionAcrossSignatures(getSignaturesOfType(uninstantiatedType, .call), typeArgumentPosition)
                let constructConstraint = getTypeParameterConstraintForPositionAcrossSignatures(getSignaturesOfType(uninstantiatedType, .construct), typeArgumentPosition)
                // An instantiation expression instantiates both call and construct signatures, so
                // if both exist type arguments must be assignable to both constraints.
                if constructConstraint.flags.has(.never) {
                    return callConstraint
                }
                if callConstraint.flags.has(.never) {
                    return constructConstraint
                }
                return getIntersectionType(.of(callConstraint, constructConstraint))
            }
            if isTypeReferenceType(node.parent) {
                let typeParameters = getTypeParametersForTypeReferenceOrImport(node.parent)
                if typeParameters.isEmpty {
                    return .none
                }
                if typeArgumentPosition >= typeParameters.count {
                    return .none
                }
                let relevantTypeParameter = typeParameters[typeArgumentPosition]
                let constraint = getConstraintOfTypeParameter(relevantTypeParameter)
                if constraint.exists {
                    return instantiateType(constraint, newTypeMapper(typeParameters, getEffectiveTypeArguments(node.parent, typeParameters)))
                }
            }
        }
        return .none
    }

    func isValidPropertyAccess(_ node: Node, _ propertyName: Text) -> Bool {
        switch node.kind {
        case .propertyAccessExpression:
            return isValidPropertyAccessWithType(node, node.expression.kind == .superKeyword, propertyName, getWidenedType(checkExpression(node.expression)))
        case .qualifiedName:
            return isValidPropertyAccessWithType(node, false, propertyName, getWidenedType(checkExpression(node.asQualifiedName.left)))
        case .importType:
            return isValidPropertyAccessWithType(node, false, propertyName, getTypeFromTypeNode(node))
        default:
            break
        }
        fatalError("\(Text("Unexpected node kind in isValidPropertyAccess: ") + Text(node.kind.text))")
    }

    func isValidPropertyAccessWithType(_ node: Node, _ isSuper: Bool, _ propertyName: Text, _ t: Type) -> Bool {
        // Short-circuiting for improved performance.
        if isTypeAny(t) {
            return true
        }
        let prop = getPropertyOfType(t, propertyName)
        return prop.exists && isPropertyAccessible(node, isSuper, false, t, prop)
    }

    // getUninstantiatedSignatures gets generic signatures from the function's/constructor's type.
    func getUninstantiatedSignatures(_ node: Node) -> Slice<Signature> {
        switch node.kind {
        case .callExpression, .decorator:
            return getSignaturesOfType(getTypeOfExpression(node.expression), .call)
        case .newExpression:
            return getSignaturesOfType(getTypeOfExpression(node.expression), .construct)
        case .jsxSelfClosingElement, .jsxOpeningElement:
            if isJsxIntrinsicTagName(node.tagName) {
                return .none
            }
            return getSignaturesOfType(getTypeOfExpression(node.tagName), .call)
        case .taggedTemplateExpression:
            return getSignaturesOfType(getTypeOfExpression(node.asTaggedTemplateExpression.tag), .call)
        case .binaryExpression, .jsxOpeningFragment:
            return .none
        default:
            break
        }
        return .none
    }

    func getTypeParameterConstraintForPositionAcrossSignatures(_ signatures: Slice<Signature>, _ position: Int) -> Type {
        var relevantConstraints: Slice<Type> = .none
        for signature in signatures {
            if position >= signature.typeParameters.count {
                continue
            }
            let relevantTypeParameter = signature.typeParameters[position]
            let relevantConstraint = getConstraintOfTypeParameter(relevantTypeParameter)
            if relevantConstraint.exists {
                relevantConstraints.append(relevantConstraint)
            }
        }
        return getUnionType(relevantConstraints)
    }
}

extension Node {
    fileprivate var canHaveTypeArguments: Bool {
        switch kind {
        case .callExpression, .newExpression, .taggedTemplateExpression, .typeReference, .expressionWithTypeArguments, .importType,
             .typeQuery, .jsxOpeningElement, .jsxSelfClosingElement: true
        default: false
        }
    }
}
