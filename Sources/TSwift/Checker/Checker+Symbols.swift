extension Checker {
    func newSymbol(_ flags: SymbolFlags, _ name: Text) -> Symbol {
        symbolCount += 1
        let symbol = roomForSymbol()
        Heap.pointer(symbol.raw).initializeMemory(as: UInt32.self, repeating: 0, count: Symbol.slotCount)
        symbol.flags = flags | .transient
        symbol.name = name
        return symbol
    }

    /// A symbol that starts out as a copy of another, but can be found something else about.
    func newSharedDataSymbol(_ symbol: Symbol) -> Symbol {
        symbolCount += 1
        let copy = roomForSymbol()
        Heap.pointer(copy.raw).copyMemory(from: Heap.pointer(symbol.raw), byteCount: Symbol.slotCount * 4)
        copy.flags = symbol.flags | .transient
        return copy
    }

    private func roomForSymbol() -> Symbol { Symbol(raw: Heap.handle(symbolArena.allocate(Symbol.slotCount * 4))) }

    func unionTypeList() -> Slice<Type> { unionTypes.values }
}

/// The table in `table`, which is made if there is none yet.
func tableForAdding(_ table: inout SymbolTable) -> SymbolTable {
    if table.isNone { table = .make() }
    return table
}
