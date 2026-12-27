extension Relation {
    func get(_ key: TypeKey) -> RelationComparisonResult {
        return results[key]
    }

    func set(_ key: TypeKey, _ result: RelationComparisonResult) {
        if results.isNone {
            results = Map<TypeKey, RelationComparisonResult>.make()
        }
        results[key] = result
    }

    func size() -> Int {
        return results.count
    }
}

extension Checker {
    func isTypeIdenticalTo(_ source: Type, _ target: Type) -> Bool {
        return isTypeRelatedTo(source, target, identityRelation)
    }

    func compareTypesIdentical(_ source: Type, _ target: Type) -> Ternary {
        if isTypeRelatedTo(source, target, identityRelation) {
            return .true
        }
        return .false
    }

    func compareTypesAssignableSimple(_ source: Type, _ target: Type) -> Ternary {
        if isTypeRelatedTo(source, target, assignableRelation) {
            return .true
        }
        return .false
    }

    func compareTypesAssignableWorker(_ source: Type, _ target: Type, _ reportErrors: Bool) -> Ternary {
        if isTypeRelatedTo(source, target, assignableRelation) {
            return .true
        }
        return .false
    }

    func compareTypesSubtypeOf(_ source: Type, _ target: Type) -> Ternary {
        if isTypeRelatedTo(source, target, subtypeRelation) {
            return .true
        }
        return .false
    }

    func isTypeAssignableTo(_ source: Type, _ target: Type) -> Bool {
        return isTypeRelatedTo(source, target, assignableRelation)
    }

    func isTypeSubtypeOf(_ source: Type, _ target: Type) -> Bool {
        return isTypeRelatedTo(source, target, subtypeRelation)
    }

    func isTypeStrictSubtypeOf(_ source: Type, _ target: Type) -> Bool {
        return isTypeRelatedTo(source, target, strictSubtypeRelation)
    }

    func isTypeComparableTo(_ source: Type, _ target: Type) -> Bool {
        return isTypeRelatedTo(source, target, comparableRelation)
    }

    func areTypesComparable(_ type1: Type, _ type2: Type) -> Bool {
        return isTypeComparableTo(type1, type2) || isTypeComparableTo(type2, type1)
    }

    func isTypeRelatedTo(_ source: Type, _ target: Type, _ relation: Relation!) -> Bool {
        var source = source
        var target = target
        if isFreshLiteralType(source) {
            source = source.regularType
        }
        if isFreshLiteralType(target) {
            target = target.regularType
        }
        if source == target {
            return true
        }
        if relation !== identityRelation {
            if relation === comparableRelation && !target.flags.has(.never) && isSimpleTypeRelatedTo(target, source, relation, nil) || isSimpleTypeRelatedTo(source, target, relation, nil) {
                return true
            }
        } else if !(source.flags | target.flags).has(.unionOrIntersection | .indexedAccess | .conditional | .substitution) {
            // We have excluded types that may simplify to other forms, so types must have identical flags
            if source.flags != target.flags {
                return false
            }
            if source.flags.has(.singleton) {
                return true
            }
        }
        if source.flags.has(.object) && target.flags.has(.object) {
            let (id, _) = getRelationKey(source, target, .none, relation === identityRelation, false)
            let related = relation.get(id)
            if related != .none {
                // Propagate the reliability flags recorded with the cached result so that variance measurement
                // doesn't lose `Unmeasurable`/`Unreliable` when a probe is answered from the cache.
                reliabilityFlags |= related & (.reportsUnmeasurable | .reportsUnreliable)
                return related.has(.succeeded)
            }
        }
        if source.flags.has(.structuredOrInstantiable) || target.flags.has(.structuredOrInstantiable) {
            return checkTypeRelatedTo(source, target, relation, .none)
        }
        return false
    }

    // isSimpleTypeRelatedTo is small enough to be inlined into callers, so relating two structured or instantiable
    // types when the target isn't a union, by far the most common case, fails without a function call.
    func isSimpleTypeRelatedTo(_ source: Type, _ target: Type, _ relation: Relation!, _ errorReporter: ((Message?, [LiteralValue]) -> Void)?) -> Bool {
        if (source.flags & ~.structuredOrInstantiable | target.flags & ~(.structuredOrInstantiable & ~.union)).isEmpty {
            return false
        }
        return isSimpleTypeRelatedToWorker(source, target, relation, errorReporter)
    }

    func isSimpleTypeRelatedToWorker(_ source: Type, _ target: Type, _ relation: Relation!, _ errorReporter: ((Message?, [LiteralValue]) -> Void)?) -> Bool {
        let s = source.flags
        let t = target.flags
        // The following two shortcuts produce the same results as the full set of checks below.
        // Two enum members of the same kind: only the matching value and enum check can apply.
        if s == t && (s == .numberLiteral | .enumLiteral || s == .stringLiteral | .enumLiteral) {
            return source.value == target.value && isEnumTypeRelatedTo(source.symbol, target.symbol, errorReporter)
        }
        // Two structured or instantiable types: only the unknown-like union check can apply.
        if ((s | t) & ~.structuredOrInstantiable).isEmpty {
            return t.has(.union) && (relation === assignableRelation || relation === comparableRelation) && isUnknownLikeUnionType(target)
        }
        if t.has(.any) || s.has(.never) || source == wildcardType {
            return true
        }
        if t.has(.unknown) && !(relation === strictSubtypeRelation && s.has(.any)) {
            return true
        }
        if t.has(.never) {
            return false
        }
        if s.has(.stringLike) && t.has(.string) {
            return true
        }
        if s.has(.stringLiteral) && s.has(.enumLiteral) && t.has(.stringLiteral) && !t.has(.enumLiteral) && source.value == target.value {
            return true
        }
        if s.has(.numberLike) && t.has(.number) {
            return true
        }
        if s.has(.numberLiteral) && s.has(.enumLiteral) && t.has(.numberLiteral) && !t.has(.enumLiteral) && source.value == target.value {
            return true
        }
        if s.has(.bigIntLike) && t.has(.bigInt) {
            return true
        }
        if s.has(.booleanLike) && t.has(.boolean) {
            return true
        }
        if s.has(.esSymbolLike) && t.has(.esSymbol) {
            return true
        }
        if s.has(.enum) && t.has(.enum) && source.symbol.name == target.symbol.name && isEnumTypeRelatedTo(source.symbol, target.symbol, errorReporter) {
            return true
        }
        if s.has(.enumLiteral) && t.has(.enumLiteral) {
            if s.has(.union) && t.has(.union) && isEnumTypeRelatedTo(source.symbol, target.symbol, errorReporter) {
                return true
            }
            if s.has(.literal) && t.has(.literal) && source.value == target.value && isEnumTypeRelatedTo(source.symbol, target.symbol, errorReporter) {
                return true
            }
        }
        // In non-strictNullChecks mode, `undefined` and `null` are assignable to anything except `never`.
        // Since unions and intersections may reduce to `never`, we exclude them here.
        if s.has(.undefined) && (!strictNullChecks && !t.has(.unionOrIntersection) || t.has(.undefined | .void)) {
            return true
        }
        if s.has(.null) && (!strictNullChecks && !t.has(.unionOrIntersection) || t.has(.null)) {
            return true
        }
        if s.has(.object) && t.has(.nonPrimitive) && !(relation === strictSubtypeRelation && isEmptyAnonymousObjectType(source) && !source.objectFlags.has(.freshLiteral)) {
            return true
        }
        if relation === assignableRelation || relation === comparableRelation {
            if s.has(.any) {
                return true
            }
            // Type number is assignable to any computed numeric enum type or any numeric enum literal type, and
            // a numeric literal type is assignable any computed numeric enum type or any numeric enum literal type
            // with a matching value. These rules exist such that enums can be used for bit-flag purposes.
            if s.has(.number) && (t.has(.enum) || t.has(.numberLiteral) && t.has(.enumLiteral)) {
                return true
            }
            if s.has(.numberLiteral) && !s.has(.enumLiteral) && (t.has(.enum) || t.has(.numberLiteral) && t.has(.enumLiteral) && source.value == target.value) {
                return true
            }
            // Anything is assignable to a union containing undefined, null, and {}
            if isUnknownLikeUnionType(target) {
                return true
            }
        }
        return false
    }

    func isEnumTypeRelatedTo(_ source: Symbol, _ target: Symbol, _ errorReporter: ((Message?, [LiteralValue]) -> Void)?) -> Bool {
        let sourceSymbol = source.flags.has(.enumMember) ? getParentOfSymbol(source) : source
        let targetSymbol = target.flags.has(.enumMember) ? getParentOfSymbol(target) : target
        if sourceSymbol == targetSymbol {
            return true
        }
        if sourceSymbol.name != targetSymbol.name || !sourceSymbol.flags.has(.regularEnum) || !targetSymbol.flags.has(.regularEnum) {
            return false
        }
        let key = EnumRelationKey(sourceId: Int(sourceSymbol.raw), targetId: Int(targetSymbol.raw))
        if case let entry = enumRelation[key], entry != .none, !(entry.has(.failed) && errorReporter != nil) {
            return entry.has(.succeeded)
        }
        let targetEnumType = getTypeOfSymbol(targetSymbol)
        for sourceProperty in getPropertiesOfType(getTypeOfSymbol(sourceSymbol)) {
            if sourceProperty.flags.has(.enumMember) {
                let targetProperty = getPropertyOfType(targetEnumType, sourceProperty.name)
                if targetProperty.isNone || !targetProperty.flags.has(.enumMember) {
                    if errorReporter != nil {
                        errorReporter!(.property_0_is_missing_in_type_1, [.string(symbolToString(sourceProperty)), .string(typeToStringEx(getDeclaredTypeOfSymbol(targetSymbol), .none, .useFullyQualifiedType, .none))])
                    }
                    enumRelation[key] = .failed
                    return false
                }
                let sourceValue = getEnumMemberValue(getDeclarationOfKind(sourceProperty, .enumMember)).value
                let targetValue = getEnumMemberValue(getDeclarationOfKind(targetProperty, .enumMember)).value
                if sourceValue != targetValue {
                    // If we have 2 enums with *known* values that differ, they are incompatible.
                    if sourceValue.exists && targetValue.exists {
                        if errorReporter != nil {
                            errorReporter!(.each_declaration_of_0_1_differs_in_its_value_where_2_was_expected_but_3_was_given, [.string(symbolToString(targetSymbol)), .string(symbolToString(targetProperty)), .string(valueToString(targetValue)), .string(valueToString(sourceValue))])
                        }
                        enumRelation[key] = .failed
                        return false
                    }
                    // At this point we know that at least one of the values is 'undefined'.
                    // This may mean that we have an opaque member from an ambient enum declaration,
                    // or that we were not able to calculate it (which is basically an error).
                    //
                    // Either way, we can assume that it's numeric.
                    // If the other is a string, we have a mismatch in types.
                    let (_, sourceIsString) = sourceValue.textIfAny
                    let (_, targetIsString) = targetValue.textIfAny
                    if sourceIsString || targetIsString {
                        if errorReporter != nil {
                            let knownStringValue = sourceValue.or(targetValue)
                            errorReporter!(.one_value_of_0_1_is_the_string_2_and_the_other_is_assumed_to_be_an_unknown_numeric_value, [.string(symbolToString(targetSymbol)), .string(symbolToString(targetProperty)), .string(valueToString(knownStringValue))])
                        }
                        enumRelation[key] = .failed
                        return false
                    }
                }
            }
        }
        enumRelation[key] = .succeeded
        return true
    }

    @discardableResult
    func checkTypeAssignableTo(_ source: Type, _ target: Type, _ errorNode: Node, _ headMessage: Message!) -> Bool {
        return checkTypeRelatedToEx(source, target, assignableRelation, errorNode, headMessage, nil)
    }

    @discardableResult
    func checkTypeAssignableToEx(_ source: Type, _ target: Type, _ errorNode: Node, _ headMessage: Message!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        return checkTypeRelatedToEx(source, target, assignableRelation, errorNode, headMessage, diagnosticOutput)
    }

    @discardableResult
    func checkTypeComparableTo(_ source: Type, _ target: Type, _ errorNode: Node, _ headMessage: Message!) -> Bool {
        return checkTypeRelatedToEx(source, target, comparableRelation, errorNode, headMessage, nil)
    }

    func checkTypeRelatedTo(_ source: Type, _ target: Type, _ relation: Relation!, _ errorNode: Node) -> Bool {
        return checkTypeRelatedToEx(source, target, relation, errorNode, nil, nil)
    }

    // Check that source is related to target according to the given relation. When errorNode is non-nil, errors are
    // reported to the checker's diagnostic collection or through diagnosticOutput when non-nil. Callers can assume that
    // this function only reports zero or one error to diagnosticOutput (unlike checkTypeRelatedToAndOptionallyElaborate).
    @discardableResult
    func checkTypeRelatedToEx(_ source: Type, _ target: Type, _ relation: Relation!, _ errorNode: Node, _ headMessage: Message!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        var errorNode = errorNode
        let r: Relater! = getRelater()
        r.relation = relation
        r.errorNode = errorNode
        r.relationCount = (16_000_000 - relation.size()) / 8
        let result = r.isRelatedToEx(source, target, .both, errorNode.exists, headMessage, .none)
        if r.overflow {
            // Record this relation as having failed such that we don't attempt the overflowing operation again.
            let (id, _) = getRelationKey(source, target, .none, relation === identityRelation, false)
            relation.set(id, .failed | .complexityOverflow)
            if errorNode.isNone {
                errorNode = currentNode
            }
            reportDiagnostic(newDiagnosticForNode(errorNode, .excessive_complexity_comparing_types_0_and_1, [.string(typeToString(source)), .string(typeToString(target))]), diagnosticOutput)
        } else if r.errorChain != nil {
            // Check if we should issue an extra diagnostic to produce a quickfix for a slightly incorrect import statement
            if headMessage != nil && errorNode.exists && result == .false && source.symbol.exists && exportTypeLinks.has(source.symbol) {
                let links = exportTypeLinks.get(source.symbol)
                if links.originatingImport.exists && !isImportCall(links.originatingImport) {
                    let helpfulRetry = checkTypeRelatedTo(getTypeOfSymbol(links.target), target, relation, .none)
                    if helpfulRetry {
                        // Likely an incorrect import. Issue a helpful diagnostic to produce a quickfix to change the import
                        r.relatedInfo.append(createDiagnosticForNode(links.originatingImport, .type_originates_at_this_import_A_namespace_style_import_cannot_be_called_or_constructed_and_will_cause_a_failure_at_runtime_Consider_using_a_default_import_or_import_require_here_instead))
                    }
                }
            }
            reportDiagnostic(createDiagnosticChainFromErrorChain(r.errorChain, r.errorNode, r.relatedInfo), diagnosticOutput)
        }
        putRelater(r)
        return result != .false
    }

    func reportDiagnostic(_ diagnostic: Diagnostic!, _ diagnosticOutput: Out<[Diagnostic]>!) {
        if diagnostic != nil {
            if diagnosticOutput != nil {
                diagnosticOutput.value.append(diagnostic)
            } else {
                addDiagnostic(diagnostic)
            }
        }
    }

    @discardableResult
    func checkTypeAssignableToAndOptionallyElaborate(_ source: Type, _ target: Type, _ errorNode: Node, _ expr: Node, _ headMessage: Message!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        return checkTypeRelatedToAndOptionallyElaborate(source, target, assignableRelation, errorNode, expr, headMessage, diagnosticOutput)
    }

    func checkTypeRelatedToAndOptionallyElaborate(_ source: Type, _ target: Type, _ relation: Relation!, _ errorNode: Node, _ expr: Node, _ headMessage: Message!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        if isTypeRelatedTo(source, target, relation) {
            return true
        }
        if errorNode.exists && !elaborateError(expr, source, target, relation, headMessage, diagnosticOutput) {
            return checkTypeRelatedToEx(source, target, relation, errorNode, headMessage, diagnosticOutput)
        }
        return false
    }

    func elaborateError(_ node: Node, _ source: Type, _ target: Type, _ relation: Relation!, _ headMessage: Message!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        if node.isNone || isOrHasGenericConditional(target) {
            return false
        }
        if compilerOptions.noCheck.isTrue {
            return false
        }
        if elaborateDidYouMeanToCallOrConstruct(node, source, target, relation, .construct, headMessage, diagnosticOutput) || elaborateDidYouMeanToCallOrConstruct(node, source, target, relation, .call, headMessage, diagnosticOutput) {
            return true
        }
        switch node.kind {
        case .asExpression:
            if !isConstAssertion(node) {
                break
            }
            fallthrough
        case .jsxExpression, .parenthesizedExpression:
            return elaborateError(node.expression, source, target, relation, headMessage, diagnosticOutput)
        case .binaryExpression:
            switch node.asBinaryExpression.operatorToken.kind {
            case .equalsToken, .commaToken:
                return elaborateError(node.asBinaryExpression.right, source, target, relation, headMessage, diagnosticOutput)
            default:
                break
            }
        case .objectLiteralExpression:
            return elaborateObjectLiteral(node, source, target, relation, diagnosticOutput)
        case .arrayLiteralExpression:
            return elaborateArrayLiteral(node, source, target, relation, diagnosticOutput)
        case .arrowFunction:
            return elaborateArrowFunction(node, source, target, relation, diagnosticOutput)
        case .jsxAttributes:
            return elaborateJsxComponents(node, source, target, relation, diagnosticOutput)
        default:
            break
        }
        return false
    }

    func isOrHasGenericConditional(_ t: Type) -> Bool {
        return t.flags.has(.conditional) || (t.flags.has(.intersection) && t.types.some(isOrHasGenericConditional))
    }

    func elaborateDidYouMeanToCallOrConstruct(_ node: Node, _ source: Type, _ target: Type, _ relation: Relation!, _ kind: SignatureKind, _ headMessage: Message!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        if getSignaturesOfType(source, kind).some({ (s: Signature) -> Bool in
            let returnType = getReturnTypeOfSignature(s)
            return !returnType.flags.has(.any | .never) && checkTypeRelatedTo(returnType, target, relation, .none)
        }) {
            let diags = Out<[Diagnostic]>(.none)
            if !checkTypeRelatedToEx(source, target, relation, node, headMessage, diags) {
                let diagnostic: Diagnostic! = diags.value[0]
                let message: Message! = kind == .construct ? .did_you_mean_to_use_new_with_this_expression : .did_you_mean_to_call_this_expression
                reportDiagnostic(diagnostic.addRelatedInfo(createDiagnosticForNode(node, message)), diagnosticOutput)
                return true
            }
        }
        return false
    }

    func elaborateObjectLiteral(_ node: Node, _ source: Type, _ target: Type, _ relation: Relation!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        if target.flags.has(.primitive | .never) {
            return false
        }
        var reportedError = false
        for prop in node.properties.nodes {
            if prop.kind == .spreadAssignment {
                continue
            }
            let nameType = getLiteralTypeFromProperty(getSymbolOfDeclaration(prop), .stringOrNumberLiteralOrUnique, false)
            if nameType.isNone || nameType.flags.has(.never) {
                continue
            }
            switch prop.kind {
            case .setAccessor, .getAccessor, .methodDeclaration, .shorthandPropertyAssignment:
                reportedError = elaborateElement(source, target, relation, prop.name, .none, nameType, nil, nil, diagnosticOutput) || reportedError
            case .propertyAssignment:
                let message: Message! = isComputedNonLiteralName(prop.name) ? .type_of_computed_property_s_value_is_0_which_is_not_assignable_to_type_1 : nil
                reportedError = elaborateElement(source, target, relation, prop.name, prop.initializer, nameType, message, nil, diagnosticOutput) || reportedError
            default:
                break
            }
        }
        return reportedError
    }

    func elaborateArrayLiteral(_ node: Node, _ source: Type, _ target: Type, _ relation: Relation!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        var source = source
        if target.flags.has(.primitive | .never) {
            return false
        }
        if !isTupleLikeType(source) {
            pushContextualType(node, target, false)
            source = checkArrayLiteral(node, .contextual | .forceTuple)
            popContextualType()
            if !isTupleLikeType(source) {
                return false
            }
        }
        var reportedError = false
        for (i, element) in node.elements.nodes.enumerated() {
            if element.kind == .omittedExpression || isTupleLikeType(target) && getPropertyOfType(target, Text(number: Double(i))).isNone {
                continue
            }
            let nameType = getNumberLiteralType(Double(i))
            let checkNode = getEffectiveCheckNode(element)
            reportedError = elaborateElement(source, target, relation, checkNode, checkNode, nameType, nil, nil, diagnosticOutput) || reportedError
        }
        return reportedError
    }

    func elaborateElement(_ source: Type, _ target: Type, _ relation: Relation!, _ prop: Node, _ next: Node, _ nameType: Type, _ errorMessage: Message!, _ diagnosticFactory: ((Node) -> Diagnostic?)?, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        var targetPropType = getBestMatchIndexedAccessTypeOrUndefined(source, target, nameType)
        if targetPropType.isNone || targetPropType.flags.has(.indexedAccess) {
            // Don't elaborate on indexes on generic variables
            return false
        }
        var sourcePropType = getIndexedAccessTypeOrUndefined(source, nameType, .none, .none, .none)
        if sourcePropType.isNone || checkTypeRelatedTo(sourcePropType, targetPropType, relation, .none) {
            // Don't elaborate on indexes on generic variables or when types match
            return false
        }
        if next.exists && elaborateError(next, sourcePropType, targetPropType, relation, nil, diagnosticOutput) {
            return true
        }
        // Issue error on the prop itself, since the prop couldn't elaborate the error
        let diags = Out<[Diagnostic]>(.none)
        // Use the expression type, if available
        var specificSource = sourcePropType
        if next.exists {
            specificSource = checkExpressionForMutableLocationWithContextualType(next, sourcePropType)
        }
        if diagnosticFactory != nil {
            // Use the custom diagnostic factory if provided (e.g., for JSX text children with dynamic error messages)
            diags.value.append(diagnosticFactory!(prop))
        } else if exactOptionalPropertyTypes && isExactOptionalPropertyMismatch(specificSource, targetPropType) {
            diags.value.append(createDiagnosticForNode(prop, .type_0_is_not_assignable_to_type_1_with_exactOptionalPropertyTypes_Colon_true_Consider_adding_undefined_to_the_type_of_the_target, [.string(typeToString(specificSource)), .string(typeToString(targetPropType))]))
        } else {
            let propName = getPropertyNameFromIndex(nameType, .none)
            let targetIsOptional = getPropertyOfType(target, propName).or(unknownSymbol).flags.has(.optional)
            let sourceIsOptional = getPropertyOfType(source, propName).or(unknownSymbol).flags.has(.optional)
            targetPropType = removeMissingType(targetPropType, targetIsOptional)
            sourcePropType = removeMissingType(sourcePropType, targetIsOptional && sourceIsOptional)
            let result = checkTypeRelatedToEx(specificSource, targetPropType, relation, prop, errorMessage, diags)
            if result && specificSource != sourcePropType {
                // If for whatever reason the expression type doesn't yield an error, make sure we still issue an error on the sourcePropType
                checkTypeRelatedToEx(sourcePropType, targetPropType, relation, prop, errorMessage, diags)
            }
        }
        if diags.value.isEmpty {
            return false
        }
        let diagnostic: Diagnostic! = diags.value[0]
        var propertyName: Text = .none
        var targetProp: Symbol = .none
        if isTypeUsableAsPropertyName(nameType) {
            propertyName = getPropertyNameFromType(nameType)
            targetProp = getPropertyOfType(target, propertyName)
        }
        var issuedElaboration = false
        if targetProp.isNone {
            let indexInfo = getApplicableIndexInfo(target, nameType)
            if indexInfo.exists && indexInfo.declaration.exists && !program.isSourceFileDefaultLibrary(indexInfo.declaration.sourceFile.fileName) {
                issuedElaboration = true
                diagnostic.addRelatedInfo(createDiagnosticForNode(indexInfo.declaration, .the_expected_type_comes_from_this_index_signature))
            }
        }
        if !issuedElaboration && (targetProp.exists && !targetProp.declarationList.isEmpty || target.symbol.exists && !target.symbol.declarationList.isEmpty) {
            var targetNode: Node = .none
            if targetProp.exists && !targetProp.declarationList.isEmpty {
                targetNode = targetProp.declarationList[0]
            } else {
                targetNode = target.symbol.declarationList[0]
            }
            if propertyName.isEmpty || nameType.flags.has(.uniqueESSymbol) {
                propertyName = typeToString(nameType)
            }
            if !program.isSourceFileDefaultLibrary(targetNode.sourceFile.fileName) {
                diagnostic.addRelatedInfo(createDiagnosticForNode(targetNode, .the_expected_type_comes_from_property_0_which_is_declared_here_on_type_1, [.string(propertyName), .string(typeToString(target))]))
            }
        }
        reportDiagnostic(diagnostic, diagnosticOutput)
        return true
    }

    func getBestMatchIndexedAccessTypeOrUndefined(_ source: Type, _ target: Type, _ nameType: Type) -> Type {
        let idx = getIndexedAccessTypeOrUndefined(target, nameType, .none, .none, .none)
        if idx.exists {
            return idx
        }
        if target.flags.has(.union) {
            let best = getBestMatchingType(source, target, compareTypesAssignableSimple)
            if best.exists {
                return getIndexedAccessTypeOrUndefined(best, nameType, .none, .none, .none)
            }
        }
        return .none
    }

    func checkExpressionForMutableLocationWithContextualType(_ next: Node, _ sourcePropType: Type) -> Type {
        pushContextualType(next, sourcePropType, false)
        let result = checkExpressionForMutableLocation(next, .contextual)
        popContextualType()
        return result
    }

    func elaborateArrowFunction(_ node: Node, _ source: Type, _ target: Type, _ relation: Relation!, _ diagnosticOutput: Out<[Diagnostic]>!) -> Bool {
        // Don't elaborate blocks or functions with annotated parameter types
        if node.body.kind == .block || node.parameters.nodes.some(hasType) {
            return false
        }
        let sourceSig = getSingleCallSignature(source)
        if sourceSig.isNone {
            return false
        }
        let targetSignatures = getSignaturesOfType(target, .call)
        if targetSignatures.isEmpty {
            return false
        }
        let returnExpression = node.body
        let sourceReturn = getReturnTypeOfSignature(sourceSig)
        let targetReturn = getUnionType(targetSignatures.mapped(getReturnTypeOfSignature))
        if checkTypeRelatedTo(sourceReturn, targetReturn, relation, .none) {
            return false
        }
        if returnExpression.exists && elaborateError(returnExpression, sourceReturn, targetReturn, relation, nil, diagnosticOutput) {
            return true
        }
        let diags = Out<[Diagnostic]>(.none)
        checkTypeRelatedToEx(sourceReturn, targetReturn, relation, returnExpression, nil, diags)
        if !diags.value.isEmpty {
            let diagnostic: Diagnostic! = diags.value[0]
            if target.symbol.exists && !target.symbol.declarationList.isEmpty {
                diagnostic.addRelatedInfo(createDiagnosticForNode(target.symbol.declarationList[0], .the_expected_type_comes_from_the_return_type_of_this_signature))
            }
            if !getFunctionFlags(node).has(.async) && getTypeOfPropertyOfType(sourceReturn, Text("then")).isNone && checkTypeRelatedTo(createPromiseType(sourceReturn), targetReturn, relation, .none) {
                diagnostic.addRelatedInfo(createDiagnosticForNode(node, .did_you_mean_to_mark_this_function_as_async))
            }
            reportDiagnostic(diagnostic, diagnosticOutput)
            return true
        }
        return false
    }

    // A type is 'weak' if it is an object type with at least one optional property
    // and no required properties, call/construct signatures or index signatures
    func isWeakType(_ t: Type) -> Bool {
        if t.flags.has(.object) {
            let resolved = resolveStructuredTypeMembers(t)
            return resolved.signatures.isEmpty && resolved.indexInfos.isEmpty && getPropertyCountOfType(t) != 0 && getLayoutPropertiesOfType(t).every({ p in p.flags.has(.optional) })
        }
        if t.flags.has(.substitution) {
            return isWeakType(t.baseType)
        }
        if t.flags.has(.intersection) {
            return t.types.every(isWeakType)
        }
        return false
    }

    func hasCommonProperties(_ source: Type, _ target: Type, _ isComparingJsxAttributes: Bool) -> Bool {
        for prop in getPropertiesOfType(source) {
            if isKnownProperty(target, prop.name, isComparingJsxAttributes) {
                return true
            }
        }
        return false
    }

    /**
     * Check if a property with the given name is known anywhere in the given type. In an object type, a property
     * is considered known if
     * 1. the object type is empty and the check is for assignability, or
     * 2. if the object type has index signatures, or
     * 3. if the property is actually declared in the object type
     *    (this means that 'toString', for example, is not usually a known property).
     * 4. In a union or intersection type,
     *    a property is considered known if it is known in any constituent type.
     * @param targetType a type to search a given name in
     * @param name a property name to search
     * @param isComparingJsxAttributes a boolean flag indicating whether we are searching in JsxAttributesType
     */
    func isKnownProperty(_ targetType: Type, _ name: Text, _ isComparingJsxAttributes: Bool) -> Bool {
        if targetType.flags.has(.object) {
            // For backwards compatibility a symbol-named property is satisfied by a string index signature. This
            // is incorrect and inconsistent with element access expressions, where it is an error, so eventually
            // we should remove this exception.
            if getPropertyOfObjectType(targetType, name).exists || getApplicableIndexInfoForName(targetType, name).exists || isLateBoundName(name) && getIndexInfoOfType(targetType, stringType).exists || isComparingJsxAttributes && isHyphenatedJsxName(name) {
                // For JSXAttributes, if the attribute has a hyphenated name, consider that the attribute to be known.
                return true
            }
        }
        if targetType.flags.has(.substitution) {
            return isKnownProperty(targetType.baseType, name, isComparingJsxAttributes)
        }
        if targetType.flags.has(.unionOrIntersection) && isExcessPropertyCheckTarget(targetType) {
            for t in targetType.types {
                if isKnownProperty(t, name, isComparingJsxAttributes) {
                    return true
                }
            }
        }
        return false
    }

    // Return true if the given type is deeply nested. We consider this to be the case when the given stack contains
    // maxDepth or more occurrences of types with the same recursion identity as the given type. The recursion identity
    // provides a shared identity for type instantiations that repeat in some (possibly infinite) pattern. For example,
    // in `type Deep<T> = { next: Deep<Deep<T>> }`, repeatedly referencing the `next` property leads to an infinite
    // sequence of ever deeper instantiations with the same recursion identity (in this case the symbol associated with
    // the object type literal).
    // A homomorphic mapped type is considered deeply nested if its target type is deeply nested, and an intersection is
    // considered deeply nested if any constituent of the intersection is deeply nested.
    // It is possible, though highly unlikely, for the deeply nested check to be true in a situation where a chain of
    // instantiations is not infinitely expanding. Effectively, we will generate a false positive when two types are
    // structurally equal to at least maxDepth levels, but unequal at some level beyond that.
    func isDeeplyNestedType(_ t: Type, _ stack: Slice<Type>, _ maxDepth: Int) -> Bool {
        if stack.count >= maxDepth {
            let target = getRecursionIdentityTarget(t)
            if target.flags.has(.intersection) {
                for t in target.types {
                    if isDeeplyNestedType(t, stack, maxDepth) {
                        return true
                    }
                }
            } else {
                let identity = getRecursionIdentityFromTarget(target)
                var count = 0
                var lastTypeId = 0
                for t in stack {
                    if hasMatchingRecursionIdentity(t, identity) {
                        // We only count occurrences with a higher type id than the previous occurrence, since higher
                        // type ids are an indicator of newer instantiations caused by recursion.
                        if t.id >= lastTypeId {
                            count += 1
                            if count >= maxDepth {
                                return true
                            }
                        }
                        lastTypeId = t.id
                    }
                }
            }
        }
        return false
    }

    func getBestMatchingType(_ source: Type, _ target: Type, _ isRelatedTo: (Type, Type) -> Ternary) -> Type {
        if case let t = findMatchingDiscriminantType(source, target, isRelatedTo), t.exists {
            return t
        }
        if case let t = findMatchingTypeReferenceOrTypeAliasReference(source, target), t.exists {
            return t
        }
        if case let t = findBestTypeForObjectLiteral(source, target), t.exists {
            return t
        }
        if case let t = findBestTypeForInvokable(source, target, .call), t.exists {
            return t
        }
        if case let t = findBestTypeForInvokable(source, target, .construct), t.exists {
            return t
        }
        return findMostOverlappyType(source, target)
    }

    func findMatchingTypeReferenceOrTypeAliasReference(_ source: Type, _ unionTarget: Type) -> Type {
        let sourceObjectFlags = source.objectFlags
        if sourceObjectFlags.has(.reference | .anonymous) && unionTarget.flags.has(.union) {
            for target in unionTarget.types {
                if target.flags.has(.object) {
                    let overlapObjFlags = sourceObjectFlags & target.objectFlags
                    if overlapObjFlags.has(.reference) && source.target == target.target {
                        return target
                    }
                    if overlapObjFlags.has(.anonymous) && source.alias.exists && target.alias.exists && source.alias.symbol == target.alias.symbol {
                        return target
                    }
                }
            }
        }
        return .none
    }

    func findBestTypeForInvokable(_ source: Type, _ unionTarget: Type, _ kind: SignatureKind) -> Type {
        if !getSignaturesOfType(source, kind).isEmpty {
            return unionTarget.types.find({ t in !getSignaturesOfType(t, kind).isEmpty })
        }
        return .none
    }

    func findMostOverlappyType(_ source: Type, _ unionTarget: Type) -> Type {
        var bestMatch: Type = .none
        if !source.flags.has(.primitive | .instantiablePrimitive) {
            var matchingCount = 0
            for target in unionTarget.types {
                if !target.flags.has(.primitive | .instantiablePrimitive) {
                    let overlap = getIntersectionType(.of(getIndexType(source), getIndexType(target)))
                    if overlap.flags.has(.index) {
                        // perfect overlap of keys
                        return target
                    } else if isUnitType(overlap) || overlap.flags.has(.union) {
                        // We only want to account for literal types otherwise.
                        // If we have a union of index types, it seems likely that we
                        // needed to elaborate between two generic mapped types anyway.
                        var length = 1
                        if overlap.flags.has(.union) {
                            length = overlap.types.countWhere(isUnitType)
                        }
                        if length >= matchingCount {
                            bestMatch = target
                            matchingCount = length
                        }
                    }
                }
            }
        }
        return bestMatch
    }

    func findBestTypeForObjectLiteral(_ source: Type, _ unionTarget: Type) -> Type {
        if source.objectFlags.has(.objectLiteral) && someType(unionTarget, isArrayLikeType) {
            return unionTarget.types.find({ t in !isArrayLikeType(t) })
        }
        return .none
    }

    func shouldReportUnmatchedPropertyError(_ source: Type, _ target: Type) -> Bool {
        let typeCallSignatures = getSignaturesOfStructuredType(source, .call)
        let typeConstructSignatures = getSignaturesOfStructuredType(source, .construct)
        let typeProperties = getPropertiesOfObjectType(source)
        if (!typeCallSignatures.isEmpty || !typeConstructSignatures.isEmpty) && typeProperties.isEmpty {
            if (!getSignaturesOfType(target, .call).isEmpty && !typeCallSignatures.isEmpty) || !getSignaturesOfType(target, .construct).isEmpty && !typeConstructSignatures.isEmpty {
                // target has similar signature kinds to source, still focus on the unmatched property
                return true
            }
            return false
        }
        return true
    }

    func getUnmatchedProperty(_ source: Type, _ target: Type, _ requireOptionalProperties: Bool, _ matchDiscriminantProperties: Bool) -> Symbol {
        return getUnmatchedPropertiesWorker(source, target, requireOptionalProperties, matchDiscriminantProperties, nil)
    }

    func getUnmatchedProperties(_ source: Type, _ target: Type, _ requireOptionalProperties: Bool, _ matchDiscriminantProperties: Bool) -> Slice<Symbol> {
        let props = Out<Slice<Symbol>>(.none)
        getUnmatchedPropertiesWorker(source, target, requireOptionalProperties, matchDiscriminantProperties, props)
        return props.value
    }

    @discardableResult
    func getUnmatchedPropertiesWorker(_ source: Type, _ target: Type, _ requireOptionalProperties: Bool, _ matchDiscriminantProperties: Bool, _ propsOut: Out<Slice<Symbol>>!) -> Symbol {
        for var targetProp in getLayoutPropertiesOfType(target) {
            // TODO: remove this when we support static private identifier fields and find other solutions to get privateNamesAndStaticFields test to pass
            if isStaticPrivateIdentifierProperty(targetProp) {
                continue
            }
            if requireOptionalProperties || !targetProp.flags.has(.optional) && !targetProp.checkFlags.has(.partial) {
                let sourceProp = getPropertyOfType(source, targetProp.name)
                if sourceProp.isNone || matchDiscriminantProperties {
                    targetProp = getPropertyOfType(target, targetProp.name)
                }
                if sourceProp.isNone {
                    if propsOut == nil {
                        return targetProp
                    }
                    propsOut.value.append(targetProp)
                } else if matchDiscriminantProperties {
                    let targetType = getTypeOfSymbol(targetProp)
                    if targetType.flags.has(.unit) {
                        let sourceType = getTypeOfSymbol(sourceProp)
                        if !(sourceType.flags.has(.any) || getRegularTypeOfLiteralType(sourceType) == getRegularTypeOfLiteralType(targetType)) {
                            if propsOut == nil {
                                return targetProp
                            }
                            propsOut.value.append(targetProp)
                        }
                    }
                }
            }
        }
        return .none
    }

    // Keep this up-to-date with the same logic within `getApparentTypeOfContextualType`, since they should behave similarly
    func findMatchingDiscriminantType(_ source: Type, _ target: Type, _ isRelatedTo: @escaping (Type, Type) -> Ternary) -> Type {
        if target.flags.has(.union) && source.flags.has(.intersection | .object) {
            if case let match = getMatchingUnionConstituentForType(target, source), match.exists {
                return match
            }
            if case let discriminantProperties = findDiscriminantProperties(getPropertiesOfType(source), target), !discriminantProperties.isEmpty {
                let discriminator: TypeDiscriminator! = TypeDiscriminator(c: self, props: discriminantProperties, isRelatedTo: isRelatedTo)
                if case let discriminated = discriminateTypeByDiscriminableItems(target, discriminator), discriminated != target {
                    return discriminated
                }
            }
        }
        return .none
    }

    func findDiscriminantProperties(_ sourceProperties: Slice<Symbol>, _ target: Type) -> Slice<Symbol> {
        var result: Slice<Symbol> = .none
        for sourceProperty in sourceProperties {
            if isDiscriminantProperty(target, sourceProperty.name) {
                result.append(sourceProperty)
            }
        }
        return result
    }

    func isDiscriminantProperty(_ t: Type, _ name: Text) -> Bool {
        if t.exists && t.flags.has(.union) {
            let prop = getUnionOrIntersectionProperty(t, name, false)
            if prop.exists && prop.checkFlags.has(.syntheticProperty) {
                if !prop.checkFlags.has(.isDiscriminantComputed) {
                    prop.checkFlags = prop.checkFlags | .isDiscriminantComputed
                    if prop.checkFlags & .nonUniformAndLiteral == .nonUniformAndLiteral && !isGenericType(getTypeOfSymbol(prop)) {
                        prop.checkFlags = prop.checkFlags | .isDiscriminant
                    }
                }
                return prop.checkFlags.has(.isDiscriminant)
            }
        }
        return false
    }

    func getMatchingUnionConstituentForType(_ unionType: Type, _ t: Type) -> Type {
        let keyPropertyName = getKeyPropertyName(unionType)
        if keyPropertyName.isEmpty {
            return .none
        }
        let propType = getTypeOfPropertyOfType(t, keyPropertyName)
        if propType.isNone {
            return .none
        }
        return getConstituentTypeForKeyType(unionType, propType)
    }

    // Return the name of a discriminant property for which it was possible and feasible to construct a map of
    // constituent types keyed by the literal types of the property by that name in each constituent type. Return
    // an empty string if no such discriminant property exists.
    func getKeyPropertyName(_ t: Type) -> Text {
        let u = t
        if u.keyPropertyName.isEmpty {
            (u.keyPropertyName, u.constituentMap) = computeKeyPropertyNameAndMap(t)
        }
        if u.keyPropertyName == SymbolName.missing {
            return Text.none
        }
        return u.keyPropertyName
    }

    // Given a union type for which getKeyPropertyName returned a non-empty string, return the constituent
    // that corresponds to the given key type for that property name.
    func getConstituentTypeForKeyType(_ t: Type, _ keyType: Type) -> Type {
        let result = t.constituentMap[getRegularTypeOfLiteralType(keyType)]
        if result != unknownType {
            return result
        }
        return .none
    }

    func computeKeyPropertyNameAndMap(_ t: Type) -> (Text, Map<Type, Type>) {
        let types = t.types
        if types.count < 10 || t.objectFlags.has(.primitiveUnion) || types.countWhere(isObjectOrInstantiableNonPrimitive) < 10 {
            return (SymbolName.missing, .none)
        }
        let keyPropertyName = getKeyPropertyCandidateName(types)
        if keyPropertyName.isEmpty {
            return (SymbolName.missing, .none)
        }
        let mapByKeyProperty = mapTypesByKeyProperty(types, keyPropertyName)
        if mapByKeyProperty.isNone {
            return (SymbolName.missing, .none)
        }
        return (keyPropertyName, mapByKeyProperty)
    }

    func getKeyPropertyCandidateName(_ types: Slice<Type>) -> Text {
        for t in types {
            if t.flags.has(.object | .instantiableNonPrimitive) {
                for p in getPropertiesOfType(t) {
                    if isUnitType(getTypeOfSymbol(p)) {
                        return p.name
                    }
                }
            }
        }
        return Text.none
    }

    // Given a set of constituent types and a property name, create and return a map keyed by the literal
    // types of the property by that name in each constituent type. No map is returned if some key property
    // has a non-literal type or if less than 10 or less than 50% of the constituents have a unique key.
    // Entries with duplicate keys have unknownType as the value.
    func mapTypesByKeyProperty(_ types: Slice<Type>, _ keyPropertyName: Text) -> Map<Type, Type> {
        let typesByKey = Map<Type, Type>.make()
        var count = 0
        for t in types {
            if t.flags.has(.object | .intersection | .instantiableNonPrimitive) {
                let discriminant = getTypeOfPropertyOfType(t, keyPropertyName)
                if discriminant.isNone || !isLiteralType(discriminant) {
                    return .none
                }
                var duplicate = false
                for d in discriminant.distributed {
                    let key = getRegularTypeOfLiteralType(d)
                    let existing = typesByKey[key]
                    if existing.isNone {
                        typesByKey[key] = t
                    } else if existing != unknownType {
                        typesByKey[key] = unknownType
                        duplicate = true
                    }
                }
                if !duplicate {
                    count += 1
                }
            }
        }
        if count >= 10 && count * 2 >= types.count {
            return typesByKey
        }
        return .none
    }

    func discriminateTypeByDiscriminableItems(_ target: Type, _ discriminator: Discriminator!) -> Type {
        let types = target.types
        let include = Slice<Ternary>(zeros: types.count)
        for (i, t) in types.enumerated() {
            if !t.flags.has(.primitive) && !getReducedType(t).flags.has(.never) {
                include[i] = .true
            }
        }
        for n in 0..<discriminator.len() {
            // If the remaining target types include at least one with a matching discriminant, eliminate those that
            // have non-matching discriminants. This ensures that we ignore erroneous discriminators and gradually
            // refine the target set without eliminating every constituent (which would lead to `never`).
            var matched = false
            for i in 0..<types.count {
                if include[i] != .false {
                    let targetType = getTypeOfPropertyOrIndexSignatureOfType(types[i], discriminator.name(n))
                    if targetType.exists {
                        if discriminator.matches(n, targetType) {
                            matched = true
                        } else {
                            include[i] = .maybe
                        }
                    }
                }
            }
            // Turn each Ternary.Maybe into Ternary.False if there was a match. Otherwise, revert to Ternary.True.
            for i in 0..<types.count {
                if include[i] == .maybe {
                    if matched {
                        include[i] = .false
                    } else {
                        include[i] = .true
                    }
                }
            }
        }
        if include.contains(Ternary.false) {
            var filteredTypes: Slice<Type> = .none
            for (i, t) in types.enumerated() {
                if include[i] == .true {
                    filteredTypes.append(t)
                }
            }
            let filtered = getUnionTypeEx(filteredTypes, .none, .none, .none)
            if !filtered.flags.has(.never) {
                return filtered
            }
        }
        return target
    }

    func filterPrimitivesIfContainsNonPrimitive(_ unionType: Type) -> Type {
        if maybeTypeOfKind(unionType, .nonPrimitive) {
            let result = filterType(unionType, isNonPrimitiveType)
            if !result.flags.has(.never) {
                return result
            }
        }
        return unionType
    }

    func getTypeNamesForErrorDisplay(_ left: Type, _ right: Type) -> (Text, Text) {
        var leftStr: Text = .none
        if symbolValueDeclarationIsContextSensitive(left.symbol) {
            leftStr = typeToString(left, left.symbol.valueDeclaration)
        } else {
            leftStr = typeToString(left)
        }
        var rightStr: Text = .none
        if symbolValueDeclarationIsContextSensitive(right.symbol) {
            rightStr = typeToString(right, right.symbol.valueDeclaration)
        } else {
            rightStr = typeToString(right)
        }
        if leftStr == rightStr {
            leftStr = getTypeNameForErrorDisplay(left)
            rightStr = getTypeNameForErrorDisplay(right)
        }
        return (leftStr, rightStr)
    }

    func getTypeNameForErrorDisplay(_ t: Type) -> Text {
        return typeToStringEx(t, .none, .useFullyQualifiedType, .none)
    }

    func symbolValueDeclarationIsContextSensitive(_ symbol: Symbol) -> Bool {
        return symbol.exists && symbol.valueDeclaration.exists && isExpression(symbol.valueDeclaration) && !isContextSensitive(symbol.valueDeclaration)
    }

    func typeCouldHaveTopLevelSingletonTypes(_ t: Type) -> Bool {
        // Okay, yes, 'boolean' is a union of 'true | false', but that's not useful
        // in error reporting scenarios. If you need to use this function but that detail matters,
        // feel free to add a flag.
        if t.flags.has(.boolean) {
            return false
        }
        if t.flags.has(.unionOrIntersection) {
            return t.types.some(typeCouldHaveTopLevelSingletonTypes)
        }
        if t.flags.has(.instantiable) {
            let constraint = getConstraintOfType(t)
            if constraint.exists && constraint != t {
                return typeCouldHaveTopLevelSingletonTypes(constraint)
            }
        }
        return isUnitType(t) || t.flags.has(.templateLiteral) || t.flags.has(.stringMapping)
    }

    func getVariances(_ t: Type) -> Slice<VarianceFlags> {
        // Arrays and tuples are known to be covariant, no need to spend time computing this.
        if t == globalArrayType || t == globalReadonlyArrayType || t.objectFlags.has(.tuple) {
            return arrayVariances
        }
        return getVariancesWorker(t.symbol, t.typeParameters)
    }

    func getAliasVariances(_ symbol: Symbol) -> Slice<VarianceFlags> {
        return getVariancesWorker(symbol, typeAliasLinks.get(symbol).typeParameters)
    }

    // Return an array containing the variance of each type parameter. The variance is effectively
    // a digest of the type comparisons that occur for each type argument when instantiations of the
    // generic type are structurally compared. We infer the variance information by comparing
    // instantiations of the generic type for type arguments with known relations. The function
    // returns an empty slice when invoked recursively for the given generic type.
    @discardableResult
    func getVariancesWorker(_ symbol: Symbol, _ typeParameters: Slice<Type>) -> Slice<VarianceFlags> {
        let links = varianceLinks.get(symbol)
        if links.variances.isNone {
            var traceArgs: Table<Text, LiteralValue> = .none
            let stackIndex = getVarianceStackIndex(symbol)
            if stackIndex < 0 {
                let saveResolutionStart = resolutionStart
                if varianceStack.isEmpty {
                    resolutionStart = typeResolutions.count
                }
                varianceStack.append(VarianceStackEntry(symbol: symbol, typeParameters: typeParameters))
                let variances = Slice<VarianceFlags>(zeros: typeParameters.count)
                for (i, tp) in typeParameters.enumerated() {
                    let modifiers = getTypeParameterModifiers(tp)
                    var variance: VarianceFlags = .none
                    if modifiers.has(.out) {
                        if modifiers.has(.in) {
                            variance = .invariant
                        } else {
                            variance = .covariant
                        }
                    } else if modifiers.has(.in) {
                        variance = .contravariant
                    } else {
                        let saveReliabilityFlags = reliabilityFlags
                        reliabilityFlags = .none
                        // We first compare instantiations where the type parameter is replaced with
                        // marker types that have a known subtype relationship. From this we can infer
                        // invariance, covariance, contravariance or bivariance.
                        let typeWithSuper = createMarkerType(symbol, tp, markerSuperType)
                        let typeWithSub = createMarkerType(symbol, tp, markerSubType)
                        variance = (isTypeAssignableTo(typeWithSub, typeWithSuper) ? .covariant : .none) | (isTypeAssignableTo(typeWithSuper, typeWithSub) ? .contravariant : .none)
                        // If the instantiations appear to be related bivariantly it may be because the
                        // type parameter is independent (i.e. it isn't witnessed anywhere in the generic
                        // type). To determine this we compare instantiations where the type parameter is
                        // replaced with marker types that are known to be unrelated.
                        if variance == .bivariant && isTypeAssignableTo(createMarkerType(symbol, tp, markerOtherType), typeWithSuper) {
                            variance = .independent
                        }
                        if reliabilityFlags.has(.reportsUnmeasurable) {
                            variance |= .unmeasurable
                        }
                        if reliabilityFlags.has(.reportsUnreliable) {
                            variance |= .unreliable
                        }
                        reliabilityFlags = saveReliabilityFlags
                    }
                    // If variance computation was restarted due to a circularity we may have already
                    // computed variances for this generic type. If so, we exit early.
                    if !links.variances.isEmpty {
                        break
                    }
                    variances[i] = variance
                }
                // Store the results unless a restarted computation has already stored them.
                if links.variances.isEmpty {
                    links.variances = variances
                }
                varianceStack = varianceStack.prefix(varianceStack.count - 1)
                if varianceStack.isEmpty {
                    resolutionStart = saveResolutionStart
                }
            } else {
                // We've detected a circularity. Since we may compute different variances depending on where
                // we enter a circularity, we find the generic type with the "smallest" symbol in the circular
                // region of the variance stack and restart the computation from there if necessary. This
                // ensures stable results for circular generic types.
                var minIndex = stackIndex
                var i = stackIndex + 1
                while i < varianceStack.count {
                    if compareSymbols(varianceStack[i].symbol, varianceStack[minIndex].symbol) < 0 {
                        minIndex = i
                    }
                    i += 1
                }
                if minIndex > stackIndex {
                    let saveVarianceStack = varianceStack
                    varianceStack = .none
                    getVariancesWorker(saveVarianceStack[minIndex].symbol, saveVarianceStack[minIndex].typeParameters)
                    varianceStack = saveVarianceStack
                }
                // Store an empty slice to mark that we can't compute variances for this type. We treat type
                // parameters as co-variant in this case.
                if links.variances.isEmpty {
                    links.variances = Slice<VarianceFlags>.empty
                }
            }
        }
        return links.variances
    }

    func getVarianceStackIndex(_ symbol: Symbol) -> Int {
        for (i, entry) in varianceStack.enumerated() {
            if entry.symbol == symbol {
                return i
            }
        }
        return -1
    }

    func createMarkerType(_ symbol: Symbol, _ source: Type, _ target: Type) -> Type {
        let mapper = newSimpleTypeMapper(source, target)
        let t = getDeclaredTypeOfSymbol(symbol)
        if isErrorType(t) {
            return t
        }
        var result: Type = .none
        if symbol.flags.has(.typeAlias) {
            result = getTypeAliasInstantiation(symbol, instantiateTypes(typeAliasLinks.get(symbol).typeParameters, mapper), .none)
        } else {
            result = createTypeReference(t, instantiateTypes(t.typeParameters, mapper))
        }
        markerTypes.insert(result)
        return result
    }

    func isMarkerType(_ t: Type) -> Bool {
        return markerTypes.contains(t)
    }

    func getTypeParameterModifiers(_ tp: Type) -> ModifierFlags {
        var flags: ModifierFlags = .none
        if tp.symbol.exists {
            for d in tp.symbol.declarationList {
                flags |= d.modifierFlags
            }
        }
        return flags & (.in | .out | .const)
    }

    // Return true if the given type reference has a 'void' type argument for a covariant type parameter.
    // See comment at call in recursiveTypeRelatedTo for when this case matters.
    func hasCovariantVoidArgument(_ typeArguments: Slice<Type>, _ variances: Slice<VarianceFlags>) -> Bool {
        for (i, v) in variances.enumerated() {
            if v & .varianceMask == .covariant && typeArguments[i].flags.has(.void) {
                return true
            }
        }
        return false
    }

    func isSignatureAssignableTo(_ source: Signature, _ target: Signature, _ ignoreReturnTypes: Bool) -> Bool {
        return compareSignaturesRelated(source, target, ignoreReturnTypes ? .ignoreReturnTypes : .none, false, nil, compareTypesAssignable, .none) != .false
    }

    func compareSignaturesRelated(_ source: Signature, _ target: Signature, _ checkMode: SignatureCheckMode, _ reportErrors: Bool, _ errorReporter: ((Message?, [LiteralValue]) -> Void)?, _ compareTypes: (Type, Type, Bool) -> Ternary, _ reportUnreliableMarkers: Mapper) -> Ternary {
        var source = source
        var target = target
        if source == target {
            return .true
        }
        if !(checkMode.has(.strictTopSignature) && isTopSignature(source)) && isTopSignature(target) {
            return .true
        }
        if checkMode.has(.strictTopSignature) && isTopSignature(source) && !isTopSignature(target) {
            return .false
        }
        let targetCount = getParameterCount(target)
        var sourceHasMoreParameters: Bool = false
        if !hasEffectiveRestParameter(target) {
            if checkMode.has(.strictArity) {
                sourceHasMoreParameters = hasEffectiveRestParameter(source) || getParameterCount(source) > targetCount
            } else {
                sourceHasMoreParameters = getMinArgumentCount(source) > targetCount
            }
        }
        if sourceHasMoreParameters {
            if reportErrors && (!checkMode.has(.strictArity)) {
                // the second condition should be redundant, because there is no error reporting when comparing signatures by strict arity
                // since it is only done for subtype reduction
                errorReporter!(.target_signature_provides_too_few_arguments_Expected_0_or_more_but_got_1, [.number(getMinArgumentCount(source)), .number(targetCount)])
            }
            return .false
        }
        if !source.typeParameters.isEmpty && !same(source.typeParameters, target.typeParameters) {
            target = getCanonicalSignature(target)
            source = instantiateSignatureInContextOf(source, target, .none, compareTypes)
        }
        let sourceCount = getParameterCount(source)
        let sourceRestType = getNonArrayRestType(source)
        let targetRestType = getNonArrayRestType(target)
        if sourceRestType.exists || targetRestType.exists {
            instantiateType(sourceRestType.exists ? sourceRestType : targetRestType, reportUnreliableMarkers)
        }
        var kind = Kind.unknown
        if target.declaration.exists {
            kind = target.declaration.kind
        }
        let strictVariance = !checkMode.has(.callback) && strictFunctionTypes && kind != .methodDeclaration && kind != .methodSignature && kind != .constructor
        var result = Ternary.true
        let sourceThisType = getThisTypeOfSignature(source)
        if sourceThisType.exists && sourceThisType != voidType {
            let targetThisType = getThisTypeOfSignature(target)
            if targetThisType.exists {
                // void sources are assignable to anything.
                var related: Ternary = 0
                if !strictVariance {
                    related = compareTypes(sourceThisType, targetThisType, false)
                }
                if related == .false {
                    related = compareTypes(targetThisType, sourceThisType, reportErrors)
                }
                if related == .false {
                    if reportErrors {
                        errorReporter!(.the_this_types_of_each_signature_are_incompatible, [])
                    }
                    return .false
                }
                result &= related
            }
        }
        var paramCount: Int = 0
        if sourceRestType.exists || targetRestType.exists {
            paramCount = min(sourceCount, targetCount)
        } else {
            paramCount = max(sourceCount, targetCount)
        }
        var restIndex: Int = 0
        if sourceRestType.exists || targetRestType.exists {
            restIndex = paramCount - 1
        } else {
            restIndex = -1
        }
        for i in 0..<paramCount {
            var sourceType: Type = .none
            if i == restIndex {
                sourceType = getRestOrAnyTypeAtPosition(source, i)
            } else {
                sourceType = tryGetTypeAtPosition(source, i)
            }
            var targetType: Type = .none
            if i == restIndex {
                targetType = getRestOrAnyTypeAtPosition(target, i)
            } else {
                targetType = tryGetTypeAtPosition(target, i)
            }
            if sourceType.exists && targetType.exists && (sourceType != targetType || checkMode.has(.strictArity)) {
                // In order to ensure that any generic type Foo<T> is at least co-variant with respect to T no matter
                // how Foo uses T, we need to relate parameters bi-variantly (given that parameters are input positions,
                // they naturally relate only contra-variantly). However, if the source and target parameters both have
                // function types with a single call signature, we know we are relating two callback parameters. In
                // that case it is sufficient to only relate the parameters of the signatures co-variantly because,
                // similar to return values, callback parameters are output positions. This means that a Promise<T>,
                // where T is used only in callback parameter positions, will be co-variant (as opposed to bi-variant)
                // with respect to T.
                var sourceSig: Signature = .none
                var targetSig: Signature = .none
                if !checkMode.has(.callback) && !isInstantiatedGenericParameter(source, i) {
                    sourceSig = getSingleCallSignature(getNonNullableType(sourceType))
                }
                if !checkMode.has(.callback) && !isInstantiatedGenericParameter(target, i) {
                    targetSig = getSingleCallSignature(getNonNullableType(targetType))
                }
                let callbacks = sourceSig.exists && targetSig.exists && getTypePredicateOfSignature(sourceSig).isNone && getTypePredicateOfSignature(targetSig).isNone && getTypeFacts(sourceType, .isUndefinedOrNull) == getTypeFacts(targetType, .isUndefinedOrNull)
                var related: Ternary = 0
                if callbacks {
                    related = compareSignaturesRelated(targetSig, sourceSig, checkMode & .strictArity | (strictVariance ? .strictCallback : .bivariantCallback), reportErrors, errorReporter, compareTypes, reportUnreliableMarkers)
                } else {
                    if !checkMode.has(.callback) && !strictVariance {
                        related = compareTypes(sourceType, targetType, false)
                    }
                    if related == .false {
                        related = compareTypes(targetType, sourceType, reportErrors)
                    }
                }
                // With strict arity, (x: number | undefined) => void is a subtype of (x?: number | undefined) => void
                if related != .false && checkMode.has(.strictArity) && i >= getMinArgumentCount(source) && i < getMinArgumentCount(target) && compareTypes(sourceType, targetType, false) != .false {
                    related = .false
                }
                if related == .false {
                    if reportErrors {
                        errorReporter!(.types_of_parameters_0_and_1_are_incompatible, [.string(getParameterNameAtPosition(source, i)), .string(getParameterNameAtPosition(target, i))])
                    }
                    return .false
                }
                result &= related
            }
        }
        if !checkMode.has(.ignoreReturnTypes) {
            // If a signature resolution is already in-flight, skip issuing a circularity error
            // here and just use the `any` type directly
            let targetReturnType = getNonCircularReturnTypeOfSignature(target)
            if targetReturnType == voidType || targetReturnType == anyType {
                return result
            }
            let sourceReturnType = getNonCircularReturnTypeOfSignature(source)
            // The following block preserves behavior forbidding boolean returning functions from being assignable to type guard returning functions
            let targetTypePredicate = getTypePredicateOfSignature(target)
            if targetTypePredicate.exists {
                let sourceTypePredicate = getTypePredicateOfSignature(source)
                if sourceTypePredicate.exists {
                    result &= compareTypePredicateRelatedTo(sourceTypePredicate, targetTypePredicate, reportErrors, errorReporter, compareTypes)
                } else if targetTypePredicate.kind == .identifier || targetTypePredicate.kind == .this {
                    if reportErrors {
                        errorReporter!(.signature_0_must_be_a_type_predicate, [.string(signatureToString(source))])
                    }
                    return .false
                }
            } else {
                // When relating callback signatures, we still need to relate return types bi-variantly as otherwise
                // the containing type wouldn't be co-variant. For example, interface Foo<T> { add(cb: () => T): void }
                // wouldn't be co-variant for T without this rule.
                var related: Ternary = 0
                if checkMode.has(.bivariantCallback) {
                    related = compareTypes(targetReturnType, sourceReturnType, false)
                }
                if related == .false {
                    related = compareTypes(sourceReturnType, targetReturnType, reportErrors)
                }
                result &= related
                if result == .false && reportErrors {
                    // The errors reported here serve as markers that trigger error chain reduction in the (*Relater).reportError
                    // method. The markers are elided in the final diagnostic chain and never actually reported.
                    var message: Message!
                    if source.parameters.isEmpty && target.parameters.isEmpty {
                        message = source.flags.has(.construct) ? .construct_signatures_with_no_arguments_have_incompatible_return_types_0_and_1 : .call_signatures_with_no_arguments_have_incompatible_return_types_0_and_1
                    } else {
                        message = source.flags.has(.construct) ? .construct_signature_return_types_0_and_1_are_incompatible : .call_signature_return_types_0_and_1_are_incompatible
                    }
                    errorReporter!(message, [.string(typeToString(sourceReturnType)), .string(typeToString(targetReturnType))])
                }
            }
        }
        return result
    }

    func compareTypePredicateRelatedTo(_ source: TypePredicate, _ target: TypePredicate, _ reportErrors: Bool, _ errorReporter: ((Message?, [LiteralValue]) -> Void)?, _ compareTypes: (Type, Type, Bool) -> Ternary) -> Ternary {
        if source.kind != target.kind {
            if reportErrors {
                errorReporter!(.a_this_based_type_guard_is_not_compatible_with_a_parameter_based_type_guard, [])
                errorReporter!(.type_predicate_0_is_not_assignable_to_1, [.string(typePredicateToString(source)), .string(typePredicateToString(target))])
            }
            return .false
        }
        if source.kind == .identifier || source.kind == .assertsIdentifier {
            if source.parameterIndex != target.parameterIndex {
                if reportErrors {
                    errorReporter!(.parameter_0_is_not_in_the_same_position_as_parameter_1, [.string(source.parameterName), .string(target.parameterName)])
                    errorReporter!(.type_predicate_0_is_not_assignable_to_1, [.string(typePredicateToString(source)), .string(typePredicateToString(target))])
                }
                return .false
            }
        }
        var related: Ternary = 0
        if source.type == target.type {
            related = .true
        } else if source.type.exists && target.type.exists {
            related = compareTypes(source.type, target.type, reportErrors)
        } else {
            related = .false
        }
        if related == .false && reportErrors {
            errorReporter!(.type_predicate_0_is_not_assignable_to_1, [.string(typePredicateToString(source)), .string(typePredicateToString(target))])
        }
        return related
    }

    // Returns true if `s` is `(...args: A) => R` where `A` is `any`, `any[]`, `never`, or `never[]`, and `R` is `any` or `unknown`.
    func isTopSignature(_ s: Signature) -> Bool {
        if s.typeParameters.isEmpty && (s.thisParameter.isNone || isTypeAny(getTypeOfParameter(s.thisParameter))) && s.parameters.count == 1 && signatureHasRestParameter(s) {
            let paramType = getTypeOfParameter(s.parameters[0])
            var restType: Type = .none
            if isArrayType(paramType) {
                restType = getTypeArguments(paramType)[0]
            } else {
                restType = paramType
            }
            return restType.flags.has(.any | .never) && getReturnTypeOfSignature(s).flags.has(.anyOrUnknown)
        }
        return false
    }

    // Return the number of parameters in a signature. The rest parameter, if present, counts as one
    // parameter. For example, the parameter count of (x: number, y: number, ...z: string[]) is 3 and
    // the parameter count of (x: number, ...args: [number, ...string[], boolean])) is also 3. In the
    // latter example, the effective rest type is [...string[], boolean].
    func getParameterCount(_ signature: Signature) -> Int {
        let length = signature.parameters.count
        if signatureHasRestParameter(signature) {
            let restType = getTypeOfSymbol(signature.parameters[length - 1])
            if isTupleType(restType) {
                return length + restType.targetTupleType.fixedLength - (restType.targetTupleType.combinedFlags.has(.variable) ? 0 : 1)
            }
        }
        return length
    }

    func getMinArgumentCount(_ signature: Signature) -> Int {
        return getMinArgumentCountEx(signature, .none)
    }

    func getMinArgumentCountEx(_ signature: Signature, _ flags: MinArgumentCountFlags) -> Int {
        let strongArityForUntypedJS = flags & .strongArityForUntypedJS
        let voidIsNonOptional = flags & .voidIsNonOptional
        if !voidIsNonOptional.isEmpty || signature.resolvedMinArgumentCount == -1 {
            var minArgumentCount = -1
            if signatureHasRestParameter(signature) {
                let restType = getTypeOfSymbol(signature.parameters[signature.parameters.count - 1])
                if isTupleType(restType) {
                    let firstOptionalIndex = restType.targetTupleType.elementInfos.findIndex({ info in !info.flags.has(.required) })
                    var requiredCount = firstOptionalIndex
                    if firstOptionalIndex < 0 {
                        requiredCount = restType.targetTupleType.fixedLength
                    }
                    if requiredCount > 0 {
                        minArgumentCount = signature.parameters.count - 1 + requiredCount
                    }
                }
            }
            if minArgumentCount == -1 {
                if strongArityForUntypedJS.isEmpty && signature.flags.has(.isUntypedSignatureInJSFile) {
                    return 0
                }
                minArgumentCount = signature.minArgumentCount
            }
            if !voidIsNonOptional.isEmpty {
                return minArgumentCount
            }
            var i = minArgumentCount - 1
            while i >= 0 {
                let t = getTypeAtPosition(signature, i)
                if !someType(t, { t in t.flags.has(.void) }) {
                    break
                }
                minArgumentCount = i
                i -= 1
            }
            signature.resolvedMinArgumentCount = minArgumentCount
        }
        return signature.resolvedMinArgumentCount
    }

    func hasEffectiveRestParameter(_ signature: Signature) -> Bool {
        if signatureHasRestParameter(signature) {
            let restType = getTypeOfSymbol(signature.parameters[signature.parameters.count - 1])
            return !isTupleType(restType) || restType.targetTupleType.combinedFlags.has(.variable)
        }
        return false
    }

    func getTypeAtPosition(_ signature: Signature, _ pos: Int) -> Type {
        let t = tryGetTypeAtPosition(signature, pos)
        if t.exists {
            return t
        }
        return anyType
    }

    func tryGetTypeAtPosition(_ signature: Signature, _ pos: Int) -> Type {
        let paramCount = signature.parameters.count - (signatureHasRestParameter(signature) ? 1 : 0)
        if pos < paramCount {
            return getTypeOfParameter(signature.parameters[pos])
        }
        if signatureHasRestParameter(signature) {
            // We want to return the value undefined for an out of bounds parameter position,
            // so we need to check bounds here before calling getIndexedAccessType (which
            // otherwise would return the type 'undefined').
            let restType = getTypeOfSymbol(signature.parameters[paramCount])
            let index = pos - paramCount
            if !isTupleType(restType) || restType.targetTupleType.combinedFlags.has(.variable) || index < restType.targetTupleType.fixedLength {
                return getIndexedAccessType(restType, getNumberLiteralType(Double(index)))
            }
        }
        return .none
    }

    // Return the rest type at the given position, transforming `any[]` into just `any`. We do this because
    // in signatures we want `any[]` in a rest position to be compatible with anything, but `any[]` isn't
    // assignable to tuple types with required elements.
    func getRestOrAnyTypeAtPosition(_ source: Signature, _ pos: Int) -> Type {
        let restType = getRestTypeAtPosition(source, pos, false)
        if restType.exists {
            if case let elementType = getElementTypeOfArrayType(restType), elementType.exists, isTypeAny(elementType) {
                return anyType
            }
        }
        return restType
    }

    func getRestTypeAtPosition(_ source: Signature, _ pos: Int, _ readonly: Bool) -> Type {
        let parameterCount = getParameterCount(source)
        let minArgumentCount = getMinArgumentCount(source)
        let restType = getEffectiveRestType(source)
        if restType.exists && pos >= parameterCount - 1 {
            if pos == parameterCount - 1 {
                return restType
            } else {
                return createArrayType(getIndexedAccessType(restType, numberType))
            }
        }
        let length = parameterCount - pos
        if length <= 0 {
            return createTupleTypeEx(.none, .none, readonly)
        }
        let types = Slice<Type>(zeros: length)
        let infos = Slice<TupleElement>(zeros: length)
        for i in 0..<types.count {
            var flags: ElementFlags = .none
            if restType.isNone || i < types.count - 1 {
                types[i] = getTypeAtPosition(source, i + pos)
                flags = i + pos < minArgumentCount ? .required : .optional
            } else {
                types[i] = restType
                flags = .variadic
            }
            infos[i] = TupleElement.make(flags: flags, labeledDeclaration: getNameableDeclarationAtPosition(source, i + pos))
        }
        return createTupleTypeEx(types, infos, readonly)
    }

    func getNameableDeclarationAtPosition(_ signature: Signature, _ pos: Int) -> Node {
        let paramCount = signature.parameters.count - (signatureHasRestParameter(signature) ? 1 : 0)
        if pos < paramCount {
            let decl = signature.parameters[pos].valueDeclaration
            if decl.exists && isValidDeclarationForTupleLabel(decl) {
                return decl
            }
            return .none
        }
        if signatureHasRestParameter(signature) {
            let restParameter = signature.parameters[paramCount]
            let restType = getTypeOfSymbol(restParameter)
            if isTupleType(restType) {
                let elementInfos = restType.targetTupleType.elementInfos
                let index = pos - paramCount
                if index < elementInfos.count {
                    return elementInfos[index].labeledDeclaration
                }
                return .none
            }
            if restParameter.valueDeclaration.exists && isValidDeclarationForTupleLabel(restParameter.valueDeclaration) {
                return restParameter.valueDeclaration
            }
        }
        return .none
    }

    func isValidDeclarationForTupleLabel(_ d: Node) -> Bool {
        return d.kind == .namedTupleMember || d.kind == .parameter && d.name.exists && d.name.kind == .identifier
    }

    func getNonArrayRestType(_ signature: Signature) -> Type {
        let restType = getEffectiveRestType(signature)
        if restType.exists && !isArrayType(restType) && !isTypeAny(restType) {
            return restType
        }
        return .none
    }

    func getEffectiveRestType(_ signature: Signature) -> Type {
        if signatureHasRestParameter(signature) {
            let restType = getTypeOfSymbol(signature.parameters[signature.parameters.count - 1])
            if !isTupleType(restType) {
                if isTypeAny(restType) {
                    return anyArrayType
                }
                return restType
            }
            if restType.targetTupleType.combinedFlags.has(.variable) {
                return sliceTupleType(restType, restType.targetTupleType.fixedLength, 0)
            }
        }
        return .none
    }

    func sliceTupleType(_ t: Type, _ index: Int, _ endSkipCount: Int) -> Type {
        let target = t.targetTupleType
        let endIndex = getTypeReferenceArity(t) - max(endSkipCount, 0)
        if index > target.fixedLength {
            if case let restArrayType = getRestArrayTypeOfTupleType(t), restArrayType.exists {
                return restArrayType
            }
            return createTupleType(.none)
        }
        if index >= endIndex {
            return createTupleType(.none)
        }
        return createTupleTypeEx(getTypeArguments(t).slice(index, endIndex), target.elementInfos.slice(index, endIndex), false)
    }

    func getKnownKeysOfTupleType(_ t: Type) -> Type {
        let fixedLength = t.targetTupleType.fixedLength
        let keys = Slice<Type>(zeros: fixedLength + 1)
        for i in 0..<fixedLength {
            keys[i] = getStringLiteralType(Text(number: i))
        }
        keys[fixedLength] = getIndexType(t.targetTupleType.isReadonlyTuple ? globalReadonlyArrayType : globalArrayType)
        return getUnionType(keys)
    }

    func getRestArrayTypeOfTupleType(_ t: Type) -> Type {
        if case let restType = getRestTypeOfTupleType(t), restType.exists {
            return createArrayType(restType)
        }
        return .none
    }

    func getThisTypeOfSignature(_ signature: Signature) -> Type {
        if signature.thisParameter.exists {
            return getTypeOfSymbol(signature.thisParameter)
        }
        return .none
    }

    func isInstantiatedGenericParameter(_ signature: Signature, _ pos: Int) -> Bool {
        if signature.target.isNone {
            return false
        }
        let t = tryGetTypeAtPosition(signature.target, pos)
        return t.exists && isGenericType(t)
    }

    func getParameterNameAtPosition(_ signature: Signature, _ pos: Int) -> Text {
        let paramCount = signature.parameters.count - (signatureHasRestParameter(signature) ? 1 : 0)
        if pos < paramCount {
            return signature.parameters[pos].name
        }
        let restParameter = signature.parameters[paramCount]
        let restType = getTypeOfSymbol(restParameter)
        if isTupleType(restType) {
            let index = pos - paramCount
            return getTupleElementLabel(restType.targetTupleType.elementInfos[index], restParameter, index)
        }
        return restParameter.name
    }

    func getTupleElementLabel(_ elementInfo: TupleElement, _ restSymbol: Symbol, _ index: Int) -> Text {
        if elementInfo.labeledDeclaration.exists {
            return elementInfo.labeledDeclaration.name.text
        }
        if restSymbol.exists && restSymbol.valueDeclaration.exists && restSymbol.valueDeclaration.kind == .parameter {
            return getTupleElementLabelFromBindingElement(restSymbol.valueDeclaration, index, elementInfo.flags)
        }
        var rootName: Text = .none
        if restSymbol.exists {
            rootName = restSymbol.name
        } else {
            rootName = Text("arg")
        }
        return rootName + Text("_") + Text(number: index)
    }

    func getTupleElementLabelFromBindingElement(_ node: Node, _ index: Int, _ elementFlags: ElementFlags) -> Text {
        if node.name.exists {
            switch node.name.kind {
            case .identifier:
                let name = node.name.text
                if hasDotDotDotToken(node) {
                    // given
                    //   (...[x, y, ...z]: [number, number, ...number[]]) => ...
                    // this produces
                    //   (x: number, y: number, ...z: number[]) => ...
                    // which preserves rest elements of 'z'
                    // given
                    //   (...[x, y, ...z]: [number, number, ...[...number[], number]]) => ...
                    // this produces
                    //   (x: number, y: number, ...z: number[], z_1: number) => ...
                    // which preserves rest elements of z but gives distinct numbers to fixed elements of 'z'
                    if elementFlags.has(.variable) {
                        return name
                    }
                    return name + Text("_") + Text(number: index)
                }
                // given
                //   (...[x]: [number]) => ...
                // this produces
                //   (x: number) => ...
                // which preserves fixed elements of 'x'
                // given
                //   (...[x]: ...number[]) => ...
                // this produces
                //   (x_0: number) => ...
                // which which numbers fixed elements of 'x' whose tuple element type is variable
                if elementFlags.has(.fixed) {
                    return name
                }
                return name + Text("_n")
            case .arrayBindingPattern:
                if hasDotDotDotToken(node) {
                    let elements = node.name.elements.nodes
                    let lastElement = elements.last
                    let lastElementIsBindingElementRest = lastElement.exists && lastElement.kind == .bindingElement && hasDotDotDotToken(lastElement)
                    let elementCount = elements.count - (lastElementIsBindingElementRest ? 1 : 0)
                    if index < elementCount {
                        let element = elements[index]
                        if element.kind == .bindingElement {
                            return getTupleElementLabelFromBindingElement(element, index, elementFlags)
                        }
                    } else if lastElementIsBindingElementRest {
                        return getTupleElementLabelFromBindingElement(lastElement, index - elementCount, elementFlags)
                    }
                }
            default:
                break
            }
        }
        return Text("arg_") + Text(number: index)
    }

    func getTypePredicateOfSignature(_ sig: Signature) -> TypePredicate {
        if sig.typePredicate.isNone {
            if sig.target.exists {
                let targetTypePredicate = getTypePredicateOfSignature(sig.target)
                if targetTypePredicate.exists {
                    sig.typePredicate = instantiateTypePredicate(targetTypePredicate, sig.mapper)
                }
            } else if sig.composite.exists {
                sig.typePredicate = getUnionOrIntersectionTypePredicate(sig.composite.signatures, sig.composite.isUnion)
            } else {
                if sig.declaration.exists {
                    let typeNode = sig.declaration.type
                    if typeNode.exists {
                        if typeNode.kind == .typePredicate {
                            sig.typePredicate = createTypePredicateFromTypePredicateNode(typeNode, sig)
                        }
                    } else if isFunctionLikeDeclaration(sig.declaration) && (sig.returnType.isNone || sig.returnType.flags.has(.boolean)) && getParameterCount(sig) > 0 {
                        sig.typePredicate = noTypePredicate  // avoid infinite loop
                        sig.typePredicate = getTypePredicateFromBody(sig.declaration)
                    }
                }
            }
            if sig.typePredicate.isNone {
                sig.typePredicate = noTypePredicate
            }
        }
        let predicate = sig.typePredicate
        if predicate == noTypePredicate {
            return .none
        }
        return predicate
    }

    func getUnionOrIntersectionTypePredicate(_ signatures: Slice<Signature>, _ isUnion: Bool) -> TypePredicate {
        var last: TypePredicate = .none
        var types: Slice<Type> = .none
        for sig in signatures {
            let pred = getTypePredicateOfSignature(sig)
            if pred.exists {
                // Constituent type predicates must all have matching kinds. We don't create composite type predicates for assertions.
                if pred.kind != .this && pred.kind != .identifier || last.exists && !typePredicateKindsMatch(last, pred) {
                    return .none
                }
                last = pred
                types.append(pred.type)
            } else {
                // In composite union signatures we permit and ignore signatures with a return type `false`.
                var returnType: Type = .none
                if isUnion {
                    returnType = getReturnTypeOfSignature(sig)
                }
                if returnType != falseType && returnType != regularFalseType {
                    return .none
                }
            }
        }
        if last.isNone {
            return .none
        }
        let compositeType = getUnionOrIntersectionType(types, isUnion, .literal)
        return newTypePredicate(last.kind, last.parameterName, last.parameterIndex, compositeType)
    }

    func typePredicateKindsMatch(_ a: TypePredicate, _ b: TypePredicate) -> Bool {
        return a.kind == b.kind && a.parameterIndex == b.parameterIndex
    }

    func createTypePredicateFromTypePredicateNode(_ node: Node, _ signature: Signature) -> TypePredicate {
        let predicateNode = node.asTypePredicateNode
        var t: Type = .none
        if predicateNode.type.exists {
            t = getTypeFromTypeNode(predicateNode.type)
        }
        if predicateNode.parameterName.kind == .thisType {
            let kind: TypePredicateKind = predicateNode.assertsModifier.exists ? .assertsThis : .this
            return newTypePredicate(kind, Text.none, 0, t)
        }
        let kind: TypePredicateKind = predicateNode.assertsModifier.exists ? .assertsIdentifier : .identifier
        let name = predicateNode.parameterName.text
        let index = signature.parameters.findIndex({ p in p.name == name })
        return newTypePredicate(kind, name, index, t)
    }

    func instantiateTypePredicate(_ predicate: TypePredicate, _ mapper: Mapper) -> TypePredicate {
        let t = instantiateType(predicate.type, mapper)
        if t == predicate.type {
            return predicate
        }
        return newTypePredicate(predicate.kind, predicate.parameterName, predicate.parameterIndex, t)
    }

    func newTypePredicate(_ kind: TypePredicateKind, _ parameterName: Text, _ parameterIndex: Int, _ t: Type) -> TypePredicate {
        return TypePredicate.make(kind: kind, parameterIndex: parameterIndex, parameterName: parameterName, type: t)
    }

    func isResolvingReturnTypeOfSignature(_ signature: Signature) -> Bool {
        if signature.composite.exists && signature.composite.signatures.some(isResolvingReturnTypeOfSignature) {
            return true
        }
        return signature.returnType.isNone && findResolutionCycleStartIndex(Entity(signature), .resolvedReturnType) >= 0
    }

    func findMatchingSignatures(_ signatureLists: Slice<Slice<Signature>>, _ signature: Signature, _ listIndex: Int) -> Slice<Signature> {
        if !signature.typeParameters.isEmpty {
            // We require an exact match for generic signatures, so we only return signatures from the first
            // signature list and only if they have exact matches in the other signature lists.
            if listIndex > 0 {
                return .none
            }
            for i in 1..<max(1, signatureLists.count) {
                if findMatchingSignature(signatureLists[i], signature, false, false, false).isNone {
                    return .none
                }
            }
            return .of(signature)
        }
        var result: Slice<Signature> = .none
        for i in 0..<signatureLists.count {
            // Allow matching non-generic signatures to have excess parameters (as a fallback if exact parameter match is not found) and different return types.
            // Prefer matching this types if possible.
            var match: Signature = .none
            if i == listIndex {
                match = signature
            } else {
                match = findMatchingSignature(signatureLists[i], signature, false, false, true)
                if match.isNone {
                    match = findMatchingSignature(signatureLists[i], signature, true, false, true)
                }
            }
            if match.isNone {
                return .none
            }
            result = result.appendingIfUnique(match)
        }
        return result
    }

    func findMatchingSignature(_ signatureList: Slice<Signature>, _ signature: Signature, _ partialMatch: Bool, _ ignoreThisTypes: Bool, _ ignoreReturnTypes: Bool) -> Signature {
        let compareTypes = partialMatch ? compareTypesSubtypeOf : compareTypesIdentical
        for s in signatureList {
            if compareSignaturesIdentical(s, signature, partialMatch, ignoreThisTypes, ignoreReturnTypes, compareTypes) != .false {
                return s
            }
        }
        return .none
    }

    /**
     * See signatureRelatedTo, compareSignaturesIdentical
     */
    func compareSignaturesIdentical(_ source: Signature, _ target: Signature, _ partialMatch: Bool, _ ignoreThisTypes: Bool, _ ignoreReturnTypes: Bool, _ compareTypes: (Type, Type) -> Ternary) -> Ternary {
        var source = source
        if source == target {
            return .true
        }
        if !isMatchingSignature(source, target, partialMatch) {
            return .false
        }
        // Check that the two signatures have the same number of type parameters.
        if source.typeParameters.count != target.typeParameters.count {
            return .false
        }
        // Check that type parameter constraints and defaults match. If they do, instantiate the source
        // signature with the type parameters of the target signature and continue the comparison.
        if !target.typeParameters.isEmpty {
            let mapper = newTypeMapper(source.typeParameters, target.typeParameters)
            for i in 0..<target.typeParameters.count {
                let s = source.typeParameters[i]
                let t = target.typeParameters[i]
                if !(s == t || compareTypes(instantiateType(getConstraintOrUnknownFromTypeParameter(s), mapper), getConstraintOrUnknownFromTypeParameter(t)) != .false && compareTypes(instantiateType(getDefaultOrUnknownFromTypeParameter(s), mapper), getDefaultOrUnknownFromTypeParameter(t)) != .false) {
                    return .false
                }
            }
            source = instantiateSignatureEx(source, mapper, true)
        }
        var result = Ternary.true
        if !ignoreThisTypes {
            let sourceThisType = getThisTypeOfSignature(source)
            if sourceThisType.exists {
                let targetThisType = getThisTypeOfSignature(target)
                if targetThisType.exists {
                    let related = compareTypes(sourceThisType, targetThisType)
                    if related == .false {
                        return .false
                    }
                    result &= related
                }
            }
        }
        for i in 0..<getParameterCount(target) {
            let s = getTypeAtPosition(source, i)
            let t = getTypeAtPosition(target, i)
            let related = compareTypes(t, s)
            if related == .false {
                return .false
            }
            result &= related
        }
        if !ignoreReturnTypes {
            let sourceTypePredicate = getTypePredicateOfSignature(source)
            let targetTypePredicate = getTypePredicateOfSignature(target)
            if sourceTypePredicate.exists || targetTypePredicate.exists {
                result &= compareTypePredicatesIdentical(sourceTypePredicate, targetTypePredicate, compareTypes)
            } else {
                result &= compareTypes(getReturnTypeOfSignature(source), getReturnTypeOfSignature(target))
            }
        }
        return result
    }

    func isMatchingSignature(_ source: Signature, _ target: Signature, _ partialMatch: Bool) -> Bool {
        let sourceParameterCount = getParameterCount(source)
        let targetParameterCount = getParameterCount(target)
        let sourceMinArgumentCount = getMinArgumentCount(source)
        let targetMinArgumentCount = getMinArgumentCount(target)
        let sourceHasRestParameter = hasEffectiveRestParameter(source)
        let targetHasRestParameter = hasEffectiveRestParameter(target)
        // A source signature matches a target signature if the two signatures have the same number of required,
        // optional, and rest parameters.
        if sourceParameterCount == targetParameterCount && sourceMinArgumentCount == targetMinArgumentCount && sourceHasRestParameter == targetHasRestParameter {
            return true
        }
        // A source signature partially matches a target signature if the target signature has no fewer required
        // parameters
        if partialMatch && sourceMinArgumentCount <= targetMinArgumentCount {
            return true
        }
        return false
    }

    func compareTypeParametersIdentical(_ sourceParams: Slice<Type>, _ targetParams: Slice<Type>) -> Bool {
        if sourceParams.count != targetParams.count {
            return false
        }
        let mapper = newTypeMapper(targetParams, sourceParams)
        for i in 0..<sourceParams.count {
            let source = sourceParams[i]
            let target = targetParams[i]
            if source == target {
                continue
            }
            // We instantiate the target type parameter constraints into the source types so we can recognize `<T, U extends T>` as the same as `<A, B extends A>`
            if !isTypeIdenticalTo(getConstraintFromTypeParameter(source).or(unknownType), instantiateType(getConstraintFromTypeParameter(target).or(unknownType), mapper)) {
                return false
            }
            // We don't compare defaults - we just use the type parameter defaults from the first signature that seems to match.
            // It might make sense to combine these defaults in the future, but doing so intelligently requires knowing
            // if the parameter is used covariantly or contravariantly (so we intersect if it's used like a parameter or union if used like a return type)
            // and, since it's just an inference _default_, just picking one arbitrarily works OK.
        }
        return true
    }

    func compareTypePredicatesIdentical(_ source: TypePredicate, _ target: TypePredicate, _ compareTypes: (Type, Type) -> Ternary) -> Ternary {
        if source.isNone || target.isNone || !typePredicateKindsMatch(source, target) {
            return .false
        } else if source.type == target.type {
            return .true
        } else if source.type.exists && target.type.exists {
            return compareTypes(source.type, target.type)
        }
        return .false
    }

    func getEffectiveConstraintOfIntersection(_ types: Slice<Type>, _ targetIsUnion: Bool) -> Type {
        var constraints: Slice<Type> = .none
        var hasDisjointDomainType = false
        for t in types {
            if t.flags.has(.instantiable) {
                // We keep following constraints as long as we have an instantiable type that is known
                // not to be circular or infinite (hence we stop on index access types).
                var constraint = getConstraintOfType(t)
                while constraint.exists && constraint.flags.has(.typeParameter | .index | .conditional) {
                    constraint = getConstraintOfType(constraint)
                }
                if constraint.exists {
                    constraints.append(constraint)
                    if targetIsUnion {
                        constraints.append(t)
                    }
                }
            } else if t.flags.has(.disjointDomains) || isEmptyAnonymousObjectType(t) {
                hasDisjointDomainType = true
            }
        }
        // If the target is a union type or if we are intersecting with types belonging to one of the
        // disjoint domains, we may end up producing a constraint that hasn't been examined before.
        if constraints.exists && (targetIsUnion || hasDisjointDomainType) {
            if hasDisjointDomainType {
                // We add any types belong to one of the disjoint domains because they might cause the final
                // intersection operation to reduce the union constraints.
                for t in types {
                    if t.flags.has(.disjointDomains) || isEmptyAnonymousObjectType(t) {
                        constraints.append(t)
                    }
                }
            }
            // The source types were normalized; ensure the result is normalized too.
            return getNormalizedType(getIntersectionTypeEx(constraints, .noConstraintReduction, .none), false)
        }
        return .none
    }

    func templateLiteralTypesDefinitelyUnrelated(_ source: Type, _ target: Type) -> Bool {
        // Two template literal types with differences in their starting or ending text spans are definitely unrelated.
        let sourceStart = source.texts[0]
        let targetStart = target.texts[0]
        let sourceEnd = source.texts[source.texts.count - 1]
        let targetEnd = target.texts[target.texts.count - 1]
        let startLen = min(sourceStart.count, targetStart.count)
        let endLen = min(sourceEnd.count, targetEnd.count)
        return sourceStart.prefix(startLen) != targetStart.prefix(startLen) || sourceEnd.dropFirst(sourceEnd.count - endLen) != targetEnd.dropFirst(targetEnd.count - endLen)
    }

    // isDefinitelyNotRelatedToTemplateLiteral reports whether source cannot be related to the
    // template literal type target, using only the literal text spans of both types. It must
    // return true only when isTypeMatchedByTemplateLiteralType(source, target) would return false
    // and no other branch of the relation could succeed.
    func isDefinitelyNotRelatedToTemplateLiteral(_ source: Type, _ target: Type, _ relation: Relation!) -> Bool {
        let targetTexts = target.texts
        let last = targetTexts.count - 1
        let targetStart = targetTexts[0]
        let targetEnd = targetTexts[last]
        if source.flags.has(.stringLiteral) {
            let value = getStringLiteralValue(source)
            if value.count < targetStart.count + targetEnd.count || !value.hasPrefix(targetStart) || !value.hasSuffix(targetEnd) {
                return true
            }
            // Each non-empty middle text span of the target must occur, in order, in the
            // remaining source text.
            let middle = value.slice(targetStart.count, value.count - targetEnd.count)
            var pos = 0
            for delim in targetTexts.slice(1, last) {
                if !delim.isEmpty {
                    let d = middle.dropFirst(pos).index(of: delim)
                    if d < 0 {
                        return true
                    }
                    pos += d + delim.count
                }
            }
            return false
        } else if source.flags.has(.templateLiteral) {
            let s = source
            if relation === comparableRelation {
                return templateLiteralTypesDefinitelyUnrelated(s, target)
            }
            let sourceStart = s.texts[0]
            let sourceEnd = s.texts[s.texts.count - 1]
            if sourceStart.hasPrefix(targetStart) && sourceEnd.hasSuffix(targetEnd) {
                return false
            }
            // Only reject concrete sources; placeholders that are type variables or other
            // instantiable types can relate through other paths.
            return s.types.every({ t in t.flags.has(.primitive) && !t.flags.has(.instantiable) })
        }
        return false
    }

    func isTypeMatchedByTemplateLiteralType(_ source: Type, _ target: Type, _ compareTypes: (Type, Type, Bool) -> Ternary) -> Bool {
        let inferences = inferTypesFromTemplateLiteralType(source, target, compareTypes)
        if inferences.exists {
            for (i, inference) in inferences.enumerated() {
                if !isValidTypeForTemplateLiteralPlaceholder(inference, target.types[i], compareTypes) {
                    return false
                }
            }
            return true
        }
        return false
    }

    func inferTypesFromTemplateLiteralType(_ source: Type, _ target: Type, _ compareTypes: (Type, Type, Bool) -> Ternary) -> Slice<Type> {
        if source.flags.has(.stringLiteral) {
            return inferFromLiteralPartsToTemplateLiteral(.of(getStringLiteralValue(source)), .none, target)
        } else if source.flags.has(.templateLiteral) {
            if source.texts.elementsEqual(target.texts) {
                return source.types.mappedWithIndex({ (s: Type, i: Int) -> Type in
                    if compareTypes(getBaseConstraintOrType(s), getBaseConstraintOrType(target.types[i]), false) != .false {
                        return s
                    }
                    return getStringLikeTypeForType(s)
                })
            }
            return inferFromLiteralPartsToTemplateLiteral(source.texts, source.types, target)
        } else {
            return .none
        }
    }

    // This function infers from the text parts and type parts of a source literal to a target template literal. The number
    // of text parts is always one more than the number of type parts, and a source string literal is treated as a source
    // with one text part and zero type parts. The function returns an array of inferred string or template literal types
    // corresponding to the placeholders in the target template literal, or undefined if the source doesn't match the target.
    //
    // We first check that the starting source text part matches the starting target text part, and that the ending source
    // text part ends matches the ending target text part. We then iterate through the remaining target text parts, finding
    // a match for each in the source and inferring string or template literal types created from the segments of the source
    // that occur between the matches. During this iteration, seg holds the index of the current text part in the sourceTexts
    // array and pos holds the current character position in the current text part.
    //
    // Consider inference from type `<<${string}>.<${number}-${number}>>` to type `<${string}.${string}>`, i.e.
    //
    //	sourceTexts = ['<<', '>.<', '-', '>>']
    //	sourceTypes = [string, number, number]
    //	target.texts = ['<', '.', '>']
    //
    // We first match '<' in the target to the start of '<<' in the source and '>' in the target to the end of '>>' in
    // the source. The first match for the '.' in target occurs at character 1 in the source text part at index 1, and thus
    // the first inference is the template literal type `<${string}>`. The remainder of the source makes up the second
    // inference, the template literal type `<${number}-${number}>`.
    func inferFromLiteralPartsToTemplateLiteral(_ sourceTexts: Slice<Text>, _ sourceTypes: Slice<Type>, _ target: Type) -> Slice<Type> {
        let lastSourceIndex = sourceTexts.count - 1
        let sourceStartText = sourceTexts[0]
        let sourceEndText = sourceTexts[lastSourceIndex]
        let targetTexts = target.texts
        let lastTargetIndex = targetTexts.count - 1
        let targetStartText = targetTexts[0]
        let targetEndText = targetTexts[lastTargetIndex]
        if lastSourceIndex == 0 && sourceStartText.count < targetStartText.count + targetEndText.count || !sourceStartText.hasPrefix(targetStartText) || !sourceEndText.hasSuffix(targetEndText) {
            return .none
        }
        let remainingEndText = sourceEndText.prefix(sourceEndText.count - targetEndText.count)
        var seg = 0
        var pos = targetStartText.count
        var matches: Slice<Type> = .none
        func getSourceText(_ index: Int) -> Text {
            if index < lastSourceIndex {
                return sourceTexts[index]
            }
            return remainingEndText
        }
        func addMatch(_ s: Int, _ p: Int) {
            var matchType: Type = .none
            if s == seg {
                matchType = getStringLiteralType(combineSurrogatePairs(getSourceText(s).slice(pos, p)))
            } else {
                let matchTexts = Slice<Text>(zeros: s - seg + 1)
                matchTexts[0] = sourceTexts[seg].dropFirst(pos)
                matchTexts.dropFirst(1).copy(from: sourceTexts.slice(seg + 1, s))
                matchTexts[s - seg] = getSourceText(s).prefix(p)
                matchType = getTemplateLiteralType(matchTexts, sourceTypes.slice(seg, s))
            }
            matches.append(matchType)
            seg = s
            pos = p
        }
        for i in 1..<max(1, lastTargetIndex) {
            let delim = targetTexts[i]
            if !delim.isEmpty {
                var s = seg
                var p = pos
                while true {
                    let d = getSourceText(s).dropFirst(p).index(of: delim)
                    if d >= 0 {
                        p += d
                        break
                    }
                    s += 1
                    if s == sourceTexts.count {
                        return .none
                    }
                    p = 0
                }
                addMatch(s, p)
                pos += delim.count
            } else if case let sourceText = getSourceText(seg), pos < sourceText.count {
                // Consume one code point at a time, matching the string iterator
                // (`[x, ..._] = s`) rather than UTF-16 code-unit indexing (`s[0]`).
                // DecodeJSStringRune is required rather than utf8.DecodeRuneInString
                // because a lone surrogate is stored as an invalid-UTF-8 sentinel;
                // utf8 would treat that as an error and advance a single byte,
                // breaking the sentinel into stray bytes, whereas DecodeJSStringRune
                // pulls the whole sentinel off as one code point.
                //
                // This intentionally diverges from Strada, which advances one UTF-16
                // code unit at a time (`s[0]` semantics) and therefore splits a
                // supplementary code point such as an emoji into its surrogate
                // halves. If we ever need to match that, expand sourceTexts and
                // targetTexts into code-unit space up front with a SplitSurrogatePairs
                // helper (the inverse of CombineSurrogatePairs) and decode by code
                // unit here; the CombineSurrogatePairs call in addMatch already
                // recombines captured halves back into canonical form.
                let (_, size) = decodeJSStringRune(sourceText.dropFirst(pos))
                addMatch(seg, pos + size)
            } else if seg < lastSourceIndex {
                addMatch(seg + 1, 0)
            } else {
                return .none
            }
        }
        addMatch(lastSourceIndex, getSourceText(lastSourceIndex).count)
        return matches
    }

    func getStringLikeTypeForType(_ t: Type) -> Type {
        if t.flags.has(.any | .stringLike) {
            return t
        }
        return getTemplateLiteralType(.of(Text.none, Text.none), .of(t))
    }

    func isValidTypeForTemplateLiteralPlaceholder(_ source: Type, _ target: Type, _ compareTypes: (Type, Type, Bool) -> Ternary) -> Bool {
        if target.flags.has(.intersection) {
            return target.types.every({ t in t == emptyTypeLiteralType || isValidTypeForTemplateLiteralPlaceholder(source, t, compareTypes) })
        } else if target.flags.has(.string) || compareTypes(source, target, false) != .false {
            return true
        } else if source.flags.has(.stringLiteral) {
            let value = getStringLiteralValue(source)
            return target.flags.has(.number) && isValidNumberString(value, false) || target.flags.has(.bigInt) && isValidBigIntString(value, false) || target.flags.has(.booleanLiteral | .nullable) && value == target.name || target.flags.has(.stringMapping) && isMemberOfStringMapping(source, target) || target.flags.has(.templateLiteral) && isTypeMatchedByTemplateLiteralType(source, target, compareTypes)
        } else if source.flags.has(.templateLiteral) {
            let texts = source.texts
            return texts.count == 2 && texts[0].isEmpty && texts[1].isEmpty && compareTypes(source.types[0], target, false) != .false
        }
        return false
    }

    func isMemberOfStringMapping(_ source: Type, _ target: Type) -> Bool {
        if target.flags.has(.any) {
            return true
        } else if target.flags.has(.string | .templateLiteral) {
            return isTypeAssignableTo(source, target)
        } else if target.flags.has(.stringMapping) {
            // We need to see whether applying the same mappings of the target
            // onto the source would produce an identical type *and* that
            // it's compatible with the inner-most non-string-mapped type.
            //
            // The intuition here is that if same mappings don't affect the source at all,
            // and the source is compatible with the unmapped target, then they must
            // still reside in the same domain.
            let (mapped, inner) = applyTargetStringMappingToSource(source, target)
            return mapped == source && isMemberOfStringMapping(source, inner)
        }
        return false
    }

    func applyTargetStringMappingToSource(_ source: Type, _ target: Type) -> (Type, Type) {
        var source = source
        var inner = target.target
        if inner.flags.has(.stringMapping) {
            (source, inner) = applyTargetStringMappingToSource(source, inner)
        }
        return (getStringMappingType(target.symbol, source), inner)
    }

    func getRelater() -> Relater! {
        var r: Relater! = freeRelater
        if r == nil {
            r = Relater(c: self)
        }
        freeRelater = r.next
        return r
    }

    func putRelater(_ r: Relater!) {
        r.maybeKeysSet.removeAll()
        r = Relater(c: self, maybeKeys: r.maybeKeys.emptied, maybeKeysSet: r.maybeKeysSet, sourceStack: r.sourceStack.emptied, targetStack: r.targetStack.emptied, next: freeRelater)
        freeRelater = r
    }

    func getTypeOfPropertyInTypes(_ types: Slice<Type>, _ name: Text) -> Type {
        var propTypes: Slice<Type> = .none
        for t in types {
            propTypes.append(getTypeOfPropertyInType(t, name))
        }
        return getUnionType(propTypes)
    }

    func getTypeOfPropertyInType(_ t: Type, _ name: Text) -> Type {
        var t = t
        t = getApparentType(t)
        var prop: Symbol = .none
        if t.flags.has(.unionOrIntersection) {
            prop = getPropertyOfUnionOrIntersectionType(t, name, false)
        } else {
            prop = getPropertyOfObjectType(t, name)
        }
        if prop.exists {
            return getTypeOfSymbol(prop)
        }
        let indexInfo = getApplicableIndexInfoForName(t, name)
        if indexInfo.exists {
            return indexInfo.valueType
        }
        return undefinedType
    }

    func isTypeSubsetOf(_ source: Type, _ target: Type) -> Bool {
        return source == target || source.flags.has(.never) || target.flags.has(.union) && isTypeSubsetOfUnion(source, target)
    }

    func isTypeSubsetOfUnion(_ source: Type, _ target: Type) -> Bool {
        if source.flags.has(.union) {
            let sourceTypes = source.types
            var targetTypes = target.types
            if sourceTypes.count > targetTypes.count {
                return false
            }
            // Scan by identity unless a few source types are looked for in a large target. A CompareTypes call costs
            // roughly 8 pointer comparisons, so there a binary search is cheaper than walking the target.
            if sourceTypes.count * bitCount(targetTypes.count) * 8 >= targetTypes.count {
                for t in sourceTypes {
                    let i = targetTypes.index(of: t)
                    if i < 0 {
                        return false
                    }
                    // Union types are sorted by CompareTypes, so the next source type can only appear after this one.
                    targetTypes = targetTypes.dropFirst(i + 1)
                }
                return true
            }
            for t in sourceTypes {
                let (i, found) = targetTypes.binarySearch(t, compareTypes)
                if !found {
                    return false
                }
                targetTypes = targetTypes.dropFirst(i + 1)
            }
            return true
        }
        if source.flags.has(.enumLike) && getBaseTypeOfEnumLikeType(source) == target {
            return true
        }
        return containsType(target.types, source)
    }

    // Return true if the type was inferred from
    //   - an object literal, object type literal, enum type, or a value module and has no call or construct signatures, or
    //   - a JS expando object literal or a rest type, or
    //   - a reverse mapped type with a source for which one of the above is true.
    func isObjectTypeWithInferableIndex(_ t: Type) -> Bool {
        if t.flags.has(.intersection) {
            return t.types.every(isObjectTypeWithInferableIndex)
        }
        return t.symbol.exists && t.symbol.flags.has(.objectLiteral | .typeLiteral | .enum | .valueModule) && !t.symbol.flags.has(.class) && !typeHasCallOrConstructSignatures(t) || t.objectFlags.has(.jsLiteral | .objectRestType) || t.objectFlags.has(.reverseMapped) && isObjectTypeWithInferableIndex(t.source)
    }

    // An object type S is considered to be derived from an object type T if
    // S is a union type and every constituent of S is derived from T,
    // T is a union type and S is derived from at least one constituent of T, or
    // S is an intersection type and some constituent of S is derived from T, or
    // S is a type variable with a base constraint that is derived from T, or
    // T is {} and S is an object-like type (ensuring {} is less derived than Object), or
    // T is one of the global types Object and Function and S is a subtype of T, or
    // T occurs directly or indirectly in an 'extends' clause of S.
    // Note that this check ignores type parameters and only considers the
    // inheritance hierarchy.
    func isTypeDerivedFrom(_ source: Type, _ target: Type) -> Bool {
        if source.flags.has(.union) {
            return source.types.every({ t in isTypeDerivedFrom(t, target) })
        } else if target.flags.has(.union) {
            return target.types.some({ t in isTypeDerivedFrom(source, t) })
        } else if source.flags.has(.intersection) {
            return source.types.some({ t in isTypeDerivedFrom(t, target) })
        } else if source.flags.has(.instantiableNonPrimitive) {
            var constraint = getBaseConstraintOfType(source)
            if constraint.isNone {
                constraint = unknownType
            }
            return isTypeDerivedFrom(constraint, target)
        } else if isEmptyAnonymousObjectType(target) {
            return source.flags.has(.object | .nonPrimitive)
        } else if target == globalObjectType {
            return source.flags.has(.object | .nonPrimitive) && !isEmptyAnonymousObjectType(source)
        } else if target == globalFunctionType {
            return source.flags.has(.object) && isFunctionObjectType(source)
        } else {
            return hasBaseType(source, getTargetType(target)) || (isArrayType(target) && !isReadonlyArrayType(target) && isTypeDerivedFrom(source, globalReadonlyArrayType))
        }
    }

    func isDistributionDependent(_ root: ConditionalRoot) -> Bool {
        return root.isDistributive && (isTypeParameterPossiblyReferenced(root.checkType, root.node.trueType) || isTypeParameterPossiblyReferenced(root.checkType, root.node.falseType))
    }
}

func createDiagnosticChainFromErrorChain(_ chain: ErrorChain!, _ errorNode: Node, _ relatedInfo: [Diagnostic]) -> Diagnostic! {
    var chain: ErrorChain! = chain
    while chain != nil && chain.message.elidedInCompatibilityPyramid() {
        chain = chain.next
    }
    if chain == nil {
        return nil
    }
    let next: Diagnostic! = createDiagnosticChainFromErrorChain(chain.next, errorNode, relatedInfo)
    if next == nil {
        return newDiagnosticForNode(errorNode, chain.message, chain.args).setRelatedInfo(relatedInfo)
    }
    return newDiagnosticChain(next, chain.message, chain.args)
}

func isHyphenatedJsxName(_ name: Text) -> Bool {
    return name.contains(Text("-"))
}

func isExcessPropertyCheckTarget(_ t: Type) -> Bool {
    return t.flags.has(.object) && !t.objectFlags.has(.objectLiteralPatternWithComputedProperties) || t.flags.has(.nonPrimitive) || t.flags.has(.substitution) && isExcessPropertyCheckTarget(t.baseType) || t.flags.has(.union) && t.types.some(isExcessPropertyCheckTarget) || t.flags.has(.intersection) && t.types.every(isExcessPropertyCheckTarget)
}

func hasMatchingRecursionIdentity(_ t: Type, _ identity: Entity) -> Bool {
    let target = getRecursionIdentityTarget(t)
    if target.flags.has(.intersection) {
        for t in target.types {
            if hasMatchingRecursionIdentity(t, identity) {
                return true
            }
        }
        return false
    }
    return getRecursionIdentityFromTarget(target) == identity
}

func getRecursionIdentity(_ t: Type) -> Entity {
    return getRecursionIdentityFromTarget(getRecursionIdentityTarget(t))
}

// Get the recursion identity target type from a type. Recursively (a) obtain the target object type of an
// indexed access (i.e. the T in T[K]), and (b) unwrap nested homomorphic mapped types and return the deepest
// target type that has a symbol. The unwrapping better preserves unique type identities for mapped types applied
// to explicitly written object literals. For example in `Mapped<{ x: Mapped<{ x: Mapped<{ x: string }>}>}>`,
// each of the mapped type applications will have a unique recursion identity (that of their target object type
// literal) and thus avoid appearing deeply nested.
func getRecursionIdentityTarget(_ t: Type) -> Type {
    if t.flags.has(.indexedAccess) {
        return getRecursionIdentityTarget(t.objectType)
    }
    if t.objectFlags & .instantiatedMapped == .instantiatedMapped {
        let target = t.checker.getModifiersTypeFromMappedType(t)
        if target.exists && (target.symbol.exists || target.flags.has(.intersection) && target.types.some({ t in t.symbol.exists })) {
            return getRecursionIdentityTarget(target)
        }
    }
    return t
}

// The recursion identity of a type is an object identity that is shared among multiple instantiations of the type.
// We track recursion identities in order to identify deeply nested and possibly infinite type instantiations with
// the same origin. For example, when type parameters are in scope in an object type such as { x: T }, all
// instantiations of that type have the same recursion identity. The default recursion identity is the object
// identity of the type, meaning that every type is unique. Generally, types with constituents that could circularly
// reference the type have a recursion identity that differs from the object identity.
func getRecursionIdentityFromTarget(_ t: Type) -> Entity {
    // Object and array literals are known not to contain recursive references and don't need a recursion identity.
    if t.flags.has(.object) && !isObjectOrArrayLiteralType(t) {
        if t.objectFlags.has(.reference) && t.node.exists {
            // Deferred type references are tracked through their associated AST node. This gives us finer
            // granularity than using their associated target because each manifest type reference has a
            // unique AST node.
            return Entity(t.node)
        }
        if t.symbol.exists && !(t.objectFlags.has(.anonymous) && t.symbol.flags.has(.class)) && !t.objectFlags.has(.fromTypeNode) {
            // We track object types that have a symbol by that symbol (representing the origin of the type), but
            // exclude the static sides of classes (since they share their symbols with the instance sides) and type
            // references that originate in resolution of AST type nodes (since such type nodes cannot be the source
            // of generative recursion without first being instantiated).
            return Entity(t.symbol)
        }
        if isTupleType(t) && !t.objectFlags.has(.fromTypeNode) {
            return Entity(t.target)
        }
    }
    if t.flags.has(.typeParameter) && t.symbol.exists {
        // We use the symbol of the type parameter such that all "fresh" instantiations of that type parameter
        // have the same recursion identity.
        return Entity(t.symbol)
    }
    if t.flags.has(.conditional) {
        // The root object represents the origin of the conditional type
        return Entity(t.root.node.node)
    }
    return Entity(t)
}

func excludeProperties(_ properties: Slice<Symbol>, _ excludedProperties: HandleSet<Text>) -> Slice<Symbol> {
    if excludedProperties.count == 0 || properties.isEmpty {
        return properties
    }
    var reduced: Slice<Symbol> = .none
    var excluded: Bool = false
    for (i, prop) in properties.enumerated() {
        if !excludedProperties.contains(prop.name) {
            if excluded {
                reduced.append(prop)
            }
        } else if !excluded {
            reduced = properties.prefix(i).clipped()
            excluded = true
        }
    }
    if excluded {
        return reduced
    }
    return properties
}

func isObjectOrInstantiableNonPrimitive(_ t: Type) -> Bool {
    return t.flags.has(.object | .instantiableNonPrimitive)
}

func isNonPrimitiveType(_ t: Type) -> Bool {
    return !t.flags.has(.primitive)
}

func visibilityToString(_ flags: ModifierFlags) -> Text {
    if flags == .private {
        return Text("private")
    }
    if flags == .protected {
        return Text("protected")
    }
    return Text("public")
}

func shouldCheckAsExcessProperty(_ prop: Symbol, _ container: Symbol) -> Bool {
    return prop.valueDeclaration.exists && container.valueDeclaration.exists && prop.valueDeclaration.parent == container.valueDeclaration
}

func isIgnoredJsxProperty(_ source: Type, _ sourceProp: Symbol) -> Bool {
    return source.objectFlags.has(.jsxAttributes) && isHyphenatedJsxName(sourceProp.name)
}

func addToDottedName(_ head: Text, _ tail: Text) -> Text {
    var head = head
    if head.hasPrefix(Text("new ")) {
        head = Text("(") + head + Text(")")
    }
    var pos = 0
    while true {
        if tail.dropFirst(pos).hasPrefix(Text("(")) {
            pos += 1
        } else if tail.dropFirst(pos).hasPrefix(Text("new ")) {
            pos += 4
        } else {
            break
        }
    }
    let prefix = tail.prefix(pos)
    let suffix = tail.dropFirst(pos)
    if suffix.hasPrefix(Text("[")) {
        return prefix + head + suffix
    }
    return prefix + head + Text(".") + suffix
}

func getPropertyNameArg(_ arg: LiteralValue) -> Text {
    let s = arg.text
    if !s.isEmpty && (s[0] == 0x22 || s[0] == 0x27 || s[0] == 0x60) {
        return Text("[") + s + Text("]")
    }
    return s
}

func isConversionOrInterfaceImplementationMessage(_ message: Message!) -> Bool {
    return message == .class_0_incorrectly_implements_interface_1 || message == .class_0_incorrectly_implements_class_1_Did_you_mean_to_extend_1_and_inherit_its_members_as_a_subclass || message == .conversion_of_type_0_to_type_1_may_be_a_mistake_because_neither_type_sufficiently_overlaps_with_the_other_If_this_was_intentional_convert_the_expression_to_unknown_first || message == .its_instance_type_0_is_not_a_valid_JSX_element || message == .its_return_type_0_is_not_a_valid_JSX_element || message == .its_element_type_0_is_not_a_valid_JSX_element
}

func chainDepth(_ chain: ErrorChain!) -> Int {
    var chain: ErrorChain! = chain
    var depth = 0
    while chain != nil {
        depth += 1
        chain = chain.next
    }
    return depth
}

extension TypeDiscriminator {
    func len() -> Int {
        return props.count
    }

    func name(_ index: Int) -> Text {
        return props[index].name
    }

    func matches(_ index: Int, _ t: Type) -> Bool {
        let propType = c.getTypeOfSymbol(props[index])
        for s in propType.distributed {
            if isRelatedTo(s, t) != .false {
                return true
            }
        }
        return false
    }
}

extension Relater {
    func isRelatedToSimple(_ source: Type, _ target: Type) -> Ternary {
        return isRelatedToEx(source, target, .both, false, nil, .none)
    }

    func isRelatedToWorker(_ source: Type, _ target: Type, _ reportErrors: Bool) -> Ternary {
        return isRelatedToEx(source, target, .both, reportErrors, nil, .none)
    }

    func isRelatedTo(_ source: Type, _ target: Type, _ recursionFlags: RecursionFlags, _ reportErrors: Bool) -> Ternary {
        return isRelatedToEx(source, target, recursionFlags, reportErrors, nil, .none)
    }

    func isRelatedToEx(_ originalSource: Type, _ originalTarget: Type, _ recursionFlags: RecursionFlags, _ reportErrors: Bool, _ headMessage: Message!, _ intersectionState: IntersectionState) -> Ternary {
        if originalSource == originalTarget {
            return .true
        }
        // Before normalization: if `source` is type an object type, and `target` is primitive,
        // skip all the checks we don't need and just return `isSimpleTypeRelatedTo` result
        if originalSource.flags.has(.object) && originalTarget.flags.has(.primitive) {
            if relation === c.comparableRelation && !originalTarget.flags.has(.never) && c.isSimpleTypeRelatedTo(originalTarget, originalSource, relation, nil) || c.isSimpleTypeRelatedTo(originalSource, originalTarget, relation, reportErrors ? reportError : nil) {
                return .true
            }
            if reportErrors {
                reportErrorResults(originalSource, originalTarget, originalSource, originalTarget, headMessage)
            }
            return .false
        }
        if originalTarget.flags.has(.templateLiteral) && relation !== c.identityRelation && c.isDefinitelyNotRelatedToTemplateLiteral(originalSource, originalTarget, relation) {
            if reportErrors {
                let source = c.getNormalizedType(originalSource, false)
                reportErrorResults(originalSource, originalTarget, source, originalTarget, headMessage)
            }
            return .false
        }
        // Normalize the source and target types: Turn fresh literal types into regular literal types,
        // turn deferred type references into regular type references, simplify indexed access and
        // conditional types, and resolve substitution types to either the substitution (on the source
        // side) or the type variable (on the target side).
        let source = c.getNormalizedType(originalSource, false)
        var target = c.getNormalizedType(originalTarget, true)
        if source == target {
            return .true
        }
        if relation === c.identityRelation {
            if source.flags != target.flags {
                return .false
            }
            if source.flags.has(.singleton) {
                return .true
            }
            traceUnionsOrIntersectionsTooLarge(source, target)
            return recursiveTypeRelatedTo(source, target, false, .none, recursionFlags)
        }
        // We fastpath comparing a type parameter to exactly its constraint, as this is _super_ common,
        // and otherwise, for type parameters in large unions, causes us to need to compare the union to itself,
        // as we break down the _target_ union first, _then_ get the source constraint - so for every
        // member of the target, we attempt to find a match in the source. This avoids that in cases where
        // the target is exactly the constraint.
        if source.flags.has(.typeParameter) && c.getConstraintOfType(source) == target {
            return .true
        }
        // See if we're relating a definitely non-nullable type to a union that includes null and/or undefined
        // plus a single non-nullable type. If so, remove null and/or undefined from the target type.
        if source.flags.has(.definitelyNonNullable) && target.flags.has(.union) {
            let types = target.types
            var candidate: Type = .none
            if types.count == 2 && types[0].flags.has(.nullable) {
                candidate = types[1]
            } else if types.count == 3 && types[0].flags.has(.nullable) && types[1].flags.has(.nullable) {
                candidate = types[2]
            }
            if candidate.exists && !candidate.flags.has(.nullable) {
                target = c.getNormalizedType(candidate, true)
                if source == target {
                    return .true
                }
            }
        }
        if relation === c.comparableRelation && !target.flags.has(.never) && c.isSimpleTypeRelatedTo(target, source, relation, nil) || c.isSimpleTypeRelatedTo(source, target, relation, reportErrors ? reportError : nil) {
            return .true
        }
        if source.flags.has(.structuredOrInstantiable) || target.flags.has(.structuredOrInstantiable) {
            let isPerformingExcessPropertyChecks = !intersectionState.has(.target) && isObjectLiteralType(source) && source.objectFlags.has(.freshLiteral)
            if isPerformingExcessPropertyChecks {
                if hasExcessProperties(source, target, reportErrors) {
                    if reportErrors {
                        reportRelationError(headMessage, source, originalTarget.alias.exists ? originalTarget : target)
                    }
                    return .false
                }
            }
            let isPerformingCommonPropertyChecks = (relation !== c.comparableRelation || isUnitType(source)) && !intersectionState.has(.target) && source.flags.has(.primitive | .object | .intersection) && source != c.globalObjectType && target.flags.has(.object | .intersection) && c.isWeakType(target) && (!c.getPropertiesOfType(source).isEmpty || c.typeHasCallOrConstructSignatures(source))
            let isComparingJsxAttributes = source.objectFlags.has(.jsxAttributes)
            if isPerformingCommonPropertyChecks && !c.hasCommonProperties(source, target, isComparingJsxAttributes) {
                if reportErrors {
                    let sourceString = c.typeToString(originalSource.alias.exists ? originalSource : source)
                    let targetString = c.typeToString(originalTarget.alias.exists ? originalTarget : target)
                    let calls = c.getSignaturesOfType(source, .call)
                    let constructs = c.getSignaturesOfType(source, .construct)
                    if !calls.isEmpty && isRelatedTo(c.getReturnTypeOfSignature(calls[0]), target, .source, false) != .false || !constructs.isEmpty && isRelatedTo(c.getReturnTypeOfSignature(constructs[0]), target, .source, false) != .false {
                        reportError(.value_of_type_0_has_no_properties_in_common_with_type_1_Did_you_mean_to_call_it, [.string(sourceString), .string(targetString)])
                    } else {
                        reportError(.type_0_has_no_properties_in_common_with_type_1, [.string(sourceString), .string(targetString)])
                    }
                }
                return .false
            }
            traceUnionsOrIntersectionsTooLarge(source, target)
            let skipCaching = source.flags.has(.union) && source.types.count < 4 && !target.flags.has(.union) || target.flags.has(.union) && target.types.count < 4 && !source.flags.has(.structuredOrInstantiable)
            var result: Ternary = 0
            if skipCaching {
                result = unionOrIntersectionRelatedTo(source, target, reportErrors, intersectionState)
            } else {
                result = recursiveTypeRelatedTo(source, target, reportErrors, intersectionState, recursionFlags)
            }
            if result != .false {
                return result
            }
        }
        if reportErrors {
            reportErrorResults(originalSource, originalTarget, source, target, headMessage)
        }
        return .false
    }

    func hasExcessProperties(_ source: Type, _ target: Type, _ reportErrors: Bool) -> Bool {
        if !isExcessPropertyCheckTarget(target) || !c.noImplicitAny && target.objectFlags.has(.jsLiteral) {
            // Disable excess property checks on JS literals to simulate having an implicit "index signature" - but only outside of noImplicitAny
            return false
        }
        let isComparingJsxAttributes = source.objectFlags.has(.jsxAttributes)
        if (relation === c.assignableRelation || relation === c.comparableRelation) && (c.isTypeSubsetOf(c.globalObjectType, target) || (!isComparingJsxAttributes && c.isEmptyObjectType(target))) {
            return false
        }
        var reducedTarget = target
        var checkTypes: Slice<Type> = .none
        if target.flags.has(.union) {
            reducedTarget = c.findMatchingDiscriminantType(source, target, isRelatedToSimple)
            if reducedTarget.isNone {
                reducedTarget = c.filterPrimitivesIfContainsNonPrimitive(target)
            }
            checkTypes = reducedTarget.distributed
        }
        for prop in c.getPropertiesOfType(source) {
            if shouldCheckAsExcessProperty(prop, source.symbol) && !isIgnoredJsxProperty(source, prop) {
                if !c.isKnownProperty(reducedTarget, prop.name, isComparingJsxAttributes) {
                    if reportErrors {
                        // Report error in terms of object types in the target as those are the only ones
                        // we check in isKnownProperty.
                        let errorTarget = c.filterType(reducedTarget, isExcessPropertyCheckTarget)
                        // We know *exactly* where things went wrong when comparing the types.
                        // Use this property as the error node as this will be more helpful in
                        // reasoning about what went wrong.
                        if errorNode.isNone {
                            fatalError("No errorNode in hasExcessProperties")
                        }
                        if errorNode.kind == .jsxAttributes || isJsxOpeningLikeElement(errorNode) || isJsxOpeningLikeElement(errorNode.parent) {
                            // JsxAttributes has an object-literal flag and undergo same type-assignablity check as normal object-literal.
                            // However, using an object-literal error message will be very confusing to the users so we give different a message.
                            if prop.valueDeclaration.exists && prop.valueDeclaration.kind == .jsxAttribute && errorNode.sourceFile == prop.valueDeclaration.name.sourceFile {
                                // Note that extraneous children (as in `<NoChild>extra</NoChild>`) don't pass this check,
                                // since `children` is a Kind.PropertySignature instead of a Kind.JsxAttribute.
                                errorNode = prop.valueDeclaration.name
                            }
                            let propName = c.symbolToString(prop)
                            let suggestionSymbol = c.getSuggestedSymbolForNonexistentJSXAttribute(propName, errorTarget)
                            if suggestionSymbol.exists {
                                reportError(.property_0_does_not_exist_on_type_1_Did_you_mean_2, [.string(propName), .string(c.typeToString(errorTarget)), .string(c.symbolToString(suggestionSymbol))])
                            } else {
                                reportError(.property_0_does_not_exist_on_type_1, [.string(propName), .string(c.typeToString(errorTarget))])
                            }
                        } else {
                            // use the property's value declaration if the property is assigned inside the literal itself
                            var objectLiteralDeclaration: Node = .none
                            if source.symbol.exists {
                                objectLiteralDeclaration = source.symbol.declarationList.first
                            }
                            var suggestion: Text = .none
                            if (prop.valueDeclaration.exists && isObjectLiteralElement(prop.valueDeclaration) && findAncestor(prop.valueDeclaration, { d in d == objectLiteralDeclaration }).exists && objectLiteralDeclaration.sourceFile == errorNode.sourceFile) {
                                let name = prop.valueDeclaration.name
                                errorNode = name
                                if name.kind == .identifier {
                                    suggestion = c.getSuggestionForNonexistentProperty(name.text, errorTarget)
                                }
                            }
                            if !suggestion.isEmpty {
                                reportError(.object_literal_may_only_specify_known_properties_but_0_does_not_exist_in_type_1_Did_you_mean_to_write_2, [.string(c.symbolToString(prop)), .string(c.typeToString(errorTarget)), .string(suggestion)])
                            } else {
                                reportError(.object_literal_may_only_specify_known_properties_and_0_does_not_exist_in_type_1, [.string(c.symbolToString(prop)), .string(c.typeToString(errorTarget))])
                            }
                        }
                    }
                    return true
                }
                if checkTypes.exists && isRelatedTo(c.getTypeOfSymbol(prop), c.getTypeOfPropertyInTypes(checkTypes, prop.name), .both, reportErrors) == .false {
                    if reportErrors {
                        reportError(.types_of_property_0_are_incompatible, [.string(c.symbolToString(prop))])
                    }
                    return true
                }
            }
        }
        return false
    }

    func unionOrIntersectionRelatedTo(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        var source = source
        // Note that these checks are specifically ordered to produce correct results. In particular,
        // we need to deconstruct unions before intersections (because unions are always at the top),
        // and we need to handle "each" relations before "some" relations for the same kind of type.
        if source.flags.has(.union) {
            if target.flags.has(.union) {
                // Intersections of union types are normalized into unions of intersection types, and such normalized
                // unions can get very large and expensive to relate. The following fast path checks if the source union
                // originated in an intersection. If so, and if that intersection contains the target type, then we know
                // the result to be true (for any two types A and B, A & B is related to both A and B).
                let sourceOrigin = source.origin
                if sourceOrigin.exists && sourceOrigin.flags.has(.intersection) && target.alias.exists && sourceOrigin.types.contains(target) {
                    return .true
                }
                // Similarly, in unions of unions the we preserve the original list of unions. This original list is often
                // much shorter than the normalized result, so we scan it in the following fast path.
                let targetOrigin = target.origin
                if targetOrigin.exists && targetOrigin.flags.has(.union) && source.alias.exists && targetOrigin.types.contains(source) {
                    return .true
                }
            }
            if relation === c.comparableRelation {
                return someTypeRelatedToType(source, target, reportErrors && !source.flags.has(.primitive), intersectionState)
            }
            return eachTypeRelatedToType(source, target, reportErrors && !source.flags.has(.primitive), intersectionState)
        }
        if target.flags.has(.union) {
            return typeRelatedToSomeType(c.getRegularTypeOfObjectLiteral(source), target, reportErrors && !source.flags.has(.primitive) && !target.flags.has(.primitive), intersectionState)
        }
        if target.flags.has(.intersection) {
            return typeRelatedToEachType(source, target, reportErrors, .target)
        }
        // Source is an intersection. For the comparable relation, if the target is a primitive type we hoist the
        // constraints of all non-primitive types in the source into a new intersection. We do this because the
        // intersection may further constrain the constraints of the non-primitive types. For example, given a type
        // parameter 'T extends 1 | 2', the intersection 'T & 1' should be reduced to '1' such that it doesn't
        // appear to be comparable to '2'.
        if relation === c.comparableRelation && target.flags.has(.primitive) {
            let constraints = source.types.sameMapped({ (t: Type) -> Type in
                if t.flags.has(.instantiable) {
                    let constraint = c.getBaseConstraintOfType(t)
                    if constraint.exists {
                        return constraint
                    }
                    return c.unknownType
                }
                return t
            })
            if !same(constraints, source.types) {
                source = c.getIntersectionType(constraints)
                if source.flags.has(.never) {
                    return .false
                }
                if !source.flags.has(.intersection) {
                    let result = isRelatedTo(source, target, .source, false)
                    if result != .false {
                        return result
                    }
                    return isRelatedTo(target, source, .source, false)
                }
            }
        }
        // Check to see if any constituents of the intersection are immediately related to the target.
        // Don't report errors though. Elaborating on whether a source constituent is related to the target is
        // not actually useful and leads to some confusing error messages. Instead, we rely on the caller
        // checking whether the full intersection viewed as an object is related to the target.
        return someTypeRelatedToType(source, target, false, .source)
    }

    func someTypeRelatedToType(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        let sourceTypes = source.types
        if source.flags.has(.union) && containsType(sourceTypes, target) {
            return .true
        }
        for (i, t) in sourceTypes.enumerated() {
            let related = isRelatedToEx(t, target, .source, reportErrors && i == sourceTypes.count - 1, nil, intersectionState)
            if related != .false {
                return related
            }
        }
        return .false
    }

    func eachTypeRelatedToType(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        var result = Ternary.true
        let sourceTypes = source.types
        // We strip `undefined` from the target if the `source` trivially doesn't contain it for our correspondence-checking fastpath
        // since `undefined` is frequently added by optionality and would otherwise spoil a potentially useful correspondence
        let strippedTarget = getUndefinedStrippedTargetIfNeeded(source, target)
        var strippedTypes: Slice<Type> = .none
        if strippedTarget.flags.has(.union) {
            strippedTypes = strippedTarget.types
        }
        for (i, sourceType) in sourceTypes.enumerated() {
            if strippedTarget.flags.has(.union) && sourceTypes.count >= strippedTypes.count && sourceTypes.count % strippedTypes.count == 0 {
                // many unions are mappings of one another; in such cases, simply comparing members at the same index can shortcut the comparison
                // such unions will have identical lengths, and their corresponding elements will match up. Another common scenario is where a large
                // union has a union of objects intersected with it. In such cases, if the input was, eg `("a" | "b" | "c") & (string | boolean | {} | {whatever})`,
                // the result will have the structure `"a" | "b" | "c" | "a" & {} | "b" & {} | "c" & {} | "a" & {whatever} | "b" & {whatever} | "c" & {whatever}`
                // - the resulting union has a length which is a multiple of the original union, and the elements correspond modulo the length of the original union
                let related = isRelatedToEx(sourceType, strippedTypes[i % strippedTypes.count], .both, false, nil, intersectionState)
                if related != .false {
                    result &= related
                    continue
                }
            }
            let related = isRelatedToEx(sourceType, target, .source, reportErrors, nil, intersectionState)
            if related == .false {
                return .false
            }
            result &= related
        }
        return result
    }

    func getUndefinedStrippedTargetIfNeeded(_ source: Type, _ target: Type) -> Type {
        if source.flags.has(.union) && target.flags.has(.union) && !source.types[0].flags.has(.undefined) && target.types[0].flags.has(.undefined) {
            return c.extractTypesOfKind(target, ~.undefined)
        }
        return target
    }

    func typeRelatedToSomeType(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        let targetTypes = target.types
        if target.flags.has(.union) {
            if containsType(targetTypes, source) {
                return .true
            }
            if relation !== c.comparableRelation && target.objectFlags.has(.primitiveUnion) && !source.flags.has(.enumLiteral) && (source.flags.has(.stringLiteral | .booleanLiteral | .bigIntLiteral) || (relation === c.subtypeRelation || relation === c.strictSubtypeRelation) && source.flags.has(.numberLiteral)) {
                // When relating a literal type to a union of primitive types, we know the relation is false unless
                // the union contains the base primitive type or the literal type in one of its fresh/regular forms.
                // We exclude numeric literals for non-subtype relations because numeric literals are assignable to
                // numeric enum literals with the same value. Similarly, we exclude enum literal types because
                // identically named enum types are related (see isEnumTypeRelatedTo). We exclude the comparable
                // relation in entirety because it needs to be checked in both directions.
                var alternateForm: Type = .none
                if source == source.regularType {
                    alternateForm = source.freshType
                } else {
                    alternateForm = source.regularType
                }
                var primitive: Type = .none
                if source.flags.has(.stringLiteral) {
                    primitive = c.stringType
                } else if source.flags.has(.numberLiteral) {
                    primitive = c.numberType
                } else if source.flags.has(.bigIntLiteral) {
                    primitive = c.bigintType
                }
                if primitive.exists && containsType(targetTypes, primitive) || alternateForm.exists && containsType(targetTypes, alternateForm) {
                    return .true
                }
                return .false
            }
            let match = c.getMatchingUnionConstituentForType(target, source)
            if match.exists {
                let related = isRelatedToEx(source, match, .target, false, nil, intersectionState)
                if related != .false {
                    return related
                }
            }
        }
        for t in targetTypes {
            let related = isRelatedToEx(source, t, .target, false, nil, intersectionState)
            if related != .false {
                return related
            }
        }
        if reportErrors {
            // Elaborate only if we can find a best matching type in the target union
            let bestMatchingType = c.getBestMatchingType(source, target, isRelatedToSimple)
            if bestMatchingType.exists {
                isRelatedToEx(source, bestMatchingType, .target, true, nil, intersectionState)
            }
        }
        return .false
    }

    func typeRelatedToEachType(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        var result = Ternary.true
        let targetTypes = target.types
        for targetType in targetTypes {
            let related = isRelatedToEx(source, targetType, .target, reportErrors, nil, intersectionState)
            if related == .false {
                return .false
            }
            result &= related
        }
        return result
    }

    func eachTypeRelatedToSomeType(_ source: Type, _ target: Type) -> Ternary {
        var result = Ternary.true
        let sourceTypes = source.types
        for sourceType in sourceTypes {
            let related = typeRelatedToSomeType(sourceType, target, false, .none)
            if related == .false {
                return .false
            }
            result &= related
        }
        return result
    }

    // Determine if possibly recursive types are related. First, check if the result is already available in the global cache.
    // Second, check if we have already started a comparison of the given two types in which case we assume the result to be true.
    // Third, check if both types are part of deeply nested chains of generic type instantiations and if so assume the types are
    // equal and infinitely expanding. Fourth, if we have reached a depth of 100 nested comparisons, assume we have runaway recursion
    // and issue an error. Otherwise, actually compare the structure of the two types.
    func recursiveTypeRelatedTo(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState, _ recursionFlags: RecursionFlags) -> Ternary {
        if overflow {
            // Note that stack depth overflows can cause _any_ relation involving structured types to become false, so it is
            // important to have well-defined behavior even in cases that shouldn't normally occur.
            return .false
        }
        let (id, constrained) = getRelationKey(source, target, intersectionState, relation === c.identityRelation, false)
        if case let entry = relation.get(id), entry != .none {
            if reportErrors && entry.has(.failed) && !entry.has(.overflow) {
                // We are elaborating errors and the cached result is a failure not due to a comparison overflow,
                // so we will do the comparison again to generate an error message.
            } else {
                c.reliabilityFlags |= entry & (.reportsUnmeasurable | .reportsUnreliable)
                if reportErrors && entry.has(.overflow) {
                    reportError(.excessive_complexity_comparing_types_0_and_1, [.string(c.typeToString(source)), .string(c.typeToString(target))])
                }
                if entry.has(.succeeded) {
                    return .true
                }
                return .false
            }
        }
        if relationCount <= 0 {
            overflow = true
            return .false
        }
        // If source and target are already being compared, consider them related with assumptions
        if maybeKeysSet.contains(id) {
            return .maybe
        }
        // A constrained key indicates that we have type references that reference constrained
        // type parameters. For such keys we also check against the key we would have gotten if all type parameters
        // were unconstrained.
        if constrained {
            let (broadestEquivalentId, _) = getRelationKey(source, target, intersectionState, relation === c.identityRelation, true)
            if maybeKeysSet.contains(broadestEquivalentId) {
                return .maybe
            }
        }
        if sourceStack.count == 100 || targetStack.count == 100 {
            // We stop relating if we reach 100 levels of nesting. This is a backstop to catch infinite recursion
            // that wasn't caught by isDeeplyNestedType. It will also stop relating types that truly are over 100
            // levels deep, but those are exceedingly rare.
            return .maybe
        }
        let maybeStart = maybeKeys.count
        maybeKeys.append(id)
        maybeKeysSet.insert(id)
        let saveExpandingFlags = expandingFlags
        if recursionFlags.has(.source) {
            sourceStack.append(source)
            if !expandingFlags.has(.source) && c.isDeeplyNestedType(source, sourceStack, 3) {
                expandingFlags |= .source
            }
        }
        if recursionFlags.has(.target) {
            targetStack.append(target)
            if !expandingFlags.has(.target) && c.isDeeplyNestedType(target, targetStack, 3) {
                expandingFlags |= .target
            }
        }
        let saveReliabilityFlags = c.reliabilityFlags
        c.reliabilityFlags = .none
        var result: Ternary = 0
        if expandingFlags == .both {
            result = .maybe
        } else {
            result = structuredTypeRelatedTo(source, target, reportErrors, intersectionState)
        }
        let propagatingVarianceFlags = c.reliabilityFlags
        c.reliabilityFlags |= saveReliabilityFlags
        if recursionFlags.has(.source) {
            sourceStack = sourceStack.prefix(sourceStack.count - 1)
        }
        if recursionFlags.has(.target) {
            targetStack = targetStack.prefix(targetStack.count - 1)
        }
        expandingFlags = saveExpandingFlags
        if result != .false {
            if result == .true || (sourceStack.isEmpty && targetStack.isEmpty) {
                if result == .true || result == .maybe {
                    // If result is definitely true, record all maybe keys as having succeeded. Also, record Ternary.Maybe
                    // results as having succeeded once we reach depth 0, but never record Ternary.Unknown results.
                    resetMaybeStack(maybeStart, propagatingVarianceFlags, true)
                } else {
                    resetMaybeStack(maybeStart, propagatingVarianceFlags, false)
                }
            }
            // Note: it's intentional that we don't reset in the else case;
            // we leave them on the stack such that when we hit depth zero
            // above, we can report all of them as successful.
        } else {
            // A false result goes straight into global cache (when something is false under
            // assumptions it will also be false without assumptions)
            relation.set(id, .failed | propagatingVarianceFlags)
            relationCount -= 1
            resetMaybeStack(maybeStart, propagatingVarianceFlags, false)
        }
        return result
    }

    func resetMaybeStack(_ maybeStart: Int, _ propagatingVarianceFlags: RelationComparisonResult, _ markAllAsSucceeded: Bool) {
        var i = maybeStart
        while i < maybeKeys.count {
            maybeKeysSet.remove(maybeKeys[i])
            if markAllAsSucceeded {
                relation.set(maybeKeys[i], .succeeded | propagatingVarianceFlags)
                relationCount -= 1
            }
            i += 1
        }
        maybeKeys = maybeKeys.prefix(maybeStart)
    }

    func getErrorState() -> ErrorState {
        return ErrorState(errorChain: errorChain, relatedInfo: relatedInfo)
    }

    func restoreErrorState(_ e: ErrorState) {
        errorChain = e.errorChain
        relatedInfo = e.relatedInfo
    }

    func structuredTypeRelatedTo(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        let saveErrorState = getErrorState()
        var result = structuredTypeRelatedToWorker(source, target, reportErrors, intersectionState)
        if relation !== c.identityRelation {
            // The combined constraint of an intersection type is the intersection of the constraints of
            // the constituents. When an intersection type contains instantiable types with union type
            // constraints, there are situations where we need to examine the combined constraint. One is
            // when the target is a union type. Another is when the intersection contains types belonging
            // to one of the disjoint domains. For example, given type variables T and U, each with the
            // constraint 'string | number', the combined constraint of 'T & U' is 'string | number' and
            // we need to check this constraint against a union on the target side. Also, given a type
            // variable V constrained to 'string | number', 'V & number' has a combined constraint of
            // 'string & number | number & number' which reduces to just 'number'.
            // This also handles type parameters, as a type parameter with a union constraint compared against a union
            // needs to have its constraint hoisted into an intersection with said type parameter, this way
            // the type param can be compared with itself in the target (with the influence of its constraint to match other parts)
            // For example, if `T extends 1 | 2` and `U extends 2 | 3` and we compare `T & U` to `T & U & (1 | 2 | 3)`
            if result == .false && (source.flags.has(.intersection) || source.flags.has(.typeParameter) && target.flags.has(.union)) {
                var sourceTypes: Slice<Type> = .none
                if source.flags.has(.intersection) {
                    sourceTypes = source.types
                } else {
                    sourceTypes = .of(source)
                }
                let constraint = c.getEffectiveConstraintOfIntersection(sourceTypes, target.flags.has(.union))
                if constraint.exists && everyType(constraint, { c in c != source }) {
                    // TODO: Stack errors so we get a pyramid for the "normal" comparison above, _and_ a second for this
                    result = isRelatedToEx(constraint, target, .source, false, nil, intersectionState)
                }
            }
            if result != .false && !intersectionState.has(.target) && target.flags.has(.intersection) && !c.isGenericObjectType(target) && source.flags.has(.object | .intersection) {
                // When the target is an intersection we need an extra property check in order to detect nested excess
                // properties and nested weak types. The following are motivating examples that all should be errors, but
                // aren't without this extra property check:
                //
                //   let obj: { a: { x: string } } & { c: number } = { a: { x: 'hello', y: 2 }, c: 5 };  // Nested excess property
                //
                //   declare let wrong: { a: { y: string } };
                //   let weak: { a?: { x?: number } } & { c?: string } = wrong;  // Nested weak object type
                //
                result &= propertiesRelatedTo(source, target, reportErrors, HandleSet<Text>.make(), false, .none)
                if result != .false && isObjectLiteralType(source) && source.objectFlags.has(.freshLiteral) {
                    result &= indexSignaturesRelatedTo(source, target, false, reportErrors, .none)
                }
            } else if result != .false && c.isNonGenericObjectType(target) && !c.isArrayOrTupleType(target) && isSourceIntersectionNeedingExtraCheck(source, target) {
                // When the source is an intersection we need an extra check of any optional properties in the target to
                // detect possible mismatched property types. For example:
                //
                //   function foo<T extends object>(x: { a?: string }, y: T & { a: boolean }) {
                //     x = y;  // Mismatched property in source intersection
                //   }
                //
                result &= propertiesRelatedTo(source, target, reportErrors, HandleSet<Text>.make(), true, intersectionState)
            }
        }
        if result != .false {
            restoreErrorState(saveErrorState)
        }
        return result
    }

    func isSourceIntersectionNeedingExtraCheck(_ source: Type, _ target: Type) -> Bool {
        return source.flags.has(.intersection) && c.getApparentType(source).flags.has(.structuredType) && !source.types.some({ t in t == target || t.objectFlags.has(.nonInferrableType) })
    }

    // relateVariances relates type arguments according to the given variances. The boolean result
    // reports whether the returned Ternary is final; otherwise a structural comparison should follow.
    func relateVariances(_ sourceTypeArguments: Slice<Type>, _ targetTypeArguments: Slice<Type>, _ variances: Slice<VarianceFlags>, _ reportErrors: Bool, _ intersectionState: IntersectionState, _ saveErrorState: ErrorState, _ varianceCheckFailed: Out<Bool>!, _ originalErrorChain: Out<ErrorChain>!) -> (Ternary, Bool) {
        if case let result = typeArgumentsRelatedTo(sourceTypeArguments, targetTypeArguments, variances, reportErrors, intersectionState), result != .false {
            return (result, true)
        }
        if variances.some({ v in v.has(.allowsStructuralFallback) }) {
            // If some type parameter was `Unmeasurable` or `Unreliable`, and we couldn't pass by assuming it was identical, then we
            // have to allow a structural fallback check
            // We elide the variance-based error elaborations, since those might not be too helpful, since we'll potentially
            // be assuming identity of the type parameter.
            originalErrorChain.value = nil
            restoreErrorState(saveErrorState)
            return (.false, false)
        }
        let allowStructuralFallback = c.hasCovariantVoidArgument(targetTypeArguments, variances)
        varianceCheckFailed.value = !allowStructuralFallback
        // The type arguments did not relate appropriately, but it may be because we have no variance
        // information (in which case typeArgumentsRelatedTo defaulted to covariance for all type
        // arguments). It might also be the case that the target type has a 'void' type argument for
        // a covariant type parameter that is only used in return positions within the generic type
        // (in which case any type argument is permitted on the source side). In those cases we proceed
        // with a structural comparison. Otherwise, we know for certain the instantiations aren't
        // related and we can return here.
        if !variances.isEmpty && !allowStructuralFallback {
            // In some cases generic types that are covariant in regular type checking mode become
            // invariant in --strictFunctionTypes mode because one or more type parameters are used in
            // both co- and contravariant positions. In order to make it easier to diagnose *why* such
            // types are invariant, if any of the type parameters are invariant we reset the reported
            // errors and instead force a structural comparison (which will include elaborations that
            // reveal the reason).
            // We can switch on `reportErrors` here, since varianceCheckFailed guarantees we return `False`,
            // we can return `False` early here to skip calculating the structural error message we don't need.
            if varianceCheckFailed.value && !(reportErrors && variances.some({ v in (v & .varianceMask) == .invariant })) {
                return (.false, true)
            }
            // We remember the original error information so we can restore it in case the structural
            // comparison unexpectedly succeeds. This can happen when the structural comparison result
            // is a Ternary.Maybe for example caused by the recursion depth limiter.
            originalErrorChain.value = errorChain
            restoreErrorState(saveErrorState)
        }
        return (.false, false)
    }

    func structuredTypeRelatedToWorker(_ source: Type, _ target: Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        var source = source
        var result: Ternary = 0
        let varianceCheckFailed = Out<Bool>(false)
        let originalErrorChain = Out<ErrorChain>(nil)
        let saveErrorState = getErrorState()
        if relation === c.identityRelation {
            // We've already checked that source.flags and target.flags are identical
            if source.flags.has(.unionOrIntersection) {
                var result = eachTypeRelatedToSomeType(source, target)
                if result != .false {
                    result &= eachTypeRelatedToSomeType(target, source)
                }
                return result
            } else if source.flags.has(.index) {
                return isRelatedTo(source.target, target.target, .both, false)
            } else if source.flags.has(.indexedAccess) {
                result = isRelatedTo(source.objectType, target.objectType, .both, false)
                if result != .false {
                    result &= isRelatedTo(source.indexType, target.indexType, .both, false)
                    if result != .false {
                        return result
                    }
                }
            } else if source.flags.has(.conditional) {
                if source.root.isDistributive == target.root.isDistributive {
                    let s = c.getNonDistributedConditionalType(source)
                    let t = c.getNonDistributedConditionalType(target)
                    result = isRelatedTo(s.checkType, t.checkType, .both, false)
                    if result != .false {
                        result &= isRelatedTo(s.extendsType, t.extendsType, .both, false)
                        if result != .false {
                            result &= isRelatedTo(c.getTrueTypeFromConditionalType(s), c.getTrueTypeFromConditionalType(t), .both, false)
                            if result != .false {
                                result &= isRelatedTo(c.getFalseTypeFromConditionalType(s), c.getFalseTypeFromConditionalType(t), .both, false)
                                if result != .false {
                                    return result
                                }
                            }
                        }
                    }
                }
            } else if source.flags.has(.substitution) {
                result = isRelatedTo(source.baseType, target.baseType, .both, false)
                if result != .false {
                    result &= isRelatedTo(source.substitutionConstraint, target.substitutionConstraint, .both, false)
                    if result != .false {
                        return result
                    }
                }
            } else if source.flags.has(.templateLiteral) {
                if source.texts.elementsEqual(target.texts) {
                    result = .true
                    for (i, sourceType) in source.types.enumerated() {
                        let targetType = target.types[i]
                        result &= isRelatedTo(sourceType, targetType, .both, false)
                        if result == .false {
                            return result
                        }
                    }
                    return result
                }
            } else if source.flags.has(.stringMapping) {
                if source.symbol == target.symbol {
                    return isRelatedTo(source.target, target.target, .both, false)
                }
            }
            if !source.flags.has(.object) {
                return .false
            }
        } else if source.flags.has(.unionOrIntersection) || target.flags.has(.unionOrIntersection) {
            result = unionOrIntersectionRelatedTo(source, target, reportErrors, intersectionState)
            if result != .false {
                return result
            }
            // The ordered decomposition above doesn't handle all cases. Specifically, we also need to handle:
            // Source is instantiable (e.g. source has union or intersection constraint).
            // Source is an object, target is a union (e.g. { a, b: boolean } <=> { a, b: true } | { a, b: false }).
            // Source is an intersection, target is an object (e.g. { a } & { b } <=> { a, b }).
            // Source is an intersection, target is a union (e.g. { a } & { b: boolean } <=> { a, b: true } | { a, b: false }).
            // Source is an intersection, target instantiable (e.g. string & { tag } <=> T["a"] constrained to string & { tag }).
            if !(source.flags.has(.instantiable) || source.flags.has(.object) && target.flags.has(.union) || source.flags.has(.intersection) && target.flags.has(.object | .union | .instantiable)) {
                return .false
            }
        }
        // We limit alias variance probing to only object and conditional types since their alias behavior
        // is more predictable than other, interned types, which may or may not have an alias depending on
        // the order in which things were checked.
        if source.flags.has(.object | .conditional) && source.alias.exists && !source.alias.typeArguments.isEmpty && target.alias.exists && source.alias.symbol == target.alias.symbol && !(c.isMarkerType(source) || c.isMarkerType(target)) {
            let variances = c.getAliasVariances(source.alias.symbol)
            if variances.isEmpty {
                return .unknown
            }
            let params = c.typeAliasLinks.get(source.alias.symbol).typeParameters
            let minParams = c.getMinTypeArgumentCount(params)
            let nodeIsInJsFile = source.alias.symbol.valueDeclaration.isInJavaScriptFile
            let sourceTypes = c.fillMissingTypeArguments(source.alias.typeArguments, params, minParams, nodeIsInJsFile)
            let targetTypes = c.fillMissingTypeArguments(target.alias.typeArguments, params, minParams, nodeIsInJsFile)
            let (varianceResult, ok) = relateVariances(sourceTypes, targetTypes, variances, reportErrors, intersectionState, saveErrorState, varianceCheckFailed, originalErrorChain)
            if ok {
                return varianceResult
            }
        }
        // For a generic type T and a type U that is assignable to T, [...U] is assignable to T, U is assignable to readonly [...T],
        // and U is assignable to [...T] when U is constrained to a mutable array or tuple type.
        if isSingleElementGenericTupleType(source) && !source.targetTupleType.isReadonlyTuple {
            result = isRelatedTo(c.getTypeArguments(source)[0], target, .source, false)
            if result != .false {
                return result
            }
        }
        if isSingleElementGenericTupleType(target) && (target.targetTupleType.isReadonlyTuple || c.isMutableArrayOrTuple(c.getBaseConstraintOrType(source))) {
            result = isRelatedTo(source, c.getTypeArguments(target)[0], .target, false)
            if result != .false {
                return result
            }
        }
        if target.flags.has(.typeParameter) {
            // A source type { [P in Q]: X } is related to a target type T if keyof T is related to Q and X is related to T[Q].
            if source.objectFlags.has(.mapped) && source.declaration.nameType.isNone && isRelatedTo(c.getIndexType(target), c.getConstraintTypeFromMappedType(source), .both, false) != .false {
                if !getMappedTypeModifiers(source).has(.includeOptional) {
                    let templateType = c.getTemplateTypeFromMappedType(source)
                    let indexedAccessType = c.getIndexedAccessType(target, c.getTypeParameterFromMappedType(source))
                    result = isRelatedTo(templateType, indexedAccessType, .both, reportErrors)
                    if result != .false {
                        return result
                    }
                }
            }
            if relation === c.comparableRelation && source.flags.has(.typeParameter) {
                // This is a carve-out in comparability to essentially forbid comparing a type parameter with another type parameter
                // unless one extends the other. (Remember: comparability is mostly bidirectional!)
                if case let constraint = c.getConstraintOfTypeParameter(source), constraint.exists, someType(constraint, { c in c.flags.has(.typeParameter) }) {
                    return isRelatedTo(constraint, target, .source, false)
                }
                return .false
            }
        } else if target.flags.has(.indexedAccess) {
            if source.flags.has(.indexedAccess) {
                // Relate components directly before falling back to constraint relationships
                // A type S[K] is related to a type T[J] if S is related to T and K is related to J.
                result = isRelatedTo(source.objectType, target.objectType, .both, reportErrors)
                if result != .false {
                    result &= isRelatedTo(source.indexType, target.indexType, .both, reportErrors)
                }
                if result != .false {
                    return result
                }
                if reportErrors {
                    originalErrorChain.value = errorChain
                }
            }
            // A type S is related to a type T[K] if S is related to C, where C is the base
            // constraint of T[K] for writing.
            if relation === c.assignableRelation || relation === c.comparableRelation {
                let objectType = target.objectType
                let indexType = target.indexType
                let baseObjectType = c.getBaseConstraintOrType(objectType)
                let baseIndexType = c.getBaseConstraintOrType(indexType)
                if !c.isGenericObjectType(baseObjectType) && !c.isGenericIndexType(baseIndexType) {
                    let accessFlags: AccessFlags = AccessFlags.writing | (baseObjectType != objectType ? .noIndexSignatures : .none)
                    let constraint = c.getIndexedAccessTypeOrUndefined(baseObjectType, baseIndexType, accessFlags, .none, .none)
                    if constraint.exists {
                        if reportErrors && originalErrorChain.value != nil {
                            // create a new chain for the constraint error
                            restoreErrorState(saveErrorState)
                        }
                        result = isRelatedToEx(source, constraint, .target, reportErrors, nil, intersectionState)
                        if result != .false {
                            return result
                        }
                        // prefer the shorter chain of the constraint comparison chain, and the direct comparison chain
                        if reportErrors && originalErrorChain.value != nil && errorChain != nil {
                            if chainDepth(originalErrorChain.value) <= chainDepth(errorChain) {
                                errorChain = originalErrorChain.value
                            }
                        }
                    }
                }
            }
            if reportErrors {
                originalErrorChain.value = nil
            }
        } else if target.flags.has(.index) {
            let targetType = target.target
            // A keyof S is related to a keyof T if T is related to S.
            if source.flags.has(.index) {
                result = isRelatedTo(targetType, source.target, .both, false)
                if result != .false {
                    return result
                }
            }
            if isTupleType(targetType) {
                // An index type can have a tuple type target when the tuple type contains variadic elements.
                // Check if the source is related to the known keys of the tuple type.
                result = isRelatedTo(source, c.getKnownKeysOfTupleType(targetType), .target, reportErrors)
                if result != .false {
                    return result
                }
            } else {
                // A type S is assignable to keyof T if S is assignable to keyof C, where C is the
                // simplified form of T or, if T doesn't simplify, the constraint of T.
                let constraint = c.getSimplifiedTypeOrConstraint(targetType)
                if constraint.exists {
                    // We require Ternary.True here such that circular constraints don't cause
                    // false positives. For example, given 'T extends { [K in keyof T]: string }',
                    // 'keyof T' has itself as its constraint and produces a Ternary.Maybe when
                    // related to other types.
                    if isRelatedTo(source, c.getIndexTypeEx(constraint, target.indexFlags | .noReducibleCheck), .target, reportErrors) == .true {
                        return .true
                    }
                } else if c.isGenericMappedType(targetType) {
                    // generic mapped types that don't simplify or have a constraint still have a very simple set of keys we can compare against
                    // - their nameType or constraintType.
                    // In many ways, this comparison is a deferred version of what `getIndexTypeForMappedType` does to actually resolve the keys for _non_-generic types
                    let nameType = c.getNameTypeFromMappedType(targetType)
                    let constraintType = c.getConstraintTypeFromMappedType(targetType)
                    var targetKeys: Type = .none
                    if nameType.exists && c.isMappedTypeWithKeyofConstraintDeclaration(targetType) {
                        // we need to get the apparent mappings and union them with the generic mappings, since some properties may be
                        // missing from the `constraintType` which will otherwise be mapped in the object
                        let mappedKeys = c.getApparentMappedTypeKeys(nameType, targetType)
                        // We still need to include the non-apparent (and thus still generic) keys in the target side of the comparison (in case they're in the source side)
                        targetKeys = c.getUnionType(.of(mappedKeys, nameType))
                    } else if nameType.exists {
                        targetKeys = nameType
                    } else {
                        targetKeys = constraintType
                    }
                    if isRelatedTo(source, targetKeys, .target, reportErrors) == .true {
                        return .true
                    }
                }
            }
        } else if target.flags.has(.conditional) {
            // If we reach 10 levels of nesting for the same conditional type, assume it is an infinitely expanding recursive
            // conditional type and bail out with a Ternary.Maybe result.
            if c.isDeeplyNestedType(target, targetStack, 10) {
                return .maybe
            }
            let c = target
            // We check for a relationship to a conditional type target only when the conditional type has no
            // 'infer' positions, is not distributive or is distributive but doesn't reference the check type
            // parameter in either of the result types, and the source isn't an instantiation of the same
            // conditional type (as happens when computing variance).
            if c.root.inferTypeParameters.isNone && !self.c.isDistributionDependent(c.root) && !(source.flags.has(.conditional) && source.root == c.root) {
                // Check if the conditional is always true or always false but still deferred for distribution purposes.
                let skipTrue = !self.c.isTypeAssignableTo(self.c.getPermissiveInstantiation(c.checkType), self.c.getPermissiveInstantiation(c.extendsType))
                let skipFalse = !skipTrue && self.c.isTypeAssignableTo(self.c.getRestrictiveInstantiation(c.checkType), self.c.getRestrictiveInstantiation(c.extendsType))
                // TODO: Find a nice way to include potential conditional type breakdowns in error output, if they seem good (they usually don't)
                if skipTrue {
                    result = .true
                } else {
                    result = isRelatedToEx(source, self.c.getTrueTypeFromConditionalType(target), .target, false, nil, intersectionState)
                }
                if result != .false {
                    if skipFalse {
                        result &= .true
                    } else {
                        result &= isRelatedToEx(source, self.c.getFalseTypeFromConditionalType(target), .target, false, nil, intersectionState)
                    }
                    if result != .false {
                        return result
                    }
                }
            }
        } else if target.flags.has(.templateLiteral) {
            if source.flags.has(.templateLiteral) {
                if relation === c.comparableRelation {
                    if c.templateLiteralTypesDefinitelyUnrelated(source, target) {
                        return .false
                    }
                    return .true
                }
                // Report unreliable variance for type variables referenced in template literal type placeholders.
                // For example, `foo-${number}` is related to `foo-${string}` even though number isn't related to string.
                c.instantiateType(source, c.reportUnreliableMapper)
            }
            if c.isTypeMatchedByTemplateLiteralType(source, target, isRelatedToWorker) {
                return .true
            }
        } else if target.flags.has(.stringMapping) {
            if !source.flags.has(.stringMapping) {
                if c.isMemberOfStringMapping(source, target) {
                    return .true
                }
            }
        } else if c.isGenericMappedType(target) && relation !== c.identityRelation {
            // Check if source type `S` is related to target type `{ [P in Q]: T }` or `{ [P in Q as R]: T}`.
            let keysRemapped = target.declaration.nameType.exists
            let templateType = c.getTemplateTypeFromMappedType(target)
            let modifiers = getMappedTypeModifiers(target)
            if !modifiers.has(.excludeOptional) {
                // If the mapped type has shape `{ [P in Q]: T[P] }`,
                // source `S` is related to target if `T` = `S`, i.e. `S` is related to `{ [P in Q]: S[P] }`.
                if !keysRemapped && templateType.flags.has(.indexedAccess) && templateType.objectType == source && templateType.indexType == c.getTypeParameterFromMappedType(target) {
                    return .true
                }
                if !c.isGenericMappedType(source) {
                    // If target has shape `{ [P in Q as R]: T}`, then its keys have type `R`.
                    // If target has shape `{ [P in Q]: T }`, then its keys have type `Q`.
                    var targetKeys: Type = .none
                    if keysRemapped {
                        targetKeys = c.getNameTypeFromMappedType(target)
                    } else {
                        targetKeys = c.getConstraintTypeFromMappedType(target)
                    }
                    // Type of the keys of source type `S`, i.e. `keyof S`.
                    let sourceKeys = c.getIndexTypeEx(source, .noIndexSignatures)
                    let includeOptional = modifiers.has(.includeOptional)
                    var filteredByApplicability: Type = .none
                    if includeOptional {
                        filteredByApplicability = c.intersectTypes(targetKeys, sourceKeys)
                    }
                    // A source type `S` is related to a target type `{ [P in Q]: T }` if `Q` is related to `keyof S` and `S[Q]` is related to `T`.
                    // A source type `S` is related to a target type `{ [P in Q as R]: T }` if `R` is related to `keyof S` and `S[R]` is related to `T.
                    // A source type `S` is related to a target type `{ [P in Q]?: T }` if some constituent `Q'` of `Q` is related to `keyof S` and `S[Q']` is related to `T`.
                    // A source type `S` is related to a target type `{ [P in Q as R]?: T }` if some constituent `R'` of `R` is related to `keyof S` and `S[R']` is related to `T`.
                    if includeOptional && !filteredByApplicability.flags.has(.never) || !includeOptional && isRelatedTo(targetKeys, sourceKeys, .both, false) != .false {
                        let templateType = c.getTemplateTypeFromMappedType(target)
                        let typeParameter = c.getTypeParameterFromMappedType(target)
                        // Fastpath: When the template type has the form `Obj[P]` where `P` is the mapped type parameter, directly compare source `S` with `Obj`
                        // to avoid creating the (potentially very large) number of new intermediate types made by manufacturing `S[P]`.
                        let nonNullComponent = c.extractTypesOfKind(templateType, ~.nullable)
                        if !keysRemapped && nonNullComponent.flags.has(.indexedAccess) && nonNullComponent.indexType == typeParameter {
                            result = isRelatedTo(source, nonNullComponent.objectType, .target, reportErrors)
                            if result != .false {
                                return result
                            }
                        } else {
                            // We need to compare the type of a property on the source type `S` to the type of the same property on the target type,
                            // so we need to construct an indexing type representing a property, and then use indexing type to index the source type for comparison.
                            // If the target type has shape `{ [P in Q]: T }`, then a property of the target has type `P`.
                            // If the target type has shape `{ [P in Q]?: T }`, then a property of the target has type `P`,
                            // but the property is optional, so we only want to compare properties `P` that are common between `keyof S` and `Q`.
                            // If the target type has shape `{ [P in Q as R]: T }`, then a property of the target has type `R`.
                            // If the target type has shape `{ [P in Q as R]?: T }`, then a property of the target has type `R`,
                            // but the property is optional, so we only want to compare properties `R` that are common between `keyof S` and `R`.
                            var indexingType = typeParameter
                            if keysRemapped {
                                indexingType = filteredByApplicability.or(targetKeys)
                            } else if filteredByApplicability.exists {
                                indexingType = c.getIntersectionType(.of(filteredByApplicability, typeParameter))
                            }
                            let indexedAccessType = c.getIndexedAccessType(source, indexingType)
                            // Compare `S[indexingType]` to `T`, where `T` is the type of a property of the target type.
                            result = isRelatedTo(indexedAccessType, templateType, .both, reportErrors)
                            if result != .false {
                                return result
                            }
                        }
                    }
                    originalErrorChain.value = errorChain
                    restoreErrorState(saveErrorState)
                }
            }
        }
        if source.flags.has(.typeVariable) {
            // IndexedAccess comparisons are handled above in the `target.flags&TypeFlagsIndexedAccess` branch
            if !source.flags.has(.indexedAccess) || !target.flags.has(.indexedAccess) {
                var constraint = c.getConstraintOfType(source)
                if constraint.isNone {
                    constraint = c.unknownType
                }
                // hi-speed no-this-instantiation check (less accurate, but avoids costly `this`-instantiation when the constraint will suffice), see #28231 for report on why this is needed
                result = isRelatedToEx(constraint, target, .source, false, nil, intersectionState)
                if result != .false {
                    return result
                }
                let constraintWithThis = c.getTypeWithThisArgument(constraint, source, false)
                result = isRelatedToEx(constraintWithThis, target, .source, reportErrors && constraint != c.unknownType && !(target.flags & source.flags).has(.typeParameter), nil, intersectionState)
                if result != .false {
                    return result
                }
                if c.isMappedTypeGenericIndexedAccess(source) {
                    // For an indexed access type { [P in K]: E}[X], above we have already explored an instantiation of E with X
                    // substituted for P. We also want to explore type { [P in K]: E }[C], where C is the constraint of X.
                    let indexConstraint = c.getConstraintOfType(source.indexType)
                    if indexConstraint.exists {
                        result = isRelatedTo(c.getIndexedAccessType(source.objectType, indexConstraint), target, .source, reportErrors)
                        if result != .false {
                            return result
                        }
                    }
                }
            }
        } else if source.flags.has(.index) {
            let isDeferredMappedIndex = c.shouldDeferIndexType(source.target, source.indexFlags) && source.target.objectFlags.has(.mapped)
            result = isRelatedTo(c.stringNumberSymbolType, target, .source, reportErrors && !isDeferredMappedIndex)
            if result != .false {
                return result
            }
            if isDeferredMappedIndex {
                let mappedType = source.target
                let nameType = c.getNameTypeFromMappedType(mappedType)
                // Unlike on the target side, on the source side we do *not* include the generic part of the `nameType`, since that comes from a
                // (potentially anonymous) mapped type local type parameter, so that'd never assign outside the mapped type body, but we still want to
                // allow assignments of index types of identical (or similar enough) mapped types.
                // eg, `keyof {[X in keyof A]: Obj[X]}` should be assignable to `keyof {[Y in keyof A]: Tup[Y]}` because both map over the same set of keys (`keyof A`).
                // Without this source-side breakdown, a `keyof {[X in keyof A]: Obj[X]}` style type won't be assignable to anything except itself, which is much too strict.
                var sourceMappedKeys: Type = .none
                if nameType.exists && c.isMappedTypeWithKeyofConstraintDeclaration(mappedType) {
                    sourceMappedKeys = c.getApparentMappedTypeKeys(nameType, mappedType)
                } else if nameType.exists {
                    sourceMappedKeys = nameType
                } else {
                    sourceMappedKeys = c.getConstraintTypeFromMappedType(mappedType)
                }
                result = isRelatedTo(sourceMappedKeys, target, .source, reportErrors)
                if result != .false {
                    return result
                }
            }
        } else if source.flags.has(.conditional) {
            // If we reach 10 levels of nesting for the same conditional type, assume it is an infinitely expanding recursive
            // conditional type and bail out with a Ternary.Maybe result.
            if c.isDeeplyNestedType(source, sourceStack, 10) {
                return .maybe
            }
            if target.flags.has(.conditional) {
                // The constituent types of an uninstantiated distributive conditional type reference the distributed
                // form of the check type parameter. Normalize both sides to their non-distributed form such that the
                // comparison doesn't depend on whether either side has been instantiated.
                let s = c.getNonDistributedConditionalType(source)
                let t = c.getNonDistributedConditionalType(target)
                // Two conditional types 'T1 extends U1 ? X1 : Y1' and 'T2 extends U2 ? X2 : Y2' are related if
                // one of T1 and T2 is related to the other, U1 and U2 are identical types, X1 is related to X2,
                // and Y1 is related to Y2.
                let sourceParams = s.root.inferTypeParameters
                var sourceExtends = s.extendsType
                var mapper: Mapper = .none
                if !sourceParams.isEmpty {
                    // If the source has infer type parameters, we instantiate them in the context of the target
                    let ctx = c.newInferenceContext(sourceParams, .none, .none, isRelatedToWorker)
                    c.inferTypes(ctx.inferences, t.extendsType, sourceExtends, .noConstraints | .alwaysStrict, false)
                    sourceExtends = c.instantiateType(sourceExtends, ctx.mapper)
                    mapper = ctx.mapper
                }
                if c.isTypeIdenticalTo(sourceExtends, t.extendsType) && (isRelatedTo(s.checkType, t.checkType, .both, false) != .false || isRelatedTo(t.checkType, s.checkType, .both, false) != .false) {
                    result = isRelatedTo(c.instantiateType(c.getTrueTypeFromConditionalType(s), mapper), c.getTrueTypeFromConditionalType(t), .both, reportErrors)
                    if result != .false {
                        result &= isRelatedTo(c.getFalseTypeFromConditionalType(s), c.getFalseTypeFromConditionalType(t), .both, reportErrors)
                    }
                    if result != .false {
                        return result
                    }
                }
            }
            // conditionals can be related to one another via normal constraint, as, eg, `A extends B ? O : never` should be assignable to `O`
            // when `O` is a conditional (`never` is trivially assignable to `O`, as is `O`!).
            let defaultConstraint = c.getDefaultConstraintOfConditionalType(source)
            if defaultConstraint.exists {
                result = isRelatedTo(defaultConstraint, target, .source, reportErrors)
                if result != .false {
                    return result
                }
            }
            // conditionals aren't related to one another via distributive constraint as it is much too inaccurate and allows way
            // more assignments than are desirable (since it maps the source check type to its constraint, it loses information).
            if !target.flags.has(.conditional) && c.hasNonCircularBaseConstraint(source) {
                let distributiveConstraint = c.getConstraintOfDistributiveConditionalType(source)
                if distributiveConstraint.exists {
                    restoreErrorState(saveErrorState)
                    result = isRelatedTo(distributiveConstraint, target, .source, reportErrors)
                    if result != .false {
                        return result
                    }
                }
            }
        } else if source.flags.has(.templateLiteral) && !target.flags.has(.object) {
            if !target.flags.has(.templateLiteral) {
                let constraint = c.getBaseConstraintOfType(source)
                if constraint.exists && constraint != source {
                    result = isRelatedTo(constraint, target, .source, reportErrors)
                    if result != .false {
                        return result
                    }
                }
            }
        } else if source.flags.has(.stringMapping) {
            if target.flags.has(.stringMapping) {
                if source.symbol != target.symbol {
                    return .false
                }
                result = isRelatedTo(source.target, target.target, .both, reportErrors)
                if result != .false {
                    return result
                }
            } else {
                let constraint = c.getBaseConstraintOfType(source)
                if constraint.exists {
                    result = isRelatedTo(constraint, target, .source, reportErrors)
                    if result != .false {
                        return result
                    }
                }
            }
        } else {
            // An empty object type is related to any mapped type that includes a '?' modifier.
            if relation !== c.subtypeRelation && relation !== c.strictSubtypeRelation && isPartialMappedType(target) && c.isEmptyObjectType(source) {
                return .true
            }
            if c.isGenericMappedType(target) {
                if c.isGenericMappedType(source) {
                    result = mappedTypeRelatedTo(source, target, reportErrors)
                    if result != .false {
                        return result
                    }
                }
                return .false
            }
            let sourceIsPrimitive = source.flags.has(.primitive)
            if relation !== c.identityRelation {
                source = c.getApparentType(source)
            } else if c.isGenericMappedType(source) {
                return .false
            }
            if source.objectFlags.has(.reference) && target.objectFlags.has(.reference) && source.target == target.target && !isTupleType(source) && !c.isMarkerType(source) && !c.isMarkerType(target) {
                // When strictNullChecks is disabled, the element type of the empty array literal is undefinedWideningType,
                // and an empty array literal wouldn't be assignable to a `never[]` without this check.
                if c.isEmptyArrayLiteralType(source) {
                    return .true
                }
                // We have type references to the same generic type, and the type references are not marker
                // type references (which are intended by be compared structurally). Obtain the variance
                // information for the type parameters and relate the type arguments accordingly.
                let variances = c.getVariances(source.target)
                // We return Ternary.Maybe for a recursive invocation of getVariances (signaled by emptyArray). This
                // effectively means we measure variance only from type parameter occurrences that aren't nested in
                // recursive instantiations of the generic type.
                if variances.isEmpty {
                    return .unknown
                }
                let (varianceResult, ok) = relateVariances(c.getTypeArguments(source), c.getTypeArguments(target), variances, reportErrors, intersectionState, saveErrorState, varianceCheckFailed, originalErrorChain)
                if ok {
                    return varianceResult
                }
            } else if c.isArrayType(target) && (c.isReadonlyArrayType(target) && everyType(source, c.isArrayOrTupleType) || everyType(source, isMutableTupleType)) {
                if relation !== c.identityRelation {
                    return isRelatedTo(c.getIndexTypeOfTypeEx(source, c.numberType, c.anyType), c.getIndexTypeOfTypeEx(target, c.numberType, c.anyType), .both, reportErrors)
                }
                // By flags alone, we know that the `target` is a readonly array while the source is a normal array or tuple
                // or `target` is an array and source is a tuple - in both cases the types cannot be identical, by construction
                return .false
            } else if c.isGenericTupleType(source) && isTupleType(target) && !c.isGenericTupleType(target) {
                let constraint = c.getBaseConstraintOrType(source)
                if constraint != source {
                    return isRelatedTo(constraint, target, .source, reportErrors)
                }
            } else if (relation === c.subtypeRelation || relation === c.strictSubtypeRelation) && c.isEmptyObjectType(target) && target.objectFlags.has(.freshLiteral) && !c.isEmptyObjectType(source) {
                return .false
            }
            // Even if relationship doesn't hold for unions, intersections, or generic type references,
            // it may hold in a structural comparison.
            // In a check of the form X = A & B, we will have previously checked if A relates to X or B relates
            // to X. Failing both of those we want to check if the aggregation of A and B's members structurally
            // relates to X. Thus, we include intersection types on the source side here.
            if source.flags.has(.object | .intersection) && target.flags.has(.object) {
                // Report structural errors only if we haven't reported any errors yet
                let reportStructuralErrors = reportErrors && errorChain === saveErrorState.errorChain && !sourceIsPrimitive
                result = propertiesRelatedTo(source, target, reportStructuralErrors, HandleSet<Text>.make(), false, intersectionState)
                if result != .false {
                    result &= signaturesRelatedTo(source, target, .call, reportStructuralErrors, intersectionState)
                    if result != .false {
                        result &= signaturesRelatedTo(source, target, .construct, reportStructuralErrors, intersectionState)
                        if result != .false {
                            result &= indexSignaturesRelatedTo(source, target, sourceIsPrimitive, reportStructuralErrors, intersectionState)
                        }
                    }
                }
                if result != .false {
                    if !varianceCheckFailed.value {
                        return result
                    }
                    if originalErrorChain.value != nil {
                        errorChain = originalErrorChain.value
                    } else if errorChain == nil {
                        errorChain = saveErrorState.errorChain
                    }
                    // Use variance error (there is no structural one) and return false
                }
            }
            // If S is an object type and T is a discriminated union, S may be related to T if
            // there exists a constituent of T for every combination of the discriminants of S
            // with respect to T. We do not report errors here, as we will use the existing
            // error result from checking each constituent of the union.
            if source.flags.has(.object | .intersection) && target.flags.has(.union) {
                let objectOnlyTarget = c.extractTypesOfKind(target, .object | .intersection | .substitution)
                if objectOnlyTarget.flags.has(.union) {
                    let result = typeRelatedToDiscriminatedType(source, objectOnlyTarget)
                    if result != .false {
                        return result
                    }
                }
            }
        }
        return .false
    }

    func typeArgumentsRelatedTo(_ sources: Slice<Type>, _ targets: Slice<Type>, _ variances: Slice<VarianceFlags>, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        if sources.count != targets.count && relation === c.identityRelation {
            return .false
        }
        let length = min(sources.count, targets.count)
        var result = Ternary.true
        for i in 0..<length {
            // When variance information isn't available we default to covariance. This happens
            // in the process of computing variance information for recursive types and when
            // comparing 'this' type arguments.
            var varianceFlags = VarianceFlags.covariant
            if i < variances.count {
                varianceFlags = variances[i]
            }
            let variance = varianceFlags & .varianceMask
            // We ignore arguments for independent type parameters (because they're never witnessed).
            if variance != .independent {
                let s = sources[i]
                let t = targets[i]
                var related: Ternary = 0
                if varianceFlags.has(.unmeasurable) {
                    // Even an `Unmeasurable` variance works out without a structural check if the source and target are _identical_.
                    // We can't simply assume invariance, because `Unmeasurable` marks nonlinear relations, for example, a relation tainted by
                    // the `-?` modifier in a mapped type (where, no matter how the inputs are related, the outputs still might not be)
                    if relation === c.identityRelation {
                        related = isRelatedTo(s, t, .both, false)
                    } else {
                        related = c.compareTypesIdentical(s, t)
                    }
                } else {
                    // Propagate unreliable variance flag in variance computations
                    if !c.varianceStack.isEmpty && varianceFlags.has(.unreliable) {
                        c.instantiateType(s, c.reportUnreliableMapper)
                    }
                    if variance == .covariant {
                        related = isRelatedToEx(s, t, .both, reportErrors, nil, intersectionState)
                    } else if variance == .contravariant {
                        related = isRelatedToEx(t, s, .both, reportErrors, nil, intersectionState)
                    } else if variance == .bivariant {
                        // In the bivariant case we first compare contravariantly without reporting
                        // errors. Then, if that doesn't succeed, we compare covariantly with error
                        // reporting. Thus, error elaboration will be based on the covariant check,
                        // which is generally easier to reason about.
                        related = isRelatedTo(t, s, .both, false)
                        if related == .false {
                            related = isRelatedToEx(s, t, .both, reportErrors, nil, intersectionState)
                        }
                    } else {
                        // In the invariant case we first compare covariantly, and only when that
                        // succeeds do we proceed to compare contravariantly. Thus, error elaboration
                        // will typically be based on the covariant check.
                        related = isRelatedToEx(s, t, .both, reportErrors, nil, intersectionState)
                        if related != .false {
                            related &= isRelatedToEx(t, s, .both, reportErrors, nil, intersectionState)
                        }
                    }
                }
                if related == .false {
                    return .false
                }
                result &= related
            }
        }
        return result
    }

    // A type [P in S]: X is related to a type [Q in T]: Y if T is related to S and X' is
    // related to Y, where X' is an instantiation of X in which P is replaced with Q. Notice
    // that S and T are contra-variant whereas X and Y are co-variant.
    func mappedTypeRelatedTo(_ source: Type, _ target: Type, _ reportErrors: Bool) -> Ternary {
        let modifiersRelated = relation === c.comparableRelation || relation === c.identityRelation && getMappedTypeModifiers(source) == getMappedTypeModifiers(target) || relation !== c.identityRelation && c.getCombinedMappedTypeOptionality(source) <= c.getCombinedMappedTypeOptionality(target)
        if modifiersRelated {
            let targetConstraint = c.getConstraintTypeFromMappedType(target)
            let sourceConstraint = c.instantiateType(c.getConstraintTypeFromMappedType(source), c.getCombinedMappedTypeOptionality(source) < 0 ? c.reportUnmeasurableMapper : c.reportUnreliableMapper)
            if case let result = isRelatedTo(targetConstraint, sourceConstraint, .both, reportErrors), result != .false {
                let mapper = newSimpleTypeMapper(c.getTypeParameterFromMappedType(source), c.getTypeParameterFromMappedType(target))
                if c.instantiateType(c.getNameTypeFromMappedType(source), mapper) == c.instantiateType(c.getNameTypeFromMappedType(target), mapper) {
                    return result & isRelatedTo(c.instantiateType(c.getTemplateTypeFromMappedType(source), mapper), c.getTemplateTypeFromMappedType(target), .both, reportErrors)
                }
            }
        }
        return .false
    }

    func typeRelatedToDiscriminatedType(_ source: Type, _ target: Type) -> Ternary {
        // 1. Generate the combinations of discriminant properties & types 'source' can satisfy.
        //    a. If the number of combinations is above a set limit, the comparison is too complex.
        // 2. Filter 'target' to the subset of types whose discriminants exist in the matrix.
        //    a. If 'target' does not satisfy all discriminants in the matrix, 'source' is not related.
        // 3. For each type in the filtered 'target', determine if all non-discriminant properties of
        //    'target' are related to a property in 'source'.
        //
        // NOTE: See ~/tests/cases/conformance/types/typeRelationships/assignmentCompatibility/assignmentCompatWithDiscriminatedUnion.ts
        //       for examples.
        let sourceProperties = c.getPropertiesOfType(source)
        let sourcePropertiesFiltered = c.findDiscriminantProperties(sourceProperties, target)
        if sourcePropertiesFiltered.isEmpty {
            return .false
        }
        // Though we could compute the number of combinations as we generate
        // the matrix, this would incur additional memory overhead due to
        // array allocations. To reduce this overhead, we first compute
        // the number of combinations to ensure we will not surpass our
        // fixed limit before incurring the cost of any allocations:
        var numCombinations = 1
        for sourceProperty in sourcePropertiesFiltered {
            numCombinations *= countTypes(c.getNonMissingTypeOfSymbol(sourceProperty))
            if numCombinations > 25 {
                return .false
            }
            if numCombinations == 0 {
                return .false
            }
        }
        // Compute the set of types for each discriminant property.
        let sourceDiscriminantTypes = Slice<Slice<Type>>(zeros: sourcePropertiesFiltered.count)
        var excludedProperties: HandleSet<Text> = .none
        for (i, sourceProperty) in sourcePropertiesFiltered.enumerated() {
            let sourcePropertyType = c.getNonMissingTypeOfSymbol(sourceProperty)
            sourceDiscriminantTypes[i] = sourcePropertyType.distributed
            excludedProperties.insert(sourceProperty.name)
        }
        // Build the cartesian product
        let discriminantCombinations = Slice<Slice<Type>>(zeros: numCombinations)
        for i in 0..<numCombinations {
            let combination = Slice<Type>(zeros: sourceDiscriminantTypes.count)
            var n = i
            var j = sourceDiscriminantTypes.count - 1
            while j >= 0 {
                let sourceTypes = sourceDiscriminantTypes[j]
                let length = sourceTypes.count
                combination[j] = sourceTypes[n % length]
                n = n / length
                j -= 1
            }
            discriminantCombinations[i] = combination
        }
        // Match each combination of the cartesian product of discriminant properties to one or more
        // constituents of 'target'. If any combination does not have a match then 'source' is not relatable.
        var matchingTypes: Slice<Type> = .none
        for combination in discriminantCombinations {
            var hasMatch = false
            outer: for t in target.types {
                for i in 0..<sourcePropertiesFiltered.count {
                    let sourceProperty = sourcePropertiesFiltered[i]
                    let targetProperty = c.getPropertyOfType(t, sourceProperty.name)
                    if targetProperty.isNone {
                        continue outer
                    }
                    if sourceProperty == targetProperty {
                        continue
                    }
                    // We compare the source property to the target in the context of a single discriminant type.
                    let related = propertyRelatedTo(source, target, sourceProperty, targetProperty, { _ in combination[i] }, false, .none, c.strictNullChecks || relation === c.comparableRelation)
                    // If the target property could not be found, or if the properties were not related,
                    // then this constituent is not a match.
                    if related == .false {
                        continue outer
                    }
                }
                matchingTypes = matchingTypes.appendingIfUnique(t)
                hasMatch = true
            }
            if !hasMatch {
                // We failed to match any type for this combination.
                return .false
            }
        }
        // Compare the remaining non-discriminant properties of each match.
        var result = Ternary.true
        for t in matchingTypes {
            result &= propertiesRelatedTo(source, t, false, excludedProperties, false, .none)
            if result != .false {
                result &= signaturesRelatedTo(source, t, .call, false, .none)
                if result != .false {
                    result &= signaturesRelatedTo(source, t, .construct, false, .none)
                    if result != .false && !(isTupleType(source) && isTupleType(t)) {
                        // Comparing numeric index types when both `source` and `type` are tuples is unnecessary as the
                        // element types should be sufficiently covered by `propertiesRelatedTo`. It also causes problems
                        // with index type assignability as the types for the excluded discriminants are still included
                        // in the index type.
                        result &= indexSignaturesRelatedTo(source, t, false, false, .none)
                    }
                }
            }
            if result == .false {
                return result
            }
        }
        return result
    }

    func propertiesRelatedTo(_ source: Type, _ target: Type, _ reportErrors: Bool, _ excludedProperties: HandleSet<Text>, _ optionalsOnly: Bool, _ intersectionState: IntersectionState) -> Ternary {
        if relation === c.identityRelation {
            return propertiesIdenticalTo(source, target, excludedProperties)
        }
        var result = Ternary.true
        if isTupleType(target) {
            if c.isArrayOrTupleType(source) {
                if !target.targetTupleType.isReadonlyTuple && (c.isReadonlyArrayType(source) || isTupleType(source) && source.targetTupleType.isReadonlyTuple) {
                    return .false
                }
                let sourceArity = c.getTypeReferenceArity(source)
                let targetArity = c.getTypeReferenceArity(target)
                var sourceRest: Bool = false
                if isTupleType(source) {
                    sourceRest = source.targetTupleType.combinedFlags.has(.rest)
                } else {
                    sourceRest = true
                }
                let targetHasRestElement = target.targetTupleType.combinedFlags.has(.rest)
                let targetHasVariableElement = target.targetTupleType.combinedFlags.has(.variable)
                var sourceMinLength: Int = 0
                if isTupleType(source) {
                    sourceMinLength = source.targetTupleType.minLength
                } else {
                    sourceMinLength = 0
                }
                let targetMinLength = target.targetTupleType.minLength
                if !sourceRest && sourceArity < targetMinLength {
                    if reportErrors {
                        reportError(.source_has_0_element_s_but_target_requires_1, [.number(sourceArity), .number(targetMinLength)])
                    }
                    return .false
                }
                if !targetHasVariableElement && targetArity < sourceMinLength {
                    if reportErrors {
                        reportError(.source_has_0_element_s_but_target_allows_only_1, [.number(sourceMinLength), .number(targetArity)])
                    }
                    return .false
                }
                if !targetHasVariableElement && (sourceRest || targetArity < sourceArity) {
                    if reportErrors {
                        if sourceMinLength < targetMinLength {
                            reportError(.target_requires_0_element_s_but_source_may_have_fewer, [.number(targetMinLength)])
                        } else {
                            reportError(.target_allows_only_0_element_s_but_source_may_have_more, [.number(targetArity)])
                        }
                    }
                    return .false
                }
                let sourceTypeArguments = c.getTypeArguments(source)
                let targetTypeArguments = c.getTypeArguments(target)
                let targetStartCount = getStartElementCount(target.targetTupleType, .nonRest)
                let targetEndCount = getEndElementCount(target.targetTupleType, .nonRest)
                var canExcludeDiscriminants = excludedProperties.count != 0
                for sourcePosition in 0..<sourceArity {
                    var sourceFlags: ElementFlags = .none
                    if isTupleType(source) {
                        sourceFlags = source.targetTupleType.elementInfos[sourcePosition].flags
                    } else {
                        sourceFlags = .rest
                    }
                    let sourcePositionFromEnd = sourceArity - 1 - sourcePosition
                    var targetPosition: Int = 0
                    if targetHasRestElement && sourcePosition >= targetStartCount {
                        targetPosition = targetArity - 1 - min(sourcePositionFromEnd, targetEndCount)
                    } else {
                        if sourcePosition >= targetArity {
                            if reportErrors {
                                reportError(.target_allows_only_0_element_s_but_source_may_have_more, [.number(targetArity)])
                            }
                            return .false
                        }
                        targetPosition = sourcePosition
                    }
                    var targetFlags = ElementFlags.none
                    if targetPosition >= 0 {
                        targetFlags = target.targetTupleType.elementInfos[targetPosition].flags
                    }
                    if targetFlags.has(.variadic) && !sourceFlags.has(.variadic) {
                        if reportErrors {
                            reportError(.source_provides_no_match_for_variadic_element_at_position_0_in_target, [.number(targetPosition)])
                        }
                        return .false
                    }
                    if sourceFlags.has(.variadic) && !targetFlags.has(.variable) {
                        if reportErrors {
                            reportError(.variadic_element_at_position_0_in_source_does_not_match_element_at_position_1_in_target, [.number(sourcePosition), .number(targetPosition)])
                        }
                        return .false
                    }
                    if targetFlags.has(.required) && !sourceFlags.has(.required) {
                        if reportErrors {
                            reportError(.source_provides_no_match_for_required_element_at_position_0_in_target, [.number(targetPosition)])
                        }
                        return .false
                    }
                    // We can only exclude discriminant properties if we have not yet encountered a variable-length element.
                    if canExcludeDiscriminants {
                        if sourceFlags.has(.variable) || targetFlags.has(.variable) {
                            canExcludeDiscriminants = false
                        }
                        if canExcludeDiscriminants && excludedProperties.contains(Text(number: sourcePosition)) {
                            continue
                        }
                    }
                    let sourceType = c.removeMissingType(sourceTypeArguments[sourcePosition], (sourceFlags & targetFlags).has(.optional))
                    let targetType = targetTypeArguments[targetPosition]
                    var targetCheckType: Type = .none
                    if sourceFlags.has(.variadic) && targetFlags.has(.rest) {
                        targetCheckType = c.createArrayType(targetType)
                    } else {
                        targetCheckType = c.removeMissingType(targetType, targetFlags.has(.optional))
                    }
                    let related = isRelatedToEx(sourceType, targetCheckType, .both, reportErrors, nil, intersectionState)
                    if related == .false {
                        if reportErrors && (targetArity > 1 || sourceArity > 1) {
                            if targetHasRestElement && sourcePosition >= targetStartCount && sourcePositionFromEnd >= targetEndCount && targetStartCount != sourceArity - targetEndCount - 1 {
                                reportError(.type_at_positions_0_through_1_in_source_is_not_compatible_with_type_at_position_2_in_target, [.number(targetStartCount), .number(sourceArity - targetEndCount - 1), .number(targetPosition)])
                            } else {
                                reportError(.type_at_position_0_in_source_is_not_compatible_with_type_at_position_1_in_target, [.number(sourcePosition), .number(targetPosition)])
                            }
                        }
                        return .false
                    }
                    result &= related
                }
                return result
            }
            if target.targetTupleType.combinedFlags.has(.variable) {
                return .false
            }
        }
        let requireOptionalProperties = (relation === c.subtypeRelation || relation === c.strictSubtypeRelation) && !isObjectLiteralType(source) && !c.isEmptyArrayLiteralType(source) && !isTupleType(source)
        let unmatchedProperty = c.getUnmatchedProperty(source, target, requireOptionalProperties, false)
        if unmatchedProperty.exists {
            if reportErrors && c.shouldReportUnmatchedPropertyError(source, target) {
                reportUnmatchedProperty(source, target, unmatchedProperty, requireOptionalProperties)
            }
            return .false
        }
        if isObjectLiteralType(target) {
            for sourceProp in excludeProperties(c.getPropertiesOfType(source), excludedProperties) {
                if c.getPropertyOfObjectType(target, sourceProp.name).isNone {
                    if reportErrors {
                        reportError(.property_0_does_not_exist_on_type_1, [.string(c.symbolToString(sourceProp)), .string(c.typeToString(target))])
                    }
                    return .false
                }
            }
        }
        // We only call this for union target types when we're attempting to do excess property checking - in those cases, we want to get _all possible props_
        // from the target union, across all members
        let properties = c.getPropertiesOfType(target)
        let numericNamesOnly = isTupleType(source) && isTupleType(target)
        for targetProp in excludeProperties(properties, excludedProperties) {
            let name = targetProp.name
            if !targetProp.flags.has(.prototype) && (!numericNamesOnly || isNumericName(name) || name == "length") && (!optionalsOnly || targetProp.flags.has(.optional)) {
                let sourceProp = c.getPropertyOfType(source, name)
                if sourceProp.exists && sourceProp != targetProp {
                    let related = propertyRelatedTo(source, target, sourceProp, targetProp, c.getNonMissingTypeOfSymbol, reportErrors, intersectionState, relation === c.comparableRelation)
                    if related == .false {
                        return .false
                    }
                    result &= related
                }
            }
        }
        return result
    }

    func propertyRelatedTo(_ source: Type, _ target: Type, _ sourceProp: Symbol, _ targetProp: Symbol, _ getTypeOfSourceProperty: (Symbol) -> Type, _ reportErrors: Bool, _ intersectionState: IntersectionState, _ skipOptional: Bool) -> Ternary {
        let sourcePropFlags = getDeclarationModifierFlagsFromSymbol(sourceProp)
        let targetPropFlags = getDeclarationModifierFlagsFromSymbol(targetProp)
        if sourcePropFlags.has(.private) || targetPropFlags.has(.private) {
            if sourceProp.valueDeclaration != targetProp.valueDeclaration {
                if reportErrors {
                    if sourcePropFlags.has(.private) && targetPropFlags.has(.private) {
                        reportError(.types_have_separate_declarations_of_a_private_property_0, [.string(c.symbolToString(targetProp))])
                    } else {
                        reportError(.property_0_is_private_in_type_1_but_not_in_type_2, [.string(c.symbolToString(targetProp)), .string(c.typeToString(sourcePropFlags.has(.private) ? source : target)), .string(c.typeToString(sourcePropFlags.has(.private) ? target : source))])
                    }
                }
                return .false
            }
        } else if targetPropFlags.has(.protected) {
            if !c.isValidOverrideOf(sourceProp, targetProp) {
                if reportErrors {
                    let sourceType = c.getDeclaringClass(sourceProp).or(source)
                    let targetType = c.getDeclaringClass(targetProp).or(target)
                    reportError(.property_0_is_protected_but_type_1_is_not_a_class_derived_from_2, [.string(c.symbolToString(targetProp)), .string(c.typeToString(sourceType)), .string(c.typeToString(targetType))])
                }
                return .false
            }
        } else if sourcePropFlags.has(.protected) {
            if reportErrors {
                reportError(.property_0_is_protected_in_type_1_but_public_in_type_2, [.string(c.symbolToString(targetProp)), .string(c.typeToString(source)), .string(c.typeToString(target))])
            }
            return .false
        }
        // Ensure {readonly a: whatever} is not a subtype of {a: whatever},
        // while {a: whatever} is a subtype of {readonly a: whatever}.
        // This ensures the subtype relationship is ordered, and preventing declaration order
        // from deciding which type "wins" in union subtype reduction.
        // They're still assignable to one another, since `readonly` doesn't affect assignability.
        // This is only applied during the strictSubtypeRelation -- currently used in subtype reduction
        if relation === c.strictSubtypeRelation && c.isReadonlySymbol(sourceProp) && !c.isReadonlySymbol(targetProp) {
            return .false
        }
        // If the target comes from a partial union prop, allow `undefined` in the target type
        let related = isPropertySymbolTypeRelated(sourceProp, targetProp, getTypeOfSourceProperty, reportErrors, intersectionState)
        if related == .false {
            if reportErrors {
                reportError(.types_of_property_0_are_incompatible, [.string(c.symbolToString(targetProp))])
            }
            return .false
        }
        // When checking for comparability, be more lenient with optional properties.
        if !skipOptional && sourceProp.flags.has(.optional) && targetProp.flags.has(.classMember) && !targetProp.flags.has(.optional) {
            // TypeScript 1.0 spec (April 2014): 3.8.3
            // S is a subtype of a type T, and T is a supertype of S if ...
            // S' and T are object types and, for each member M in T..
            // M is a property and S' contains a property N where
            // if M is a required property, N is also a required property
            // (M - property in T)
            // (N - property in S)
            if reportErrors {
                reportError(.property_0_is_optional_in_type_1_but_required_in_type_2, [.string(c.symbolToString(targetProp)), .string(c.typeToString(source)), .string(c.typeToString(target))])
            }
            return .false
        }
        return related
    }

    func isPropertySymbolTypeRelated(_ sourceProp: Symbol, _ targetProp: Symbol, _ getTypeOfSourceProperty: (Symbol) -> Type, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        let targetIsOptional = c.strictNullChecks && targetProp.checkFlags.has(.partial)
        let effectiveTarget = c.addOptionalityEx(c.getNonMissingTypeOfSymbol(targetProp), false, targetIsOptional)
        // source could resolve to `any` and that's not related to `unknown` target under strict subtype relation
        if effectiveTarget.flags.has(relation === c.strictSubtypeRelation ? .any : .anyOrUnknown) {
            return .true
        }
        let effectiveSource = getTypeOfSourceProperty(sourceProp)
        return isRelatedToEx(effectiveSource, effectiveTarget, .both, reportErrors, nil, intersectionState)
    }

    func reportUnmatchedProperty(_ source: Type, _ target: Type, _ unmatchedProperty: Symbol, _ requireOptionalProperties: Bool) {
        // give specific error in case where private names have the same description
        if unmatchedProperty.valueDeclaration.exists && unmatchedProperty.valueDeclaration.name.exists && unmatchedProperty.valueDeclaration.name.kind == .privateIdentifier && source.symbol.exists && source.symbol.flags.has(.class) {
            let privateIdentifierDescription = unmatchedProperty.valueDeclaration.name.text
            let symbolTableKey = privateName(privateIdentifierDescription, in: source.symbol)
            if c.getPropertyOfType(source, symbolTableKey).exists {
                reportError(.property_0_in_type_1_refers_to_a_different_member_that_cannot_be_accessed_from_within_type_2, [.string(privateIdentifierDescription), .string(c.symbolToString(source.symbol)), .string(c.symbolToString(target.symbol))])
                return
            }
        }
        let props = c.getUnmatchedProperties(source, target, requireOptionalProperties, false)
        if props.count == 1 {
            let (sourceType, targetType) = c.getTypeNamesForErrorDisplay(source, target)
            let propName = c.symbolToString(unmatchedProperty)
            reportError(.property_0_is_missing_in_type_1_but_required_in_type_2, [.string(propName), .string(sourceType), .string(targetType)])
            if !unmatchedProperty.declarationList.isEmpty {
                relatedInfo.append(createDiagnosticForNode(unmatchedProperty.declarationList[0], .x_0_is_declared_here, [.string(propName)]))
            }
        } else if tryElaborateArrayLikeErrors(source, target, false) {
            let (sourceType, targetType) = c.getTypeNamesForErrorDisplay(source, target)
            if props.count > 5 {
                let propNames = props.prefix(4).mapped(c.symbolToString).joined(Text(", "))
                reportError(.type_0_is_missing_the_following_properties_from_type_1_Colon_2_and_3_more, [.string(sourceType), .string(targetType), .string(propNames), .number(props.count - 4)])
            } else {
                let propNames = props.mapped(c.symbolToString).joined(Text(", "))
                reportError(.type_0_is_missing_the_following_properties_from_type_1_Colon_2, [.string(sourceType), .string(targetType), .string(propNames)])
            }
        }
    }

    func tryElaborateArrayLikeErrors(_ source: Type, _ target: Type, _ reportErrors: Bool) -> Bool {
        /**
        	 * The spec for elaboration is:
        	 * - If the source is a readonly tuple and the target is a mutable array or tuple, elaborate on mutability and skip property elaborations.
        	 * - If the source is a tuple then skip property elaborations if the target is an array or tuple.
        	 * - If the source is a readonly array and the target is a mutable array or tuple, elaborate on mutability and skip property elaborations.
        	 * - If the source an array then skip property elaborations if the target is a tuple.
        	 */
        if isTupleType(source) {
            if source.targetTupleType.isReadonlyTuple && c.isMutableArrayOrTuple(target) {
                if reportErrors {
                    reportError(.the_type_0_is_readonly_and_cannot_be_assigned_to_the_mutable_type_1, [.string(c.typeToString(source)), .string(c.typeToString(target))])
                }
                return false
            }
            return c.isArrayOrTupleType(target)
        }
        if c.isReadonlyArrayType(source) && c.isMutableArrayOrTuple(target) {
            if reportErrors {
                reportError(.the_type_0_is_readonly_and_cannot_be_assigned_to_the_mutable_type_1, [.string(c.typeToString(source)), .string(c.typeToString(target))])
            }
            return false
        }
        if isTupleType(target) {
            return c.isArrayType(source)
        }
        return true
    }

    func tryElaborateErrorsForPrimitivesAndObjects(_ source: Type, _ target: Type) {
        if (source == c.globalStringType && target == c.stringType) || (source == c.globalNumberType && target == c.numberType) || (source == c.globalBooleanType && target == c.booleanType) || (source == c.getGlobalESSymbolType() && target == c.esSymbolType) {
            reportError(.x_0_is_a_primitive_but_1_is_a_wrapper_object_Prefer_using_0_when_possible, [.string(c.typeToString(target)), .string(c.typeToString(source))])
        }
    }

    func propertiesIdenticalTo(_ source: Type, _ target: Type, _ excludedProperties: HandleSet<Text>) -> Ternary {
        if !source.flags.has(.object) || !target.flags.has(.object) {
            return .false
        }
        let sourceProperties = excludeProperties(c.getPropertiesOfObjectType(source), excludedProperties)
        let targetProperties = excludeProperties(c.getPropertiesOfObjectType(target), excludedProperties)
        if sourceProperties.count != targetProperties.count {
            return .false
        }
        var result = Ternary.true
        for sourceProp in sourceProperties {
            let targetProp = c.getPropertyOfObjectType(target, sourceProp.name)
            if targetProp.isNone {
                return .false
            }
            let related = c.compareProperties(sourceProp, targetProp, isRelatedToSimple)
            if related == .false {
                return .false
            }
            result &= related
        }
        return result
    }

    func signaturesRelatedTo(_ source: Type, _ target: Type, _ kind: SignatureKind, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        if relation === c.identityRelation {
            return signaturesIdenticalTo(source, target, kind)
        }
        // With respect to signatures, the anyFunctionType wildcard is a subtype of every other function type.
        if source == c.anyFunctionType {
            return .true
        }
        if target == c.anyFunctionType {
            return .false
        }
        let sourceSignatures = c.getSignaturesOfType(source, kind)
        let targetSignatures = c.getSignaturesOfType(target, kind)
        if kind == .construct && !sourceSignatures.isEmpty && !targetSignatures.isEmpty {
            let sourceIsAbstract = sourceSignatures[0].flags.has(.abstract)
            let targetIsAbstract = targetSignatures[0].flags.has(.abstract)
            if sourceIsAbstract && !targetIsAbstract {
                // An abstract constructor type is not assignable to a non-abstract constructor type
                // as it would otherwise be possible to new an abstract class. Note that the assignability
                // check we perform for an extends clause excludes construct signatures from the target,
                // so this check never proceeds.
                if reportErrors {
                    reportError(.cannot_assign_an_abstract_constructor_type_to_a_non_abstract_constructor_type)
                }
                return .false
            }
            if !constructorVisibilitiesAreCompatible(sourceSignatures[0], targetSignatures[0], reportErrors) {
                return .false
            }
        }
        var result = Ternary.true
        if source.objectFlags.has(.instantiated) && target.objectFlags.has(.instantiated) && source.symbol == target.symbol || source.objectFlags.has(.reference) && target.objectFlags.has(.reference) && source.target == target.target {
            // We have instantiations of the same anonymous type (which typically will be the type of a
            // method). Simply do a pairwise comparison of the signatures in the two signature lists instead
            // of the much more expensive N * M comparison matrix we explore below. We erase type parameters
            // as they are known to always be the same.
            for i in 0..<targetSignatures.count {
                let related = signatureRelatedTo(sourceSignatures[i], targetSignatures[i], true, reportErrors, intersectionState)
                if related == .false {
                    return .false
                }
                result &= related
            }
        } else if sourceSignatures.count == 1 && targetSignatures.count == 1 {
            // For simple functions (functions with a single signature) we only erase type parameters for
            // the comparable relation. Otherwise, if the source signature is generic, we instantiate it
            // in the context of the target signature before checking the relationship. Ideally we'd do
            // this regardless of the number of signatures, but the potential costs are prohibitive due
            // to the quadratic nature of the logic below.
            let eraseGenerics = relation === c.comparableRelation
            result = signatureRelatedTo(sourceSignatures[0], targetSignatures[0], eraseGenerics, reportErrors, intersectionState)
        } else {
            outer: for t in targetSignatures {
                let saveErrorState = getErrorState()
                // Only elaborate errors from the first failure
                var shouldElaborateErrors = reportErrors
                for s in sourceSignatures {
                    let related = signatureRelatedTo(s, t, true, shouldElaborateErrors, intersectionState)
                    if related != .false {
                        result &= related
                        restoreErrorState(saveErrorState)
                        continue outer
                    }
                    shouldElaborateErrors = false
                }
                if shouldElaborateErrors {
                    reportError(.type_0_provides_no_match_for_the_signature_1, [.string(c.typeToString(source)), .string(c.signatureToString(t))])
                }
                return .false
            }
        }
        return result
    }

    func constructorVisibilitiesAreCompatible(_ sourceSignature: Signature, _ targetSignature: Signature, _ reportErrors: Bool) -> Bool {
        if sourceSignature.declaration.isNone || targetSignature.declaration.isNone {
            return true
        }
        let sourceAccessibility = sourceSignature.declaration.modifierFlags & .nonPublicAccessibilityModifier
        let targetAccessibility = targetSignature.declaration.modifierFlags & .nonPublicAccessibilityModifier
        // A public, protected and private signature is assignable to a private signature.
        if targetAccessibility == .private {
            return true
        }
        // A public and protected signature is assignable to a protected signature.
        if targetAccessibility == .protected && sourceAccessibility != .private {
            return true
        }
        // Only a public signature is assignable to public signature.
        if targetAccessibility != .protected && sourceAccessibility.isEmpty {
            return true
        }
        if reportErrors {
            reportError(.cannot_assign_a_0_constructor_type_to_a_1_constructor_type, [.string(visibilityToString(sourceAccessibility)), .string(visibilityToString(targetAccessibility))])
        }
        return false
    }

    // See signatureAssignableTo, compareSignaturesIdentical
    func signatureRelatedTo(_ source: Signature, _ target: Signature, _ erase: Bool, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        var source = source
        var target = target
        var checkMode = SignatureCheckMode.none
        if relation === c.subtypeRelation {
            checkMode = .strictTopSignature
        } else if relation === c.strictSubtypeRelation {
            checkMode = .strictTopSignature | .strictArity
        }
        if erase {
            source = c.getErasedSignature(source)
            target = c.getErasedSignature(target)
        }
        func isRelatedToWorker(_ source: Type, _ target: Type, _ reportErrors: Bool) -> Ternary {
            return isRelatedToEx(source, target, .both, reportErrors, nil, intersectionState)
        }
        return c.compareSignaturesRelated(source, target, checkMode, reportErrors, reportError, isRelatedToWorker, c.reportUnreliableMapper)
    }

    func signaturesIdenticalTo(_ source: Type, _ target: Type, _ kind: SignatureKind) -> Ternary {
        let sourceSignatures = c.getSignaturesOfType(source, kind)
        let targetSignatures = c.getSignaturesOfType(target, kind)
        if sourceSignatures.count != targetSignatures.count {
            return .false
        }
        var result = Ternary.true
        for i in 0..<sourceSignatures.count {
            let related = c.compareSignaturesIdentical(sourceSignatures[i], targetSignatures[i], false, false, false, isRelatedToSimple)
            if related == .false {
                return .false
            }
            result &= related
        }
        return result
    }

    func indexSignaturesRelatedTo(_ source: Type, _ target: Type, _ sourceIsPrimitive: Bool, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        if relation === c.identityRelation {
            return indexSignaturesIdenticalTo(source, target)
        }
        let indexInfos = c.getIndexInfosOfType(target)
        let targetHasStringIndex = indexInfos.some({ info in info.keyType == c.stringType })
        var result = Ternary.true
        for targetInfo in indexInfos {
            var related: Ternary = 0
            if relation !== c.strictSubtypeRelation && !sourceIsPrimitive && targetHasStringIndex && targetInfo.valueType.flags.has(.any) {
                related = .true
            } else if c.isGenericMappedType(source) && targetHasStringIndex {
                related = isRelatedTo(c.getTemplateTypeFromMappedType(source), targetInfo.valueType, .both, reportErrors)
            } else {
                related = typeRelatedToIndexInfo(source, targetInfo, reportErrors, intersectionState)
            }
            if related == .false {
                return .false
            }
            result &= related
        }
        return result
    }

    func typeRelatedToIndexInfo(_ source: Type, _ targetInfo: IndexInfo, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        let sourceInfo = c.getApplicableIndexInfo(source, targetInfo.keyType)
        if sourceInfo.exists {
            return indexInfoRelatedTo(sourceInfo, targetInfo, reportErrors, intersectionState)
        }
        // Intersection constituents are never considered to have an inferred index signature. Also, in the strict subtype relation,
        // only fresh object literals are considered to have inferred index signatures. This ensures { [x: string]: xxx } <: {} but
        // not vice-versa. Without this rule, those types would be mutual strict subtypes.
        if !intersectionState.has(.source) && (relation !== c.strictSubtypeRelation || source.objectFlags.has(.freshLiteral)) && c.isObjectTypeWithInferableIndex(source) {
            return membersRelatedToIndexInfo(source, targetInfo, reportErrors, intersectionState)
        }
        if reportErrors {
            reportError(.index_signature_for_type_0_is_missing_in_type_1, [.string(c.typeToString(targetInfo.keyType)), .string(c.typeToString(source))])
        }
        return .false
    }

    func membersRelatedToIndexInfo(_ source: Type, _ targetInfo: IndexInfo, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        var result = Ternary.true
        let keyType = targetInfo.keyType
        var props: Slice<Symbol> = .none
        if source.flags.has(.intersection) {
            props = c.getPropertiesOfUnionOrIntersectionType(source)
        } else {
            props = c.getPropertiesOfObjectType(source)
        }
        for prop in props {
            // Skip over ignored JSX and symbol-named members
            if isIgnoredJsxProperty(source, prop) {
                continue
            }
            if c.isApplicableIndexType(c.getLiteralTypeFromProperty(prop, .stringOrNumberLiteralOrUnique, false), keyType) {
                let propType = c.getNonMissingTypeOfSymbol(prop)
                var t: Type = .none
                if c.exactOptionalPropertyTypes || propType.flags.has(.undefined) || keyType == c.numberType || !prop.flags.has(.optional) {
                    t = propType
                } else {
                    t = c.getTypeWithFacts(propType, .neUndefined)
                }
                let related = isRelatedToEx(t, targetInfo.valueType, .both, reportErrors, nil, intersectionState)
                if related == .false {
                    if reportErrors {
                        reportError(.property_0_is_incompatible_with_index_signature, [.string(c.symbolToString(prop))])
                    }
                    return .false
                }
                result &= related
            }
        }
        for info in c.getIndexInfosOfType(source) {
            if c.isApplicableIndexType(info.keyType, keyType) {
                let related = indexInfoRelatedTo(info, targetInfo, reportErrors, intersectionState)
                if !(related != .false) {
                    return .false
                }
                result &= related
            }
        }
        return result
    }

    func indexInfoRelatedTo(_ sourceInfo: IndexInfo, _ targetInfo: IndexInfo, _ reportErrors: Bool, _ intersectionState: IntersectionState) -> Ternary {
        let related = isRelatedToEx(sourceInfo.valueType, targetInfo.valueType, .both, reportErrors, nil, intersectionState)
        if related == .false && reportErrors {
            if sourceInfo.keyType == targetInfo.keyType {
                reportError(.x_0_index_signatures_are_incompatible, [.string(c.typeToString(sourceInfo.keyType))])
            } else {
                reportError(.x_0_and_1_index_signatures_are_incompatible, [.string(c.typeToString(sourceInfo.keyType)), .string(c.typeToString(targetInfo.keyType))])
            }
        }
        return related
    }

    func indexSignaturesIdenticalTo(_ source: Type, _ target: Type) -> Ternary {
        let sourceInfos = c.getIndexInfosOfType(source)
        let targetInfos = c.getIndexInfosOfType(target)
        if sourceInfos.count != targetInfos.count {
            return .false
        }
        for targetInfo in targetInfos {
            let sourceInfo = c.getIndexInfoOfType(source, targetInfo.keyType)
            if !(sourceInfo.exists && isRelatedTo(sourceInfo.valueType, targetInfo.valueType, .both, false) != .false && sourceInfo.isReadonly == targetInfo.isReadonly) {
                return .false
            }
        }
        return .true
    }

    func reportErrorResults(_ originalSource: Type, _ originalTarget: Type, _ source: Type, _ target: Type, _ headMessage: Message!) {
        var source = source
        var target = target
        let sourceHasBase = c.getSingleBaseForNonAugmentingSubtype(originalSource).exists
        let targetHasBase = c.getSingleBaseForNonAugmentingSubtype(originalTarget).exists
        if originalSource.alias.exists || sourceHasBase {
            source = originalSource
        }
        if originalTarget.alias.exists || targetHasBase {
            target = originalTarget
        }
        if source.flags.has(.object) && target.flags.has(.object) {
            tryElaborateArrayLikeErrors(source, target, true)
        }
        if source.flags.has(.object) && target.flags.has(.primitive) {
            tryElaborateErrorsForPrimitivesAndObjects(source, target)
        } else if source.symbol.exists && source.flags.has(.object) && c.globalObjectType == source {
            reportError(.the_Object_type_is_assignable_to_very_few_other_types_Did_you_mean_to_use_the_any_type_instead)
        } else if source.objectFlags.has(.jsxAttributes) && target.flags.has(.intersection) {
            let targetTypes = target.types
            let intrinsicAttributes = c.getJsxType(jsxNames.intrinsicAttributes, errorNode)
            let intrinsicClassAttributes = c.getJsxType(jsxNames.intrinsicClassAttributes, errorNode)
            if !c.isErrorType(intrinsicAttributes) && !c.isErrorType(intrinsicClassAttributes) && (targetTypes.contains(intrinsicAttributes) || targetTypes.contains(intrinsicClassAttributes)) {
                return
            }
        } else if originalTarget.flags.has(.intersection) && originalTarget.objectFlags.has(.isNeverIntersection) {
            var message: Message! = Message.the_intersection_0_was_reduced_to_never_because_property_1_has_conflicting_types_in_some_constituents
            var prop = c.getPropertiesOfUnionOrIntersectionType(originalTarget).find(c.isDiscriminantWithNeverType)
            if prop.isNone {
                message = .the_intersection_0_was_reduced_to_never_because_property_1_exists_in_multiple_constituents_and_is_private_in_some
                prop = c.getPropertiesOfUnionOrIntersectionType(originalTarget).find(isConflictingPrivateProperty)
            }
            if prop.exists {
                reportError(message, [.string(c.typeToStringEx(originalTarget, .none, .noTypeReduction, .none)), .string(c.symbolToString(prop))])
            }
        }
        reportRelationError(headMessage, source, target)
        if source.flags.has(.typeParameter) && source.symbol.exists && !source.symbol.declarationList.isEmpty && c.getConstraintOfType(source).isNone {
            let syntheticParam = c.cloneTypeParameter(source)
            syntheticParam.constraint = c.instantiateType(target, newSimpleTypeMapper(source, syntheticParam))
            if c.hasNonCircularBaseConstraint(syntheticParam) {
                let targetConstraintString = c.typeToString(target)
                relatedInfo.append(newDiagnosticForNode(source.symbol.declarationList[0], .this_type_parameter_might_need_an_extends_0_constraint, [.string(targetConstraintString)]))
            }
        }
    }

    func reportRelationError(_ message: Message!, _ source: Type, _ target: Type) {
        var message: Message! = message
        let (sourceType, targetType) = c.getTypeNamesForErrorDisplay(source, target)
        var generalizedSource = source
        var generalizedSourceType = sourceType
        // Don't generalize on 'never' - we really want the original type
        // to be displayed for use-cases like 'assertNever'.
        if !target.flags.has(.never) && isLiteralType(source) && !c.typeCouldHaveTopLevelSingletonTypes(target) {
            generalizedSource = c.getBaseTypeOfLiteralType(source)
            generalizedSourceType = c.getTypeNameForErrorDisplay(generalizedSource)
        }
        // If `target` is of indexed access type (and `source` it is not), we use the object type of `target` for better error reporting
        var targetFlags: TypeFlags = .none
        if target.flags.has(.indexedAccess) && !source.flags.has(.indexedAccess) {
            targetFlags = target.objectType.flags
        } else {
            targetFlags = target.flags
        }
        if targetFlags.has(.typeParameter) && target != c.markerSuperTypeForCheck && target != c.markerSubTypeForCheck {
            let constraint = c.getBaseConstraintOfType(target)
            if isDistributedTypeParameter(target) && c.isTypeAssignableTo(generalizedSource, target.constraint) {
                reportError(.x_0_is_only_assignable_to_the_non_distributed_1_but_1_has_been_distributed_here, [.string(generalizedSourceType), .string(targetType)])
            } else if constraint.exists && c.isTypeAssignableTo(generalizedSource, constraint) {
                reportError(.x_0_is_assignable_to_the_constraint_of_type_1_but_1_could_be_instantiated_with_a_different_subtype_of_constraint_2, [.string(generalizedSourceType), .string(targetType), .string(c.typeToString(constraint))])
            } else if constraint.exists && c.isTypeAssignableTo(source, constraint) {
                reportError(.x_0_is_assignable_to_the_constraint_of_type_1_but_1_could_be_instantiated_with_a_different_subtype_of_constraint_2, [.string(sourceType), .string(targetType), .string(c.typeToString(constraint))])
            } else {
                errorChain = nil  // Only report this error once
                reportError(.x_0_could_be_instantiated_with_an_arbitrary_type_which_could_be_unrelated_to_1, [.string(targetType), .string(generalizedSourceType)])
            }
        }
        if message == nil {
            if relation === c.comparableRelation {
                message = .type_0_is_not_comparable_to_type_1
            } else if sourceType == targetType {
                message = .type_0_is_not_assignable_to_type_1_Two_different_types_with_this_name_exist_but_they_are_unrelated
            } else if c.exactOptionalPropertyTypes && !c.getExactOptionalUnassignableProperties(source, target).isEmpty {
                message = .type_0_is_not_assignable_to_type_1_with_exactOptionalPropertyTypes_Colon_true_Consider_adding_undefined_to_the_types_of_the_target_s_properties
            } else {
                if source.flags.has(.stringLiteral) && target.flags.has(.union) {
                    let suggestedType = c.getSuggestedTypeForNonexistentStringLiteralType(source, target)
                    if suggestedType.exists {
                        reportError(.type_0_is_not_assignable_to_type_1_Did_you_mean_2, [.string(generalizedSourceType), .string(targetType), .string(c.typeToString(suggestedType))])
                        return
                    }
                }
                message = .type_0_is_not_assignable_to_type_1
            }
        } else if message == .argument_of_type_0_is_not_assignable_to_parameter_of_type_1 && c.exactOptionalPropertyTypes && !c.getExactOptionalUnassignableProperties(source, target).isEmpty {
            message = .argument_of_type_0_is_not_assignable_to_parameter_of_type_1_with_exactOptionalPropertyTypes_Colon_true_Consider_adding_undefined_to_the_types_of_the_target_s_properties
        }
        switch getChainMessage(0) {
        // Suppress if next message is an excess property error
        case .object_literal_may_only_specify_known_properties_and_0_does_not_exist_in_type_1, .object_literal_may_only_specify_known_properties_but_0_does_not_exist_in_type_1_Did_you_mean_to_write_2:
            return
        // Suppress if next message is an excessive complexity/stack depth message for source and target or a readonly
        // vs. mutable error for source and target
        case .excessive_complexity_comparing_types_0_and_1, .the_type_0_is_readonly_and_cannot_be_assigned_to_the_mutable_type_1:
            if chainArgsMatch([.string(generalizedSourceType), .string(targetType)]) {
                return
            }
        // Suppress if next message is a missing property message for source and target and we're not
        // reporting on conversion or interface implementation
        case .property_0_is_missing_in_type_1_but_required_in_type_2:
            if !isConversionOrInterfaceImplementationMessage(message) && chainArgsMatch([.none, .string(generalizedSourceType), .string(targetType)]) {
                return
            }
        // Suppress if next message is a missing property message for source and target and we're not
        // reporting on conversion or interface implementation
        case .type_0_is_missing_the_following_properties_from_type_1_Colon_2_and_3_more, .type_0_is_missing_the_following_properties_from_type_1_Colon_2:
            if !isConversionOrInterfaceImplementationMessage(message) && chainArgsMatch([.string(generalizedSourceType), .string(targetType)]) {
                return
            }
        default:
            break
        }
        reportError(message, [.string(generalizedSourceType), .string(targetType)])
    }

    func reportError(_ message: Message!, _ args: [LiteralValue] = []) {
        var message: Message! = message
        if message == .types_of_property_0_are_incompatible {
            // Suppress if next message is an excess property error
            switch getChainMessage(0) {
            case .object_literal_may_only_specify_known_properties_and_0_does_not_exist_in_type_1, .object_literal_may_only_specify_known_properties_but_0_does_not_exist_in_type_1_Did_you_mean_to_write_2:
                return
            default:
                break
            }
            // Transform a property incompatibility message for property 'x' followed by some elaboration message
            // followed by a signature return type incompatibility message into a single return type incompatibility
            // message for 'x()' or 'x(...)'
            var arg: Text = .none
            switch getChainMessage(1) {
            case .call_signatures_with_no_arguments_have_incompatible_return_types_0_and_1:
                arg = getPropertyNameArg(args[0]) + Text("()")
            case .construct_signatures_with_no_arguments_have_incompatible_return_types_0_and_1:
                arg = Text("new ") + getPropertyNameArg(args[0]) + Text("()")
            case .call_signature_return_types_0_and_1_are_incompatible:
                arg = getPropertyNameArg(args[0]) + Text("(...)")
            case .construct_signature_return_types_0_and_1_are_incompatible:
                arg = Text("new ") + getPropertyNameArg(args[0]) + Text("(...)")
            default:
                break
            }
            if !arg.isEmpty {
                message = .the_types_returned_by_0_are_incompatible_between_these_types
                args[0] = arg
                errorChain = errorChain.next.next
            }
            // Transform a property incompatibility message for property 'x' followed by some elaboration message
            // followed by a property incompatibility message for property 'y' into a single property incompatibility
            // message for 'x.y'
            switch getChainMessage(1) {
            case .types_of_property_0_are_incompatible, .the_types_of_0_are_incompatible_between_these_types, .the_types_returned_by_0_are_incompatible_between_these_types:
                let head = getPropertyNameArg(args[0])
                let tail = getPropertyNameArg(errorChain.next.args[0])
                let arg = addToDottedName(head, tail)
                errorChain = errorChain.next.next
                if message == .types_of_property_0_are_incompatible {
                    message = .the_types_of_0_are_incompatible_between_these_types
                }
                reportError(message, [.string(arg)])
                return
            default:
                break
            }
        }
        errorChain = ErrorChain(next: errorChain, message: message, args: args)
    }

    func getChainMessage(_ index: Int) -> Message! {
        var index = index
        var e: ErrorChain! = errorChain
        while true {
            if e == nil {
                return nil
            }
            if index == 0 {
                return e.message
            }
            e = e.next
            index -= 1
        }
    }

    // Return true if the arguments of the first entry on the error chain match the
    // given arguments (where nil acts as a wildcard).
    func chainArgsMatch(_ args: [LiteralValue] = []) -> Bool {
        for (i, a) in args {
            if a.exists && a != errorChain.args[i] {
                return false
            }
        }
        return true
    }

    func traceUnionsOrIntersectionsTooLarge(_ source: Type, _ target: Type) {
        let tr: Tracer! = c.tracer
        if tr == nil {
            return
        }
        if source.flags.has(.unionOrIntersection) && target.flags.has(.unionOrIntersection) {
            if (source.objectFlags & target.objectFlags).has(.primitiveUnion) {
                // There's a fast path for comparing primitive unions
                return
            }
            let sourceSize = source.types.count
            let targetSize = target.types.count
            if sourceSize * targetSize > 1_000_000 {
                tr.instant(.checkTypes, Text("traceUnionsOrIntersectionsTooLarge_DepthLimit"), Table<Text, LiteralValue>([(Text("sourceId"), source.id), (Text("sourceSize"), .number(sourceSize)), (Text("targetId"), target.id), (Text("targetSize"), .number(targetSize))]))
            }
        }
    }
}
