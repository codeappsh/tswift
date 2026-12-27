func symbolName(_ symbol: Symbol) -> Text {
    if symbol.valueDeclaration.exists && isPrivateIdentifierClassElementDeclaration(symbol.valueDeclaration) {
        return symbol.valueDeclaration.name.text
    }
    return symbol.name
}

func newSymbol() -> Symbol {
    return SymbolWithData.make().initialize
}

extension SymbolWithData {
    // Initializes a SymbolWithData instance and returns the embedded Symbol.
    var initialize: Symbol {
        s.data = d
        return s
    }
}
