extension Checker {
    func markLinkedReferences(_ location: Node, _ hint: ReferenceHint, _ propSymbol: Symbol, _ parentType: Type) {
        if !canCollectSymbolAliasAccessibilityData {
            return
        }
        if location.flags.has(.ambient) && !(location.kind == .propertySignature) && !(location.kind == .propertyDeclaration) {
            // References within types and declaration files are never going to contribute to retaining a JS import,
            // except for properties (which can be decorated).
            return
        }
        switch hint {
        case .identifier:
            markIdentifierAliasReferenced(location)
        case .property:
            markPropertyAliasReferenced(location, propSymbol, parentType)
        case .exportAssignment:
            markExportAssignmentAliasReferenced(location)
        case .jsx:
            markJsxAliasReferenced(location)
        case .exportImportEquals:
            markImportEqualsAliasReferenced(location)
        case .exportSpecifier:
            markExportSpecifierAliasReferenced(location)
        case .decorator:
            markDecoratorAliasReferenced(location)
        case .unspecified:
            if location.flags.has(.inWithStatement) {
                // We cannot answer semantic questions within a with block, do not proceed any further
                return
            }
            if isJsxTagName(location) && isJsxIntrinsicTagName(location) {
                return  // builtin JSX tag names aren't real type refs by most metrics, but are expressions, so must be filtered
            }
            if location.kind == .identifier {
                // A shorthand property with an object-assignment-initializer (e.g. `{ s = 5 }`) is only valid inside a
                // destructuring assignment target. When it appears in an ordinary object literal expression, the checker
                // checks the initializer and never resolves the property name, so resolving it here would report a spurious
                // "No value exists in scope for the shorthand property" diagnostic. Skip such names to match checking.
                if case let parent = location.parent, parent.kind == .shorthandPropertyAssignment, parent.name == location, parent.asShorthandPropertyAssignment.objectAssignmentInitializer.exists, !isAssignmentTarget(parent.parent) {
                    return
                }
                let res = findManyAncestors(location, ([{ $0.kind == .metaProperty }, { $0.kind == .decorator }, isForInOrOfStatement, { $0.kind == .computedPropertyName }, { $0.kind == .heritageClause }] as [(Node) -> Bool]))
                let metaProperty = res[0]
                let decorator = res[1]
                let forNode = res[2]
                let computedName = res[3]
                let heritageClause = res[4]
                if metaProperty.exists {
                    return  // identifiers in meta properties shouldn't be resolved, but are expressions, so must be filtered
                }
                if decorator.exists {
                    // Decorators on nodes that cannot be decorated (e.g. class expressions, static blocks,
                    // `this` parameters) are never resolved during normal checking, so resolving them here would
                    // report spurious diagnostics. Only bail out for such invalid-position decorators; valid
                    // decorator expressions must still be resolved and marked for emit.
                    let decorated = decorator.parent
                    if decorated.exists && !nodeCanBeDecorated(legacyDecorators, decorated, decorated.parent, decorated.parent.parent) {
                        return
                    }
                }
                // The right-hand side of a 'for-in'/'for-of' statement whose initializer is an empty variable
                // declaration list (a grammar error, e.g. `for (var of X)`) is never checked, because the RHS
                // is only checked while inferring the type of a variable declaration and there is none here.
                // Resolving identifiers in the RHS here would report spurious diagnostics.
                if forNode.exists {
                    let data = forNode.asForInOrOfStatement
                    if data.initializer.kind == .variableDeclarationList && data.initializer.asVariableDeclarationList.declarations.nodes.isEmpty && data.expression.exists && (location == data.expression || isNodeDescendantOf(location, data.expression)) {
                        return
                    }
                }
                if computedName.exists {
                    if isInvalidComputedPropertyName(computedName) {
                        return
                    }
                }
                if heritageClause.exists {
                    // extends heritage clauses on interfaces are not expressions and are unchecked if they are
                    if heritageClause.parent.kind == .interfaceDeclaration {
                        return
                    }
                    // On a class, only the first `extends` type is resolved as a value (the base class); any
                    // additional `extends` types are grammar errors (e.g. `class C extends A extends B` or
                    // `class C extends A, B`) and are never resolved during checking.
                    if heritageClause.parent.isClassLike && heritageClause.asHeritageClause.token == .extendsKeyword {
                        if case let firstExtends = getClassExtendsHeritageElement(heritageClause.parent), firstExtends.exists, location != firstExtends, !isNodeDescendantOf(location, firstExtends) {
                            return
                        }
                    }
                }
                // Identifiers in expression contexts are emitted, so we need to follow their referenced aliases and mark them as used
                // Some non-expression identifiers are also treated as expression identifiers for this purpose, eg, `a` in `b = {a}` or `q` in `import r = q`
                // This is the exception, rather than the rule - most non-expression identifiers are declaration names.
                if (isExpressionNode(location) || location.parent.kind == .shorthandPropertyAssignment) && shouldMarkIdentifierAliasReferenced(location) {
                    if isPropertyAccessOrQualifiedName(location.parent) {
                        var left: Node = .none
                        if location.parent.kind == .propertyAccessExpression {
                            left = location.parent.expression
                        } else {
                            left = location.parent.asQualifiedName.left
                        }
                        if left != location {
                            return  // Only mark the LHS (the RHS is a property lookup)
                        }
                    }
                    markIdentifierAliasReferenced(location)
                    return
                }
            }
            if isPropertyAccessOrQualifiedName(location) {
                var topProp = location
                while isPropertyAccessOrQualifiedName(topProp) {
                    // Names in an import type's qualifier (`ns.y` in `typeof import("./b").ns.y`) are exports of the imported module, not references to this file's imports
                    if isPartOfTypeNode(topProp) || isImportTypeQualifierPart(topProp).exists {
                        return
                    }
                    topProp = topProp.parent
                }
                markPropertyAliasReferenced(location, .none, .none)
                return
            }
            if location.kind == .exportAssignment {
                markExportAssignmentAliasReferenced(location)
                return
            }
            if isJsxOpeningLikeElement(location) || location.kind == .jsxOpeningFragment {
                markJsxAliasReferenced(location)
                return
            }
            if location.kind == .importEqualsDeclaration {
                if isInternalModuleImportEqualsDeclaration(location) || checkExternalImportOrExportDeclaration(location) {
                    markImportEqualsAliasReferenced(location)
                    return
                }
                return
            }
            if location.kind == .exportSpecifier {
                markExportSpecifierAliasReferenced(location)
                return
            }
            if !compilerOptions.emitDecoratorMetadata.isTrue {
                return
            }
            if !canHaveDecorators(location) || !hasDecorators(location) || location.modifiers.isNone || !nodeCanBeDecorated(legacyDecorators, location, location.parent, location.parent.parent) {
                return
            }
            markDecoratorAliasReferenced(location)
            return
        default:
            fatalError("Unhandled reference hint")
        }
    }

    func markIdentifierAliasReferenced(_ location: Node) {
        if isThisInTypeQuery(location) {
            return
        }
        let symbol = getResolvedSymbol(location)
        if symbol.exists && symbol != argumentsSymbol && symbol != unknownSymbol {
            markAliasReferenced(symbol, location)
        }
    }

    func markPropertyAliasReferenced(_ location: Node, _ propSymbol: Symbol, _ parentType: Type) {
        if isPartOfImportEqualsModuleReference(location) {
            return
        }
        var left: Node = .none
        if location.kind == .propertyAccessExpression {
            left = location.expression
        } else {
            left = location.asQualifiedName.left
        }
        if isThisIdentifier(left) || !(left.kind == .identifier) {
            return
        }
        let parentSymbol = getResolvedSymbol(left)
        if parentSymbol.isNone || parentSymbol == unknownSymbol {
            return
        }
        // In `Foo.Bar.Baz`, 'Foo' is not referenced if 'Bar' is a const enum or a module containing only const enums.
        // `Foo` is also not referenced in `enum FooCopy { Bar = Foo.Bar }`, because the enum member value gets inlined
        // here even if `Foo` is not a const enum.
        //
        // The exceptions are:
        //   1. if 'isolatedModules' is enabled, because the const enum value will not be inlined, and
        //   2. if 'preserveConstEnums' is enabled and the expression is itself an export, e.g. `export = Foo.Bar.Baz`.
        //
        // The property lookup is deferred as much as possible, in as many situations as possible, to avoid alias marking
        // pulling on types/symbols it doesn't strictly need to.
        if compilerOptions.getIsolatedModules() || (compilerOptions.shouldPreserveConstEnums() && isExportOrExportExpression(location)) {
            markAliasReferenced(parentSymbol, location)
            return
        }
        // Hereafter, this relies on type checking - but every check prior to this only used symbol information
        var leftType = parentType
        if leftType.isNone {
            leftType = checkExpressionCached(left)
        }
        if isTypeAny(leftType) || leftType == silentNeverType {
            markAliasReferenced(parentSymbol, location)
            return
        }
        var prop = propSymbol
        if prop.isNone && parentType.isNone {
            var right: Node = .none
            if location.kind == .propertyAccessExpression {
                right = location.asPropertyAccessExpression.name
            } else {
                right = location.asQualifiedName.right
            }
            var lexicallyScopedSymbol: Symbol = .none
            if right.kind == .privateIdentifier {
                lexicallyScopedSymbol = lookupSymbolForPrivateIdentifierDeclaration(right.text, right)
            }
            let assignmentKind = getAssignmentTargetKind(location)
            var apparentType: Type = .none
            if assignmentKind != .none || isMethodAccessForCall(location) {
                apparentType = getApparentType(getWidenedType(leftType))
            } else {
                apparentType = getApparentType(leftType)
            }
            if right.kind == .privateIdentifier {
                if lexicallyScopedSymbol.exists {
                    prop = getPrivateIdentifierPropertyOfType(apparentType, lexicallyScopedSymbol)
                }
            } else {
                prop = getPropertyOfType(apparentType, right.text)
            }
        }
        if !(prop.exists && (prop.isConstEnumOrConstEnumOnlyModule || prop.flags.has(.enumMember) && location.parent.kind == .enumMember)) {
            markAliasReferenced(parentSymbol, location)
        }
    }

    func markExportAssignmentAliasReferenced(_ location: Node) {
        let id = location.expression
        if id.kind == .identifier {
            let sym = getExportSymbolOfValueSymbolIfExported(resolveEntityName(id, .all, true, true, location))
            if sym.exists {
                markAliasReferenced(sym, id)
            }
        }
    }

    func markJsxAliasReferenced(_ node: Node) {
        if getJsxNamespaceContainerForImplicitImport(node).exists {
            return
        }
        // The reactNamespace/jsxFactory's root symbol should be marked as 'used' so we don't incorrectly elide its import.
        // And if there is no reactNamespace/jsxFactory's symbol in scope when targeting React emit, we should issue an error.
        let jsxFactoryRefErr: Message! = compilerOptions.jsx == .react ? .this_JSX_tag_requires_0_to_be_in_scope_but_it_could_not_be_found : nil
        let jsxFactoryNamespace = getJsxNamespace(node)
        var jsxFactoryLocation = node
        if isJsxOpeningLikeElement(node) {
            jsxFactoryLocation = node.tagName
        }
        let shouldFactoryRefErr = compilerOptions.jsx != .preserve && compilerOptions.jsx != .reactNative
        // #38720/60122, allow null as jsxFragmentFactory
        var jsxFactorySym: Symbol = .none
        if !(node.kind == .jsxOpeningFragment && jsxFactoryNamespace == "null") {
            var flags = SymbolFlags.value
            if !shouldFactoryRefErr {
                flags &= ~.enum
            }
            jsxFactorySym = resolveName(jsxFactoryLocation, jsxFactoryNamespace, flags, jsxFactoryRefErr, true, false)
        }
        if jsxFactorySym.exists {
            // Mark local symbol as referenced here because it might not have been marked
            // if jsx emit was not jsxFactory as there wont be error being emitted
            symbolReferenced(jsxFactorySym, .all)
            // If react/jsxFactory symbol is alias, mark it as referenced
            if canCollectSymbolAliasAccessibilityData && jsxFactorySym.flags.has(.alias) && getTypeOnlyAliasDeclaration(jsxFactorySym).isNone {
                markAliasSymbolAsReferenced(jsxFactorySym)
            }
        }
        // if JsxFragment, additionally mark jsx pragma as referenced, since `getJsxNamespace` above would have resolved to only the fragment factory if they are distinct
        if node.kind == .jsxOpeningFragment {
            let file = node.sourceFile
            let entity = getJsxFactoryEntity(file.node)
            if entity.exists {
                let localJsxNamespace = getFirstIdentifier(entity).text
                var flags = SymbolFlags.value
                if !shouldFactoryRefErr {
                    flags &= ~.enum
                }
                resolveName(jsxFactoryLocation, localJsxNamespace, flags, jsxFactoryRefErr, true, false)
            }
        }
    }

    func markImportEqualsAliasReferenced(_ location: Node) {
        if hasSyntacticModifier(location, .export) {
            markExportAsReferenced(location)
        }
    }

    func markExportSpecifierAliasReferenced(_ location: Node) {
        if location.parent.parent.moduleSpecifier.isNone && !location.isTypeOnly && !location.parent.parent.isTypeOnly {
            let exportedName = location.propertyNameOrName
            if exportedName.kind == .stringLiteral {
                return  // Skip for invalid syntax like this: export { "x" }
            }
            let symbol = resolveName(exportedName, exportedName.text, .value | .type | .namespace | .alias, nil, true, false)
            if symbol.exists && (symbol == undefinedSymbol || symbol == globalThisSymbol || symbol.declarationList.exists && isGlobalSourceFile(getDeclarationContainer(symbol.declarationList[0]))) {
                // Do nothing, non-local symbol
            } else {
                var target = symbol
                if target.exists && target.flags.has(.alias) {
                    target = resolveAlias(target)
                }
                if target.isNone || getSymbolFlags(target).has(.value) {
                    markExportAsReferenced(location)  // marks export as used
                    markIdentifierAliasReferenced(exportedName)  // marks target of export as used
                }
            }
        }
    }

    func checkExternalEmitHelpers(_ location: Node, _ helpers: ExternalEmitHelpers) {
        if !compilerOptions.importHelpers.isTrue {
            return
        }
        let sourceFile = location.sourceFile
        if !isEffectiveExternalModule(sourceFile, compilerOptions) || location.flags.has(.ambient) {
            return
        }
        let helpersModule = resolveHelpersModule(sourceFile, location)
        if helpersModule == unknownSymbol {
            return
        }
        let links = sourceFileLinks.get(sourceFile)
        if links.requestedExternalEmitHelpers & helpers != helpers {
            let uncheckedHelpers = helpers & ~links.requestedExternalEmitHelpers
            for index in ExternalEmitHelpers.firstEmitHelper.raw.trailingZeroBitCount...ExternalEmitHelpers.lastEmitHelper.raw.trailingZeroBitCount {
                let helper = ExternalEmitHelpers.bit(index)
                if !uncheckedHelpers.has(helper) {
                    continue
                }
                for name in getHelperNames(helper) {
                    let symbol = resolveSymbol(getSymbol(getExportsOfModule(helpersModule), name, .value))
                    if symbol.isNone {
                        error(location, .this_syntax_requires_an_imported_helper_named_1_which_does_not_exist_in_0_Consider_upgrading_your_version_of_0, [.string(Text("tslib")), .string(name)])
                    } else if helper.has(.classPrivateFieldGet) {
                        if !hasSignatureWithArityGreaterThan(symbol, 3) {
                            error(location, .this_syntax_requires_an_imported_helper_named_1_with_2_parameters_which_is_not_compatible_with_the_one_in_0_Consider_upgrading_your_version_of_0, [.string(Text("tslib")), .string(name), .number(4)])
                        }
                    } else if helper.has(.classPrivateFieldSet) {
                        if !hasSignatureWithArityGreaterThan(symbol, 4) {
                            error(location, .this_syntax_requires_an_imported_helper_named_1_with_2_parameters_which_is_not_compatible_with_the_one_in_0_Consider_upgrading_your_version_of_0, [.string(Text("tslib")), .string(name), .number(5)])
                        }
                    }
                }
            }
        }
        links.requestedExternalEmitHelpers |= helpers
    }

    func hasSignatureWithArityGreaterThan(_ symbol: Symbol, _ arity: Int) -> Bool {
        for signature in getSignaturesOfSymbol(symbol) {
            if getParameterCount(signature) > arity {
                return true
            }
        }
        return false
    }

    func getHelperNames(_ helper: ExternalEmitHelpers) -> Slice<Text> {
        switch helper {
        case .rest:
            return .of(Text("__rest"))
        case .decorate:
            if legacyDecorators {
                return .of(Text("__decorate"))
            }
            return .of(Text("__esDecorate"), Text("__runInitializers"))
        case .metadata:
            return .of(Text("__metadata"))
        case .param:
            return .of(Text("__param"))
        case .awaiter:
            return .of(Text("__awaiter"))
        case .await:
            return .of(Text("__await"))
        case .asyncGenerator:
            return .of(Text("__asyncGenerator"))
        case .asyncDelegator:
            return .of(Text("__asyncDelegator"))
        case .asyncValues:
            return .of(Text("__asyncValues"))
        case .exportStar:
            return .of(Text("__exportStar"))
        case .importStar:
            return .of(Text("__importStar"))
        case .importDefault:
            return .of(Text("__importDefault"))
        case .makeTemplateObject:
            return .of(Text("__makeTemplateObject"))
        case .classPrivateFieldGet:
            return .of(Text("__classPrivateFieldGet"))
        case .classPrivateFieldSet:
            return .of(Text("__classPrivateFieldSet"))
        case .classPrivateFieldIn:
            return .of(Text("__classPrivateFieldIn"))
        case .setFunctionName:
            return .of(Text("__setFunctionName"))
        case .propKey:
            return .of(Text("__propKey"))
        case .addDisposableResourceAndDisposeResources:
            return .of(Text("__addDisposableResource"), Text("__disposeResources"))
        case .rewriteRelativeImportExtension:
            return .of(Text("__rewriteRelativeImportExtension"))
        default:
            fatalError("Unrecognized helper")
        }
    }

    func resolveHelpersModule(_ file: SourceFileNode, _ errorNode: Node) -> Symbol {
        let links = sourceFileLinks.get(file)
        if links.externalHelpersModule.isNone {
            let location = program.getImportHelpersImportSpecifier(file)
            var helpersModule = resolveExternalModule(location, Text("tslib"), .this_syntax_requires_an_imported_helper_but_module_0_cannot_be_found, errorNode, false, .none)
            if helpersModule.isNone {
                helpersModule = unknownSymbol
            }
            links.externalHelpersModule = helpersModule
        }
        return links.externalHelpersModule
    }

    func markDecoratorAliasReferenced(_ node: Node) {
        if compilerOptions.emitDecoratorMetadata.isFalseOrUnknown {
            return
        }
        let firstDecorator = node.decorators.first
        if firstDecorator.isNone {
            return
        }
        checkExternalEmitHelpers(firstDecorator, .metadata)
        // we only need to perform these checks if we are emitting serialized type metadata for the target of a decorator.
        switch node.kind {
        case .classDeclaration:
            let ctor = getFirstConstructorWithBody(node)
            if ctor.exists {
                for p in ctor.parameters.nodes {
                    markDecoratorMedataDataTypeNodeAsReferenced(getParameterTypeNodeForDecoratorCheck(p))
                }
            }
        case .getAccessor, .setAccessor:
            var otherKind = Kind.setAccessor
            if node.kind == .setAccessor {
                otherKind = .getAccessor
            }
            let otherAccessor = getDeclarationOfKind(getSymbolOfDeclaration(node), otherKind)
            var annotation = getAnnotatedAccessorTypeNode(node)
            if annotation.isNone && otherAccessor.exists {
                annotation = getAnnotatedAccessorTypeNode(otherAccessor)
            }
            markDecoratorMedataDataTypeNodeAsReferenced(annotation)
        case .methodDeclaration:
            for p in node.parameters.nodes {
                markDecoratorMedataDataTypeNodeAsReferenced(getParameterTypeNodeForDecoratorCheck(p))
            }
            markDecoratorMedataDataTypeNodeAsReferenced(node.type)
        case .propertyDeclaration:
            markDecoratorMedataDataTypeNodeAsReferenced(node.type)
        case .parameter:
            markDecoratorMedataDataTypeNodeAsReferenced(getParameterTypeNodeForDecoratorCheck(node))
            let containingSignature = node.parent
            for p in containingSignature.parameters.nodes {
                markDecoratorMedataDataTypeNodeAsReferenced(getParameterTypeNodeForDecoratorCheck(p))
            }
            markDecoratorMedataDataTypeNodeAsReferenced(containingSignature.type)
        default:
            break
        }
    }

    func getParameterTypeNodeForDecoratorCheck(_ node: Node) -> Node {
        let typeNode = node.type
        if node.asParameterDeclaration.dotDotDotToken.exists {
            return getRestParameterElementType(typeNode)
        }
        return typeNode
    }

    func markDecoratorMedataDataTypeNodeAsReferenced(_ node: Node) {
        let entityName = getEntityNameForDecoratorMetadata(node)
        if entityName.exists && isEntityName(entityName) {
            markEntityNameOrEntityExpressionAsReference(entityName, true)
        }
    }

    func getEntityNameForDecoratorMetadata(_ node: Node) -> Node {
        if node.isNone {
            return node
        }
        switch node.kind {
        case .intersectionType:
            return getEntityNameForDecoratorMetadataFromTypeList(node.asIntersectionTypeNode.types.nodes)
        case .unionType:
            return getEntityNameForDecoratorMetadataFromTypeList(node.asUnionTypeNode.types.nodes)
        case .conditionalType:
            return getEntityNameForDecoratorMetadataFromTypeList(.of(node.asConditionalTypeNode.trueType, node.asConditionalTypeNode.falseType))
        case .parenthesizedType:
            return getEntityNameForDecoratorMetadata(node.asParenthesizedTypeNode.type)
        case .namedTupleMember:
            return getEntityNameForDecoratorMetadata(node.asNamedTupleMember.type)
        case .typeReference:
            return node.asTypeReferenceNode.typeName
        default:
            break
        }
        return .none
    }

    func getEntityNameForDecoratorMetadataFromTypeList(_ typeNodes: Slice<Node>) -> Node {
        var commonEntityName: Node = .none
        for typeNode in typeNodes {
            if typeNode.kind == .neverKeyword {
                continue  // Always elide `never` from the union/intersection if possible
            }
            if !strictNullChecks && (typeNode.kind == .literalType && typeNode.asLiteralTypeNode.literal.kind == .nullKeyword || typeNode.kind == .undefinedKeyword) {
                continue  // Elide null and undefined from unions for metadata, just like what we did prior to the implementation of strict null checks
            }
            let individualEntityName = getEntityNameForDecoratorMetadata(typeNode)
            if individualEntityName.isNone {
                // Individual is something like string number
                // So it would be serialized to either that type or object
                // Safe to return here
                return .none
            }
            if commonEntityName.isNone {
                commonEntityName = individualEntityName
            } else {
                // Note this is in sync with the transformation that happens for type node.
                // Keep this in sync with serializeUnionOrIntersectionType
                // Verify if they refer to same entity and is identifier
                // return undefined if they dont match because we would emit object
                if !(commonEntityName.kind == .identifier) || !(individualEntityName.kind == .identifier) || commonEntityName.asIdentifier.text != individualEntityName.asIdentifier.text {
                    return .none
                }
            }
        }
        return commonEntityName
    }

    func markAliasReferenced(_ symbol: Symbol, _ location: Node) {
        if !canCollectSymbolAliasAccessibilityData {
            return
        }
        if isNonLocalAlias(symbol, .value) && !isInTypeQuery(location) {
            let target = resolveAlias(symbol)
            if getSymbolFlagsEx(symbol, true, false).has(.value | .exportValue) {
                // An alias resolving to a const enum cannot be elided if (1) 'isolatedModules' is enabled
                // (because the const enum value will not be inlined), or if (2) the alias is an export
                // of a const enum declaration that will be preserved.
                if compilerOptions.getIsolatedModules() || compilerOptions.shouldPreserveConstEnums() && isExportOrExportExpression(location) || !getExportSymbolOfValueSymbolIfExported(target).isConstEnumOrConstEnumOnlyModule {
                    markAliasSymbolAsReferenced(symbol)
                }
            }
        }
    }

    // When an alias symbol is referenced, we need to mark the entity it references as referenced and in turn repeat that until
    // we reach a non-alias or an exported entity (which is always considered referenced). We do this by checking the target of
    // the alias as an expression (which recursively takes us back here if the target references another alias).
    func markAliasSymbolAsReferenced(_ symbol: Symbol) {
        let links = aliasSymbolLinks.get(symbol)
        if !links.referenced {
            links.referenced = true
            let node = getDeclarationOfAliasSymbol(symbol)
            if node.isNone {
                fatalError("Unexpected nil in markAliasSymbolAsReferenced")
            }
            // We defer checking of the reference of an `import =` until the import itself is referenced,
            // This way a chain of imports can be elided if ultimately the final input is only used in a type
            // position.
            if node.kind == .importEqualsDeclaration && node.asImportEqualsDeclaration.moduleReference.kind != .externalModuleReference {
                if getSymbolFlags(resolveSymbol(symbol)).has(.value) {
                    // import foo = <symbol>
                    let left = getFirstIdentifier(node.asImportEqualsDeclaration.moduleReference)
                    markIdentifierAliasReferenced(left)
                }
            }
        }
    }

    func markExportAsReferenced(_ node: Node) {
        let symbol = getSymbolOfDeclaration(node)
        let target = resolveAlias(symbol)
        if target.exists {
            let markAlias = target == unknownSymbol || (getSymbolFlagsEx(symbol, true, false).has(.value) && !target.isConstEnumOrConstEnumOnlyModule)
            if markAlias {
                markAliasSymbolAsReferenced(symbol)
            }
        }
    }

    func markEntityNameOrEntityExpressionAsReference(_ typeName: Node, _ forDecoratorMetadata: Bool) {
        if typeName.isNone {
            return
        }
        let rootName = getFirstIdentifier(typeName)
        let meaning: SymbolFlags = (typeName.kind == .identifier ? .type : .namespace) | .alias
        let rootSymbol = resolveName(rootName, rootName.text, meaning, nil, true, false)
        if rootSymbol.exists && rootSymbol.flags.has(.alias) {
            if canCollectSymbolAliasAccessibilityData && symbolIsValue(rootSymbol) && !resolveAlias(rootSymbol).isConstEnumOrConstEnumOnlyModule && getTypeOnlyAliasDeclaration(rootSymbol).isNone {
                markAliasSymbolAsReferenced(rootSymbol)
            } else if forDecoratorMetadata && compilerOptions.getIsolatedModules() && compilerOptions.getEmitModuleKind() >= .es2015 && !symbolIsValue(rootSymbol) && !rootSymbol.declarationList.some(isTypeOnlyImportOrExportDeclaration) {
                let diag: Diagnostic! = error(typeName, .a_type_referenced_in_a_decorated_signature_must_be_imported_with_import_type_or_a_namespace_import_when_isolatedModules_and_emitDecoratorMetadata_are_enabled)
                var aliasDeclaration: Node = .none
                for decl in rootSymbol.declarationList {
                    if isAliasSymbolDeclaration(decl) {
                        aliasDeclaration = decl
                        break
                    }
                }
                if aliasDeclaration.exists {
                    diag.setRelatedInfo(.of(createDiagnosticForNode(aliasDeclaration, .x_0_was_imported_here, [.string(rootName.text)])))
                }
            }
        }
    }

    // If a TypeNode can be resolved to a value symbol imported from an external module, it is
    // marked as referenced to prevent import elision.
    func markTypeNodeAsReferenced(_ node: Node) {
        if node.exists {
            markEntityNameOrEntityExpressionAsReference(getEntityNameFromTypeNode(node), false)
        }
    }
}
