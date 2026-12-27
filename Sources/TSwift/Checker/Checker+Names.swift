/// Placeholders until the node builder and printer are here.
extension Checker {
    func typeToString(_ type: Type, _ enclosing: Node = .none) -> Text { Text("type") }
    func typeToStringEx(_ type: Type, _ enclosing: Node, _ flags: TypeFormatFlags, _ verbosity: VerbosityContext? = nil) -> Text { Text("type") }
    func symbolToString(_ symbol: Symbol) -> Text { symbol.name }
    func symbolToStringEx(_ symbol: Symbol, _ enclosing: Node, _ meaning: SymbolFlags, _ flags: SymbolFormatFlags) -> Text { symbol.name }
    func signatureToString(_ signature: Signature) -> Text { Text("signature") }
    func typePredicateToString(_ predicate: TypePredicate) -> Text { Text("predicate") }
    func valueToString(_ value: LiteralValue) -> Text { TSwift.valueToString(value) }
}
