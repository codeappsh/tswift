extension DeclarationTransformer {
    func transformAndReplaceLatePaintedStatements(_ statements: NodeList) -> NodeList {
        // This is a `while` loop because `handleSymbolAccessibilityError` can see additional import aliases marked as visible during
        // error handling which must now be included in the output and themselves checked for errors.
        // For example:
        // ```
        // module A {
        //   export module Q {}
        //   import B = Q;
        //   import C = B;
        //   export import D = C;
        // }
        // ```
        // In such a scenario, only Q and D are initially visible, but we don't consider imports as private names - instead we say they if they are referenced they must
        // be recorded. So while checking D's visibility we mark C as visible, then we must check C which in turn marks B, completing the chain of
        // dependent imports and allowing a valid declaration file output. Today, this dependent alias marking only happens for internal import aliases.
        while true {
            if state.lateMarkedStatements.isEmpty {
                break
            }
            let next = state.lateMarkedStatements[0]
            state.lateMarkedStatements = state.lateMarkedStatements.dropFirst(1)
            let saveNeedsDeclare = needsDeclare
            needsDeclare = next.parent.exists && next.parent.kind == .sourceFile
            let result = transformTopLevelDeclaration(next)
            needsDeclare = saveNeedsDeclare
            let original = context.mostOriginal(next)
            let id = Int(original.raw)
            lateStatementReplacementMap[id] = result
        }
        // And lastly, we need to get the final form of all those indetermine import declarations from before and add them to the output list
        // (and remove them from the set to examine for outter declarations)
        var results = Slice<Node>(capacity: statements.nodes.count)
        for statement in statements.nodes {
            if !isLateVisibilityPaintedStatement(statement) {
                results.append(statement)
                continue
            }
            let original = context.mostOriginal(statement)
            let id = Int(original.raw)
            let (replacement, ok) = lateStatementReplacementMap.lookup(id)
            if !ok {
                results.append(statement)
                continue  // not replaced
            }
            if replacement.isNone {
                continue  // deleted
            }
            if replacement.kind == .syntaxList {
                if !needsScopeFixMarker || !resultHasExternalModuleIndicator {
                    for elem in replacement.asSyntaxList.children {
                        if needsScopeMarker(elem) {
                            needsScopeFixMarker = true
                        }
                        if statement.parent.kind == .sourceFile && isExternalModuleIndicator(elem) {
                            resultHasExternalModuleIndicator = true
                        }
                    }
                }
                results.append(contentsOf: replacement.asSyntaxList.children.nodes)
            } else {
                if needsScopeMarker(replacement) {
                    needsScopeFixMarker = true
                }
                if statement.parent.kind == .sourceFile && isExternalModuleIndicator(replacement) {
                    resultHasExternalModuleIndicator = true
                }
                results.append(replacement)
            }
        }
        return f.makeNodeList(results)
    }

    func visitDeclarationStatements(_ input: Node) -> Node {
        if shouldStripInternal(input) {
            return .none
        }
        switch input.kind {
        case .exportDeclaration:
            if input.parent.kind == .sourceFile {
                resultHasExternalModuleIndicator = true
            }
            resultHasScopeMarker = true
            // Rewrite external module names if necessary
            return context.update(input.asExportDeclaration) { $0.moduleSpecifier = rewriteModuleSpecifier(input, input.moduleSpecifier) }
        case .exportAssignment:
            return transformExportAssignment(input, input, input.expression, input.asExportAssignment.isExportEquals)
        default:
            let id = Int(context.mostOriginal(input).raw)
            if lateStatementReplacementMap[id].isNone {
                // Don't actually transform yet; just leave as original node - will be elided/swapped by late pass
                lateStatementReplacementMap[id] = transformTopLevelDeclaration(input)
            }
            return input
        }
    }
}
