extension Checker {
    func getRelationCacheSizes() -> RelationCacheSizes {
        return RelationCacheSizes.make(assignable: assignableRelation.size(), identity: identityRelation.size(), subtype: subtypeRelation.size(), strictSubtype: strictSubtypeRelation.size())
    }

    func getStringType() -> Type {
        return stringType
    }

    func getNumberType() -> Type {
        return numberType
    }

    func getBooleanType() -> Type {
        return booleanType
    }

    func getVoidType() -> Type {
        return voidType
    }

    func getUndefinedType() -> Type {
        return undefinedType
    }

    func getNullType() -> Type {
        return nullType
    }

    func getAnyType() -> Type {
        return anyType
    }

    func getErrorType() -> Type {
        return errorType
    }

    func getNeverType() -> Type {
        return neverType
    }

    func getUnknownType() -> Type {
        return unknownType
    }

    func getBigIntType() -> Type {
        return bigintType
    }

    func getESSymbolType() -> Type {
        return esSymbolType
    }

    func getNonPrimitiveType() -> Type {
        return nonPrimitiveType
    }

    func getFalseType() -> Type {
        return regularFalseType
    }

    func getTrueType() -> Type {
        return regularTrueType
    }

    func getUnknownSymbol() -> Symbol {
        return unknownSymbol
    }

    func getUndefinedSymbol() -> Symbol {
        return undefinedSymbol
    }

    func getArgumentsSymbol() -> Symbol {
        return argumentsSymbol
    }

    func getUnknownSignature() -> Signature {
        return unknownSignature
    }

    func getNameTypeOfSymbol(_ symbol: Symbol) -> Type {
        if case let links = valueSymbolLinks.tryGet(symbol), links.exists {
            return links.nameType
        }
        return .none
    }

    func wasCanceled() -> Bool {
        return wasCanceled
    }

    func getTrueTypeOfConditionalType(_ t: Type) -> Type {
        return getTrueTypeFromConditionalType(t)
    }

    func getFalseTypeOfConditionalType(_ t: Type) -> Type {
        return getFalseTypeFromConditionalType(t)
    }

    func getJsxFragmentFactory(_ location: Node) -> Text {
        let entity = getJsxFragmentFactoryEntity(location)
        if entity.exists {
            return getFirstIdentifier(entity).text
        }
        return Text.none
    }

    func resolveName(_ name: Text, _ location: Node, _ meaning: SymbolFlags, _ excludeGlobals: Bool) -> Symbol {
        return resolveName(location, name, meaning, nil, true, excludeGlobals)
    }

    func compareSymbols(_ s1: Symbol, _ s2: Symbol) -> Int {
        return compareSymbols(s1, s2)
    }
}

func isTupleTypeTarget(_ t: Type) -> Bool {
    return isTupleType(t) && t.target == t
}

func isDistributedTypeParameter(_ t: Type) -> Bool {
    return t.flags.has(.typeParameter) && t.isDistributed
}
