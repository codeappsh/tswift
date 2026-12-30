extension Checker {
    func checkModuleDeclaration(_ node: Node) {
        if case let body = node.body, body.exists {
            checkSourceElement(body)
            if !isGlobalScopeAugmentation(node) {
                registerForUnusedIdentifiersCheck(node)
            }
        }
        let isGlobalAugmentation = isGlobalScopeAugmentation(node)
        let inAmbientContext = node.flags.has(.ambient)
        if isGlobalAugmentation && !inAmbientContext {
            error(node.name, .augmentations_for_the_global_scope_should_have_declare_modifier_unless_they_appear_in_already_ambient_context)
        }
        let attributes = node.asModuleDeclaration.attributes
        if attributes.exists {
            checkImportAttributesType(attributes)
        }
        let isAmbientExternalModule = isAmbientModule(node)
        let contextErrorMessage: Message! = isAmbientExternalModule ? .an_ambient_module_declaration_is_only_allowed_at_the_top_level_in_a_file : .a_namespace_declaration_is_only_allowed_at_the_top_level_of_a_namespace_or_module
        if checkGrammarModuleElementContext(node, contextErrorMessage) {
            // If we hit a module declaration in an illegal context, just bail out to avoid cascading errors.
            return
        }
        if !checkGrammarModifiers(node) {
            if !inAmbientContext && node.name.kind == .stringLiteral {
                grammarErrorOnNode(node.name, .only_ambient_modules_can_use_quoted_names)
            }
        }
        if node.name.kind == .identifier {
            checkCollisionsForDeclarationName(node, node.name)
            if node.asModuleDeclaration.keyword == .moduleKeyword {
                error(node.name, .a_namespace_declaration_should_not_be_declared_using_the_module_keyword_Please_use_the_namespace_keyword_instead)
            }
        }
        checkExportsOnMergedDeclarations(node)
        let symbol = getSymbolOfDeclaration(node)
        // The following checks only apply on a non-ambient instantiated module declaration.
        if symbol.flags.has(.valueModule) && !inAmbientContext && isInstantiatedModule(node, compilerOptions.shouldPreserveConstEnums()) {
            if shouldCheckErasableSyntax(node) {
                error(node, .this_syntax_is_not_allowed_when_erasableSyntaxOnly_is_enabled)
            }
            if compilerOptions.getIsolatedModules() && node.sourceFile.externalModuleIndicator.isNone {
                // This could be loosened a little if needed. The only problem we are trying to avoid is unqualified
                // references to namespace members declared in other files. But use of namespaces is discouraged anyway,
                // so for now we will just not allow them in scripts, which is the only place they can merge cross-file.
                error(node.name, .namespaces_are_not_allowed_in_global_script_files_when_0_is_enabled_If_this_file_is_not_intended_to_be_a_global_script_set_moduleDetection_to_force_or_add_an_empty_export_statement, [.string(getIsolatedModulesLikeFlagName())])
            }
            if symbol.declarationList.count > 1 {
                let firstNonAmbientClassOrFunc = getFirstNonAmbientClassOrFunctionDeclaration(symbol)
                if firstNonAmbientClassOrFunc.exists {
                    if node.sourceFile != firstNonAmbientClassOrFunc.sourceFile {
                        error(node.name, .a_namespace_declaration_cannot_be_in_a_different_file_from_a_class_or_function_with_which_it_is_merged)
                    } else if node.pos < firstNonAmbientClassOrFunc.pos {
                        error(node.name, .a_namespace_declaration_cannot_be_located_prior_to_a_class_or_function_with_which_it_is_merged)
                    }
                }
            }
            if compilerOptions.verbatimModuleSyntax.isTrue && node.parent.kind == .sourceFile && node.modifierFlags.has(.export) && program.getEmitModuleFormatOfFile(node.parent.asSourceFile) == .commonJS {
                let exportModifier = node.modifiers.nodes.find({ m in m.kind == .exportKeyword })
                error(exportModifier, .a_top_level_export_modifier_cannot_be_used_on_value_declarations_in_a_CommonJS_module_when_verbatimModuleSyntax_is_enabled)
            }
        }
        if isAmbientExternalModule {
            if isExternalModuleAugmentation(node) {
                if attributes.exists {
                    error(attributes, .import_attributes_are_not_allowed_on_a_module_augmentation)
                }
                // body of the augmentation should be checked for consistency only if augmentation was applied to its target (either global scope or module)
                // otherwise we'll be swamped in cascading errors.
                // We can detect if augmentation was applied using following rules:
                // - augmentation for a global scope is always applied
                // - augmentation for some external module is applied if symbol for augmentation is merged (it was combined with target module).
                let checkBody = isGlobalAugmentation || getSymbolOfDeclaration(node).flags.has(.transient)
                if checkBody && node.body.exists {
                    for statement in node.body.statements.nodes {
                        checkModuleAugmentationElement(statement)
                    }
                }
            } else if isGlobalSourceFile(node.parent) {
                if isGlobalAugmentation {
                    error(node.name, .augmentations_for_the_global_scope_can_only_be_directly_nested_in_external_modules_or_ambient_module_declarations)
                } else if isExternalModuleNameRelative(node.name.text) {
                    error(node.name, .ambient_module_declaration_cannot_specify_relative_module_name)
                }
            } else {
                if isGlobalAugmentation {
                    error(node.name, .augmentations_for_the_global_scope_can_only_be_directly_nested_in_external_modules_or_ambient_module_declarations)
                } else {
                    // Node is not an augmentation and is not located on the script level.
                    // This means that this is declaration of ambient module that is located in other module or namespace which is prohibited.
                    error(node.name, .ambient_modules_cannot_be_nested_in_other_modules_or_namespaces)
                }
            }
        }
    }

    func checkImportAttributesType(_ attributes: Node) {
        checkGrammarImportAttributesType(attributes.asTypeLiteralNode)
        checkSourceElement(attributes)
        let importAttributesType = getGlobalImportAttributesTypeChecked()
        let moduleAttributesType = getTypeOfModuleDeclarationImportAttributes(attributes)
        if importAttributesType != emptyObjectType {
            checkTypeAssignableTo(moduleAttributesType, importAttributesType, attributes, nil)
        }
    }

    func getTypeOfModuleDeclarationImportAttributes(_ attributes: Node) -> Type {
        if attributes.isNone {
            return emptyObjectType
        }
        return getTypeFromTypeNode(attributes)
    }

    func getTypeOfModuleImportAttributes(_ symbol: Symbol) -> Type {
        if case let (t, ok) = moduleImportAttributesTypes.lookup(symbol), ok {
            return t
        }
        var result: Type = .none
        let moduleDecl = symbol.declarationList.find(isModuleWithStringLiteralName)
        if moduleDecl.isNone {
            result = emptyObjectType
        } else {
            result = getTypeOfModuleDeclarationImportAttributes(moduleDecl.asModuleDeclaration.attributes)
        }
        moduleImportAttributesTypes[symbol] = result
        return result
    }

    func getIsolatedModulesLikeFlagName() -> Text {
        return compilerOptions.verbatimModuleSyntax.isTrue ? Text("verbatimModuleSyntax") : Text("isolatedModules")
    }

    func checkModuleAugmentationElement(_ node: Node) {
        switch node.kind {
        case .variableStatement:
            // error each individual name in variable statement instead of marking the entire variable statement
            for decl in node.asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes {
                checkModuleAugmentationElement(decl)
            }
        case .exportAssignment, .exportDeclaration:
            grammarErrorOnFirstToken(node, .exports_and_export_assignments_are_not_permitted_in_module_augmentations)
        case .importEqualsDeclaration:
            // import a = e.x; in module augmentation is ok, but not import a = require('fs)
            if isInternalModuleImportEqualsDeclaration(node) {
                break
            }
            fallthrough
        case .importDeclaration, .jsImportDeclaration:
            grammarErrorOnFirstToken(node, .imports_are_not_permitted_in_module_augmentations_Consider_moving_them_to_the_enclosing_external_module)
        case .bindingElement, .variableDeclaration:
            let name = node.name
            if isBindingPattern(name) {
                for el in name.elements.nodes {
                    // mark individual names in binding pattern
                    checkModuleAugmentationElement(el)
                }
            }
        default:
            break
        }
    }

    func checkImportDeclaration(_ node: Node) {
        // Grammar checking
        var diagnostic: Message!
        if node.isInJavaScriptFile {
            diagnostic = .an_import_declaration_can_only_be_used_at_the_top_level_of_a_module
        } else {
            diagnostic = .an_import_declaration_can_only_be_used_at_the_top_level_of_a_namespace_or_module
        }
        if checkGrammarModuleElementContext(node, diagnostic) {
            // If we hit an import declaration in an illegal context, just bail out to avoid cascading errors.
            checkExternalModuleNameInGlobalScope(node)
            return
        }
        if !checkGrammarModifiers(node) && node.modifiers.exists {
            grammarErrorOnFirstToken(node, .an_import_declaration_cannot_have_modifiers)
        }
        if checkExternalImportOrExportDeclaration(node) {
            let attributes = getImportAttributes(node)
            var resolvedModule: Symbol = .none
            let importClause = node.importClause
            let moduleSpecifier = node.moduleSpecifier
            if importClause.exists && !checkGrammarImportClause(importClause.asImportClause) {
                if importClause.name.exists {
                    checkImportBinding(importClause)
                }
                var needsImportStar: Bool = false
                let namedBindings = importClause.asImportClause.namedBindings
                if namedBindings.exists {
                    if namedBindings.kind == .namespaceImport {
                        checkImportBinding(namedBindings)
                        if program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                            // import * as ns from "foo";
                            needsImportStar = true
                            checkExternalEmitHelpers(node, .importStar)
                        }
                    } else {
                        resolvedModule = resolveExternalModuleName(node, node.moduleSpecifier, false, getTypeFromImportAttributes(attributes))
                        if resolvedModule.exists {
                            for binding in namedBindings.elements.nodes {
                                checkImportBinding(binding)
                            }
                        }
                    }
                }
                if importClause.name.exists && !needsImportStar && program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                    // import d from "foo";
                    checkExternalEmitHelpers(node, .importDefault)
                }
                if !importClause.isTypeOnly && ModuleKind.node18 <= moduleKind && moduleKind <= .nodeNext && isOnlyImportableAsDefault(moduleSpecifier, resolvedModule, getTypeFromImportAttributes(attributes)) && !hasTypeJsonImportAttribute(node) {
                    error(moduleSpecifier, .importing_a_JSON_file_into_an_ECMAScript_module_requires_a_type_Colon_json_import_attribute_when_module_is_set_to_0, [.string(moduleKind.name)])
                }
            } else if compilerOptions.noUncheckedSideEffectImports.isTrueOrUnknown && importClause.isNone {
                let ignoreErrors = compilerOptions.noCheck.isTrue
                var errorMessage: Message!
                if !ignoreErrors {
                    errorMessage = .cannot_find_module_or_type_declarations_for_side_effect_import_of_0
                }
                resolveExternalModuleNameWorker(node, moduleSpecifier, errorMessage, ignoreErrors, false, getTypeFromImportAttributes(attributes))
            }
        }
        checkImportAttributes(node)
    }

    func checkExternalImportOrExportDeclaration(_ node: Node) -> Bool {
        let moduleName = getExternalModuleName(node)
        if moduleName.isNone || moduleName.isMissing {
            // Should be a parse error.
            return false
        }
        if !(moduleName.kind == .stringLiteral) {
            error(moduleName, .string_literal_expected)
            return false
        }
        let inAmbientExternalModule = node.parent.kind == .moduleBlock && isAmbientModule(node.parent.parent)
        if !(node.parent.kind == .sourceFile) && !inAmbientExternalModule {
            error(moduleName, node.kind == .exportDeclaration ? .export_declarations_are_not_permitted_in_a_namespace : .import_declarations_in_a_namespace_cannot_reference_a_module)
            return false
        }
        if inAmbientExternalModule && isExternalModuleNameRelative(moduleName.text) {
            // we have already reported errors on top level imports/exports in external module augmentations in checkModuleDeclaration
            // no need to do this again.
            if !isTopLevelInExternalModuleAugmentation(node) {
                // TypeScript 1.0 spec (April 2013): 12.1.6
                // An ExternalImportDeclaration in an AmbientExternalModuleDeclaration may reference
                // other external modules only through top - level external module names.
                // Relative external module names are not permitted.
                error(node, .import_or_export_declaration_in_an_ambient_module_declaration_cannot_reference_module_through_relative_module_name)
                return false
            }
        }
        if !(node.kind == .importEqualsDeclaration) {
            let attributes = getImportAttributes(node)
            if attributes.exists {
                if checkGrammarImportAttributeValues(attributes.asImportAttributes) {
                    return false
                }
            }
        }
        return true
    }

    func checkImportBinding(_ node: Node) {
        checkCollisionsForDeclarationName(node, node.name)
        checkAliasSymbol(node)
        if node.kind == .importSpecifier {
            checkModuleExportName(node.propertyName, true)
            if moduleExportNameIsDefault(node.propertyNameOrName) && program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                checkExternalEmitHelpers(node, .importDefault)
            }
        }
    }

    func checkModuleExportName(_ name: Node, _ allowStringLiteral: Bool) {
        if name.isNone || name.kind != .stringLiteral {
            return
        }
        if !allowStringLiteral {
            grammarErrorOnNode(name, .identifier_expected)
        } else if moduleKind == .es2015 || moduleKind == .es2020 {
            if !name.sourceFile.isDeclarationFile {
                grammarErrorOnNode(name, .string_literal_import_and_export_names_are_not_supported_when_the_module_flag_is_set_to_es2015_or_es2020)
            }
        }
    }

    func checkImportAttributes(_ declaration: Node) {
        let node = getImportAttributes(declaration)
        if node.isNone {
            return
        }
        let importAttributesType = getGlobalImportAttributesTypeChecked()
        if importAttributesType != emptyObjectType {
            checkTypeAssignableTo(getTypeFromImportAttributes(node), getNullableType(importAttributesType, .undefined), node, nil)
        }
        let isTypeOnly = isExclusivelyTypeOnlyImportOrExport(declaration) || declaration.kind == .importType
        let override = getResolutionModeOverride(node.asImportAttributes, isTypeOnly)
        if isTypeOnly {
            return  // Other grammar checks do not apply to type-only imports with import attributes
        }
        if !moduleKind.supportsImportAttributes {
            grammarErrorOnNode(node, .import_attributes_are_only_supported_when_the_module_option_is_set_to_esnext_node18_node20_nodenext_or_preserve)
            return
        }
        if case let moduleSpecifier = getExternalModuleName(declaration), moduleSpecifier.exists {
            if getEmitSyntaxForModuleSpecifierExpression(moduleSpecifier) == .commonJS {
                grammarErrorOnNode(node, .import_attributes_are_not_allowed_on_statements_that_compile_to_CommonJS_require_calls)
                return
            }
        }
        if override != .none {
            grammarErrorOnNode(node, .x_resolution_mode_can_only_be_set_for_type_only_imports)
        }
    }

    func getTypeFromImportAttributes(_ node: Node) -> Type {
        if node.isNone {
            return .none
        }
        if node.kind == .importAttributes {
            return checkImportAttributesExpression(node)
        }
        return checkExpressionCached(node)
    }

    func checkImportAttributesExpression(_ node: Node) -> Type {
        let links = typeNodeLinks.get(node)
        if links.resolvedType.isNone {
            let symbol = newSymbol(.objectLiteral, SymbolName.importAttributes)
            let members = SymbolTable.make()
            for attribute in node.asImportAttributes.attributes.nodes {
                let member = newSymbol(.property, attribute.name.text)
                valueSymbolLinks.get(member).resolvedType = getRegularTypeOfLiteralType(checkExpressionCached(attribute.asImportAttribute.value))
                members.set(member.name, member)
            }
            let t = newAnonymousType(symbol, members, .none, .none, .none)
            t.objectFlags |= .objectLiteral | .nonInferrableType
            links.resolvedType = t
        }
        return links.resolvedType
    }

    func getImportAttributesTypeForModuleSpecifier(_ moduleSpecifier: Node) -> Type {
        let parent = moduleSpecifier.parent
        if isImportDeclarationOrJSImportDeclaration(parent) || parent.kind == .exportDeclaration {
            return getTypeFromImportAttributes(getImportAttributes(parent))
        } else if parent.kind == .literalType && isLiteralImportTypeNode(parent.parent) {
            return getTypeFromImportAttributes(getImportAttributes(parent.parent))
        } else if isImportCall(parent) && parent.arguments.nodes.count > 1 {
            let options = parent.arguments.nodes[1]
            return getTypeOfPropertyOfType(checkExpressionCached(options), Text("with"))
        }
        return .none
    }

    func checkImportEqualsDeclaration(_ node: Node) {
        let diagnostic: Message! = node.isInJavaScriptFile ? .an_import_declaration_can_only_be_used_at_the_top_level_of_a_module : .an_import_declaration_can_only_be_used_at_the_top_level_of_a_namespace_or_module
        if checkGrammarModuleElementContext(node, diagnostic) {
            checkExternalModuleNameInGlobalScope(node)
            return  // If we hit an import declaration in an illegal context, just bail out to avoid cascading errors.
        }
        checkGrammarModifiers(node)
        if shouldCheckErasableSyntax(node) && !node.flags.has(.ambient) {
            error(node, .this_syntax_is_not_allowed_when_erasableSyntaxOnly_is_enabled)
        }
        if isInternalModuleImportEqualsDeclaration(node) || checkExternalImportOrExportDeclaration(node) {
            checkImportBinding(node)
            markLinkedReferences(node, .exportImportEquals, .none, .none)
            let moduleReference = node.asImportEqualsDeclaration.moduleReference
            if !(moduleReference.kind == .externalModuleReference) {
                let target = resolveAlias(getSymbolOfDeclaration(node))
                if target != unknownSymbol {
                    let targetFlags = getSymbolFlags(target)
                    if targetFlags.has(.value) {
                        // Target is a value symbol, check that it is not hidden by a local declaration with the same name
                        let moduleName = getFirstIdentifier(moduleReference)
                        if !resolveEntityName(moduleName, .value | .namespace, false, false, .none).flags.has(.namespace) {
                            error(moduleName, .module_0_is_hidden_by_a_local_declaration_with_the_same_name, [.string(declarationNameToString(moduleName))])
                        }
                    }
                    if targetFlags.has(.type) {
                        checkTypeNameIsReserved(node.name, .import_name_cannot_be_0)
                    }
                }
                if node.isTypeOnly {
                    grammarErrorOnNode(node, .an_import_alias_cannot_use_import_type)
                }
            } else {
                if ModuleKind.es2015 <= moduleKind && moduleKind <= .esNext && !node.isTypeOnly && !node.flags.has(.ambient) {
                    // Import equals declaration cannot be emitted as ESM
                    grammarErrorOnNode(node, .import_assignment_cannot_be_used_when_targeting_ECMAScript_modules_Consider_using_import_Asterisk_as_ns_from_mod_import_a_from_mod_import_d_from_mod_or_another_module_format_instead)
                }
            }
        }
    }

    func checkExportDeclaration(_ node: Node) {
        let diagnostic: Message! = node.isInJavaScriptFile ? .an_export_declaration_can_only_be_used_at_the_top_level_of_a_module : .an_export_declaration_can_only_be_used_at_the_top_level_of_a_namespace_or_module
        if checkGrammarModuleElementContext(node, diagnostic) {
            checkExternalModuleNameInGlobalScope(node)
            return  // If we hit an export in an illegal context, just bail out to avoid cascading errors.
        }
        let exportDecl = node.asExportDeclaration
        if !checkGrammarModifiers(node) && exportDecl.modifiers.exists {
            grammarErrorOnFirstToken(node, .an_export_declaration_cannot_have_modifiers)
        }
        checkGrammarExportDeclaration(exportDecl)
        if exportDecl.moduleSpecifier.isNone || checkExternalImportOrExportDeclaration(node) {
            if exportDecl.exportClause.exists && !(exportDecl.exportClause.kind == .namespaceExport) {
                // export { x, y }
                // export { x, y } from "foo"
                for binding in exportDecl.exportClause.elements.nodes {
                    checkExportSpecifier(binding)
                }
                let inAmbientExternalModule = node.parent.kind == .moduleBlock && isAmbientModule(node.parent.parent)
                let inAmbientNamespaceDeclaration = !inAmbientExternalModule && node.parent.kind == .moduleBlock && exportDecl.moduleSpecifier.isNone && node.flags.has(.ambient)
                if !(node.parent.kind == .sourceFile) && !inAmbientExternalModule && !inAmbientNamespaceDeclaration {
                    error(node, .export_declarations_are_not_permitted_in_a_namespace)
                }
            } else {
                // export * from "foo"
                // export * as ns from "foo";
                let moduleSymbol = resolveExternalModuleName(node, exportDecl.moduleSpecifier, false, getTypeFromImportAttributes(getImportAttributes(node)))
                if moduleSymbol.exists && hasExportAssignmentSymbol(moduleSymbol) {
                    error(exportDecl.moduleSpecifier, .module_0_uses_export_and_cannot_be_used_with_export_Asterisk, [.string(symbolToString(moduleSymbol))])
                } else if exportDecl.exportClause.exists {
                    checkAliasSymbol(exportDecl.exportClause)
                    checkModuleExportName(exportDecl.exportClause.name, true)
                }
                if program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                    if node.asExportDeclaration.exportClause.exists {
                        // export * as ns from "foo";
                        checkExternalEmitHelpers(node, .importStar)
                    } else {
                        // export * from "foo"
                        checkExternalEmitHelpers(node, .exportStar)
                    }
                }
            }
        }
        checkImportAttributes(node)
    }

    func checkExternalModuleNameInGlobalScope(_ node: Node) {
        if getEnclosingContainer(node).kind != .sourceFile || (isImportDeclarationOrJSImportDeclaration(node) && node.importClause.isNone) {
            return
        }
        if case let moduleName = getExternalModuleName(node), moduleName.exists {
            var attributes: Node = .none
            if hasImportAttributes(node) {
                attributes = getImportAttributes(node)
            }
            let importAttributesType = getTypeFromImportAttributes(attributes)
            resolveExternalModuleName(node, moduleName, false, importAttributesType)
        }
    }

    func checkExportSpecifier(_ node: Node) {
        checkAliasSymbol(node)
        let hasModuleSpecifier = node.parent.parent.moduleSpecifier.exists
        checkModuleExportName(node.propertyName, hasModuleSpecifier)
        checkModuleExportName(node.name, true)
        if !hasModuleSpecifier {
            let exportedName = node.propertyNameOrName
            if exportedName.kind == .stringLiteral {
                return  // Skip for invalid syntax like this: export { "x" }
            }
            // find immediate value referenced by exported name (SymbolFlags.Alias is set so we don't chase down aliases)
            let symbol = resolveName(exportedName, exportedName.text, .value | .type | .namespace | .alias, nil, true, false)
            if symbol.exists && (symbol == undefinedSymbol || symbol == globalThisSymbol || symbol.declarationList.exists && isGlobalSourceFile(getDeclarationContainer(symbol.declarationList[0]))) {
                error(exportedName, .cannot_export_0_Only_local_declarations_can_be_exported_from_a_module, [.string(exportedName.text)])
            } else {
                markLinkedReferences(node, .exportSpecifier, .none, .none)
            }
        } else if program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS && moduleExportNameIsDefault(node.propertyNameOrName) {
            checkExternalEmitHelpers(node, .importDefault)
        }
    }

    func checkExportAssignment(_ node: Node) {
        let isExportEquals = node.asExportAssignment.isExportEquals
        // Always check the exported expression so its identifiers are resolved even when the
        // export assignment is misplaced (grammar error), keeping diagnostics stable
        // regardless of traversal order.
        let exprType = checkExpressionCached(node.expression)
        let illegalContextMessage: Message! = isExportEquals ? .an_export_assignment_must_be_at_the_top_level_of_a_file_or_module_declaration : .a_default_export_must_be_at_the_top_level_of_a_file_or_module_declaration
        if checkGrammarModuleElementContext(node, illegalContextMessage) {
            return  // If we hit an export assignment in an illegal context, just bail out to avoid cascading errors.
        }
        if shouldCheckErasableSyntax(node) && node.asExportAssignment.isExportEquals && !node.flags.has(.ambient) {
            error(node, .this_syntax_is_not_allowed_when_erasableSyntaxOnly_is_enabled)
        }
        if isContainedByNamespace(node) {
            // TODO(danielr): should these be grammar errors?
            if isExportEquals {
                error(node, .an_export_assignment_cannot_be_used_in_a_namespace)
            } else {
                error(node, .a_default_export_can_only_be_used_in_an_ECMAScript_style_module)
            }
            return
        }
        if !checkGrammarModifiers(node) && node.kind == .exportAssignment && node.asExportAssignment.modifiers.exists {
            grammarErrorOnFirstToken(node, .an_export_assignment_cannot_have_modifiers)
        }
        let isIllegalExportDefaultInCJS = !isExportEquals && !node.flags.has(.ambient) && compilerOptions.verbatimModuleSyntax.isTrue && program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS
        if node.expression.kind == .identifier {
            let id = node.expression
            let sym = getExportSymbolOfValueSymbolIfExported(resolveEntityName(id, .all, true, true, node))
            if sym.exists {
                markLinkedReferences(node, .exportAssignment, .none, .none)
                let typeOnlyDeclaration = getTypeOnlyAliasDeclarationEx(sym, .value)
                // If not a value, we're interpreting the identifier as a type export, along the lines of (`export { Id as default }`)
                if getSymbolFlags(sym).has(.value) {
                    // However if it is a value, we need to check it's being used correctly
                    if !isIllegalExportDefaultInCJS && !node.flags.has(.ambient) && compilerOptions.verbatimModuleSyntax.isTrue && typeOnlyDeclaration.exists {
                        let message: Message! = isExportEquals ? .an_export_declaration_must_reference_a_real_value_when_verbatimModuleSyntax_is_enabled_but_0_resolves_to_a_type_only_declaration : .an_export_default_must_reference_a_real_value_when_verbatimModuleSyntax_is_enabled_but_0_resolves_to_a_type_only_declaration
                        error(id, message, [.string(id.text)])
                    }
                } else if !isIllegalExportDefaultInCJS && !node.flags.has(.ambient) && compilerOptions.verbatimModuleSyntax.isTrue {
                    let message: Message! = isExportEquals ? .an_export_declaration_must_reference_a_value_when_verbatimModuleSyntax_is_enabled_but_0_only_refers_to_a_type : .an_export_default_must_reference_a_value_when_verbatimModuleSyntax_is_enabled_but_0_only_refers_to_a_type
                    error(id, message, [.string(id.text)])
                }
                if !isIllegalExportDefaultInCJS && !node.flags.has(.ambient) && compilerOptions.getIsolatedModules() && !sym.flags.has(.value) {
                    let nonLocalMeanings = getSymbolFlagsEx(sym, false, true)
                    if sym.flags.has(.alias) && nonLocalMeanings.has(.type) && !nonLocalMeanings.has(.value) && (typeOnlyDeclaration.isNone || typeOnlyDeclaration.sourceFile != node.sourceFile) {
                        // import { SomeType } from "./someModule";
                        // export default SomeType; OR
                        // export = SomeType;
                        let message: Message! = isExportEquals ? .x_0_resolves_to_a_type_and_must_be_marked_type_only_in_this_file_before_re_exporting_when_1_is_enabled_Consider_using_import_type_where_0_is_imported : .x_0_resolves_to_a_type_and_must_be_marked_type_only_in_this_file_before_re_exporting_when_1_is_enabled_Consider_using_export_type_0_as_default
                        error(id, message, [.string(id.text), .string(getIsolatedModulesLikeFlagName())])
                    } else if typeOnlyDeclaration.exists && typeOnlyDeclaration.sourceFile != node.sourceFile {
                        // import { SomeTypeOnlyValue } from "./someModule";
                        // export default SomeTypeOnlyValue; OR
                        // export = SomeTypeOnlyValue;
                        let message: Message! = isExportEquals ? .x_0_resolves_to_a_type_only_declaration_and_must_be_marked_type_only_in_this_file_before_re_exporting_when_1_is_enabled_Consider_using_import_type_where_0_is_imported : .x_0_resolves_to_a_type_only_declaration_and_must_be_marked_type_only_in_this_file_before_re_exporting_when_1_is_enabled_Consider_using_export_type_0_as_default
                        addTypeOnlyDeclarationRelatedInfo(error(id, message, [.string(id.text), .string(getIsolatedModulesLikeFlagName())]), typeOnlyDeclaration, id.text)
                    }
                }
            }
        }
        if isIllegalExportDefaultInCJS {
            error(node, getVerbatimModuleSyntaxErrorMessage(node))
        }
        var container = node.parent
        if !(container.kind == .sourceFile) {
            container = container.parent
        }
        checkExternalModuleExports(container)
        if case let typeNode = node.type, typeNode.exists, node.kind == .exportAssignment {
            let t = getTypeFromTypeNode(typeNode)
            checkTypeAssignableToAndOptionallyElaborate(exprType, t, node.expression, node.expression, nil, nil)
        }
        if node.flags.has(.ambient) && !isEntityNameExpression(node.expression) {
            grammarErrorOnNode(node.expression, .the_expression_of_an_export_assignment_must_be_an_identifier_or_qualified_name_in_an_ambient_context)
        }
        if isExportEquals {
            // Forbid export= in esm implementation files, and esm mode declaration files
            if moduleKind >= .es2015 && moduleKind != .preserve && ((node.flags.has(.ambient) && program.getImpliedNodeFormatForEmit(node.sourceFile) == .esNext) || (!node.flags.has(.ambient) && program.getImpliedNodeFormatForEmit(node.sourceFile) != .commonJS)) {
                // export assignment is not supported in es6 modules
                grammarErrorOnNode(node, .export_assignment_cannot_be_used_when_targeting_ECMAScript_modules_Consider_using_export_default_or_another_module_format_instead)
            } else if moduleKind == .system && !node.flags.has(.ambient) {
                // system modules does not support export assignment
                grammarErrorOnNode(node, .export_assignment_is_not_supported_when_module_flag_is_system)
            }
        }
    }

    func checkExternalModuleExports(_ node: Node) {
        let moduleSymbol = getSymbolOfDeclaration(node)
        let links = moduleSymbolLinks.get(moduleSymbol)
        if !links.exportsChecked {
            let exportEqualsSymbol = moduleSymbol.exports[SymbolName.exportEquals]
            // An export assignment is in error if (a) the module exports value members or (b) if the module exports type or
            // namespace members and the exported entity also exports type or namespace members.
            if exportEqualsSymbol.exists && (hasExportedMembersOfKind(moduleSymbol, .value) || hasShadowedNamespace(exportEqualsSymbol)) {
                let declaration = getDeclarationOfAliasSymbol(exportEqualsSymbol).or(exportEqualsSymbol.valueDeclaration)
                if declaration.exists && !isTopLevelInExternalModuleAugmentation(declaration) {
                    error(declaration, .an_export_assignment_cannot_be_used_in_a_module_with_other_exported_elements)
                }
            }
            // Checks for export * conflicts
            for (id, symbol) in getExportsOfModule(moduleSymbol) {
                if id == SymbolName.exportStar {
                    continue
                }
                // ECMA262: 15.2.1.1 It is a Syntax Error if the ExportedNames of ModuleItemList contains any duplicate entries.
                // (TS Exceptions: namespaces, function overloads, enums, and interfaces)
                if symbol.flags.has(.namespace | .enum) {
                    continue
                }
                let exportedDeclarationsCount = symbol.declarationList.countWhere({ d in isNotOverload(d) && !isAccessor(d) && !(d.kind == .interfaceDeclaration) })
                if symbol.flags.has(.typeAlias) && exportedDeclarationsCount <= 2 {
                    // it is legal to merge type alias with other values
                    // so count should be either 1 (just type alias) or 2 (type alias + merged value)
                    continue
                }
                if exportedDeclarationsCount > 1 && !symbol.declarationList.every({ node in getAssignmentDeclarationKind(node) == .exportsProperty }) {
                    for declaration in symbol.declarationList {
                        if isNotOverload(declaration) {
                            error(declaration, .cannot_redeclare_exported_variable_0, [.string(id)])
                        }
                    }
                }
            }
            links.exportsChecked = true
        }
    }

    func hasExportedMembersOfKind(_ moduleSymbol: Symbol, _ kind: SymbolFlags) -> Bool {
        for (_, symbol) in moduleSymbol.exports {
            if symbol.name != SymbolName.exportEquals && getSymbolFlags(symbol).has(kind) {
                return true
            }
        }
        return false
    }

    func hasShadowedNamespace(_ symbol: Symbol) -> Bool {
        if symbol.flags.has(.namespaceModule) && symbol.flags.has(.alias) {
            if case let target = resolveAlias(symbol), target.flags.has(.namespace), hasExportedMembersOfKind(target, .type | .namespace) {
                return true
            }
        }
        return false
    }

    func checkMissingDeclaration(_ node: Node) {
        checkDecorators(node)
    }
}
