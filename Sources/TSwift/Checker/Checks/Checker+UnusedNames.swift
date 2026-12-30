extension Checker {
    func checkAliasSymbol(_ node: Node) {
        var symbol = getSymbolOfDeclaration(node)
        let target = resolveAlias(symbol)
        if target == unknownSymbol {
            return
        }
        // For external modules, `symbol` represents the local symbol for an alias.
        // This local symbol will merge any other local declarations (excluding other aliases)
        // and symbol.flags will contains combined representation for all merged declaration.
        // Based on symbol.flags we can compute a set of excluded meanings (meaning that resolved alias should not have,
        // otherwise it will conflict with some local declaration). Note that in addition to normal flags we include matching SymbolFlags.Export*
        // in order to prevent collisions with declarations that were exported from the current module (they still contribute to local names).
        symbol = getMergedSymbol(symbol.exportSymbol.or(symbol))
        let targetFlags = getSymbolFlags(target)
        // A type-only import/export will already have a grammar error in a JS file, so no need to issue more errors within
        if node.isInJavaScriptFile && !targetFlags.has(.value) && !isTypeOnlyImportOrExportDeclaration(node) {
            let errorNode = node.propertyNameOrName.or(node)
            assert(node.kind != .namespaceExport)
            if node.kind == .exportSpecifier {
                let diag: Diagnostic! = error(errorNode, .types_cannot_appear_in_export_declarations_in_JavaScript_files)
                if case let sourceSymbol = node.sourceFile.node.symbol, sourceSymbol.exists {
                    if case let alreadyExportedSymbol = sourceSymbol.exports[node.propertyNameOrName.text], alreadyExportedSymbol == target {
                        if case let exportingDeclaration = alreadyExportedSymbol.declarationList.find({ $0.kind == .jsTypeAliasDeclaration }), exportingDeclaration.exists {
                            diag.addRelatedInfo(newDiagnosticForNode(exportingDeclaration, .x_0_is_automatically_exported_here, [.string(alreadyExportedSymbol.name)]))
                        }
                    }
                }
            } else {
                var identifierText = symbol.name
                if errorNode.kind == .identifier {
                    identifierText = errorNode.text
                }
                var specifierText = Text("...")
                if case let importDeclaration = findAncestor(node, { n in isImportOrImportEqualsDeclaration(n) || n.kind == .variableDeclaration }), importDeclaration.exists {
                    if case let moduleSpecifier = moduleSpecifier(of: importDeclaration), moduleSpecifier.exists {
                        specifierText = moduleSpecifier.text
                    }
                }
                var importText = Text("import(\"") + specifierText + Text("\")")
                if node.kind == .importSpecifier {
                    importText = importText + Text(".") + identifierText
                }
                error(errorNode, .x_0_is_a_type_and_cannot_be_imported_in_JavaScript_files_Use_1_in_a_JSDoc_type_annotation, [.string(identifierText), .string(importText)])
            }
            return
        }
        let excludedMeanings: SymbolFlags = (symbol.flags.has(.value | .exportValue) ? .value : .none) | (symbol.flags.has(.type) ? .type : .none) | (symbol.flags.has(.namespace) ? .namespace : .none)
        if targetFlags.has(excludedMeanings) {
            let message: Message! = node.kind == .exportSpecifier ? .export_declaration_conflicts_with_exported_declaration_of_0 : .import_declaration_conflicts_with_local_declaration_of_0
            error(node, message, [.string(symbolToString(symbol))])
        } else if !(node.kind == .exportSpecifier) {
            // Look at 'compilerOptions.isolatedModules' and not 'getIsolatedModules(...)' (which considers 'verbatimModuleSyntax')
            // here because 'verbatimModuleSyntax' will already have an error for importing a type without 'import type'.
            let appearsValueyToTranspiler = compilerOptions.isolatedModules.isTrue && findAncestor(node, isTypeOnlyImportOrExportDeclaration).isNone
            if appearsValueyToTranspiler && symbol.flags.has(.value | .exportValue) {
                error(node, .import_0_conflicts_with_local_value_so_must_be_declared_with_a_type_only_import_when_isolatedModules_is_enabled, [.string(symbolToString(symbol)), .string(getIsolatedModulesLikeFlagName())])
            }
        }
        if compilerOptions.getIsolatedModules() && !isTypeOnlyImportOrExportDeclaration(node) && !node.flags.has(.ambient) {
            let typeOnlyAlias = getTypeOnlyAliasDeclaration(symbol)
            let isType = !targetFlags.has(.value)
            if isType || typeOnlyAlias.exists {
                switch node.kind {
                case .importClause, .importSpecifier, .importEqualsDeclaration:
                    if compilerOptions.verbatimModuleSyntax.isTrue {
                        assert(node.name.exists)
                        var message: Message!
                        if compilerOptions.verbatimModuleSyntax.isTrue && isInternalModuleImportEqualsDeclaration(node) {
                            message = .an_import_alias_cannot_resolve_to_a_type_or_type_only_declaration_when_verbatimModuleSyntax_is_enabled
                        } else if isType {
                            message = .x_0_is_a_type_and_must_be_imported_using_a_type_only_import_when_verbatimModuleSyntax_is_enabled
                        } else {
                            message = .x_0_resolves_to_a_type_only_declaration_and_must_be_imported_using_a_type_only_import_when_verbatimModuleSyntax_is_enabled
                        }
                        let name = node.propertyNameOrName.text
                        addTypeOnlyDeclarationRelatedInfo(error(node, message, [.string(name)]), isType ? .none : typeOnlyAlias, name)
                    }
                    if isType && node.kind == .importEqualsDeclaration && hasModifier(node, .export) {
                        error(node, .cannot_use_export_import_on_a_type_or_type_only_namespace_when_0_is_enabled, [.string(getIsolatedModulesLikeFlagName())])
                    }
                case .exportSpecifier:
                    // Don't allow re-exporting an export that will be elided when `--isolatedModules` is set.
                    // The exception is that `import type { A } from './a'; export { A }` is allowed
                    // because single-file analysis can determine that the export should be dropped.
                    if compilerOptions.verbatimModuleSyntax.isTrue || typeOnlyAlias.sourceFile != node.sourceFile {
                        let name = node.propertyNameOrName.text
                        var diagnostic: Diagnostic!
                        if isType {
                            diagnostic = error(node, .re_exporting_a_type_when_0_is_enabled_requires_using_export_type, [.string(getIsolatedModulesLikeFlagName())])
                        } else {
                            diagnostic = error(node, .x_0_resolves_to_a_type_only_declaration_and_must_be_re_exported_using_a_type_only_re_export_when_1_is_enabled, [.string(name), .string(getIsolatedModulesLikeFlagName())])
                        }
                        addTypeOnlyDeclarationRelatedInfo(diagnostic, isType ? .none : typeOnlyAlias, name)
                    }
                default:
                    break
                }
            }
            if compilerOptions.verbatimModuleSyntax.isTrue && !(node.kind == .importEqualsDeclaration) && !node.isInJavaScriptFile && program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                error(node, getVerbatimModuleSyntaxErrorMessage(node))
            } else if moduleKind == .preserve && !(node.kind == .importEqualsDeclaration) && !(node.kind == .variableDeclaration) && !(node.kind == .bindingElement) && program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                // In `--module preserve`, ESM input syntax emits ESM output syntax, but there will be times
                // when we look at the `impliedNodeFormat` of this file and decide it's CommonJS (i.e., currently,
                // only if the file extension is .cjs/.cts). To avoid that inconsistency, we disallow ESM syntax
                // in files that are unambiguously CommonJS in this mode.
                error(node, .eCMAScript_module_syntax_is_not_allowed_in_a_CommonJS_module_when_module_is_set_to_preserve)
            }
            if compilerOptions.verbatimModuleSyntax.isTrue && !isTypeOnlyImportOrExportDeclaration(node) && !node.flags.has(.ambient) && targetFlags.has(.constEnum) {
                let constEnumDeclaration = target.valueDeclaration
                if constEnumDeclaration.exists && constEnumDeclaration.flags.has(.ambient) {
                    error(node, .cannot_access_ambient_const_enums_when_0_is_enabled, [.string(getIsolatedModulesLikeFlagName())])
                }
            }
        }
        if node.kind == .importSpecifier {
            let targetSymbol = resolveAliasWithDeprecationCheck(symbol, node)
            if isDeprecatedSymbol(targetSymbol) && targetSymbol.declarationList.exists {
                addDeprecatedSuggestion(node, targetSymbol.declarationList, targetSymbol.name)
            }
        }
    }

    func areDeclarationFlagsIdentical(_ left: Node, _ right: Node) -> Bool {
        if left.kind == .parameter && right.kind == .variableDeclaration || left.kind == .variableDeclaration && right.kind == .parameter {
            // Differences in optionality between parameters and variables are allowed.
            return true
        }
        if isOptionalDeclaration(left) != isOptionalDeclaration(right) {
            return false
        }
        let interestingFlags = ModifierFlags.private | .protected | .async | .abstract | .readonly | .static
        return getSelectedModifierFlags(left, interestingFlags) == getSelectedModifierFlags(right, interestingFlags)
    }

    func checkTypeAliasDeclaration(_ node: Node) {
        // Grammar checking
        checkGrammarModifiers(node)
        checkTypeNameIsReserved(node.name, .type_alias_name_cannot_be_0)
        if !containerAllowsBlockScopedVariable(node.parent) {
            grammarErrorOnNode(node, .x_0_declarations_can_only_be_declared_inside_a_block, [.string(Text("type"))])
        }
        checkExportsOnMergedDeclarations(node)
        let typeNode = node.type
        let typeParameters = node.typeParameters.nodes
        checkTypeParameters(typeParameters)
        if typeNode.exists && typeNode.kind == .intrinsicKeyword {
            if !(typeParameters.isEmpty && node.name.text == "BuiltinIteratorReturn" || typeParameters.count == 1 && intrinsicTypeKinds[node.name.text] != .unknown) {
                error(typeNode, .the_intrinsic_keyword_can_only_be_used_to_declare_compiler_provided_intrinsic_types)
            }
            // The `intrinsic` keyword is a leaf type node with no child nodes to check,
            // so skipping the checkSourceElement below visits nothing.
            return  //nolint:customlint // intrinsic keyword has no children to check
        }
        checkSourceElement(typeNode)
        registerForUnusedIdentifiersCheck(node)
    }

    func checkTypeNameIsReserved(_ name: Node, _ message: Message!) {
        // TS 1.0 spec (April 2014): 3.6.1
        // The predefined type keywords are reserved and cannot be used as names of user defined types.
        switch name.text {
        case "any", "unknown", "never", "number", "bigint", "boolean", "string", "symbol", "void", "object", "undefined":
            error(name, message, [.string(name.text)])
        default:
            break
        }
    }

    func checkExportsOnMergedDeclarations(_ node: Node) {
        // If localSymbol is defined on node then node itself is exported - check is required.
        var symbol = node.localSymbol
        if symbol.isNone {
            // Local symbol is undefined => this declaration is non-exported.
            // However, symbol might contain other declarations that are exported.
            symbol = getSymbolOfDeclaration(node)
            if symbol.exportSymbol.isNone {
                // This is a pure local symbol (all declarations are non-exported) - no need to check anything.
                return
            }
        }
        if symbol.declarationList.count < 2 || !mergedExportsChecked.insert(symbol) {
            return
        }
        var exportedDeclarationSpaces = DeclarationSpaces.none
        var nonExportedDeclarationSpaces = DeclarationSpaces.none
        var defaultExportedDeclarationSpaces = DeclarationSpaces.none
        for d in symbol.declarationList {
            let declarationSpaces = getDeclarationSpaces(d)
            let effectiveDeclarationFlags = getEffectiveDeclarationFlags(d, .export | .default)
            if effectiveDeclarationFlags.has(.export) {
                if effectiveDeclarationFlags.has(.default) {
                    defaultExportedDeclarationSpaces |= declarationSpaces
                } else {
                    exportedDeclarationSpaces |= declarationSpaces
                }
            } else {
                nonExportedDeclarationSpaces |= declarationSpaces
            }
        }
        // Spaces for anything not declared a 'default export'.
        let nonDefaultExportedDeclarationSpaces = exportedDeclarationSpaces | nonExportedDeclarationSpaces
        let commonDeclarationSpacesForExportsAndLocals = exportedDeclarationSpaces & nonExportedDeclarationSpaces
        let commonDeclarationSpacesForDefaultAndNonDefault = defaultExportedDeclarationSpaces & nonDefaultExportedDeclarationSpaces
        if !commonDeclarationSpacesForExportsAndLocals.isEmpty || !commonDeclarationSpacesForDefaultAndNonDefault.isEmpty {
            // declaration spaces for exported and non-exported declarations intersect
            for d in symbol.declarationList {
                let declarationSpaces = getDeclarationSpaces(d)
                let name = getNameOfDeclaration(d)
                // Only error on the declarations that contributed to the intersecting spaces.
                if declarationSpaces.has(commonDeclarationSpacesForDefaultAndNonDefault) {
                    error(name, .merged_declaration_0_cannot_include_a_default_export_declaration_Consider_adding_a_separate_export_default_0_declaration_instead, [.string(declarationNameToString(name))])
                } else if declarationSpaces.has(commonDeclarationSpacesForExportsAndLocals) {
                    error(name, .individual_declarations_in_merged_declaration_0_must_be_all_exported_or_all_local, [.string(declarationNameToString(name))])
                }
            }
        }
    }

    func getDeclarationSpaces(_ node: Node) -> DeclarationSpaces {
        switch node.kind {
        case .interfaceDeclaration, .typeAliasDeclaration, .jsTypeAliasDeclaration, .jsDocTypedefTag, .jsDocCallbackTag:
            return .exportType
        case .moduleDeclaration:
            if isAmbientModule(node) || getModuleInstanceState(node) != .nonInstantiated {
                return .exportNamespace | .exportValue
            }
            return .exportNamespace
        case .classDeclaration, .enumDeclaration, .enumMember:
            return .exportType | .exportValue
        case .sourceFile:
            return .exportType | .exportValue | .exportNamespace
        case .exportAssignment, .binaryExpression:
            var expression: Node = .none
            if node.kind == .exportAssignment {
                expression = node.expression
            } else {
                expression = node.asBinaryExpression.right
            }
            // Export assigned entity name expressions act as aliases and should fall through, otherwise they export values.
            if !isEntityNameExpression(expression) || !getSymbolOfDeclaration(node).flags.has(.alias) {
                return .exportValue
            }
            // The below options all declare an Alias, which is allowed to merge with other values within the importing module.
            fallthrough
        case .importEqualsDeclaration, .namespaceImport, .importClause:
            var result = DeclarationSpaces.none
            let target = resolveAlias(getSymbolOfDeclaration(node))
            for d in target.declarationList {
                result |= getDeclarationSpaces(d)
            }
            return result
        case .variableDeclaration, .bindingElement, .functionDeclaration, .importSpecifier:
            return .exportValue
        case .methodSignature, .propertySignature:
            return .exportType
        default:
            break
        }
        fatalError("\(Text("Unhandled case in getDeclarationSpaces: ") + Text(node.kind.text))")
    }

    func checkTypeParameters(_ typeParameterDeclarations: Slice<Node>) {
        var seenDefault = false
        for (i, node) in typeParameterDeclarations.enumerated() {
            checkTypeParameter(node)
            let defaultTypeNode = node.asTypeParameterDeclaration.defaultType
            if defaultTypeNode.exists {
                seenDefault = true
                checkTypeParametersNotReferenced(defaultTypeNode, typeParameterDeclarations, i)
            } else if seenDefault {
                error(node, .required_type_parameters_may_not_follow_optional_type_parameters)
            }
            for j in 0..<i {
                if typeParameterDeclarations[j].symbol == node.symbol {
                    error(node.name, .duplicate_identifier_0, [.string(declarationNameToString(node.name))])
                }
            }
        }
    }

    // Check that type parameter defaults only reference previously declared type parameters */
    func checkTypeParametersNotReferenced(_ root: Node, _ typeParameters: Slice<Node>, _ index: Int) {
        func visit(_ node: Node) -> Bool {
            if node.kind == .typeReference {
                let t = getTypeFromTypeReference(node)
                if t.flags.has(.typeParameter) {
                    for i in index..<max(index, typeParameters.count) {
                        if t.symbol == getSymbolOfDeclaration(typeParameters[i]) {
                            error(node, .type_parameter_defaults_can_only_reference_previously_declared_type_parameters)
                        }
                    }
                }
            }
            return node.forEachChild(visit)
        }
        visit(root)
    }

    func registerForUnusedIdentifiersCheck(_ node: Node) {
        let sourceFile = node.sourceFile
        let links = sourceFileLinks.get(sourceFile)
        links.identifierCheckNodes.append(node)
    }

    func checkUnusedIdentifiers(_ potentiallyUnusedIdentifiers: Slice<Node>) {
        for node in potentiallyUnusedIdentifiers {
            switch node.kind {
            case .classDeclaration, .classExpression:
                checkUnusedClassMembers(node)
                checkUnusedTypeParameters(node)
            case .sourceFile, .moduleDeclaration, .block, .caseBlock, .forStatement, .forInStatement, .forOfStatement, .classStaticBlockDeclaration:
                checkUnusedLocalsAndParameters(node)
            case .constructor, .functionExpression, .functionDeclaration, .arrowFunction, .methodDeclaration, .getAccessor, .setAccessor:
                // Only report unused parameters on the implementation, not overloads.
                if node.body.exists {
                    checkUnusedLocalsAndParameters(node)
                }
                checkUnusedTypeParameters(node)
            case .methodSignature, .callSignature, .constructSignature, .functionType, .constructorType, .typeAliasDeclaration, .jsTypeAliasDeclaration, .interfaceDeclaration:
                checkUnusedTypeParameters(node)
            case .inferType:
                checkUnusedInferTypeParameter(node)
            default:
                fatalError("Unhandled case in checkUnusedIdentifiers")
            }
        }
    }

    func isReferenced(_ symbol: Symbol) -> Bool {
        return !symbolReferenceLinks.get(symbol).referenceKinds.isEmpty
    }

    func reportUnusedVariable(_ location: Node, _ diagnostic: Diagnostic!) {
        var location = location
        while location.kind == .bindingElement || isBindingPattern(location) {
            location = location.parent
        }
        reportUnused(location, location.kind == .parameter ? .parameter : .local, diagnostic)
    }

    func reportUnused(_ location: Node, _ kind: UnusedKind, _ diagnostic: Diagnostic!) {
        if !location.flags.has(.ambient | .thisNodeOrAnySubNodesHasError) {
            let isError = unusedIsError(kind)
            if isError {
                addDiagnostic(diagnostic)
            } else if kind != .parameter {
                // Whoever calls a function decides on its parameters, so those are often there without a use.
                addSuggestionDiagnostic(diagnostic.asSuggestion())
            }
        }
    }

    func unusedIsError(_ kind: UnusedKind) -> Bool {
        switch kind {
        case .local:
            return compilerOptions.noUnusedLocals.isTrue
        case .parameter:
            return compilerOptions.noUnusedParameters.isTrue
        default:
            fatalError("Unhandled case in unusedIsError")
        }
    }

    func checkUnusedClassMembers(_ node: Node) {
        for member in node.members.nodes {
            switch member.kind {
            case .methodDeclaration, .propertyDeclaration, .getAccessor, .setAccessor:
                if member.kind == .setAccessor && member.symbol.flags.has(.getAccessor) {
                    break  // Already would have reported an error on the getter.
                }
                let symbol = getSymbolOfDeclaration(member)
                if !isReferenced(symbol) && (hasModifier(member, .private) || member.name.exists && member.name.kind == .privateIdentifier) && !member.flags.has(.ambient) {
                    reportUnused(member, .local, newDiagnosticForNode(member.name, .x_0_is_declared_but_its_value_is_never_read, [.string(symbolToString(symbol))]))
                }
            case .constructor:
                for parameter in member.asConstructorDeclaration.parameters.nodes {
                    if !isReferenced(parameter.symbol) && hasSyntacticModifier(parameter, .private) {
                        reportUnused(parameter, .local, newDiagnosticForNode(parameter.name, .property_0_is_declared_but_its_value_is_never_read, [.string(symbolName(parameter.symbol))]))
                    }
                }
            case .indexSignature, .semicolonClassElement, .classStaticBlockDeclaration, .jsTypeAliasDeclaration:
                break
            // Can't be private
            default:
                fatalError("Unhandled case in checkUnusedClassMembers")
            }
        }
    }

    func checkUnusedLocalsAndParameters(_ node: Node) {
        var variableParents: HandleSet<Node> = .none
        var importClauses: Map<Node, Slice<Node>> = .none
        for (_, local) in node.locals {
            let referenceKinds = symbolReferenceLinks.get(local).referenceKinds
            if local.flags.has(.typeParameter) && (!local.flags.has(.variable) || referenceKinds.has(.variable)) || !local.flags.has(.typeParameter) && (!referenceKinds.isEmpty || local.exportSymbol.exists || local.flags.has(.moduleExports)) {
                continue
            }
            for declaration in local.declarationList {
                if declaration.kind == .variableDeclaration || declaration.kind == .parameter || declaration.kind == .bindingElement {
                    variableParents.insert(declaration.rootDeclaration.parent)
                } else if declaration.kind == .importClause || declaration.kind == .importSpecifier || declaration.kind == .namespaceImport {
                    if !isIdentifierThatStartsWithUnderscore(declaration.name) {
                        if importClauses.isNone {
                            importClauses = Map<Node, Slice<Node>>.make()
                        }
                        let importClause = importClauseFromImported(declaration)
                        importClauses[importClause].append(declaration)
                    }
                } else {
                    if !(declaration.kind == .typeParameter) && !isAmbientModule(declaration) {
                        reportUnusedLocal(declaration, symbolName(local))
                    }
                }
            }
        }
        for declaration in variableParents.keys {
            if declaration.kind == .variableDeclarationList {
                reportUnusedVariables(declaration)
            } else {
                reportUnusedParameters(declaration)
            }
        }
        for (declaration, unuseds) in importClauses {
            reportUnusedImports(declaration, unuseds)
        }
    }

    func reportUnusedLocal(_ node: Node, _ name: Text) {
        let message: Message! = isTypeDeclaration(node) ? .x_0_is_declared_but_never_used : .x_0_is_declared_but_its_value_is_never_read
        reportUnused(node, .local, newDiagnosticForNode(node.name.or(node), message, [.string(name)]))
    }

    func reportUnusedVariables(_ node: Node) {
        let declarations = node.asVariableDeclarationList.declarations.nodes
        if declarations.count > 1 && declarations.every(isUnreferencedVariableDeclaration) {
            reportUnusedVariable(node, newDiagnosticForNode(node, .all_variables_are_unused))
        } else {
            reportUnusedVariableDeclarations(declarations)
        }
    }

    func reportUnusedParameters(_ node: Node) {
        reportUnusedVariableDeclarations(node.parameters.nodes)
    }

    func reportUnusedBindingElements(_ node: Node) {
        let declarations = node.elements.nodes
        if declarations.count > 1 && declarations.every(isUnreferencedVariableDeclaration) {
            reportUnusedVariable(node, newDiagnosticForNode(node, .all_destructured_elements_are_unused))
        } else {
            reportUnusedVariableDeclarations(declarations)
        }
    }

    func reportUnusedVariableDeclarations(_ declarations: Slice<Node>) {
        for declaration in declarations {
            let name = declaration.name
            if name.exists && !isParameterPropertyDeclaration(declaration, declaration.parent) && !isThisParameter(declaration) {
                if isBindingPattern(name) {
                    reportUnusedBindingElements(name)
                } else if isUnreferencedVariableDeclaration(declaration) {
                    reportUnusedVariable(declaration, newDiagnosticForNode(name, .x_0_is_declared_but_its_value_is_never_read, [.string(name.text)]))
                }
            }
        }
    }

    func isUnreferencedVariableDeclaration(_ node: Node) -> Bool {
        let name = node.name
        if name.isNone {
            return true
        }
        if isBindingPattern(name) {
            return node.name.elements.nodes.every(isUnreferencedVariableDeclaration)
        }
        if symbolReferenceLinks.get(getSymbolOfDeclaration(node)).referenceKinds.has(.variable) {
            return false
        }
        if node.kind == .bindingElement && node.parent.kind == .objectBindingPattern {
            // In `{ a, ...b }, `a` is considered used since it removes a property from `b`. `b` may still be unused though.
            let lastElement = node.parent.elements.nodes.last
            if node != lastElement && hasDotDotDotToken(lastElement) {
                return false
            }
        }
        if (node.kind == .parameter || node.kind == .variableDeclaration && (isForInOrOfStatement(node.parent.parent) || getCombinedNodeFlagsCached(node).has(.using)) || node.kind == .bindingElement && !(node.parent.kind == .objectBindingPattern && node.propertyName.isNone)) && isIdentifierThatStartsWithUnderscore(name) {
            return false
        }
        return true
    }

    func reportUnusedImports(_ node: Node, _ unuseds: Slice<Node>) {
        var declarationCount = node.name.exists ? 1 : 0
        let namedBindings = node.asImportClause.namedBindings
        if namedBindings.exists {
            if namedBindings.kind == .namespaceImport {
                declarationCount += 1
            } else {
                declarationCount += namedBindings.elements.nodes.count
            }
        }
        if declarationCount > 1 && declarationCount == unuseds.count {
            reportUnused(node, .local, newDiagnosticForNode(node.parent, .all_imports_in_import_declaration_are_unused))
        } else {
            for unused in unuseds {
                reportUnusedLocal(unused, unused.name.text)
            }
        }
    }

    func checkUnusedInferTypeParameter(_ node: Node) {
        let typeParameter = node.asInferTypeNode.typeParameter
        if isUnreferencedTypeParameter(typeParameter) {
            reportUnused(node, .parameter, newDiagnosticForNode(typeParameter.name, .x_0_is_declared_but_never_used, [.string(typeParameter.name.text)]))
        }
    }

    func checkUnusedTypeParameters(_ node: Node) {
        if !allDeclarationsInSameSourceFile(getSymbolOfDeclaration(node)) {
            return
        }
        let typeParameterList = node.typeParameters
        if typeParameterList.isNone {
            return
        }
        if typeParameterList.nodes.count > 1 && typeParameterList.nodes.every(isUnreferencedTypeParameter) {
            let file = node.sourceFile
            let loc = rangeOfTypeParameters(file, typeParameterList)
            reportUnused(node, .parameter, newDiagnostic(file, loc, .all_type_parameters_are_unused))
        } else {
            for typeParameter in typeParameterList.nodes {
                if isUnreferencedTypeParameter(typeParameter) {
                    reportUnused(node, .parameter, newDiagnosticForNode(typeParameter, .x_0_is_declared_but_never_used, [.string(typeParameter.name.text)]))
                }
            }
        }
    }

    func isUnreferencedTypeParameter(_ typeParameter: Node) -> Bool {
        return !symbolReferenceLinks.get(getMergedSymbol(typeParameter.symbol)).referenceKinds.has(.typeParameter) && !isIdentifierThatStartsWithUnderscore(typeParameter.name)
    }

    func checkUnusedRenamedBindingElements() {
        for node in renamedBindingElementsInTypes {
            if symbolReferenceLinks.get(getSymbolOfDeclaration(node)).referenceKinds.isEmpty {
                let wrappingDeclaration = walkUpBindingElementsAndPatterns(node)
                assert(isPartOfParameterDeclaration(wrappingDeclaration))
                let diagnostic: Diagnostic! = newDiagnosticForNode(node.name, .x_0_is_an_unused_renaming_of_1_Did_you_intend_to_use_it_as_a_type_annotation, [.string(declarationNameToString(node.name)), .string(declarationNameToString(node.propertyName))])
                if wrappingDeclaration.type.isNone {
                    // entire parameter does not have type annotation, suggest adding an annotation
                    diagnostic.addRelatedInfo(newDiagnostic(wrappingDeclaration.sourceFile, TextRange(wrappingDeclaration.end, wrappingDeclaration.end), .we_can_only_write_a_type_for_0_by_adding_a_type_for_the_entire_parameter_here, [.string(declarationNameToString(node.propertyName))]))
                }
                addDiagnostic(diagnostic)
            }
        }
    }
}
