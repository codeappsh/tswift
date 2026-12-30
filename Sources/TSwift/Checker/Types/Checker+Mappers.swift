extension Checker {
    func getMappedType(_ t: Type, _ mapper: Mapper) -> Type {
        return map(getNonDistributedTypeParameter(t), with: mapper)
    }
}

func newTypeMapper(_ sources: Slice<Type>, _ targets: Slice<Type>) -> Mapper {
    if sources.count == 1 {
        return newSimpleTypeMapper(sources[0], targets[0])
    }
    return newArrayTypeMapper(sources, targets)
}

func mergeTypeMappers(_ m1: Mapper, _ m2: Mapper) -> Mapper {
    if m1.exists {
        return newMergedTypeMapper(m1, m2)
    }
    return m2
}

func prependTypeMapping(_ source: Type, _ target: Type, _ mapper: Mapper) -> Mapper {
    if mapper.isNone {
        return newSimpleTypeMapper(getNonDistributedTypeParameter(source), target)
    }
    return newMergedTypeMapper(newSimpleTypeMapper(getNonDistributedTypeParameter(source), target), mapper)
}

func appendTypeMapping(_ mapper: Mapper, _ source: Type, _ target: Type) -> Mapper {
    if mapper.isNone {
        return newSimpleTypeMapper(getNonDistributedTypeParameter(source), target)
    }
    return newMergedTypeMapper(mapper, newSimpleTypeMapper(getNonDistributedTypeParameter(source), target))
}

extension Checker {
    func combineTypeMappers(_ m1: Mapper, _ m2: Mapper) -> Mapper {
        if m1.exists {
            return newCompositeTypeMapper(m1, m2)
        }
        return m2
    }

    func mapTypeWithCompositeMapper(_ t: Type, _ m1: Mapper, _ m2: Mapper) -> Type {
        if m1.isNone {
            return getMappedType(t, m2)
        }
        let t1 = getMappedType(t, m1)
        if t1 != t {
            return instantiateType(t1, m2)
        }
        return getMappedType(t, m2)
    }

    // Maps forward-references to later types parameters to the empty object type.
    // This is used during inference when instantiating type parameter defaults.
    func newBackreferenceMapper(_ context: InferenceContext, _ index: Int) -> Mapper {
        let forwardInferences = context.inferences.dropFirst(index)
        let typeParameters = forwardInferences.mapped({ i in i.typeParameter })
        return newArrayToSingleTypeMapper(typeParameters, unknownType)
    }
}
