/// The type arguments being worked out for one call, one per type parameter.
struct InferenceContext: Handle {
    var raw: UInt32
    @inline(__always) init(raw: UInt32) { self.raw = raw }

    @inline(__always) var inferences: Slice<InferenceInfo> {
        get { Slice(slot: Heap.load(raw, 0)) }
        nonmutating set { Heap.store(raw, 0, newValue.slot) }
    }
    /// The generic signature, if this is for a call.
    @inline(__always) var signature: Signature {
        get { Signature(slot: Heap.load(raw, 1)) }
        nonmutating set { Heap.store(raw, 1, newValue.slot) }
    }
    @inline(__always) var flags: InferenceFlags {
        get { InferenceFlags(slot: Heap.load(raw, 2)) }
        nonmutating set { Heap.store(raw, 2, newValue.slot) }
    }
    /// Which of the checker's `comparers` tells whether a guess satisfies a constraint.
    @inline(__always) var comparer: Int {
        get { Int(slot: Heap.load(raw, 3)) }
        nonmutating set { Heap.store(raw, 3, newValue.slot) }
    }
    /// Fixes what it maps: a type parameter that was used can no longer change.
    @inline(__always) var mapper: Mapper {
        get { Mapper(slot: Heap.load(raw, 4)) }
        nonmutating set { Heap.store(raw, 4, newValue.slot) }
    }
    @inline(__always) var nonFixingMapper: Mapper {
        get { Mapper(slot: Heap.load(raw, 5)) }
        nonmutating set { Heap.store(raw, 5, newValue.slot) }
    }
    /// What the return type says, if anything.
    @inline(__always) var returnMapper: Mapper {
        get { Mapper(slot: Heap.load(raw, 6)) }
        nonmutating set { Heap.store(raw, 6, newValue.slot) }
    }
    @inline(__always) var outerReturnMapper: Mapper {
        get { Mapper(slot: Heap.load(raw, 7)) }
        nonmutating set { Heap.store(raw, 7, newValue.slot) }
    }
    /// Type parameters that stay in the result of a function that returns a generic function.
    @inline(__always) var inferredTypeParameters: Slice<Type> {
        get { Slice(slot: Heap.load(raw, 8)) }
        nonmutating set { Heap.store(raw, 8, newValue.slot) }
    }
    @inline(__always) var intraExpressionInferenceSites: Slice<IntraExpressionInferenceSite> {
        get { Slice(slot: Heap.load(raw, 9)) }
        nonmutating set { Heap.store(raw, 9, newValue.slot) }
    }

    static func make(inferences: Slice<InferenceInfo>, signature: Signature, flags: InferenceFlags, comparer: Int) -> InferenceContext {
        let context = InferenceContext(raw: CurrentArena.allocateZeroed(slots: 10))
        context.inferences = inferences
        context.signature = signature
        context.flags = flags
        context.comparer = comparer
        return context
    }
}
