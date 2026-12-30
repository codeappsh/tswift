extension Checker {
    func getTargetOfImportEqualsDeclaration(_ node: Node) -> Symbol {
        // Node is ImportEqualsDeclaration | VariableDeclaration
        if node.kind == .variableDeclaration || node.asImportEqualsDeclaration.moduleReference.kind == .externalModuleReference {
            var moduleReference = getExternalModuleRequireArgument(node)
            if moduleReference.isNone {
                moduleReference = getExternalModuleImportEqualsDeclarationExpression(node)
            }
            let immediate = resolveExternalModuleName(node, moduleReference, false, .none)
            let resolved = resolveExternalModuleSymbol(immediate, true)
            if resolved.exists && ModuleKind.node20 <= moduleKind && moduleKind <= .nodeNext {
                let moduleExports = getExportOfModule(resolved, SymbolName.moduleExports, node, true)
                if moduleExports.exists {
                    return moduleExports
                }
            }
            markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
            return resolved
        }
        let resolved = getSymbolOfPartOfRightHandSideOfImportEquals(node.asImportEqualsDeclaration.moduleReference)
        checkAndReportErrorForResolvingImportAliasToTypeOnlySymbol(node, resolved)
        return resolved
    }

    func resolveExternalModuleTypeByLiteral(_ name: Node) -> Type {
        let moduleSym = resolveExternalModuleName(name, name, false, .none)
        if moduleSym.exists {
            let resolvedModuleSymbol = resolveExternalModuleSymbol(moduleSym, false)
            if resolvedModuleSymbol.exists {
                return getTypeOfSymbol(resolvedModuleSymbol)
            }
        }
        return anyType
    }

    // This function is only for imports with entity names
    func getSymbolOfPartOfRightHandSideOfImportEquals(_ entityName: Node) -> Symbol {
        var entityName = entityName
        // There are three things we might try to look for. In the following examples,
        // the search term is enclosed in |...|:
        //
        //     import a = |b|; // Namespace
        //     import a = |b.c|; // Value, type, namespace
        //     import a = |b.c|.d; // Namespace
        if entityName.kind == .identifier && isRightSideOfQualifiedNameOrPropertyAccess(entityName) {
            entityName = entityName.parent  // QualifiedName
        }
        // Check for case 1 and 3 in the above example
        if entityName.kind == .identifier || entityName.parent.kind == .qualifiedName {
            return resolveEntityName(entityName, .namespace, false, true, .none)
        }
        // Case 2 in above example
        // entityName.kind could be a QualifiedName or a Missing identifier
        assert(entityName.parent.kind == .importEqualsDeclaration)
        return resolveEntityName(entityName, .value | .type | .namespace, false, true, .none)
    }

    func checkAndReportErrorForResolvingImportAliasToTypeOnlySymbol(_ node: Node, _ resolved: Symbol) {
        let decl = node.asImportEqualsDeclaration
        var name = decl.moduleReference
        while true {
            if case let typeOnlyDeclaration = getTypeOnlyDeclarationOfEntityName(name), typeOnlyDeclaration.exists {
                let isExport = nodeKindIs(typeOnlyDeclaration, .of(.exportSpecifier, .exportDeclaration))
                let message: Message! = isExport ? .an_import_alias_cannot_reference_a_declaration_that_was_exported_using_export_type : .an_import_alias_cannot_reference_a_declaration_that_was_imported_using_import_type
                let relatedMessage: Message! = isExport ? .x_0_was_exported_here : .x_0_was_imported_here
                // TODO: how to get name for export *?
                var name = Text("*")
                if !(typeOnlyDeclaration.kind == .exportDeclaration) {
                    name = typeOnlyDeclaration.name.text
                }
                error(decl.moduleReference, message).addRelatedInfo(createDiagnosticForNode(typeOnlyDeclaration, relatedMessage, [.string(name)]))
                break
            }
            if name.kind == .identifier {
                break
            }
            name = name.asQualifiedName.left
        }
    }

    func getTypeOnlyDeclarationOfEntityName(_ name: Node) -> Node {
        if case let symbol = resolveEntityName(name, .value | .type | .namespace, true, true, .none), symbol.exists {
            return getTypeOnlyAliasDeclaration(symbol)
        }
        return .none
    }

    func getTargetOfImportClause(_ node: Node) -> Symbol {
        if node.asImportClause.phaseModifier == .sourceKeyword {
            let alias = getSymbolOfDeclaration(node)
            let links = aliasSymbolLinks.get(alias)
            if links.immediateTarget.isNone {
                let symbol = newSymbol(.functionScopedVariable, node.name.text)
                symbol.declarationList = alias.declarationList
                valueSymbolLinks.get(symbol).resolvedType = getGlobalAbstractModuleSourceType()
                links.immediateTarget = symbol
            }
            return links.immediateTarget
        }
        let moduleSymbol = resolveExternalModuleName(node, getModuleSpecifierFromNode(node.parent), false, getTypeFromImportAttributes(getImportAttributes(node.parent)))
        if moduleSymbol.exists {
            return getTargetOfModuleDefault(moduleSymbol, node, true)
        }
        return .none
    }

    func getTargetOfModuleDefault(_ moduleSymbol: Symbol, _ node: Node, _ dontResolveAlias: Bool) -> Symbol {
        let file = moduleSymbol.declarationList.find({ $0.kind == .sourceFile })
        let specifier = getModuleSpecifierForImportOrExport(node)
        var exportDefaultSymbol: Symbol = .none
        var exportModuleDotExportsSymbol: Symbol = .none
        if isShorthandAmbientModuleSymbol(moduleSymbol) {
            // !!! exportDefaultSymbol = moduleSymbol
            // Does nothing?
        } else if file.exists && specifier.exists && ModuleKind.node20 <= moduleKind && moduleKind <= .nodeNext && getEmitSyntaxForModuleSpecifierExpression(specifier) == .commonJS && program.getImpliedNodeFormatForEmit(file.asSourceFile) == .esNext {
            exportModuleDotExportsSymbol = resolveExportByName(moduleSymbol, SymbolName.moduleExports, node, dontResolveAlias)
        }
        if exportModuleDotExportsSymbol.exists {
            // We have a transpiled default import where the `require` resolves to an ES module with a `module.exports` named
            // export. With `esModuleInterop` (always enabled), this will work:
            //
            // const dep_1 = __importDefault(require("./dep.mjs")); // wraps like { default: require("./dep.mjs") }
            // dep_1.default; // require("./dep.mjs") -> the `module.exports` export value
            markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
            return exportModuleDotExportsSymbol
        } else {
            exportDefaultSymbol = resolveExportByName(moduleSymbol, SymbolName.default, node, dontResolveAlias)
        }
        if specifier.isNone {
            return exportDefaultSymbol
        }
        // node is ImportClause | ImportSpecifier | ExportSpecifier
        var attributes: Node = .none
        if node.kind == .importClause {
            attributes = getImportAttributes(node.parent)
        } else if node.kind == .importSpecifier {
            attributes = getImportAttributes(node.parent.parent.parent)
        } else if node.kind == .exportSpecifier {
            attributes = getImportAttributes(node.parent.parent)
        }
        let hasDefaultOnly = isOnlyImportableAsDefault(specifier, moduleSymbol, getTypeFromImportAttributes(attributes))
        let hasSyntheticDefault = canHaveSyntheticDefault(file, moduleSymbol, dontResolveAlias, specifier)
        if exportDefaultSymbol.isNone && !hasSyntheticDefault && !hasDefaultOnly {
            if node.kind == .importClause {
                reportNonDefaultExport(moduleSymbol, node)
            } else {
                var name: Node = .none
                if isImportOrExportSpecifier(node) {
                    name = node.propertyNameOrName
                } else {
                    name = node.name
                }
                errorNoModuleMemberSymbol(moduleSymbol, moduleSymbol, node, name)
            }
        } else if hasSyntheticDefault || hasDefaultOnly {
            // per emit behavior, a synthetic default overrides a "real" .default member if `__esModule` is not present
            var resolved = resolveExternalModuleSymbol(moduleSymbol, dontResolveAlias)
            if resolved.isNone {
                resolved = resolveSymbolEx(moduleSymbol, dontResolveAlias)
            }
            markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
            return resolved
        }
        markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
        return exportDefaultSymbol
    }

    func reportNonDefaultExport(_ moduleSymbol: Symbol, _ node: Node) {
        if moduleSymbol.exports.exists && moduleSymbol.exports[node.symbol.name].exists {
            error(node, .module_0_has_no_default_export_Did_you_mean_to_use_import_1_from_0_instead, [.string(symbolToString(moduleSymbol)), .string(symbolToString(node.symbol))])
        } else {
            let diagnostic: Diagnostic! = error(node.name, .module_0_has_no_default_export, [.string(symbolToString(moduleSymbol))])
            var exportStar: Symbol = .none
            if moduleSymbol.exports.exists {
                exportStar = moduleSymbol.exports[SymbolName.exportStar]
            }
            if exportStar.exists {
                let defaultExport = exportStar.declarationList.find({ (decl: Node) -> Bool in
                    if !(decl.kind == .exportDeclaration && decl.moduleSpecifier.exists) {
                        return false
                    }
                    let resolvedExternalModuleName = resolveExternalModuleName(decl, decl.moduleSpecifier, false, getTypeFromImportAttributes(getImportAttributes(decl)))
                    return resolvedExternalModuleName.exists && resolvedExternalModuleName.exports[SymbolName.default].exists
                })
                if defaultExport.exists {
                    diagnostic.addRelatedInfo(createDiagnosticForNode(defaultExport, .x_export_Asterisk_does_not_re_export_a_default))
                }
            }
        }
    }

    func resolveExportByName(_ moduleSymbol: Symbol, _ name: Text, _ sourceNode: Node, _ dontResolveAlias: Bool) -> Symbol {
        let exportValue = moduleSymbol.exports[SymbolName.exportEquals]
        var exportSymbol: Symbol = .none
        if exportValue.exists {
            exportSymbol = getPropertyOfTypeEx(getTypeOfSymbol(exportValue), name, true, false)
        } else {
            exportSymbol = moduleSymbol.exports[name]
        }
        let resolved = resolveSymbolEx(exportSymbol, dontResolveAlias)
        markSymbolOfAliasDeclarationIfTypeOnly(sourceNode, .none)
        return resolved
    }

    func getTargetOfNamespaceImport(_ node: Node, _ dontRecursivelyResolve: Bool) -> Symbol {
        let moduleSpecifier = getModuleSpecifierForImportOrExport(node)
        let immediate = resolveExternalModuleName(node, moduleSpecifier, false, getTypeFromImportAttributes(getImportAttributes(node.parent.parent)))
        let resolved = resolveESModuleSymbol(immediate, node, moduleSpecifier, dontRecursivelyResolve)
        markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
        return resolved
    }

    func getTargetOfNamespaceExport(_ node: Node, _ dontRecursivelyResolve: Bool) -> Symbol {
        let moduleSpecifier = getModuleSpecifierForImportOrExport(node)
        if moduleSpecifier.exists {
            let immediate = resolveExternalModuleName(node, moduleSpecifier, false, getTypeFromImportAttributes(getImportAttributes(node.parent)))
            let resolved = resolveESModuleSymbol(immediate, node, moduleSpecifier, dontRecursivelyResolve)
            markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
            return resolved
        }
        return .none
    }

    func getTargetOfImportSpecifier(_ node: Node) -> Symbol {
        let name = node.propertyNameOrName
        if node.kind == .importSpecifier && moduleExportNameIsDefault(name) {
            let specifier = getModuleSpecifierForImportOrExport(node)
            if specifier.exists {
                let moduleSymbol = resolveExternalModuleName(node, specifier, false, getTypeFromImportAttributes(getImportAttributes(node.parent.parent.parent)))
                if moduleSymbol.exists {
                    return getTargetOfModuleDefault(moduleSymbol, node, true)
                }
            }
        }
        var root = node.parent.parent.parent  // ImportDeclaration
        if node.kind == .bindingElement {
            root = node.rootDeclaration
        }
        let resolved = getExternalModuleMember(root, node, true)
        markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
        return resolved
    }

    func getExternalModuleMember(_ node: Node, _ specifier: Node, _ dontResolveAlias: Bool) -> Symbol {
        // node is ImportDeclaration | ExportDeclaration | VariableDeclaration
        // specifier is ImportSpecifier | ExportSpecifier | BindingElement | PropertyAccessExpression
        var moduleSpecifier = getExternalModuleRequireArgument(node)
        if moduleSpecifier.isNone {
            moduleSpecifier = getExternalModuleName(node)
        }
        var attributes: Node = .none
        if hasImportAttributes(node) {
            attributes = getImportAttributes(node)
        }
        let importAttributesType = getTypeFromImportAttributes(attributes)
        let moduleSymbol = resolveExternalModuleName(node, moduleSpecifier, false, importAttributesType)
        var name: Node = .none
        if !(specifier.kind == .propertyAccessExpression) {
            name = specifier.propertyNameOrName
        } else {
            name = specifier.name
        }
        if !(name.kind == .identifier) && !(name.kind == .stringLiteral) {
            return .none
        }
        let nameText = name.text
        let targetSymbol = resolveESModuleSymbol(moduleSymbol, specifier, moduleSpecifier, false)
        if targetSymbol.exists {
            // Note: The empty string is a valid module export name:
            //
            //   import { "" as foo } from "./foo";
            //   export { foo as "" };
            //
            if !nameText.isEmpty || name.kind == .stringLiteral {
                if isShorthandAmbientModuleSymbol(moduleSymbol) {
                    return moduleSymbol
                }
                var symbolFromVariable: Symbol = .none
                // First check if module was specified with "export=". If so, get the member from the resolved type
                if moduleSymbol.exists && moduleSymbol.exports[SymbolName.exportEquals].exists {
                    symbolFromVariable = getPropertyOfTypeEx(getTypeOfSymbol(targetSymbol), nameText, true, false)
                } else {
                    symbolFromVariable = getPropertyOfVariable(targetSymbol, nameText)
                }
                // if symbolFromVariable is export - get its final target
                symbolFromVariable = resolveSymbolEx(symbolFromVariable, dontResolveAlias)
                var exportContainer = targetSymbol
                if moduleSymbol.exists && moduleSymbol.exports[SymbolName.exportEquals].exists {
                    // For `export =` modules, supplemental type/namespace exports live on the original module symbol.
                    exportContainer = moduleSymbol
                }
                var symbolFromModule = getExportOfModule(exportContainer, nameText, specifier, dontResolveAlias)
                if symbolFromModule.isNone && nameText == SymbolName.default {
                    let file = moduleSymbol.declarationList.find({ $0.kind == .sourceFile })
                    if isOnlyImportableAsDefault(moduleSpecifier, moduleSymbol, importAttributesType) || canHaveSyntheticDefault(file, moduleSymbol, dontResolveAlias, moduleSpecifier) {
                        symbolFromModule = resolveExternalModuleSymbol(moduleSymbol, dontResolveAlias)
                        if symbolFromModule.isNone {
                            symbolFromModule = resolveSymbolEx(moduleSymbol, dontResolveAlias)
                        }
                    }
                }
                var symbol = symbolFromVariable
                if symbolFromModule.exists {
                    symbol = symbolFromModule
                    if symbolFromVariable.exists {
                        symbol = combineValueAndTypeSymbols(symbolFromVariable, symbolFromModule)
                    }
                }
                if isImportOrExportSpecifier(specifier) && isOnlyImportableAsDefault(moduleSpecifier, moduleSymbol, importAttributesType) && nameText != SymbolName.default {
                    error(name, .named_imports_from_a_JSON_file_into_an_ECMAScript_module_are_not_allowed_when_module_is_set_to_0, [.string(moduleKind.name)])
                } else if symbol.isNone {
                    errorNoModuleMemberSymbol(moduleSymbol, targetSymbol, node, name)
                }
                return symbol
            }
        }
        return .none
    }

    func getPropertyOfVariable(_ symbol: Symbol, _ name: Text) -> Symbol {
        if symbol.flags.has(.variable) {
            let typeAnnotation = symbol.valueDeclaration.type
            if typeAnnotation.exists {
                return resolveSymbol(getPropertyOfType(getTypeFromTypeNode(typeAnnotation), name))
            }
        }
        return .none
    }

    // This function creates a synthetic symbol that combines the value side of one symbol with the
    // type/namespace side of another symbol. Consider this example:
    //
    //	declare module graphics {
    //	    interface Point {
    //	        x: number;
    //	        y: number;
    //	    }
    //	}
    //	declare var graphics: {
    //	    Point: new (x: number, y: number) => graphics.Point;
    //	}
    //	declare module "graphics" {
    //	    export = graphics;
    //	}
    //
    // An 'import { Point } from "graphics"' needs to create a symbol that combines the value side 'Point'
    // property with the type/namespace side interface 'Point'.
    func combineValueAndTypeSymbols(_ valueSymbol: Symbol, _ typeSymbol: Symbol) -> Symbol {
        if valueSymbol == unknownSymbol && typeSymbol == unknownSymbol {
            return unknownSymbol
        }
        if typeSymbol.flags.has(.value) {
            return typeSymbol
        }
        if valueSymbol.flags.has(.type | .namespace) {
            return valueSymbol
        }
        let result = newSymbol(valueSymbol.flags | typeSymbol.flags, valueSymbol.name)
        assert(!valueSymbol.declarationList.isEmpty || !typeSymbol.declarationList.isEmpty)
        result.declarationList = valueSymbol.declarationList.concatenated(with: typeSymbol.declarationList).withoutRepeats()
        result.parent = valueSymbol.parent
        if result.parent.isNone {
            result.parent = typeSymbol.parent
        }
        result.valueDeclaration = valueSymbol.valueDeclaration
        result.members = typeSymbol.members.cloned()
        result.exports = valueSymbol.exports.cloned()
        return result
    }

    func getExportOfModule(_ symbol: Symbol, _ nameText: Text, _ specifier: Node, _ dontResolveAlias: Bool) -> Symbol {
        if symbol.flags.has(.module) {
            let exportSymbol = getExportsOfSymbol(symbol)[nameText]
            let resolved = resolveSymbolEx(exportSymbol, dontResolveAlias)
            let exportStarDeclaration = moduleSymbolLinks.get(symbol).typeOnlyExportStarMap[nameText]
            markSymbolOfAliasDeclarationIfTypeOnly(specifier, exportStarDeclaration)
            return resolved
        }
        return .none
    }

    func isOnlyImportableAsDefault(_ usage: Node, _ resolvedModule: Symbol, _ importAttributesType: Type) -> Bool {
        var resolvedModule = resolvedModule
        // In Node.js, JSON modules don't get named exports
        if ModuleKind.node16 <= moduleKind && moduleKind <= .nodeNext {
            let usageMode = getEmitSyntaxForModuleSpecifierExpression(usage)
            if usageMode == .esNext {
                if resolvedModule.isNone {
                    resolvedModule = resolveExternalModuleName(usage, usage, true, importAttributesType)
                }
                var targetFile: SourceFileNode = .none
                if resolvedModule.exists {
                    targetFile = getSourceFileOfModule(resolvedModule)
                }
                return targetFile.exists && (isJsonSourceFile(targetFile) || targetFile.fileName.declarationFileExtension == Text(".d.json.ts"))
            }
        }
        return false
    }

    func canHaveSyntheticDefault(_ file: Node, _ moduleSymbol: Symbol, _ dontResolveAlias: Bool, _ usage: Node) -> Bool {
        var usageMode: ModuleKind = .none
        if file.exists {
            usageMode = getEmitSyntaxForModuleSpecifierExpression(usage)
        }
        if file.exists && usageMode != .none {
            let targetMode = program.getImpliedNodeFormatForEmit(file.asSourceFile)
            if usageMode == .esNext && targetMode == .commonJS && ModuleKind.node16 <= moduleKind && moduleKind <= .nodeNext {
                // In Node.js, CommonJS modules always have a synthetic default when imported into ESM
                return true
            }
            if usageMode == .esNext && targetMode == .esNext {
                // No matter what the `module` setting is, if we're confident that both files
                // are ESM, there cannot be a synthetic default.
                return false
            }
            // For other files (not node16/nodenext with impliedNodeFormat), check if we can determine
            // the module format from project references
            if targetMode == .none && file.asSourceFile.isDeclarationFile {
                // Try to get the project reference - try both source file mapping and output file mapping
                // since declaration files can be mapped either way depending on how they're resolved
                if false {
                    // This is a declaration file from a project reference, so we can determine
                    // its module format from the referenced project's options
                    let targetModuleKind = program.getEmitModuleFormatOfFile(file.asSourceFile)
                    if usageMode == .esNext && ModuleKind.es2015 <= targetModuleKind && targetModuleKind <= .esNext {
                        return false
                    }
                }
            }
        }
        // Declaration files (and ambient modules)
        if file.isNone || file.asSourceFile.isDeclarationFile {
            // Definitely cannot have a synthetic default if they have a syntactic default member specified
            let defaultExportSymbol = resolveExportByName(moduleSymbol, SymbolName.default, .none, true)  // Dont resolve alias because we want the immediately exported symbol's declaration
            if defaultExportSymbol.exists && defaultExportSymbol.declarationList.some(isSyntacticDefault) {
                return false
            }
            // It _might_ still be incorrect to assume there is no __esModule marker on the import at runtime, even if there is no `default` member
            // So we check a bit more,
            if resolveExportByName(moduleSymbol, SymbolName.esModule, .none, dontResolveAlias).exists {
                // If there is an `__esModule` specified in the declaration (meaning someone explicitly added it or wrote it in their code),
                // it definitely is a module and does not have a synthetic default
                return false
            }
            // There are _many_ declaration files not written with esmodules in mind that still get compiled into a format with __esModule set
            // Meaning there may be no default at runtime - however to be on the permissive side, we allow access to a synthetic default member
            // as there is no marker to indicate if the accompanying JS has `__esModule` or not, or is even native esm
            return true
        }
        // TypeScript files never have a synthetic default (as they are always emitted with an __esModule marker) _unless_ they contain an export= statement
        if !file.isInJavaScriptFile {
            return hasExportAssignmentSymbol(moduleSymbol)
        }
        // JS files have a synthetic default if they do not contain ES2015+ module syntax (export = is not valid in js) _and_ do not have an __esModule marker
        return (file.asSourceFile.externalModuleIndicator.isNone || file.asSourceFile.externalModuleIndicator == file) && resolveExportByName(moduleSymbol, SymbolName.esModule, .none, dontResolveAlias).isNone
    }

    func getEmitSyntaxForModuleSpecifierExpression(_ usage: Node) -> ModuleKind {
        if usage.isStringLiteralLike {
            return program.getEmitSyntaxForUsageLocation(usage.sourceFile, usage)
        }
        return .none
    }

    func errorNoModuleMemberSymbol(_ moduleSymbol: Symbol, _ targetSymbol: Symbol, _ node: Node, _ name: Node) {
        if compilerOptions.noCheck.isTrue {
            return
        }
        let moduleName = getFullyQualifiedName(moduleSymbol, node)
        let declarationName = declarationNameToString(name)
        var suggestion: Symbol = .none
        if name.kind == .identifier {
            suggestion = getSuggestedSymbolForNonexistentModule(name, targetSymbol)
        }
        if suggestion.exists {
            let suggestionName = symbolToString(suggestion)
            let diagnostic: Diagnostic! = error(name, .x_0_has_no_exported_member_named_1_Did_you_mean_2, [.string(moduleName), .string(declarationName), .string(suggestionName)])
            if suggestion.valueDeclaration.exists {
                diagnostic.addRelatedInfo(createDiagnosticForNode(suggestion.valueDeclaration, .x_0_is_declared_here, [.string(suggestionName)]))
            }
        } else {
            if moduleSymbol.exports[SymbolName.default].exists {
                error(name, .module_0_has_no_exported_member_1_Did_you_mean_to_use_import_1_from_0_instead, [.string(moduleName), .string(declarationName)])
            } else {
                reportNonExportedMember(name, declarationName, moduleSymbol, moduleName)
            }
        }
    }

    func reportNonExportedMember(_ name: Node, _ declarationName: Text, _ moduleSymbol: Symbol, _ moduleName: Text) {
        var localSymbol: Symbol = .none
        if case let locals = moduleSymbol.valueDeclaration.locals, locals.exists {
            localSymbol = locals[name.text]
        }
        let exports = moduleSymbol.exports
        if localSymbol.exists {
            if case let exportedEqualsSymbol = exports[SymbolName.exportEquals], exportedEqualsSymbol.exists {
                if getSymbolIfSameReference(exportedEqualsSymbol, localSymbol).exists {
                    reportInvalidImportEqualsExportMember(name, declarationName, moduleName)
                } else {
                    error(name, .module_0_has_no_exported_member_1, [.string(moduleName), .string(declarationName)])
                }
            } else {
                var exportedSymbol: Symbol = .none
                for (_, symbol) in exports {
                    if getSymbolIfSameReference(symbol, localSymbol).exists {
                        exportedSymbol = symbol
                        break
                    }
                }
                var diagnostic: Diagnostic!
                if exportedSymbol.exists {
                    diagnostic = error(name, .module_0_declares_1_locally_but_it_is_exported_as_2, [.string(moduleName), .string(declarationName), .string(symbolToString(exportedSymbol))])
                } else {
                    diagnostic = error(name, .module_0_declares_1_locally_but_it_is_not_exported, [.string(moduleName), .string(declarationName)])
                }
                for (i, decl) in localSymbol.declarationList.enumerated() {
                    diagnostic.addRelatedInfo(createDiagnosticForNode(decl, i == 0 ? .x_0_is_declared_here : .x_and_here, [.string(declarationName)]))
                }
            }
        } else {
            error(name, .module_0_has_no_exported_member_1, [.string(moduleName), .string(declarationName)])
        }
    }

    func reportInvalidImportEqualsExportMember(_ name: Node, _ declarationName: Text, _ moduleName: Text) {
        if moduleKind >= .es2015 {
            error(name, .x_0_can_only_be_imported_by_using_a_default_import, [.string(declarationName)])
        } else if name.isInJavaScriptFile {
            error(name, .x_0_can_only_be_imported_by_using_a_require_call_or_by_using_a_default_import, [.string(declarationName)])
        } else {
            error(name, .x_0_can_only_be_imported_by_using_import_1_require_2_or_a_default_import, [.string(declarationName), .string(declarationName), .string(moduleName)])
        }
    }

    func getTargetOfExportSpecifier(_ node: Node, _ meaning: SymbolFlags, _ dontResolveAlias: Bool) -> Symbol {
        let name = node.propertyNameOrName
        if moduleExportNameIsDefault(name) {
            let specifier = getModuleSpecifierForImportOrExport(node)
            if specifier.exists {
                let moduleSymbol = resolveExternalModuleName(node, specifier, false, getTypeFromImportAttributes(getImportAttributes(node.parent.parent)))
                if moduleSymbol.exists {
                    return getTargetOfModuleDefault(moduleSymbol, node, dontResolveAlias)
                }
            }
        }
        let exportDeclaration = node.parent.parent
        var resolved: Symbol = .none
        if exportDeclaration.moduleSpecifier.exists {
            resolved = getExternalModuleMember(exportDeclaration, node, dontResolveAlias)
        } else if name.kind == .stringLiteral {
            resolved = .none
        } else {
            resolved = resolveEntityName(name, meaning, false, dontResolveAlias, .none)
        }
        markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
        return resolved
    }

    func getTargetOfExportAssignment(_ node: Node) -> Symbol {
        // An `export =` / `export default` inside a namespace/module block is a grammar error;
        // checkExportAssignment reports it and returns without resolving the expression. Mirror that
        // bail-out here (using the same container computation) so that alias resolution triggered by
        // the emit resolver does not resolve — and report "Cannot find name" diagnostics on — the
        // expression, which would produce diagnostics inconsistent with checking.
        if isContainedByNamespace(node) {
            return .none
        }
        let resolved = getTargetOfAliasLikeExpression(node.expression)
        markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
        return resolved
    }

    func getTargetOfBinaryExpression(_ node: Node) -> Symbol {
        let resolved = getTargetOfAliasLikeExpression(node.asBinaryExpression.right)
        markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
        return resolved
    }

    func getTargetOfAliasLikeExpression(_ expression: Node) -> Symbol {
        if expression.kind == .classExpression {
            return checkExpressionCached(expression).symbol
        }
        if !isEntityName(expression) && !isEntityNameExpression(expression) {
            return .none
        }
        let aliasLike = resolveEntityName(expression, .value | .type | .namespace, true, true, .none)
        if aliasLike.exists {
            return aliasLike
        }
        checkExpressionCached(expression)
        return getResolvedSymbolOrNil(expression)
    }

    func getTargetOfNamespaceExportDeclaration(_ node: Node) -> Symbol {
        if canHaveSymbol(node.parent) {
            let resolved = resolveExternalModuleSymbol(node.parent.symbol, true)
            markSymbolOfAliasDeclarationIfTypeOnly(node, .none)
            return resolved
        }
        return .none
    }

    func getTargetOfAccessExpression(_ node: Node) -> Symbol {
        if node.parent.kind == .binaryExpression {
            let expr = node.parent.asBinaryExpression
            if expr.left == node && expr.operatorToken.kind == .equalsToken {
                return getTargetOfAliasLikeExpression(expr.right)
            }
        }
        return .none
    }

    func getModuleSpecifierForImportOrExport(_ node: Node) -> Node {
        switch node.kind {
        case .importClause:
            return getModuleSpecifierFromNode(node.parent)
        case .importEqualsDeclaration:
            if node.asImportEqualsDeclaration.moduleReference.kind == .externalModuleReference {
                return node.asImportEqualsDeclaration.moduleReference.expression
            } else {
                return .none
            }
        case .namespaceImport:
            return getModuleSpecifierFromNode(node.parent.parent)
        case .importSpecifier:
            return getModuleSpecifierFromNode(node.parent.parent.parent)
        case .namespaceExport:
            return getModuleSpecifierFromNode(node.parent)
        case .exportSpecifier:
            return getModuleSpecifierFromNode(node.parent.parent)
        default:
            break
        }
        fatalError("Unhandled case in getModuleSpecifierForImportOrExport")
    }

    /**
     * Marks a symbol as type-only if its declaration is syntactically type-only.
     * If it is not itself marked type-only, but resolves to a type-only alias
     * somewhere in its resolution chain, save a reference to the type-only alias declaration
     * so the alias _not_ marked type-only can be identified as _transitively_ type-only.
     *
     * This function is called on each alias declaration that could be type-only or resolve to
     * another type-only alias during `resolveAlias`, so that later, when an alias is used in a
     * JS-emitting expression, we can quickly determine if that symbol is effectively type-only
     * and issue an error if so.
     *
     * @param aliasDeclaration The alias declaration not marked as type-only
     * @param immediateTarget The symbol to which the alias declaration immediately resolves
     * @param finalTarget The symbol to which the alias declaration ultimately resolves
     * @param overwriteEmpty Checks `resolvesToSymbol` for type-only declarations even if `aliasDeclaration`
     * has already been marked as not resolving to a type-only alias. Used when recursively resolving qualified
     * names of import aliases, e.g. `import C = a.b.C`. If namespace `a` is not found to be type-only, the
     * import declaration will initially be marked as not resolving to a type-only symbol. But, namespace `b`
     * must still be checked for a type-only marker, overwriting the previous negative result if found.
     */
    @discardableResult
    func markSymbolOfAliasDeclarationIfTypeOnly(_ aliasDeclaration: Node, _ exportStarDeclaration: Node) -> Bool {
        if aliasDeclaration.isNone || !isDeclarationNode(aliasDeclaration) {
            return false
        }
        // If the declaration itself is type-only, mark it and return. No need to check what it resolves to.
        let sourceSymbol = getSymbolOfDeclaration(aliasDeclaration)
        let links = aliasSymbolLinks.get(sourceSymbol)
        if links.typeOnlyDeclaration.isNone && isTypeOnlyImportOrExportDeclaration(aliasDeclaration) {
            links.typeOnlyDeclaration = aliasDeclaration
            return true
        }
        if links.typeOnlyDeclaration.isNone && exportStarDeclaration.exists {
            links.typeOnlyDeclaration = exportStarDeclaration
            return true
        }
        return links.typeOnlyDeclaration.exists
    }

    @discardableResult
    func resolveExternalModuleName(_ location: Node, _ moduleReferenceExpression: Node, _ ignoreErrors: Bool, _ importAttributesType: Type) -> Symbol {
        var ignoreErrors = ignoreErrors
        var errorMessage: Message! = getCannotResolveModuleNameErrorForSpecificModule(moduleReferenceExpression)
        if errorMessage == nil {
            errorMessage = .cannot_find_module_0_or_its_corresponding_type_declarations
        }
        ignoreErrors = ignoreErrors || compilerOptions.noCheck.isTrue
        return resolveExternalModuleNameWorker(location, moduleReferenceExpression, ignoreErrors ? nil : errorMessage, ignoreErrors, false, importAttributesType)
    }

    func getCannotResolveModuleNameErrorForSpecificModule(_ moduleName: Node) -> Message! {
        if moduleName.kind == .stringLiteral {
            if NodeCoreModules.all.contains(moduleName.text) {
                if compilerOptions.usesWildcardTypes() {
                    return .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_node_Try_npm_i_save_dev_types_Slashnode
                }
                return .cannot_find_name_0_Do_you_need_to_install_type_definitions_for_node_Try_npm_i_save_dev_types_Slashnode_and_then_add_node_to_the_types_field_in_your_tsconfig
            }
        }
        return nil
    }

    @discardableResult
    func resolveExternalModuleNameWorker(_ location: Node, _ moduleReferenceExpression: Node, _ moduleNotFoundError: Message!, _ ignoreErrors: Bool, _ isForAugmentation: Bool, _ importAttributesType: Type) -> Symbol {
        if moduleReferenceExpression.isStringLiteralLike {
            if isSourcePhaseImport(moduleReferenceExpression.parent) {
                return .none
            }
            return resolveExternalModule(location, moduleReferenceExpression.text, moduleNotFoundError, !ignoreErrors ? moduleReferenceExpression : .none, isForAugmentation, importAttributesType)
        }
        return .none
    }

    func getExternalModuleFileFromDeclaration(_ declaration: Node) -> SourceFileNode {
        var specifier: Node = .none
        if declaration.kind == .moduleDeclaration {
            if declaration.name.kind == .stringLiteral {
                specifier = declaration.name
            }
        } else {
            specifier = getExternalModuleName(declaration)
        }
        var importAttributesType: Type = .none
        if hasImportAttributes(declaration) {
            importAttributesType = getTypeFromImportAttributes(getImportAttributes(declaration))
        }
        // This is only used by emit and type printing, after checking has already reported any
        // resolution errors for this specifier. Resolve with ignoreErrors so that these queries
        // don't add new diagnostics (e.g. an implicit-any-module suggestion) as a side effect.
        let moduleSymbol = resolveExternalModuleNameWorker(specifier, specifier, nil, true, false, importAttributesType)
        if moduleSymbol.isNone {
            return .none
        }
        let decl = getDeclarationOfKind(moduleSymbol, .sourceFile)
        if decl.isNone {
            return .none
        }
        return decl.asSourceFile
    }

    // Resolves the module reference to a pattern ambient module, if one exists.
    // If a resolved symbol from regular module resolution exists and we have an empty import attributes type,
    // we prefer the resolved symbol.
    func tryResolvePatternAmbientModule(_ resolvedSymbol: Symbol, _ moduleReference: Text, _ importAttributesType: Type) -> Symbol {
        if isEmptyObjectType(importAttributesType) && resolvedSymbol.exists {
            return resolvedSymbol
        }
        if !patternAmbientModules.isEmpty {
            let candidates = patternAmbientModules.filtered({ (v: PatternAmbientModule) -> Bool in
                let moduleAttributesType = getTypeOfModuleImportAttributes(v.symbol)
                return v.pattern.matches(moduleReference) && isTypeAssignableTo(importAttributesType, moduleAttributesType)
            })
            if !candidates.isEmpty {
                let augmentation = patternAmbientModuleAugmentations[moduleReference]
                let augmentationTarget = patternAmbientModuleAugmentationTargets[moduleReference]
                if candidates.count == 1 {
                    let mergedCandidate = getMergedSymbol(candidates[0].symbol)
                    if augmentation.exists && augmentationTarget == mergedCandidate {
                        return getMergedSymbol(augmentation)
                    }
                    return mergedCandidate
                }
                var bestTypeCandidates: Slice<PatternAmbientModule> = .none
                outer: for (i, candidate) in candidates.enumerated() {
                    let candidateType = getTypeOfModuleImportAttributes(candidate.symbol)
                    for (j, other) in candidates.enumerated() {
                        let otherType = getTypeOfModuleImportAttributes(other.symbol)
                        if i != j && isTypeStrictSubtypeOf(otherType, candidateType) && !isTypeIdenticalTo(otherType, candidateType) {
                            continue outer
                        }
                    }
                    bestTypeCandidates.append(candidate)
                }
                if bestTypeCandidates.count == 1 {
                    let mergedCandidate = getMergedSymbol(bestTypeCandidates[0].symbol)
                    if augmentation.exists && augmentationTarget == mergedCandidate {
                        return getMergedSymbol(augmentation)
                    }
                    return mergedCandidate
                }
                let pattern = findBestPatternMatch(bestTypeCandidates, moduleReference)
                let mergedCandidate = getMergedSymbol(pattern.symbol)
                if augmentation.exists && augmentationTarget == mergedCandidate {
                    return getMergedSymbol(augmentation)
                }
                return mergedCandidate
            }
        }
        return resolvedSymbol
    }

    func tryFindAmbientModule(_ moduleName: Text, _ withAugmentations: Bool) -> Symbol {
        if isExternalModuleNameRelative(moduleName) {
            return .none
        }
        let symbol = getSymbol(globals, quoted(moduleName), .valueModule)
        // merged symbol is module declaration symbol combined with all augmentations
        if withAugmentations {
            return getMergedSymbol(symbol)
        }
        return symbol
    }

    func getAmbientModules() -> Slice<Symbol> {
        if ambientModules.isNone {
            ambientModules = .empty
            let seen = Map<Symbol, Bool>.make()
            for (sym, global) in globals {
                if isAmbientModuleSymbolName(sym) {
                    ambientModules.append(global)
                    seen[global] = Bool()
                }
            }
            for module in patternAmbientModules {
                let symbol = getMergedSymbol(module.symbol)
                if case let (_, ok) = seen.lookup(symbol), !ok {
                    ambientModules.append(symbol)
                    seen[symbol] = Bool()
                }
            }
        }
        return ambientModules
    }

    func resolveExternalModuleSymbol(_ moduleSymbol: Symbol, _ dontResolveAlias: Bool) -> Symbol {
        if moduleSymbol.exists {
            let exportEquals = resolveSymbolEx(moduleSymbol.exports[SymbolName.exportEquals], dontResolveAlias)
            if exportEquals.exists {
                return getMergedSymbol(exportEquals)
            }
        }
        return moduleSymbol
    }

    // Resolves the given external module symbol, possibly removing call and construct signatures or creating a
    // wrapper module with a synthetic default.
    func resolveESModuleSymbol(_ moduleSymbol: Symbol, _ node: Node, _ moduleSpecifier: Node, _ dontRecursivelyResolve: Bool) -> Symbol {
        var symbol = resolveExternalModuleSymbol(moduleSymbol, true)
        if dontRecursivelyResolve {
            return symbol
        }
        if isNonLocalAlias(symbol, .value | .type | .namespace) {
            // When the module has an export= with a pure alias, we transitively resolve and propagate any typeOnlyDeclaration
            symbol = getMergedSymbol(resolveIndirectionAlias(getSymbolOfDeclaration(node), symbol))
        }
        if symbol.exists {
            let referenceParent = moduleSpecifier.parent
            var namespaceImport: Node = .none
            if referenceParent.kind == .importDeclaration {
                namespaceImport = getNamespaceDeclarationNode(referenceParent)
            }
            if namespaceImport.exists || isImportCall(referenceParent) {
                var reference: Node = .none
                if isImportCall(referenceParent) {
                    reference = referenceParent.arguments.nodes[0]
                } else {
                    reference = referenceParent.moduleSpecifier
                }
                let typ = getTypeOfSymbol(symbol)
                let defaultOnlyType = getTypeWithSyntheticDefaultOnly(typ, symbol, moduleSymbol, reference, getImportAttributesTypeForModuleSpecifier(reference))
                if defaultOnlyType.exists {
                    return cloneTypeAsModuleType(symbol, defaultOnlyType, referenceParent)
                }
                let targetFile = moduleSymbol.declarationList.find({ $0.kind == .sourceFile })
                let usageMode = getEmitSyntaxForModuleSpecifierExpression(reference)
                var exportModuleDotExportsSymbol: Symbol = .none
                if namespaceImport.exists && targetFile.exists && ModuleKind.node20 <= moduleKind && moduleKind <= .nodeNext && usageMode == .commonJS && program.getImpliedNodeFormatForEmit(targetFile.asSourceFile) == .esNext {
                    exportModuleDotExportsSymbol = getExportOfModule(symbol, SymbolName.moduleExports, namespaceImport, true)
                }
                if exportModuleDotExportsSymbol.exists {
                    if hasSignatures(typ) {
                        return cloneTypeAsModuleType(exportModuleDotExportsSymbol, typ, referenceParent)
                    }
                    return exportModuleDotExportsSymbol
                }
                let isEsmCjsRef = targetFile.exists && isESMFormatImportImportingCommonjsFormatFile(usageMode, program.getImpliedNodeFormatForEmit(targetFile.asSourceFile))
                if hasSignatures(typ) || getPropertyOfTypeEx(typ, SymbolName.default, true, false).exists || isEsmCjsRef {
                    var moduleType: Type = .none
                    if typ.flags.has(.structuredType) {
                        moduleType = getTypeWithSyntheticDefaultImportType(typ, symbol, moduleSymbol, reference)
                    } else {
                        moduleType = createDefaultPropertyWrapperForModule(symbol, symbol.parent, .none)
                    }
                    return cloneTypeAsModuleType(symbol, moduleType, referenceParent)
                }
            }
        }
        return symbol
    }

    func hasSignatures(_ t: Type) -> Bool {
        return !getSignaturesOfStructuredType(t, .call).isEmpty || !getSignaturesOfStructuredType(t, .construct).isEmpty
    }

    func getTypeWithSyntheticDefaultOnly(_ t: Type, _ symbol: Symbol, _ originalSymbol: Symbol, _ moduleSpecifier: Node, _ importAttributesType: Type) -> Type {
        let hasDefaultOnly = isOnlyImportableAsDefault(moduleSpecifier, .none, importAttributesType)
        if hasDefaultOnly && t.exists && !isErrorType(t) {
            let key = CachedTypeKey(kind: .defaultOnlyType, typeId: t.id)
            if case let cached = cachedTypes[key], cached.exists {
                return cached
            }
            let result = createDefaultPropertyWrapperForModule(symbol, originalSymbol, .none)
            cachedTypes[key] = result
            return result
        }
        return .none
    }

    func getTypeWithSyntheticDefaultImportType(_ t: Type, _ symbol: Symbol, _ originalSymbol: Symbol, _ moduleSpecifier: Node) -> Type {
        if t.exists && !isErrorType(t) {
            let key = CachedTypeKey(kind: .syntheticType, typeId: t.id)
            if case let cached = cachedTypes[key], cached.exists {
                return cached
            }
            let file = originalSymbol.declarationList.find({ $0.kind == .sourceFile })
            let hasSyntheticDefault = canHaveSyntheticDefault(file, originalSymbol, false, moduleSpecifier)
            var syntheticType: Type = .none
            if hasSyntheticDefault {
                let anonymousSymbol = newSymbol(.typeLiteral, SymbolName.type)
                anonymousSymbol.declarationList = originalSymbol.declarationList
                let defaultContainingObject = createDefaultPropertyWrapperForModule(symbol, originalSymbol, anonymousSymbol)
                valueSymbolLinks.get(anonymousSymbol).resolvedType = defaultContainingObject
                if isValidSpreadType(t) {
                    syntheticType = getSpreadType(t, defaultContainingObject, anonymousSymbol, .none, false)
                } else {
                    syntheticType = defaultContainingObject
                }
            } else {
                syntheticType = t
            }
            cachedTypes[key] = syntheticType
            return syntheticType
        }
        return t
    }

    func isCommonJSRequire(_ node: Node) -> Bool {
        if !isRequireCall(node, true) {
            return false
        }
        if !(node.expression.kind == .identifier) {
            fatalError("Expected identifier for require call")
        }
        // Make sure require is not a local function
        let resolvedRequire = resolveName(node.expression, node.expression.text, .value, nil, true, false)
        if resolvedRequire == requireSymbol {
            return true
        }
        // project includes symbol named 'require' - make sure that it is ambient and local non-alias
        if resolvedRequire.isNone || resolvedRequire.flags.has(.alias) {
            return false
        }
        var targetDeclarationKind: Kind = .unknown
        if resolvedRequire.flags.has(.function) {
            targetDeclarationKind = .functionDeclaration
        } else if resolvedRequire.flags.has(.variable) {
            targetDeclarationKind = .variableDeclaration
        } else {
            targetDeclarationKind = .unknown
        }
        if targetDeclarationKind != .unknown {
            let decl = getDeclarationOfKind(resolvedRequire, targetDeclarationKind)
            // function/variable declaration should be ambient
            return decl.exists && decl.flags.has(.ambient)
        }
        return false
    }

    func createDefaultPropertyWrapperForModule(_ symbol: Symbol, _ originalSymbol: Symbol, _ anonymousSymbol: Symbol) -> Type {
        var anonymousSymbol = anonymousSymbol
        let memberTable = SymbolTable.make()
        let newSymbol = newSymbol(.alias, SymbolName.default)
        newSymbol.parent = originalSymbol
        valueSymbolLinks.get(newSymbol).nameType = getStringLiteralType(Text("default"))
        aliasSymbolLinks.get(newSymbol).aliasTarget = resolveSymbol(symbol)
        memberTable.set(SymbolName.default, newSymbol)
        if anonymousSymbol.isNone && originalSymbol.exists {
            anonymousSymbol = self.newSymbol(.objectLiteral, SymbolName.object)
            anonymousSymbol.declarationList = originalSymbol.declarationList
        }
        return newAnonymousType(anonymousSymbol, memberTable, .none, .none, .none)
    }

    func cloneTypeAsModuleType(_ symbol: Symbol, _ moduleType: Type, _ referenceParent: Node) -> Symbol {
        let result = newSymbol(symbol.flags, symbol.name)
        result.declarationList = symbol.declarationList.cloned()
        result.valueDeclaration = symbol.valueDeclaration
        result.members = symbol.members.cloned()
        result.exports = symbol.exports.cloned()
        result.parent = symbol.parent
        let links = exportTypeLinks.get(result)
        links.target = symbol
        links.originatingImport = referenceParent
        let resolvedModuleType = resolveStructuredTypeMembers(moduleType)
        valueSymbolLinks.get(result).resolvedType = newAnonymousType(result, members(of: resolvedModuleType), .none, .none, resolvedModuleType.indexInfos)
        return result
    }

    func getTargetOfAliasDeclaration(_ node: Node, _ dontRecursivelyResolve: Bool) -> Symbol {
        if node.isNone {
            return .none
        }
        switch node.kind {
        case .importEqualsDeclaration, .variableDeclaration:
            return getTargetOfImportEqualsDeclaration(node)
        case .importClause:
            return getTargetOfImportClause(node)
        case .namespaceImport:
            return getTargetOfNamespaceImport(node, dontRecursivelyResolve)
        case .namespaceExport:
            return getTargetOfNamespaceExport(node, dontRecursivelyResolve)
        case .importSpecifier, .bindingElement:
            return getTargetOfImportSpecifier(node)
        case .exportSpecifier:
            return getTargetOfExportSpecifier(node, .value | .type | .namespace, true)
        case .exportAssignment:
            return getTargetOfExportAssignment(node)
        case .binaryExpression:
            return getTargetOfBinaryExpression(node)
        case .namespaceExportDeclaration:
            return getTargetOfNamespaceExportDeclaration(node)
        case .shorthandPropertyAssignment:
            return resolveEntityName(node.asShorthandPropertyAssignment.name, .value | .type | .namespace, true, true, .none)
        case .propertyAssignment:
            return getTargetOfAliasLikeExpression(node.initializer)
        case .elementAccessExpression, .propertyAccessExpression:
            return getTargetOfAccessExpression(node)
        default:
            break
        }
        fatalError("\(Text("Unhandled case in getTargetOfAliasDeclaration: ") + Text(node.kind.text))")
    }

    /**
     * Resolves a qualified name and any involved aliases.
     */
    func resolveEntityName(_ name: Node, _ meaning: SymbolFlags, _ ignoreErrors: Bool, _ dontResolveAlias: Bool, _ location: Node) -> Symbol {
        if name.isMissing {
            return .none
        }
        var symbol: Symbol = .none
        switch name.kind {
        case .identifier:
            var message: Message!
            if !ignoreErrors {
                if meaning == .namespace || nodeIsSynthesized(name) {
                    message = .cannot_find_namespace_0
                } else {
                    message = getCannotFindNameDiagnosticForName(getFirstIdentifier(name))
                }
            }
            var resolveLocation = location
            if resolveLocation.isNone {
                resolveLocation = name
            }
            if meaning == .namespace {
                symbol = getMergedSymbol(resolveName(resolveLocation, name.text, meaning, nil, true, false))
                if symbol.isNone {
                    let alias = getMergedSymbol(resolveName(resolveLocation, name.text, .alias, nil, true, false))
                    if alias.exists && alias.name == SymbolName.exportEquals {
                        // resolve typedefs exported from commonjs, stored on the module symbol
                        symbol = alias.parent
                    }
                }
                if symbol.isNone && message != nil {
                    resolveName(resolveLocation, name.text, meaning, message, true, false)
                }
            } else {
                symbol = getMergedSymbol(resolveName(resolveLocation, name.text, meaning, message, true, false))
            }
        case .qualifiedName:
            let qualified = name.asQualifiedName
            symbol = resolveQualifiedName(name, qualified.left, qualified.right, meaning, ignoreErrors, location)
        case .propertyAccessExpression:
            let access = name.asPropertyAccessExpression
            symbol = resolveQualifiedName(name, access.expression, access.name, meaning, ignoreErrors, location)
        default:
            fatalError("Unknown entity name kind")
        }
        if symbol.exists && symbol != unknownSymbol {
            if !nodeIsSynthesized(name) && isEntityName(name) && (symbol.flags.has(.alias) || name.parent.exists && name.parent.kind == .exportAssignment) {
                markSymbolOfAliasDeclarationIfTypeOnly(getAliasDeclarationFromName(name), .none)
            }
            // We know a symbol with the given meaning exists along the alias chain, so resolve until we find it.
            while !symbol.flags.has(meaning) && !dontResolveAlias && symbol.flags.has(.alias) {
                symbol = resolveAlias(symbol)
            }
        }
        return symbol
    }

    func resolveQualifiedName(_ name: Node, _ left: Node, _ right: Node, _ meaning: SymbolFlags, _ ignoreErrors: Bool, _ location: Node) -> Symbol {
        var namespace = resolveEntityName(left, .namespace, ignoreErrors, false, location)
        if namespace.isNone || right.isMissing {
            return .none
        }
        if namespace == unknownSymbol {
            return namespace
        }
        if namespace.valueDeclaration.exists && namespace.valueDeclaration.isInJavaScriptFile && compilerOptions.getModuleResolutionKind() != .bundler && namespace.valueDeclaration.kind == .variableDeclaration && namespace.valueDeclaration.initializer.exists && isCommonJSRequire(namespace.valueDeclaration.initializer) {
            let moduleName = namespace.valueDeclaration.initializer.arguments.nodes[0]
            let moduleSym = resolveExternalModuleName(moduleName, moduleName, false, .none)
            if moduleSym.exists {
                let resolvedModuleSymbol = resolveExternalModuleSymbol(moduleSym, false)
                if resolvedModuleSymbol.exists {
                    namespace = resolvedModuleSymbol
                }
            }
        }
        let text = right.text
        var symbol = getMergedSymbol(getSymbol(getExportsOfSymbol(namespace), text, meaning))
        if symbol.isNone && namespace.flags.has(.alias) {
            // `namespace` can be resolved further if there was a symbol merge with a re-export
            symbol = getMergedSymbol(getSymbol(getExportsOfSymbol(resolveAlias(namespace)), text, meaning))
        }
        if symbol.isNone {
            if !ignoreErrors {
                let namespaceName = getFullyQualifiedName(namespace, .none)
                let declarationName = declarationNameToString(right)
                let suggestionForNonexistentModule = getSuggestedSymbolForNonexistentModule(right, namespace)
                if suggestionForNonexistentModule.exists {
                    error(right, .x_0_has_no_exported_member_named_1_Did_you_mean_2, [.string(namespaceName), .string(declarationName), .string(symbolToString(suggestionForNonexistentModule))])
                    return .none
                }
                var containingQualifiedName: Node = .none
                if name.kind == .qualifiedName {
                    containingQualifiedName = getContainingQualifiedNameNode(name)
                }
                let canSuggestTypeof = globalObjectType.exists && meaning.has(.type) && containingQualifiedName.exists && !(containingQualifiedName.parent.kind == .typeOfExpression) && tryGetQualifiedNameAsValue(containingQualifiedName).exists
                if canSuggestTypeof {
                    error(containingQualifiedName, .x_0_refers_to_a_value_but_is_being_used_as_a_type_here_Did_you_mean_typeof_0, [.string(entityNameToString(containingQualifiedName))])
                    return .none
                }
                if meaning.has(.namespace) {
                    if name.parent.kind == .qualifiedName {
                        let exportedTypeSymbol = getMergedSymbol(getSymbol(getExportsOfSymbol(namespace), text, .type))
                        if exportedTypeSymbol.exists {
                            let qualified = name.parent.asQualifiedName
                            error(qualified.right, .cannot_access_0_1_because_0_is_a_type_but_not_a_namespace_Did_you_mean_to_retrieve_the_type_of_the_property_1_in_0_with_0_1, [.string(symbolToString(exportedTypeSymbol)), .string(qualified.right.text)])
                            return .none
                        }
                    }
                }
                error(right, .namespace_0_has_no_exported_member_1, [.string(namespaceName), .string(declarationName)])
            }
        }
        return symbol
    }

    func tryGetQualifiedNameAsValue(_ node: Node) -> Symbol {
        let id = getFirstIdentifier(node)
        var symbol = resolveName(id, id.text, .value, nil, true, false)
        if symbol.isNone {
            return .none
        }
        var n = id
        while n.parent.kind == .qualifiedName {
            let t = getTypeOfSymbol(symbol)
            symbol = getPropertyOfType(t, n.parent.asQualifiedName.right.text)
            if symbol.isNone {
                return .none
            }
            n = n.parent
        }
        return symbol
    }

    func getSuggestedSymbolForNonexistentModule(_ name: Node, _ targetModule: Symbol) -> Symbol {
        return getSpellingSuggestionForName(name.text, getExportsOfModule(targetModule).symbols, .moduleMember)
    }

    func getFullyQualifiedName(_ symbol: Symbol, _ containingLocation: Node) -> Text {
        if symbol.parent.exists {
            return getFullyQualifiedName(symbol.parent, containingLocation) + Text(".") + symbolToString(symbol)
        }
        return symbolToStringEx(symbol, containingLocation, .all, .doNotIncludeSymbolChain | .allowAnyNodeKind)
    }

    @discardableResult
    func getExportsOfSymbol(_ symbol: Symbol) -> SymbolTable {
        if symbol.flags.has(.lateBindingContainer) {
            return getResolvedMembersOrExportsOfSymbol(symbol, .resolvedExports)
        }
        if symbol.flags.has(.module) {
            return getExportsOfModule(symbol)
        }
        return symbol.exports
    }

    func getResolvedMembersOrExportsOfSymbol(_ symbol: Symbol, _ resolutionKind: MembersOrExportsResolutionKind) -> SymbolTable {
        let links = membersAndExportsLinks.get(symbol)
        if links[resolutionKind].isNone {
            let isStatic = resolutionKind == .resolvedExports
            var earlySymbols = symbol.exports
            if !isStatic {
                earlySymbols = symbol.members
            } else if symbol.flags.has(.module) {
                (earlySymbols, _) = getExportsOfModuleWorker(symbol)
            }
            links[resolutionKind] = earlySymbols
            // fill in any as-yet-unresolved late-bound members.
            var lateSymbols: SymbolTable = .none
            for decl in symbol.declarationList {
                for member in getMembersOfDeclaration(decl) {
                    if isStatic == hasStaticModifier(member) {
                        if hasLateBindableName(member) {
                            if lateSymbols.isNone {
                                lateSymbols = SymbolTable.make()
                            }
                            lateBindMember(symbol, earlySymbols, lateSymbols, member)
                        } else if hasLateBindableIndexSignature(member) {
                            if lateSymbols.isNone {
                                lateSymbols = SymbolTable.make()
                            }
                            lateBindIndexSignature(symbol, earlySymbols, lateSymbols, member)
                        }
                    }
                }
            }
            if isStatic {
                if case let assignmentSymbol = symbol.exports[SymbolName.assignment], assignmentSymbol.exists {
                    for member in assignmentSymbol.declarationList {
                        if hasLateBindableName(member) {
                            if lateSymbols.isNone {
                                lateSymbols = SymbolTable.make()
                            }
                            lateBindMember(symbol, earlySymbols, lateSymbols, member)
                        }
                    }
                }
            }
            links[resolutionKind] = combineSymbolTables(earlySymbols, lateSymbols)
        }
        return links[resolutionKind]
    }

    // Performs late-binding of a dynamic member. This performs the same function for
    // late-bound members that `declareSymbol` in binder.ts performs for early-bound
    // members.
    //
    // If a symbol is a dynamic name from a computed property, we perform an additional "late"
    // binding phase to attempt to resolve the name for the symbol from the type of the computed
    // property's expression. If the type of the expression is a string-literal, numeric-literal,
    // or unique symbol type, we can use that type as the name of the symbol.
    //
    // For example, given:
    //
    //	const x = Symbol();
    //
    //	interface I {
    //	  [x]: number;
    //	}
    //
    // The binder gives the property `[x]: number` a special symbol with the name "__computed".
    // In the late-binding phase we can type-check the expression `x` and see that it has a
    // unique symbol type which we can then use as the name of the member. This allows users
    // to define custom symbols that can be used in the members of an object type.
    //
    // @param parent The containing symbol for the member.
    // @param earlySymbols The early-bound symbols of the parent.
    // @param lateSymbols The late-bound symbols of the parent.
    // @param decl The member to bind.
    @discardableResult
    func lateBindMember(_ parent: Symbol, _ earlySymbols: SymbolTable, _ lateSymbols: SymbolTable, _ decl: Node) -> Symbol {
        assert(decl.symbol.exists)
        let links = symbolNodeLinks.get(decl)
        if links.resolvedSymbol.isNone {
            // In the event we attempt to resolve the late-bound name of this member recursively,
            // fall back to the early-bound name of this member.
            links.resolvedSymbol = decl.symbol
            var declName: Node = .none
            if decl.kind == .binaryExpression {
                declName = decl.asBinaryExpression.left
            } else {
                declName = decl.name
            }
            var t: Type = .none
            if declName.kind == .elementAccessExpression {
                t = checkExpressionCached(declName.asElementAccessExpression.argumentExpression)
            } else {
                t = checkComputedPropertyName(declName)
            }
            if isTypeUsableAsPropertyName(t) {
                let memberName = getPropertyNameFromType(t)
                let symbolFlags = decl.symbol.flags
                // Get or add a late-bound symbol for the member. This allows us to merge late-bound accessor declarations.
                var lateSymbol = lateSymbols[memberName]
                if lateSymbol.isNone {
                    lateSymbol = newSymbolEx(.none, memberName, .late)
                    lateSymbols.set(memberName, lateSymbol)
                }
                // Report an error if there's a symbol declaration with the same name and conflicting flags.
                let earlySymbol = earlySymbols[memberName]
                if lateSymbol.flags.has(getExcludedSymbolFlags(symbolFlags)) {
                    // If we have an existing early-bound member, combine its declarations so that we can
                    // report an error at each declaration.
                    var declarations: Slice<Node> = .none
                    if earlySymbol.exists {
                        declarations = earlySymbol.declarationList.concatenated(with: lateSymbol.declarationList)
                    } else {
                        declarations = lateSymbol.declarationList
                    }
                    var name = memberName
                    if t.flags.has(.uniqueESSymbol) {
                        name = declarationNameToString(declName)
                    }
                    for d in declarations {
                        error(getNameOfDeclaration(d).or(d), .duplicate_identifier_0, [.string(name)])
                    }
                    error(declName.or(decl), .duplicate_identifier_0, [.string(name)])
                    if lateSymbol.flags.has(.accessor) && lateSymbol.flags & .accessor != symbolFlags & .accessor {
                        lateSymbol.flags = lateSymbol.flags | .accessor
                    }
                    lateSymbol = newSymbolEx(.none, memberName, .late)
                }
                valueSymbolLinks.get(lateSymbol).nameType = t
                addDeclarationToLateBoundSymbol(lateSymbol, decl, symbolFlags)
                if lateSymbol.parent.isNone {
                    lateSymbol.parent = parent
                }
                links.resolvedSymbol = lateSymbol
            }
        }
        return links.resolvedSymbol
    }

    func lateBindIndexSignature(_ parent: Symbol, _ earlySymbols: SymbolTable, _ lateSymbols: SymbolTable, _ decl: Node) {
        // First, late bind the index symbol itself, if needed
        var indexSymbol = lateSymbols[SymbolName.index]
        if indexSymbol.isNone {
            let early = earlySymbols[SymbolName.index]
            if early.isNone {
                indexSymbol = newSymbolEx(.none, SymbolName.index, .late)
            } else {
                indexSymbol = cloneSymbol(early)
                indexSymbol.checkFlags = indexSymbol.checkFlags | .late
            }
            lateSymbols.set(SymbolName.index, indexSymbol)
        }
        // Then just add the computed name as a late bound declaration
        // (note: unlike `addDeclarationToLateBoundSymbol` we do not set up a `.lateSymbol` on `decl`'s links,
        // since that would point at an index symbol and not a single property symbol, like most consumers would expect)
        if indexSymbol.declarationList.isEmpty || !decl.symbol.flags.has(.replaceableByMethod) {
            indexSymbol.declarationList = indexSymbol.declarationList.appending(decl)
        }
    }

    // Adds a declaration to a late-bound dynamic member. This performs the same function for
    // late-bound members that `addDeclarationToSymbol` in binder.ts performs for early-bound
    // members.
    func addDeclarationToLateBoundSymbol(_ symbol: Symbol, _ member: Node, _ symbolFlags: SymbolFlags) {
        assert(symbol.checkFlags.has(.late))
        lateBoundLinks.get(member.symbol).lateSymbol = symbol
        if symbol.declarationList.isEmpty || !member.symbol.flags.has(.replaceableByMethod) {
            symbol.flags = symbol.flags | symbolFlags
            symbol.declarationList = symbol.declarationList.appending(member)
        } else if symbol.flags.has(.replaceableByMethod) && member.symbol.flags.has(.method) {
            // Remove all replacable-by-method members, along with their flags.
            symbol.declarationList = symbol.declarationList.filtered(isNotReplacableByMethod).appending(member)
            let oldFlags = symbol.flags
            symbol.flags = .transient
            for d in symbol.declarationList {
                symbol.flags = symbol.flags | d.symbol.flags
            }
            if oldFlags.has(.accessor) {
                symbol.flags = symbol.flags | .accessor
            }
        }
        if symbolFlags.has(.value) {
            symbol.setValueDeclaration(member)
        }
    }

    /**
     * Gets a SymbolTable containing both the early- and late-bound members of a symbol.
     *
     * For a description of late-binding, see `lateBindMember`.
     */
    @discardableResult
    func getMembersOfSymbol(_ symbol: Symbol) -> SymbolTable {
        if symbol.flags.has(.lateBindingContainer) {
            return getResolvedMembersOrExportsOfSymbol(symbol, .resolvedMembers)
        }
        return symbol.members
    }

    func getExportsOfModule(_ moduleSymbol: Symbol) -> SymbolTable {
        let links = moduleSymbolLinks.get(moduleSymbol)
        if links.resolvedExports.isNone {
            let (exports, typeOnlyExportStarMap) = getExportsOfModuleWorker(moduleSymbol)
            links.resolvedExports = exports
            links.typeOnlyExportStarMap = typeOnlyExportStarMap
        }
        return links.resolvedExports
    }

    func getExportsOfModuleWorker(_ moduleSymbol: Symbol) -> (SymbolTable, Map<Text, Node>) {
        var moduleSymbol = moduleSymbol
        var exports: SymbolTable = .none
        var typeOnlyExportStarMap: Map<Text, Node> = .none
        var visitedSymbols: Slice<Symbol> = .none
        var nonTypeOnlySymbols: Slice<Symbol> = .none
        // The ES6 spec permits export * declarations in a module to circularly reference the module itself. For example,
        // module 'a' can 'export * from "b"' and 'b' can 'export * from "a"' without error.
        func visit(_ symbol: Symbol, _ exportStar: Node, _ isTypeOnly: Bool) -> SymbolTable {
            if !isTypeOnly && symbol.exists {
                // Add non-type-only names before checking if we've visited this module,
                // because we might have visited it via an 'export type *', and visiting
                // again with 'export *' will override the type-onlyness of its exports.
                nonTypeOnlySymbols.append(symbol)
            }
            if symbol.isNone || symbol.exports.isNone || visitedSymbols.contains(symbol) {
                return .none
            }
            visitedSymbols.append(symbol)
            let symbols = symbol.exports.cloned()
            // All export * declarations are collected in an __export symbol by the binder
            let exportStars = symbol.exports[SymbolName.exportStar]
            if exportStars.exists {
                let nestedSymbols = SymbolTable.make()
                let lookupTable = Map<Text, ExportCollision>.make()
                // How many names there were after each `export *`, which tells where a name came from first.
                var nameCounts: [(count: Int, node: Node)] = []
                for node in exportStars.declarationList {
                    let resolvedModule = resolveExternalModuleName(node, node.moduleSpecifier, false, getTypeFromImportAttributes(getImportAttributes(node)))
                    let exportedSymbols = visit(resolvedModule, node, isTypeOnly || node.isTypeOnly)
                    extendExportSymbols(nestedSymbols, exportedSymbols, lookupTable, node, nameCounts)
                    nameCounts.append((nestedSymbols.count, node))
                }
                for (id, s) in lookupTable {
                    // It's not an error if the file with multiple `export *`s with duplicate names exports a member with that name itself
                    if id == SymbolName.exportEquals || s.exportsWithDuplicate.isEmpty || symbols[id].exists {
                        continue
                    }
                    for node in s.exportsWithDuplicate {
                        addDiagnostic(createDiagnosticForNode(node, .module_0_has_already_exported_a_member_named_1_Consider_explicitly_re_exporting_to_resolve_the_ambiguity, [.string(s.specifierText), .string(id)]))
                    }
                }
                extendExportSymbols(symbols, nestedSymbols, .none, .none, [])
            }
            if exportStar.exists && exportStar.isTypeOnly {
                if typeOnlyExportStarMap.isNone {
                    typeOnlyExportStarMap = Map<Text, Node>.make()
                }
                for (name, _) in symbols {
                    typeOnlyExportStarMap[name] = exportStar
                }
            }
            return symbols
        }
        var originalModule: Symbol = .none
        if moduleSymbol.exists {
            if resolveSymbolEx(moduleSymbol.exports[SymbolName.exportEquals], false).exists {
                originalModule = moduleSymbol
            }
        }
        // A module defined by an 'export=' consists of one export that needs to be resolved
        moduleSymbol = resolveExternalModuleSymbol(moduleSymbol, false)
        exports = visit(moduleSymbol, .none, false)
        if exports.isNone {
            exports = SymbolTable.make()
        }
        // A CommonJS module defined by an 'export=' might also export typedefs, stored on the original module
        if originalModule.exists && originalModule.exports.count > 1 {
            for (_, symbol) in originalModule.exports {
                if symbol.name == SymbolName.exportEquals || symbol.name == SymbolName.exportStar {
                    continue
                }
                let flags = getSymbolFlags(symbol)
                if flags.has(.type | .namespace) && !flags.has(.value) && exports[symbol.name].isNone {
                    exports.set(symbol.name, symbol)
                }
            }
        }
        if typeOnlyExportStarMap.exists {
            for symbol in nonTypeOnlySymbols {
                for (name, _) in symbol.exports {
                    typeOnlyExportStarMap.remove(name)
                }
            }
        }
        return (exports, typeOnlyExportStarMap)
    }

    /**
     * Extends one symbol table with another while collecting information on name collisions for error message generation into the `lookupTable` argument
     * Not passing `lookupTable` and `exportNode` disables this collection, and just extends the tables
     */
    func extendExportSymbols(_ target: SymbolTable, _ source: SymbolTable, _ lookupTable: Map<Text, ExportCollision>, _ exportNode: Node, _ nameCounts: [(count: Int, node: Node)]) {
        for (id, sourceSymbol) in source {
            if id == SymbolName.default {
                continue
            }
            let position = target.position(of: id)
            if position < 0 {
                target.set(id, sourceSymbol)
            } else if lookupTable.exists && exportNode.exists && resolveSymbol(target.symbol(at: position)) != resolveSymbol(sourceSymbol) {
                if lookupTable[id].isNone {
                    let first = nameCounts.first { position < $0.count }?.node ?? exportNode
                    lookupTable[id] = ExportCollision.make(specifierText: getTextOfNode(first.moduleSpecifier))
                }
                lookupTable[id].exportsWithDuplicate.append(exportNode)
            }
        }
    }

    // Resolve an alias symbol to the first target symbol in the resolution chain that includes some other
    // meaning. Pure aliases are eagerly resolved and any type-only markers are back-propagated to the original
    // symbol. The function panics if the argument is not a symbol with an alias meaning.
    @discardableResult
    func resolveAlias(_ symbol: Symbol) -> Symbol {
        if !symbol.flags.has(.alias) {
            fatalError("Should only get alias here")
        }
        let links = aliasSymbolLinks.get(symbol)
        if links.aliasTarget.isNone {
            if !pushTypeResolution(Entity(symbol), .aliasTarget) {
                return unknownSymbol
            }
            let node = getDeclarationOfAliasSymbol(symbol)
            if node.isNone {
                fatalError("\(Text("Unexpected nil in resolveAlias for symbol: ") + symbolToString(symbol))")
            }
            var target = getTargetOfAliasDeclaration(node, false)
            if isNonLocalAlias(target, .value | .type | .namespace) {
                // When the target is a pure alias, we transitively resolve and propagate any typeOnlyDeclaration
                target = resolveIndirectionAlias(symbol, target)
            }
            links.aliasTarget = target.or(unknownSymbol)
            if !popTypeResolution() {
                error(node, .circular_definition_of_import_alias_0, [.string(symbolToString(symbol))])
                links.aliasTarget = unknownSymbol
            }
        }
        return links.aliasTarget
    }

    func resolveIndirectionAlias(_ source: Symbol, _ target: Symbol) -> Symbol {
        let result = getMergedSymbol(resolveAlias(target))
        if case let targetLinks = aliasSymbolLinks.get(target), targetLinks.typeOnlyDeclaration.exists {
            if case let sourceLinks = aliasSymbolLinks.get(source), sourceLinks.typeOnlyDeclaration.isNone {
                sourceLinks.typeOnlyDeclaration = targetLinks.typeOnlyDeclaration
            }
        }
        return result
    }

    func tryResolveAlias(_ symbol: Symbol) -> Symbol {
        let links = aliasSymbolLinks.get(symbol)
        if links.aliasTarget.exists || findResolutionCycleStartIndex(Entity(symbol), .aliasTarget) < 0 {
            return resolveAlias(symbol)
        }
        return .none
    }

    func resolveAliasWithDeprecationCheck(_ symbol: Symbol, _ location: Node) -> Symbol {
        var symbol = symbol
        if !symbol.flags.has(.alias) || isDeprecatedSymbol(symbol) || getDeclarationOfAliasSymbol(symbol).isNone {
            return symbol
        }
        let targetSymbol = resolveAlias(symbol)
        if targetSymbol == unknownSymbol || !makesSuggestions {
            return targetSymbol
        }
        while symbol.flags.has(.alias) {
            let target = getImmediateAliasedSymbol(symbol)
            if target.exists {
                if target == targetSymbol {
                    break
                }
                if !target.declarationList.isEmpty {
                    if isDeprecatedSymbol(target) {
                        addDeprecatedSuggestion(location, target.declarationList, target.name)
                        break
                    } else {
                        if symbol == targetSymbol {
                            break
                        }
                        symbol = target
                    }
                }
            } else {
                break
            }
        }
        return targetSymbol
    }

    /**
     * Gets combined flags of a `symbol` and all alias targets it resolves to. `resolveAlias`
     * is typically recursive over chains of aliases, but stops mid-chain if an alias is merged
     * with another exported symbol, e.g.
     * ```ts
     * // a.ts
     * export const a = 0;
     * // b.ts
     * export { a } from "./a";
     * export type a = number;
     * // c.ts
     * import { a } from "./b";
     * ```
     * Calling `resolveAlias` on the `a` in c.ts would stop at the merged symbol exported
     * from b.ts, even though there is still more alias to resolve. Consequently, if we were
     * trying to determine if the `a` in c.ts has a value meaning, looking at the flags on
     * the local symbol and on the symbol returned by `resolveAlias` is not enough.
     * @returns SymbolFlags.All if `symbol` is an alias that ultimately resolves to `unknown`;
     * combined flags of all alias targets otherwise.
     */
    func getSymbolFlags(_ symbol: Symbol) -> SymbolFlags {
        return getSymbolFlagsEx(symbol, false, false)
    }

    func getSymbolFlagsEx(_ symbol: Symbol, _ excludeTypeOnlyMeanings: Bool, _ excludeLocalMeanings: Bool) -> SymbolFlags {
        var symbol = symbol
        var seenSymbols: HandleSet<Symbol> = .none
        var flags: SymbolFlags = .none
        if !excludeLocalMeanings {
            flags = symbol.flags
        }
        while symbol.flags.has(.alias) {
            if excludeTypeOnlyMeanings && getTypeOnlyAliasDeclaration(symbol).exists {
                break
            }
            let target = getExportSymbolOfValueSymbolIfExported(resolveAlias(symbol))
            if target == unknownSymbol {
                return .all
            }
            if target.flags.has(.alias) {
                // Optimization - try to avoid creating or adding to `seenSymbols` if possible
                if target == symbol || seenSymbols.contains(target) {
                    break
                }
                if seenSymbols.count == 0 {
                    seenSymbols.insert(symbol)
                }
                seenSymbols.insert(target)
            }
            flags |= target.flags
            symbol = target
        }
        return flags
    }

    func getDeclarationOfAliasSymbol(_ symbol: Symbol) -> Node {
        return symbol.declarationList.findLast(isAliasSymbolDeclaration)
    }
}
