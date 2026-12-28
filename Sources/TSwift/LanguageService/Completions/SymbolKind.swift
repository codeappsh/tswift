/// Works out what icon a symbol gets.
struct SymbolKind {
    let checker: Checker
    /// Where the symbol is used. Its type can depend on that.
    let location: Node

    func kind(of symbol: Symbol) -> CompletionItem.Kind {
        if let kind = kindOfValue(symbol) { return kind }
        let flags = symbol.combinedLocalAndExportSymbolFlags
        if flags.has(.class) { return .class }
        if flags.has(.enum) { return .enum }
        if flags.has(.typeAlias) { return .class }
        if flags.has(.interface) { return .interface }
        if flags.has(.typeParameter) { return .property }
        if flags.has(.enumMember) { return .enumMember }
        if flags.has(.alias) { return .variable }
        return flags.has(.module) ? .module : .property
    }

    private func kindOfValue(_ symbol: Symbol) -> CompletionItem.Kind? {
        let flags = symbol.combinedLocalAndExportSymbolFlags
        // Most names are one of these, and the rest is slower to find out.
        if flags.has(.variable) || checker.isUndefinedSymbol(symbol) || checker.isArgumentsSymbol(symbol) { return .variable }
        let roots = checker.getRootSymbols(symbol)
        if roots.count == 1, roots[0].flags.has(.method), isCallable(symbol, orMissing: true) { return .method }
        if flags.has(.function) { return .function }
        if flags.has(.getAccessor) || flags.has(.setAccessor) { return .field }
        if flags.has(.method) { return .method }
        if flags.has(.constructor) { return .property }
        if flags.has(.signature) { return .method }
        guard flags.has(.property) else { return nil }
        guard flags.has(.transient), symbol.checkFlags.has(.synthetic) else { return .field }
        // A property of a union is a method if it is one in all of its types.
        if roots.some({ $0.flags.has(.propertyOrAccessor | .variable) }) { return .field }
        return isCallable(symbol, orMissing: false) ? .method : .field
    }

    private func isCallable(_ symbol: Symbol, orMissing: Bool) -> Bool {
        let type = checker.getTypeOfSymbolAtLocation(symbol, location)
        return !checker.getCallSignatures(orMissing ? checker.getNonNullableType(type) : type).isEmpty
    }
}
