/// For the checker, whose tables grow in its own arena.
extension SymbolTable {
    static func make() -> SymbolTable { CurrentArena.use { make(in: &$0) } }

    func set(_ name: Text, _ symbol: Symbol) { CurrentArena.use { set(name, symbol, in: &$0) } }

    /// Returns whether the name is new.
    func addIfAbsent(_ name: Text, _ symbol: Symbol) -> Bool {
        if position(of: name) >= 0 { return false }
        CurrentArena.use { add(name, symbol, in: &$0) }
        return true
    }

    func lookup(_ name: Text) -> (Symbol, Bool) {
        let symbol = self[name]
        return (symbol, symbol.exists)
    }

    var symbols: Slice<Symbol> {
        var result = Slice<Symbol>(capacity: count)
        for position in 0..<count { result.append(symbol(at: position)) }
        return result
    }

    func cloned() -> SymbolTable {
        if isNone { return .none }
        let copy = SymbolTable.make()
        for position in 0..<count {
            let symbol = symbol(at: position)
            copy.set(name(at: position), symbol)
        }
        return copy
    }
}
