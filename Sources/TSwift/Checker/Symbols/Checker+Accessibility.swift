extension Checker {
    func isTypeSymbolAccessible(_ typeSymbol: Symbol, _ enclosingDeclaration: Node) -> Bool {
        let access = isSymbolAccessibleWorker(typeSymbol, enclosingDeclaration, .type, false, true)
        return access.accessibility == .accessible
    }

    func isValueSymbolAccessible(_ symbol: Symbol, _ enclosingDeclaration: Node) -> Bool {
        let access = isSymbolAccessibleWorker(symbol, enclosingDeclaration, .value, false, true)
        return access.accessibility == .accessible
    }

    func isSymbolAccessibleByFlags(_ symbol: Symbol, _ enclosingDeclaration: Node, _ flags: SymbolFlags) -> Bool {
        let access = isSymbolAccessibleWorker(symbol, enclosingDeclaration, flags, false, false)  // TODO: Strada bug? Why is this allowModules: false?
        return access.accessibility == .accessible
    }

    func isAnySymbolAccessible(_ symbols: Slice<Symbol>, _ enclosingDeclaration: Node, _ initialSymbol: Symbol, _ meaning: SymbolFlags, _ shouldComputeAliasesToMakeVisible: Bool, _ allowModules: Bool) -> SymbolAccessibilityResult {
        if symbols.isEmpty {
            return .none
        }
        var hadAccessibleChain: Symbol = .none
        var earlyModuleBail = false
        for symbol in symbols {
            // Symbol is accessible if it by itself is accessible
            let accessibleSymbolChain = getAccessibleSymbolChain(symbol, enclosingDeclaration, meaning, false)
            if !accessibleSymbolChain.isEmpty {
                hadAccessibleChain = symbol
                let hasAccessibleDeclarations = hasVisibleDeclarations(accessibleSymbolChain[0], shouldComputeAliasesToMakeVisible)
                if hasAccessibleDeclarations.exists {
                    return hasAccessibleDeclarations
                }
            }
            if allowModules {
                if symbol.declarationList.some(hasNonGlobalAugmentationExternalModuleSymbol) {
                    if shouldComputeAliasesToMakeVisible {
                        earlyModuleBail = true
                        // Generally speaking, we want to use the aliases that already exist to refer to a module, if present
                        // In order to do so, we need to find those aliases in order to retain them in declaration emit; so
                        // if we are in declaration emit, we cannot use the fast path for module visibility until we've exhausted
                        // all other visibility options (in order to capture the possible aliases used to reference the module)
                        continue
                    }
                    // Any meaning of a module symbol is always accessible via an `import` type
                    return SymbolAccessibilityResult.make(accessibility: .accessible)
                }
            }
            // If we haven't got the accessible symbol, it doesn't mean the symbol is actually inaccessible.
            // It could be a qualified symbol and hence verify the path
            // e.g.:
            // module m {
            //     export class c {
            //     }
            // }
            // const x: typeof m.c
            // In the above example when we start with checking if typeof m.c symbol is accessible,
            // we are going to see if c can be accessed in scope directly.
            // But it can't, hence the accessible is going to be undefined, but that doesn't mean m.c is inaccessible
            // It is accessible if the parent m is accessible because then m.c can be accessed through qualification
            let containers = getContainersOfSymbol(symbol, enclosingDeclaration, meaning)
            var nextMeaning = meaning
            if initialSymbol == symbol {
                nextMeaning = getQualifiedLeftMeaning(meaning)
            }
            let parentResult = isAnySymbolAccessible(containers, enclosingDeclaration, initialSymbol, nextMeaning, shouldComputeAliasesToMakeVisible, allowModules)
            if parentResult.exists {
                return parentResult
            }
        }
        if earlyModuleBail {
            return SymbolAccessibilityResult.make(accessibility: .accessible)
        }
        if hadAccessibleChain.exists {
            var moduleName: Text = .none
            if hadAccessibleChain != initialSymbol {
                moduleName = symbolToStringEx(hadAccessibleChain, enclosingDeclaration, .namespace, .allowAnyNodeKind)
            }
            return SymbolAccessibilityResult.make(accessibility: .notAccessible, errorSymbolName: symbolToStringEx(initialSymbol, enclosingDeclaration, meaning, .allowAnyNodeKind), errorModuleName: moduleName)
        }
        return .none
    }

    func getWithAlternativeContainers(_ container: Symbol, _ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Slice<Symbol> {
        let additionalContainers = container.declarationList.mappedNonNil({ d in getFileSymbolIfFileSymbolExportEqualsContainer(d, container) })
        var reexportContainers: Slice<Symbol> = .none
        if enclosingDeclaration.exists {
            reexportContainers = getAlternativeContainingModules(symbol, enclosingDeclaration)
        }
        let objectLiteralContainer = getVariableDeclarationOfObjectLiteral(container, meaning)
        let leftMeaning = getQualifiedLeftMeaning(meaning)
        if enclosingDeclaration.exists && container.flags.has(leftMeaning) && !getAccessibleSymbolChain(container, enclosingDeclaration, .namespace, false).isEmpty {
            // This order expresses a preference for the real container if it is in scope
            var res = Slice<Symbol>.of(container).appending(contentsOf: additionalContainers).appending(contentsOf: reexportContainers)
            if objectLiteralContainer.exists {
                res.append(objectLiteralContainer)
            }
            return res
        }
        // we potentially have a symbol which is a member of the instance side of something - look for a variable in scope with the container's type
        // which may be acting like a namespace (eg, `Symbol` acts like a namespace when looking up `Symbol.toStringTag`)
        var variableMatches: Slice<Symbol> = .none
        if (meaning == .value && !container.flags.has(leftMeaning)) && container.flags.has(.type) && getDeclaredTypeOfSymbol(container).flags.has(.object) {
            someSymbolTableInScope(enclosingDeclaration, { (t: SymbolTable, _: Int, _: Bool, _: Bool, _: Node) -> Bool in
                var found = false
                for (_, s) in t {
                    if s.flags.has(leftMeaning) && getTypeOfSymbol(s) == getDeclaredTypeOfSymbol(container) {
                        variableMatches.append(s)
                        found = true
                    }
                }
                return found
            })
            sortSymbols(variableMatches)
        }
        var res: Slice<Symbol> = .none
        res.append(contentsOf: variableMatches)
        res.append(contentsOf: additionalContainers)
        res.append(container)
        if objectLiteralContainer.exists {
            res.append(objectLiteralContainer)
        }
        res.append(contentsOf: reexportContainers)
        return res
    }

    func getAlternativeContainingModules(_ symbol: Symbol, _ enclosingDeclaration: Node) -> Slice<Symbol> {
        if enclosingDeclaration.isNone {
            return .none
        }
        let containingFile = enclosingDeclaration.sourceFile
        let id = Int(containingFile.node.raw)
        let links = symbolContainerLinks.get(symbol)
        if links.extendedContainersByFile.isNone {
            links.extendedContainersByFile = Map<Int, Slice<Symbol>>.make()
        }
        let (existing, ok) = links.extendedContainersByFile.lookup(id)
        if ok && existing.exists {
            return existing
        }
        var results: Slice<Symbol> = .none
        if !containingFile.imports.isEmpty {
            // Try to make an import using an import already in the enclosing file, if possible
            for importRef in containingFile.imports {
                if nodeIsSynthesized(importRef) {
                    // Synthetic names can't be resolved by `resolveExternalModuleName` - they'll cause a debug assert if they error
                    continue
                }
                let resolvedModule = resolveExternalModuleName(enclosingDeclaration, importRef, true, getImportAttributesTypeForModuleSpecifier(importRef))
                if resolvedModule.isNone {
                    continue
                }
                let ref = getAliasForSymbolInContainer(resolvedModule, symbol)
                if ref.isNone {
                    continue
                }
                results.append(resolvedModule)
            }
            if !results.isEmpty {
                links.extendedContainersByFile[id] = results
                return results
            }
        }
        if links.extendedContainers.exists {
            return links.extendedContainers
        }
        // No results from files already being imported by this file - expand search (not location-specific, so cached)
        results = getExternalModuleContainers(symbol)
        links.extendedContainers = results.exists ? results : .empty
        return results
    }

    func getExternalModuleContainers(_ symbol: Symbol) -> Slice<Symbol> {
        if externalModuleContainers == nil { buildExternalModuleContainerIndex() }
        let index = externalModuleContainers!
        if !index.complete {
            // Re-entered from an alias resolved while building the index; answer this query without it.
            return scanExternalModuleContainers(symbol)
        }
        let containers = index.containersByTarget[getResolvedTarget(symbol)] ?? .none
        let parent = getParentOfSymbol(symbol)
        guard let parentOrder = index.order(of: parent) else { return containers }
        // The parent module contains the symbol even when the symbol is absent from its exports.
        if case let (at, found) = containers.binarySearch(parentOrder, { container, order in compare(index.order(of: container) ?? 0, order) }), !found {
            return containers.cloned().inserting(parent, at: at)
        }
        return containers
    }

    func buildExternalModuleContainerIndex() {
        let index = ExternalModuleContainerIndex()
        externalModuleContainers = index
        for (order, programFile) in program.files.enumerated() {
            // The trees of leaves may be gone.
            if programFile.source.isLeaf || !programFile.source.isExternalModule {
                continue
            }
            let file = programFile.source.node.asSourceFile
            if ExternalModuleContainerIndex.isPlain(file) {
                index.plainFiles[file] = order
                continue
            }
            file.file.bindIfNeeded(scanCache)
            let container = getSymbolOfDeclaration(file.node)
            index.moduleOrder[container] = order
            for (name, exported) in getExportsOfSymbol(container) {
                if isIdentifierExportName(name) {
                    index.add(getResolvedTarget(exported), container)
                }
            }
            if case let exportEquals = container.exports[SymbolName.exportEquals], exportEquals.exists {
                index.add(getResolvedTarget(exportEquals), container)
            }
        }
        index.complete = true
    }

    func scanExternalModuleContainers(_ symbol: Symbol) -> Slice<Symbol> {
        var containers: Slice<Symbol> = .none
        for programFile in program.files {
            if programFile.source.isLeaf || !programFile.source.isExternalModule {
                continue
            }
            let file = programFile.source.node.asSourceFile
            file.file.bindIfNeeded(scanCache)
            if case let container = getSymbolOfDeclaration(file.node), getAliasForSymbolInContainer(container, symbol).exists {
                containers.append(container)
            }
        }
        return containers
    }

    func getVariableDeclarationOfObjectLiteral(_ symbol: Symbol, _ meaning: SymbolFlags) -> Symbol {
        // If we're trying to reference some object literal in, eg `var a = { x: 1 }`, the symbol for the literal, `__object`, is distinct
        // from the symbol of the declaration it is being assigned to. Since we can use the declaration to refer to the literal, however,
        // we'd like to make that connection here - potentially causing us to paint the declaration's visibility, and therefore the literal.
        if !meaning.has(.value) {
            return .none
        }
        if symbol.declarationList.isEmpty {
            return .none
        }
        let firstDecl = symbol.declarationList[0]
        if firstDecl.parent.isNone {
            return .none
        }
        if !(firstDecl.parent.kind == .variableDeclaration) {
            return .none
        }
        if firstDecl.kind == .objectLiteralExpression && firstDecl == firstDecl.parent.initializer || firstDecl.kind == .typeLiteral && firstDecl == firstDecl.parent.type {
            return getSymbolOfDeclaration(firstDecl.parent)
        }
        return .none
    }

    func getExternalModuleContainer(_ declaration: Node) -> Symbol {
        let node = findAncestor(declaration, hasExternalModuleSymbol)
        if node.isNone {
            return .none
        }
        return getSymbolOfDeclaration(node)
    }

    func getFileSymbolIfFileSymbolExportEqualsContainer(_ d: Node, _ container: Symbol) -> Symbol {
        let fileSymbol = getExternalModuleContainer(d)
        if fileSymbol.isNone || fileSymbol.exports.isNone {
            return .none
        }
        let (exported, ok) = fileSymbol.exports.lookup(SymbolName.exportEquals)
        if !ok || exported.isNone {
            return .none
        }
        if getSymbolIfSameReference(exported, container).exists {
            return fileSymbol
        }
        return .none
    }

    /**
    * Attempts to find the symbol corresponding to the container a symbol is in - usually this
    * is just its' `.parent`, but for locals, this value is `undefined`
     */
    func getContainersOfSymbol(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Slice<Symbol> {
        let container = getParentOfSymbol(symbol)
        // Type parameters end up in the `members` lists but are not externally visible
        if container.exists && (!symbol.flags.has(.typeParameter)) {
            return getWithAlternativeContainers(container, symbol, enclosingDeclaration, meaning)
        }
        var candidates: Slice<Symbol> = .none
        for d in symbol.declarationList {
            if !isAmbientModule(d) && d.parent.exists {
                // direct children of a module
                if hasNonGlobalAugmentationExternalModuleSymbol(d.parent) {
                    let sym = getSymbolOfDeclaration(d.parent)
                    if sym.exists && !candidates.contains(sym) {
                        candidates.append(sym)
                    }
                    continue
                }
                // export ='d member of an ambient module
                if d.parent.kind == .moduleBlock && d.parent.parent.exists && resolveExternalModuleSymbol(getSymbolOfDeclaration(d.parent.parent), false) == symbol {
                    let sym = getSymbolOfDeclaration(d.parent.parent)
                    if sym.exists && !candidates.contains(sym) {
                        candidates.append(sym)
                    }
                    continue
                }
            }
            if d.kind == .classExpression && d.parent.kind == .binaryExpression && d.parent.asBinaryExpression.operatorToken.kind == .equalsToken && isAccessExpression(d.parent.asBinaryExpression.left) && isEntityNameExpression(d.parent.asBinaryExpression.left.expression) {
                if isModuleExportsAccessExpression(d.parent.asBinaryExpression.left) || isExportsIdentifier(d.parent.asBinaryExpression.left.expression) {
                    let sym = getSymbolOfDeclaration(d.sourceFile.node)
                    if sym.exists && !candidates.contains(sym) {
                        candidates.append(sym)
                    }
                    continue
                }
                checkExpressionCached(d.parent.asBinaryExpression.left.expression)
                let sym = symbolNodeLinks.get(d.parent.asBinaryExpression.left.expression).resolvedSymbol
                if sym.exists && !candidates.contains(sym) {
                    candidates.append(sym)
                }
                continue
            }
        }
        if candidates.isEmpty {
            return .none
        }
        var bestContainers: Slice<Symbol> = .none
        var alternativeContainers: Slice<Symbol> = .none
        for container in candidates {
            if getAliasForSymbolInContainer(container, symbol).isNone {
                continue
            }
            let allAlts = getWithAlternativeContainers(container, symbol, enclosingDeclaration, meaning)
            if allAlts.isEmpty {
                continue
            }
            bestContainers.append(allAlts[0])
            alternativeContainers.append(contentsOf: allAlts.dropFirst(1))
        }
        return bestContainers.appending(contentsOf: alternativeContainers)
    }

    func getAliasForSymbolInContainer(_ container: Symbol, _ symbol: Symbol) -> Symbol {
        if container == getParentOfSymbol(symbol) {
            // fast path, `symbol` is either already the alias or isn't aliased
            return symbol
        }
        // Check if container is a thing with an `export=` which points directly at `symbol`, and if so, return
        // the container itself as the alias for the symbol
        if container.exports.exists {
            let (exportEquals, ok) = container.exports.lookup(SymbolName.exportEquals)
            if ok && exportEquals.exists && getSymbolIfSameReference(exportEquals, symbol).exists {
                return container
            }
        }
        let exports = getExportsOfSymbol(container)
        let (quick, ok) = exports.lookup(symbol.name)
        if ok && quick.exists && isIdentifierExportName(quick.name) && getSymbolIfSameReference(quick, symbol).exists {
            return quick
        }
        var candidates: Slice<Symbol> = .none
        for (name, exported) in exports {
            if isIdentifierExportName(name) && getSymbolIfSameReference(exported, symbol).exists {
                candidates.append(exported)
            }
        }
        if !candidates.isEmpty {
            sortSymbols(candidates)  // _must_ sort exports for stable results - symbol table is randomly iterated
            return candidates[0]
        }
        return .none
    }

    func getAccessibleSymbolChain(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags, _ useOnlyExternalAliasing: Bool) -> Slice<Symbol> {
        return getAccessibleSymbolChainEx(AccessibleSymbolChainContext.make(symbol: symbol, enclosingDeclaration: enclosingDeclaration, meaning: meaning, useOnlyExternalAliasing: useOnlyExternalAliasing, visitedSymbolTablesMap: Map<Int, Map<Int, Bool>>.make()))
    }

    func getAccessibleSymbolChainEx(_ ctx: AccessibleSymbolChainContext) -> Slice<Symbol> {
        if ctx.symbol.isNone {
            return .none
        }
        if isPropertyOrMethodDeclarationSymbol(ctx.symbol) {
            return .none
        }
        // Go from enclosingDeclaration to the first scope we check, so the cache is keyed off the scope and thus shared more
        var firstRelevantLocation: Node = .none
        someSymbolTableInScope(ctx.enclosingDeclaration, { (_: SymbolTable, _: Int, _: Bool, _: Bool, node: Node) -> Bool in
            firstRelevantLocation = node
            return true
        })
        let links = symbolContainerLinks.get(ctx.symbol)
        let linkKey = AccessibleChainCacheKey(useOnlyExternalAliasing: ctx.useOnlyExternalAliasing, location: firstRelevantLocation, meaning: ctx.meaning)
        if links.accessibleChainCache.isNone {
            links.accessibleChainCache = Map<AccessibleChainCacheKey, Slice<Symbol>>.make()
        }
        let (existing, ok) = links.accessibleChainCache.lookup(linkKey)
        if ok {
            return existing
        }
        var result: Slice<Symbol> = .none
        someSymbolTableInScope(ctx.enclosingDeclaration, { (t: SymbolTable, tableId: Int, ignoreQualification: Bool, isLocalNameLookup: Bool, _: Node) -> Bool in
            let res = getAccessibleSymbolChainFromSymbolTable(ctx, t, tableId, ignoreQualification, isLocalNameLookup)
            if !res.isEmpty {
                result = res
                return true
            }
            return false
        })
        links.accessibleChainCache[linkKey] = result
        return result
    }

    /**
    * @param {ignoreQualification} boolean Set when a symbol is being looked for through the exports of another symbol (meaning we have a route to qualify it already)
     */
    func getAccessibleSymbolChainFromSymbolTable(_ ctx: AccessibleSymbolChainContext, _ t: SymbolTable, _ tableId: Int, _ ignoreQualification: Bool, _ isLocalNameLookup: Bool) -> Slice<Symbol> {
        let symId = Int(ctx.symbol.raw)
        var (visitedSymbolTables, ok) = ctx.visitedSymbolTablesMap.lookup(symId)
        if !ok {
            visitedSymbolTables = Map<Int, Bool>.make()
            ctx.visitedSymbolTablesMap[symId] = visitedSymbolTables
        }
        let (_, present) = visitedSymbolTables.lookup(tableId)
        if present {
            return .none
        }
        visitedSymbolTables[tableId] = Bool()
        let res = trySymbolTable(ctx, t, tableId, ignoreQualification, isLocalNameLookup)
        visitedSymbolTables.remove(tableId)
        return res
    }

    // getSymbolTableAliases returns only the alias symbols from a symbol table,
    // caching the result by tableId to avoid repeated iteration over large tables.
    // Members tables are skipped entirely since someSymbolTableInScope filters them
    // to SymbolFlagsType & ^SymbolFlagsAssignment, which never includes aliases.
    func getSymbolTableAliases(_ symbols: SymbolTable, _ tableId: Int) -> Slice<Symbol> {
        let kind = tableId & SymbolTableID.mask
        // Members tables never contain alias symbols; skip entirely.
        if kind == SymbolTableID.members {
            return .none
        }
        // Cache globals and exports tables (which are large and revisited often).
        // Locals tables are small and per-scope, so they are filtered but not cached.
        if kind == SymbolTableID.globals || kind == SymbolTableID.exports || kind == SymbolTableID.resolvedExports {
            if symbolTableAliasCache.exists {
                if case let (aliases, ok) = symbolTableAliasCache.lookup(tableId), ok {
                    return aliases
                }
            }
        }
        var aliases: Slice<Symbol> = .none
        for (_, sym) in symbols {
            if sym.flags.has(.alias) {
                aliases.append(sym)
            }
        }
        if kind == SymbolTableID.globals || kind == SymbolTableID.exports || kind == SymbolTableID.resolvedExports {
            if symbolTableAliasCache.isNone {
                symbolTableAliasCache = Map<Int, Slice<Symbol>>.make()
            }
            symbolTableAliasCache[tableId] = aliases
        }
        return aliases
    }

    func trySymbolTable(_ ctx: AccessibleSymbolChainContext, _ symbols: SymbolTable, _ tableId: Int, _ ignoreQualification: Bool, _ isLocalNameLookup: Bool) -> Slice<Symbol> {
        let isGlobals = tableId == SymbolTableID.globals
        // If symbol is directly available by its name in the symbol table
        let (res, ok) = symbols.lookup(ctx.symbol.name)
        if ok && res.exists && isAccessible(ctx, res, .none, ignoreQualification) {
            return .of(ctx.symbol)
        }
        var candidateChains: Slice<Slice<Symbol>> = .none
        // Check for ExportSymbol by direct name lookup rather than discovering it during
        // the alias iteration below (where it would never match, since only alias-flagged
        // symbols are iterated).
        if ok && res.exists && res.exportSymbol.exists {
            if isAccessible(ctx, getMergedSymbol(res.exportSymbol), .none, ignoreQualification) {
                candidateChains.append(.of(ctx.symbol))
            }
        }
        // Iterate only alias symbols from the table (cached per tableId).
        // This avoids iterating thousands of non-alias symbols in large tables like globals.
        for symbolFromSymbolTable in getSymbolTableAliases(symbols, tableId) {
            // for every non-default, non-export= alias symbol in scope, check if it refers to or can chain to the target symbol
            if symbolFromSymbolTable.name != SymbolName.exportEquals && symbolFromSymbolTable.name != SymbolName.default && !(isUMDExportSymbol(symbolFromSymbolTable) && ctx.enclosingDeclaration.exists && ctx.enclosingDeclaration.sourceFile.isExternalModule) && (!ctx.useOnlyExternalAliasing || symbolFromSymbolTable.declarationList.some(isExternalModuleImportEqualsDeclaration)) && (isLocalNameLookup && !symbolFromSymbolTable.declarationList.some(isNamespaceReexportDeclaration) || !isLocalNameLookup) && (ignoreQualification || getDeclarationsOfKind(symbolFromSymbolTable, .exportSpecifier).isEmpty) && (!ignoreQualification || ctx.meaning & .value == .value || isIdentifierExportName(symbolFromSymbolTable.name)) {
                let resolvedImportedSymbol = resolveAlias(symbolFromSymbolTable)
                let candidate = getCandidateListForSymbol(ctx, symbolFromSymbolTable, resolvedImportedSymbol, ignoreQualification)
                if !candidate.isEmpty {
                    candidateChains.append(candidate)
                }
            }
        }
        if !candidateChains.isEmpty {
            // pick first, shortest
            candidateChains.sort(compareSymbolChainsWorker)
            return candidateChains[0]
        }
        // If there's no result and we're looking at the global symbol table, treat `globalThis` like an alias and try to lookup thru that
        if isGlobals {
            return getCandidateListForSymbol(ctx, globalThisSymbol, globalThisSymbol, ignoreQualification)
        }
        return .none
    }

    func compareSymbolChainsWorker(_ a: Slice<Symbol>, _ b: Slice<Symbol>) -> Int {
        let chainLen = a.count - b.count
        if chainLen != 0 {
            return chainLen
        }
        var idx = 0
        while idx < a.count {
            let comparison = compareSymbols(a[idx], b[idx])
            if comparison != 0 {
                return comparison
            }
            idx += 1
        }
        return 0
    }

    func getCandidateListForSymbol(_ ctx: AccessibleSymbolChainContext, _ symbolFromSymbolTable: Symbol, _ resolvedImportedSymbol: Symbol, _ ignoreQualification: Bool) -> Slice<Symbol> {
        if isAccessible(ctx, symbolFromSymbolTable, resolvedImportedSymbol, ignoreQualification) {
            return .of(symbolFromSymbolTable)
        }
        // Look in the exported members, if we can find accessibleSymbolChain, symbol is accessible using this chain
        // but only if the symbolFromSymbolTable can be qualified
        let candidateTable = getExportsOfSymbol(resolvedImportedSymbol)
        if candidateTable.isNone {
            return .none
        }
        let candidateTableId = symbolTableIDFromResolvedExports(resolvedImportedSymbol)
        let accessibleSymbolsFromExports = getAccessibleSymbolChainFromSymbolTable(ctx, candidateTable, candidateTableId, true, false)
        if accessibleSymbolsFromExports.isEmpty {
            return .none
        }
        if !canQualifySymbol(ctx, symbolFromSymbolTable, getQualifiedLeftMeaning(ctx.meaning)) {
            return .none
        }
        return .of(symbolFromSymbolTable).appending(contentsOf: accessibleSymbolsFromExports)
    }

    func isAccessible(_ ctx: AccessibleSymbolChainContext, _ symbolFromSymbolTable: Symbol, _ resolvedAliasSymbol: Symbol, _ ignoreQualification: Bool) -> Bool {
        var resolvedAliasSymbol = resolvedAliasSymbol
        var likeSymbols = false
        if ctx.symbol == resolvedAliasSymbol {
            likeSymbols = true
        }
        if ctx.symbol == symbolFromSymbolTable {
            likeSymbols = true
        }
        let symbol = getMergedSymbol(ctx.symbol)
        if symbol == getMergedSymbol(resolvedAliasSymbol) {
            likeSymbols = true
        }
        if symbol == getMergedSymbol(symbolFromSymbolTable) {
            likeSymbols = true
        }
        if !likeSymbols && resolvedAliasSymbol.exists && resolvedAliasSymbol.flags.has(.alias) {
            var seenAliases: HandleSet<Symbol> = .none
            while resolvedAliasSymbol.flags.has(.alias) && !seenAliases.contains(resolvedAliasSymbol) {
                seenAliases.insert(resolvedAliasSymbol)
                resolvedAliasSymbol = getMergedSymbol(resolveAlias(resolvedAliasSymbol))
                if symbol == resolvedAliasSymbol {
                    likeSymbols = true
                    break
                }
            }
        }
        if !likeSymbols {
            return false
        }
        // if the symbolFromSymbolTable is not external module (it could be if it was determined as ambient external module and would be in globals table)
        // and if symbolFromSymbolTable or alias resolution matches the symbol,
        // check the symbol can be qualified, it is only then this symbol is accessible
        return !symbolFromSymbolTable.declarationList.some(hasNonGlobalAugmentationExternalModuleSymbol) && (ignoreQualification || canQualifySymbol(ctx, getMergedSymbol(symbolFromSymbolTable), ctx.meaning))
    }

    func canQualifySymbol(_ ctx: AccessibleSymbolChainContext, _ symbolFromSymbolTable: Symbol, _ meaning: SymbolFlags) -> Bool {
        // If the symbol is equivalent and doesn't need further qualification, this symbol is accessible
        return !needsQualification(symbolFromSymbolTable, ctx.enclosingDeclaration, meaning) || !getAccessibleSymbolChainEx(AccessibleSymbolChainContext.make(symbol: symbolFromSymbolTable.parent, enclosingDeclaration: ctx.enclosingDeclaration, meaning: getQualifiedLeftMeaning(meaning), useOnlyExternalAliasing: ctx.useOnlyExternalAliasing, visitedSymbolTablesMap: ctx.visitedSymbolTablesMap)).isEmpty
    }

    func needsQualification(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Bool {
        var qualify = false
        someSymbolTableInScope(enclosingDeclaration, { (symbolTable: SymbolTable, _: Int, _: Bool, _: Bool, _: Node) -> Bool in
            // If symbol of this name is not available in the symbol table we are ok
            let (res, ok) = symbolTable.lookup(symbol.name)
            if !ok || res.isNone {
                return false
            }
            var symbolFromSymbolTable = getMergedSymbol(res)
            if symbolFromSymbolTable.isNone {
                // Continue to the next symbol table
                return false
            }
            // If the symbol with this name is present it should refer to the symbol
            if symbolFromSymbolTable == symbol {
                // No need to qualify
                return true
            }
            // Qualify if the symbol from symbol table has same meaning as expected
            let shouldResolveAlias = symbolFromSymbolTable.flags.has(.alias) && getDeclarationOfKind(symbolFromSymbolTable, .exportSpecifier).isNone
            if shouldResolveAlias {
                symbolFromSymbolTable = resolveAlias(symbolFromSymbolTable)
            }
            var flags = symbolFromSymbolTable.flags
            if shouldResolveAlias {
                flags = getSymbolFlags(symbolFromSymbolTable)
            }
            if flags.has(meaning) {
                qualify = true
                return true
            }
            // Continue to the next symbol table
            return false
        })
        return qualify
    }

    @discardableResult
    func someSymbolTableInScope(_ enclosingDeclaration: Node, _ callback: (SymbolTable, Int, Bool, Bool, Node) -> Bool) -> Bool {
        var location = enclosingDeclaration
        while location.exists {
            // Locals of a source file are not in scope (because they get merged into the global symbol table)
            if canHaveLocals(location) && location.locals.exists && !isGlobalSourceFile(location) {
                if callback(location.locals, symbolTableIDFromLocals(location), false, true, location) {
                    return true
                }
            }
            switch location.kind {
            case .sourceFile, .moduleDeclaration:
                if location.kind == .sourceFile && !isExternalOrCommonJSModule(location.asSourceFile) {
                    break
                }
                let sym = getSymbolOfDeclaration(getReparsedNodeForNode(location))
                if callback(sym.exports, symbolTableIDFromExports(sym), false, true, location) {
                    return true
                }
            case .classDeclaration, .classExpression, .interfaceDeclaration:
                // Type parameters are bound into `members` lists so they can merge across declarations
                // This is troublesome, since in all other respects, they behave like locals :cries:
                // TODO: the below is shared with similar code in `resolveName` - in fact, rephrasing all this symbol
                // lookup logic in terms of `resolveName` would be nice
                // The below is used to lookup type parameters within a class or interface, as they are added to the class/interface locals
                // These can never be latebound, so the symbol's raw members are sufficient. `getMembersOfNode` cannot be used, as it would
                // trigger resolving late-bound names, which we may already be in the process of doing while we're here!
                var table: SymbolTable = .none
                let sym = getSymbolOfDeclaration(location)
                // TODO: Should this filtered table be cached in some way?
                for (key, memberSymbol) in sym.members {
                    if memberSymbol.flags.has(.type & ~.assignment) {
                        if table.isNone {
                            table = SymbolTable.make()
                        }
                        table.set(key, memberSymbol)
                    }
                }
                if table.exists && callback(table, symbolTableIDFromMembers(sym), false, false, location) {
                    return true
                }
                // Class expression names (e.g., `B` in `class B {}`) are not stored in any
                // scope table — the binder uses bindAnonymousDeclaration. Expose the name
                // binding here so getAccessibleSymbolChain can resolve self-references.
                // This mirrors the special casing of class expression names in
                // (*NameResolver).Resolve; if class names are ever bound differently
                // (e.g., via class-local type aliases), both sites should be updated.
                if location.kind == .classExpression && location.asClassExpression.name.exists {
                    let nameTable = getClassExpressionNameTable(location)
                    if nameTable.exists && callback(nameTable, symbolTableIDFromLocals(location), false, true, location) {
                        return true
                    }
                }
            default:
                break
            }
            location = location.parent
        }
        return callback(globals, symbolTableIDFromGlobals(), false, true, .none)
    }

    // getClassExpressionNameTable returns a cached symbol table containing the class
    // expression's name binding. Class expression names are bound via
    // bindAnonymousDeclaration and aren't stored in any container's locals, so this
    // synthesized table lets someSymbolTableInScope expose them during accessibility checks.
    func getClassExpressionNameTable(_ location: Node) -> SymbolTable {
        let nodeId = Int(location.raw)
        if classExpressionNameTables.exists {
            if case let (table, ok) = classExpressionNameTables.lookup(nodeId), ok {
                return table
            }
        }
        let classSymbol = getSymbolOfDeclaration(location)
        let nameText = location.asClassExpression.name.text
        if nameText.isEmpty || classSymbol.isNone {
            return .none
        }
        let table = SymbolTable.make()
        table.set(nameText, classSymbol)
        if classExpressionNameTables.isNone {
            classExpressionNameTables = Map<Int, SymbolTable>.make()
        }
        classExpressionNameTables[nodeId] = table
        return table
    }

    /**
     * Check if the given symbol in given enclosing declaration is accessible and mark all associated alias to be visible if requested
     *
     * @param symbol a Symbol to check if accessible
     * @param enclosingDeclaration a Node containing reference to the symbol
     * @param meaning a SymbolFlags to check if such meaning of the symbol is accessible
     * @param shouldComputeAliasToMakeVisible a boolean value to indicate whether to return aliases to be mark visible in case the symbol is accessible
     */
    func isSymbolAccessible(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags, _ shouldComputeAliasesToMakeVisible: Bool) -> SymbolAccessibilityResult {
        return isSymbolAccessibleWorker(symbol, enclosingDeclaration, meaning, shouldComputeAliasesToMakeVisible, true)
    }

    func isSymbolAccessibleWorker(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags, _ shouldComputeAliasesToMakeVisible: Bool, _ allowModules: Bool) -> SymbolAccessibilityResult {
        if symbol.exists && enclosingDeclaration.exists {
            let result = isAnySymbolAccessible(.of(symbol), enclosingDeclaration, symbol, meaning, shouldComputeAliasesToMakeVisible, allowModules)
            if result.exists {
                return result
            }
            // This could be a symbol that is not exported in the external module
            // or it could be a symbol from different external module that is not aliased and hence cannot be named
            let symbolExternalModule = symbol.declarationList.firstNonNil(getExternalModuleContainer)
            if symbolExternalModule.exists {
                let enclosingExternalModule = getExternalModuleContainer(enclosingDeclaration)
                if symbolExternalModule != enclosingExternalModule {
                    // name from different external module that is not visible
                    return SymbolAccessibilityResult.make(accessibility: .cannotBeNamed, errorSymbolName: symbolToStringEx(symbol, enclosingDeclaration, meaning, .allowAnyNodeKind), errorNode: enclosingDeclaration.isInJavaScriptFile ? enclosingDeclaration : .none, errorModuleName: symbolToString(symbolExternalModule))
                }
            }
            // Just a local name that is not accessible
            return SymbolAccessibilityResult.make(accessibility: .notAccessible, errorSymbolName: symbolToStringEx(symbol, enclosingDeclaration, meaning, .allowAnyNodeKind))
        }
        return SymbolAccessibilityResult.make(accessibility: .accessible)
    }
}

func hasNonGlobalAugmentationExternalModuleSymbol(_ declaration: Node) -> Bool {
    return isModuleWithStringLiteralName(declaration) || (declaration.kind == .sourceFile && isExternalOrCommonJSModule(declaration.asSourceFile))
}

func getQualifiedLeftMeaning(_ rightMeaning: SymbolFlags) -> SymbolFlags {
    // If we are looking in value space, the parent meaning is value, other wise it is namespace
    if rightMeaning == .value {
        return .value
    }
    return .namespace
}

func hasExternalModuleSymbol(_ declaration: Node) -> Bool {
    return isAmbientModule(declaration) || (declaration.kind == .sourceFile && isExternalOrCommonJSModule(declaration.asSourceFile))
}

// isIdentifierExportName reports whether an export can be written as the
// qualifier of an import type, such as `b` in `import("a").b`. Exports with
// string literal names, such as `export { x as "a b" }`, cannot.
func isIdentifierExportName(_ name: Text) -> Bool {
    return isIdentifierText(name, .standard)
}

func symbolTableIDFromLocals(_ node: Node) -> Int {
    return SymbolTableID.locals | Int(node.raw)
}

func symbolTableIDFromExports(_ sym: Symbol) -> Int {
    return SymbolTableID.exports | Int(sym.raw)
}

// symbolTableIDFromResolvedExports returns an ID for resolved/derived export tables
// (e.g. from getExportsOfSymbol/getExportsOfModule which may include export * resolution
// and late-bound members). This is distinct from symbolTableIDFromExports to prevent
// cache collisions with raw sym.Exports tables passed by someSymbolTableInScope.
func symbolTableIDFromResolvedExports(_ sym: Symbol) -> Int {
    return SymbolTableID.resolvedExports | Int(sym.raw)
}

func symbolTableIDFromMembers(_ sym: Symbol) -> Int {
    return SymbolTableID.members | Int(sym.raw)
}

func symbolTableIDFromGlobals() -> Int {
    return SymbolTableID.globals
}

func isUMDExportSymbol(_ symbol: Symbol) -> Bool {
    return symbol.exists && !symbol.declarationList.isEmpty && symbol.declarationList[0].exists && symbol.declarationList[0].kind == .namespaceExportDeclaration
}

func isNamespaceReexportDeclaration(_ node: Node) -> Bool {
    return node.kind == .namespaceExport && node.parent.moduleSpecifier.exists
}

func isPropertyOrMethodDeclarationSymbol(_ symbol: Symbol) -> Bool {
    if !symbol.declarationList.isEmpty {
        for declaration in symbol.declarationList {
            switch declaration.kind {
            case .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor:
                continue
            default:
                return false
            }
        }
        return true
    }
    return false
}
