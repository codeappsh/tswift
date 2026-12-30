extension Checker {
    func newSymbolEx(_ flags: SymbolFlags, _ name: Text, _ checkFlags: CheckFlags) -> Symbol {
        let result = newSymbol(flags, name)
        result.checkFlags = checkFlags
        return result
    }

    func newParameter(_ name: Text, _ t: Type) -> Symbol {
        let symbol = newSymbol(.functionScopedVariable, name)
        valueSymbolLinks.get(symbol).resolvedType = t
        return symbol
    }

    func newProperty(_ name: Text, _ t: Type) -> Symbol {
        let symbol = newSymbol(.property, name)
        valueSymbolLinks.get(symbol).resolvedType = t
        return symbol
    }

    func combineSymbolTables(_ first: SymbolTable, _ second: SymbolTable) -> SymbolTable {
        if first.count == 0 {
            return second
        }
        if second.count == 0 {
            return first
        }
        let combined = SymbolTable.make()
        mergeSymbolTable(combined, first, false, .none)
        mergeSymbolTable(combined, second, false, .none)
        return combined
    }

    func mergeSymbolTable(_ target: SymbolTable, _ source: SymbolTable, _ unidirectional: Bool, _ mergedParent: Symbol) {
        for (id, sourceSymbol) in source {
            let targetSymbol = target[id]
            var merged: Symbol = .none
            if targetSymbol.exists {
                merged = mergeSymbol(targetSymbol, sourceSymbol, unidirectional)
            } else {
                merged = getMergedSymbol(sourceSymbol)
            }
            if mergedParent.exists && targetSymbol.exists {
                // If a merge was performed on the target symbol, set its parent to the merged parent that initiated the merge
                // of its exports. Otherwise, `merged` came only from `sourceSymbol` and can keep its parent:
                //
                // // a.ts
                // export interface A { x: number; }
                //
                // // b.ts
                // declare module "./a" {
                //   interface A { y: number; }
                //   interface B {}
                // }
                //
                // When merging the module augmentation into a.ts, the symbol for `A` will itself be merged, so its parent
                // should be the merged module symbol. But the symbol for `B` has only one declaration, so its parent should
                // be the module augmentation symbol, which contains its only declaration.
                if merged.flags.has(.transient) {
                    merged.parent = mergedParent
                }
            }
            target.set(id, merged)
        }
    }

    /**
     * Note: if target is transient, then it is mutable, and mergeSymbol with both mutate and return it.
     * If target is not transient, mergeSymbol will produce a transient clone, mutate that and return it.
     */
    @discardableResult
    func mergeSymbol(_ target: Symbol, _ source: Symbol, _ unidirectional: Bool) -> Symbol {
        var target = target
        if !target.flags.has(getExcludedSymbolFlags(source.flags)) || (source.flags | target.flags).has(.assignment) {
            if source == target {
                // This can happen when an export assigned namespace exports something also erroneously exported at the top level
                // See `declarationFileNoCrashOnExtraExportModifier` for an example
                return target
            }
            if !target.flags.has(.transient) {
                let resolvedTarget = resolveSymbol(target)
                if resolvedTarget == unknownSymbol {
                    return source
                }
                if !resolvedTarget.flags.has(getExcludedSymbolFlags(source.flags)) || (source.flags | resolvedTarget.flags).has(.assignment) {
                    target = cloneSymbol(resolvedTarget)
                } else {
                    reportMergeSymbolError(target, source)
                    return source
                }
            }
            // Javascript static-property-assignment declarations always merge, even though they are also values
            if source.flags.has(.valueModule) && target.flags.has(.valueModule) && target.flags.has(.constEnumOnlyModule) && !source.flags.has(.constEnumOnlyModule) {
                // reset flag when merging instantiated module into value module that has only const enums
                target.flags = target.flags & ~.constEnumOnlyModule
            }
            var sourceFlags = source.flags
            if !target.flags.has(.constEnumOnlyModule) {
                sourceFlags &= ~.constEnumOnlyModule
            }
            target.flags = target.flags | sourceFlags
            if source.valueDeclaration.exists {
                target.setValueDeclaration(source.valueDeclaration)
            }
            target.declarationList = target.declarationList.appending(contentsOf: source.declarationList)
            if source.members.exists {
                mergeSymbolTable(target.membersForAdding, source.members, unidirectional, .none)
            }
            if source.exports.exists {
                mergeSymbolTable(target.exportsForAdding, source.exports, unidirectional, target)
            }
            if !unidirectional {
                recordMergedSymbol(target, source)
            }
        } else if target.flags.has(.namespaceModule) {
            // Do not report an error when merging `var globalThis` with the built-in `globalThis`,
            // as we will already report a "Declaration name conflicts..." error, and this error
            // won't make much sense.
            if target != globalThisSymbol {
                error(getNameOfDeclaration(getFirstDeclaration(source)), .cannot_augment_module_0_with_value_exports_because_it_resolves_to_a_non_module_entity, [.string(symbolToString(target))])
            }
        } else {
            reportMergeSymbolError(target, source)
        }
        return target
    }

    func reportMergeSymbolError(_ target: Symbol, _ source: Symbol) {
        let isEitherEnum = target.flags.has(.enum) || source.flags.has(.enum)
        let isEitherBlockScoped = target.flags.has(.blockScopedVariable) || source.flags.has(.blockScopedVariable)
        var message: Message!
        if isEitherEnum {
            message = .enum_declarations_can_only_merge_with_namespace_or_other_enum_declarations
        } else if isEitherBlockScoped {
            message = .cannot_redeclare_block_scoped_variable_0
        } else {
            message = .duplicate_identifier_0
        }
        let sourceSymbolFile = getFirstDeclaration(source).sourceFile
        let targetSymbolFile = getFirstDeclaration(target).sourceFile
        let isSourcePlainJS = isPlainJSFile(sourceSymbolFile, compilerOptions.checkJs)
        let isTargetPlainJS = isPlainJSFile(targetSymbolFile, compilerOptions.checkJs)
        let symbolName = symbolToString(source)
        if !isSourcePlainJS {
            addDuplicateDeclarationErrorsForSymbols(source, message, symbolName, target)
        }
        if !isTargetPlainJS {
            addDuplicateDeclarationErrorsForSymbols(target, message, symbolName, source)
        }
    }

    func addDuplicateDeclarationErrorsForSymbols(_ target: Symbol, _ message: Message!, _ symbolName: Text, _ source: Symbol) {
        for node in target.declarationList {
            addDuplicateDeclarationError(node, message, symbolName, source.declarationList)
        }
    }

    func addDuplicateDeclarationError(_ node: Node, _ message: Message!, _ symbolName: Text, _ relatedNodes: Slice<Node>) {
        var errorNode = getAdjustedNodeForError(node)
        if errorNode.isNone {
            errorNode = node
        }
        let err: Diagnostic! = lookupOrIssueError(errorNode, message, [.string(symbolName)])
        for relatedNode in relatedNodes {
            let adjustedNode = getAdjustedNodeForError(relatedNode)
            if adjustedNode == errorNode {
                continue
            }
            let leadingMessage: Diagnostic! = createDiagnosticForNode(adjustedNode, .x_0_was_also_declared_here, [.string(symbolName)])
            let followOnMessage: Diagnostic! = createDiagnosticForNode(adjustedNode, .x_and_here)
            if err.relatedInformation.count >= 5 || err.relatedInformation.some({ d in d.compare(followOnMessage) == 0 || d.compare(leadingMessage) == 0 }) {
                continue
            }
            if err.relatedInformation.isEmpty {
                err.addRelatedInfo(leadingMessage)
            } else {
                err.addRelatedInfo(followOnMessage)
            }
        }
    }

    func lookupOrIssueError(_ location: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
        return addDiagnostic(newDiagnosticForNode(location, message, args))
    }

    func cloneSymbol(_ symbol: Symbol) -> Symbol {
        let result = newSymbol(symbol.flags, symbol.name)
        // Force reallocation if anything is ever appended to declarations
        result.declarationList = symbol.declarationList.clipped(0, symbol.declarationList.count)
        result.parent = symbol.parent
        result.valueDeclaration = symbol.valueDeclaration
        result.members = symbol.members.cloned()
        result.exports = symbol.exports.cloned()
        recordMergedSymbol(result, symbol)
        return result
    }

    func getMergedSymbol(_ symbol: Symbol) -> Symbol {
        if symbol.exists {
            let merged = mergedSymbols.get(symbol).value
            if merged.exists {
                return merged
            }
        }
        return symbol
    }

    func getParentOfSymbol(_ symbol: Symbol) -> Symbol {
        if symbol.parent.exists {
            return getMergedSymbol(getLateBoundSymbol(symbol.parent))
        }
        return .none
    }

    func recordMergedSymbol(_ target: Symbol, _ source: Symbol) {
        mergedSymbols.get(source).value = target
    }

    func getResolvedTarget(_ symbol: Symbol) -> Symbol {
        return getMergedSymbol(resolveSymbol(getMergedSymbol(symbol)))
    }

    func getSymbolIfSameReference(_ s1: Symbol, _ s2: Symbol) -> Symbol {
        if getResolvedTarget(s1) == getResolvedTarget(s2) {
            return s1
        }
        return .none
    }

    func getExportSymbolOfValueSymbolIfExported(_ symbol: Symbol) -> Symbol {
        var symbol = symbol
        if symbol.exists && symbol.flags.has(.exportValue) && symbol.exportSymbol.exists {
            symbol = symbol.exportSymbol
        }
        return getMergedSymbol(symbol)
    }

    func getSymbolOfDeclaration(_ node: Node) -> Symbol {
        let symbol = node.symbol
        if symbol.exists {
            return getMergedSymbol(getLateBoundSymbol(symbol))
        }
        return .none
    }

    // Get the merged symbol for a node. If you know the node is a `Declaration`, it is more type safe to
    // use use `getSymbolOfDeclaration` instead.
    func getSymbolOfNode(_ node: Node) -> Symbol {
        let data = node.declarationData
        if data.exists && data.symbol.exists {
            return getMergedSymbol(getLateBoundSymbol(data.symbol))
        }
        return .none
    }

    func getLateBoundSymbol(_ symbol: Symbol) -> Symbol {
        if !symbol.flags.has(.classMember) || symbol.name != SymbolName.computed {
            return symbol
        }
        let links = lateBoundLinks.get(symbol)
        if links.lateSymbol.isNone && symbol.declarationList.some(hasLateBindableName) {
            // force late binding of members/exports. This will set the late-bound symbol
            let parent = getMergedSymbol(symbol.parent)
            if symbol.declarationList.some(hasStaticModifier) {
                getExportsOfSymbol(parent)
            } else {
                getMembersOfSymbol(parent)
            }
        }
        if links.lateSymbol.isNone {
            links.lateSymbol = symbol
        }
        return links.lateSymbol
    }

    func resolveSymbol(_ symbol: Symbol) -> Symbol {
        return resolveSymbolEx(symbol, false)
    }

    func resolveSymbolEx(_ symbol: Symbol, _ dontResolveAlias: Bool) -> Symbol {
        if !dontResolveAlias && isNonLocalAlias(symbol, .value | .type | .namespace) {
            return resolveAlias(symbol)
        }
        return symbol
    }
}
