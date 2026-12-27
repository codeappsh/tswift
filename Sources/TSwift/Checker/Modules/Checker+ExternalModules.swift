/// Finds the symbol of the module that an import refers to. Content mappers and project references,
/// which Microsoft's checker also looks at here, are not supported.
extension Checker {
    func resolveExternalModule(_ location: Node, _ name: Text, _ notFound: Message?, _ errorNode: Node,
                               _ isForAugmentation: Bool, _ importAttributes: Type) -> Symbol {
        let attributes = importAttributes.or(emptyObjectType)
        let typesPrefix = Text("@types/")
        if errorNode.exists, name.hasPrefix(typesPrefix) {
            error(errorNode, .cannot_import_type_declaration_files_Consider_importing_0_instead_of_1,
                  [.string(name.dropFirst(typesPrefix.count)), .string(name)])
        }
        let ambient = tryFindAmbientModule(name, true)
        if ambient.exists { return tryResolvePatternAmbientModule(ambient, name, attributes) }

        let reference = moduleReference(name, from: location, errorNode)
        let resolved = program.getResolvedModule(reference.file, name, reference.mode)
        let problem = errorNode.exists ? resolved.flatMap { resolutionProblem($0, in: reference.file) } : nil
        if let resolved, resolved.isResolved, problem == nil || problem == .module_0_was_resolved_to_1_but_jsx_is_not_set {
            let target = program.getSourceFileForResolvedModule(resolved)
            if target.exists { return symbol(of: target, resolved, reference, attributes, problem, notFound) }
        }
        let pattern = tryResolvePatternAmbientModule(.none, name, attributes)
        if pattern.exists || errorNode.isNone { return pattern }
        reportUnresolved(reference, resolved, problem, notFound, isForAugmentation)
        return .none
    }

    /// The symbol of a file that was found, after errors about how it was imported.
    private func symbol(of target: SourceFileNode, _ resolved: ResolvedModule, _ reference: ModuleReference, _ attributes: Type,
                        _ problem: Message?, _ notFound: Message?) -> Symbol {
        let errorNode = reference.errorNode
        if let problem { error(errorNode, problem, [.string(reference.name), .string(resolved.fileName)]) }
        if errorNode.exists { checkExtension(reference, resolved, target) }

        if target.symbol.exists {
            if errorNode.exists {
                if resolved.isExternalLibrary, !resolutionExtensionIsTSOrJson(resolved.fileExtension) {
                    errorOnImplicitAnyModule(isError: false, reference, resolved)
                }
                if moduleKind == .node16 || moduleKind == .node18 { checkSynchronousImport(reference, target) }
            }
            return tryResolvePatternAmbientModule(getMergedSymbol(target.symbol), reference.name, attributes)
        }
        if !isEmptyObjectType(attributes) {
            let pattern = tryResolvePatternAmbientModule(.none, reference.name, attributes)
            if pattern.exists { return pattern }
        }
        if errorNode.exists, notFound != nil, !isSideEffectImport(errorNode) {
            error(errorNode, .file_0_is_not_a_module, [.string(resolved.fileName)])
        }
        return .none
    }
}

/// A module name where it is used.
struct ModuleReference {
    let name: Text
    let location: Node
    /// Where to report errors. Nothing to report none.
    let errorNode: Node
    let file: SourceFileNode
    /// Whether the name is looked up as `import` or as `require` does it.
    let mode: ModuleKind
}

extension Checker {
    private func moduleReference(_ name: Text, from location: Node, _ errorNode: Node) -> ModuleReference {
        let file = location.sourceFile
        let specifier = moduleSpecifier(around: location)
        let mode = specifier.isStringLiteralLike
            ? program.getModeForUsageLocation(file, specifier) : program.getDefaultResolutionModeForFile(file)
        return ModuleReference(name: name, location: location, errorNode: errorNode, file: file, mode: mode)
    }

    /// The text that names the module, given any part of what imports it.
    private func moduleSpecifier(around location: Node) -> Node {
        if location.isStringLiteralLike { return location }
        if location.parent.exists, location.parent.kind == .moduleDeclaration, location.parent.name == location { return location }
        if location.kind == .moduleDeclaration { return location.name }
        if isLiteralImportTypeNode(location) { return location.asImportTypeNode.argument.asLiteralTypeNode.literal }
        let required = requiredModule(location)
        if required.exists { return required }

        let call = findAncestor(location) { $0.isImportCall }
        if call.exists { return call.arguments[0] }
        let declaration = findAncestor(location, isImportDeclarationOrJSImportDeclaration)
        if declaration.exists { return declaration.moduleSpecifier }
        let export = findAncestorKind(location, .exportDeclaration)
        if export.exists { return export.moduleSpecifier }
        let equals = findAncestorKind(location, .importEqualsDeclaration)
        guard equals.exists else { return .none }
        let reference = equals.asImportEqualsDeclaration.moduleReference
        return reference.kind == .externalModuleReference ? reference.expression : .none
    }

    /// The module of `const a = require("a")` and `const b = require("a").b`.
    private func requiredModule(_ node: Node) -> Node {
        if isVariableDeclarationInitializedWithRequireHelper(node, false) { return node.initializer.arguments[0] }
        guard isVariableDeclarationInitializedWithRequireHelper(node, true) else { return .none }
        let call = getLeftmostAccessExpression(node.initializer)
        return isRequireCall(call, true) ? call.arguments[0] : .none
    }

    /// Why a file that was found cannot be used with these options.
    private func resolutionProblem(_ module: ResolvedModule, in file: SourceFileNode) -> Message? {
        let options = compilerOptions!
        let needsJsx: Message? = options.jsx == .none ? .module_0_was_resolved_to_1_but_jsx_is_not_set : nil
        let needsJs: Message? = options.getAllowJS() || !options.getStrictOptionValue(options.noImplicitAny)
            ? nil : .could_not_find_a_declaration_file_for_module_0_1_implicitly_has_an_any_type
        switch module.fileExtension {
        case _ where !module.isResolved: return nil
        case FileExtension.tsx: return needsJsx
        case FileExtension.jsx: return needsJsx ?? needsJs
        case FileExtension.js, FileExtension.mjs, FileExtension.cjs: return needsJs
        case FileExtension.json:
            return options.getResolveJsonModule() ? nil : .module_0_was_resolved_to_1_but_resolveJsonModule_is_not_used
        case _ where FileExtension.isTypeScript(module.fileExtension): return nil
        default:
            let isAllowed = file.isDeclarationFile || options.allowArbitraryExtensions.isTrue
            return isAllowed ? nil : .module_0_was_resolved_to_1_but_allowArbitraryExtensions_is_not_set
        }
    }
}
