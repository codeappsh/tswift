extension Checker {
    func getRelationKey(_ source: Type, _ target: Type, _ intersectionState: IntersectionState, _ isIdentity: Bool, _ ignoreConstraints: Bool) -> (TypeKey, Bool) {
        var source = source
        var target = target
        if isIdentity && source.id > target.id {
            (source, target) = (target, source)
        }
        var b = TypeKey()
        var constrained: Bool = false
        if isTypeReferenceWithGenericArguments(source) && isTypeReferenceWithGenericArguments(target) {
            b.add(UInt32(0x67))
            constrained = b.writeGenericTypeReferences(source, target, ignoreConstraints, self)
        } else {
            b.add(UInt32(0x73))
            b.add(source)
            b.add(target)
        }
        b.add(Int(intersectionState.raw))
        return (b, constrained)
    }

    func isTypeReferenceWithGenericArguments(_ t: Type) -> Bool {
        // Without type variables anywhere, which each type remembers, there are none to look for.
        if !isNonDeferredTypeReference(t) || !couldContainTypeVariables(t) { return false }
        for argument in getTypeArguments(t) {
            if argument.flags.has(.typeParameter) || isTypeReferenceWithGenericArguments(argument) { return true }
        }
        return false
    }
}

extension TypeKey {
    mutating func add(alias: TypeAlias) {
        add(alias.symbol)
        if alias.exists { add(alias.typeArguments) }
    }

    /// Adds two references to generic types, with type parameters by the order they first appear in.
    /// Returns whether one of the type parameters has a constraint.
    mutating func writeGenericTypeReferences(_ source: Type, _ target: Type, _ ignoresConstraints: Bool, _ checker: Checker) -> Bool {
        var writer = ReferenceWriter(checker: checker, ignoresConstraints: ignoresConstraints)
        writer.write(source, depth: 0, to: &self)
        add(UInt32(ascii: ","))
        writer.write(target, depth: 0, to: &self)
        return writer.isConstrained
    }
}

private struct ReferenceWriter {
    unowned(unsafe) let checker: Checker
    let ignoresConstraints: Bool
    var isConstrained = false
    var parameters: [Type] = []

    mutating func write(_ reference: Type, depth: Int, to key: inout TypeKey) {
        key.add(reference.target)
        for argument in reference.typeArguments {
            if argument.flags.has(.typeParameter) {
                if ignoresConstraints || checker.getConstraintOfTypeParameter(argument).isNone {
                    key.add(UInt32(ascii: "="))
                    key.add(position(of: argument))
                    continue
                }
                isConstrained = true
            } else if depth < 4, checker.isTypeReferenceWithGenericArguments(argument) {
                key.add(UInt32(ascii: "<"))
                write(argument, depth: depth + 1, to: &key)
                key.add(UInt32(ascii: ">"))
                continue
            }
            key.add(UInt32(ascii: "-"))
            key.add(argument)
        }
    }

    private mutating func position(of parameter: Type) -> Int {
        if let known = parameters.firstIndex(of: parameter) { return known }
        parameters.append(parameter)
        return parameters.count - 1
    }
}

extension UInt32 {
    @inline(__always) init(ascii scalar: Unicode.Scalar) { self = scalar.value }
}
