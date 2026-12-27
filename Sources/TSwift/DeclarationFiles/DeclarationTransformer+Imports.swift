extension DeclarationTransformer {
    func transformImportEqualsDeclaration(_ decl: ImportEqualsDeclaration) -> Node {
        if !resolver.isDeclarationVisible(decl.node) {
            return .none
        }
        if decl.moduleReference.kind == .externalModuleReference {
            // Rewrite external module names if necessary
            let specifier = getExternalModuleImportEqualsDeclarationExpression(decl.node)
            return context.update(decl) { $0.moduleReference = context.update(decl.moduleReference.asExternalModuleReference) { $0.expression = rewriteModuleSpecifier(decl.node, specifier) } }
        } else {
            let oldDiag = state.diagnosticContext
            state.diagnosticContext = .declaration(decl.node)
            checkEntityNameVisibility(decl.moduleReference, enclosingDeclaration)
            state.diagnosticContext = oldDiag
            return decl.node
        }
    }

    func transformImportDeclaration(_ decl: ImportDeclaration) -> Node {
        if decl.importClause.isNone {
            // import "mod" - possibly needed for side effects? (global interface patches, module augmentations, etc)
            return context.update(decl) { $0.moduleSpecifier = rewriteModuleSpecifier(decl.node, decl.moduleSpecifier) }
        }
        var phaseModifier = decl.importClause.asImportClause.phaseModifier
        if phaseModifier == .deferKeyword {
            phaseModifier = .unknown
        }
        // The `importClause` visibility corresponds to the default's visibility.
        var visibleDefaultBinding: Node = .none
        if decl.importClause.exists && decl.importClause.name.exists && resolver.isDeclarationVisible(decl.importClause) {
            visibleDefaultBinding = decl.importClause.name
        }
        if decl.importClause.asImportClause.namedBindings.isNone {
            // No named bindings (either namespace or list), meaning the import is just default or should be elided
            if visibleDefaultBinding.isNone {
                return .none
            }
            return context.update(decl) { $0.importClause = context.update(decl.importClause.asImportClause) { $0.phaseModifier = phaseModifier; $0.name = visibleDefaultBinding; $0.namedBindings = .none }; $0.moduleSpecifier = rewriteModuleSpecifier(decl.node, decl.moduleSpecifier) }
        }
        if decl.importClause.asImportClause.namedBindings.kind == .namespaceImport {
            // Namespace import (optionally with visible default)
            var namedBindings: Node = .none
            if resolver.isDeclarationVisible(decl.importClause.asImportClause.namedBindings) {
                namedBindings = decl.importClause.asImportClause.namedBindings
            }
            if visibleDefaultBinding.isNone && namedBindings.isNone {
                return .none
            }
            return context.update(decl) { $0.importClause = context.update(decl.importClause.asImportClause) { $0.phaseModifier = phaseModifier; $0.name = visibleDefaultBinding; $0.namedBindings = namedBindings }; $0.moduleSpecifier = rewriteModuleSpecifier(decl.node, decl.moduleSpecifier) }
        }
        // Named imports (optionally with visible default)
        let bindingList = decl.importClause.asImportClause.namedBindings.elements.nodes.filtered({ b in resolver.isDeclarationVisible(b) })
        if !bindingList.isEmpty || visibleDefaultBinding.exists {
            var namedImports: Node = .none
            if !bindingList.isEmpty {
                namedImports = context.update(decl.importClause.asImportClause.namedBindings.asNamedImports) { $0.elements = f.makeNodeList(bindingList) }
            }
            return context.update(decl) { $0.importClause = context.update(decl.importClause.asImportClause) { $0.phaseModifier = phaseModifier; $0.name = visibleDefaultBinding; $0.namedBindings = namedImports }; $0.moduleSpecifier = rewriteModuleSpecifier(decl.node, decl.moduleSpecifier) }
        }
        // Augmentation of export depends on import
        if resolver.isImportRequiredByAugmentation(decl) {
            if state.isolatedDeclarations {
                state.report(decl.node, .declaration_emit_for_this_file_requires_preserving_this_import_for_augmentations_This_is_not_supported_with_isolatedDeclarations)
            }
            return context.update(decl) { $0.importClause = .none; $0.moduleSpecifier = rewriteModuleSpecifier(decl.node, decl.moduleSpecifier) }
        }
        // Nothing visible
        return .none
    }

    func rewriteModuleSpecifier(_ parent: Node, _ input: Node) -> Node {
        if input.isNone {
            return .none
        }
        resultHasExternalModuleIndicator = resultHasExternalModuleIndicator || (parent.kind != .moduleDeclaration && parent.kind != .importType)
        guard input.kind == .stringLiteral, compilerOptions.rewriteRelativeImportExtensions.isTrue,
              let rewritten = specifierOfOutput(input.text) else { return input }
        let result = f.makeStringLiteral(text: rewritten, tokenFlags: input.asStringLiteral.tokenFlags)
        context.setOriginal(result, input)
        context.takeComments(result, from: input)
        return result
    }

    /// For a relative path to a TypeScript file: the path of the JavaScript file it becomes.
    private func specifierOfOutput(_ specifier: Text) -> Text? {
        let path = specifier.string
        guard path.hasPrefix("./") || path.hasPrefix("../"), ![".d.ts", ".d.mts", ".d.cts"].contains(where: path.hasSuffix) else { return nil }
        let outputs = [(".tsx", compilerOptions.jsx == .preserve ? ".jsx" : ".js"), (".mts", ".mjs"), (".cts", ".cjs"), (".ts", ".js")]
        guard let (old, new) = outputs.first(where: { path.hasSuffix($0.0) }) else { return nil }
        return Text(String(path.dropLast(old.count)) + new)
    }
}
