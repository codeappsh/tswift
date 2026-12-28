extension Type {
    /// For a class, an interface or a reference to one: how to get at members not made yet.
    var lazyState: LazyState { objectFlags.has(.classOrInterface | .reference) ? lazy : .none }
    var hasProperties: Bool { !properties.isEmpty || !lazyState.layout.members.isEmpty }
    var callSignatures: Slice<Signature> { signatures.clipped(0, callSignatureCount) }
    var constructSignatures: Slice<Signature> { signatures.dropFirst(callSignatureCount).clipped() }
}

/// Members of a type. References share the layout of what they refer to, and only make those
/// members that something asks for.
extension Checker {
    func member(_ name: Text, of type: Type) -> Symbol {
        if type.members.exists { return type.members[name] }
        let lazy = type.lazyState
        if lazy.isNone { return .none }
        let index = lazy.layout.members.position(of: name)
        return index < 0 ? .none : property(at: index, of: type)
    }

    func members(of type: Type) -> SymbolTable {
        if type.members.isNone {
            let properties = properties(of: type)
            if properties.isEmpty { return .none }
            let members = SymbolTable.make(room: properties.count)
            for property in properties { members.set(property.name, property) }
            type.members = members
        }
        return type.members
    }

    func properties(of type: Type) -> Slice<Symbol> {
        let lazy = type.lazyState
        if lazy.exists, !lazy.propertiesResolved {
            for index in 0..<lazy.layout.members.count { _ = property(at: index, of: type) }
            lazy.propertiesResolved = true
        }
        return type.properties
    }

    func property(at index: Int, of type: Type) -> Symbol {
        let lazy = type.lazyState
        if lazy.isNone { return type.properties[index] }
        let layout = lazy.layout
        if type.properties.isNone { type.properties = Slice(zeros: layout.members.count) }
        let known = type.properties[index]
        if known.exists { return known }
        let symbol = layout.members.symbol(at: index)
        let base = layout.baseIndices[index]
        let member = base < 0 ? instantiateSymbol(symbol, lazy.mapper) : getPropertyOfType(lazy.baseTypes[base], symbol.name)
        type.properties[index] = member
        return member
    }
}
