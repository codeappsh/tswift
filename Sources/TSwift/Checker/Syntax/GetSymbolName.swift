func symbolName(_ symbol: Symbol) -> Text {
    if symbol.valueDeclaration.exists && isPrivateIdentifierClassElementDeclaration(symbol.valueDeclaration) {
        return symbol.valueDeclaration.name.text
    }
    return symbol.name
}
