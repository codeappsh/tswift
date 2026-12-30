extension IterationTypesResolver {
    func getResolvedIterationTypes(_ yieldType: Type, _ returnType: Type, _ nextType: Type) -> IterationTypes {
        return IterationTypes(yieldType: resolveIterationType(yieldType, .none).or(yieldType), returnType: resolveIterationType(returnType, .none).or(returnType), nextType: nextType)
    }
}

extension IterationTypes {
    var hasTypes: Bool {
        return yieldType.exists || returnType.exists || nextType.exists
    }

    func getType(_ typeKind: IterationTypeKind) -> Type {
        switch typeKind {
        case .yield:
            return yieldType
        case .return:
            return returnType
        case .next:
            return nextType
        default:
            break
        }
        fatalError("Unhandled case in getType(IterationTypeKind)")
    }
}

extension WideningContext {
    func getChildContext(_ propertyName: Text) -> WideningContext {
        if case let cached = childContexts[propertyName], cached.exists {
            return cached
        }
        let result = WideningContext.make(parent: self, propertyName: propertyName)
        if childContexts.isNone {
            childContexts = Map<Text, WideningContext>.make()
        }
        childContexts[propertyName] = result
        return result
    }
}

extension TupleNormalizer {
    func normalize(_ c: Checker!, _ elementTypes: Slice<Type>, _ elementInfos: Slice<TupleElement>) -> Bool {
        self.c = c
        lastRequiredIndex = -1
        firstRestIndex = -1
        lastOptionalOrRestIndex = -1
        for (i, t) in elementTypes.enumerated() {
            let info = elementInfos[i]
            if info.flags.has(.variadic) {
                if t.flags.has(.any) {
                    add(t, TupleElement.make(flags: .rest, labeledDeclaration: info.labeledDeclaration))
                } else if someContainedType(t, { t in t.flags.has(.instantiableNonPrimitive) || c.isGenericMappedType(t) }) {
                    // Generic variadic elements stay as they are.
                    add(t, info)
                } else if isTupleType(t) {
                    let spreadTypes = c.getElementTypes(t)
                    if spreadTypes.count + types.count >= 10_000 {
                        // c.currentNode is nil when declaration emit resolves a type through the emit
                        // resolver. There is no location to report against, and a diagnostic raised
                        // during emit would never be shown on the command line or in the editor.
                        if c.currentNode.exists {
                            let message: Message! = isPartOfTypeNode(c.currentNode) ? .type_produces_a_tuple_type_that_is_too_large_to_represent : .expression_produces_a_tuple_type_that_is_too_large_to_represent
                            c.error(c.currentNode, message)
                        }
                        return false
                    }
                    // Spread variadic elements with tuple types into the resulting tuple.
                    let spreadInfos = t.targetTupleType.elementInfos
                    for (j, s) in spreadTypes.enumerated() {
                        add(s, spreadInfos[j])
                    }
                } else {
                    // Treat everything else as an array type and create a rest element.
                    var s: Type = .none
                    if c.isArrayLikeType(t) {
                        s = c.getIndexTypeOfType(t, c.numberType)
                    }
                    if s.isNone {
                        s = c.errorType
                    }
                    add(s, TupleElement.make(flags: .rest, labeledDeclaration: info.labeledDeclaration))
                }
            } else {
                // Copy other element kinds with no change.
                add(t, info)
            }
        }
        // Turn optional elements preceding the last required element into required elements
        for i in 0..<max(0, lastRequiredIndex) {
            if infos[i].flags.has(.optional) {
                // The record may belong to another tuple too.
                infos[i] = TupleElement.make(flags: .required, labeledDeclaration: infos[i].labeledDeclaration)
            }
        }
        if firstRestIndex >= 0 && firstRestIndex < lastOptionalOrRestIndex {
            // Turn elements between first rest and last optional/rest into a single rest element
            var types: Slice<Type> = .none
            var i = firstRestIndex
            while i <= lastOptionalOrRestIndex {
                var t = self.types[i]
                if infos[i].flags.has(.variadic) {
                    t = c.getIndexedAccessType(t, c.numberType)
                }
                types.append(t)
                i += 1
            }
            self.types[firstRestIndex] = c.getUnionType(types)
            self.types = self.types.deleting(firstRestIndex + 1, lastOptionalOrRestIndex + 1)
            infos = infos.deleting(firstRestIndex + 1, lastOptionalOrRestIndex + 1)
        }
        return true
    }

    func add(_ t: Type, _ info: TupleElement) {
        if info.flags.has(.required) {
            lastRequiredIndex = types.count
        }
        if info.flags.has(.rest) && firstRestIndex < 0 {
            firstRestIndex = types.count
        }
        if info.flags.has(.optional | .rest) {
            lastOptionalOrRestIndex = types.count
        }
        types.append(c.addOptionalityEx(t, true, info.flags.has(.optional)))
        infos.append(info)
    }
}

extension ObjectLiteralDiscriminator {
    func len() -> Int {
        return props.count + members.count
    }

    func name(_ index: Int) -> Text {
        if index < props.count {
            return props[index].symbol.name
        }
        return members[index - props.count].name
    }

    func matches(_ index: Int, _ t: Type) -> Bool {
        var propType: Type = .none
        if index < props.count {
            let prop = props[index]
            if prop.kind == .propertyAssignment || prop.kind == .jsxAttribute {
                let initializer = prop.initializer
                if initializer.exists {
                    propType = c.getContextFreeTypeOfExpression(prop.initializer)
                } else {
                    propType = c.trueType  // JsxAttribute without initializer is always true
                }
            } else {
                propType = c.getContextFreeTypeOfExpression(prop.name)
            }
        } else {
            propType = c.undefinedType
        }
        for s in propType.distributed {
            if c.isTypeAssignableTo(s, t) {
                return true
            }
        }
        return false
    }
}
