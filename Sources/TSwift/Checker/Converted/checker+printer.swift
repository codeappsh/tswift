extension Checker {
    func formatUnionTypes(_ types: Slice<Type>, _ expandingEnum: Bool) -> Slice<Type> {
        var result: Slice<Type> = .none
        var flags: TypeFlags = .none
        var i = 0
        while i < types.count {
            defer { i += 1 }
            let t = types[i]
            flags |= t.flags
            if !t.flags.has(.nullable) {
                if t.flags.has(.booleanLiteral) || (!expandingEnum && t.flags.has(.enumLike)) {
                    var baseType: Type = .none
                    if t.flags.has(.booleanLiteral) {
                        baseType = booleanType
                    } else {
                        baseType = getBaseTypeOfEnumLikeType(t)
                    }
                    if baseType.flags.has(.union) {
                        let count = baseType.types.count
                        if i + count <= types.count && getRegularTypeOfLiteralType(types[i + count - 1]) == getRegularTypeOfLiteralType(baseType.types[count - 1]) {
                            result.append(baseType)
                            i += count - 1
                            continue
                        }
                    }
                }
                result.append(t)
            }
        }
        if flags.has(.null) {
            result.append(nullType)
        }
        if flags.has(.undefined) {
            result.append(undefinedType)
        }
        return result
    }
}
