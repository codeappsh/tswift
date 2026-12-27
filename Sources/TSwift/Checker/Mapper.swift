/// Replaces type parameters by types. Slots: kind, then two that depend on the kind.
struct Mapper: Handle {
    var raw: UInt32

    enum Kind: UInt32 {
        case none
        /// One type parameter and its replacement.
        case simple
        /// A list of type parameters and one of replacements.
        case list
        /// A list of type parameters that all get the same replacement.
        case toSingle
        /// A list of type parameters, with replacements worked out when asked for.
        case deferred
        /// One of the checker's own functions.
        case function
        /// One mapper after another.
        case merged
        /// One mapper after another, where the second also goes through what the first produced.
        case composite
        /// The current guesses of a type inference.
        case inference, fixingInference
    }

    enum Function: UInt32 {
        case getUniqueLiteralTypeForTypeParameter, reportUnreliableWorker, reportUnmeasurableWorker
        case restrictiveMapperWorker, permissiveMapperWorker
    }

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var kind: Kind { Kind(rawValue: Heap.load(raw, 0)).unsafelyUnwrapped }
    @inline(__always) var first: UInt32 { Heap.load(raw, 1) }
    @inline(__always) var second: UInt32 { Heap.load(raw, 2) }
    @inline(__always) var sources: Slice<Type> { Slice(slot: first) }

    // What the slots hold depends on the kind.
    @inline(__always) var source: Type { Type(raw: first) }
    @inline(__always) var target: Type { Type(raw: second) }
    @inline(__always) var targets: Slice<Type> { Slice(slot: second) }
    @inline(__always) var m1: Mapper { Mapper(raw: first) }
    @inline(__always) var m2: Mapper { Mapper(raw: second) }
    @inline(__always) func when(_ kind: Kind) -> Mapper { self.kind == kind ? self : .none }

    static func make(_ kind: Kind, _ first: UInt32, _ second: UInt32, in arena: inout Arena) -> Mapper {
        let handle = Heap.handle(arena.allocate(12))
        Heap.store(handle, 0, kind.rawValue)
        Heap.store(handle, 1, first)
        Heap.store(handle, 2, second)
        return Mapper(raw: handle)
    }

    /// Whether this only replaces the type of `this`.
    var mapsThisOnly: Bool {
        switch kind {
        case .simple: Type(raw: first).isThisTypeParameter
        case .list, .toSingle, .deferred: sources.count == 1 && sources[0].isThisTypeParameter
        default: false
        }
    }
}

extension Type {
    @inline(__always) var isThisTypeParameter: Bool { flags.has(.typeParameter) && isThisType }
}
