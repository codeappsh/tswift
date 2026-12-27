/// Errors about files that were found, but that this import cannot use as it is.
extension Checker {
    func checkExtension(_ reference: ModuleReference, _ resolved: ResolvedModule, _ target: SourceFileNode) {
        let (name, location) = (reference.name, reference.location)
        if resolved.usesTSExtension, name.isDeclarationFile {
            guard findAncestor(location, isEmittableImport).exists else { return }
            error(reference.errorNode, .a_declaration_file_cannot_be_imported_without_import_type_Did_you_mean_to_import_an_implementation_file_0_instead,
                  [.string(suggestedImportSource(reference))])
        } else if resolved.usesTSExtension, !compilerOptions.allowImportingTsExtensionsFrom(reference.file.fileName) {
            guard findAncestor(location, isEmittableImport).exists else { return }
            error(reference.errorNode, .an_import_path_can_only_end_with_a_0_extension_when_allowImportingTsExtensions_is_enabled,
                  [.string(typeScriptExtension(in: name))])
        } else if compilerOptions.rewriteRelativeImportExtensions.isTrue, !location.flags.has(.ambient), !name.isDeclarationFile,
                  !isLiteralImportTypeNode(location), findAncestor(location, isTypeOnlyImportOrExportDeclaration).isNone {
            checkRewrittenExtension(reference, resolved, target)
        }
    }

    /// A pattern in `package.json` can put the extension somewhere else than at the end.
    private func typeScriptExtension(in name: Text) -> Text {
        name.typeScriptExtension.or(FileExtension.typeScript.first { name.contains($0) } ?? .none)
    }

    /// With `rewriteRelativeImportExtensions`, `./a.ts` becomes `./a.js` in the output. That must then exist.
    private func checkRewrittenExtension(_ reference: ModuleReference, _ resolved: ResolvedModule, _ target: SourceFileNode) {
        let name = reference.name
        let isRewritten = name.isRelativePath && name.hasExtension(among: FileExtension.typeScript) && !name.isDeclarationFile
        if !resolved.usesTSExtension, isRewritten {
            error(reference.errorNode, .this_relative_import_path_is_unsafe_to_rewrite_because_it_looks_like_a_file_name_but_actually_resolves_to_0,
                  [.string(resolved.fileName.relative(toDirectory: reference.file.fileName.directory))])
        } else if resolved.usesTSExtension, !isRewritten, !target.isDeclarationFile, !resolved.isExternalLibrary {
            error(reference.errorNode, .this_import_uses_a_0_extension_to_resolve_to_an_input_TypeScript_file_but_will_not_be_rewritten_during_emit_because_it_is_not_a_relative_path,
                  [.string(typeScriptExtension(in: name))])
        }
    }

    /// The name of a declaration file as that of what it declares.
    private func suggestedImportSource(_ reference: ModuleReference) -> Text {
        let fileExtension = reference.name.typeScriptExtension
        let base = reference.name.trimmingSuffix(fileExtension)
        guard moduleKind.isNonNodeESM || reference.mode == .esNext else { return base }
        let keepsTS = compilerOptions.getAllowImportingTsExtensions()
        switch fileExtension {
        case FileExtension.mts, FileExtension.dmts: return base + (keepsTS ? FileExtension.mts : FileExtension.mjs)
        case FileExtension.cts, FileExtension.dcts: return base + (keepsTS ? FileExtension.cts : FileExtension.cjs)
        default: return base + (keepsTS ? FileExtension.ts : FileExtension.js)
        }
    }

    // MARK: CommonJS files that import an ECMAScript module

    func checkSynchronousImport(_ reference: ModuleReference, _ target: SourceFileNode) {
        let (location, errorNode, name) = (reference.location, reference.errorNode, reference.name)
        let isImportEquals = findAncestorKind(location, .importEqualsDeclaration).exists
        let isRequire = program.getDefaultResolutionModeForFile(reference.file) == .commonJS && findAncestor(location) { $0.isImportCall }.isNone
        guard isRequire || isImportEquals, program.getDefaultResolutionModeForFile(target) == .esNext else { return }
        let host = findAncestor(location, \.canOverrideResolutionMode)
        if hasResolutionModeOverride(host) { return }
        if isImportEquals {
            error(errorNode, .module_0_cannot_be_imported_using_this_construct_The_specifier_only_resolves_to_an_ES_module_which_cannot_be_imported_with_require_Use_an_ECMAScript_import_instead,
                  [.string(name)])
            return
        }
        let isPlain = [FileExtension.ts, FileExtension.js, FileExtension.tsx, FileExtension.jsx].contains(reference.file.fileName.knownExtension)
        let details = isPlain ? formatExplanation(reference) : nil
        let message: Message
        if host.exists, host.kind == .importDeclaration, host.importClause.exists, host.importClause.isTypeOnly {
            message = .type_only_import_of_an_ECMAScript_module_from_a_CommonJS_module_must_have_a_resolution_mode_attribute
        } else if host.exists, host.kind == .importType {
            message = .type_import_of_an_ECMAScript_module_from_a_CommonJS_module_must_have_a_resolution_mode_attribute
        } else {
            message = .the_current_file_is_a_CommonJS_module_whose_imports_will_produce_require_calls_however_the_referenced_file_is_an_ECMAScript_module_and_cannot_be_imported_with_require_Consider_writing_a_dynamic_import_0_call_instead
        }
        addDiagnostic(newDiagnosticChainForNode(details, errorNode, message, [.string(name)]))
    }

    /// How to make a file an ECMAScript module.
    private func formatExplanation(_ reference: ModuleReference) -> Diagnostic {
        let fileExtension = reference.file.fileName.knownExtension
        let newExtension = fileExtension == FileExtension.ts ? FileExtension.mts : fileExtension == FileExtension.js ? FileExtension.mjs : .none
        let package = program.getSourceFileMetaData(reference.file)
        let lacksType = !package.packageJsonDirectory.isEmpty && package.packageJsonType.isEmpty
        let packagePath = lacksType ? package.packageJsonDirectory + Text("/package.json") : .none
        let message: Message = switch (newExtension.isEmpty, lacksType) {
        case (false, true): .to_convert_this_file_to_an_ECMAScript_module_change_its_file_extension_to_0_or_add_the_field_type_Colon_module_to_1
        case (true, true): .to_convert_this_file_to_an_ECMAScript_module_add_the_field_type_Colon_module_to_0
        case (false, false): .to_convert_this_file_to_an_ECMAScript_module_change_its_file_extension_to_0_or_create_a_local_package_json_file_with_type_Colon_module
        case (true, false): .to_convert_this_file_to_an_ECMAScript_module_create_a_local_package_json_file_with_type_Colon_module
        }
        let arguments = [newExtension, packagePath].filter { !$0.isEmpty }
        return newDiagnosticForNode(reference.errorNode, message, arguments.map(LiteralValue.string))
    }

    private func hasResolutionModeOverride(_ host: Node) -> Bool {
        guard host.exists else { return false }
        let attributes = switch host.kind {
        case .importType: host.asImportTypeNode.attributes
        case .exportDeclaration: host.asExportDeclaration.attributes
        default: host.asImportDeclaration.attributes
        }
        return attributes.exists && getResolutionModeOverride(attributes.asImportAttributes, false) != .none
    }
}

extension Node {
    fileprivate var canOverrideResolutionMode: Bool {
        kind == .importType || kind == .exportDeclaration || kind == .importDeclaration || kind == .jsImportDeclaration
    }
}

/// Whether an import is still there in the output.
func isEmittableImport(_ node: Node) -> Bool {
    switch node.kind {
    case .importDeclaration: node.importClause.exists && !node.importClause.isTypeOnly
    case .exportDeclaration, .importEqualsDeclaration: !node.isTypeOnly
    case .callExpression: node.isImportCall
    default: false
    }
}
