extension SymbolTrackerImpl {
    @discardableResult
    func trackSymbol(_ symbol: Symbol, _ enclosingDeclaration: Node, _ meaning: SymbolFlags) -> Bool {
        if !disableTrackSymbol {
            if inner != nil && inner.trackSymbol(symbol, enclosingDeclaration, meaning) {
                onDiagnosticReported()
                return true
            }
            // Skip recording type parameters as they dont contribute to late painted statements
            if !symbol.flags.has(.typeParameter) {
                context.trackedSymbols.append(TrackedSymbol(symbol: symbol, enclosingDeclaration: enclosingDeclaration, meaning: meaning))
            }
        }
        return false
    }

    func reportInaccessibleThisError() {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportInaccessibleThisError()
    }

    func reportPrivateInBaseOfClassExpression(_ propertyName: Text) {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportPrivateInBaseOfClassExpression(propertyName)
    }

    func reportInaccessibleUniqueSymbolError() {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportInaccessibleUniqueSymbolError()
    }

    func reportCyclicStructureError() {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportCyclicStructureError()
    }

    func reportLikelyUnsafeImportRequiredError(_ specifier: Text, _ symbolName: Text) {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportLikelyUnsafeImportRequiredError(specifier, symbolName)
    }

    func reportTruncationError() {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportTruncationError()
    }

    func reportNonlocalAugmentation(_ containingFile: SourceFileNode, _ parentSymbol: Symbol, _ augmentingSymbol: Symbol) {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportNonlocalAugmentation(containingFile, parentSymbol, augmentingSymbol)
    }

    func reportNonSerializableProperty(_ propertyName: Text) {
        onDiagnosticReported()
        if inner == nil {
            return
        }
        inner.reportNonSerializableProperty(propertyName)
    }

    func onDiagnosticReported() {
        context.reportedDiagnostic = true
    }

    func reportInferenceFallback(_ node: Node) {
        if inner == nil {
            return
        }
        inner.reportInferenceFallback(node)
    }

    func pushErrorFallbackNode(_ node: Node) {
        if inner == nil {
            return
        }
        inner.pushErrorFallbackNode(node)
    }

    func popErrorFallbackNode() {
        if inner == nil {
            return
        }
        inner.popErrorFallbackNode()
    }
}
