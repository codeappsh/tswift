/// Someone who writes `String` as a type usually means `string`.
extension Checker {
    private static let names: [(primitive: StaticString, builtin: StaticString)] = [
        ("string", "String"), ("number", "Number"), ("boolean", "Boolean"),
        ("object", "Object"), ("bigint", "BigInt"), ("symbol", "Symbol"),
    ]

    func getPrimitiveTypeAliasSuggestions(_ symbols: SymbolTable) -> Slice<Symbol> {
        var suggestions = Slice<Symbol>.none
        for (primitive, builtin) in Self.names where symbols[Text(builtin.description)].exists {
            suggestions.append(newSymbol(.typeAlias, Text(primitive.description)))
        }
        return suggestions
    }
}
