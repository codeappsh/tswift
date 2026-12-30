extension NodeBuilderImpl {
    func reuseNode(_ node: Node) -> Node {
        if node.isNone {
            return node
        }
        return tryReuseExistingNodeHelper(node)
    }

    func tryJSTypeNodeToTypeNode(_ node: Node) -> Node {
        return reuseNode(node)
    }

    func reuseName(_ node: Node, _ isMethod: Bool) -> Node {
        let res = reuseNode(node)
        if res.isNone {
            return res
        }
        let (text, ok) = tryGetTextOfPropertyName(res)
        if !ok {
            return res
        }
        let kind = classifyPropertyName(text, res.kind == .stringLiteral, isMethod)
        if res.kind == .identifier && kind == .identifier {
            return res
        }
        if res.kind == .stringLiteral && kind == .stringLiteral {
            return res
        }
        var renamed: Node = .none
        switch kind {
        case .identifier:
            renamed = newIdentifier(text, .none)
        case .stringLiteral:
            renamed = f.makeStringLiteral(text: text, tokenFlags: .none)
        default:
            return res
        }
        e.setOriginal(renamed, res)
        return setTextRange(renamed, res)
    }

    func reuseTypeNode(_ node: Node) -> Node {
        if node.isNone {
            return node
        }
        let r = reuseNode(node)
        if r.exists {
            // After successful reuse during hover, probe the reused AST for expandable
            // type references so canIncreaseExpansionDepth is set even though
            // typeToTypeNode (and shouldExpandType) were never called.
            if ctx.maxExpansionDepth >= 0 && !ctx.canIncreaseExpansionDepth {
                walkNodeForExpandability(node)
            }
            return r
        }
        ctx.tracker.reportInferenceFallback(node)
        let t = getTypeFromTypeNode(node, false)
        return typeToTypeNode(t)
    }

    // walkNodeForExpandability walks a reused AST node tree, calling checkTypeExpandability
    // on each type reference, type predicate, or import type node.
    // Short-circuits once canIncreaseExpansionDepth is set.
    func walkNodeForExpandability(_ node: Node) {
        if ctx.canIncreaseExpansionDepth || node.isNone {
            return
        }
        // Check these explicitly so we look into type arguments wehther or not they are in the tree or not.
        if node.kind == .typeReference || node.kind == .expressionWithTypeArguments || node.kind == .typePredicate || node.kind == .importType {
            let t = getTypeFromTypeNode(node, false)
            if t.exists {
                checkTypeExpandability(t)
                if ctx.canIncreaseExpansionDepth {
                    return
                }
            }
        }
        node.forEachChild({ (child: Node) -> Bool in
            walkNodeForExpandability(child)
            return ctx.canIncreaseExpansionDepth
        })
    }

    func createRecoveryBoundary() -> RecoveryBoundary! {
        ch.checkNotCanceled()
        let bound = RecoveryBoundary(ctx)
        ctx.tracker = SymbolTrackerImpl(ctx, WrappingTracker(ctx.tracker, bound))
        ctx.trackedSymbols = []
        return bound
    }

    func finalizeBoundary(_ bound: RecoveryBoundary) -> Bool {
        ctx.tracker = bound.oldTracker
        ctx.trackedSymbols = bound.oldTrackedSymbols
        ctx.encounteredError = bound.oldEncounteredError
        ctx.approximateLength = bound.oldApproximateLength
        for f in bound.deferredReports {
            f()
        }
        if bound.hadError {
            return false
        }
        for a in bound.trackedSymbols {
            ctx.tracker.trackSymbol(a.symbol, a.enclosingDeclaration, a.meaning)
        }
        return true
    }

    func tryReuseExistingNodeHelper(_ existing: Node) -> Node {
        let bound = createRecoveryBoundary()!
        let transformed = NodeReuse(self, bound).copy(existing)
        if !finalizeBoundary(bound) {
            return .none
        }
        ctx.approximateLength += existing.loc.end - existing.loc.pos
        return transformed
    }

    func getModuleSpecifierOverride(_ parent: Node, _ lit: Node) -> Text {
        if ctx.enclosingFile != lit.sourceFile {
            var mode = ModuleKind.none
            if parent.asImportTypeNode.attributes.exists {
                mode = parent.asImportTypeNode.attributes.asImportAttributes.resolutionModeOverride
            }
            var name = lit.text
            let originalName = name
            let nodeSymbol = tryGetResolvedSymbolFromTypeNode(parent)
            var meaning = SymbolFlags.type
            if parent.asImportTypeNode.isTypeOf {
                meaning = .value
            }
            var parentSymbol: Symbol = .none
            if nodeSymbol.exists && ch.isSymbolAccessible(nodeSymbol, ctx.enclosingDeclaration, meaning, false).accessibility == .accessible {
                parentSymbol = lookupSymbolChain(nodeSymbol, meaning, true)[0]
            }
            if parentSymbol.exists && isExternalModuleSymbol(parentSymbol) {
                name = getSpecifierForModuleSymbol(parentSymbol, mode).specifier
            } else {
                let targetFile = ch.getExternalModuleFileFromDeclaration(parent)
                if targetFile.exists {
                    name = getSpecifierForModuleSymbol(targetFile.symbol, mode).specifier
                }
            }
            if !name.isEmpty && name.contains(Text("/node_modules/")) {
                ctx.encounteredError = true
                ctx.tracker.reportLikelyUnsafeImportRequiredError(name, Text.none)
            }
            if name != originalName {
                return name
            }
        }
        return Text.none
    }

    func rewriteModuleSpecifier(_ parent: Node, _ lit: Node) -> Node {
        var newName = getModuleSpecifierOverride(parent, lit)
        if newName.isEmpty {
            newName = lit.text
            if newName == lit.text {
                return lit
            }
        }
        let res = f.makeStringLiteral(text: newName, tokenFlags: .none)
        e.setOriginal(res, lit)
        return res
    }

    func getEnclosingDeclarationIgnoringFakeScope() -> Node {
        var enc = ctx.enclosingDeclaration
        while enc.exists && links[enc]?.fakeScopeForSignatureDeclaration != nil {
            enc = enc.parent
        }
        return enc
    }
}

extension RecoveryBoundary {
    func markError(_ f: (() -> Void)?) {
        hadError = true
        if let f {
            deferredReports.append(f)
        }
    }

    func startRecoveryScope() -> RecoveryScope {
        let trackedSymbolsTop = ctx.trackedSymbols.count
        let unreportedErrorsTop = deferredReports.count
        return RecoveryScope(trackedSymbolsTop: trackedSymbolsTop, unreportedErrorsTop: unreportedErrorsTop, hadError: hadError)
    }

    func endRecoveryScope(_ state: RecoveryScope) {
        hadError = state.hadError
        ctx.trackedSymbols.removeSubrange(state.trackedSymbolsTop...)
        deferredReports.removeSubrange(state.unreportedErrorsTop...)
    }
}

extension WrappingTracker {
    func popErrorFallbackNode() {
        wrapped.popErrorFallbackNode()
    }

    func pushErrorFallbackNode(_ node: Node) {
        wrapped.pushErrorFallbackNode(node)
    }

    func reportCyclicStructureError() {
        bound.markError(wrapped.reportCyclicStructureError)
    }

    func reportInaccessibleThisError() {
        bound.markError(wrapped.reportInaccessibleThisError)
    }

    func reportInaccessibleUniqueSymbolError() {
        bound.markError(wrapped.reportInaccessibleUniqueSymbolError)
    }

    func reportInferenceFallback(_ node: Node) {
        wrapped.reportInferenceFallback(node)  // Should this also be deferred?
    }

    func reportLikelyUnsafeImportRequiredError(_ specifier: Text, _ symbolName: Text) {
        bound.markError({ [wrapped] in
            wrapped.reportLikelyUnsafeImportRequiredError(specifier, symbolName)
        })
    }

    func reportNonSerializableProperty(_ propertyName: Text) {
        bound.markError({ [wrapped] in
            wrapped.reportNonSerializableProperty(propertyName)
        })
    }

    func reportNonlocalAugmentation(_ containingFile: SourceFileNode, _ parentSymbol: Symbol, _ augmentingSymbol: Symbol) {
        wrapped.reportNonlocalAugmentation(containingFile, parentSymbol, augmentingSymbol)  // Should this also be deferred?
    }

    func reportPrivateInBaseOfClassExpression(_ propertyName: Text) {
        bound.markError({ [wrapped] in
            wrapped.reportPrivateInBaseOfClassExpression(propertyName)
        })
    }

    func reportTruncationError() {
        wrapped.reportTruncationError()  // Should this also be deferred?
    }

    @discardableResult
    func trackSymbol(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Bool {
        bound.trackedSymbols.append(TrackedSymbol(symbol: symbol, enclosingDeclaration: enclosingDeclaration, meaning: meaning))
        return false
    }
}
