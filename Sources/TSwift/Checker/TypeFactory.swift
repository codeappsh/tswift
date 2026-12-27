extension Checker {
    /// A type whose other fields are all empty.
    func newType(_ flags: TypeFlags, _ objectFlags: ObjectFlags, _ kind: TypeKind) -> Type {
        typeCount += 1
        // The two slots in front are for the identities in `Checker+RecursionIdentity`.
        let type = Type(raw: CurrentArena.allocateZeroed(slots: kind.slotCount + 2) &+ 2)
        type.flags = flags
        type.objectFlags = objectFlags & ~(.couldContainTypeVariablesComputed | .couldContainTypeVariables | .membersResolved)
        type.id = typeCount
        type.kind = kind
        return type
    }
}

extension Checker {
    func newIntrinsicType(_ flags: TypeFlags, _ name: Text) -> Type { newIntrinsicTypeEx(flags, name, .none) }

    func newIntrinsicTypeEx(_ flags: TypeFlags, _ name: Text, _ objectFlags: ObjectFlags) -> Type {
        let type = newType(flags, objectFlags, .intrinsic)
        type.name = name
        return type
    }

    func newLiteralType(_ flags: TypeFlags, _ value: LiteralValue, _ regularType: Type) -> Type {
        let type = newType(flags, .none, .literal)
        type.value = value
        type.regularType = regularType.or(type)
        return type
    }

    func newUniqueESSymbolType(_ symbol: Symbol, _ name: Text) -> Type {
        let type = newType(.uniqueESSymbol, .none, .uniqueSymbol)
        type.name = name
        type.symbol = symbol
        return type
    }

    func newObjectType(_ flags: ObjectFlags, _ symbol: Symbol) -> Type {
        let kind: TypeKind = if flags.has(.classOrInterface) { .interface }
            else if flags.has(.tuple) { .tuple }
            else if flags.has(.reference) { .reference }
            else if flags.has(.mapped) { .mapped }
            else if flags.has(.reverseMapped) { .reverseMapped }
            else if flags.has(.evolvingArray) { .evolvingArray }
            else if flags.has(.instantiationExpressionType) { .instantiationExpression }
            else { .object }
        let type = newType(.object, flags, kind)
        type.symbol = symbol
        return type
    }

    func setStructuredTypeSignatures(_ type: Type, _ calls: Slice<Signature>, _ constructors: Slice<Signature>, _ indexInfos: Slice<IndexInfo>) {
        type.signatures = calls.isEmpty ? (constructors.isEmpty ? .none : constructors)
            : constructors.isEmpty ? calls : calls.concatenated(with: constructors)
        type.callSignatureCount = calls.count
        type.indexInfos = indexInfos
    }

    func newTypeParameter(_ symbol: Symbol) -> Type {
        let type = newType(.typeParameter, .none, .typeParameter)
        type.symbol = symbol
        return type
    }

    func newUnionType(_ flags: ObjectFlags, _ types: Slice<Type>) -> Type {
        let type = newType(.union, flags, .union)
        type.types = types.copied()
        return type
    }

    func newIntersectionType(_ flags: ObjectFlags, _ types: Slice<Type>) -> Type {
        let type = newType(.intersection, flags, .intersection)
        type.types = types.copied()
        return type
    }

    func newIndexedAccessType(_ objectType: Type, _ indexType: Type, _ accessFlags: AccessFlags) -> Type {
        let type = newType(.indexedAccess, .none, .indexedAccess)
        type.objectType = objectType
        type.indexType = indexType
        type.accessFlags = accessFlags
        return type
    }

    func newIndexType(_ target: Type, _ indexFlags: IndexFlags) -> Type {
        let type = newType(.index, .none, .index)
        type.target = target
        type.indexFlags = indexFlags
        return type
    }

    func newTemplateLiteralType(_ texts: Slice<Text>, _ types: Slice<Type>) -> Type {
        let type = newType(.templateLiteral, .none, .templateLiteral)
        type.texts = texts
        type.types = types
        return type
    }

    func newStringMappingType(_ symbol: Symbol, _ target: Type) -> Type {
        let type = newType(.stringMapping, .none, .stringMapping)
        type.target = target
        type.symbol = symbol
        return type
    }

    func newConditionalType(_ root: ConditionalRoot, _ mapper: Mapper, _ combinedMapper: Mapper) -> Type {
        let checkType = instantiateType(root.checkType, mapper)
        let extendsType = instantiateType(root.extendsType, mapper)
        let type = newType(.conditional, .none, .conditional)
        type.root = root
        type.checkType = checkType
        type.extendsType = extendsType
        type.mapper = mapper
        type.combinedMapper = combinedMapper
        return type
    }

    func newSubstitutionType(_ baseType: Type, _ constraint: Type) -> Type {
        let type = newType(.substitution, .none, .substitution)
        type.baseType = baseType
        type.substitutionConstraint = constraint
        return type
    }

    func getEnumLiteralType(_ value: LiteralValue, _ enumSymbol: Symbol, _ symbol: Symbol) -> Type {
        let isText = if case .string = value { true } else { false }
        let flags: TypeFlags = .enumLiteral | (isText ? .stringLiteral : .numberLiteral)
        // NaN differs from itself, so it cannot be a key.
        let isNaN = !isText && value.number.isNaN
        let key = EnumLiteralKey(enumSymbol: enumSymbol, value: value)
        let known = isNaN ? enumNaNLiteralTypes[enumSymbol] : enumLiteralTypes[key]
        if known.exists { return known }
        let type = newLiteralType(flags, value, .none)
        type.symbol = symbol
        if isNaN { enumNaNLiteralTypes[enumSymbol] = type } else { enumLiteralTypes[key] = type }
        return type
    }
}
