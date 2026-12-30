extension Checker {
    func getSuggestionDiagnostics(_ sourceFile: SourceFileNode) -> [Diagnostic] {
        return getDiagnostics(sourceFile, suggestionDiagnostics)
    }

    func getDiagnostics(_ sourceFile: SourceFileNode, _ collection: DiagnosticsCollection!) -> [Diagnostic] {
        checkNotCanceled()
        let checkUnused = compilerOptions.noUnusedLocals.isTrue || compilerOptions.noUnusedParameters.isTrue || collection === suggestionDiagnostics
        checkSourceFile(sourceFile, checkUnused)
        if wasCanceled {
            return .none
        }
        return collection.diagnostics(in: sourceFile)
    }

    func getGlobalDiagnostics() -> [Diagnostic] {
        checkNotCanceled()
        produceDeferredDiagnostics()
        return diagnostics.globalDiagnostics
    }

    func addDeferredDiagnostic(_ callback: @escaping () -> Void) {
        deferredDiagnosticCallbacks.append(callback)
    }

    func produceDeferredDiagnostics() {
        for cb in deferredDiagnosticCallbacks {
            cb()
        }
        deferredDiagnosticCallbacks = .none
    }

    @discardableResult
    func addDiagnostic(_ diagnostic: Diagnostic!) -> Diagnostic! {
        assert(diagnostic.category != .message)
        // Discard diagnostics created while at the maximum number of recursive TypeToString invocations.
        if serializationLevel < Self.maxSerializationLevel {
            if diagnostic.file != checkedFile { sharing.reportedElsewhere = true }
            return diagnostics.add(diagnostic)
        }
        return diagnostic
    }

    @discardableResult
    func addSuggestionDiagnostic(_ diagnostic: Diagnostic!) -> Diagnostic! {
        // Discard diagnostics created while at the maximum number of recursive TypeToString invocations.
        if serializationLevel < Self.maxSerializationLevel {
            return suggestionDiagnostics.add(diagnostic)
        }
        return diagnostic
    }

    @discardableResult
    func error(_ location: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
        return addDiagnostic(newDiagnosticForNode(location, message, args))
    }

    @discardableResult
    func errorSkippedOnNoEmit(_ location: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
        let diagnostic: Diagnostic! = error(location, message, args)
        diagnostic.setSkippedOnNoEmit()
        return diagnostic
    }

    func errorOrSuggestion(_ isError: Bool, _ location: Node, _ message: Message!, _ args: [LiteralValue] = []) {
        if !isError && !makesSuggestions { return }
        addErrorOrSuggestion(isError, newDiagnosticForNode(location, message, args))
    }

    @discardableResult
    func errorAndMaybeSuggestAwait(_ location: Node, _ maybeMissingAwait: Bool, _ message: Message!, _ args: [LiteralValue] = []) -> Diagnostic! {
        let diagnostic: Diagnostic! = error(location, message, args)
        if maybeMissingAwait {
            diagnostic.addRelatedInfo(createDiagnosticForNode(location, .did_you_forget_to_use_await))
        }
        return diagnostic
    }

    func addErrorOrSuggestion(_ isError: Bool, _ diagnostic: Diagnostic!) {
        if isError {
            addDiagnostic(diagnostic)
        } else if makesSuggestions {
            addSuggestionDiagnostic(diagnostic.asSuggestion())
        }
    }

    func isDeprecatedDeclaration(_ declaration: Node) -> Bool {
        return isDeprecatedDeclarationWithCachedFlags(declaration, getCombinedNodeFlagsCached(declaration))
    }

    @discardableResult
    func addDeprecatedSuggestion(_ location: Node, _ declarations: Slice<Node>, _ deprecatedEntity: Text) -> Diagnostic! {
        let diagnostic: Diagnostic! = newDiagnosticForNode(location, .x_0_is_deprecated, [.string(deprecatedEntity)])
        return addDeprecatedSuggestionWorker(declarations, diagnostic)
    }

    func addDeprecatedSuggestionWorker(_ declarations: Slice<Node>, _ diagnostic: Diagnostic!) -> Diagnostic! {
        for declaration in declarations {
            let deprecatedTag = getJSDocDeprecatedTag(declaration)
            if deprecatedTag.exists {
                diagnostic.addRelatedInfo(newDiagnosticForNode(deprecatedTag, .the_declaration_was_marked_as_deprecated_here))
                break
            }
        }
        return addSuggestionDiagnostic(diagnostic)
    }

    /// Never if nobody wants to know, as it only matters for suggestions.
    func isDeprecatedSymbol(_ symbol: Symbol) -> Bool {
        if !makesSuggestions { return false }
        let parentSymbol = getParentOfSymbol(symbol)
        if parentSymbol.exists && symbol.declarationList.count > 1 {
            if parentSymbol.flags.has(.interface) {
                return symbol.declarationList.some(isDeprecatedDeclaration)
            } else {
                return symbol.declarationList.every(isDeprecatedDeclaration)
            }
        }
        return symbol.valueDeclaration.exists && isDeprecatedDeclaration(symbol.valueDeclaration) || !symbol.declarationList.isEmpty && symbol.declarationList.every(isDeprecatedDeclaration)
    }

    func hasParseDiagnostics(_ sourceFile: SourceFileNode) -> Bool {
        return !sourceFile.file.diagnostics.isEmpty
    }
}
