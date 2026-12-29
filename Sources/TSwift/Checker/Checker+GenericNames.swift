extension Checker {
    /// Whether the names that an `as` clause gives to the properties of a mapped type are generic.
    ///
    /// This makes all of the names, which can be hundreds: Vue's types turn those of all events into `onClick` and the like.
    /// As it is asked thousands of times about the same types, the answers are kept, with the instantiations they took.
    func isGenericName(_ name: Type, of mapped: Type, _ constraint: Type) -> Bool {
        let (known, isKnown) = genericNames.lookup(mapped)
        if isKnown, instantiationCount &+ known >> 1 < KnownInferences.mostInstantiations {
            instantiationCount += known >> 1
            return known & 1 != 0
        }
        let (instantiations, circularities) = (instantiationCount, circularityCount)
        let names = instantiateType(name, newSimpleTypeMapper(getTypeParameterFromMappedType(mapped), constraint))
        let isGeneric = isGenericIndexType(names)
        // What is found within a circularity, or close to the limits of instantiation, can be different elsewhere.
        if circularities == circularityCount, instantiationStack.count < 50, instantiationCount >= instantiations,
            instantiationCount < KnownInferences.mostInstantiations {
            genericNames[mapped] = (instantiationCount - instantiations) << 1 | (isGeneric ? 1 : 0)
        }
        return isGeneric
    }
}
