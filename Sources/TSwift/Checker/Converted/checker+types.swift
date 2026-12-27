// FormatTypeFlags returns the individual flag names as a slice of strings.
func formatTypeFlags(_ flags: TypeFlags) -> Slice<Text> {
    var result = Slice<Text>(capacity: bits_OnesCount32(Int(flags.raw)))
    for fn in typeFlagNames {
        if flags.has(fn.flag) {
            result.append(fn.name)
        }
    }
    if result.isEmpty {
        result.append(Text("None"))
    }
    return result
}

extension VarianceFlags {
    var string: Text {
        let variance = self & VarianceFlags.varianceMask
        var result: Text = .none
        switch variance {
        case VarianceFlags.invariant:
            result = Text("in out")
        case VarianceFlags.bivariant:
            result = Text("[bivariant]")
        case VarianceFlags.contravariant:
            result = Text("in")
        case VarianceFlags.covariant:
            result = Text("out")
        case VarianceFlags.independent:
            result = Text("[independent]")
        default:
            result = Text.none
        }
        if self & VarianceFlags.unmeasurable != 0 {
            result += Text(" (unmeasurable)")
        } else if self & VarianceFlags.unreliable != 0 {
            result += Text(" (unreliable)")
        }
        return result
    }
}

extension Type {
    var distributed: Slice<Type> {
        if flags.has(.union) {
            return types
        } else if flags.has(.never) {
            return .none
        }
        return .of(self)
    }

    var targetInterfaceType: Type {
        return target
    }

    var targetTupleType: Type {
        return target
    }

    var isUnion: Bool {
        return flags.has(.union)
    }

    var isString: Bool {
        return flags.has(.string)
    }

    var isIntersection: Bool {
        return flags.has(.intersection)
    }

    var isStringLiteral: Bool {
        return flags.has(.stringLiteral)
    }

    var isNumberLiteral: Bool {
        return flags.has(.numberLiteral)
    }

    var isBigIntLiteral: Bool {
        return flags.has(.bigIntLiteral)
    }

    var isEnumLiteral: Bool {
        return flags.has(.enumLiteral)
    }

    var isBooleanLike: Bool {
        return flags.has(.booleanLike)
    }

    var isStringLike: Bool {
        return flags.has(.stringLike)
    }

    var isClass: Bool {
        return objectFlags.has(.class)
    }

    var isTypeParameter: Bool {
        return flags.has(.typeParameter)
    }

    var isIndex: Bool {
        return flags.has(.index)
    }

    var isTupleType: Bool {
        return TSwift.isTupleType(self)
    }

    var intrinsicName: Text {
        return name
    }

    var string: Text {
        return valueToString(value)
    }

    var outerTypeParameters: Slice<Type> {
        if allTypeParameters.isEmpty {
            return .none
        }
        return allTypeParameters.prefix(outerTypeParameterCount).clipped()
    }

    var localTypeParameters: Slice<Type> {
        if allTypeParameters.isEmpty {
            return .none
        }
        return allTypeParameters.slice(outerTypeParameterCount, allTypeParameters.count - 1).clipped()
    }

    var typeParameters: Slice<Type> {
        if allTypeParameters.isEmpty {
            return .none
        }
        return allTypeParameters.prefix(allTypeParameters.count - 1).clipped()
    }

    var isReadonly: Bool {
        return isReadonlyTuple
    }

    var elementFlags: Slice<ElementFlags> {
        let elementFlags = Slice<ElementFlags>(zeros: elementInfos.count)
        for (i, info) in elementInfos.enumerated() {
            elementFlags[i] = info.flags
        }
        return elementFlags
    }

    func resolveComponents(_ c: Checker!, _ typ: Type) {
        c.getTypeParameterFromMappedType(typ)
        c.getConstraintTypeFromMappedType(typ)
        c.getNameTypeFromMappedType(typ)
        c.getTemplateTypeFromMappedType(typ)
    }

    var substConstraint: Type {
        return substitutionConstraint
    }
}

extension TupleElement {
    var tupleElementFlags: ElementFlags {
        return flags
    }
}

extension Signature {
    var hasRestParameter: Bool {
        return flags.has(.hasRestParameter)
    }
}
