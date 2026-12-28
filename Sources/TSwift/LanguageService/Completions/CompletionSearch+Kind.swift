extension CompletionSearch {
    func kind(of symbol: Symbol) -> CompletionItem.Kind { SymbolKind(checker: checker, location: location).kind(of: symbol) }
}
