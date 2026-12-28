extension Checker {
    func newSymbol(_ flags: SymbolFlags, _ name: Text) -> Symbol {
        symbolCount += 1
        let symbol = roomForSymbol()
        Heap.pointer(symbol.raw).initializeMemory(as: UInt32.self, repeating: 0, count: Self.slotCount)
        symbol.flags = flags | .transient
        symbol.name = name
        return symbol
    }

    /// A symbol that starts out as a copy of another, but can be found something else about.
    func newSharedDataSymbol(_ symbol: Symbol) -> Symbol {
        symbolCount += 1
        let copy = roomForSymbol()
        Heap.pointer(copy.raw).copyMemory(from: Heap.pointer(symbol.raw), byteCount: Symbol.slotCount * 4)
        for slot in Symbol.slotCount..<Self.slotCount { Heap.store(copy.raw, slot, 0) }
        copy.flags = symbol.flags | .transient
        return copy
    }

    /// The symbols of a checker have some of its results right behind them.
    private static let slotCount = Symbol.slotCount + ResultPlace.slotsInSymbols

    private func roomForSymbol() -> Symbol { Symbol(raw: Heap.handle(symbolArena.allocate(Self.slotCount * 4))) }

    func unionTypeList() -> Slice<Type> { unionTypes.values }
}

/// The table in `table`, which is made if there is none yet.
func tableForAdding(_ table: inout SymbolTable) -> SymbolTable {
    if table.isNone { table = .make() }
    return table
}
