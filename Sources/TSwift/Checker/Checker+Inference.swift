/// How types compare, for inferences to keep.
typealias TypeComparer = (Type, Type, Bool) -> Ternary

extension InferenceContext {
    func compareTypes(_ source: Type, _ target: Type, _ reportsErrors: Bool) -> Ternary {
        Checker.current.comparers[comparer](source, target, reportsErrors)
    }
}

extension Checker {
    func newInferenceContext(_ typeParameters: Slice<Type>, _ signature: Signature, _ flags: InferenceFlags,
                             _ compareTypes: TypeComparer?) -> InferenceContext {
        makeInferenceContext(typeParameters.mapped(newInferenceInfo), signature, flags, comparerIndex(compareTypes))
    }

    func cloneInferenceContext(_ context: InferenceContext, _ extraFlags: InferenceFlags) -> InferenceContext {
        if context.isNone { return .none }
        let inferences = context.inferences.mapped(cloneInferenceInfo)
        return makeInferenceContext(inferences, context.signature, context.flags | extraFlags, context.comparer)
    }

    func cloneInferredPartOfContext(_ context: InferenceContext) -> InferenceContext {
        let inferences = context.inferences.filtered(hasInferenceCandidates)
        if inferences.isEmpty { return .none }
        return makeInferenceContext(
            inferences.mapped(cloneInferenceInfo), context.signature, context.flags, context.comparer)
    }

    private func makeInferenceContext(_ inferences: Slice<InferenceInfo>, _ signature: Signature,
                                      _ flags: InferenceFlags, _ comparer: Int) -> InferenceContext {
        let context = InferenceContext.make(inferences: inferences, signature: signature, flags: flags, comparer: comparer)
        context.mapper = newInferenceTypeMapper(context, fixing: true)
        context.nonFixingMapper = newInferenceTypeMapper(context, fixing: false)
        return context
    }

    /// Nearly all inferences compare by assignability, which has the first place.
    private func comparerIndex(_ compareTypes: TypeComparer?) -> Int {
        if comparers.isEmpty { comparers.append(compareTypesAssignableWorker) }
        guard let compareTypes else { return 0 }
        return withoutActuallyEscaping(compareTypes) { comparers.append($0); return comparers.count - 1 }
    }
}
