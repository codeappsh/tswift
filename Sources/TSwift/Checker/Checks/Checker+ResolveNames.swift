extension Checker {
    func resolveName(_ location: Node, _ name: Text, _ meaning: SymbolFlags, _ nameNotFoundMessage: Message!, _ isUse: Bool, _ excludeGlobals: Bool) -> Symbol {
        NameResolver(checker: self, isForSuggestions: false).resolve(location, name, meaning, nameNotFoundMessage, isUse, excludeGlobals)
    }

    func resolveNameForSymbolSuggestion(_ location: Node, _ name: Text, _ meaning: SymbolFlags, _ nameNotFoundMessage: Message!, _ isUse: Bool, _ excludeGlobals: Bool) -> Symbol {
        NameResolver(checker: self, isForSuggestions: true).resolve(location, name, meaning, nameNotFoundMessage, isUse, excludeGlobals)
    }

    func symbolReferenced(_ symbol: Symbol, _ meaning: SymbolFlags) {
        if symbol.checkFlags.has(.mapped) { return }
        symbolReferenceLinks.get(symbol).referenceKinds |= meaning
    }

    func getRequiresScopeChangeCache(_ node: Node) -> Tristate {
        return nodeLinks.get(node).declarationRequiresScopeChange
    }

    func setRequiresScopeChangeCache(_ node: Node, _ value: Tristate) {
        nodeLinks.get(node).declarationRequiresScopeChange = value
    }

    // The invalid initializer error is needed in two situation:
    // 1. When result is undefined, after checking for a missing "this."
    // 2. When result is defined
    func checkAndReportErrorForInvalidInitializer(_ errorLocation: Node, _ name: Text, _ propertyWithInvalidInitializer: Node, _ result: Symbol) -> Bool {
        if !compilerOptions.getEmitStandardClassFields() {
            if errorLocation.exists && result.isNone && checkAndReportErrorForMissingPrefix(errorLocation, name) {
                return true
            }
            // We have a match, but the reference occurred within a property initializer and the identifier also binds
            // to a local variable in the constructor where the code will be emitted. Note that this is actually allowed
            // with emitStandardClassFields because the scope semantics are different.
            let prop = propertyWithInvalidInitializer.asPropertyDeclaration
            let message: Message! = errorLocation.exists && prop.type.exists && prop.type.loc.containsInclusive(errorLocation.pos) ? .type_of_instance_member_variable_0_cannot_reference_identifier_1_declared_in_the_constructor : .initializer_of_instance_member_variable_0_cannot_reference_identifier_1_declared_in_the_constructor
            error(errorLocation, message, [.string(declarationNameToString(prop.name)), .string(name)])
            return true
        }
        return false
    }

    func checkAndReportErrorForMissingPrefix(_ errorLocation: Node, _ name: Text) -> Bool {
        if !(errorLocation.kind == .identifier) || errorLocation.text != name || isTypeReferenceIdentifier(errorLocation) || isInTypeQuery(errorLocation) {
            return false
        }
        let container = getThisContainer(errorLocation, false, false)
        var location = container
        while location.parent.exists {
            if location.parent.isClassLike {
                let classSymbol = getSymbolOfDeclaration(location.parent)
                if classSymbol.isNone {
                    break
                }
                // Check to see if a static member exists.
                let constructorType = getTypeOfSymbol(classSymbol)
                if getPropertyOfType(constructorType, name).exists {
                    error(errorLocation, .cannot_find_name_0_Did_you_mean_the_static_member_1_0, [.string(name), .string(symbolToString(classSymbol))])
                    return true
                }
                // No static member is present.
                // Check if we're in an instance method and look for a relevant instance member.
                if location == container && !isStatic(location) {
                    let instanceType = getDeclaredTypeOfSymbol(classSymbol).thisType
                    // TODO: GH#18217
                    if getPropertyOfType(instanceType, name).exists {
                        error(errorLocation, .cannot_find_name_0_Did_you_mean_the_instance_member_this_0, [.string(name)])
                        return true
                    }
                }
            }
            location = location.parent
        }
        return false
    }

    func onFailedToResolveSymbol(_ errorLocation: Node, _ name: Text, _ meaning: SymbolFlags, _ nameNotFoundMessage: Message!) {
        // The `const` in a `const` assertion (`x as const`) is a syntactic marker, not a real
        // type reference, and must never be resolved or reported as an unresolvable name.
        if isConstTypeReferenceName(errorLocation) {
            return
        }
        // Nobody sees the errors of declaration files that are not checked, and a good one takes long to write.
        if compilerOptions.skipLibCheck.isTrue && errorLocation.exists && errorLocation.sourceFile.file.isDeclarationFile {
            return
        }
        if errorLocation.exists && (errorLocation.parent.kind == .jsDocLink || checkAndReportErrorForMissingPrefix(errorLocation, name) || checkAndReportErrorForExtendingInterface(errorLocation) || checkAndReportErrorForUsingTypeAsNamespace(errorLocation, name, meaning) || checkAndReportErrorForExportingPrimitiveType(errorLocation, name) || checkAndReportErrorForUsingNamespaceAsTypeOrValue(errorLocation, name, meaning) || checkAndReportErrorForUsingTypeAsValue(errorLocation, name, meaning) || checkAndReportErrorForUsingValueAsType(errorLocation, name, meaning)) {
            return
        }
        var declarationName = name
        if errorLocation.exists && errorLocation.kind == .identifier && errorLocation.text == name {
            declarationName = declarationNameToString(errorLocation)  // use escape sequences from original file
        }
        // Report missing lib first
        let suggestedLib = getSuggestedLibForNonExistentName(name)
        if !suggestedLib.isEmpty {
            error(errorLocation, nameNotFoundMessage, [.string(declarationName), .string(suggestedLib)])
            return
        }
        // Then spelling suggestions
        let suggestion = getSuggestedSymbolForNonexistentSymbol(errorLocation, name, meaning)
        if suggestion.exists && !(suggestion.valueDeclaration.exists && isAmbientModule(suggestion.valueDeclaration) && isGlobalScopeAugmentation(suggestion.valueDeclaration)) {
            let suggestionName = symbolToString(suggestion)
            let isUncheckedJS = isUncheckedJSSuggestion(errorLocation, suggestion, false)
            let message: Message! = meaning == .namespace ? .cannot_find_namespace_0_Did_you_mean_1 : isUncheckedJS ? .could_not_find_name_0_Did_you_mean_1 : .cannot_find_name_0_Did_you_mean_1
            let diagnostic: Diagnostic! = newDiagnosticForNode(errorLocation, message, [.string(declarationName), .string(suggestionName)])
            if suggestion.valueDeclaration.exists {
                diagnostic.addRelatedInfo(newDiagnosticForNode(suggestion.valueDeclaration, .x_0_is_declared_here, [.string(suggestionName)]))
            }
            addErrorOrSuggestion(!isUncheckedJS, diagnostic)
            return
        }
        // And then fall back to unspecified "not found"
        error(errorLocation, nameNotFoundMessage, [.string(declarationName)])
    }

    func checkAndReportErrorForUsingTypeAsNamespace(_ errorLocation: Node, _ name: Text, _ meaning: SymbolFlags) -> Bool {
        if meaning == .namespace {
            let symbol = resolveSymbol(resolveName(errorLocation, name, .type & ~.namespace, nil, false, false))
            if symbol.exists {
                let parent = errorLocation.parent
                if parent.kind == .qualifiedName {
                    assert(parent.asQualifiedName.left == errorLocation)
                    let propName = parent.asQualifiedName.right.text
                    let propType = getPropertyOfType(getDeclaredTypeOfSymbol(symbol), propName)
                    if propType.exists {
                        error(parent, .cannot_access_0_1_because_0_is_a_type_but_not_a_namespace_Did_you_mean_to_retrieve_the_type_of_the_property_1_in_0_with_0_1, [.string(name), .string(propName)])
                        return true
                    }
                }
                error(errorLocation, .x_0_only_refers_to_a_type_but_is_being_used_as_a_namespace_here, [.string(name)])
                return true
            }
        }
        return false
    }

    func checkAndReportErrorForExportingPrimitiveType(_ errorLocation: Node, _ name: Text) -> Bool {
        if isPrimitiveTypeName(name) && errorLocation.parent.kind == .exportSpecifier {
            error(errorLocation, .cannot_export_0_Only_local_declarations_can_be_exported_from_a_module, [.string(name)])
            return true
        }
        return false
    }

    func checkAndReportErrorForUsingNamespaceAsTypeOrValue(_ errorLocation: Node, _ name: Text, _ meaning: SymbolFlags) -> Bool {
        if meaning.has(.value & ~.type) {
            let symbol = resolveSymbol(resolveName(errorLocation, name, .namespaceModule, nil, false, false))
            if symbol.exists {
                // `export = ns` may legitimately reference a namespace; checkExportAssignment decides
                // whether that is an error, so don't report "cannot use namespace as a value" here.
                if !isExportAssignmentExpressionName(errorLocation) {
                    error(errorLocation, .cannot_use_namespace_0_as_a_value, [.string(name)])
                }
                return true
            }
        } else if meaning.has(.type & ~.value) {
            let symbol = resolveSymbol(resolveName(errorLocation, name, .module, nil, false, false))
            if symbol.exists {
                error(errorLocation, .cannot_use_namespace_0_as_a_type, [.string(name)])
                return true
            }
        }
        return false
    }

    func checkAndReportErrorForUsingTypeAsValue(_ errorLocation: Node, _ name: Text, _ meaning: SymbolFlags) -> Bool {
        if meaning.has(.value) {
            if isPrimitiveTypeName(name) {
                let grandparent = errorLocation.parent.parent
                if grandparent.exists && grandparent.parent.exists && grandparent.kind == .heritageClause {
                    let heritageKind = grandparent.asHeritageClause.token
                    let containerKind = grandparent.parent.kind
                    if containerKind == .interfaceDeclaration && heritageKind == .extendsKeyword {
                        error(errorLocation, .an_interface_cannot_extend_a_primitive_type_like_0_It_can_only_extend_other_named_object_types, [.string(name)])
                    } else if grandparent.parent.isClassLike && heritageKind == .extendsKeyword {
                        error(errorLocation, .a_class_cannot_extend_a_primitive_type_like_0_Classes_can_only_extend_constructable_values, [.string(name)])
                    } else if grandparent.parent.isClassLike && heritageKind == .implementsKeyword {
                        error(errorLocation, .a_class_cannot_implement_a_primitive_type_like_0_It_can_only_implement_other_named_object_types, [.string(name)])
                    }
                } else {
                    error(errorLocation, .x_0_only_refers_to_a_type_but_is_being_used_as_a_value_here, [.string(name)])
                }
                return true
            }
            let symbol = resolveSymbol(resolveName(errorLocation, name, .type & ~.value, nil, false, false))
            if symbol.exists {
                let allFlags = getSymbolFlags(symbol)
                if !allFlags.has(.value) {
                    // `export = SomeType` may legitimately reference a type-only name; checkExportAssignment
                    // decides whether that is an error, so don't report "used as a value" here.
                    if isExportAssignmentExpressionName(errorLocation) {
                        return true
                    }
                    if isES2015OrLaterConstructorName(name) {
                        error(errorLocation, .x_0_only_refers_to_a_type_but_is_being_used_as_a_value_here_Do_you_need_to_change_your_target_library_Try_changing_the_lib_compiler_option_to_es2015_or_later, [.string(name)])
                    } else if maybeMappedType(errorLocation, symbol) {
                        error(errorLocation, .x_0_only_refers_to_a_type_but_is_being_used_as_a_value_here_Did_you_mean_to_use_1_in_0, [.string(name), .string(name == "K" ? Text("P") : Text("K"))])
                    } else {
                        error(errorLocation, .x_0_only_refers_to_a_type_but_is_being_used_as_a_value_here, [.string(name)])
                    }
                    return true
                }
            }
        }
        return false
    }

    func maybeMappedType(_ node: Node, _ symbol: Symbol) -> Bool {
        var node = node
        while true {
            node = node.parent
            if !(node.kind == .computedPropertyName || node.kind == .propertySignature) {
                break
            }
        }
        if node.kind == .typeLiteral && node.members.nodes.count == 1 {
            let t = getDeclaredTypeOfSymbol(symbol)
            return t.flags.has(.union) && allTypesAssignableToKindEx(t, .stringOrNumberLiteral, true)
        }
        return false
    }

    func checkAndReportErrorForUsingValueAsType(_ errorLocation: Node, _ name: Text, _ meaning: SymbolFlags) -> Bool {
        if meaning.has(.type & ~.namespace) {
            let symbol = resolveSymbol(resolveName(errorLocation, name, ~.type & .value, nil, false, false))
            if symbol.exists && !symbol.flags.has(.namespace) {
                error(errorLocation, .x_0_refers_to_a_value_but_is_being_used_as_a_type_here_Did_you_mean_typeof_0, [.string(name)])
                return true
            }
        }
        return false
    }

    func getSuggestedLibForNonExistentName(_ name: Text) -> Text {
        return LibraryFeature.library(of: name)
    }

    func getSuggestedSymbolForNonexistentSymbol(_ location: Node, _ outerName: Text, _ meaning: SymbolFlags) -> Symbol {
        return resolveNameForSymbolSuggestion(location, outerName, meaning, nil, false, false)
    }

    func getSuggestionForSymbolNameLookup(_ symbols: SymbolTable, _ name: Text, _ meaning: SymbolFlags) -> Symbol {
        let symbol = getSymbol(symbols, name, meaning)
        if symbol.exists {
            return symbol
        }
        var extras: Slice<Symbol> = .none
        if meaning.has(.globalLookup) {
            extras = getPrimitiveTypeAliasSuggestions(symbols)
        }
        return getSpellingSuggestionForName(name, symbols.symbols.concatenated(with: extras), meaning)
    }

    // Given a name and a list of symbols whose names are *not* equal to the name, return a spelling suggestion if there is
    // one that is close enough. Names less than length 3 only check for case-insensitive equality, not levenshtein distance.
    //
    // If there is a candidate that's the same except for case, return that.
    // If there is a candidate that's within one edit of the name, return that.
    // Otherwise, return the candidate with the smallest Levenshtein distance,
    //
    // Except for candidates:
    //   - With no name
    //   - Whose meaning doesn't match the `meaning` parameter.
    //   - Whose length differs from the target name by more than 0.34 of the length of the name.
    //   - Whose levenshtein distance is more than 0.4 of the length of the name (0.4 allows 1 substitution/transposition
    //     for every 5 characters, and 1 insertion/deletion at 3 characters)
    func getSpellingSuggestionForName(_ name: Text, _ symbols: Slice<Symbol>, _ meaning: SymbolFlags) -> Symbol {
        func getCandidateName(_ candidate: Symbol) -> Text {
            let candidateName = symbolName(candidate)
            if candidateName.isEmpty || candidateName[0] == 0x22 || candidateName[0] == 0xfe {
                return Text.none
            }
            if candidate.flags.has(meaning) {
                return candidateName
            }
            if candidate.flags.has(.alias) {
                let alias = tryResolveAlias(candidate)
                if alias.exists && alias.flags.has(meaning) {
                    return candidateName
                }
            }
            return Text.none
        }
        return spellingSuggestion(for: name, among: symbols, name: getCandidateName, order: compareSymbols)
    }

    func onSuccessfullyResolvedSymbol(_ errorLocation: Node, _ result: Symbol, _ meaning: SymbolFlags, _ lastLocation: Node, _ associatedDeclarationForContainingInitializerOrBindingName: Node, _ withinDeferredContext: Bool) {
        let name = result.name
        let isInExternalModule = lastLocation.exists && lastLocation.kind == .sourceFile && isExternalOrCommonJSModule(lastLocation.asSourceFile)
        // Only check for block-scoped variable if we have an error location and are looking for the
        // name with variable meaning
        //      For example,
        //          declare module foo {
        //              interface bar {}
        //          }
        //      const foo/*1*/: foo/*2*/.bar;
        // The foo at /*1*/ and /*2*/ will share same symbol with two meanings:
        // block-scoped variable and namespace module. However, only when we
        // try to resolve name in /*1*/ which is used in variable position,
        // we want to check for block-scoped
        if errorLocation.exists && (meaning.has(.blockScopedVariable) || meaning.has(.class | .enum) && meaning & .value == .value) {
            let exportOrLocalSymbol = getExportSymbolOfValueSymbolIfExported(result)
            if exportOrLocalSymbol.flags.has(.blockScopedVariable | .class | .enum) {
                checkResolvedBlockScopedVariable(exportOrLocalSymbol, errorLocation)
            }
        }
        // If we're in an external module, we can't reference value symbols created from UMD export declarations
        if isInExternalModule && (meaning & .value) == .value && !errorLocation.flags.has(.jsDoc) {
            let merged = getMergedSymbol(result)
            if !merged.declarationList.isEmpty && merged.declarationList.every({ d in d.kind == .namespaceExportDeclaration || d.kind == .sourceFile && d.asSourceFile.globalExports.exists }) {
                errorOrSuggestion(compilerOptions.allowUmdGlobalAccess != .true, errorLocation, .x_0_refers_to_a_UMD_global_but_the_current_file_is_a_module_Consider_adding_an_import_instead, [.string(name)])
            }
        }
        // If we're in a parameter initializer or binding name, we can't reference the values of the parameter whose initializer we're within or parameters to the right
        if associatedDeclarationForContainingInitializerOrBindingName.exists && !withinDeferredContext && (meaning & .value) == .value {
            let candidate = getMergedSymbol(getLateBoundSymbol(result))
            let root = associatedDeclarationForContainingInitializerOrBindingName.rootDeclaration
            // A parameter initializer or binding pattern initializer within a parameter cannot refer to itself
            if candidate == getSymbolOfDeclaration(associatedDeclarationForContainingInitializerOrBindingName) {
                error(errorLocation, .parameter_0_cannot_reference_itself, [.string(declarationNameToString(associatedDeclarationForContainingInitializerOrBindingName.name))])
            } else if candidate.valueDeclaration.exists && candidate.valueDeclaration.pos > associatedDeclarationForContainingInitializerOrBindingName.pos && root.parent.locals.exists && getSymbol(root.parent.locals, candidate.name, meaning) == candidate {
                error(errorLocation, .parameter_0_cannot_reference_identifier_1_declared_after_it, [.string(declarationNameToString(associatedDeclarationForContainingInitializerOrBindingName.name)), .string(declarationNameToString(errorLocation))])
            }
        }
        if errorLocation.exists && meaning.has(.value) && result.flags.has(.alias) && !result.flags.has(.value) && !isValidTypeOnlyAliasUseSite(errorLocation) {
            let typeOnlyDeclaration = getTypeOnlyAliasDeclarationEx(result, .value)
            if typeOnlyDeclaration.exists {
                let message: Message! = nodeKindIs(typeOnlyDeclaration, .of(.exportSpecifier, .exportDeclaration, .namespaceExport)) ? .x_0_cannot_be_used_as_a_value_because_it_was_exported_using_export_type : .x_0_cannot_be_used_as_a_value_because_it_was_imported_using_import_type
                addTypeOnlyDeclarationRelatedInfo(error(errorLocation, message, [.string(name)]), typeOnlyDeclaration, name)
            }
        }
        // Look at 'compilerOptions.isolatedModules' and not 'getIsolatedModules(...)' (which considers 'verbatimModuleSyntax')
        // here because 'verbatimModuleSyntax' will already have an error for importing a type without 'import type'.
        if compilerOptions.isolatedModules == .true && result.exists && isInExternalModule && (meaning & .value) == .value {
            let isGlobal = getSymbol(globals, name, meaning) == result
            var nonValueSymbol: Symbol = .none
            if isGlobal && lastLocation.kind == .sourceFile {
                nonValueSymbol = getSymbol(lastLocation.locals, name, ~.value)
            }
            if nonValueSymbol.exists {
                let importDecl = nonValueSymbol.declarationList.find({ d in nodeKindIs(d, .of(.importSpecifier, .importClause, .namespaceImport, .importEqualsDeclaration)) })
                if importDecl.exists && !isTypeOnlyImportDeclaration(importDecl) {
                    error(importDecl, .import_0_conflicts_with_global_value_used_in_this_file_so_must_be_declared_with_a_type_only_import_when_isolatedModules_is_enabled, [.string(name)])
                }
            }
        }
    }

    func checkResolvedBlockScopedVariable(_ result: Symbol, _ errorLocation: Node) {
        assert(result.flags.has(.blockScopedVariable) || result.flags.has(.class) || result.flags.has(.enum))
        if result.flags.has(.function | .functionScopedVariable | .assignment) && result.flags.has(.class) {
            // constructor functions aren't block scoped
            return
        }
        // Block-scoped variables cannot be used before their definition
        let declaration = result.declarationList.find({ d in isBlockOrCatchScoped(d) || d.isClassLike || d.kind == .enumDeclaration })
        if declaration.isNone {
            fatalError("checkResolvedBlockScopedVariable could not find block-scoped declaration")
        }
        if !declaration.flags.has(.ambient) && !isBlockScopedNameDeclaredBeforeUse(declaration, errorLocation) {
            var diagnostic: Diagnostic!
            let declarationName = declarationNameToString(getNameOfDeclaration(declaration))
            if result.flags.has(.blockScopedVariable) {
                diagnostic = error(errorLocation, .block_scoped_variable_0_used_before_its_declaration, [.string(declarationName)])
            } else if result.flags.has(.class) {
                diagnostic = error(errorLocation, .class_0_used_before_its_declaration, [.string(declarationName)])
            } else if result.flags.has(.regularEnum) {
                diagnostic = error(errorLocation, .enum_0_used_before_its_declaration, [.string(declarationName)])
            } else {
                assert(result.flags.has(.constEnum))
                if compilerOptions.getIsolatedModules() {
                    diagnostic = error(errorLocation, .enum_0_used_before_its_declaration, [.string(declarationName)])
                }
            }
            if diagnostic != nil {
                diagnostic.addRelatedInfo(createDiagnosticForNode(declaration, .x_0_is_declared_here, [.string(declarationName)]))
            }
        }
    }

    func isBlockScopedNameDeclaredBeforeUse(_ declaration: Node, _ usage: Node) -> Bool {
        let declarationFile = declaration.sourceFile
        let useFile = usage.sourceFile
        if declarationFile != useFile {
            // nodes are in different files and order cannot be determined
            return true
        }
        let declContainer = getEnclosingBlockScopeContainer(declaration)
        // deferred usage in a type context is always OK regardless of the usage position:
        if usage.flags.has(.jsDoc) || isInTypeQuery(usage) || isInAmbientOrTypeNode(usage) {
            return true
        }
        if declaration.pos <= usage.pos && !(declaration.kind == .propertyDeclaration && isThisProperty(usage.parent) && declaration.initializer.isNone && !isExclamationToken(declaration.postfixToken)) {
            // declaration is before usage
            if declaration.kind == .bindingElement {
                // still might be illegal if declaration and usage are both binding elements (eg var [a = b, b = b] = [1, 2])
                let errorBindingElement = findAncestorKind(usage, .bindingElement)
                if errorBindingElement.exists {
                    return findAncestor(errorBindingElement, { $0.kind == .bindingElement }) != findAncestor(declaration, { $0.kind == .bindingElement }) || declaration.pos < errorBindingElement.pos
                }
                // or it might be illegal if usage happens before parent variable is declared (eg var [a] = a)
                return isBlockScopedNameDeclaredBeforeUse(findAncestorKind(declaration, .variableDeclaration), usage)
            } else if declaration.kind == .variableDeclaration {
                // still might be illegal if usage is in the initializer of the variable declaration (eg var a = a)
                return !isImmediatelyUsedInInitializerOfBlockScopedVariable(declaration, usage, declContainer)
            } else if declaration.isClassLike {
                // still might be illegal if the usage is within a computed property name in the class (eg class A { static p = "a"; [A.p]() {} })
                // or when used within a decorator in the class (e.g. `@dec(A.x) class A { static x = "x" }`),
                // except when used in a function that is not an IIFE (e.g., `@dec(() => A.x) class A { ... }`)
                var container = usage
                while container.exists && container != declaration {
                    if container.kind == .computedPropertyName && container.parent.parent == declaration || !legacyDecorators && container.kind == .decorator && (container.parent == declaration || container.parent.kind == .methodDeclaration && container.parent.parent == declaration || isAccessor(container.parent) && container.parent.parent == declaration || container.parent.kind == .propertyDeclaration && container.parent.parent == declaration || container.parent.kind == .parameter && container.parent.parent.parent == declaration) {
                        break
                    }
                    container = container.parent
                }
                if container.isNone || container == declaration {
                    return true
                }
                if !legacyDecorators && container.kind == .decorator {
                    var n = usage
                    while n.exists && n != container {
                        if n.isFunctionLike && getImmediatelyInvokedFunctionExpression(n).isNone {
                            break
                        }
                        n = n.parent
                    }
                    return n.exists && n != container
                }
                return false
            } else if declaration.kind == .propertyDeclaration {
                // still might be illegal if a self-referencing property initializer (eg private x = this.x)
                return !isPropertyImmediatelyReferencedWithinDeclaration(declaration, usage, false)
            } else if isParameterPropertyDeclaration(declaration, declaration.parent) {
                // foo = this.bar is illegal in emitStandardClassFields when bar is a parameter property
                return !(emitStandardClassFields && declaration.containingClass == usage.containingClass && isUsedInFunctionOrInstanceProperty(usage, declaration, declContainer))
            }
            return true
        }
        // declaration is after usage, but it can still be legal if usage is deferred:
        // 1. inside an export specifier
        // 2. inside a function
        // 3. inside an instance property initializer, a reference to a non-instance property
        //    (except when emitStandardClassFields: true and the reference is to a parameter property)
        // 4. inside a static property initializer, a reference to a static method in the same class
        // 5. inside a TS export= declaration (since we will move the export statement during emit to avoid TDZ)
        if usage.parent.kind == .exportSpecifier || usage.parent.kind == .exportAssignment && usage.parent.asExportAssignment.isExportEquals {
            // export specifiers do not use the variable, they only make it available for use
            return true
        }
        // When resolving symbols for exports, the `usage` location passed in can be the export site directly
        if usage.kind == .exportAssignment && usage.asExportAssignment.isExportEquals {
            return true
        }
        if isUsedInFunctionOrInstanceProperty(usage, declaration, declContainer) {
            if emitStandardClassFields && declaration.containingClass.exists && (declaration.kind == .propertyDeclaration || isParameterPropertyDeclaration(declaration, declaration.parent)) {
                return !isPropertyImmediatelyReferencedWithinDeclaration(declaration, usage, true)
            }
            return true
        }
        return false
    }

    func isUsedInFunctionOrInstanceProperty(_ usage: Node, _ declaration: Node, _ declContainer: Node) -> Bool {
        return findAncestorOrQuit(usage, { (current: Node) -> FindAncestorResult in
            if current == declContainer {
                return .quit
            }
            if current.isFunctionLike {
                return toFindAncestorResult(getImmediatelyInvokedFunctionExpression(current).isNone)
            }
            if current.kind == .classStaticBlockDeclaration {
                return toFindAncestorResult(declaration.pos < usage.pos)
            }
            if current.parent.exists && current.parent.kind == .propertyDeclaration {
                let propertyDeclaration = current.parent
                let initializerOfProperty = propertyDeclaration.initializer == current
                if initializerOfProperty {
                    if isStatic(current.parent) {
                        if declaration.kind == .methodDeclaration {
                            return .true
                        }
                        if declaration.kind == .propertyDeclaration && usage.containingClass == declaration.containingClass {
                            let propName = declaration.name
                            if propName.kind == .identifier || propName.kind == .privateIdentifier {
                                let t = getTypeOfSymbol(getSymbolOfDeclaration(declaration))
                                let staticBlocks = declaration.parent.members.nodes.filtered({ $0.kind == .classStaticBlockDeclaration })
                                if isPropertyInitializedInStaticBlocks(propName, t, staticBlocks, declaration.parent.pos, current.pos) {
                                    return .true
                                }
                            }
                        }
                    } else {
                        let isDeclarationInstanceProperty = declaration.kind == .propertyDeclaration && !isStatic(declaration)
                        if !isDeclarationInstanceProperty || usage.containingClass != declaration.containingClass {
                            return .true
                        }
                    }
                }
            }
            if current.parent.exists && current.parent.kind == .decorator {
                let decorator = current.parent.asDecorator
                if decorator.expression == current {
                    if decorator.parent.kind == .parameter {
                        if isUsedInFunctionOrInstanceProperty(decorator.parent.parent.parent, declaration, declContainer) {
                            return .true
                        }
                        return .quit
                    }
                    if decorator.parent.kind == .methodDeclaration {
                        if isUsedInFunctionOrInstanceProperty(decorator.parent.parent, declaration, declContainer) {
                            return .true
                        }
                        return .quit
                    }
                }
            }
            return .false
        }).exists
    }

    // Return the type-only declaration node (if any) for the given alias symbol (non-transitively)
    func getTypeOnlyAliasDeclaration(_ symbol: Symbol) -> Node {
        if symbol.flags.has(.alias) {
            resolveAlias(symbol)
            return aliasSymbolLinks.get(symbol).typeOnlyDeclaration
        }
        return .none
    }

    // Return the first type-only alias declaration node (if any) in the resolution chain that affects
    // the symbol for the given meaning
    func getTypeOnlyAliasDeclarationEx(_ symbol: Symbol, _ meaning: SymbolFlags) -> Node {
        var symbol = symbol
        while symbol.flags.has(.alias) && !symbol.flags.has(meaning) {
            let resolved = resolveAlias(symbol)
            let links = aliasSymbolLinks.get(symbol)
            if links.typeOnlyDeclaration.exists {
                return links.typeOnlyDeclaration
            }
            symbol = resolved
        }
        return .none
    }

    func getImmediateAliasedSymbol(_ symbol: Symbol) -> Symbol {
        assert(symbol.flags.has(.alias))
        let links = aliasSymbolLinks.get(symbol)
        if links.immediateTarget.isNone {
            let node = getDeclarationOfAliasSymbol(symbol)
            if node.isNone {
                fatalError("Unexpected nil in getImmediateAliasedSymbol")
            }
            links.immediateTarget = getTargetOfAliasDeclaration(node, true)
        }
        return links.immediateTarget
    }

    @discardableResult
    func addTypeOnlyDeclarationRelatedInfo(_ diagnostic: Diagnostic!, _ typeOnlyDeclaration: Node, _ name: Text) -> Diagnostic! {
        if typeOnlyDeclaration.isNone {
            return diagnostic
        }
        let isExport = typeOnlyDeclaration.kind == .exportSpecifier || typeOnlyDeclaration.kind == .exportDeclaration || typeOnlyDeclaration.kind == .namespaceExport
        return diagnostic.addRelatedInfo(newDiagnosticForNode(typeOnlyDeclaration, isExport ? .x_0_was_exported_here : .x_0_was_imported_here, [.string(name)]))
    }

    func getSymbol(_ symbols: SymbolTable, _ name: Text, _ meaning: SymbolFlags) -> Symbol {
        if meaning.has(.all) {
            let symbol = getMergedSymbol(symbols[name])
            if symbol.exists {
                if symbol.flags.has(meaning) {
                    return symbol
                }
                if symbol.flags.has(.alias) {
                    let targetFlags = getSymbolFlags(symbol)
                    // `targetFlags` will be `SymbolFlags.All` if an error occurred in alias resolution; this avoids cascading errors
                    if targetFlags.has(meaning) {
                        return symbol
                    }
                }
            }
        }
        // return nil if we can't find a symbol
        return .none
    }
}
