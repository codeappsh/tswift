extension NodeBuilderImpl {
    func saveRestoreFlags() -> () -> Void {
        let context = ctx!
        let flags = ctx.flags
        let internalFlags = ctx.internalFlags
        let depth = ctx.depth
        return { () -> Void in
            context.flags = flags
            context.internalFlags = internalFlags
            context.depth = depth
        }
    }

    func checkTruncationLength() -> Bool {
        if ctx.truncating {
            return ctx.truncating
        }
        var maxLength: Int = 0
        if ctx.flags.has(.noTruncation) {
            maxLength = NameLength.unlimited
        } else if ctx.maxTruncationLength > 0 {
            maxLength = ctx.maxTruncationLength
        } else {
            maxLength = NameLength.normal
        }
        ctx.truncating = ctx.approximateLength > maxLength
        return ctx.truncating
    }

    // checkTruncationLengthIfExpanding returns true if maxExpansionDepth >= 0 and truncation length exceeded.
    // When expanding, we need to mark the output as truncated so we know not to offer further expansion.
    func checkTruncationLengthIfExpanding() -> Bool {
        if ctx.maxExpansionDepth >= 0 && checkTruncationLength() {
            ctx.expansionTruncated = true
            return true
        }
        return false
    }

    // isExpandableType reports whether t has a named representation that could be inlined
    // as its structural form during hover expansion. Filters out lib types.
    // When isAlias is true, checks whether t's alias symbol is from user code (not lib).
    func isExpandableType(_ t: Type, _ isAlias: Bool) -> Bool {
        if isAlias {
            return !ch.isFromLibrary(t.alias.symbol)
        }
        if ch.isFromLibrary(t) {
            return false
        }
        let objectFlags = t.objectFlags
        if t.flags.has(.enumLike) || objectFlags.has(.reference) || objectFlags.has(.classOrInterface) {
            return true
        }
        if objectFlags.has(.anonymous) && t.symbol.exists && t.symbol.flags.has(.class | .enum | .valueModule | .function | .method) {
            return true
        }
        return false
    }

    // isTypeOnStack reports whether t is already being processed in the current expansion,
    // excluding the last element (which is the type currently being serialized by typeToTypeNode).
    func isTypeOnStack(_ t: Type) -> Bool {
        for i in 0..<(ctx.typeStack.count - 1) {
            if ctx.typeStack[i] == t {
                return true
            }
        }
        return false
    }

    // shouldExpandType decides whether to expand this type at the current depth.
    // Returns true when depth < maxExpansionDepth (expand now).
    // At the boundary (depth == maxExpansionDepth), sets canIncreaseExpansionDepth
    // to signal that a higher verbosity level would reveal more detail.
    // Returns false when expansion is disabled (maxExpansionDepth < 0), the type
    // is not expandable, or the type is cyclic.
    func shouldExpandType(_ t: Type, _ isAlias: Bool) -> Bool {
        if ctx.maxExpansionDepth < 0 {
            return false
        }
        if !isExpandableType(t, isAlias) {
            return false
        }
        if isTypeOnStack(t) {
            return false
        }
        if ctx.depth < ctx.maxExpansionDepth {
            return true
        }
        ctx.canIncreaseExpansionDepth = true
        return false
    }

    // isActivelyExpanding reports whether the current depth is below maxExpansionDepth,
    // meaning type-node reuse should be skipped so typeToTypeNode can expand named types.
    func isActivelyExpanding() -> Bool {
        return ctx.maxExpansionDepth > 0 && ctx.depth < ctx.maxExpansionDepth
    }

    // checkTypeExpandability probes whether a type (or its type arguments) could be expanded,
    // for use after type-node reuse where shouldExpandType was never called.
    // Delegates to shouldExpandType for the actual check, then recurses into type arguments
    // of reference types (e.g., Apple inside Promise<Apple>).
    func checkTypeExpandability(_ t: Type) {
        if ctx.maxExpansionDepth < 0 || t.isNone || ctx.canIncreaseExpansionDepth {
            return
        }
        // Push t onto the type stack so shouldExpandType's cycle detection works correctly.
        ctx.typeStack.append(t)
        defer {
            ctx.typeStack = ctx.typeStack.prefix(ctx.typeStack.count - 1)
        }
        // If t is an ancestor in the current expansion, return early to avoid unbounded recursion.
        if isTypeOnStack(t) {
            return
        }
        if t.alias.exists {
            shouldExpandType(t, true)
        }
        if !ctx.canIncreaseExpansionDepth {
            shouldExpandType(t, false)
        }
        if ctx.canIncreaseExpansionDepth {
            return
        }
        // Recurse into type arguments (e.g., check Apple in Promise<Apple>).
        if t.objectFlags.has(.reference) {
            for arg in ch.getTypeArguments(t) {
                checkTypeExpandability(arg)
                if ctx.canIncreaseExpansionDepth {
                    return
                }
            }
        }
    }

    func appendReferenceToType(_ root: Node, _ ref: Node) -> Node {
        if root.kind == .importType {
            // first shift type arguments
            // !!! In the old emitter, an Identifier could have type arguments for use with quickinfo:
            // typeArguments := root.TypeArguments
            // qualifier := root.AsImportTypeNode().Qualifier
            // if qualifier != nil {
            // 	if ast.IsIdentifier(qualifier) {
            // 		if typeArguments != getIdentifierTypeArguments(qualifier) {
            // 			qualifier = setIdentifierTypeArguments(b.f.CloneNode(qualifier), typeArguments)
            // 		}
            // 	} else {
            // 		if typeArguments != getIdentifierTypeArguments(qualifier.Right) {
            // 			qualifier = b.f.UpdateQualifiedName(qualifier, qualifier.Left, setIdentifierTypeArguments(b.e.clone(qualifier.Right), typeArguments))
            // 		}
            // 	}
            // }
            // !!! Without the above, nested type args are silently elided
            let imprt = root.asImportTypeNode
            // then move qualifiers
            let ids = getAccessStack(ref)
            var qualifier = root.asImportTypeNode.qualifier
            for id in ids {
                if qualifier.exists {
                    qualifier = f.makeQualifiedName(left: qualifier, right: id)
                } else {
                    qualifier = id
                }
            }
            return e.update(imprt) { $0.qualifier = qualifier; $0.typeArguments = ref.typeArguments }
        } else if root.kind == .typeReference {
            let typeRef = root.asTypeReferenceNode
            var typeName: Node = typeRef.typeName
            if ctx.flags.has(.useInstantiationExpressions) && typeRef.typeArguments.exists && !typeRef.typeArguments.nodes.isEmpty {
                // The root's type arguments belong to its last name, ahead of the
                // appended names.
                e.setDisplayTypeArguments(getLastIdentifier(typeName), typeRef.typeArguments)
            }
            for id in getAccessStack(ref) {
                typeName = f.makeQualifiedName(left: typeName, right: id)
            }
            return e.update(typeRef) { $0.typeName = typeName; $0.typeArguments = ref.typeArguments }
        }
        fatalError("Unexpected node \(root.kind)")
        return .none
    }

    func createElidedInformationPlaceholder() -> Node {
        ctx.approximateLength += 3
        if !ctx.flags.has(.noTruncation) {
            return f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: Text("...")), typeArguments: .none)
        }
        return e.addSyntheticLeadingComment(f.makeKeywordTypeNode(.anyKeyword), .multiLineCommentTrivia, Text("elided"), false)
    }

    func mapToTypeNodes(_ list: Slice<Type>, _ isBareList: Bool) -> NodeList {
        if list.isEmpty {
            return .none
        }
        if checkTruncationLength() {
            if !isBareList {
                var node: Node = .none
                if ctx.flags.has(.noTruncation) {
                    node = e.addSyntheticLeadingComment(f.makeKeywordTypeNode(.anyKeyword), .multiLineCommentTrivia, Text("elided"), false)
                } else {
                    node = f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: Text("...")), typeArguments: .none)
                }
                return f.makeNodeList(.of(node))
            } else if list.count > 2 {
                let nodes = Slice<Node>.of(typeToTypeNode(list[0]), .none, typeToTypeNode(list[list.count - 1]))
                if ctx.flags.has(.noTruncation) {
                    nodes[1] = e.addSyntheticLeadingComment(f.makeKeywordTypeNode(.anyKeyword), .multiLineCommentTrivia, Text("... \(list.count - 2) more elided ..."), false)
                } else {
                    let text = Text("... \(list.count - 2) more ...")
                    nodes[1] = f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: text), typeArguments: .none)
                }
                return f.makeNodeList(nodes)
            }
        }
        let mayHaveNameCollisions = !ctx.flags.has(.useFullyQualifiedType)
        var seenNames: [Text: [(type: Type, index: Int)]] = [:]
        var result = Slice<Node>(capacity: list.count)
        for (i, t) in list.enumerated() {
            let displayIndex = i + 1
            if checkTruncationLength() && (displayIndex + 2 < list.count - 1) {
                if ctx.flags.has(.noTruncation) {
                    result.append(e.addSyntheticLeadingComment(f.makeKeywordTypeNode(.anyKeyword), .multiLineCommentTrivia, Text("... \(list.count - displayIndex) more elided ..."), false))
                } else {
                    let text = Text("... \(list.count - displayIndex) more ...")
                    result.append(f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: text), typeArguments: .none))
                }
                let typeNode = typeToTypeNode(list[list.count - 1])
                if typeNode.exists {
                    result.append(typeNode)
                }
                break
            }
            ctx.approximateLength += 2  // Account for whitespace + separator
            let typeNode = typeToTypeNode(t)
            if typeNode.exists {
                result.append(typeNode)
                if mayHaveNameCollisions && isIdentifierTypeReference(typeNode) {
                    seenNames[typeNode.asTypeReferenceNode.typeName.text, default: []].append((t, result.count - 1))
                }
            }
        }
        if mayHaveNameCollisions {
            // To avoid printing types like `[Foo, Foo]` or `Bar & Bar` where
            // occurrences of the same name actually come from different
            // namespaces, go through the single-identifier type reference nodes
            // we just generated, and see if any names were generated more than
            // once while referring to different types. If so, regenerate the
            // type node for each entry by that name with the
            // `UseFullyQualifiedType` flag enabled.
            let restoreFlags = saveRestoreFlags()
            ctx.flags |= .useFullyQualifiedType
            for types in seenNames.values {
                if !types.allSatisfy({ typesAreSameReference($0.type, types[0].type) }) {
                    for seen in types {
                        result[seen.index] = typeToTypeNode(seen.type)
                    }
                }
            }
            restoreFlags()
        }
        return f.makeNodeList(result)
    }

    func serializeTypeName(_ node: Node, _ isTypeOf: Bool, _ typeArguments: NodeList) -> Node {
        var meaning = SymbolFlags.type
        if isTypeOf {
            meaning = .value
        }
        let symbol = ch.resolveEntityName(node, meaning, true, false, node)
        if symbol.isNone {
            return .none
        }
        var resolvedSymbol = symbol
        if symbol.flags.has(.alias) {
            resolvedSymbol = ch.resolveAlias(symbol)
        }
        if ch.isSymbolAccessible(symbol, ctx.enclosingDeclaration, meaning, false).accessibility != .accessible {
            return .none
        }
        return symbolToTypeNode(resolvedSymbol, meaning, typeArguments)
    }

    func typeNodeIsEquivalentToType(_ annotatedDeclaration: Node, _ t: Type, _ typeFromTypeNode: Type) -> Bool {
        if typeFromTypeNode == t {
            return true
        }
        if annotatedDeclaration.isNone {
            return false
        }
        // !!!
        // used to be hasEffectiveQuestionToken for JSDoc
        if isOptionalDeclaration(annotatedDeclaration) {
            return ch.getTypeWithFacts(t, .neUndefined) == typeFromTypeNode
        }
        return false
    }

    func canReuseExistingJSTypeNode(_ existing: Node, _ t: Type) -> Bool {
        return ch.getIntendedTypeFromJSDocTypeReference(existing).isNone && existingTypeNodeIsNotReferenceOrIsReferenceWithCompatibleTypeArgumentCount(existing, t)
    }

    func tryGetResolvedSymbolFromTypeNode(_ node: Node) -> Symbol {
        if node.isNone || node.parent.isNone {
            return .none
        }
        ch.getTypeFromTypeNode(node)
        // call to ensure symbol is resolved
        return ch.symbolNodeLinks.get(node).resolvedSymbol
    }

    func existingTypeNodeIsNotReferenceOrIsReferenceWithCompatibleTypeArgumentCount(_ existing: Node, _ t: Type) -> Bool {
        // In JS, you can say something like `Foo` and get a `Foo<any>` implicitly - we don't want to preserve that original `Foo` in these cases, though.
        if !t.objectFlags.has(.reference) {
            return true
        }
        if !(existing.kind == .typeReference) {
            return true
        }
        let symbol = tryGetResolvedSymbolFromTypeNode(existing)
        if symbol.isNone {
            return true
        }
        // `type` is a reference type, and `existing` is a type reference node, but we still need to make sure they refer to the _same_ target type
        // before we go comparing their type argument counts.
        let existingTarget = ch.getDeclaredTypeOfSymbol(symbol)
        if existingTarget.isNone || existingTarget != t.target {
            return true
        }
        return existing.typeArguments.nodes.count >= ch.getMinTypeArgumentCount(t.target.typeParameters)
    }

    func tryReuseExistingNonParameterTypeNode(_ existing: Node, _ t: Type, _ host: Node, _ annotationType: Type) -> Node {
        var host = host
        var annotationType = annotationType
        if host.isNone {
            host = ctx.enclosingDeclaration
        }
        if annotationType.isNone {
            annotationType = getTypeFromTypeNode(existing, true)
        }
        if annotationType.exists && typeNodeIsEquivalentToType(host, t, annotationType) && canReuseExistingJSTypeNode(existing, t) {
            let result = tryReuseExistingNodeHelper(existing)
            if result.exists {
                return result
            }
        }
        return .none
    }

    func getResolvedTypeWithoutAbstractConstructSignatures(_ t: Type) -> Type {
        if t.constructSignatures.isEmpty {
            return t
        }
        if withoutAbstractSignatures[t] != nil {
            return withoutAbstractSignatures[t]!
        }
        let constructSignatures = t.constructSignatures.filtered({ signature in !signature.flags.has(.abstract) })
        if constructSignatures.count == t.constructSignatures.count {
            withoutAbstractSignatures[t] = t
            return t
        }
        let typeCopy = ch.newAnonymousType(t.symbol, ch.members(of: t), t.callSignatures, !constructSignatures.isEmpty ? constructSignatures : Slice<Signature>.empty, t.indexInfos)
        withoutAbstractSignatures[t] = typeCopy
        withoutAbstractSignatures[typeCopy] = typeCopy
        return typeCopy
    }

    func symbolToNode(_ symbol: Symbol, _ meaning: SymbolFlags) -> Node {
        if ctx.internalFlags.has(.writeComputedProps) {
            if symbol.valueDeclaration.exists {
                let name = getNameOfDeclaration(symbol.valueDeclaration)
                if name.exists && name.kind == .computedPropertyName {
                    return name
                }
            }
            if ch.valueSymbolLinks.has(symbol) {
                let nameType = ch.valueSymbolLinks.get(symbol).nameType
                if nameType.exists && nameType.flags.has(.enumLiteral | .uniqueESSymbol) {
                    let oldEnclosing = ctx.enclosingDeclaration
                    ctx.enclosingDeclaration = nameType.symbol.valueDeclaration
                    let result = f.makeComputedPropertyName(expression: symbolToExpressionWorker(nameType.symbol, meaning))
                    ctx.enclosingDeclaration = oldEnclosing
                    return result
                }
            }
        }
        return symbolToExpression(symbol, meaning)
    }

    func symbolToName(_ symbol: Symbol, _ meaning: SymbolFlags, _ expectsIdentifier: Bool) -> Node {
        let chain = lookupSymbolChain(symbol, meaning, false)
        if expectsIdentifier && chain.count != 1 && !ctx.encounteredError && ctx.flags.has(.allowQualifiedNameInPlaceOfIdentifier) {
            ctx.encounteredError = true
        }
        return createEntityNameFromSymbolChain(chain, chain.count - 1)
    }

    func createEntityNameFromSymbolChain(_ chain: Slice<Symbol>, _ index: Int) -> Node {
        // typeParameterNodes := b.lookupTypeParameterNodes(chain, index)
        let symbol = chain[index]
        if index == 0 {
            ctx.flags |= .inInitialEntityName
        }
        let symbolName = getNameOfSymbolAsWritten(symbol)
        if index == 0 {
            ctx.flags = ctx.flags ^ .inInitialEntityName
        }
        let identifier = newIdentifier(symbolName, symbol)
        e.addEmitFlags(identifier, .noAsciiEscaping)
        // !!! TODO: smuggle type arguments out
        // if (typeParameterNodes) setIdentifierTypeArguments(identifier, factory.createNodeArray<TypeNode | TypeParameterDeclaration>(typeParameterNodes));
        // identifier.symbol = symbol;
        // expression = identifier;
        if index > 0 {
            return f.makeQualifiedName(left: createEntityNameFromSymbolChain(chain, index - 1), right: identifier)
        }
        return identifier
    }

    // TODO: Audit usages of symbolToEntityNameNode - they should probably all be symbolToName
    func symbolToEntityNameNode(_ symbol: Symbol) -> Node {
        let identifier = newIdentifier(symbol.name, symbol)
        if symbol.parent.exists {
            return f.makeQualifiedName(left: symbolToEntityNameNode(symbol.parent), right: identifier)
        }
        return identifier
    }

    func symbolToTypeNode(_ symbol: Symbol, _ mask: SymbolFlags, _ typeArguments: NodeList) -> Node {
        let chain = lookupSymbolChain(symbol, mask, (!ctx.flags.has(.useAliasDefinedOutsideCurrentScope)))  // If we're using aliases outside the current scope, dont bother with the module
        if chain.isEmpty {
            return .none  // TODO: shouldn't be possible, `lookupSymbolChain` should always at least return the input symbol and issue an error
        }
        let isTypeOf = mask == .value
        if chain[0].declarationList.some(hasNonGlobalAugmentationExternalModuleSymbol) {
            // module is root, must use `ImportTypeNode`
            var nonRootParts: Node = .none
            if chain.count > 1 {
                nonRootParts = createAccessFromSymbolChain(chain, chain.count - 1, 1, typeArguments)
            }
            var typeParameterNodes = typeArguments
            if typeParameterNodes.isNone {
                typeParameterNodes = lookupTypeParameterNodes(chain, 0)
            }
            let contextFile = e.mostOriginal(ctx.enclosingDeclaration).sourceFile  // TODO: Just use b.ctx.enclosingFile ? Or is the delayed lookup important for context moves?
            let targetFile = getSourceFileOfModule(chain[0])
            var specifierResult = ModuleSpecifierResult(specifier: Text.none)
            var importModeOverride: ModuleKind = .none
            if ch.compilerOptions.getModuleResolutionKind() == .node16 || ch.compilerOptions.getModuleResolutionKind() == .nodeNext {
                // An `import` type directed at an esm format file is only going to resolve in esm mode - set the esm mode assertion
                if targetFile.exists && contextFile.exists && ch.program.getEmitModuleFormatOfFile(targetFile) == .esNext && ch.program.getEmitModuleFormatOfFile(targetFile) != ch.program.getEmitModuleFormatOfFile(contextFile) {
                    specifierResult = getSpecifierForModuleSymbol(chain[0], .esNext)
                    importModeOverride = .esNext
                }
            }
            if specifierResult.specifier.isEmpty {
                specifierResult = getSpecifierForModuleSymbol(chain[0], .none)
            }
            if (!ctx.flags.has(.allowNodeModulesRelativePaths)) && specifierResult.specifier.contains(Text("/node_modules/")) {
                let oldSpecifierResult = specifierResult
                if ch.compilerOptions.getModuleResolutionKind() == .node16 || ch.compilerOptions.getModuleResolutionKind() == .nodeNext {
                    // We might be able to write a portable import type using a mode override; try specifier generation again, but with a different mode set
                    var swappedMode = ModuleKind.esNext
                    if ch.program.getEmitModuleFormatOfFile(contextFile) == .esNext {
                        swappedMode = .commonJS
                    }
                    specifierResult = getSpecifierForModuleSymbol(chain[0], swappedMode)
                    if specifierResult.specifier.contains(Text("/node_modules/")) {
                        // Still unreachable :(
                        specifierResult = oldSpecifierResult
                    } else {
                        importModeOverride = swappedMode
                    }
                }
                if importModeOverride == .none {
                    // If ultimately we can only name the symbol with a reference that dives into a `node_modules` folder, we should error
                    // since declaration files with these kinds of references are liable to fail when published :(
                    ctx.encounteredError = true
                    ctx.tracker.reportLikelyUnsafeImportRequiredError(oldSpecifierResult.specifier, symbol.name)
                }
            }
            let attributes = createImportAttributesForModuleSpecifier(specifierResult, importModeOverride)
            let lit = f.makeLiteralTypeNode(literal: newStringLiteral(specifierResult.specifier))
            ctx.approximateLength += specifierResult.specifier.count + 10  // specifier + import("")
            if nonRootParts.isNone || isEntityName(nonRootParts) {
                if nonRootParts.exists {
                    // !!! TODO: smuggle type arguments out
                    // const lastId = isIdentifier(nonRootParts) ? nonRootParts : nonRootParts.right;
                    // setIdentifierTypeArguments(lastId, /*typeArguments*/ undefined);
                }
                return f.makeImportTypeNode(isTypeOf: isTypeOf, argument: lit, attributes: attributes, qualifier: nonRootParts, typeArguments: typeParameterNodes)
            }
            func rebuild(_ node: Node) -> Node {
                let indexedAccess = node.asIndexedAccessTypeNode
                var objectType: Node = .none
                if indexedAccess.objectType.kind == .indexedAccessType {
                    objectType = rebuild(indexedAccess.objectType)
                } else if indexedAccess.objectType.kind == .parenthesizedType {
                    // (typeof A.B)[...] becomes typeof import("...").A.B[...]
                    let qualifier = indexedAccess.objectType.type.asTypeQueryNode.exprName
                    objectType = f.makeImportTypeNode(isTypeOf: true, argument: lit, attributes: attributes, qualifier: qualifier, typeArguments: typeParameterNodes)
                } else {
                    let qualifier = indexedAccess.objectType.asTypeReferenceNode.typeName
                    objectType = f.makeImportTypeNode(isTypeOf: isTypeOf, argument: lit, attributes: attributes, qualifier: qualifier, typeArguments: typeParameterNodes)
                }
                return f.makeIndexedAccessTypeNode(objectType: objectType, indexType: indexedAccess.indexType)
            }
            return rebuild(nonRootParts)
        }
        let entityName = createAccessFromSymbolChain(chain, chain.count - 1, 0, typeArguments)
        if entityName.kind == .indexedAccessType {
            return entityName  // Indexed accesses can never be `typeof`
        }
        assert(isEntityName(entityName))
        if isTypeOf {
            return f.makeTypeQueryNode(exprName: entityName, typeArguments: typeArguments)
        }
        return f.makeTypeReferenceNode(typeName: entityName, typeArguments: typeArguments)
    }

    func createAccessFromSymbolChain(_ chain: Slice<Symbol>, _ index: Int, _ stopper: Int, _ overrideTypeArguments: NodeList) -> Node {
        var typeParameterNodes = overrideTypeArguments
        if index != (chain.count - 1) {
            typeParameterNodes = lookupTypeParameterNodes(chain, index)
        }
        let symbol = chain[index]
        var parent: Symbol = .none
        if index > 0 {
            parent = chain[index - 1]
        }
        var symbolName: Text = .none
        if index == 0 {
            ctx.flags |= .inInitialEntityName
            symbolName = getNameOfSymbolAsWritten(symbol)
            ctx.approximateLength += symbolName.count + 1
            ctx.flags = ctx.flags ^ .inInitialEntityName
        } else {
            // lookup a ref to symbol within parent to handle export aliases
            if parent.exists {
                let exports = ch.getExportsOfSymbol(parent)
                if exports.exists {
                    // avoid exhaustive iteration in the common case
                    let (res, ok) = exports.lookup(symbol.name)
                    if symbol.name != SymbolName.exportEquals && !isLateBoundName(symbol.name) && ok && res.exists && ch.getSymbolIfSameReference(res, symbol).exists {
                        symbolName = symbol.name
                    } else {
                        var results: [Symbol: Text] = [:]
                        for (name, ex) in exports {
                            if ch.getSymbolIfSameReference(ex, symbol).exists && !isLateBoundName(name) && name != SymbolName.exportEquals {
                                results[ex] = name
                                // break // must collect all results and sort them - exports are randomly iterated
                            }
                        }
                        let resultSymbols = Slice(Array(results.keys))
                        if !resultSymbols.isEmpty {
                            ch.sortSymbols(resultSymbols)
                            symbolName = results[resultSymbols[0]]!
                        }
                    }
                }
            }
        }
        var exportName = symbolName
        if symbolName.isEmpty {
            var name: Node = .none
            for d in symbol.declarationList {
                name = getNameOfDeclaration(d)
                if name.exists {
                    break
                }
            }
            if name.exists && name.kind == .computedPropertyName && isEntityName(name.expression) {
                let lhs = createAccessFromSymbolChain(chain, index - 1, stopper, overrideTypeArguments)
                if isEntityName(lhs) {
                    return f.makeIndexedAccessTypeNode(objectType: f.makeParenthesizedTypeNode(type: f.makeTypeQueryNode(exprName: lhs, typeArguments: .none)), indexType: f.makeTypeQueryNode(exprName: name.expression, typeArguments: .none))
                }
                return lhs
            }
            symbolName = getNameOfSymbolAsWritten(symbol)
            exportName = symbol.name
        }
        ctx.approximateLength += symbolName.count + 1
        if (!ctx.flags.has(.forbidIndexedAccessSymbolReferences)) && parent.exists && ch.getMembersOfSymbol(parent).exists && ch.getMembersOfSymbol(parent)[symbol.name].exists && ch.getSymbolIfSameReference(ch.getMembersOfSymbol(parent)[symbol.name], symbol).exists {
            // Should use an indexed access
            let lhs = createAccessFromSymbolChain(chain, index - 1, stopper, overrideTypeArguments)
            if lhs.kind == .indexedAccessType {
                return f.makeIndexedAccessTypeNode(objectType: lhs, indexType: f.makeLiteralTypeNode(literal: newStringLiteral(symbolName)))
            }
            return f.makeIndexedAccessTypeNode(objectType: f.makeTypeReferenceNode(typeName: lhs, typeArguments: referenceTypeArguments(lhs, typeParameterNodes)), indexType: f.makeLiteralTypeNode(literal: newStringLiteral(symbolName)))
        }
        if index > stopper && !isIdentifierText(exportName, .standard) {
            // Type names can't reference exports with string literal names, so these
            // chains reach a value, as in (typeof ns)["a b"]
            var lhs = createAccessFromSymbolChain(chain, index - 1, stopper, overrideTypeArguments)
            if !(lhs.kind == .indexedAccessType) {
                lhs = f.makeParenthesizedTypeNode(type: f.makeTypeQueryNode(exprName: lhs, typeArguments: .none))
            }
            return f.makeIndexedAccessTypeNode(objectType: lhs, indexType: f.makeLiteralTypeNode(literal: newStringLiteral(exportName)))
        }
        let identifier = newIdentifier(symbolName, symbol)
        e.addEmitFlags(identifier, .noAsciiEscaping)
        if index > stopper {
            let lhs = createAccessFromSymbolChain(chain, index - 1, stopper, overrideTypeArguments)
            if lhs.kind == .indexedAccessType {
                return f.makeIndexedAccessTypeNode(objectType: lhs, indexType: f.makeLiteralTypeNode(literal: newStringLiteral(exportName)))
            }
            if ctx.flags.has(.useInstantiationExpressions) && index < chain.count - 1 && typeParameterNodes.exists && !typeParameterNodes.nodes.isEmpty {
                e.setDisplayTypeArguments(identifier, typeParameterNodes)
            }
            return f.makeQualifiedName(left: lhs, right: identifier)
        }
        return identifier
    }

    func symbolToExpression(_ symbol: Symbol, _ mask: SymbolFlags) -> Node {
        ctx.tracker.trackSymbol(symbol, ctx.enclosingDeclaration, mask)
        return symbolToExpressionWorker(symbol, mask)
    }

    func symbolToExpressionWorker(_ symbol: Symbol, _ mask: SymbolFlags) -> Node {
        let chain = lookupSymbolChainWorker(symbol, mask, false)
        return createExpressionFromSymbolChain(chain, chain.count - 1)
    }

    func createExpressionFromSymbolChain(_ chain: Slice<Symbol>, _ index: Int) -> Node {
        let typeParameterNodes = lookupExpressionChainTypeArgumentNodes(chain, index)
        let symbol = chain[index]
        if index == 0 {
            ctx.flags |= .inInitialEntityName
        }
        var symbolName = getNameOfSymbolAsWritten(symbol)
        if index == 0 {
            ctx.flags = ctx.flags ^ .inInitialEntityName
        }
        if startsWithSingleOrDoubleQuote(symbolName) && symbol.declarationList.some(hasNonGlobalAugmentationExternalModuleSymbol) {
            let specifierResult = getSpecifierForModuleSymbol(symbol, .none)
            ctx.approximateLength += 2 + specifierResult.specifier.count
            return newStringLiteral(specifierResult.specifier)
        }
        if index == 0 || canUsePropertyAccess(symbolName) {
            let identifier = newIdentifier(symbolName, symbol)
            e.addEmitFlags(identifier, .noAsciiEscaping)
            ctx.approximateLength += 1 + symbolName.count
            setDisplayTypeArgumentsIfAny(identifier, typeParameterNodes)
            if index > 0 {
                let result = f.makePropertyAccessExpression(expression: createExpressionFromSymbolChain(chain, index - 1), questionDotToken: .none, name: identifier)
                e.addEmitFlags(result, .noIndentation)
                return result
            }
            return identifier
        }
        if startsWithSquareBracket(symbolName) {
            symbolName = symbolName.slice(1, symbolName.count - 1)
        }
        var expression: Node = .none
        if startsWithSingleOrDoubleQuote(symbolName) && !symbol.flags.has(.enumMember) {
            let literalText = unquoteString(symbolName)
            ctx.approximateLength += literalText.count + 2
            expression = newStringLiteralEx(literalText, symbolName[0] == 0x27)
        } else if isNumericName(symbolName) {
            // TODO: the follwing in strada would assert if the number is negative, but no such assertion exists here
            // Moreover, what's even guaranteeing the name *isn't* -1 here anyway? Needs double-checking.
            ctx.approximateLength += symbolName.count
            expression = f.makeNumericLiteral(text: symbolName, tokenFlags: .none)
        }
        if expression.isNone {
            ctx.approximateLength += symbolName.count
            expression = newIdentifier(symbolName, symbol)
            e.addEmitFlags(expression, .noAsciiEscaping)
            setDisplayTypeArgumentsIfAny(expression, typeParameterNodes)
        }
        ctx.approximateLength += 2  // []
        return f.makeElementAccessExpression(expression: createExpressionFromSymbolChain(chain, index - 1), questionDotToken: .none, argumentExpression: expression)
    }

    func getNameOfSymbolFromNameType(_ symbol: Symbol) -> Text {
        if ch.valueSymbolLinks.has(symbol) {
            let nameType = ch.valueSymbolLinks.get(symbol).nameType
            if nameType.isNone {
                return Text.none
            }
            if nameType.flags.has(.stringOrNumberLiteral) {
                var name: Text = .none
                switch nameType.value {
                case .string(let v):
                    name = v
                case .number(let v):
                    name = Text(number: v)
                default:
                    break
                }
                if !isIdentifierText(name, .standard) && !isNumericName(name) {
                    return ch.valueToString(nameType.value)
                }
                if isNumericName(name) && name.hasPrefix(Text("-")) {
                    return Text("[") + name + Text("]")
                }
                return name
            }
            if nameType.flags.has(.uniqueESSymbol) {
                let text = getNameOfSymbolAsWritten(nameType.symbol)
                return Text("[") + text + Text("]")
            }
        }
        return Text.none
    }

    /**
    * Gets a human-readable name for a symbol.
    * Should *not* be used for the right-hand side of a `.` -- use `symbolName(symbol)` for that instead.
    *
    * Unlike `symbolName(symbol)`, this will include quotes if the name is from a string literal.
    * It will also use a representation of a number as written instead of a decimal form, e.g. `0o11` instead of `9`.
     */
    func getNameOfSymbolAsWritten(_ symbol: Symbol) -> Text {
        var symbol = symbol
        let (result, ok) = ctx.remappedSymbolReferences.lookup(symbol)
        if ok {
            symbol = result
        }
        if symbol.name == SymbolName.default && (!ctx.flags.has(.useAliasDefinedOutsideCurrentScope)) && ((!ctx.flags.has(.inInitialEntityName)) || symbol.declarationList.isEmpty || (ctx.enclosingDeclaration.exists && findAncestor(symbol.declarationList[0], isDefaultBindingContext) != findAncestor(ctx.enclosingDeclaration, isDefaultBindingContext))) {
            return Text("default")
        }
        if !symbol.declarationList.isEmpty {
            let name = symbol.declarationList.firstNonNil(getNameOfDeclaration)  // Try using a declaration with a name, first
            if name.exists {
                // !!! TODO: JS Object.defineProperty declarations
                // if ast.IsCallExpression(declaration) && ast.IsBindableObjectDefinePropertyCall(declaration) {
                // 	return symbol.Name
                // }
                if name.kind == .computedPropertyName && !symbol.checkFlags.has(.late) {
                    if ch.valueSymbolLinks.has(symbol) && ch.valueSymbolLinks.get(symbol).nameType.exists && ch.valueSymbolLinks.get(symbol).nameType.flags.has(.stringOrNumberLiteral) {
                        let result = getNameOfSymbolFromNameType(symbol)
                        if !result.isEmpty {
                            return result
                        }
                    }
                }
                return declarationNameToString(name)
            }
            let declaration = symbol.declarationList[0]  // Declaration may be nameless, but we'll try anyway
            if declaration.parent.exists && declaration.parent.kind == .variableDeclaration {
                return declarationNameToString(declaration.parent.asVariableDeclaration.name)
            }
            if declaration.kind == .classExpression || declaration.kind == .functionExpression || declaration.kind == .arrowFunction {
                if ctx != nil && !ctx.encounteredError && !ctx.flags.has(.allowAnonymousIdentifier) {
                    ctx.encounteredError = true
                }
                switch declaration.kind {
                case .classExpression:
                    return Text("(Anonymous class)")
                case .functionExpression, .arrowFunction:
                    return Text("(Anonymous function)")
                default:
                    break
                }
            }
        }
        let name = getNameOfSymbolFromNameType(symbol)
        if !name.isEmpty {
            return name
        }
        return escapeInternalSymbolName(symbol.name)
    }

    // The full set of type parameters for a generic class or interface type consists of its outer type parameters plus
    // its locally declared type parameters.
    func getTypeParametersOfClassOrInterface(_ symbol: Symbol) -> Slice<Type> {
        var result = Slice<Type>(zeros: 0)
        result.append(contentsOf: ch.getOuterTypeParametersOfClassOrInterface(symbol))
        result.append(contentsOf: ch.getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(symbol))
        return result
    }

    func lookupTypeParameterNodes(_ chain: Slice<Symbol>, _ index: Int) -> NodeList {
        assert(chain.exists && 0 <= index && index < chain.count)
        let symbol = chain[index]
        if ctx.scope.typeParameterSymbolList.contains(symbol) {
            return .none
        }
        ctx.scope.typeParameterSymbolList.insert(symbol)
        if ctx.flags.has(.writeTypeParametersInQualifiedName) && index < (chain.count - 1) {
            if case let typeArgumentNodes = lookupInstantiatedTypeArgumentNodes(chain, index), typeArgumentNodes.exists {
                return typeArgumentNodes
            } else {
                let typeParameterNodes = typeParametersToTypeParameterDeclarations(symbol)
                if !typeParameterNodes.isEmpty {
                    return f.makeNodeList(typeParameterNodes)
                }
                return .none
            }
        }
        return .none
    }

    // TODO: move `lookupSymbolChain` and co to `symbolaccessibility.go` (but getSpecifierForModuleSymbol uses much context which makes that hard?)
    func lookupSymbolChain(_ symbol: Symbol, _ meaning: SymbolFlags, _ yieldModuleSymbol: Bool) -> Slice<Symbol> {
        ctx.tracker.trackSymbol(symbol, ctx.enclosingDeclaration, meaning)
        return lookupSymbolChainWorker(symbol, meaning, yieldModuleSymbol)
    }

    func lookupSymbolChainWorker(_ symbol: Symbol, _ meaning: SymbolFlags, _ yieldModuleSymbol: Bool) -> Slice<Symbol> {
        // Try to get qualified name if the symbol is not a type parameter and there is an enclosing declaration.
        var chain: Slice<Symbol> = .none
        let isTypeParameter = symbol.flags.has(.typeParameter)
        if !isTypeParameter && (ctx.enclosingDeclaration.exists || ctx.flags.has(.useFullyQualifiedType)) && (!ctx.internalFlags.has(.doNotIncludeSymbolChain)) {
            let res = getSymbolChain(symbol, meaning, true, yieldModuleSymbol)
            chain = res
            assert(chain.exists)
            assert(!chain.isEmpty)
        } else {
            chain.append(symbol)
        }
        return chain
    }

    /** @param endOfChain Set to false for recursive calls; non-recursive calls should always output something. */
    func getSymbolChain(_ symbol: Symbol, _ meaning: SymbolFlags, _ endOfChain: Bool, _ yieldModuleSymbol: Bool) -> Slice<Symbol> {
        var accessibleSymbolChain = ch.getAccessibleSymbolChain(symbol, ctx.enclosingDeclaration, meaning, ctx.flags.has(.useOnlyExternalAliasing))
        var qualifierMeaning = meaning
        if accessibleSymbolChain.count > 1 {
            qualifierMeaning = getQualifiedLeftMeaning(meaning)
        }
        if accessibleSymbolChain.isEmpty || ch.needsQualification(accessibleSymbolChain[0], ctx.enclosingDeclaration, qualifierMeaning) {
            // Go up and add our parent.
            var root = symbol
            if !accessibleSymbolChain.isEmpty {
                root = accessibleSymbolChain[0]
            }
            let parents = ch.getContainersOfSymbol(root, ctx.enclosingDeclaration, meaning)
            if !parents.isEmpty {
                var parentSpecifiers = parents.map({ (symbol: Symbol) -> SortedSymbolNamePair in
                    if symbol.declarationList.some(hasNonGlobalAugmentationExternalModuleSymbol) {
                        return SortedSymbolNamePair(sym: symbol, name: getSpecifierForModuleSymbol(symbol, .none).specifier)
                    }
                    return SortedSymbolNamePair(sym: symbol, name: Text.none)
                })
                parentSpecifiers.sort { sortByBestName($0, $1) < 0 }
                for pair in parentSpecifiers {
                    let parent = pair.sym
                    let parentChain = getSymbolChain(parent, getQualifiedLeftMeaning(meaning), false, yieldModuleSymbol)
                    if !parentChain.isEmpty {
                        if parent.exports.exists {
                            let (exported, ok) = parent.exports.lookup(SymbolName.exportEquals)
                            if ok && ch.getSymbolIfSameReference(exported, symbol).exists {
                                // parentChain root _is_ symbol - symbol is a module export=, so it kinda looks like it's own parent
                                // No need to lookup an alias for the symbol in itself
                                accessibleSymbolChain = parentChain
                                break
                            }
                        }
                        var nextSyms = accessibleSymbolChain
                        if nextSyms.isEmpty {
                            var fallback = ch.getAliasForSymbolInContainer(parent, symbol)
                            if fallback.isNone {
                                fallback = symbol
                            }
                            nextSyms.append(fallback)
                        }
                        accessibleSymbolChain = parentChain.appending(contentsOf: nextSyms)
                        break
                    }
                }
            }
        }
        if !accessibleSymbolChain.isEmpty {
            return accessibleSymbolChain
        }
        if endOfChain || (!symbol.flags.has(.typeLiteral | .objectLiteral)) {
            // If a parent symbol is an external module, don't write it. (We prefer just `x` vs `"foo/bar".x`.)
            if !endOfChain && !yieldModuleSymbol && symbol.declarationList.some(hasNonGlobalAugmentationExternalModuleSymbol) {
                return .none
            }
            return .of(symbol)
        }
        return .none
    }

    func sortByBestName(_ a: SortedSymbolNamePair, _ b: SortedSymbolNamePair) -> Int {
        let specifierA = a.name
        let specifierB = b.name
        if !specifierA.isEmpty && !specifierB.isEmpty {
            let isBRelative = specifierB.isRelativePath
            if specifierA.isRelativePath == isBRelative {
                // Both relative or both non-relative, sort by number of parts
                return specifierA.pathPartCount - specifierB.pathPartCount
            }
            if isBRelative {
                // A is non-relative, B is relative: prefer A
                return -1
            }
            // A is relative, B is non-relative: prefer B
            return 1
        }
        return ch.compareSymbols(a.sym, b.sym)  // must sort symbols for stable ordering
    }

    func getSpecifierForModuleSymbol(_ symbol: Symbol, _ overrideImportMode: ModuleKind) -> ModuleSpecifierResult {
        let enclosingDeclaration = e.mostOriginal(ctx.enclosingDeclaration)
        var originalModuleSpecifier: Node = .none
        if canHaveModuleSpecifier(enclosingDeclaration) {
            originalModuleSpecifier = tryGetModuleSpecifierFromDeclaration(enclosingDeclaration)
        }
        var originalImportAttributesType: Type = .none
        if originalModuleSpecifier.exists {
            originalImportAttributesType = ch.getImportAttributesTypeForModuleSpecifier(originalModuleSpecifier)
        }
        var file = getDeclarationOfKind(symbol, .sourceFile)
        if file.isNone {
            let equivalentSymbol = symbol.declarationList.firstNonNil({ d in ch.getFileSymbolIfFileSymbolExportEqualsContainer(d, symbol) })
            if equivalentSymbol.exists {
                file = getDeclarationOfKind(equivalentSymbol, .sourceFile)
            }
        }
        if file.isNone {
            if case let declaration = symbol.declarationList.find(isModuleWithStringLiteralName), declaration.exists {
                let specifier = declaration.name.text
                if originalImportAttributesType.exists && moduleSpecifierResolvesToSymbol(specifier, originalImportAttributesType, symbol) {
                    return ModuleSpecifierResult(specifier: specifier, importAttributesType: originalImportAttributesType)
                }
                return ModuleSpecifierResult(specifier: specifier, importAttributesType: ch.getTypeOfModuleImportAttributes(symbol))
            }
            if case let (specifier, ok) = tryGetAmbientModuleNameFromSymbolName(symbol.name), ok {
                return ModuleSpecifierResult(specifier: specifier)
            }
        }
        if ctx.enclosingFile.isNone {
            if case let (specifier, ok) = tryGetAmbientModuleNameFromSymbolName(symbol.name), ok {
                return ModuleSpecifierResult(specifier: specifier)
            }
            return ModuleSpecifierResult(specifier: getSourceFileOfModule(symbol).fileName)
        }
        let contextFile = ctx.enclosingFile
        var resolutionMode = overrideImportMode
        if resolutionMode == .none && originalModuleSpecifier.exists {
            resolutionMode = ch.program.getModeForUsageLocation(contextFile, originalModuleSpecifier)
        } else if resolutionMode == .none && contextFile.exists {
            resolutionMode = ch.program.getDefaultResolutionModeForFile(contextFile)
        }
        let cacheKey = ModuleSpecifierKey(file: contextFile.fileName, mode: resolutionMode)
        if let known = specifierCache[symbol]?[cacheKey] {
            return moduleSpecifierResultForSymbol(known, originalImportAttributesType, symbol)
        }
        let result: ModuleSpecifierResult
        if let ambient = ch.ambientModule(of: symbol) {
            result = ModuleSpecifierResult(specifier: ambient.name, importAttributesType: ch.getTypeOfModuleImportAttributes(ambient.symbol))
        } else {
            let writer = ImportPathWriter(program: ch.program, importer: contextFile, requestedMode: overrideImportMode,
                                          needsExtension: resolutionMode == .esNext)
            result = ModuleSpecifierResult(specifier: Text(writer.path(to: getSourceFileOfModule(symbol))))
        }
        specifierCache[symbol, default: [:]][cacheKey] = result
        return moduleSpecifierResultForSymbol(result, originalImportAttributesType, symbol)
    }

    func moduleSpecifierResultForSymbol(_ result: ModuleSpecifierResult, _ importAttributesType: Type, _ symbol: Symbol) -> ModuleSpecifierResult {
        var result = result
        if importAttributesType.exists && moduleSpecifierResolvesToSymbol(result.specifier, importAttributesType, symbol) {
            result.importAttributesType = importAttributesType
        }
        return result
    }

    func moduleSpecifierResolvesToSymbol(_ specifier: Text, _ importAttributesType: Type, _ symbol: Symbol) -> Bool {
        var location = ctx.enclosingDeclaration
        if location.isNone && ctx.enclosingFile.exists {
            location = ctx.enclosingFile.node
        }
        if location.isNone {
            return false
        }
        let resolved = ch.resolveExternalModule(location, specifier, nil, .none, false, importAttributesType)
        return resolved.exists && ch.getMergedSymbol(resolved) == ch.getMergedSymbol(symbol)
    }

    func createImportAttributesForModuleSpecifier(_ result: ModuleSpecifierResult, _ importModeOverride: ModuleKind) -> Node {
        let isEmptyAttributesType = result.importAttributesType.isNone || ch.isEmptyObjectType(result.importAttributesType)
        if isEmptyAttributesType && importModeOverride == .none {
            return .none
        }
        var properties: Slice<Symbol> = .none
        if !isEmptyAttributesType {
            properties = ch.getPropertiesOfType(result.importAttributesType).cloned()
        }
        properties.sort({ a, b in a.name.compare(b.name) })
        var attributes = Slice<Node>(capacity: properties.count + 1)
        var resolutionMode = Text.none
        if importModeOverride != .none {
            resolutionMode = importModeOverride == .esNext ? Text("import") : Text("require")
            attributes.append(f.makeImportAttribute(name: newStringLiteral(Text("resolution-mode")), value: newStringLiteral(resolutionMode)))
            ctx.approximateLength += Text("resolution-mode").count + resolutionMode.count + 6  // `"resolution-mode": "value"`
        }
        for property in properties {
            let name = property.name
            let propertyType = ch.getTypeOfSymbol(property)
            if !propertyType.flags.has(.stringLiteral) {
                continue
            }
            let value = getStringLiteralValue(propertyType)
            var nameNode: Node = .none
            if isIdentifierText(name, .standard) {
                nameNode = f.makeIdentifier(text: name)
            } else {
                nameNode = newStringLiteral(name)
                ctx.approximateLength += 2
            }
            attributes.append(f.makeImportAttribute(name: nameNode, value: newStringLiteral(value)))
            ctx.approximateLength += name.count + value.count + 4  // `name: "value"`
        }
        if attributes.isEmpty {
            return .none
        }
        ctx.approximateLength += 16 + 2 * (attributes.count - 1)  // `, { with: { , ... , } }`
        return f.makeImportAttributes(token: .withKeyword, attributes: f.makeNodeList(attributes), multiLine: false)
    }

    func typeParameterToDeclarationWithConstraint(_ typeParameter: Type, _ constraintNode: Node) -> Node {
        let restoreFlags = saveRestoreFlags()
        ctx.flags &= ~.writeTypeParametersInQualifiedName  // Avoids potential infinite loop when building for a claimspace with a generic
        let modifiers = createModifiersFromModifierFlags(ch.getTypeParameterModifiers(typeParameter), { f.makeModifier($0) })
        var modifiersList: NodeList = .none
        if !modifiers.isEmpty {
            modifiersList = f.makeModifierList(modifiers)
        }
        let name = typeParameterToName(typeParameter)
        let defaultParameter = ch.getDefaultFromTypeParameter(typeParameter)
        var defaultParameterDeclarationNode: Node = .none
        if defaultParameter.exists {
            defaultParameterDeclarationNode = typeToTypeNode(defaultParameter)
        }
        restoreFlags()
        return f.makeTypeParameterDeclaration(modifiers: modifiersList, name: name.node, constraint: constraintNode, expression: .none, defaultType: defaultParameterDeclarationNode)
    }

    /**
    * Unlike the utilities `setTextRange`, this checks if the `location` we're trying to set on `range` is within the
    * same file as the active context. If not, the range is not applied. This prevents us from copying ranges across files,
    * which will confuse the node printer (as it assumes all node ranges are within the current file).
    * Additionally, if `range` _isn't synthetic_, or isn't in the current file, it will _copy_ it to _remove_ its' position
    * information.
    *
    * It also calls `setOriginalNode` to setup a `.original` pointer, since you basically *always* want these in the node builder.
     */
    func setTextRange(_ range_: Node, _ location: Node) -> Node {
        var range_ = range_
        if range_.isNone {
            return range_
        }
        if !nodeIsSynthesized(range_) || (!range_.flags.has(.synthesized)) || ctx.enclosingFile.isNone || ctx.enclosingFile != e.mostOriginal(range_).sourceFile {
            let original = range_
            range_ = e.clone(range_)  // if `range` is synthesized or originates in another file, copy it so it definitely has synthetic positions
            range_.loc = TextRange(-1, -1)
            if let symbol = idToSymbol[original] {
                idToSymbol[range_] = symbol
            }
        }
        if range_ == location || location.isNone {
            return range_
        }
        // Don't overwrite the original node if `range` has an `original` node that points either directly or indirectly to `location`
        var original = e.original(range_)
        while original.exists && original != location {
            original = e.original(original)
        }
        if original.isNone {
            e.setOriginalEx(range_, location, true)
        }
        // only set positions if range comes from the same file since copying text across files isn't supported by the emitter
        if ctx.enclosingFile.exists && ctx.enclosingFile == e.mostOriginal(location).sourceFile {
            range_.loc = location.loc
            return range_
        } else {
            range_.loc = TextRange(-1, -1)
        }
        return range_
    }

    func typeParameterShadowsOtherTypeParameterInScope(_ name: Text, _ typeParameter: Type) -> Bool {
        let result = ch.resolveName(ctx.enclosingDeclaration, name, .type, nil, false, false)
        if result.exists && result.flags.has(.typeParameter) {
            return result != typeParameter.symbol
        }
        return false
    }

    func typeParameterToName(_ typeParameter: Type) -> Identifier {
        if ctx.flags.has(.generateNamesForShadowedTypeParams) {
            if let cached = ctx.scope.typeParameterNames[typeParameter.id] {
                return cached.asIdentifier
            }
        }
        var result = symbolToName(typeParameter.symbol, .type, true)
        if !(result.kind == .identifier) {
            return f.makeIdentifier(text: Text("(Missing type parameter)")).asIdentifier
        }
        if typeParameter.symbol.exists && !typeParameter.symbol.declarationList.isEmpty {
            let decl = typeParameter.symbol.declarationList[0]
            if decl.exists && decl.kind == .typeParameter {
                result = setTextRange(result, decl.name)
            }
        }
        if ctx.flags.has(.generateNamesForShadowedTypeParams) {
            let rawText = result.text
            var i = ctx.scope.typeParameterNamesByTextNextNameCount[rawText] ?? 0
            var text = rawText
            while true {
                if !ctx.scope.typeParameterNamesByText.contains(text) && !typeParameterShadowsOtherTypeParameterInScope(text, typeParameter) {
                    break
                }
                i += 1
                text = rawText + Text("_\(i)")
            }
            if text != rawText {
                // !!! TODO: smuggle type arguments out
                // const typeArguments = getIdentifierTypeArguments(result);
                result = newIdentifier(text, typeParameter.symbol)
                // setIdentifierTypeArguments(result, typeArguments);
            }
            // avoiding iterations of the above loop turns out to be worth it when `i` starts to get large, so we cache the max
            // `i` we've used thus far, to save work later
            ctx.scope.typeParameterNamesByTextNextNameCount[rawText] = i
            ctx.scope.typeParameterNames[typeParameter.id] = result
            ctx.scope.typeParameterNamesByText.insert(text)
        }
        return result.asIdentifier
    }

    func isMappedTypeHomomorphic(_ mapped: Type) -> Bool {
        return ch.getHomomorphicTypeVariable(mapped).exists
    }

    func isHomomorphicMappedTypeWithNonHomomorphicInstantiation(_ mapped: Type) -> Bool {
        return mapped.target.exists && !isMappedTypeHomomorphic(mapped) && isMappedTypeHomomorphic(mapped.target)
    }

    func createMappedTypeNodeFromType(_ t: Type) -> Node {
        assert(t.flags.has(.object))
        let mapped = t
        var readonlyToken: Node = .none
        if mapped.declaration.readonlyToken.exists {
            readonlyToken = f.makeToken(mapped.declaration.readonlyToken.kind)
        }
        var questionToken: Node = .none
        if mapped.declaration.questionToken.exists {
            questionToken = f.makeToken(mapped.declaration.questionToken.kind)
        }
        var appropriateConstraintTypeNode: Node = .none
        var newTypeVariable: Node = .none
        var templateType = ch.getTemplateTypeFromMappedType(t)
        let typeParameter = ch.getTypeParameterFromMappedType(t)
        // If the mapped type isn't `keyof` constraint-declared, _but_ still has modifiers preserved, and its naive instantiation won't preserve modifiers because its constraint isn't `keyof` constrained, we have work to do
        let needsModifierPreservingWrapper = !ch.isMappedTypeWithKeyofConstraintDeclaration(t) && !ch.getModifiersTypeFromMappedType(t).flags.has(.unknown) && ctx.flags.has(.generateNamesForShadowedTypeParams) && !(ch.getConstraintTypeFromMappedType(t).flags.has(.typeParameter) && ch.getConstraintOfTypeParameter(ch.getConstraintTypeFromMappedType(t)).flags.has(.index))
        if ch.isMappedTypeWithKeyofConstraintDeclaration(t) {
            // We have a { [P in keyof T]: X }
            // We do this to ensure we retain the toplevel keyof-ness of the type which may be lost due to keyof distribution during `getConstraintTypeFromMappedType`
            if ctx.flags.has(.generateNamesForShadowedTypeParams) && isHomomorphicMappedTypeWithNonHomomorphicInstantiation(mapped) {
                let newConstraintParam = ch.newTypeParameter(ch.newSymbol(.typeParameter, Text("T")))
                let name = typeParameterToName(newConstraintParam)
                let target = t.target
                newTypeVariable = f.makeTypeReferenceNode(typeName: name.node, typeArguments: .none)
                templateType = ch.instantiateType(ch.getTemplateTypeFromMappedType(target), newTypeMapper(.of(ch.getTypeParameterFromMappedType(target), ch.getModifiersTypeFromMappedType(target)), .of(typeParameter, newConstraintParam)))
            }
            var indexTarget = newTypeVariable
            if indexTarget.isNone {
                indexTarget = typeToTypeNode(ch.getModifiersTypeFromMappedType(t))
            }
            appropriateConstraintTypeNode = f.makeTypeOperatorNode(operatorKind: .keyOfKeyword, type: indexTarget)
        } else if needsModifierPreservingWrapper {
            // So, step 1: new type variable
            let newParam = ch.newTypeParameter(ch.newSymbol(.typeParameter, Text("T")))
            let name = typeParameterToName(newParam)
            newTypeVariable = f.makeTypeReferenceNode(typeName: name.node, typeArguments: .none)
            // step 2: make that new type variable itself the constraint node, making the mapped type `{[K in T_1]: Template}`
            appropriateConstraintTypeNode = newTypeVariable
        } else {
            appropriateConstraintTypeNode = typeToTypeNode(ch.getConstraintTypeFromMappedType(t))
        }
        // nameType and templateType nodes have to be in the new scope
        let cleanup = enterNewScope(mapped.declaration, .none, .of(ch.getTypeParameterFromMappedType(t)), .none, .none)
        let typeParameterDeclarationNode = typeParameterToDeclarationWithConstraint(typeParameter, appropriateConstraintTypeNode)
        var nameTypeNode: Node = .none
        if mapped.declaration.nameType.exists {
            nameTypeNode = typeToTypeNode(ch.getNameTypeFromMappedType(t))
        }
        let templateTypeNode = typeToTypeNode(ch.removeMissingType(templateType, getMappedTypeModifiers(t).has(.includeOptional)))
        cleanup()
        let result = f.makeMappedTypeNode(readonlyToken: readonlyToken, typeParameter: typeParameterDeclarationNode, nameType: nameTypeNode, questionToken: questionToken, type: templateTypeNode, members: .none)
        ctx.approximateLength += 10
        e.addEmitFlags(result, .singleLine)
        if ctx.flags.has(.generateNamesForShadowedTypeParams) && isHomomorphicMappedTypeWithNonHomomorphicInstantiation(mapped) {
            // homomorphic mapped type with a non-homomorphic naive inlining
            // wrap it with a conditional like `SomeModifiersType extends infer U ? {..the mapped type...} : never` to ensure the resulting
            // type stays homomorphic
            var rawConstraintTypeFromDeclaration = getTypeFromTypeNode(mapped.declaration.typeParameter.asTypeParameterDeclaration.constraint.type, false)
            if rawConstraintTypeFromDeclaration.exists {
                rawConstraintTypeFromDeclaration = ch.getConstraintOfTypeParameter(rawConstraintTypeFromDeclaration)
            }
            if rawConstraintTypeFromDeclaration.isNone {
                rawConstraintTypeFromDeclaration = ch.unknownType
            }
            let originalConstraint = ch.instantiateType(rawConstraintTypeFromDeclaration, mapped.mapper)
            var originalConstraintNode: Node = .none
            if !originalConstraint.flags.has(.unknown) {
                originalConstraintNode = typeToTypeNode(originalConstraint)
            }
            return f.makeConditionalTypeNode(checkType: typeToTypeNode(ch.getModifiersTypeFromMappedType(t)), extendsType: f.makeInferTypeNode(typeParameter: f.makeTypeParameterDeclaration(modifiers: .none, name: e.clone(newTypeVariable.asTypeReferenceNode.typeName), constraint: originalConstraintNode, expression: .none, defaultType: .none)), trueType: result, falseType: f.makeKeywordTypeNode(.neverKeyword))
        } else if needsModifierPreservingWrapper {
            // and step 3: once the mapped type is reconstructed, create a `ConstraintType extends infer T_1 extends keyof ModifiersType ? {[K in T_1]: Template} : never`
            // subtly different from the `keyof` constraint case, by including the `keyof` constraint on the `infer` type parameter, it doesn't rely on the constraint type being itself
            // constrained to a `keyof` type to preserve its modifier-preserving behavior. This is all basically because we preserve modifiers for a wider set of mapped types than
            // just homomorphic ones.
            return f.makeConditionalTypeNode(checkType: typeToTypeNode(ch.getConstraintTypeFromMappedType(t)), extendsType: f.makeInferTypeNode(typeParameter: f.makeTypeParameterDeclaration(modifiers: .none, name: e.clone(newTypeVariable.asTypeReferenceNode.typeName), constraint: f.makeTypeOperatorNode(operatorKind: .keyOfKeyword, type: typeToTypeNode(ch.getModifiersTypeFromMappedType(t))), expression: .none, defaultType: .none)), trueType: result, falseType: f.makeKeywordTypeNode(.neverKeyword))
        }
        return result
    }

    func typePredicateToTypePredicateNode(_ predicate: TypePredicate) -> Node {
        var assertsModifier: Node = .none
        if predicate.kind == .assertsIdentifier || predicate.kind == .assertsThis {
            assertsModifier = f.makeToken(.assertsKeyword)
        }
        var parameterName: Node = .none
        if predicate.kind == .identifier || predicate.kind == .assertsIdentifier {
            parameterName = f.makeIdentifier(text: predicate.parameterName)
            e.addEmitFlags(parameterName, .noAsciiEscaping)
        } else {
            parameterName = f.makeThisTypeNode()
        }
        var typeNode: Node = .none
        if predicate.type.exists {
            typeNode = typeToTypeNode(predicate.type)
        }
        return f.makeTypePredicateNode(assertsModifier: assertsModifier, parameterName: parameterName, type: typeNode)
    }

    func typeToTypeNodeHelperWithPossibleReusableTypeNode(_ t: Type, _ typeNode: Node) -> Node {
        if t.isNone {
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        if !isActivelyExpanding() && typeNode.exists && getTypeFromTypeNode(typeNode, false) == t {
            let reused = tryReuseExistingNodeHelper(typeNode)
            if reused.exists {
                checkTypeExpandability(t)
                return reused
            }
        }
        return typeToTypeNode(t)
    }

    func typeParameterToDeclaration(_ parameter: Type) -> Node {
        let constraint = ch.getConstraintOfTypeParameter(parameter)
        var constraintNode: Node = .none
        if constraint.exists {
            constraintNode = typeToTypeNodeHelperWithPossibleReusableTypeNode(constraint, ch.getConstraintDeclaration(parameter))
        }
        return typeParameterToDeclarationWithConstraint(parameter, constraintNode)
    }

    func symbolToTypeParameterDeclarations(_ symbol: Symbol) -> Slice<Node> {
        return typeParametersToTypeParameterDeclarations(symbol)
    }

    func typeParametersToTypeParameterDeclarations(_ symbol: Symbol) -> Slice<Node> {
        let targetSymbol = ch.getTargetSymbol(symbol)
        if targetSymbol.flags.has(.class | .interface | .typeAlias) {
            var results: Slice<Node> = .none
            let params = ch.getLocalTypeParametersOfClassOrInterfaceOrTypeAlias(symbol)
            for param in params {
                results.append(typeParameterToDeclaration(param))
            }
            return results
        } else if targetSymbol.flags.has(.function) {
            var results: Slice<Node> = .none
            for param in ch.getTypeParametersFromDeclaration(symbol.valueDeclaration) {
                results.append(typeParameterToDeclaration(param))
            }
            return results
        }
        return .none
    }

    func symbolToParameterDeclaration(_ parameterSymbol: Symbol, _ preserveModifierFlags: Bool) -> Node {
        let parameterDeclaration = getEffectiveParameterDeclaration(parameterSymbol)
        let parameterType = ch.getTypeOfSymbol(parameterSymbol)
        let parameterTypeNode = serializeTypeForDeclaration(parameterDeclaration, parameterType, parameterSymbol, true)
        var modifiers: NodeList = .none
        if !ctx.flags.has(.omitParameterModifiers) && preserveModifierFlags && parameterDeclaration.exists && canHaveModifiers(parameterDeclaration) {
            let originals = parameterDeclaration.modifiers.nodes.filtered(isModifier)
            let clones = originals.mapped({ node in e.clone(node) })
            if !clones.isEmpty {
                modifiers = f.makeModifierList(clones)
            }
        }
        let isRest = parameterDeclaration.exists && isRestParameter(parameterDeclaration) || parameterSymbol.checkFlags.has(.restParameter)
        var dotDotDotToken: Node = .none
        if isRest {
            dotDotDotToken = f.makeToken(.dotDotDotToken)
        }
        let name = parameterToParameterDeclarationName(parameterSymbol, parameterDeclaration)
        let isOptional = parameterDeclaration.exists && ch.isOptionalParameter(parameterDeclaration) || parameterSymbol.checkFlags.has(.optionalParameter)
        var questionToken: Node = .none
        if isOptional {
            questionToken = f.makeToken(.questionToken)
        }
        let parameterNode = f.makeParameterDeclaration(modifiers: modifiers, dotDotDotToken: dotDotDotToken, name: name, questionToken: questionToken, type: parameterTypeNode, initializer: .none)
        ctx.approximateLength += parameterSymbol.name.count + 3
        return parameterNode
    }

    func parameterToParameterDeclarationName(_ parameterSymbol: Symbol, _ parameterDeclaration: Node) -> Node {
        if parameterDeclaration.isNone || parameterDeclaration.name.isNone {
            return newIdentifier(parameterSymbol.name, parameterSymbol)
        }
        let name = parameterDeclaration.name
        switch name.kind {
        case .identifier:
            let cloned = e.deepClone(name)
            e.setEmitFlags(cloned, .noAsciiEscaping)
            idToSymbol[cloned] = parameterSymbol
            return cloned
        case .qualifiedName:
            let cloned = e.deepClone(name.asQualifiedName.right)
            e.setEmitFlags(cloned, .noAsciiEscaping)
            idToSymbol[cloned] = parameterSymbol
            return cloned
        default:
            return cloneBindingName(name)
        }
    }

    func cloneBindingName(_ node: Node) -> Node {
        if node.kind == .computedPropertyName && ch.isLateBindableName(node) {
            trackComputedName(node.expression, ctx.enclosingDeclaration)
        }
        var visited = NodeVisitor(e, cloneBindingName).visitEachChild(node)
        if visited.kind == .bindingElement {
            let bindingElement = visited.asBindingElement
            visited = e.update(bindingElement) { $0.initializer = .none }
        }
        if !nodeIsSynthesized(visited) {
            visited = e.deepClone(visited)
        }
        e.setEmitFlags(visited, .singleLine | .noAsciiEscaping)
        return visited
    }

    func serializeTypeForExpression(_ expr: Node) -> Node {
        // !!! TODO: shim, add node reuse
        let t = ch.instantiateType(ch.getWidenedType(ch.getRegularTypeOfExpression(expr)), ctx.mapper)
        return typeToTypeNode(t)
    }

    func serializeInferredReturnTypeForSignature(_ signature: Signature, _ returnType: Type) -> Node {
        let oldSuppressReportInferenceFallback = ctx.suppressReportInferenceFallback
        ctx.suppressReportInferenceFallback = true
        let typePredicate = ch.getTypePredicateOfSignature(signature)
        var returnTypeNode: Node = .none
        if typePredicate.exists {
            var predicate: TypePredicate = .none
            if ctx.mapper.exists {
                predicate = ch.instantiateTypePredicate(typePredicate, ctx.mapper)
            } else {
                predicate = typePredicate
            }
            returnTypeNode = typePredicateToTypePredicateNodeHelper(predicate)
        } else {
            returnTypeNode = typeToTypeNode(returnType)
        }
        ctx.suppressReportInferenceFallback = oldSuppressReportInferenceFallback
        return returnTypeNode
    }

    func typePredicateToTypePredicateNodeHelper(_ typePredicate: TypePredicate) -> Node {
        var assertsModifier: Node = .none
        if typePredicate.kind == .assertsThis || typePredicate.kind == .assertsIdentifier {
            assertsModifier = f.makeToken(.assertsKeyword)
        } else {
            assertsModifier = .none
        }
        var parameterName: Node = .none
        if typePredicate.kind == .identifier || typePredicate.kind == .assertsIdentifier {
            parameterName = newIdentifier(typePredicate.parameterName, .none)
            e.setEmitFlags(parameterName, .noAsciiEscaping)
        } else {
            parameterName = f.makeThisTypeNode()
        }
        var typeNode: Node = .none
        if typePredicate.type.exists {
            typeNode = typeToTypeNode(typePredicate.type)
        }
        return f.makeTypePredicateNode(assertsModifier: assertsModifier, parameterName: parameterName, type: typeNode)
    }

    func signatureToSignatureDeclarationHelper(_ signature: Signature, _ kind: Kind, _ options: SignatureOptions) -> Node {
        var typeParameters: Slice<Node> = .none
        var typeArguments: Slice<Node> = .none
        let (expandedParams, cleanup) = enterSignatureScope(signature)
        ctx.approximateLength += 3
        // Usually a signature contributes a few more characters than this, but 3 is the minimum
        if ctx.flags.has(.writeTypeArgumentsOfSignature) && signature.target.exists && signature.mapper.exists && !signature.target.typeParameters.isEmpty {
            for parameter in signature.target.typeParameters {
                typeArguments.append(typeToTypeNode(ch.instantiateType(parameter, signature.mapper)))
            }
        } else {
            for parameter in signature.typeParameters {
                typeParameters.append(typeParameterToDeclaration(parameter))
            }
        }
        let restoreFlags = saveRestoreFlags()
        ctx.flags &= ~.suppressAnyReturnType
        // If the expanded parameter list had a variadic in a non-trailing position, don't expand it
        var parameters = (expandedParams.some({ p in p != expandedParams[expandedParams.count - 1] && p.checkFlags.has(.restParameter) }) ? signature.parameters : expandedParams).mapped({ parameter in symbolToParameterDeclaration(parameter, kind == .constructor) })
        var thisParameter: Node = .none
        if ctx.flags.has(.omitThisParameter) {
            thisParameter = .none
        } else {
            thisParameter = tryGetThisParameterDeclaration(signature)
        }
        if thisParameter.exists {
            parameters = .of(thisParameter).appending(contentsOf: parameters)
        }
        restoreFlags()
        var returnTypeNode = serializeReturnTypeForSignature(signature, true)
        var modifiers: Slice<Node> = .none
        modifiers = options.modifiers
        if (kind == .constructorType) && signature.flags.has(.abstract) {
            let flags = modifiersToFlags(modifiers)
            modifiers = createModifiersFromModifierFlags(flags | .abstract, { f.makeModifier($0) })
        }
        let paramList = f.makeNodeList(parameters)
        var typeParamList: NodeList = .none
        if !typeParameters.isEmpty {
            typeParamList = f.makeNodeList(typeParameters)
        }
        var modifierList: NodeList = .none
        if !modifiers.isEmpty {
            modifierList = f.makeModifierList(modifiers)
        }
        var name: Node = .none
        name = options.name
        if name.isNone {
            name = f.makeIdentifier(text: Text.none)
        }
        var node: Node = .none
        if kind == .callSignature {
            node = f.makeCallSignatureDeclaration(typeParameters: typeParamList, parameters: paramList, type: returnTypeNode)
        } else if kind == .constructSignature {
            node = f.makeConstructSignatureDeclaration(typeParameters: typeParamList, parameters: paramList, type: returnTypeNode)
        } else if kind == .methodSignature {
            var questionToken: Node = .none
            questionToken = options.questionToken
            node = f.makeMethodSignatureDeclaration(modifiers: modifierList, name: name, postfixToken: questionToken, typeParameters: typeParamList, parameters: paramList, type: returnTypeNode)
        } else if kind == .methodDeclaration {
            node = f.makeMethodDeclaration(modifiers: modifierList, asteriskToken: .none, name: name, postfixToken: .none, typeParameters: typeParamList, parameters: paramList, type: returnTypeNode, fullSignature: .none, body: .none)
        } else if kind == .constructor {
            node = f.makeConstructorDeclaration(modifiers: modifierList, typeParameters: .none, parameters: paramList, type: .none, fullSignature: .none, body: .none)
        } else if kind == .getAccessor {
            node = f.makeGetAccessorDeclaration(modifiers: modifierList, name: name, typeParameters: .none, parameters: paramList, type: returnTypeNode, fullSignature: .none, body: .none)
        } else if kind == .setAccessor {
            node = f.makeSetAccessorDeclaration(modifiers: modifierList, name: name, typeParameters: .none, parameters: paramList, type: .none, fullSignature: .none, body: .none)
        } else if kind == .indexSignature {
            node = f.makeIndexSignatureDeclaration(modifiers: modifierList, parameters: paramList, type: returnTypeNode)
        } else if kind == .functionType {
            // !!! JSDoc Support
            // case kind == ast.KindJSDocFunctionType:
            // 	node = b.f.NewJSDocFunctionType(parameters, returnTypeNode)
            if returnTypeNode.isNone {
                returnTypeNode = f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: Text.none), typeArguments: .none)
            }
            node = f.makeFunctionTypeNode(typeParameters: typeParamList, parameters: paramList, type: returnTypeNode)
        } else if kind == .constructorType {
            if returnTypeNode.isNone {
                returnTypeNode = f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: Text.none), typeArguments: .none)
            }
            node = f.makeConstructorTypeNode(modifiers: modifierList, typeParameters: typeParamList, parameters: paramList, type: returnTypeNode)
        } else if kind == .functionDeclaration {
            // TODO: assert name is Identifier
            node = f.makeFunctionDeclaration(modifiers: modifierList, asteriskToken: .none, name: name, typeParameters: typeParamList, parameters: paramList, type: returnTypeNode, fullSignature: .none, body: .none)
        } else if kind == .functionExpression {
            // TODO: assert name is Identifier
            node = f.makeFunctionExpression(modifiers: modifierList, asteriskToken: .none, name: name, typeParameters: typeParamList, parameters: paramList, type: returnTypeNode, fullSignature: .none, body: f.makeBlock(statements: f.makeNodeList(Slice<Node>.empty), multiLine: false))
        } else if kind == .arrowFunction {
            node = f.makeArrowFunction(modifiers: modifierList, typeParameters: typeParamList, parameters: paramList, type: returnTypeNode, fullSignature: .none, equalsGreaterThanToken: .none, body: f.makeBlock(statements: f.makeNodeList(Slice<Node>.empty), multiLine: false))
        } else {
            fatalError("Unhandled kind in signatureToSignatureDeclarationHelper")
        }
        if !typeArguments.isEmpty {
            // The printer shows these in place of the type parameters.
            e.setDisplayTypeArguments(node, f.makeNodeList(typeArguments))
        }
        cleanup()
        return node
    }

    func tryGetThisParameterDeclaration(_ signature: Signature) -> Node {
        if signature.thisParameter.exists {
            return symbolToParameterDeclaration(signature.thisParameter, false)
        }
        if signature.declaration.exists && signature.declaration.isInJavaScriptFile {
            // !!! JSDoc Support
            // thisTag := getJSDocThisTag(signature.declaration)
            // if (thisTag && thisTag.typeExpression) {
            // 	return factory.createParameterDeclaration(
            // 		/*modifiers*/ undefined,
            // 		/*dotDotDotToken*/ undefined,
            // 		"this",
            // 		/*questionToken*/ undefined,
            // 		typeToTypeNodeHelper(getTypeFromTypeNode(context, thisTag.typeExpression), context),
            // 	);
            // }
        }
        return .none
    }

    /**
    * Serializes the return type of the signature by first trying to use the syntactic printer if possible and falling back to the checker type if not.
     */
    func serializeReturnTypeForSignature(_ signature: Signature, _ tryReuse: Bool) -> Node {
        let suppressAny = ctx.flags.has(.suppressAnyReturnType)
        let restoreFlags = saveRestoreFlags()
        if suppressAny {
            ctx.flags &= ~.suppressAnyReturnType  // suppress only toplevel `any`s
        }
        var returnTypeNode: Node = .none
        var returnType: Type = .none
        if signature.declaration.exists && !nodeIsSynthesized(signature.declaration) {
            let symbol = ch.getSymbolOfDeclaration(signature.declaration)
            var ok: Bool = false
            (returnType, ok) = ctx.enclosingSymbolTypes.lookup(symbol)
            if !ok || returnType.isNone {
                returnType = ch.instantiateType(ch.getReturnTypeOfSignature(signature), ctx.mapper)
            }
        } else {
            returnType = ch.getReturnTypeOfSignature(signature)
        }
        if !(suppressAny && isTypeAny(returnType)) {
            if !isActivelyExpanding() && tryReuse && ctx.enclosingDeclaration.exists && signature.declaration.exists && !nodeIsSynthesized(signature.declaration) {
                let declarationSymbol = ch.getSymbolOfDeclaration(signature.declaration)
                let restore = addSymbolTypeToContext(declarationSymbol, returnType)
                var pt: PseudoType? = pc.getReturnTypeOfSignature(signature.declaration)
                if let known = pt, pseudoTypeEquivalentToType(known, returnType, false, !ctx.suppressReportInferenceFallback) {
                    // Also verify the pseudo type captures any inferred type predicate, not just the boolean return type.
                    // The pseudochecker is unaware of inferred type predicates, so it produces boolean where
                    // the checker infers e.g. `x is string`.
                    let typePredicate = ch.getTypePredicateOfSignature(signature)
                    if typePredicate.exists && !pseudoReturnTypeMatchesPredicate(known, typePredicate) {
                        if !ctx.suppressReportInferenceFallback {
                            ctx.tracker.reportInferenceFallback(signature.declaration)
                        }
                        pt = nil
                    }
                    if let pt {
                        // !!! TODO: If annotated type node is a reference with insufficient type arguments, we should still fall back to type serialization
                        // see: canReuseTypeNodeAnnotation in strada for context
                        returnTypeNode = pseudoTypeToNodeWithCheckerFallback(pt, returnType)
                    }
                }
                restore()
            }
            if returnTypeNode.isNone {
                returnTypeNode = serializeInferredReturnTypeForSignature(signature, returnType)
            }
        }
        if returnTypeNode.isNone && !suppressAny {
            returnTypeNode = f.makeKeywordTypeNode(.anyKeyword)
        }
        restoreFlags()
        return returnTypeNode
    }

    func isTriviallySerializableComputedName(_ e: Node) -> Bool {
        let shapeGood = e.exists && e.name.exists && e.name.kind == .computedPropertyName && isEntityNameExpression(e.name.expression)
        if !shapeGood {
            return false
        }
        return ch.isEntityNameVisible(e.name.expression, ctx.enclosingDeclaration, false).accessibility == .accessible
    }

    func indexInfoToObjectComputedNamesOrSignatureDeclaration(_ indexInfo: IndexInfo, _ typeNode: Node) -> Slice<Node> {
        if !indexInfo.components.isEmpty {
            // Index info is derived from object or class computed property names (plus explicit named members) - we can clone those instead of writing out the result computed index signature
            let allComponentComputedNamesSerializable = ctx.enclosingDeclaration.exists && indexInfo.components.every(isTriviallySerializableComputedName)
            if allComponentComputedNamesSerializable {
                // Only use computed name serialization form if all components are visible and take the `a.b.c` form
                let newComponents = indexInfo.components.filtered({ (c: Node) -> Bool in
                    // skip late bound props that contribute to the index signature - they'll be created by property creation anyway
                    return !ch.hasLateBindableName(c)
                })
                var bailed = false
                let results = newComponents.mapped({ (e: Node) -> Node in
                    let name = reuseNode(e.name)
                    if name.exists {
                        // Still need to track visibility even if we've already checked it to paint references as used
                        trackComputedName(e.name.expression, ctx.enclosingDeclaration)
                        var mods: NodeList = .none
                        if indexInfo.isReadonly {
                            mods = f.makeModifierList(.of(f.makeModifier(.readonlyKeyword)))
                        }
                        var postfixToken: Node = .none
                        if e.postfixToken.exists {
                            postfixToken = self.e.clone(e.postfixToken)
                        }
                        var currentTypeNode: Node = .none
                        if typeNode.exists {
                            currentTypeNode = self.e.deepClone(typeNode)
                        } else {
                            currentTypeNode = typeToTypeNode(ch.getTypeOfSymbol(e.symbol))
                        }
                        let sig = f.makePropertySignatureDeclaration(modifiers: mods, name: name, postfixToken: postfixToken, type: currentTypeNode, initializer: .none)
                        sig.loc = e.loc
                        return sig
                    }
                    bailed = true
                    return .none
                })
                if !bailed {
                    return results
                }
            }
        }
        return .of(indexInfoToIndexSignatureDeclarationHelper(indexInfo, typeNode))
    }

    func indexInfoToIndexSignatureDeclarationHelper(_ indexInfo: IndexInfo, _ typeNode: Node) -> Node {
        var typeNode = typeNode
        let name = getNameFromIndexInfo(indexInfo)
        let indexerTypeNode = typeToTypeNode(indexInfo.keyType)
        let indexingParameter = f.makeParameterDeclaration(modifiers: .none, dotDotDotToken: .none, name: newIdentifier(name, .none), questionToken: .none, type: indexerTypeNode, initializer: .none)
        if typeNode.isNone {
            if indexInfo.valueType.isNone {
                typeNode = f.makeKeywordTypeNode(.anyKeyword)
            } else {
                typeNode = typeToTypeNode(indexInfo.valueType)
            }
        }
        if indexInfo.valueType.isNone && !ctx.flags.has(.allowEmptyIndexInfoType) {
            ctx.encounteredError = true
        }
        ctx.approximateLength += name.count + 4
        var modifiers: NodeList = .none
        if indexInfo.isReadonly {
            ctx.approximateLength += 9
            modifiers = f.makeModifierList(.of(f.makeModifier(.readonlyKeyword)))
        }
        return f.makeIndexSignatureDeclaration(modifiers: modifiers, parameters: f.makeNodeList(.of(indexingParameter)), type: typeNode)
    }

    /**
    * Unlike `typeToTypeNodeHelper`, this handles setting up the `AllowUniqueESSymbolType` flag
    * so a `unique symbol` is returned when appropriate for the input symbol, rather than `typeof sym`
    * @param declaration - The preferred declaration to pull existing type nodes from (the symbol will be used as a fallback to find any annotated declaration)
    * @param type - The type to write; an existing annotation must match this type if it's used, otherwise this is the type serialized as a new type node
    * @param symbol - The symbol is used both to find an existing annotation if declaration is not provided, and to determine if `unique symbol` should be printed
     */
    func serializeTypeForDeclaration(_ declaration: Node, _ t: Type, _ symbol: Symbol, _ tryReuse: Bool) -> Node {
        var declaration = declaration
        var t = t
        var symbol = symbol
        if declaration.isNone {
            if symbol.exists {
                declaration = symbol.valueDeclaration
                if declaration.isNone {
                    // TODO: prefer annotated declarations like in strada (but does this ever even matter in practice? All callers should supply a declaration!)
                    declaration = symbol.declarationList.first
                }
            }
        }
        if symbol.isNone {
            symbol = ch.getSymbolOfDeclaration(declaration)
        }
        if t.isNone {
            if symbol.isNone {
                if isVariableLike(declaration) {
                    t = ch.getTypeForVariableLikeDeclaration(declaration, false, .normal)
                } else {
                    t = ch.errorType
                }
            } else {
                t = ctx.enclosingSymbolTypes[symbol] ?? .none
                if t.isNone {
                    if symbol.flags.has(.accessor) && declaration.kind == .setAccessor {
                        t = ch.instantiateType(ch.getWriteTypeOfSymbol(symbol), ctx.mapper)
                    } else if symbol.exists && (!symbol.flags.has(.typeLiteral | .signature)) {
                        t = ch.instantiateType(ch.getWidenedLiteralType(ch.getTypeOfSymbol(symbol)), ctx.mapper)
                    } else {
                        t = ch.errorType
                    }
                }
            }
        }
        let requiresAddingUndefined = declaration.exists && (declaration.kind == .parameter || declaration.kind == .propertySignature || declaration.kind == .propertyDeclaration) && ch.requiresAddingImplicitUndefined(declaration, symbol, ctx.enclosingDeclaration)
        let addUndefinedForParameter = requiresAddingUndefined && (declaration.kind == .parameter)
        if addUndefinedForParameter {
            t = ch.getOptionalType(t, false)
        }
        let restoreFlags = saveRestoreFlags()
        if t.flags.has(.uniqueESSymbol) && t.symbol == symbol && (ctx.enclosingDeclaration.isNone || symbol.declarationList.some({ d in d.sourceFile == ctx.enclosingFile })) {
            ctx.flags |= .allowUniqueESSymbolType
        }
        var result: Node = .none
        var reportedInferenceFallback: Bool = false
        // !!! expandable hover support
        if !isActivelyExpanding() && tryReuse && ctx.enclosingDeclaration.exists && declaration.exists && (isAccessor(declaration) || (hasInferredType(declaration) && !nodeIsSynthesized(declaration) && !t.objectFlags.has(.requiresWidening))) {
            var remove: (() -> Void)!
            if symbol.exists {
                remove = addSymbolTypeToContext(symbol, t)
            }
            var pt: PseudoType
            if isAccessor(declaration) {
                pt = pc.getTypeOfAccessor(declaration)
            } else {
                pt = pc.getTypeOfDeclaration(declaration)
            }
            if (pt == nil || pt.kind == .noResult) && declaration.kind == .binaryExpression && symbol.exists {
                if case let decl = symbol.declarationList.find(hasTypeAnnotation), decl.exists {
                    // Binary expressions have a first-in-wins type annotation system. The first one with an annotation supplies the type for the rest.
                    pt = pc.getTypeOfDeclaration(decl)
                }
            }
            let reportErrors = !ctx.suppressReportInferenceFallback
            if pseudoTypeEquivalentToType(pt, t, !requiresAddingUndefined && (declaration.kind == .parameter || declaration.kind == .propertySignature || declaration.kind == .propertyDeclaration) && isOptionalDeclaration(declaration), reportErrors) {
                // !!! TODO: If annotated type node is a reference with insufficient type arguments, we should still fall back to type serialization
                // see: canReuseTypeNodeAnnotation in strada for context
                let ptt = pseudoTypeToType(pt)
                if ptt.exists && requiresAddingUndefined && containsNonMissingUndefinedType(ch, t) && !containsNonMissingUndefinedType(ch, ptt) {
                    pt = PseudoTypeUnion(.of(pt, pseudoTypeUndefined))
                }
                result = pseudoTypeToNodeWithCheckerFallback(pt, t)
            } else {
                // Equivalence failed; if errors from inferred-with-errors pseudo types were
                // reported, note it so we can suppress nested errors during the fallback
                // typeToTypeNode serialization (mirroring the suppression that
                // pseudoTypeToNodeWithCheckerFallback provides).
                reportedInferenceFallback = reportErrors && pt.kind == .inferred && !pt.asPseudoTypeInferred().errorNodes.isEmpty
                var shouldAddUndefined = false
                if requiresAddingUndefined {
                    if case let ptt = pseudoTypeToType(pt), ptt.exists {
                        shouldAddUndefined = !containsNonMissingUndefinedType(ch, ptt)
                    } else {
                        shouldAddUndefined = !couldAlreadyReferToUndefinedType(pt)
                    }
                }
                if shouldAddUndefined {
                    pt = PseudoTypeUnion(.of(pt, pseudoTypeUndefined))
                    if pseudoTypeEquivalentToType(pt, t, false, reportErrors) {
                        result = pseudoTypeToNodeWithCheckerFallback(pt, t)
                        reportedInferenceFallback = false
                    }
                }
            }
            if remove != nil {
                remove()
            }
        }
        if result.isNone {
            if reportedInferenceFallback {
                let oldSuppress = ctx.suppressReportInferenceFallback
                ctx.suppressReportInferenceFallback = true
                result = typeToTypeNode(t)
                ctx.suppressReportInferenceFallback = oldSuppress
            } else {
                result = typeToTypeNode(t)
            }
        }
        restoreFlags()
        if result.isNone {
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        return result
    }

    func shouldUsePlaceholderForProperty(_ propertySymbol: Symbol) -> Bool {
        // Reverse mapped type placeholders are for display, not declaration emit.
        if !ctx.flags.has(.allowAnonymousIdentifier) {
            return false
        }
        // Use placeholders for reverse mapped types we've either
        // (1) already descended into, or
        // (2) are nested reverse mappings within a mapping over a non-anonymous type, or
        // (3) are deeply nested properties that originate from the same mapped type.
        // Condition (2) is a restriction mostly just to
        // reduce the blowup in printback size from doing, eg, a deep reverse mapping over `Window`.
        // Since anonymous types usually come from expressions, this allows us to preserve the output
        // for deep mappings which likely come from expressions, while truncating those parts which
        // come from mappings over library functions.
        // Condition (3) limits printing of possibly infinitely deep reverse mapped types.
        if !propertySymbol.checkFlags.has(.reverseMapped) {
            return false
        }
        // (1)
        if ctx.reverseMappedStack.contains(propertySymbol) {
            return true
        }
        // (2)
        if !ctx.reverseMappedStack.isEmpty {
            let last = ctx.reverseMappedStack[ctx.reverseMappedStack.count - 1]
            if ch.reverseMappedSymbolLinks.has(last) {
                let links = ch.reverseMappedSymbolLinks.tryGet(last)
                let propertyType = links.propertyType
                if propertyType.exists && !propertyType.objectFlags.has(.anonymous) {
                    return true
                }
            }
        }
        // (3) - we only inspect the last MAX_REVERSE_MAPPED_NESTING_INSPECTION_DEPTH elements of the
        // stack for approximate matches to catch tight infinite loops
        // TODO: Why? Reasoning lost to time. this could probably stand to be improved?
        if ctx.reverseMappedStack.count < NameLength.reverseMappedDepth {
            return false
        }
        if !ch.reverseMappedSymbolLinks.has(propertySymbol) {
            return false
        }
        let propertyLinks = ch.reverseMappedSymbolLinks.tryGet(propertySymbol)
        let propMappedType = propertyLinks.mappedType
        if propMappedType.isNone || propMappedType.symbol.isNone {
            return false
        }
        for i in 0..<ctx.reverseMappedStack.count {
            if i > NameLength.reverseMappedDepth {
                break
            }
            let prop = ctx.reverseMappedStack[ctx.reverseMappedStack.count - 1 - i]
            if ch.reverseMappedSymbolLinks.has(prop) {
                let links = ch.reverseMappedSymbolLinks.tryGet(prop)
                let mappedType = links.mappedType
                if mappedType.exists && mappedType.symbol == propMappedType.symbol {
                    return true
                }
            }
        }
        return false
    }

    func trackComputedName(_ accessExpression: Node, _ enclosingDeclaration: Node) {
        // get symbol of the first identifier of the entityName
        let firstIdentifier = getFirstIdentifier(accessExpression)
        let name = ch.resolveName(enclosingDeclaration, firstIdentifier.text, .value | .exportValue, nil, true, false)
        if name.exists {
            ctx.tracker.trackSymbol(name, enclosingDeclaration, .value)
        } else {
            // Name does not resolve at target location, track symbol at dest location (should be inaccessible)
            let fallback = ch.resolveName(firstIdentifier, firstIdentifier.text, .value | .exportValue, nil, true, false)
            if fallback.exists {
                ctx.tracker.trackSymbol(fallback, enclosingDeclaration, .value)
            }
        }
    }

    func createPropertyNameNodeForIdentifierOrLiteral(_ name: Text, _ singleQuote: Bool, _ stringNamed: Bool, _ isMethod: Bool, _ symbol: Symbol) -> Node {
        switch classifyPropertyName(name, stringNamed, isMethod) {
        case .identifier:
            return newIdentifier(name, symbol)
        case .numericLiteral:
            return f.makeNumericLiteral(text: name, tokenFlags: .none)
        default:
            return f.makeStringLiteral(text: name, tokenFlags: singleQuote ? .singleQuote : .none)
        }
    }

    func isStringNamed(_ d: Node) -> Bool {
        let name = getNameOfDeclaration(d)
        if name.isNone {
            return false
        }
        if name.kind == .computedPropertyName {
            let t = ch.checkExpression(name.expression)
            return t.flags.has(.stringLike)
        }
        if name.kind == .elementAccessExpression {
            let t = ch.checkExpression(name.asElementAccessExpression.argumentExpression)
            return t.flags.has(.stringLike)
        }
        return name.kind == .stringLiteral
    }

    func isSingleQuotedStringNamed(_ d: Node) -> Bool {
        let name = getNameOfDeclaration(d)
        return name.exists && name.kind == .stringLiteral && name.asStringLiteral.tokenFlags.has(.singleQuote)
    }

    func getPropertyNameNodeForSymbol(_ symbol: Symbol, _ enclosingDeclaration: Node) -> Node {
        // For hash-private names, clone the original private identifier from the declaration
        if symbol.valueDeclaration.exists {
            let declName = symbol.valueDeclaration.name
            if declName.exists && declName.kind == .privateIdentifier {
                return e.deepClone(declName)
            }
        }
        let stringNamed = !symbol.declarationList.isEmpty && symbol.declarationList.every(isStringNamed)
        let singleQuote = !symbol.declarationList.isEmpty && symbol.declarationList.every(isSingleQuotedStringNamed)
        let isMethod = symbol.flags.has(.method)
        let fromNameType = getPropertyNameNodeForSymbolFromNameType(symbol, enclosingDeclaration, singleQuote, stringNamed, isMethod)
        if fromNameType.exists {
            return fromNameType
        }
        var name = symbol.name
        let privateNamePrefix = Text(copying: [SymbolName.internalPrefix, UInt8(ascii: "#")])
        if name.hasPrefix(privateNamePrefix) {
            // symbol IDs are unstable - replace #nnn# with #private#
            name = name.dropFirst(privateNamePrefix.count)
            name = name.droppingDigits
            name = Text("__#private") + name
        }
        return createPropertyNameNodeForIdentifierOrLiteral(name, singleQuote, stringNamed, isMethod, symbol)
    }

    // See getNameForSymbolFromNameType for a stringy equivalent
    func getPropertyNameNodeForSymbolFromNameType(_ symbol: Symbol, _ enclosingDeclaration: Node, _ singleQuote: Bool, _ stringNamed: Bool, _ isMethod: Bool) -> Node {
        if !ch.valueSymbolLinks.has(symbol) {
            return .none
        }
        let nameType = ch.valueSymbolLinks.get(symbol).nameType
        if nameType.isNone {
            return .none
        }
        var enumEnclosingDeclaration = enclosingDeclaration
        if enumEnclosingDeclaration.isNone && ctx.enclosingFile.exists {
            enumEnclosingDeclaration = ctx.enclosingFile.node
        }
        if nameType.flags.has(.enumLiteral) {
            var enumSymbol = nameType.symbol.parent
            if enumSymbol.isNone {
                enumSymbol = nameType.symbol
            }
            if enumEnclosingDeclaration.exists && ch.isSymbolAccessibleByFlags(enumSymbol, enumEnclosingDeclaration, .value) {
                let saveEnclosingDeclaration = ctx.enclosingDeclaration
                ctx.enclosingDeclaration = enumEnclosingDeclaration
                let result = f.makeComputedPropertyName(expression: symbolToExpression(nameType.symbol, .value))
                ctx.enclosingDeclaration = saveEnclosingDeclaration
                return result
            }
        }
        if nameType.flags.has(.stringOrNumberLiteral) {
            var name: Text = .none
            switch nameType.value {
            case .number:
                name = Text(number: nameType.value.number)
            case .string:
                name = nameType.value.text
            default:
                break
            }
            if !isIdentifierText(name, .standard) && (stringNamed || !isNumericName(name)) {
                let node = f.makeStringLiteral(text: name, tokenFlags: singleQuote ? .singleQuote : .none)
                return node
            }
            if isNumericName(name) && name[0] == 0x2d {
                return f.makeComputedPropertyName(expression: f.makePrefixUnaryExpression(operatorKind: .minusToken, operand: f.makeNumericLiteral(text: name.dropFirst(1), tokenFlags: .none)))
            }
            return createPropertyNameNodeForIdentifierOrLiteral(name, singleQuote, stringNamed, isMethod, symbol)
        }
        if nameType.flags.has(.uniqueESSymbol) {
            // The reference was tracked in the destination scope by trackComputedName.
            // Reconstructing its spelling in the source scope must not paint that scope's declarations visible.
            return f.makeComputedPropertyName(expression: symbolToExpressionWorker(nameType.symbol, .value))
        }
        return .none
    }

    func addPropertyToElementList(_ propertySymbol: Symbol, _ typeElements: Slice<Node>) -> Slice<Node> {
        var typeElements = typeElements
        let propertyIsReverseMapped = propertySymbol.checkFlags.has(.reverseMapped)
        var propertyType: Type = .none
        if shouldUsePlaceholderForProperty(propertySymbol) {
            propertyType = ch.anyType
        } else {
            propertyType = ch.getNonMissingTypeOfSymbol(propertySymbol)
        }
        let saveEnclosingDeclaration = ctx.enclosingDeclaration
        ctx.enclosingDeclaration = .none
        if isLateBoundName(propertySymbol.name) {
            if !propertySymbol.declarationList.isEmpty {
                let decl = propertySymbol.declarationList[0]
                if ch.hasLateBindableName(decl) {
                    if decl.kind == .binaryExpression {
                        let name = getNameOfDeclaration(decl)
                        if name.exists && name.kind == .elementAccessExpression && isPropertyAccessEntityNameExpression(name.asElementAccessExpression.argumentExpression, false) {
                            trackComputedName(name.asElementAccessExpression.argumentExpression, saveEnclosingDeclaration)
                        }
                    } else {
                        trackComputedName(decl.name.expression, saveEnclosingDeclaration)
                    }
                }
            } else {
                ctx.tracker.reportNonSerializableProperty(ch.symbolToString(propertySymbol))
            }
        }
        if propertySymbol.valueDeclaration.exists {
            ctx.enclosingDeclaration = propertySymbol.valueDeclaration
        } else if !propertySymbol.declarationList.isEmpty && propertySymbol.declarationList[0].exists {
            ctx.enclosingDeclaration = propertySymbol.declarationList[0]
        } else {
            ctx.enclosingDeclaration = saveEnclosingDeclaration
        }
        let propertyName = getPropertyNameNodeForSymbol(propertySymbol, saveEnclosingDeclaration)
        ctx.enclosingDeclaration = saveEnclosingDeclaration
        ctx.approximateLength += symbolName(propertySymbol).count + 1
        if propertySymbol.flags.has(.accessor) {
            let writeType = ch.getWriteTypeOfSymbol(propertySymbol)
            if !ch.isErrorType(propertyType) && !ch.isErrorType(writeType) {
                let propDeclaration = getDeclarationOfKind(propertySymbol, .propertyDeclaration)
                if propertyType != writeType || propertySymbol.parent.exists && propertySymbol.parent.flags.has(.class) && propDeclaration.isNone {
                    let symbolMapper = ch.valueSymbolLinks.get(propertySymbol).mapper
                    if case let getterDeclaration = getDeclarationOfKind(propertySymbol, .getAccessor), getterDeclaration.exists {
                        var getterSignature = ch.getSignatureFromDeclaration(getterDeclaration)
                        if symbolMapper.exists {
                            getterSignature = ch.instantiateSignature(getterSignature, symbolMapper)
                        }
                        let getter = signatureToSignatureDeclarationHelper(getterSignature, .getAccessor, SignatureOptions(name: propertyName))
                        typeElements.append(getter)
                    }
                    if case let setterDeclaration = getDeclarationOfKind(propertySymbol, .setAccessor), setterDeclaration.exists {
                        var setterSignature = ch.getSignatureFromDeclaration(setterDeclaration)
                        if symbolMapper.exists {
                            setterSignature = ch.instantiateSignature(setterSignature, symbolMapper)
                        }
                        let setter = signatureToSignatureDeclarationHelper(setterSignature, .setAccessor, SignatureOptions(name: propertyName))
                        typeElements.append(setter)
                    }
                    return typeElements
                } else if (propertySymbol.parent.exists && propertySymbol.parent.flags.has(.class) && propDeclaration.exists && propDeclaration.modifiers.nodes.find({ m in m.kind == .accessorKeyword }).exists) {
                    let fakeGetterSignature = ch.newSignature(.none, .none, .none, .none, .none, propertyType, .none, 0)
                    let fakeGetterDeclaration = signatureToSignatureDeclarationHelper(fakeGetterSignature, .getAccessor, SignatureOptions(name: propertyName))
                    typeElements.append(fakeGetterDeclaration)
                    let setterParam = ch.newSymbol(.functionScopedVariable, Text("arg"))
                    ch.valueSymbolLinks.get(setterParam).resolvedType = writeType
                    let fakeSetterSignature = ch.newSignature(.none, .none, .none, .none, .of(setterParam), ch.voidType, .none, 0)
                    let fakeSetterDeclaration = signatureToSignatureDeclarationHelper(fakeSetterSignature, .setAccessor, SignatureOptions(name: propertyName))
                    typeElements.append(fakeSetterDeclaration)
                    return typeElements
                }
            }
        }
        var optionalToken: Node = .none
        if propertySymbol.flags.has(.optional) {
            optionalToken = f.makeToken(.questionToken)
        } else {
            optionalToken = .none
        }
        if propertySymbol.flags.has(.function | .method) && ch.getPropertiesOfObjectType(propertyType).isEmpty && !ch.isReadonlySymbol(propertySymbol) {
            let signatures = ch.getSignaturesOfType(ch.filterType(propertyType, { t in !t.flags.has(.undefined) }), .call)
            for signature in signatures {
                let methodDeclaration = signatureToSignatureDeclarationHelper(signature, .methodSignature, SignatureOptions(name: propertyName, questionToken: optionalToken))
                typeElements.append(methodDeclaration)
            }
            if !signatures.isEmpty || optionalToken.isNone {
                return typeElements
            }
        }
        var propertyTypeNode: Node = .none
        if shouldUsePlaceholderForProperty(propertySymbol) {
            propertyTypeNode = createElidedInformationPlaceholder()
        } else {
            if propertyIsReverseMapped {
                ctx.reverseMappedStack.append(propertySymbol)
            }
            if propertyType.exists {
                propertyTypeNode = serializeTypeForDeclaration(.none, propertyType, propertySymbol, true)
            } else {
                propertyTypeNode = f.makeKeywordTypeNode(.anyKeyword)
            }
            if propertyIsReverseMapped {
                ctx.reverseMappedStack = ctx.reverseMappedStack.prefix(ctx.reverseMappedStack.count - 1)
            }
        }
        var modifiers: NodeList = .none
        if ch.isReadonlySymbol(propertySymbol) {
            modifiers = f.makeModifierList(.of(f.makeModifier(.readonlyKeyword)))
            ctx.approximateLength += 9
        }
        let propertySignature = f.makePropertySignatureDeclaration(modifiers: modifiers, name: propertyName, postfixToken: optionalToken, type: propertyTypeNode, initializer: .none)
        typeElements.append(propertySignature)
        return typeElements
    }

    func createTypeNodesFromResolvedType(_ resolvedType: Type) -> NodeList {
        if checkTruncationLength() {
            if ctx.flags.has(.noTruncation) {
                let elem = f.makeNotEmittedTypeElement()
                return f.makeNodeList(.of(e.addSyntheticTrailingComment(elem, .multiLineCommentTrivia, Text("elided"), false)))
            }
            return f.makeNodeList(.of(f.makePropertySignatureDeclaration(modifiers: .none, name: f.makeIdentifier(text: Text("...")), postfixToken: .none, type: .none, initializer: .none)))
        }
        var typeElements: Slice<Node> = .none
        for signature in resolvedType.callSignatures {
            typeElements.append(signatureToSignatureDeclarationHelper(signature, .callSignature, SignatureOptions()))
        }
        for signature in resolvedType.constructSignatures {
            if signature.flags.has(.abstract) {
                continue
            }
            typeElements.append(signatureToSignatureDeclarationHelper(signature, .constructSignature, SignatureOptions()))
        }
        for info in resolvedType.indexInfos {
            var typeNode: Node = .none
            if resolvedType.objectFlags.has(.reverseMapped) && ctx.flags.has(.allowAnonymousIdentifier) {
                typeNode = createElidedInformationPlaceholder()
            }
            typeElements = typeElements.concatenated(with: indexInfoToObjectComputedNamesOrSignatureDeclaration(info, typeNode))
        }
        let properties = ch.properties(of: resolvedType)
        if properties.isEmpty {
            return f.makeNodeList(typeElements)
        }
        var i = 0
        for propertySymbol in properties {
            if ctx.maxExpansionDepth != -1 && propertySymbol.flags.has(.prototype) {
                continue
            }
            i += 1
            if ctx.flags.has(.writeClassExpressionAsTypeLiteral) {
                if propertySymbol.flags.has(.prototype) {
                    continue
                }
                if getDeclarationModifierFlagsFromSymbol(propertySymbol).has(.private | .protected) {
                    ctx.tracker.reportPrivateInBaseOfClassExpression(propertySymbol.name)
                }
                if isPrivateIdentifierSymbol(propertySymbol) {
                    ctx.tracker.reportPrivateInBaseOfClassExpression(symbolName(propertySymbol))
                }
            }
            if checkTruncationLength() && (i + 2 < properties.count - 1) {
                if ctx.flags.has(.noTruncation) {
                    typeElements[typeElements.count - 1] = e.addSyntheticTrailingComment(typeElements[typeElements.count - 1], .multiLineCommentTrivia, Text("... \(properties.count - i) more elided ..."), false)
                } else {
                    let text = Text("... \(properties.count - i) more ...")
                    typeElements.append(f.makePropertySignatureDeclaration(modifiers: .none, name: f.makeIdentifier(text: text), postfixToken: .none, type: .none, initializer: .none))
                }
                typeElements = addPropertyToElementList(properties[properties.count - 1], typeElements)
                break
            }
            typeElements = addPropertyToElementList(propertySymbol, typeElements)
        }
        if !typeElements.isEmpty {
            return f.makeNodeList(typeElements)
        } else {
            return .none
        }
    }

    func createTypeNodeFromObjectType(_ t: Type) -> Node {
        if ch.isGenericMappedType(t) || (t.objectFlags.has(.mapped) && t.containsError) {
            return createMappedTypeNodeFromType(t)
        }
        let resolved = ch.resolveStructuredTypeMembers(t)
        let callSigs = resolved.callSignatures
        let ctorSigs = resolved.constructSignatures
        if ch.properties(of: resolved).isEmpty && resolved.indexInfos.isEmpty {
            if callSigs.isEmpty && ctorSigs.isEmpty {
                ctx.approximateLength += 2
                let result = f.makeTypeLiteralNode(members: f.makeNodeList(Slice<Node>.empty))
                e.setEmitFlags(result, .singleLine)
                return result
            }
            if callSigs.count == 1 && ctorSigs.isEmpty {
                let signature = callSigs[0]
                let signatureNode = signatureToSignatureDeclarationHelper(signature, .functionType, SignatureOptions())
                return signatureNode
            }
            if ctorSigs.count == 1 && callSigs.isEmpty {
                let signature = ctorSigs[0]
                let signatureNode = signatureToSignatureDeclarationHelper(signature, .constructorType, SignatureOptions())
                return signatureNode
            }
        }
        let abstractSignatures = ctorSigs.filtered({ signature in signature.flags.has(.abstract) })
        if !abstractSignatures.isEmpty {
            var types = abstractSignatures.mapped({ s in ch.getOrCreateTypeFromSignature(s) })
            // count the number of type elements excluding abstract constructors
            let typeElementCount = callSigs.count + (ctorSigs.count - abstractSignatures.count) + resolved.indexInfos.count + (ctx.flags.has(.writeClassExpressionAsTypeLiteral) ? ch.properties(of: resolved).countWhere({ p in !p.flags.has(.prototype) }) : ch.properties(of: resolved).count)
            // don't include an empty object literal if there were no other static-side
            // properties to write, i.e. `abstract class C { }` becomes `abstract new () => {}`
            // and not `(abstract new () => {}) & {}`
            if typeElementCount != 0 {
                // create a copy of the object type without any abstract construct signatures.
                types.append(getResolvedTypeWithoutAbstractConstructSignatures(resolved))
            }
            return typeToTypeNode(ch.getIntersectionType(types))
        }
        let restoreFlags = saveRestoreFlags()
        ctx.flags |= .inObjectTypeLiteral
        let members = createTypeNodesFromResolvedType(resolved)
        restoreFlags()
        let typeLiteralNode = f.makeTypeLiteralNode(members: members)
        ctx.approximateLength += 2
        e.setEmitFlags(typeLiteralNode, ctx.flags.has(.multilineObjectLiterals) ? .none : .singleLine)
        return typeLiteralNode
    }

    func shouldWriteTypeOfFunctionSymbol(_ symbol: Symbol, _ typeId: Int) -> (Bool, Symbol) {
        var symbol = symbol
        // `typeof C.name` can only be written when the member name is a valid identifier
        let isStaticMethodSymbol = symbol.flags.has(.method) && isIdentifierText(symbol.name, .standard) && symbol.declarationList.some({ declaration in isStatic(declaration) && !ch.isLateBindableIndexSignature(getNameOfDeclaration(declaration)) })
        var isNonLocalFunctionSymbol = false
        var isFunctionExpressionSymbol = false
        if symbol.flags.has(.function) {
            if symbol.parent.exists {
                isNonLocalFunctionSymbol = true
            } else {
                for declaration in symbol.declarationList {
                    if declaration.parent.kind == .sourceFile || declaration.parent.kind == .moduleBlock {
                        isNonLocalFunctionSymbol = true
                        break
                    }
                    if isFunctionExpressionOrArrowFunction(declaration) && declaration.parent.kind == .variableDeclaration && declaration.parent.parent.kind == .variableDeclarationList && declaration.parent.parent.parent.kind == .variableStatement && declaration.parent.parent.parent.parent.exists && (declaration.parent.parent.parent.parent.kind == .sourceFile || declaration.parent.parent.parent.parent.kind == .moduleBlock) {
                        isNonLocalFunctionSymbol = true
                        isFunctionExpressionSymbol = true
                        break
                    }
                }
            }
        }
        if isStaticMethodSymbol || isNonLocalFunctionSymbol {
            if isFunctionExpressionSymbol && symbol.valueDeclaration.exists && symbol.valueDeclaration.parent.exists && symbol.valueDeclaration.parent != ctx.enclosingDeclaration {
                symbol = ch.getMergedSymbol(symbol.valueDeclaration.parent.symbol)
            }
            // typeof is allowed only for static/non local functions
            return ((ctx.flags.has(.useTypeOfFunction) || ctx.visitedTypes.contains(typeId)) && (!ctx.flags.has(.useStructuralFallback) || ch.isValueSymbolAccessible(symbol, ctx.enclosingDeclaration)), symbol)  // And the build is going to succeed without visibility error or there is no structural fallback allowed
        }
        return (false, symbol)
    }

    func createAnonymousTypeNode(_ t: Type) -> Node {
        return createAnonymousTypeNodeEx(t, false, false)
    }

    func shouldEmitTypeOfSymbol(_ forceExpansion: Bool, _ forceClassExpansion: Bool, _ isInstanceType: SymbolFlags, _ symbol: Symbol, _ typeId: Int) -> (Bool, Symbol) {
        if forceExpansion {
            return (false, symbol)
        }
        let nonFunctionResult = symbol.flags.has(.class) && !forceClassExpansion && ch.getBaseTypeVariableOfClass(symbol).isNone && !(symbol.valueDeclaration.exists && symbol.valueDeclaration.isClassLike && ctx.flags.has(.writeClassExpressionAsTypeLiteral) && (!(symbol.valueDeclaration.kind == .classDeclaration) || ch.isSymbolAccessible(symbol, ctx.enclosingDeclaration, isInstanceType, false).accessibility != .accessible)) || symbol.flags.has(.enum | .valueModule)
        if nonFunctionResult {
            return (true, symbol)
        }
        return shouldWriteTypeOfFunctionSymbol(symbol, typeId)
    }

    func createAnonymousTypeNodeEx(_ t: Type, _ forceClassExpansion: Bool, _ forceExpansion: Bool) -> Node {
        let typeId = t.id
        var symbol = t.symbol
        if symbol.exists {
            let isInstantiationExpressionType = t.objectFlags.has(.instantiationExpressionType)
            if isInstantiationExpressionType {
                let instantiationExpressionType = t
                let existing = instantiationExpressionType.node
                //  instantiationExpressionType.node is unreliable for constituents of unions and intersections.
                // declare const Err: typeof ErrImpl & (<T>() => T);
                // type ErrAlias<U> = typeof Err<U>;
                // declare const e: ErrAlias<number>;
                // ErrAlias<number> = typeof Err<number> = typeof ErrImpl & (<number>() => number)
                // The problem is each constituent of the intersection will be associated with typeof Err<number>
                // And when extracting a type for typeof ErrImpl from typeof Err<number> does not make sense.
                if existing.kind == .typeQuery && getTypeFromTypeNode(existing, false) == t {
                    // Guard against unbounded recursion when the existing typeof node fails to be reused
                    // (e.g. its entity name isn't accessible from this scope) and the recovery boundary's
                    // fallback re-enters typeToTypeNode with the very same instantiation type, which would
                    // in turn try to reuse the same node again. Mark the type as visited around the reuse
                    // attempt so the inner recursion bottoms out via the visitedTypes guard below.
                    if ctx.visitedTypes.contains(typeId) {
                        return createElidedInformationPlaceholder()
                    }
                    ctx.visitedTypes.insert(typeId)
                    let typeNode = tryReuseExistingNonParameterTypeNode(existing, t, .none, .none)
                    ctx.visitedTypes.remove(typeId)
                    if typeNode.exists {
                        return typeNode
                    }
                }
                if ctx.visitedTypes.contains(typeId) {
                    return createElidedInformationPlaceholder()
                }
                return visitAndTransformType(t, { $0.createTypeNodeFromObjectType($1) })
            }
            var isInstanceType: SymbolFlags = .none
            if isClassInstanceSide(ch, t) {
                isInstanceType = .type
            } else {
                isInstanceType = .value
            }
            // !!! JS support
            // if c.isJSConstructor(symbol.ValueDeclaration) {
            // 	// Instance and static types share the same symbol; only add 'typeof' for the static side.
            // 	return b.symbolToTypeNode(symbol, isInstanceType, nil)
            // } else
            if case let (ok, symbol) = shouldEmitTypeOfSymbol(forceExpansion, forceClassExpansion, isInstanceType, symbol, typeId), ok {
                if shouldExpandType(t, false) {
                    ctx.depth += 1
                } else {
                    return symbolToTypeNode(symbol, isInstanceType, .none)
                }
            }
            if ctx.visitedTypes.contains(typeId) {
                // If type is an anonymous type literal in a type alias declaration, use type alias name
                let typeAlias = getTypeAliasForTypeLiteral(ch, t)
                if typeAlias.exists {
                    // The specified symbol flags need to be reinterpreted as type flags
                    return symbolToTypeNode(typeAlias, .type, .none)
                } else {
                    return createElidedInformationPlaceholder()
                }
            } else {
                return visitAndTransformType(t, { $0.createTypeNodeFromObjectType($1) })
            }
        } else if t.objectFlags.has(.reverseMapped) && !ctx.flags.has(.allowAnonymousIdentifier) {
            if ctx.visitedTypes.contains(typeId) {
                return createElidedInformationPlaceholder()
            }
            return visitAndTransformType(t, { $0.createTypeNodeFromObjectType($1) })
        } else {
            // Reverse mapped types use property and index signature placeholders for display.
            return createTypeNodeFromObjectType(t)
        }
    }

    @discardableResult
    func getTypeFromTypeNode(_ node: Node, _ noMappedTypes: Bool) -> Type {
        // !!! noMappedTypes optional param support
        if node.parent.isNone {
            return ch.errorType
        }
        let t = ch.getTypeFromTypeNode(node)
        if ctx.mapper.isNone {
            return t
        }
        let instantiated = ch.instantiateType(t, ctx.mapper)
        if noMappedTypes && instantiated != t {
            return .none
        }
        return instantiated
    }

    func typeToTypeNodeOrCircularityElision(_ t: Type) -> Node {
        if t.flags.has(.union) {
            if ctx.visitedTypes.contains(t.id) {
                if !ctx.flags.has(.allowAnonymousIdentifier) {
                    ctx.encounteredError = true
                    ctx.tracker.reportCyclicStructureError()
                }
                return createElidedInformationPlaceholder()
            }
            return visitAndTransformType(t, { $0.typeToTypeNode($1) })
        }
        return typeToTypeNode(t)
    }

    func conditionalTypeToTypeNode(_ _t: Type) -> Node {
        if checkTruncationLength() {
            return createElidedInformationPlaceholder()
        }
        let t = _t
        let checkTypeNode = typeToTypeNode(t.checkType)
        ctx.approximateLength += 15
        if ctx.flags.has(.generateNamesForShadowedTypeParams) && t.root.isDistributive && !t.checkType.flags.has(.typeParameter) {
            let newParam = ch.newTypeParameter(ch.newSymbol(.typeParameter, Text("T")))
            let name = typeParameterToName(newParam)
            let newTypeVariable = f.makeTypeReferenceNode(typeName: name.node, typeArguments: .none)
            ctx.approximateLength += 37
            // 15 each for two added conditionals, 7 for an added infer type
            let newMapper = prependTypeMapping(t.root.checkType, newParam, t.mapper)
            let saveInferTypeParameters = ctx.inferTypeParameters
            ctx.inferTypeParameters = t.root.inferTypeParameters
            let extendsTypeNode = typeToTypeNode(ch.instantiateType(t.root.extendsType, newMapper))
            ctx.inferTypeParameters = saveInferTypeParameters
            let trueTypeNode = typeToTypeNodeOrCircularityElision(ch.instantiateType(getTypeFromTypeNode(t.root.node.trueType, false), newMapper))
            let falseTypeNode = typeToTypeNodeOrCircularityElision(ch.instantiateType(getTypeFromTypeNode(t.root.node.falseType, false), newMapper))
            // outermost conditional makes `T` a type parameter, allowing the inner conditionals to be distributive
            // second conditional makes `T` have `T & checkType` substitution, so it is correctly usable as the checkType
            // inner conditional runs the check the user provided on the check type (distributively) and returns the result
            // checkType extends infer T ? T extends checkType ? T extends extendsType<T> ? trueType<T> : falseType<T> : never : never;
            // this is potentially simplifiable to
            // checkType extends infer T ? T extends checkType & extendsType<T> ? trueType<T> : falseType<T> : never;
            // but that may confuse users who read the output more.
            // On the other hand,
            // checkType extends infer T extends checkType ? T extends extendsType<T> ? trueType<T> : falseType<T> : never;
            // may also work with `infer ... extends ...` in, but would produce declarations only compatible with the latest TS.
            let newId = e.clone(newTypeVariable.asTypeReferenceNode.typeName)
            let syntheticExtendsNode = f.makeInferTypeNode(typeParameter: f.makeTypeParameterDeclaration(modifiers: .none, name: newId, constraint: .none, expression: .none, defaultType: .none))
            let innerCheckConditionalNode = f.makeConditionalTypeNode(checkType: newTypeVariable, extendsType: extendsTypeNode, trueType: trueTypeNode, falseType: falseTypeNode)
            let syntheticTrueNode = f.makeConditionalTypeNode(checkType: f.makeTypeReferenceNode(typeName: e.clone(newId), typeArguments: .none), extendsType: e.deepClone(checkTypeNode), trueType: innerCheckConditionalNode, falseType: f.makeKeywordTypeNode(.neverKeyword))
            return f.makeConditionalTypeNode(checkType: checkTypeNode, extendsType: syntheticExtendsNode, trueType: syntheticTrueNode, falseType: f.makeKeywordTypeNode(.neverKeyword))
        }
        let saveInferTypeParameters = ctx.inferTypeParameters
        ctx.inferTypeParameters = t.root.inferTypeParameters
        let extendsTypeNode = typeToTypeNode(t.extendsType)
        ctx.inferTypeParameters = saveInferTypeParameters
        let trueTypeNode = typeToTypeNodeOrCircularityElision(ch.getTrueTypeFromConditionalType(_t))
        let falseTypeNode = typeToTypeNodeOrCircularityElision(ch.getFalseTypeFromConditionalType(_t))
        return f.makeConditionalTypeNode(checkType: checkTypeNode, extendsType: extendsTypeNode, trueType: trueTypeNode, falseType: falseTypeNode)
    }

    func getParentSymbolOfTypeParameter(_ typeParameter: Type) -> Symbol {
        let tp = getDeclarationOfKind(typeParameter.symbol, .typeParameter)
        var host: Node = .none
        // !!! JSDoc support
        // if ast.IsJSDocTemplateTag(tp.Parent) {
        // 	host = getEffectiveContainerForJSDocTemplateTag(tp.Parent)
        // } else {
        host = tp.parent
        // }
        if host.isNone {
            return .none
        }
        return ch.getSymbolOfNode(host)
    }

    func arrayOrTupleTypeToNode(_ t: Type) -> Node {
        var typeArguments: Slice<Type> = ch.getTypeArguments(t)
        if t.target == ch.globalArrayType || t.target == ch.globalReadonlyArrayType {
            if ctx.flags.has(.writeArrayAsGenericType) {
                let typeArgumentNode = typeToTypeNode(typeArguments[0])
                return f.makeTypeReferenceNode(typeName: newIdentifier(t.target == ch.globalArrayType ? Text("Array") : Text("ReadonlyArray"), t.target.symbol), typeArguments: f.makeNodeList(.of(typeArgumentNode)))
            }
            let elementType = typeToTypeNode(typeArguments[0])
            let arrayType = f.makeArrayTypeNode(elementType: elementType)
            if t.target == ch.globalArrayType {
                return arrayType
            } else {
                return f.makeTypeOperatorNode(operatorKind: .readonlyKeyword, type: arrayType)
            }
        } else {
            assert(t.target.objectFlags.has(.tuple))
            typeArguments = Slice(typeArguments.enumerated().map { (i: Int, arg: Type) -> Type in
                var isOptional = false
                if i < t.target.elementInfos.count {
                    isOptional = t.target.elementInfos[i].flags.has(.optional)
                }
                return ch.removeMissingType(arg, isOptional)
            })
            if !typeArguments.isEmpty {
                let arity = ch.getTypeReferenceArity(t)
                let tupleConstituentNodes = mapToTypeNodes(typeArguments.slice(0, arity), false)
                if tupleConstituentNodes.exists {
                    var i = 0
                    while i < tupleConstituentNodes.nodes.count {
                        let flags = t.target.elementInfos[i].flags
                        let labeledElementDeclaration = t.target.elementInfos[i].labeledDeclaration
                        if labeledElementDeclaration.exists {
                            tupleConstituentNodes.nodes[i] = f.makeNamedTupleMember(dotDotDotToken: flags.has(.variable) ? f.makeToken(.dotDotDotToken) : .none, name: newIdentifier(ch.getTupleElementLabel(t.target.elementInfos[i], .none, i), .none), questionToken: flags.has(.optional) ? f.makeToken(.questionToken) : .none, type: flags.has(.rest) ? f.makeArrayTypeNode(elementType: tupleConstituentNodes.nodes[i]) : tupleConstituentNodes.nodes[i])
                        } else {
                            if flags.has(.variable) {
                                tupleConstituentNodes.nodes[i] = f.makeRestTypeNode(type: flags.has(.rest) ? f.makeArrayTypeNode(elementType: tupleConstituentNodes.nodes[i]) : tupleConstituentNodes.nodes[i])
                            } else if flags.has(.optional) {
                                tupleConstituentNodes.nodes[i] = f.makeOptionalTypeNode(type: tupleConstituentNodes.nodes[i])
                            }
                        }
                        i += 1
                    }
                    let tupleTypeNode = f.makeTupleTypeNode(elements: tupleConstituentNodes)
                    e.setEmitFlags(tupleTypeNode, .singleLine)
                    if t.target.isReadonlyTuple {
                        return f.makeTypeOperatorNode(operatorKind: .readonlyKeyword, type: tupleTypeNode)
                    } else {
                        return tupleTypeNode
                    }
                }
            }
            if ctx.encounteredError || ctx.flags.has(.allowEmptyTuple) {
                let tupleTypeNode = f.makeTupleTypeNode(elements: f.makeNodeList(Slice<Node>.empty))
                e.setEmitFlags(tupleTypeNode, .singleLine)
                if t.target.isReadonlyTuple {
                    return f.makeTypeOperatorNode(operatorKind: .readonlyKeyword, type: tupleTypeNode)
                } else {
                    return tupleTypeNode
                }
            }
            ctx.encounteredError = true
            return .none
            // TODO: GH#18217
        }
    }

    func typeReferenceToTypeNode(_ t: Type) -> Node {
        let typeArguments: Slice<Type> = ch.getTypeArguments(t)
        if ctx.flags.has(.writeClassExpressionAsTypeLiteral) && t.symbol.valueDeclaration.exists && t.symbol.valueDeclaration.isClassLike && !ch.isValueSymbolAccessible(t.symbol, ctx.enclosingDeclaration) {
            return createAnonymousTypeNode(t)
        } else {
            let outerTypeParameters = t.target.outerTypeParameters
            var i = 0
            var resultType: Node = .none
            if outerTypeParameters.exists {
                let length = outerTypeParameters.count
                while i < length {
                    // Find group of type arguments for type parameters with the same declaring container.
                    let start = i
                    let parent = getParentSymbolOfTypeParameter(outerTypeParameters[i])
                    var ok = true
                    while ok {
                        i += 1
                        ok = i < length && getParentSymbolOfTypeParameter(outerTypeParameters[i]) == parent
                    }
                    // When type parameters are their own type arguments for the whole group (i.e. we have
                    // the default outer type arguments), we don't show the group.
                    if !outerTypeParameters.slice(start, i).elementsEqual(typeArguments.slice(start, i)) {
                        let typeArgumentSlice = mapToTypeNodes(typeArguments.slice(start, i), false)
                        let restoreFlags = saveRestoreFlags()
                        ctx.flags |= .forbidIndexedAccessSymbolReferences
                        let ref = symbolToTypeNode(parent, .type, typeArgumentSlice)
                        restoreFlags()
                        if resultType.isNone {
                            resultType = ref
                        } else {
                            resultType = appendReferenceToType(resultType, ref)
                        }
                    }
                }
            }
            var typeArgumentNodes: NodeList = .none
            if !typeArguments.isEmpty {
                var typeParameterCount = 0
                let typeParams = t.target.typeParameters
                if typeParams.exists {
                    typeParameterCount = min(typeParams.count, typeArguments.count)
                    // Maybe we should do this for more types, but for now we only elide type arguments that are
                    // identical to their associated type parameters' defaults for `Iterable`, `IterableIterator`,
                    // `AsyncIterable`, and `AsyncIterableIterator` to provide backwards-compatible .d.ts emit due
                    // to each now having three type parameters instead of only one.
                    if ch.isReferenceToType(t, ch.getGlobalIterableType()) || ch.isReferenceToType(t, ch.getGlobalIterableIteratorType()) || ch.isReferenceToType(t, ch.getGlobalAsyncIterableType()) || ch.isReferenceToType(t, ch.getGlobalAsyncIterableIteratorType()) {
                        if t.node.isNone || !(t.node.kind == .typeReference) || t.node.typeArguments.nodes.isNone || t.node.typeArguments.nodes.count < typeParameterCount {
                            while typeParameterCount > 0 {
                                let typeArgument = typeArguments[typeParameterCount - 1]
                                let typeParameter = t.target.typeParameters[typeParameterCount - 1]
                                let defaultType = ch.getDefaultFromTypeParameter(typeParameter)
                                if defaultType.isNone || !ch.isTypeIdenticalTo(typeArgument, defaultType) {
                                    break
                                }
                                typeParameterCount -= 1
                            }
                        }
                    }
                }
                typeArgumentNodes = mapToTypeNodes(typeArguments.slice(i, typeParameterCount), false)
            }
            let restoreFlags = saveRestoreFlags()
            ctx.flags |= .forbidIndexedAccessSymbolReferences
            let finalRef = symbolToTypeNode(t.symbol, .type, typeArgumentNodes)
            restoreFlags()
            if resultType.isNone {
                return finalRef
            } else {
                return appendReferenceToType(resultType, finalRef)
            }
        }
    }

    func visitAndTransformType(_ t: Type, _ transform: (NodeBuilderImpl, Type) -> Node) -> Node {
        if checkTruncationLength() {
            return createElidedInformationPlaceholder()
        }
        var typeId = t.id
        let isArrayOrTuple = ch.isArrayOrTupleType(t)
        if isArrayOrTuple {
            // Deferred and regular references share a cycle identity.
            typeId = ch.createTypeReference(t.target, ch.getTypeArguments(t)).id
        }
        if ctx.visitedTypes.contains(typeId) {
            return createElidedInformationPlaceholder()
        }
        let isConstructorObject = t.objectFlags.has(.anonymous) && t.symbol.exists && t.symbol.flags.has(.class)
        var id: CompositeSymbolIdentity?
        if t.objectFlags.has(.reference) && t.node.exists {
            // A deferred reference, array and tuple ones included, nests through its
            // node, which is how a recursive type nests without end.
            id = CompositeSymbolIdentity(node: t.node)
        } else if t.flags.has(.conditional) {
            id = CompositeSymbolIdentity(node: t.root.node)
        } else if isArrayOrTuple {
            // Do not bound finite container nesting by the shared Array symbol or tuple origin.
            id = nil
        } else if t.symbol.exists {
            id = CompositeSymbolIdentity(isConstructorNode: isConstructorObject, symbol: t.symbol)
        } else {
            id = nil
        }
        // Since instantiations of the same anonymous type have the same symbol, tracking symbols instead
        // of types allows us to catch circular references to instantiations of the same anonymous type
        var key = CompositeTypeCacheIdentity(typeId: typeId, flags: ctx.flags, internalFlags: ctx.internalFlags)
        if !ctx.inferTypeParameters.isEmpty {
            key.inferTypeParameters = getTypeListKey(ctx.inferTypeParameters)
        }
        // Don't rely on type cache if we're expanding a type, because we need to compute `canIncreaseExpansionDepth`.
        // Display type arguments are cleared after each operation, and outer type
        // parameters are written only at their first occurrence in an operation,
        // so skip the cache when display flags are set.
        let canUseCache = ctx.maxExpansionDepth < 0 && !ctx.flags.has(.useInstantiationExpressions | .writeTypeArgumentsOfSignature | .writeTypeParametersInQualifiedName)
        if canUseCache && ctx.enclosingDeclaration.exists {
            if let cachedResult = links[ctx.enclosingDeclaration]?.serializedTypes[key] {
                // TODO:: check if we instead store late painted statements associated with this?
                for arg in cachedResult.trackedSymbols {
                    ctx.tracker.trackSymbol(arg.symbol, arg.enclosingDeclaration, arg.meaning)
                }
                if cachedResult.truncating {
                    ctx.truncating = true
                }
                ctx.approximateLength += cachedResult.addedLength
                return e.deepClone(cachedResult.node)
            }
        }
        // Growing type arguments can prevent a reverse mapped type from repeating.
        // Bound expansion by its mapped declaration as well as its type identity.
        let isReverseMapped = t.objectFlags.has(.reverseMapped)
        let origin = isReverseMapped ? CompositeSymbolIdentity(node: t.mappedType.declaration) : nil
        let originDepth = origin.flatMap { ctx.symbolDepth[$0] } ?? 0
        if let origin {
            if originDepth >= 100 {
                ctx.truncating = true
                return createElidedInformationPlaceholder()
            }
            ctx.symbolDepth[origin] = originDepth + 1
        }
        defer {
            if let origin { ctx.symbolDepth[origin] = originDepth }
        }
        var depth: Int = 0
        if let id {
            depth = ctx.symbolDepth[id] ?? 0
            if depth > 10 {
                return createElidedInformationPlaceholder()
            }
            ctx.symbolDepth[id] = depth + 1
        }
        ctx.visitedTypes.insert(typeId)
        let prevTrackedSymbols = ctx.trackedSymbols
        ctx.trackedSymbols = []
        let startLength = ctx.approximateLength
        let result = transform(self, t)
        let addedLength = ctx.approximateLength - startLength
        if canUseCache && !ctx.reportedDiagnostic && !ctx.encounteredError {
            linksForScope(ctx.enclosingDeclaration).serializedTypes[key] = SerializedTypeEntry(node: result, truncating: ctx.truncating, addedLength: addedLength, trackedSymbols: ctx.trackedSymbols)
        }
        ctx.visitedTypes.remove(typeId)
        if let id {
            ctx.symbolDepth[id] = depth
        }
        ctx.trackedSymbols = prevTrackedSymbols
        return result
        // !!! TODO: Attempt node reuse or parse nodes to minimize copying once text range setting is set up
        // deepCloneOrReuseNode := func(node T) T {
        // 	if !nodeIsSynthesized(node) && getParseTreeNode(node) == node {
        // 		return node
        // 	}
        // 	return setTextRange(b.ctx, b.e.clone(visitEachChildWorker(node, deepCloneOrReuseNode, nil /*b.ctx*/, deepCloneOrReuseNodes, deepCloneOrReuseNode)), node)
        // }
        // deepCloneOrReuseNodes := func(nodes *NodeArray[*ast.Node], visitor Visitor, test func(node *ast.Node) bool, start number, count number) *NodeArray[*ast.Node] {
        // 	if nodes != nil && nodes.length == 0 {
        // 		// Ensure we explicitly make a copy of an empty array; visitNodes will not do this unless the array has elements,
        // 		// which can lead to us reusing the same empty NodeArray more than once within the same AST during type noding.
        // 		return setTextRangeWorker(b.f.NewNodeArray(nil, nodes.hasTrailingComma), nodes)
        // 	}
        // 	return visitNodes(nodes, visitor, test, start, count)
        // }
    }

    func typeToTypeNode(_ t: Type) -> Node {
        var t = t
        let inTypeAlias = ctx.flags & .inTypeAlias
        ctx.flags &= ~.inTypeAlias
        if t.isNone {
            if !ctx.flags.has(.allowEmptyUnionOrIntersection) {
                ctx.encounteredError = true
                return .none
                // TODO: GH#18217
            }
            ctx.approximateLength += 3
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        t = getNonDistributedTypeParameter(t)
        // Push type onto typeStack for expansion depth tracking
        let isExpanding = ctx.maxExpansionDepth >= 0
        if isExpanding { ctx.typeStack.append(t) }
        defer {
            if isExpanding { ctx.typeStack = ctx.typeStack.prefix(ctx.typeStack.count - 1) }
        }
        if !ctx.flags.has(.noTypeReduction) {
            t = ch.getReducedType(t)
        }
        if t.flags.has(.any) {
            if t.alias.exists {
                return t.alias.toTypeReferenceNode(self)
            }
            if t == ch.unresolvedType {
                return e.addSyntheticLeadingComment(f.makeKeywordTypeNode(.anyKeyword), .multiLineCommentTrivia, Text("unresolved"), false)
            }
            ctx.approximateLength += 3
            return f.makeKeywordTypeNode(t == ch.intrinsicMarkerType ? .intrinsicKeyword : .anyKeyword)
        }
        if t.flags.has(.unknown) {
            return f.makeKeywordTypeNode(.unknownKeyword)
        }
        if t.flags.has(.string) {
            ctx.approximateLength += 6
            return f.makeKeywordTypeNode(.stringKeyword)
        }
        if t.flags.has(.number) {
            ctx.approximateLength += 6
            return f.makeKeywordTypeNode(.numberKeyword)
        }
        if t.flags.has(.bigInt) {
            ctx.approximateLength += 6
            return f.makeKeywordTypeNode(.bigIntKeyword)
        }
        if t.flags.has(.boolean) && t.alias.isNone {
            ctx.approximateLength += 7
            return f.makeKeywordTypeNode(.booleanKeyword)
        }
        var expandingEnum = false
        if t.flags.has(.enumLike) {
            if t.symbol.flags.has(.enumMember) {
                let parentSymbol = ch.getParentOfSymbol(t.symbol)
                let parentName = symbolToTypeNode(parentSymbol, .type, .none)
                if ch.getDeclaredTypeOfSymbol(parentSymbol) == t {
                    return parentName
                }
                let memberName = symbolName(t.symbol)
                if isIdentifierText(memberName, .standard) {
                    return appendReferenceToType(parentName, f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: memberName), typeArguments: .none))
                }
                if parentName.kind == .importType {
                    parentName.asImportTypeNode.isTypeOf = true
                    // mutably update, node is freshly manufactured anyhow
                    return f.makeIndexedAccessTypeNode(objectType: parentName, indexType: f.makeLiteralTypeNode(literal: newStringLiteral(memberName)))
                } else if parentName.kind == .typeReference {
                    return f.makeIndexedAccessTypeNode(objectType: f.makeTypeQueryNode(exprName: parentName.asTypeReferenceNode.typeName, typeArguments: .none), indexType: f.makeLiteralTypeNode(literal: newStringLiteral(memberName)))
                } else {
                    fatalError("Unhandled type node kind returned from `symbolToTypeNode`.")
                }
            }
            if !t.flags.has(.union) || !shouldExpandType(t, false) {
                return symbolToTypeNode(t.symbol, .type, .none)
            }
            expandingEnum = true
        }
        if t.flags.has(.stringLiteral) {
            ctx.approximateLength += t.value.text.count + 2
            let lit = newStringLiteral(t.value.text)
            e.addEmitFlags(lit, .noAsciiEscaping)
            return f.makeLiteralTypeNode(literal: lit)
        }
        if t.flags.has(.numberLiteral) {
            let value = t.value.number
            ctx.approximateLength += Text(number: value).count
            if value < 0 {
                return f.makeLiteralTypeNode(literal: f.makePrefixUnaryExpression(operatorKind: .minusToken, operand: f.makeNumericLiteral(text: Text(number: value).dropFirst(1), tokenFlags: .none)))
            } else {
                return f.makeLiteralTypeNode(literal: f.makeNumericLiteral(text: Text(number: value), tokenFlags: .none))
            }
        }
        if t.flags.has(.bigIntLiteral) {
            ctx.approximateLength += getBigIntLiteralValue(t).text.count + 1
            return f.makeLiteralTypeNode(literal: f.makeBigIntLiteral(text: getBigIntLiteralValue(t).text + Text("n"), tokenFlags: .none))
        }
        if t.flags.has(.booleanLiteral) {
            if t.value.bool {
                ctx.approximateLength += 4
                return f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.trueKeyword))
            } else {
                ctx.approximateLength += 5
                return f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.falseKeyword))
            }
        }
        if t.flags.has(.uniqueESSymbol) {
            if !ctx.flags.has(.allowUniqueESSymbolType) {
                if ch.isValueSymbolAccessible(t.symbol, ctx.enclosingDeclaration) {
                    ctx.approximateLength += 6
                    return symbolToTypeNode(t.symbol, .value, .none)
                }
                ctx.tracker.reportInaccessibleUniqueSymbolError()
            }
            ctx.approximateLength += 13
            return f.makeTypeOperatorNode(operatorKind: .uniqueKeyword, type: f.makeKeywordTypeNode(.symbolKeyword))
        }
        if t.flags.has(.void) {
            ctx.approximateLength += 4
            return f.makeKeywordTypeNode(.voidKeyword)
        }
        if t.flags.has(.undefined) {
            ctx.approximateLength += 9
            return f.makeKeywordTypeNode(.undefinedKeyword)
        }
        if t.flags.has(.null) {
            ctx.approximateLength += 4
            return f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.nullKeyword))
        }
        if t.flags.has(.never) {
            ctx.approximateLength += 5
            return f.makeKeywordTypeNode(.neverKeyword)
        }
        if t.flags.has(.esSymbol) {
            ctx.approximateLength += 6
            return f.makeKeywordTypeNode(.symbolKeyword)
        }
        if t.flags.has(.nonPrimitive) {
            ctx.approximateLength += 6
            return f.makeKeywordTypeNode(.objectKeyword)
        }
        if isThisTypeParameter(t) {
            if ctx.flags.has(.inObjectTypeLiteral) {
                if !ctx.encounteredError && !ctx.flags.has(.allowThisInObjectLiteral) {
                    ctx.encounteredError = true
                }
                ctx.tracker.reportInaccessibleThisError()
            }
            ctx.approximateLength += 4
            return f.makeThisTypeNode()
        }
        var isInsideAlias = false
        if inTypeAlias.isEmpty && t.alias.exists && (ctx.flags.has(.useAliasDefinedOutsideCurrentScope) || ch.isTypeSymbolAccessible(t.alias.symbol, ctx.enclosingDeclaration)) {
            // If we should expand this type alias, skip the alias and fall through to expand the underlying type
            if !shouldExpandType(t, true) {
                let sym = t.alias.symbol
                let typeArgumentNodes = mapToTypeNodes(t.alias.typeArguments, false)
                if isReservedMemberName(sym.name) && !sym.flags.has(.class) {
                    return f.makeTypeReferenceNode(typeName: f.makeIdentifier(text: Text.none), typeArguments: typeArgumentNodes)
                }
                if typeArgumentNodes.exists && typeArgumentNodes.nodes.count == 1 && sym == ch.globalArrayType.symbol {
                    return f.makeArrayTypeNode(elementType: typeArgumentNodes.nodes[0])
                }
                return symbolToTypeNode(sym, .type, typeArgumentNodes)
            }
            // Expanding: increment depth and process the underlying type
            ctx.depth += 1
            isInsideAlias = true
        }
        defer {
            if isInsideAlias { ctx.depth -= 1 }
        }
        let objectFlags = t.objectFlags
        if objectFlags.has(.reference) {
            assert(t.flags.has(.object))
            // When expanding, expand type references to their structural form
            if shouldExpandType(t, false) {
                ctx.depth += 1
                let result = createAnonymousTypeNodeEx(t, true, true)
                ctx.depth -= 1
                return result
            }
            if ch.isArrayOrTupleType(t) {
                return visitAndTransformType(t, { $0.arrayOrTupleTypeToNode($1) })
            } else if t.node.exists {
                return visitAndTransformType(t, { $0.typeReferenceToTypeNode($1) })
            } else {
                return typeReferenceToTypeNode(t)
            }
        }
        if t.flags.has(.typeParameter) || objectFlags.has(.classOrInterface) {
            // When expanding class or interface types, show their structural form
            if objectFlags.has(.classOrInterface) && shouldExpandType(t, false) {
                ctx.depth += 1
                let result = createAnonymousTypeNodeEx(t, true, true)
                ctx.depth -= 1
                return result
            }
            if t.flags.has(.typeParameter) && ctx.inferTypeParameters.contains(t) {
                ctx.approximateLength += symbolName(t.symbol).count + 6
                var constraintNode: Node = .none
                let constraint = ch.getConstraintOfTypeParameter(t)
                if constraint.exists {
                    // If the infer type has a constraint that is not the same as the constraint
                    // we would have normally inferred based on b, we emit the constraint
                    // using `infer T extends ?`. We omit inferred constraints from type references
                    // as they may be elided.
                    let inferredConstraint = ch.getInferredTypeParameterConstraint(t, true)
                    if !(inferredConstraint.exists && ch.isTypeIdenticalTo(constraint, inferredConstraint)) {
                        ctx.approximateLength += 9
                        constraintNode = typeToTypeNode(constraint)
                    }
                }
                return f.makeInferTypeNode(typeParameter: typeParameterToDeclarationWithConstraint(t, constraintNode))
            }
            if ctx.flags.has(.generateNamesForShadowedTypeParams) && t.flags.has(.typeParameter) {
                let name = typeParameterToName(t)
                ctx.approximateLength += name.text.count
                return f.makeTypeReferenceNode(typeName: newIdentifier(name.text, t.symbol), typeArguments: .none)
            }
            // Ignore constraint/default when creating a usage (as opposed to declaration) of a type parameter.
            if t.symbol.exists {
                return symbolToTypeNode(t.symbol, .type, .none)
            }
            var name: Text = .none
            if (t == ch.markerSuperTypeForCheck || t == ch.markerSubTypeForCheck) && ch.varianceTypeParameter.exists && ch.varianceTypeParameter.symbol.exists {
                name = (t == ch.markerSubTypeForCheck ? Text("sub-") : Text("super-")) + symbolName(ch.varianceTypeParameter.symbol)
            } else {
                name = Text("?")
            }
            return f.makeTypeReferenceNode(typeName: newIdentifier(name, .none), typeArguments: .none)
        }
        if t.flags.has(.union) && t.origin.exists {
            t = t.origin
        }
        if t.flags.has(.union | .intersection) {
            var types: Slice<Type> = .none
            if t.flags.has(.union) {
                types = ch.formatUnionTypes(t.types, expandingEnum)
            } else {
                types = t.types
            }
            if types.count == 1 {
                return typeToTypeNode(types[0])
            }
            let typeNodes = mapToTypeNodes(types, true)
            if typeNodes.exists && !typeNodes.nodes.isEmpty {
                if t.flags.has(.union) {
                    return f.makeUnionTypeNode(types: typeNodes)
                } else {
                    return f.makeIntersectionTypeNode(types: typeNodes)
                }
            } else {
                if !ctx.encounteredError && !ctx.flags.has(.allowEmptyUnionOrIntersection) {
                    ctx.encounteredError = true
                }
                return .none
                // TODO: GH#18217
            }
        }
        if objectFlags.has(.anonymous | .mapped) {
            assert(t.flags.has(.object))
            // The type is an object literal type.
            return createAnonymousTypeNode(t)
        }
        if t.flags.has(.index) {
            let indexedType = t.target
            ctx.approximateLength += 6
            let indexTypeNode = typeToTypeNode(indexedType)
            return f.makeTypeOperatorNode(operatorKind: .keyOfKeyword, type: indexTypeNode)
        }
        if t.flags.has(.templateLiteral) {
            let texts = t.texts
            let types = t.types
            let templateHead = f.makeTemplateHead(text: texts[0], rawText: Text.none, templateFlags: .none)
            e.addEmitFlags(templateHead, .noAsciiEscaping)
            let templateSpans = f.makeNodeList(types.mappedWithIndex({ (t: Type, i: Int) -> Node in
                var res: Node = .none
                if i < types.count - 1 {
                    res = f.makeTemplateMiddle(text: texts[i + 1], rawText: Text.none, templateFlags: .none)
                } else {
                    res = f.makeTemplateTail(text: texts[i + 1], rawText: Text.none, templateFlags: .none)
                }
                e.addEmitFlags(res, .noAsciiEscaping)
                return f.makeTemplateLiteralTypeSpan(type: typeToTypeNode(t), literal: res)
            }))
            ctx.approximateLength += 2
            return f.makeTemplateLiteralTypeNode(head: templateHead, templateSpans: templateSpans)
        }
        if t.flags.has(.stringMapping) {
            let typeNode = typeToTypeNode(t.target)
            return symbolToTypeNode(t.symbol, .type, f.makeNodeList(.of(typeNode)))
        }
        if t.flags.has(.indexedAccess) {
            let objectTypeNode = typeToTypeNode(t.objectType)
            let indexTypeNode = typeToTypeNode(t.indexType)
            ctx.approximateLength += 2
            return f.makeIndexedAccessTypeNode(objectType: objectTypeNode, indexType: indexTypeNode)
        }
        if t.flags.has(.conditional) {
            return visitAndTransformType(t, { $0.conditionalTypeToTypeNode($1) })
        }
        if t.flags.has(.substitution) {
            let typeNode = typeToTypeNode(t.baseType)
            if !ch.isNoInferType(t) {
                return typeNode
            }
            let noInferSymbol = ch.getGlobalTypeAliasSymbol(Text("NoInfer"), 1, false)
            if noInferSymbol.exists {
                return symbolToTypeNode(noInferSymbol, .type, f.makeNodeList(.of(typeNode)))
            } else {
                return typeNode
            }
        }
        fatalError("Should be unreachable.")
    }

    func newStringLiteral(_ text: Text) -> Node {
        return newStringLiteralEx(text, false)
    }

    func newStringLiteralEx(_ text: Text, _ isSingleQuote: Bool) -> Node {
        var flags = TokenFlags.none
        if isSingleQuote || ctx.flags.has(.useSingleQuotesForStringLiteralType) {
            flags |= .singleQuote
        }
        let node = f.makeStringLiteral(text: text, tokenFlags: flags)
        return node
    }

    func newIdentifier(_ text: Text, _ symbol: Symbol) -> Node {
        let id = f.makeIdentifier(text: text)
        if symbol.exists {
            idToSymbol[id] = symbol
        }
        return id
    }

    func setDisplayTypeArgumentsIfAny(_ node: Node, _ typeArguments: NodeList) {
        if typeArguments.exists && !typeArguments.nodes.isEmpty {
            e.setDisplayTypeArguments(node, typeArguments)
        }
    }

    // referenceTypeArguments returns typeArguments for a reference to name. A list
    // with type parameter declarations is recorded as display type arguments of
    // name's last identifier, and the reference gets no type arguments.
    func referenceTypeArguments(_ name: Node, _ typeArguments: NodeList) -> NodeList {
        if typeArguments.isNone || !typeArguments.nodes.some({ $0.kind == .typeParameter }) {
            return typeArguments
        }
        e.setDisplayTypeArguments(getLastIdentifier(name), typeArguments)
        return .none
    }

    func lookupInstantiatedTypeArgumentNodes(_ chain: Slice<Symbol>, _ index: Int) -> NodeList {
        if shouldWriteTypeParametersInQualifiedName(chain, index) {
            let symbol = chain[index]
            let nextSymbol = chain[index + 1]
            if !nextSymbol.checkFlags.has(.instantiated) {
                return .none
            }
            var targetSymbol = symbol
            if symbol.flags.has(.alias) && !ch.canGetTypeParametersOfClassOrInterface(symbol) {
                targetSymbol = ch.resolveAlias(symbol)
            }
            if !ch.canGetTypeParametersOfClassOrInterface(targetSymbol) {
                return .none
            }
            var params = getTypeParametersOfClassOrInterface(targetSymbol)
            let targetMapper = ch.valueSymbolLinks.get(nextSymbol).mapper
            if targetMapper.exists {
                params = params.mapped({ ch.map($0, with: targetMapper) })
            }
            return mapToTypeNodes(params, false)
        }
        return .none
    }

    func lookupExpressionChainTypeArgumentNodes(_ chain: Slice<Symbol>, _ index: Int) -> NodeList {
        if shouldWriteTypeParametersInQualifiedName(chain, index) {
            let symbol = chain[index]
            if ctx.scope.typeParameterSymbolList.contains(symbol) {
                return .none
            }
            ctx.scope.typeParameterSymbolList.insert(symbol)
            if case let typeArgumentNodes = lookupInstantiatedTypeArgumentNodes(chain, index), typeArgumentNodes.exists {
                return typeArgumentNodes
            }
            let typeParameterNodes = typeParametersToTypeParameterDeclarations(symbol)
            if !typeParameterNodes.isEmpty {
                return f.makeNodeList(typeParameterNodes)
            }
        }
        return .none
    }

    func shouldWriteTypeParametersInQualifiedName(_ chain: Slice<Symbol>, _ index: Int) -> Bool {
        return ctx.flags.has(.writeTypeParametersInQualifiedName) && index < chain.count - 1
    }
}

func getLastIdentifier(_ name: Node) -> Node {
    if name.kind == .qualifiedName {
        return name.asQualifiedName.right
    }
    return name
}

func getAccessStack(_ ref: Node) -> Slice<Node> {
    var state: Node = ref.asTypeReferenceNode.typeName
    var ids = Slice<Node>.empty
    while !(state.kind == .identifier) {
        let entity = state.asQualifiedName
        ids = .of(entity.right).appending(contentsOf: ids)
        state = entity.left
    }
    ids = .of(state).appending(contentsOf: ids)
    return ids
}

func isClassInstanceSide(_ c: Checker!, _ t: Type) -> Bool {
    return t.symbol.exists && t.symbol.flags.has(.class) && (t == c.getDeclaredTypeOfClassOrInterface(t.symbol) || (t.flags.has(.object) && t.objectFlags.has(.isClassInstanceClone)))
}

func isIdentifierTypeReference(_ node: Node) -> Bool {
    return node.kind == .typeReference && node.asTypeReferenceNode.typeName.kind == .identifier
}

func arrayIsHomogeneous<T: Handle & MapKey>(_ array: Slice<T>, _ comparer: (T, T) -> Bool) -> Bool {
    if array.count < 2 {
        return true
    }
    let first = array[0]
    for i in 1..<max(1, array.count) {
        let target = array[i]
        if !comparer(first, target) {
            return false
        }
    }
    return true
}

func typesAreSameReference(_ a: Type, _ b: Type) -> Bool {
    return a == b || a.symbol.exists && a.symbol == b.symbol || a.alias.exists && a.alias == b.alias
}

func canUsePropertyAccess(_ name: Text) -> Bool {
    if name.isEmpty {
        return false
    }
    // TODO: in strada, this only used `isIdentifierStart` on the first character, while this checks the whole string for validity
    // - possible strada bug?
    if name.hasPrefix(Text("#")) {
        return name.count > 1 && isIdentifierText(name.dropFirst(1), .standard)
    }
    return isIdentifierText(name, .standard)
}

func startsWithSingleOrDoubleQuote(_ str: Text) -> Bool {
    return str.hasPrefix(Text("'")) || str.hasPrefix(Text("\""))
}

func startsWithSquareBracket(_ str: Text) -> Bool {
    return str.hasPrefix(Text("["))
}

func isDefaultBindingContext(_ location: Node) -> Bool {
    return location.kind == .sourceFile || isAmbientModule(location)
}

func canHaveModuleSpecifier(_ node: Node) -> Bool {
    if node.isNone {
        return false
    }
    switch node.kind {
    case .variableDeclaration, .bindingElement, .importDeclaration, .exportDeclaration, .importEqualsDeclaration, .importClause, .namespaceExport, .namespaceImport, .exportSpecifier, .importSpecifier, .importType:
        return true
    default:
        break
    }
    return false
}

func tryGetModuleSpecifierFromDeclaration(_ node: Node) -> Node {
    let res = tryGetModuleSpecifierFromDeclarationWorker(node)
    if res.isNone || !(res.kind == .stringLiteral) {
        return .none
    }
    return res
}

func tryGetModuleSpecifierFromDeclarationWorker(_ node: Node) -> Node {
    switch node.kind {
    case .variableDeclaration, .bindingElement:
        let moduleCall = findAncestor(node.initializer, { node in isRequireCall(node, true) || isImportCall(node) })
        if moduleCall.isNone {
            return .none
        }
        return moduleCall.arguments.nodes[0]
    case .importDeclaration, .exportDeclaration, .jsDocImportTag:
        return node.moduleSpecifier
    case .importEqualsDeclaration:
        let ref = node.asImportEqualsDeclaration.moduleReference
        if ref.kind != .externalModuleReference {
            return .none
        }
        return ref.expression
    case .importClause:
        if node.parent.kind == .importDeclaration {
            return node.parent.moduleSpecifier
        }
        return node.parent.moduleSpecifier
    case .namespaceExport:
        return node.parent.moduleSpecifier
    case .namespaceImport:
        if node.parent.parent.kind == .importDeclaration {
            return node.parent.parent.moduleSpecifier
        }
        return node.parent.parent.moduleSpecifier
    case .exportSpecifier:
        return node.parent.parent.moduleSpecifier
    case .importSpecifier:
        if node.parent.parent.parent.kind == .importDeclaration {
            return node.parent.parent.parent.moduleSpecifier
        }
        return node.parent.parent.parent.moduleSpecifier
    case .importType:
        if isLiteralImportTypeNode(node) {
            return node.asImportTypeNode.argument.asLiteralTypeNode.literal
        }
        return .none
    default:
        fatalError("Unexpected value")
        return .none
    }
}

func getEffectiveParameterDeclaration(_ symbol: Symbol) -> Node {
    let parameterDeclaration = getDeclarationOfKind(symbol, .parameter)
    if parameterDeclaration.exists {
        return parameterDeclaration
    }
    if !symbol.flags.has(.transient) {
        return getDeclarationOfKind(symbol, .jsDocParameterTag)
    }
    return .none
}

func hasTypeAnnotation(_ declaration: Node) -> Bool {
    if declaration.isNone || declaration.type.isNone {
        return false
    }
    // Type alias declarations have a .Type() that is their type definition, not a type annotation on a value.
    // Exclude them so callers don't mistake them for annotated value declarations.
    if declaration.kind == .typeAliasDeclaration || declaration.kind == .jsTypeAliasDeclaration {
        return false
    }
    return true
}

func classifyPropertyName(_ name: Text, _ stringNamed: Bool, _ isMethod: Bool) -> PropertyNameNodeKind {
    if isMethod && name == "new" {
        return .stringLiteral
    }
    if isIdentifierText(name, .standard) {
        return .identifier
    }
    return !stringNamed && isNumericName(name) && Double(javaScript: name) >= 0 ? .numericLiteral : .stringLiteral
}

func getTypeAliasForTypeLiteral(_ c: Checker!, _ t: Type) -> Symbol {
    if t.symbol.exists && t.symbol.flags.has(.typeLiteral) && t.symbol.declarationList.exists {
        let node = walkUpParenthesizedTypes(t.symbol.declarationList[0].parent)
        if node.kind == .typeAliasDeclaration {
            return c.getSymbolOfDeclaration(node)
        }
    }
    return .none
}

extension Checker {
    func getExpandedParameters(_ sig: Signature, _ skipUnionExpanding: Bool) -> Slice<Slice<Symbol>> {
        if signatureHasRestParameter(sig) {
            let restIndex = sig.parameters.count - 1
            let restSymbol = sig.parameters[restIndex]
            let restType = getTypeOfSymbol(restSymbol)
            func getUniqAssociatedNamesFromTupleType(_ t: Type, _ restSymbol: Symbol) -> Slice<Text> {
                let names = t.target.elementInfos.mappedWithIndex({ info, i in getTupleElementLabel(info, restSymbol, i) })
                if !names.isEmpty {
                    var duplicates = Slice<Int>.empty
                    let uniqueNames = Map<Text, Bool>.make()
                    for (i, name) in names.enumerated() {
                        let (_, ok) = uniqueNames.lookup(name)
                        if ok {
                            duplicates.append(i)
                        } else {
                            uniqueNames[name] = true
                        }
                    }
                    let counters = Map<Text, Int>.make()
                    for i in duplicates {
                        var (counter, ok) = counters.lookup(names[i])
                        if !ok {
                            counter = 1
                        }
                        var name: Text = .none
                        while true {
                            name = names[i] + Text("_\(counter)")
                            let (_, ok) = uniqueNames.lookup(name)
                            if ok {
                                counter += 1
                                continue
                            } else {
                                uniqueNames[name] = true
                                break
                            }
                        }
                        names[i] = name
                        counters[names[i]] = counter + 1
                    }
                }
                return names
            }
            func expandSignatureParametersWithTupleMembers(_ restType: Type, _ restIndex: Int, _ restSymbol: Symbol) -> Slice<Symbol> {
                let elementTypes = getTypeArguments(restType)
                let associatedNames = getUniqAssociatedNamesFromTupleType(restType, restSymbol)
                let restParams = elementTypes.mappedWithIndex({ (t: Type, i: Int) -> Symbol in
                    // Lookup the label from the individual tuple passed in before falling back to the signature `rest` parameter name
                    // TODO: getTupleElementLabel can no longer fail, investigate if this lack of falliability meaningfully changes output
                    // var name *string
                    // if associatedNames != nil && associatedNames[i] != nil {
                    // 	name = associatedNames[i]
                    // } else {
                    // 	name = c.getParameterNameAtPosition(sig, restIndex+i, restType)
                    // }
                    let name = associatedNames[i]
                    let flags = restType.target.elementInfos[i].flags
                    var checkFlags: CheckFlags = .none
                    if flags.has(.variable) {
                        checkFlags = .restParameter
                    } else if flags.has(.optional) {
                        checkFlags = .optionalParameter
                    }
                    let symbol = newSymbolEx(.functionScopedVariable, name, checkFlags)
                    let links = valueSymbolLinks.get(symbol)
                    if flags.has(.rest) {
                        links.resolvedType = createArrayType(t)
                    } else {
                        links.resolvedType = t
                    }
                    return symbol
                })
                return sig.parameters.slice(0, restIndex).concatenated(with: restParams)
            }
            if isTupleType(restType) {
                return .of(expandSignatureParametersWithTupleMembers(restType, restIndex, restSymbol))
            } else if !skipUnionExpanding && restType.flags.has(.union) && restType.types.every(isTupleType) {
                return restType.types.mapped({ t in expandSignatureParametersWithTupleMembers(t, restIndex, restSymbol) })
            }
        }
        return .of(sig.parameters)
    }
}

extension TypeAlias {
    // Direct serialization core functions for types, type aliases, and symbols
    func toTypeReferenceNode(_ b: NodeBuilderImpl) -> Node {
        return b.f.makeTypeReferenceNode(typeName: b.symbolToEntityNameNode(symbol), typeArguments: b.mapToTypeNodes(typeArguments, false))
    }
}
