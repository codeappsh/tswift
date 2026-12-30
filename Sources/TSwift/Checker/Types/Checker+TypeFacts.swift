extension Checker {
    func getTypeFacts(_ t: Type, _ mask: TypeFacts) -> TypeFacts {
        return getTypeFactsWorker(t, mask) & mask
    }

    func hasTypeFacts(_ t: Type, _ mask: TypeFacts) -> Bool {
        return !getTypeFacts(t, mask).isEmpty
    }

    func getTypeFactsWorker(_ t: Type, _ callerOnlyNeeds: TypeFacts) -> TypeFacts {
        var t = t
        if t.flags.has(.intersection | .instantiable) {
            t = getBaseConstraintOfType(t)
            if t.isNone {
                t = unknownType
            }
        }
        let flags = t.flags
        if flags.has(.string | .stringMapping) {
            if strictNullChecks {
                return .stringStrictFacts
            }
            return .stringFacts
        } else if flags.has(.stringLiteral | .templateLiteral) {
            let isEmpty = flags.has(.stringLiteral) && getStringLiteralValue(t).isEmpty
            if strictNullChecks {
                if isEmpty {
                    return .emptyStringStrictFacts
                }
                return .nonEmptyStringStrictFacts
            }
            if isEmpty {
                return .emptyStringFacts
            }
            return .nonEmptyStringFacts
        } else if flags.has(.number | .enum) {
            if strictNullChecks {
                return .numberStrictFacts
            }
            return .numberFacts
        } else if flags.has(.numberLiteral) {
            let isZero = getNumberLiteralValue(t) == 0
            if strictNullChecks {
                if isZero {
                    return .zeroNumberStrictFacts
                }
                return .nonZeroNumberStrictFacts
            }
            if isZero {
                return .zeroNumberFacts
            }
            return .nonZeroNumberFacts
        } else if flags.has(.bigInt) {
            if strictNullChecks {
                return .bigIntStrictFacts
            }
            return .bigIntFacts
        } else if flags.has(.bigIntLiteral) {
            let isZero = isZeroBigInt(t)
            if strictNullChecks {
                if isZero {
                    return .zeroBigIntStrictFacts
                }
                return .nonZeroBigIntStrictFacts
            }
            if isZero {
                return .zeroBigIntFacts
            }
            return .nonZeroBigIntFacts
        } else if flags.has(.boolean) {
            if strictNullChecks {
                return .booleanStrictFacts
            }
            return .booleanFacts
        } else if flags.has(.booleanLike) {
            let isFalse = t == falseType || t == regularFalseType
            if strictNullChecks {
                if isFalse {
                    return .falseStrictFacts
                }
                return .trueStrictFacts
            }
            if isFalse {
                return .falseFacts
            }
            return .trueFacts
        } else if flags.has(.object) {
            var possibleFacts: TypeFacts = .none
            if strictNullChecks {
                possibleFacts = .emptyObjectStrictFacts | .functionStrictFacts | .objectStrictFacts
            } else {
                possibleFacts = .emptyObjectFacts | .functionFacts | .objectFacts
            }
            if !callerOnlyNeeds.has(possibleFacts) {
                // If the caller doesn't care about any of the facts that we could possibly produce,
                // return zero so we can skip resolving members.
                return .none
            }
            if t.objectFlags.has(.anonymous) && isEmptyObjectType(t) {
                if strictNullChecks {
                    return .emptyObjectStrictFacts
                }
                return .emptyObjectFacts
            } else if isFunctionObjectType(t) {
                if strictNullChecks {
                    return .functionStrictFacts
                }
                return .functionFacts
            } else if strictNullChecks {
                return .objectStrictFacts
            }
            return .objectFacts
        } else if flags.has(.void) {
            return .voidFacts
        } else if flags.has(.undefined) {
            return .undefinedFacts
        } else if flags.has(.null) {
            return .nullFacts
        } else if flags.has(.esSymbolLike) {
            if strictNullChecks {
                return .symbolStrictFacts
            } else {
                return .symbolFacts
            }
        } else if flags.has(.nonPrimitive) {
            if strictNullChecks {
                return .objectStrictFacts
            } else {
                return .objectFacts
            }
        } else if flags.has(.never) {
            return .none
        } else if flags.has(.union) {
            var facts: TypeFacts = .none
            for t in t.types {
                facts |= getTypeFactsWorker(t, callerOnlyNeeds)
            }
            return facts
        } else if flags.has(.intersection) {
            return getIntersectionTypeFacts(t, callerOnlyNeeds)
        }
        return .unknownFacts
    }

    func getIntersectionTypeFacts(_ t: Type, _ callerOnlyNeeds: TypeFacts) -> TypeFacts {
        // When an intersection contains a primitive type we ignore object type constituents as they are
        // presumably type tags. For example, in string & { __kind__: "name" } we ignore the object type.
        let ignoreObjects = maybeTypeOfKind(t, .primitive)
        // When computing the type facts of an intersection type, certain type facts are computed as `and`
        // and others are computed as `or`.
        var oredFacts = TypeFacts.none
        var andedFacts = TypeFacts.all
        for t in t.types {
            if !(ignoreObjects && t.flags.has(.object)) {
                let f = getTypeFactsWorker(t, callerOnlyNeeds)
                oredFacts |= f
                andedFacts &= f
            }
        }
        return oredFacts & .orFactsMask | andedFacts & .andFactsMask
    }

    func isFunctionObjectType(_ t: Type) -> Bool {
        if t.objectFlags.has(.evolvingArray) {
            return false
        }
        // We do a quick check for a "bind" property before performing the more expensive subtype
        // check. This gives us a quicker out in the common case where an object type is not a function.
        let resolved = resolveStructuredTypeMembers(t)
        return !resolved.signatures.isEmpty || member(SymbolName.bind, of: resolved).exists && isTypeSubtypeOf(t, globalFunctionType)
    }

    func getTypeWithFacts(_ t: Type, _ include: TypeFacts) -> Type {
        return filterType(t, { t in hasTypeFacts(t, include) })
    }

    // This function is similar to getTypeWithFacts, except that in strictNullChecks mode it replaces type
    // unknown with the union {} | null | undefined (and reduces that accordingly), and it intersects remaining
    // instantiable types with {}, {} | null, or {} | undefined in order to remove null and/or undefined.
    func getAdjustedTypeWithFacts(_ t: Type, _ facts: TypeFacts) -> Type {
        let reduced = recombineUnknownType(getTypeWithFacts(strictNullChecks && t.flags.has(.unknown) ? unknownUnionType : t, facts))
        if strictNullChecks {
            switch facts {
            case .neUndefined:
                return removeNullableByIntersection(reduced, .eqUndefined, .eqNull, .isNull, nullType)
            case .neNull:
                return removeNullableByIntersection(reduced, .eqNull, .eqUndefined, .isUndefined, undefinedType)
            case .neUndefinedOrNull, .truthy:
                return mapType(reduced, { (t: Type) -> Type in
                    if hasTypeFacts(t, .eqUndefinedOrNull) {
                        return getGlobalNonNullableTypeInstantiation(t)
                    }
                    return t
                })
            default:
                break
            }
        }
        return reduced
    }

    func removeNullableByIntersection(_ t: Type, _ targetFacts: TypeFacts, _ otherFacts: TypeFacts, _ otherIncludesFacts: TypeFacts, _ otherType: Type) -> Type {
        let facts = getTypeFacts(t, .eqUndefined | .eqNull | .isUndefined | .isNull)
        // Simply return the type if it never compares equal to the target nullable.
        if !facts.has(targetFacts) {
            return t
        }
        // By default we intersect with a union of {} and the opposite nullable.
        let emptyAndOtherUnion = getUnionType(.of(emptyObjectType, otherType))
        // For each constituent type that can compare equal to the target nullable, intersect with the above union
        // if the type doesn't already include the opposite nullable and the constituent can compare equal to the
        // opposite nullable; otherwise, just intersect with {}.
        return mapType(t, { (t: Type) -> Type in
            if hasTypeFacts(t, targetFacts) {
                if !facts.has(otherIncludesFacts) && hasTypeFacts(t, otherFacts) {
                    return getIntersectionType(.of(t, emptyAndOtherUnion))
                }
                return getIntersectionType(.of(t, emptyObjectType))
            }
            return t
        })
    }

    func recombineUnknownType(_ t: Type) -> Type {
        if t == unknownUnionType {
            return unknownType
        }
        return t
    }

    func getGlobalNonNullableTypeInstantiation(_ t: Type) -> Type {
        let alias = getGlobalNonNullableTypeAliasOrNil()
        if alias.exists {
            return getTypeAliasInstantiation(alias, .of(t), .none)
        }
        return getIntersectionType(.of(t, emptyObjectType))
    }

    func convertAutoToAny(_ t: Type) -> Type {
        if t == autoType {
            return anyType
        } else if t == autoArrayType {
            return anyArrayType
        }
        return t
    }
}
