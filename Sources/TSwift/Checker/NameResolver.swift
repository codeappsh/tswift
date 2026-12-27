/// Finds what a name refers to, by going up the tree from where it is used.
///
/// The one for suggestions takes names that are close enough, and reports nothing.
struct NameResolver {
    unowned(unsafe) let checker: Checker
    let isForSuggestions: Bool

    var compilerOptions: CompilerOptions { checker.compilerOptions }
    var globals: SymbolTable { checker.globals }
    var argumentsSymbol: Symbol { checker.argumentsSymbol }
    var requireSymbol: Symbol { checker.requireSymbol }

    @inline(__always)
    func lookup(_ symbols: SymbolTable, _ name: Text, _ meaning: SymbolFlags) -> Symbol {
        isForSuggestions ? checker.getSuggestionForSymbolNameLookup(symbols, name, meaning) : checker.getSymbol(symbols, name, meaning)
    }
}
