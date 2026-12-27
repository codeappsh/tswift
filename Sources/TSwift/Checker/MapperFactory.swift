func newSimpleTypeMapper(_ source: Type, _ target: Type) -> Mapper { .make(.simple, source.raw, target.raw) }
func newArrayTypeMapper(_ sources: Slice<Type>, _ targets: Slice<Type>) -> Mapper { .make(.list, sources.slot, targets.slot) }
func newArrayToSingleTypeMapper(_ sources: Slice<Type>, _ target: Type) -> Mapper { .make(.toSingle, sources.slot, target.raw) }
func newMergedTypeMapper(_ first: Mapper, _ second: Mapper) -> Mapper { .make(.merged, first.raw, second.raw) }

extension Mapper {
    fileprivate static func make(_ kind: Kind, _ first: UInt32, _ second: UInt32) -> Mapper {
        CurrentArena.use { make(kind, first, second, in: &$0) }
    }
    static func function(_ function: Function) -> Mapper { .make(.function, function.rawValue, 0) }
}

extension Checker {
    func newCompositeTypeMapper(_ first: Mapper, _ second: Mapper) -> Mapper { .make(.composite, first.raw, second.raw) }

    /// Each replacement is only worked out when it is asked for.
    func newDeferredTypeMapper(_ sources: Slice<Type>, _ targets: [() -> Type]) -> Mapper {
        deferredTargets.append(targets)
        return .make(.deferred, sources.slot, UInt32(deferredTargets.count - 1))
    }

    func newInferenceTypeMapper(_ context: InferenceContext, fixing: Bool) -> Mapper {
        .make(fixing ? .fixingInference : .inference, context.raw, 0)
    }

    /// What `mapper` replaces a type by, or the type itself.
    func map(_ type: Type, with mapper: Mapper) -> Type {
        switch mapper.kind {
        case .none: return type
        case .simple: return type.raw == mapper.first ? Type(raw: mapper.second) : type
        case .list:
            let sources = mapper.sources
            for index in 0..<sources.count where sources[index] == type { return Slice<Type>(slot: mapper.second)[index] }
            return type
        case .toSingle: return mapper.sources.contains(type) ? Type(raw: mapper.second) : type
        case .deferred:
            let index = mapper.sources.index(of: type)
            return index < 0 ? type : deferredTargets[Int(mapper.second)][index]()
        case .function: return map(type, with: Mapper.Function(rawValue: mapper.first).unsafelyUnwrapped)
        case .merged: return map(map(type, with: Mapper(raw: mapper.first)), with: Mapper(raw: mapper.second))
        case .composite:
            let first = map(type, with: Mapper(raw: mapper.first))
            let second = Mapper(raw: mapper.second)
            return first != type ? instantiateType(first, second) : map(type, with: second)
        case .inference: return inferredType(of: type, in: InferenceContext(raw: mapper.first), fixing: false)
        case .fixingInference: return inferredType(of: type, in: InferenceContext(raw: mapper.first), fixing: true)
        }
    }

    private func map(_ type: Type, with function: Mapper.Function) -> Type {
        switch function {
        case .getUniqueLiteralTypeForTypeParameter: getUniqueLiteralTypeForTypeParameter(type)
        case .reportUnreliableWorker: reportUnreliableWorker(type)
        case .reportUnmeasurableWorker: reportUnmeasurableWorker(type)
        case .restrictiveMapperWorker: restrictiveMapperWorker(type)
        case .permissiveMapperWorker: permissiveMapperWorker(type)
        }
    }

    private func inferredType(of type: Type, in context: InferenceContext, fixing: Bool) -> Type {
        let inferences = context.inferences
        for index in 0..<inferences.count where inferences[index].typeParameter == type {
            let inference = inferences[index]
            if fixing, !inference.isFixed {
                // Before settling on this one, which rules out learning more, use what was put off.
                inferFromIntraExpressionSites(context)
                clearCachedInferences(context.inferences)
                inference.isFixed = true
            }
            return getInferredType(context, index)
        }
        return type
    }
}
