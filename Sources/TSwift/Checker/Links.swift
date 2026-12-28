/// The results of checking a node.
struct NodeLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[0] != 0 }

    /// The flags end below this bit, which leaves room for two small results.
    private static let flagMask: UInt32 = 1 << 28 - 1
    private static let scopeChangeShift: UInt32 = 28
    private static let reportedBit: UInt32 = 1 << 30

    @inline(__always) var flags: NodeCheckFlags {
        get { NodeCheckFlags(raw: place[0] & Self.flagMask) }
        nonmutating set { place[0] = place[0] & ~Self.flagMask | newValue.raw }
    }
    /// Whether compiling for the target would change what scope names in a parameter are looked up in.
    var declarationRequiresScopeChange: Tristate {
        get { Tristate(raw: place[0] >> Self.scopeChangeShift & 3) }
        nonmutating set { place[0] = place[0] & ~(3 << Self.scopeChangeShift) | newValue.raw << Self.scopeChangeShift }
    }
    var hasReportedStatementInAmbientContext: Bool {
        get { place[0] & Self.reportedBit != 0 }
        nonmutating set { place[0] = newValue ? place[0] | Self.reportedBit : place[0] & ~Self.reportedBit }
    }
}

struct SymbolNodeLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[1] != 0 }

    /// What a name refers to.
    @inline(__always) var resolvedSymbol: Symbol {
        get { Symbol(raw: place[1]) }
        nonmutating set { place[1] = newValue.raw }
    }
}

struct TypeNodeLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[2] != 0 }

    @inline(__always) var resolvedType: Type {
        get { Type(raw: place[2]) }
        nonmutating set { place[2] = newValue.raw }
    }
}

extension TypeNodeLinks {
    /// For an anonymous object type, the type parameters around it that it may use.
    private func outer(creating: Bool) -> OuterTypeParameterLinks {
        place.record(0, moreSlot: 4, creating: creating)
    }
    var outerTypeParameters: Slice<Type> { outer(creating: false).list }
    func setOuterTypeParameters(_ list: Slice<Type>) {
        if list.exists || outerTypeParameters.exists { outer(creating: true).list = list }
    }
}

struct OuterTypeParameterLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    static let slotCount = 1
    var list: Slice<Type> {
        get { Slice(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
}

/// The signature of a function, or the one a call chose.
struct SignatureLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[3] != 0 }

    @inline(__always) var resolvedSignature: Signature {
        get { Signature(raw: place[3]) }
        nonmutating set { place[3] = newValue.raw }
    }

    private func rare(creating: Bool) -> RareSignatureLinks {
        place.record(8, moreSlot: 4, creating: creating)
    }
    /// The signature of a call that may change what is known after it, such as an assertion.
    var effectsSignature: Signature {
        get { rare(creating: false).effects }
        nonmutating set { rare(creating: true).effects = newValue }
    }
    /// The signature a decorator is called with.
    var decoratorSignature: Signature {
        get { rare(creating: false).decorator }
        nonmutating set { rare(creating: true).decorator = newValue }
    }
}

struct RareSignatureLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    static let slotCount = 2
    var effects: Signature {
        get { Signature(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    var decorator: Signature {
        get { Signature(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
}

/// The members and exports of a symbol, including those whose names had to be worked out.
struct MembersAndExportsLinks: LinkRecord {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }
    static let slotCount = 2
    subscript(_ kind: MembersOrExportsResolutionKind) -> SymbolTable {
        get { SymbolTable(slot: Heap.load(raw, Int(kind.raw))) }
        nonmutating set { Heap.store(raw, Int(kind.raw), newValue.slot) }
    }
}

/// Everything known about the type of a variable, property, parameter or function.
struct ValueSymbolLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[ofSymbol: 1] | place[ofSymbol: 2] | place[ofSymbol: 3] != 0 }

    @inline(__always) var resolvedType: Type {
        get { Type(raw: place[ofSymbol: 1]) }
        nonmutating set { place[ofSymbol: 1] = newValue.raw }
    }
    /// What an instantiated symbol was made from.
    @inline(__always) var target: Symbol {
        get { place.isOfSyntheticProperty ? .none : Symbol(raw: place[ofSymbol: 2]) }
        nonmutating set { place[ofSymbol: 2] = newValue.raw }
    }
    @inline(__always) var mapper: Mapper {
        get { place.isOfSyntheticProperty ? .none : Mapper(raw: place[ofSymbol: 3]) }
        nonmutating set { place[ofSymbol: 3] = newValue.raw }
    }
    @inline(__always) var writeType: Type {
        get { Type(raw: place[4]) }
        nonmutating set { place[4] = newValue.raw }
    }
    @inline(__always) var nameType: Type {
        get {
            let type = Type(raw: place[5])
            return type.isNone && place.symbol.checkFlags.has(.mapped) ? MappedSymbolLinks(place).keyType : type
        }
        nonmutating set { place[5] = newValue.raw }
    }
    /// The mapped type, union or intersection that a property was made for. Most of those have no mapper, and keep it there.
    @inline(__always) var containingType: Type {
        get { Type(raw: place.isOfSyntheticProperty ? place[ofSymbol: 3] : place[6]) }
        nonmutating set {
            if place.isOfSyntheticProperty { place[ofSymbol: 3] = newValue.raw } else { place[6] = newValue.raw }
        }
    }
}

/// How a name was used.
struct SymbolReferenceLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[7] != 0 }
    @inline(__always) var referenceKinds: SymbolFlags {
        get { SymbolFlags(slot: place[7]) }
        nonmutating set { place[7] = newValue.slot }
    }
}

/// Where a property of a mapped type or a copied property comes from.
struct MappedSymbolLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[8] != 0 }
    /// The key of a property of a mapped type, which is also its name type if that has no value of its own. Only for
    /// symbols with `CheckFlags.mapped`. They have no target, and keep it there.
    @inline(__always) var keyType: Type {
        get { Type(raw: place[ofSymbol: 2]) }
        nonmutating set { place[ofSymbol: 2] = newValue.raw }
    }
    @inline(__always) var syntheticOrigin: Symbol {
        get { Symbol(raw: place[8]) }
        nonmutating set { place[8] = newValue.raw }
    }
}

/// The symbol that took another one in.
struct MergedSymbolLinks: PlacedLinks {
    let place: ResultPlace
    @inline(__always) init(_ place: ResultPlace) { self.place = place }
    @inline(__always) var hasAny: Bool { place[0] != 0 }
    @inline(__always) var value: Symbol {
        get { Symbol(raw: place[0]) }
        nonmutating set { place[0] = newValue.raw }
    }
}
