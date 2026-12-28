/// Errors about modules that cannot be found, or not be used this way.
extension Checker {
    func reportUnresolved(_ reference: ModuleReference, _ resolved: ResolvedModule?, _ problem: Message?, _ notFound: Message?,
                          _ isForAugmentation: Bool) {
        let (errorNode, name) = (reference.errorNode, reference.name)
        let isUntyped = resolved.map { $0.isResolved && !resolutionExtensionIsTSOrJson($0.fileExtension) } ?? false
        if let resolved, isUntyped && problem == nil || problem == .could_not_find_a_declaration_file_for_module_0_1_implicitly_has_an_any_type {
            if isForAugmentation {
                error(errorNode, .invalid_module_name_in_augmentation_Module_0_resolves_to_an_untyped_module_at_1_which_cannot_be_augmented,
                      [.string(name), .string(resolved.fileName)])
            } else {
                errorOnImplicitAnyModule(isError: noImplicitAny && notFound != nil, reference, resolved)
            }
            return
        }
        guard let notFound else { return }
        if let resolved, resolved.isResolved, let output = program.references?.output(of: resolved.fileName.string) {
            error(errorNode, .output_file_0_has_not_been_built_from_source_file_1, [.string(Text(output)), .string(resolved.fileName)])
        } else if let problem, let resolved {
            error(errorNode, problem, [.string(name), .string(resolved.fileName)])
        } else if !compilerOptions.getResolveJsonModule(), name.hasExtension(FileExtension.json) {
            error(errorNode, .cannot_find_module_0_Consider_using_resolveJsonModule_to_import_module_with_json_extension, [.string(name)])
        } else if needsExtension(reference) {
            reportMissingExtension(reference)
        } else if let resolved, !resolved.alternateResult.isEmpty {
            let details = missingTypesExplanation(reference, resolved, packageName: name)
            addDiagnostic(newDiagnosticChainForNode(details, errorNode, notFound, [.string(name)]))
        } else {
            error(errorNode, notFound, [.string(name)])
        }
    }

    // MARK: Imports without an extension

    private func needsExtension(_ reference: ModuleReference) -> Bool {
        reference.mode == .esNext && (moduleResolutionKind == .node16 || moduleResolutionKind == .nodeNext)
            && reference.name.isRelativePath && !reference.name.trimmingSuffix(Text("/")).lastPathPart.contains(UInt8(ascii: "."))
    }

    private func reportMissingExtension(_ reference: ModuleReference) {
        let suggestion = reference.name.hasSuffix(Text("/")) ? .none
            : suggestedImportExtension(reference.file.fileName.directory.resolvingPath(reference.name))
        if suggestion.isEmpty {
            error(reference.errorNode, .relative_import_paths_need_explicit_file_extensions_in_ECMAScript_imports_when_moduleResolution_is_node16_or_nodenext_Consider_adding_an_extension_to_the_import_path)
        } else {
            error(reference.errorNode, .relative_import_paths_need_explicit_file_extensions_in_ECMAScript_imports_when_moduleResolution_is_node16_or_nodenext_Did_you_mean_0,
                  [.string(reference.name + suggestion)])
        }
    }

    /// The extension to import a file with, going by which files there are.
    private func suggestedImportExtension(_ path: Text) -> Text {
        let jsx = compilerOptions.jsx == .preserve ? FileExtension.jsx : FileExtension.js
        let choices = [
            (FileExtension.mts, FileExtension.mjs), (FileExtension.ts, FileExtension.js), (FileExtension.cts, FileExtension.cjs),
            (FileExtension.mjs, FileExtension.mjs), (FileExtension.js, FileExtension.js), (FileExtension.cjs, FileExtension.cjs),
            (FileExtension.tsx, jsx), (FileExtension.jsx, FileExtension.jsx), (FileExtension.json, FileExtension.json),
        ]
        return choices.first { program.fileExists(path + $0.0) }?.1 ?? .none
    }

    // MARK: Modules without types

    func errorOnImplicitAnyModule(isError: Bool, _ reference: ModuleReference, _ resolved: ResolvedModule) {
        if isSideEffectImport(reference.errorNode) { return }
        var details: Diagnostic?
        if !isExternalModuleNameRelative(reference.name), !resolved.packageName.isEmpty {
            details = missingTypesExplanation(reference, resolved, packageName: resolved.packageName)
        }
        let message = Message.could_not_find_a_declaration_file_for_module_0_1_implicitly_has_an_any_type
        addErrorOrSuggestion(isError, newDiagnosticChainForNode(details, reference.errorNode, message,
                                                                [.string(reference.name), .string(resolved.fileName)]))
    }

    /// Where the types of a package may be.
    private func missingTypesExplanation(_ reference: ModuleReference, _ resolved: ResolvedModule, packageName: Text) -> Diagnostic {
        let mangled = packageName.mangledScope
        let (message, arguments): (Message, [Text])
        if !resolved.alternateResult.isEmpty {
            let isTypesPackage = resolved.alternateResult.lowercased.contains(Text("/node_modules/@types/"))
            message = .there_are_types_at_0_but_this_result_could_not_be_resolved_when_respecting_package_json_exports_The_1_library_may_need_to_update_its_package_json_or_typings
            arguments = [resolved.alternateResult, isTypesPackage ? Text("@types/") + mangled : packageName]
        } else if typesPackageExists(packageName) {
            message = .if_the_0_package_actually_exposes_this_module_consider_sending_a_pull_request_to_amend_https_Colon_Slash_Slashgithub_com_SlashDefinitelyTyped_SlashDefinitelyTyped_Slashtree_Slashmaster_Slashtypes_Slash_1
            arguments = [packageName, mangled]
        } else if packageBundlesTypes(packageName) {
            message = .if_the_0_package_actually_exposes_this_module_try_adding_a_new_declaration_d_ts_file_containing_declare_module_1
            arguments = [packageName, reference.name]
        } else {
            message = .try_npm_i_save_dev_types_Slash_1_if_it_exists_or_add_a_new_declaration_d_ts_file_containing_declare_module_0
            arguments = [reference.name, mangled]
        }
        return newDiagnosticForNode(reference.errorNode, message, arguments.map(LiteralValue.string))
    }

    /// The packages that the program uses, and whether they come with types.
    func getPackagesMap() -> Map<Text, Bool> {
        if packagesMap.exists { return packagesMap }
        packagesMap = .make()
        for module in program.files.lazy.flatMap(\.modules.values) where !module.packageName.isEmpty {
            packagesMap[module.packageName] = packagesMap[module.packageName] || module.fileExtension == FileExtension.dts
        }
        return packagesMap
    }

    func typesPackageExists(_ name: Text) -> Bool { getPackagesMap().has(Text("@types/") + name.mangledScope) }
    func packageBundlesTypes(_ name: Text) -> Bool { getPackagesMap()[name] }
}

extension Text {
    /// The name of a scoped package as it is under `@types`: `@a/b` is `a__b` there.
    fileprivate var mangledScope: Text {
        guard hasPrefix(Text("@")) else { return self }
        let slash = index(of: UInt8(ascii: "/"))
        return slash < 0 ? self : slice(1, slash) + Text("__") + dropFirst(slash + 1)
    }
}
