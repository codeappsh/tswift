extension Checker {
    func checkObjectLiteral(_ node: Node, _ checkMode: CheckMode) -> Type {
        // Expando object literals have empty properties but filled exports
        if node.properties.nodes.isEmpty && node.symbol.exists && node.symbol.exports.count != 0 {
            let result = newAnonymousType(node.symbol, node.symbol.exports, .none, .none, .none)
            if node.isInJavaScriptFile && !isInJsonFile(node) {
                result.objectFlags |= .jsLiteral
            }
            // An expando object literal has no property children (len == 0), so there
            // is nothing to check here.
            return result  //nolint:customlint // expando object literal has no property children to check
        }
        checkNodeDeferred(node)
        let inDestructuringPattern = isAssignmentTarget(node)
        // Grammar checking
        checkGrammarObjectLiteralExpression(node.asObjectLiteralExpression, inDestructuringPattern)
        var allPropertiesTable: SymbolTable = .none
        let written = node.properties.nodes
        if strictNullChecks && written.some({ $0.kind == .spreadAssignment }) {
            allPropertiesTable = SymbolTable.make(room: written.count)
        }
        var propertiesTable = SymbolTable.make(room: written.count)
        var propertiesArray: Slice<Symbol> = .none
        var spread = emptyObjectType
        pushCachedContextualType(node)
        let contextualType = getApparentTypeOfContextualType(node, .none)
        var contextualTypeHasPattern: Bool = false
        if contextualType.exists {
            if case let pattern = patternForType[contextualType], pattern.exists, pattern.kind == .objectBindingPattern || pattern.kind == .objectLiteralExpression {
                contextualTypeHasPattern = true
            }
        }
        let inConstContext = isConstContext(node)
        var checkFlags: CheckFlags = .none
        if inConstContext {
            checkFlags = .readonly
        }
        var objectFlags = ObjectFlags.freshLiteral
        var patternWithComputedProperties = false
        var hasComputedStringProperty = false
        var hasComputedNumberProperty = false
        var hasComputedSymbolProperty = false
        // Spreads may cause an early bail; ensure computed names are always checked (this is cached)
        // As otherwise they may not be checked until exports for the type at this position are retrieved,
        // which may never occur.
        for elem in node.properties.nodes {
            if elem.name.exists && elem.name.kind == .computedPropertyName {
                checkComputedPropertyName(elem.name)
            }
        }
        var offset = 0
        func createObjectLiteralType() -> Type {
            var indexInfos: Slice<IndexInfo> = .none
            let isReadonly = isConstContext(node)
            if hasComputedStringProperty {
                indexInfos.append(getObjectLiteralIndexInfo(isReadonly, propertiesArray.dropFirst(offset), stringType))
            }
            if hasComputedNumberProperty {
                indexInfos.append(getObjectLiteralIndexInfo(isReadonly, propertiesArray.dropFirst(offset), numberType))
            }
            if hasComputedSymbolProperty {
                indexInfos.append(getObjectLiteralIndexInfo(isReadonly, propertiesArray.dropFirst(offset), esSymbolType))
            }
            let result = newAnonymousType(node.symbol, propertiesTable, .none, .none, indexInfos)
            result.objectFlags |= objectFlags | .objectLiteral | .containsObjectOrArrayLiteral
            if contextualType.isNone && node.isInJavaScriptFile && !isInJsonFile(node) {
                result.objectFlags |= .jsLiteral
            }
            if patternWithComputedProperties {
                result.objectFlags |= .objectLiteralPatternWithComputedProperties
            }
            if inDestructuringPattern {
                patternForType[result] = node
            }
            return result
        }
        for memberDecl in node.properties.nodes {
            var member = getSymbolOfDeclaration(memberDecl)
            var computedNameType: Type = .none
            if memberDecl.name.exists && memberDecl.name.kind == .computedPropertyName {
                computedNameType = checkComputedPropertyName(memberDecl.name)
            }
            if memberDecl.kind == .propertyAssignment || memberDecl.kind == .shorthandPropertyAssignment || isObjectLiteralMethod(memberDecl) {
                var t: Type = .none
                switch memberDecl.kind {
                case .propertyAssignment:
                    t = checkPropertyAssignment(memberDecl, checkMode)
                case .shorthandPropertyAssignment:
                    t = checkShorthandPropertyAssignment(memberDecl, inDestructuringPattern, checkMode)
                default:
                    t = checkObjectLiteralMethod(memberDecl, checkMode)
                }
                objectFlags |= t.objectFlags & .propagatingFlags
                var nameType: Type = .none
                if computedNameType.exists && isTypeUsableAsPropertyName(computedNameType) {
                    nameType = computedNameType
                }
                var prop: Symbol = .none
                if nameType.exists {
                    prop = newSymbolEx(.property | member.flags, getPropertyNameFromType(nameType), checkFlags | .late)
                } else {
                    prop = newSymbolEx(.property | member.flags, member.name, checkFlags)
                }
                let links = valueSymbolLinks.get(prop)
                if nameType.exists {
                    links.nameType = nameType
                }
                if inDestructuringPattern && hasDefaultValue(memberDecl) {
                    // If object literal is an assignment pattern and if the assignment pattern specifies a default value
                    // for the property, make the property optional.
                    prop.flags = prop.flags | .optional
                } else if contextualTypeHasPattern && !contextualType.objectFlags.has(.objectLiteralPatternWithComputedProperties) {
                    // If object literal is contextually typed by the implied type of a binding pattern, and if the
                    // binding pattern specifies a default value for the property, make the property optional.
                    let impliedProp = getPropertyOfType(contextualType, member.name)
                    if impliedProp.exists {
                        prop.flags = prop.flags | impliedProp.flags & .optional
                    } else if getIndexInfoOfType(contextualType, stringType).isNone {
                        error(memberDecl.name, .object_literal_may_only_specify_known_properties_and_0_does_not_exist_in_type_1, [.string(symbolToString(member)), .string(typeToString(contextualType))])
                    }
                }
                prop.declarationList = member.declarationList
                prop.parent = member.parent
                prop.valueDeclaration = member.valueDeclaration
                links.resolvedType = t
                links.target = member
                member = prop
                if allPropertiesTable.exists {
                    allPropertiesTable.set(prop.name, prop)
                }
                if contextualType.exists && checkMode.has(.inferential) && !checkMode.has(.skipContextSensitive) && (memberDecl.kind == .propertyAssignment || memberDecl.kind == .methodDeclaration) && isContextSensitive(memberDecl) {
                    let inferenceContext = getInferenceContext(node)
                    // In CheckMode.Inferential we should always have an inference context
                    var inferenceNode = memberDecl
                    if memberDecl.kind == .propertyAssignment {
                        inferenceNode = memberDecl.initializer
                    }
                    addIntraExpressionInferenceSite(inferenceContext, inferenceNode, t)
                }
            } else if memberDecl.kind == .spreadAssignment {
                if !propertiesArray.isEmpty {
                    spread = getSpreadType(spread, createObjectLiteralType(), node.symbol, objectFlags, inConstContext)
                    propertiesArray = .none
                    propertiesTable = SymbolTable.make()
                    hasComputedStringProperty = false
                    hasComputedNumberProperty = false
                    hasComputedSymbolProperty = false
                }
                let t = getReducedType(checkExpressionEx(memberDecl.expression, checkMode & .inferential))
                if isValidSpreadType(t) {
                    let mergedType = tryMergeUnionOfObjectTypeAndEmptyObject(t, inConstContext)
                    if allPropertiesTable.exists {
                        checkSpreadPropOverrides(mergedType, allPropertiesTable, memberDecl)
                    }
                    offset = propertiesArray.count
                    if isErrorType(spread) {
                        continue
                    }
                    spread = getSpreadType(spread, mergedType, node.symbol, objectFlags, inConstContext)
                } else {
                    error(memberDecl, .spread_types_may_only_be_created_from_object_types)
                    spread = errorType
                }
                continue
            } else {
                // TypeScript 1.0 spec (April 2014)
                // A get accessor declaration is processed in the same manner as
                // an ordinary function declaration(section 6.1) with no parameters.
                // A set accessor declaration is processed in the same manner
                // as an ordinary function declaration with a single parameter and a Void return type.
                assert(memberDecl.kind == .getAccessor || memberDecl.kind == .setAccessor)
                checkNodeDeferred(memberDecl)
            }
            if computedNameType.exists && !computedNameType.flags.has(.stringOrNumberLiteralOrUnique) {
                if isTypeAssignableTo(computedNameType, stringNumberSymbolType) {
                    if isTypeAssignableTo(computedNameType, numberType) {
                        hasComputedNumberProperty = true
                    } else if isTypeAssignableTo(computedNameType, esSymbolType) {
                        hasComputedSymbolProperty = true
                    } else {
                        hasComputedStringProperty = true
                    }
                    if inDestructuringPattern {
                        patternWithComputedProperties = true
                    }
                }
            } else {
                propertiesTable.set(member.name, member)
            }
            propertiesArray.append(member)
        }
        popContextualType()
        if isErrorType(spread) {
            return errorType
        }
        if spread != emptyObjectType {
            if !propertiesArray.isEmpty {
                spread = getSpreadType(spread, createObjectLiteralType(), node.symbol, objectFlags, inConstContext)
                propertiesArray = .none
                propertiesTable = SymbolTable.make()
                hasComputedStringProperty = false
                hasComputedNumberProperty = false
            }
            // remap the raw emptyObjectType fed in at the top into a fresh empty object literal type, unique to this use site
            return mapType(spread, { (t: Type) -> Type in
                if t == emptyObjectType {
                    return createObjectLiteralType()
                }
                return t
            })
        }
        return createObjectLiteralType()
    }

    func checkContextualDeprecations(_ node: Node) {
        if !makesSuggestions { return }
        let contextualType = getApparentTypeOfContextualType(node, .none)
        for property in node.properties.nodes {
            if isCanceled() {
                return
            }
            if property.name.exists && !(property.name.kind == .computedPropertyName) {
                checkDeprecatedProperty(property.name, contextualType)
            }
        }
    }

    func checkDeprecatedProperty(_ name: Node, _ contextualType: Type) {
        if contextualType.isNone {
            return
        }
        let prop = getPropertyOfType(contextualType, name.text)
        if prop.isNone || prop.declarationList.isEmpty {
            return
        }
        if isDeprecatedSymbol(prop) {
            addDeprecatedSuggestion(name, prop.declarationList, name.text)
        }
    }

    func checkSpreadPropOverrides(_ t: Type, _ props: SymbolTable, _ spread: Node) {
        for right in getPropertiesOfType(t) {
            if !right.flags.has(.optional) && !right.checkFlags.has(.partial) {
                if case let left = props[right.name], left.exists {
                    let diagnostic: Diagnostic! = error(left.valueDeclaration, .x_0_is_specified_more_than_once_so_this_usage_will_be_overwritten, [.string(left.name)])
                    diagnostic.addRelatedInfo(newDiagnosticForNode(spread, .this_spread_always_overwrites_this_property))
                }
            }
        }
    }

    /**
     * Since the source of spread types are object literals, which are not binary,
     * this function should be called in a left folding style, with left = previous result of getSpreadType
     * and right = the new element to be spread.
     */
    func getSpreadType(_ left: Type, _ right: Type, _ symbol: Symbol, _ objectFlags: ObjectFlags, _ readonly: Bool) -> Type {
        var left = left
        var right = right
        if left.flags.has(.any) || right.flags.has(.any) {
            return anyType
        }
        if left.flags.has(.unknown) || right.flags.has(.unknown) {
            return unknownType
        }
        if left.flags.has(.never) {
            return right
        }
        if right.flags.has(.never) {
            return left
        }
        left = tryMergeUnionOfObjectTypeAndEmptyObject(left, readonly)
        if left.flags.has(.union) {
            if checkCrossProductUnion(.of(left, right)) {
                return mapType(left, { t in getSpreadType(t, right, symbol, objectFlags, readonly) })
            }
            return errorType
        }
        right = tryMergeUnionOfObjectTypeAndEmptyObject(right, readonly)
        if right.flags.has(.union) {
            if checkCrossProductUnion(.of(left, right)) {
                return mapType(right, { t in getSpreadType(left, t, symbol, objectFlags, readonly) })
            }
            return errorType
        }
        if right.flags.has(.booleanLike | .numberLike | .bigIntLike | .stringLike | .enumLike | .nonPrimitive | .index) {
            return left
        }
        if isGenericObjectType(left) || isGenericObjectType(right) {
            if isEmptyObjectType(left) {
                return right
            }
            // When the left type is an intersection, we may need to merge the last constituent of the
            // intersection with the right type. For example when the left type is 'T & { a: string }'
            // and the right type is '{ b: string }' we produce 'T & { a: string, b: string }'.
            if left.flags.has(.intersection) {
                let types = left.types
                let lastLeft = types[types.count - 1]
                if isNonGenericObjectType(lastLeft) && isNonGenericObjectType(right) {
                    let newTypes = types.cloned()
                    newTypes[newTypes.count - 1] = getSpreadType(lastLeft, right, symbol, objectFlags, readonly)
                    return getIntersectionType(newTypes)
                }
            }
            return getIntersectionType(.of(left, right))
        }
        var skippedPrivateMembers: HandleSet<Text> = .none
        var indexInfos: Slice<IndexInfo> = .none
        if left == emptyObjectType {
            indexInfos = getIndexInfosOfType(right)
        } else {
            indexInfos = getUnionIndexInfos(.of(left, right))
        }
        let (rightProperties, leftProperties) = (getPropertiesOfType(right), getPropertiesOfType(left))
        let members = SymbolTable.make(room: leftProperties.count + rightProperties.count)
        for rightProp in rightProperties {
            if getDeclarationModifierFlagsFromSymbol(rightProp).has(.private | .protected) {
                skippedPrivateMembers.insert(rightProp.name)
            } else if isSpreadableProperty(rightProp) {
                members.set(rightProp.name, getSpreadSymbol(rightProp, readonly))
            }
        }
        for leftProp in leftProperties {
            if skippedPrivateMembers.contains(leftProp.name) || !isSpreadableProperty(leftProp) {
                continue
            }
            if members[leftProp.name].exists {
                let rightProp = members[leftProp.name]
                let rightType = getTypeOfSymbol(rightProp)
                if rightProp.flags.has(.optional) {
                    let declarations = leftProp.declarationList.concatenated(with: rightProp.declarationList)
                    let flags = SymbolFlags.property | (leftProp.flags & .optional)
                    let result = newSymbol(flags, leftProp.name)
                    let links = valueSymbolLinks.get(result)
                    // Optimization: avoid calculating the union type if spreading into the exact same type.
                    // This is common, e.g. spreading one options bag into another where the bags have the
                    // same type, or have properties which overlap. If the unions are large, it may turn out
                    // to be expensive to perform subtype reduction.
                    let leftType = getTypeOfSymbol(leftProp)
                    let leftTypeWithoutUndefined = removeMissingOrUndefinedType(leftType)
                    let rightTypeWithoutUndefined = removeMissingOrUndefinedType(rightType)
                    if leftTypeWithoutUndefined == rightTypeWithoutUndefined {
                        links.resolvedType = leftType
                    } else {
                        links.resolvedType = getUnionTypeEx(.of(leftType, rightTypeWithoutUndefined), .subtype, .none, .none)
                    }
                    spreadLinks.get(result).leftSpread = leftProp
                    spreadLinks.get(result).rightSpread = rightProp
                    result.declarationList = declarations
                    links.nameType = valueSymbolLinks.get(leftProp).nameType
                    members.set(leftProp.name, result)
                }
            } else {
                members.set(leftProp.name, getSpreadSymbol(leftProp, readonly))
            }
        }
        let spreadIndexInfos = indexInfos.sameMapped({ info in getIndexInfoWithReadonly(info, readonly) })
        let spread = newAnonymousType(symbol, members, .none, .none, spreadIndexInfos)
        spread.objectFlags |= .objectLiteral | .containsObjectOrArrayLiteral | .containsSpread | objectFlags
        return spread
    }

    func getIndexInfoWithReadonly(_ info: IndexInfo, _ readonly: Bool) -> IndexInfo {
        if info.isReadonly != readonly {
            return newIndexInfo(info.keyType, info.valueType, readonly, info.declaration, info.components)
        }
        return info
    }

    func isValidSpreadType(_ t: Type) -> Bool {
        let s = removeDefinitelyFalsyTypes(mapType(t, getBaseConstraintOrType))
        return s.flags.has(.any | .nonPrimitive | .object | .instantiableNonPrimitive) || s.flags.has(.unionOrIntersection) && s.types.every(isValidSpreadType)
    }

    func getUnionIndexInfos(_ types: Slice<Type>) -> Slice<IndexInfo> {
        let sourceInfos = getIndexInfosOfType(types[0])
        var result: Slice<IndexInfo> = .none
        for info in sourceInfos {
            let indexType = info.keyType
            if types.every({ t in getIndexInfoOfType(t, indexType).exists }) {
                let valueType = getUnionType(types.mapped({ t in getIndexTypeOfType(t, indexType) }))
                let isReadonly = types.some({ t in getIndexInfoOfType(t, indexType).isReadonly })
                result.append(newIndexInfo(indexType, valueType, isReadonly, .none, .none))
            }
        }
        return result
    }

    func isNonGenericObjectType(_ t: Type) -> Bool {
        return t.flags.has(.object) && !isGenericMappedType(t)
    }

    func tryMergeUnionOfObjectTypeAndEmptyObject(_ t: Type, _ readonly: Bool) -> Type {
        if !t.flags.has(.union) {
            return t
        }
        if t.types.every(isEmptyObjectTypeOrSpreadsIntoEmptyObject) {
            let empty = t.types.find(isEmptyObjectType)
            if empty.exists {
                return empty
            }
            return emptyObjectType
        }
        let firstType = t.types.find({ t in !isEmptyObjectTypeOrSpreadsIntoEmptyObject(t) })
        if firstType.isNone {
            return t
        }
        let secondType = t.types.find({ t in t != firstType && !isEmptyObjectTypeOrSpreadsIntoEmptyObject(t) })
        if secondType.exists {
            return t
        }
        // gets the type as if it had been spread, but where everything in the spread is made optional
        let members = SymbolTable.make()
        for prop in getPropertiesOfType(firstType) {
            if getDeclarationModifierFlagsFromSymbol(prop).has(.private | .protected) {
                // do nothing, skip privates
            } else if isSpreadableProperty(prop) {
                let isSetonlyAccessor = prop.flags.has(.setAccessor) && !prop.flags.has(.getAccessor)
                let flags = SymbolFlags.property | .optional
                let result = newSymbolEx(flags, prop.name, prop.checkFlags & .late | (readonly ? .readonly : .none))
                let links = valueSymbolLinks.get(result)
                if isSetonlyAccessor {
                    links.resolvedType = undefinedType
                } else {
                    links.resolvedType = addOptionalityEx(getTypeOfSymbol(prop), true, true)
                }
                result.declarationList = prop.declarationList
                links.nameType = valueSymbolLinks.get(prop).nameType
                mappedSymbolLinks.get(result).syntheticOrigin = prop
                members.set(prop.name, result)
            }
        }
        let spread = newAnonymousType(firstType.symbol, members, .none, .none, getIndexInfosOfType(firstType))
        spread.objectFlags |= .objectLiteral | .containsObjectOrArrayLiteral
        return spread
    }

    // We approximate own properties as non-methods plus methods that are inside the object literal
    func isSpreadableProperty(_ prop: Symbol) -> Bool {
        return !prop.declarationList.some(isPrivateIdentifierClassElementDeclaration) && !prop.flags.has(.method | .getAccessor | .setAccessor) || !prop.declarationList.some({ d in d.parent.exists && d.parent.isClassLike })
    }

    func getSpreadSymbol(_ prop: Symbol, _ readonly: Bool) -> Symbol {
        let isSetonlyAccessor = prop.flags.has(.setAccessor) && !prop.flags.has(.getAccessor)
        if !isSetonlyAccessor && readonly == isReadonlySymbol(prop) {
            return prop
        }
        let flags = SymbolFlags.property | (prop.flags & .optional)
        let result = newSymbolEx(flags, prop.name, prop.checkFlags & .late | (readonly ? .readonly : .none))
        let links = valueSymbolLinks.get(result)
        if isSetonlyAccessor {
            links.resolvedType = undefinedType
        } else {
            links.resolvedType = getTypeOfSymbol(prop)
        }
        result.declarationList = prop.declarationList
        links.nameType = valueSymbolLinks.get(prop).nameType
        mappedSymbolLinks.get(result).syntheticOrigin = prop
        return result
    }

    func isEmptyObjectTypeOrSpreadsIntoEmptyObject(_ t: Type) -> Bool {
        return isEmptyObjectType(t) || t.flags.has(.null | .undefined | .booleanLike | .numberLike | .bigIntLike | .stringLike | .enumLike | .nonPrimitive | .index)
    }

    func hasDefaultValue(_ node: Node) -> Bool {
        return node.kind == .bindingElement && node.initializer.exists || node.kind == .propertyAssignment && hasDefaultValue(node.initializer) || node.kind == .shorthandPropertyAssignment && node.asShorthandPropertyAssignment.objectAssignmentInitializer.exists || node.kind == .binaryExpression && node.asBinaryExpression.operatorToken.kind == .equalsToken
    }

    func isConstContext(_ node: Node) -> Bool {
        let parent = node.parent
        return isConstAssertion(parent) || isInlineImportAttributes(node) || isValidConstAssertionArgument(node) && isConstTypeVariable(getContextualType(node, .none), 0) || (parent.kind == .parenthesizedExpression || parent.kind == .arrayLiteralExpression || parent.kind == .spreadElement) && isConstContext(parent) || (parent.kind == .propertyAssignment || parent.kind == .shorthandPropertyAssignment || parent.kind == .templateSpan) && isConstContext(parent.parent)
    }

    func isInlineImportAttributes(_ node: Node) -> Bool {
        if !(node.kind == .objectLiteralExpression) || !(node.parent.kind == .propertyAssignment) || node.parent.initializer != node {
            return false
        }
        let property = node.parent
        if (!(property.name.kind == .identifier) && !property.name.isStringLiteralLike) || property.name.text != "with" {
            return false
        }
        let options = property.parent
        if !(options.kind == .objectLiteralExpression) {
            return false
        }
        let importCall = findAncestor(options, isImportCall)
        return importCall.exists && importCall.arguments.nodes.count > 1 && importCall.arguments.nodes[1].skippingParentheses == options
    }

    func isValidConstAssertionArgument(_ node: Node) -> Bool {
        switch node.kind {
        case .stringLiteral, .noSubstitutionTemplateLiteral, .numericLiteral, .bigIntLiteral, .trueKeyword, .falseKeyword, .arrayLiteralExpression, .objectLiteralExpression, .templateExpression:
            return true
        case .parenthesizedExpression:
            return isValidConstAssertionArgument(node.expression)
        case .prefixUnaryExpression:
            let op = node.asPrefixUnaryExpression.operatorKind
            let arg = node.asPrefixUnaryExpression.operand
            return op == .minusToken && (arg.kind == .numericLiteral || arg.kind == .bigIntLiteral) || op == .plusToken && arg.kind == .numericLiteral
        case .propertyAccessExpression, .elementAccessExpression:
            let expr = node.expression.skippingParentheses
            var symbol: Symbol = .none
            if isEntityNameExpression(expr) {
                symbol = resolveEntityName(expr, .value, true, false, .none)
            }
            return symbol.exists && symbol.flags.has(.enum)
        default:
            break
        }
        return false
    }

    func isConstTypeVariable(_ t: Type, _ depth: Int) -> Bool {
        if depth >= 5 || t.isNone {
            return false
        }
        if t.flags.has(.typeParameter) {
            return t.symbol.exists && t.symbol.declarationList.some({ d in hasSyntacticModifier(d, .const) })
        } else if t.flags.has(.unionOrIntersection) {
            return t.types.some({ s in isConstTypeVariable(s, depth) })
        } else if t.flags.has(.indexedAccess) {
            return isConstTypeVariable(t.objectType, depth + 1)
        } else if t.flags.has(.conditional) {
            return isConstTypeVariable(getConstraintOfConditionalType(t), depth + 1)
        } else if t.flags.has(.substitution) {
            return isConstTypeVariable(t.baseType, depth)
        } else if t.objectFlags.has(.mapped) {
            let typeVariable = getHomomorphicTypeVariable(t)
            return typeVariable.exists && isConstTypeVariable(typeVariable, depth)
        } else if isGenericTupleType(t) {
            for (i, s) in getElementTypes(t).enumerated() {
                if t.targetTupleType.elementInfos[i].flags.has(.variadic) && isConstTypeVariable(s, depth) {
                    return true
                }
            }
        }
        return false
    }

    func checkPropertyAssignment(_ node: Node, _ checkMode: CheckMode) -> Type {
        // Do not use hasDynamicName here, because that returns false for well known symbols.
        // We want to perform checkComputedPropertyName for all computed properties, including
        // well known symbols.
        if node.name.kind == .computedPropertyName {
            checkComputedPropertyName(node.name)
        }
        let initializerType = checkExpressionForMutableLocation(node.initializer, checkMode)
        if node.type.exists {
            let t = getTypeFromTypeNode(node.type)
            checkTypeAssignableToAndOptionallyElaborate(initializerType, t, node, node.initializer, nil, nil)
            return t
        }
        return initializerType
    }

    func checkShorthandPropertyAssignment(_ node: Node, _ inDestructuringPattern: Bool, _ checkMode: CheckMode) -> Type {
        var expr: Node = .none
        if !inDestructuringPattern {
            expr = node.asShorthandPropertyAssignment.objectAssignmentInitializer
        }
        if expr.isNone {
            expr = node.name
        }
        let expressionType = checkExpressionForMutableLocation(expr, checkMode)
        if node.type.exists {
            let t = getTypeFromTypeNode(node.type)
            checkTypeAssignableToAndOptionallyElaborate(expressionType, t, node, expr, nil, nil)
            return t
        }
        return expressionType
    }

    func isInPropertyInitializerOrClassStaticBlock(_ node: Node, _ ignoreArrowFunctions: Bool) -> Bool {
        return findAncestorOrQuit(node, { (node: Node) -> FindAncestorResult in
            switch node.kind {
            case .propertyDeclaration, .classStaticBlockDeclaration:
                return .true
            case .typeQuery, .jsxClosingElement:
                return .quit
            case .arrowFunction:
                return ignoreArrowFunctions ? .false : .quit
            case .block:
                return isFunctionLikeDeclaration(node.parent) && node.parent.kind != .arrowFunction ? .quit : .false
            default:
                return .false
            }
        }).exists
    }

    func getNarrowedTypeOfSymbol(_ symbol: Symbol, _ location: Node) -> Type {
        var t = getTypeOfSymbol(symbol)
        let declaration = symbol.valueDeclaration
        if declaration.exists {
            switch true {
            // If we have a non-rest binding element with no initializer declared as a const variable or a const-like
            // parameter (a parameter for which there are no assignments in the function body), and if the parent type
            // for the destructuring is a union type, one or more of the binding elements may represent discriminant
            // properties, and we want the effects of conditional checks on such discriminants to affect the types of
            // other binding elements from the same destructuring. Consider:
            //
            //   type Action =
            //       | { kind: 'A', payload: number }
            //       | { kind: 'B', payload: string };
            //
            //   function f({ kind, payload }: Action) {
            //       if (kind === 'A') {
            //           payload.toFixed();
            //       }
            //       if (kind === 'B') {
            //           payload.toUpperCase();
            //       }
            //   }
            //
            // Above, we want the conditional checks on 'kind' to affect the type of 'payload'. To facilitate this, we use
            // the binding pattern AST instance for '{ kind, payload }' as a pseudo-reference and narrow this reference
            // as if it occurred in the specified location. We then recompute the narrowed binding element type by
            // destructuring from the narrowed parent type.
            case declaration.kind == .bindingElement && declaration.initializer.isNone && !hasDotDotDotToken(declaration) && declaration.parent.elements.nodes.count >= 2:
                let rootDeclaration = declaration.rootDeclaration
                let rootInitializer = rootDeclaration.initializer
                // Avoid declaration circularity without blocking binding defaults or nested callbacks.
                if rootInitializer.exists && isNodeDescendantOf(location, rootInitializer) && getControlFlowContainer(declaration) == getControlFlowContainer(location) {
                    break
                }
                let parent = declaration.parent.parent
                if rootDeclaration.kind == .variableDeclaration && getCombinedNodeFlagsCached(rootDeclaration).has(.constant) || rootDeclaration.kind == .parameter {
                    let links = nodeLinks.get(parent)
                    if !links.flags.has(.inCheckIdentifier) {
                        links.flags |= .inCheckIdentifier
                        let parentType = getTypeForBindingElementParent(parent, .normal)
                        var parentTypeConstraint: Type = .none
                        if parentType.exists {
                            parentTypeConstraint = mapType(parentType, getBaseConstraintOrType)
                        }
                        // Guard parent-type resolution only; flow analysis should allow re-entrant narrowing
                        links.flags &= ~.inCheckIdentifier
                        if parentTypeConstraint.exists && parentTypeConstraint.flags.has(.union) && !(rootDeclaration.kind == .parameter && isSomeSymbolAssigned(rootDeclaration)) {
                            let pattern = declaration.parent
                            let narrowedType = getFlowTypeOfReferenceEx(pattern, parentTypeConstraint, parentTypeConstraint, .none, getFlowNodeOfNode(location))
                            if narrowedType.flags.has(.never) {
                                t = neverType
                            } else {
                                // Destructurings are validated against the parent type elsewhere. Here we disable tuple bounds
                                // checks because the narrowed type may have lower arity than the full parent type. For example,
                                // for the declaration [x, y]: [1, 2] | [3], we may have narrowed the parent type to just [3].
                                t = getBindingElementTypeFromParentType(declaration, narrowedType, true)
                            }
                        }
                    }
                }
            // If we have a const-like parameter with no type annotation or initializer, and if the parameter is contextually
            // typed by a signature with a single rest parameter of a union of tuple types, one or more of the parameters may
            // represent discriminant tuple elements, and we want the effects of conditional checks on such discriminants to
            // affect the types of other parameters in the same parameter list. Consider:
            //
            //   type Action = [kind: 'A', payload: number] | [kind: 'B', payload: string];
            //
            //   const f: (...args: Action) => void = (kind, payload) => {
            //       if (kind === 'A') {
            //           payload.toFixed();
            //       }
            //       if (kind === 'B') {
            //           payload.toUpperCase();
            //       }
            //   }
            //
            // Above, we want the conditional checks on 'kind' to affect the type of 'payload'. To facilitate this, we use
            // the arrow function AST node for '(kind, payload) => ...' as a pseudo-reference and narrow this reference as
            // if it occurred in the specified location. We then recompute the narrowed parameter type by indexing into the
            // narrowed tuple type.
            case declaration.kind == .parameter && declaration.type.isNone && declaration.initializer.isNone && !hasDotDotDotToken(declaration):
                let fn = declaration.parent
                if fn.parameters.nodes.count >= 2 && isContextSensitiveFunctionOrObjectLiteralMethod(fn) {
                    let contextualSignature = getContextualSignature(fn)
                    if contextualSignature.exists && contextualSignature.parameters.count == 1 && signatureHasRestParameter(contextualSignature) {
                        var mapper: Mapper = .none
                        let context = getInferenceContext(fn)
                        if context.exists {
                            mapper = context.nonFixingMapper
                        }
                        let restType = getReducedApparentType(instantiateType(getTypeOfSymbol(contextualSignature.parameters[0]), mapper))
                        if restType.flags.has(.union) && everyType(restType, isTupleType) && !fn.parameters.nodes.some(isSomeSymbolAssigned) {
                            let narrowedType = getFlowTypeOfReferenceEx(fn, restType, restType, .none, getFlowNodeOfNode(location))
                            let index = fn.parameters.nodes.index(of: declaration) - (getThisParameter(fn).exists ? 1 : 0)
                            t = getIndexedAccessType(narrowedType, getNumberLiteralType(Double(index)))
                        }
                    }
                }
            default:
                break
            }
        }
        return t
    }

    func isReadonlyAssignmentDeclaration(_ node: Node) -> Bool {
        if !(node.kind == .callExpression) {
            return false
        }
        let propertyDescriptorType = checkExpressionCached(node.arguments.nodes[2])
        if case let valueType = getTypeOfPropertyOfType(propertyDescriptorType, SymbolName.value), valueType.exists {
            if case let writableProp = getPropertyOfType(propertyDescriptorType, Text("writable")), writableProp.exists {
                var writableType: Type = .none
                if writableProp.valueDeclaration.exists && writableProp.valueDeclaration.kind == .propertyAssignment {
                    writableType = checkExpression(writableProp.valueDeclaration.initializer)
                } else {
                    writableType = getTypeOfSymbol(writableProp)
                }
                return writableType.flags.has(.booleanLiteral) && getBooleanLiteralValue(writableType) == false
            }
            return true
        }
        return getTypeOfPropertyOfType(propertyDescriptorType, Text("set")).isNone
    }

    func isReadonlySymbol(_ symbol: Symbol) -> Bool {
        // The following symbols are considered read-only:
        // Properties with a 'readonly' modifier
        // Variables declared with 'const'
        // Get accessors without matching set accessors
        // Enum members
        // Object.defineProperty assignments with writable false or no setter
        // Unions and intersections of the above (unions and intersections eagerly set isReadonly on creation)
        return symbol.checkFlags.has(.readonly) || symbol.flags.has(.property) && getDeclarationModifierFlagsFromSymbol(symbol).has(.readonly) || symbol.flags.has(.variable) && getDeclarationNodeFlagsFromSymbol(symbol).has(.constant) || symbol.flags.has(.accessor) && !symbol.flags.has(.setAccessor) || symbol.flags.has(.enumMember) || symbol.declarationList.some(isReadonlyAssignmentDeclaration)
    }

    func checkObjectLiteralMethod(_ node: Node, _ checkMode: CheckMode) -> Type {
        // Grammar checking
        checkGrammarMethod(node)
        // Do not use hasDynamicName here, because that returns false for well known symbols.
        // We want to perform checkComputedPropertyName for all computed properties, including
        // well known symbols.
        if node.name.kind == .computedPropertyName {
            checkComputedPropertyName(node.name)
        }
        let uninstantiatedType = checkFunctionExpressionOrObjectLiteralMethod(node, checkMode)
        return instantiateTypeWithSingleGenericCallSignature(node, uninstantiatedType, checkMode)
    }

    func checkExpressionForMutableLocation(_ node: Node, _ checkMode: CheckMode) -> Type {
        let t = checkExpressionEx(node, checkMode)
        if isConstContext(node) {
            return getRegularTypeOfLiteralType(t)
        } else if isTypeAssertion(node) {
            return t
        } else {
            return getWidenedLiteralLikeTypeForContextualType(t, instantiateContextualType(getContextualType(node, .none), node, .none))
        }
    }

    func getResolvedSymbol(_ node: Node) -> Symbol {
        let links = symbolNodeLinks.get(node)
        if links.resolvedSymbol.isNone {
            var symbol: Symbol = .none
            if !node.isMissing {
                symbol = resolveName(node, node.text, .value | .exportValue, getCannotFindNameDiagnosticForName(node), !isWriteOnlyAccess(node), false)
            }
            links.resolvedSymbol = symbol.or(unknownSymbol)
        }
        return links.resolvedSymbol
    }

    func getResolvedSymbolOrNil(_ node: Node) -> Symbol {
        return symbolNodeLinks.get(node).resolvedSymbol
    }

    func getReferencedValueOrAliasSymbol(_ reference: Node) -> Symbol {
        let resolvedSymbol = symbolNodeLinks.get(reference).resolvedSymbol
        if resolvedSymbol.exists && resolvedSymbol != unknownSymbol {
            return resolvedSymbol
        }
        return resolveName(reference, reference.text, .value | .exportValue | .alias, nil, false, false)
    }

    func getCannotFindNameDiagnosticForName(_ node: Node) -> Message! {
        let name = node.text
        if !Self.namesWithAdvice.contains(name) {
            let isShorthand = node.parent.kind == .shorthandPropertyAssignment
            return isShorthand ? .no_value_exists_in_scope_for_the_shorthand_property_0_Either_declare_one_or_provide_an_initializer : .cannot_find_name_0
        }
        switch name {
        case "document", "console":
            return .cannot_find_name_0_Do_you_need_to_change_your_target_library_Try_changing_the_lib_compiler_option_to_include_dom
        case "$":
            return compilerOptions.usesWildcardTypes() ? .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_jQuery_Try_npm_i_save_dev_types_Slashjquery : .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_jQuery_Try_npm_i_save_dev_types_Slashjquery_and_then_add_jquery_to_the_types_field_in_your_tsconfig
        case "beforeEach", "describe", "suite", "it", "test":
            return compilerOptions.usesWildcardTypes() ? .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_a_test_runner_Try_npm_i_save_dev_types_Slashjest_or_npm_i_save_dev_types_Slashmocha : .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_a_test_runner_Try_npm_i_save_dev_types_Slashjest_or_npm_i_save_dev_types_Slashmocha_and_then_add_jest_or_mocha_to_the_types_field_in_your_tsconfig
        case "process", "require", "Buffer", "module", "NodeJS":
            return compilerOptions.usesWildcardTypes() ? .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_node_Try_npm_i_save_dev_types_Slashnode : .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_node_Try_npm_i_save_dev_types_Slashnode_and_then_add_node_to_the_types_field_in_your_tsconfig
        case "Bun":
            return compilerOptions.usesWildcardTypes() ? .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_Bun_Try_npm_i_save_dev_types_Slashbun : .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_Bun_Try_npm_i_save_dev_types_Slashbun_and_then_add_bun_to_the_types_field_in_your_tsconfig
        case "Map", "Set", "Promise", "Symbol", "WeakMap", "WeakSet", "Iterator", "AsyncIterator", "SharedArrayBuffer", "Atomics", "AsyncIterable", "AsyncIterableIterator", "AsyncGenerator", "AsyncGeneratorFunction", "BigInt", "Reflect", "BigInt64Array", "BigUint64Array":
            return .cannot_find_name_0_Do_you_need_to_change_your_target_library_Try_changing_the_lib_compiler_option_to_1_or_later
        case "await":
            if node.parent.kind == .callExpression {
                return .cannot_find_name_0_Did_you_mean_to_write_this_in_an_async_function
            }
            fallthrough
        default:
            if node.parent.kind == .shorthandPropertyAssignment {
                return .no_value_exists_in_scope_for_the_shorthand_property_0_Either_declare_one_or_provide_an_initializer
            }
            return .cannot_find_name_0
        }
    }
}
