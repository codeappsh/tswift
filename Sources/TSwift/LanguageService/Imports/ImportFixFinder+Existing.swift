/// An import that the file has already.
struct ExistingImport {
    /// An import declaration, `import a = require()`, a JSDoc import or a variable that gets a `require()`.
    let node: Node
    let path: String
    /// Its place among the imports of the file.
    let index: Int
}

/// Uses what the file imports already.
extension ImportFixFinder {
    func findExistingImports() -> [ModuleExport.Module: [ExistingImport]] {
        var found: [ModuleExport.Module: [ExistingImport]] = [:]
        for (index, specifier) in file.source.imports.enumerated() {
            guard let node = specifier.importAround else { continue }
            let module = node.kind == .variableDeclaration
                ? checker.resolveExternalModuleName(specifier, specifier, true, .none) : checker.getSymbolAtLocation(specifier, true)
            guard let id = ExportReader.module(of: module) else { continue }
            found[id, default: []].append(ExistingImport(node: node, path: specifier.text.string, index: index))
        }
        return found
    }

    /// `import * as module` lets the name be used as `module.name`.
    func existingNamespace(for export: ModuleExport) -> ImportFix? {
        guard let existing = existingImports[export.id.module], form(for: export) == .named else { return nil }
        for existing in existing where !existing.path.isEmpty {
            guard let namespace = existing.node.importedNamespace else { continue }
            return ImportFix(kind: .useNamespace, name: export.name, path: existing.path, form: .namespace, importIndex: existing.index,
                             namespace: namespace)
        }
        return nil
    }

    /// An import of the same module that the name can be added to.
    func existingImport(for export: ModuleExport, _ allowsType: Bool) -> ImportFix? {
        guard let existing = existingImports[export.id.module] else { return nil }
        if source.scriptKind.isJavaScript, !export.hasValue, existing.contains(where: { $0.node.kind != .jsDocImportTag }) { return nil }
        let form = form(for: export)
        guard form == .named || form == .default else { return nil }
        let typeUse = typeUse(export, allowsType)
        let fitting = existing.filter { $0.node.canTake(form, typeUse) }
        // Types go where types are and values where values are, if there is a choice.
        let best = fitting.first { ($0.node.importClauseIfAny.map(\.isTypeOnly) ?? false) == (typeUse != .notAllowed) } ?? fitting.first
        return best.map {
            ImportFix(kind: .addToExisting, name: export.name, path: $0.path, form: form, typeUse: typeUse, importIndex: $0.index)
        }
    }
}

extension Node {
    /// The import that a module's name belongs to. Nothing for `import()` and exports.
    var importAround: Node? {
        let node = parent
        switch node.kind {
        case .importDeclaration, .jsDocImportTag: return node
        case .externalModuleReference: return node.parent.kind == .importEqualsDeclaration ? node.parent : nil
        case .callExpression: return isVariableDeclarationInitializedToRequire(node.parent) ? node.parent : nil
        default: return nil
        }
    }

    fileprivate var importClauseIfAny: Node? {
        guard kind == .importDeclaration || kind == .jsDocImportTag, importClause.exists else { return nil }
        return importClause
    }

    /// The name that the whole module has in the file.
    fileprivate var importedNamespace: String? {
        switch kind {
        case .variableDeclaration: return name.kind == .identifier ? name.text.string : nil
        case .importEqualsDeclaration: return name.text.string
        default:
            guard let bindings = importClauseIfAny?.asImportClause.namedBindings, bindings.exists, bindings.kind == .namespaceImport else { return nil }
            return bindings.name.text.string
        }
    }

    /// Whether one more name fits into an import.
    func canTake(_ form: ImportFix.Form, _ typeUse: ImportFix.TypeUse) -> Bool {
        if kind == .variableDeclaration { return name.kind == .objectBindingPattern }
        guard let clause = importClauseIfAny?.asImportClause, clause.phaseModifier != .sourceKeyword else { return false }
        let bindings = clause.namedBindings
        // A type-only import can have a default or names, but not both.
        if clause.node.isTypeOnly { return form == .named && bindings.exists && bindings.kind != .namespaceImport }
        if form == .default { return clause.node.name.isNone && (typeUse != .required || bindings.isNone) }
        return bindings.isNone || bindings.kind != .namespaceImport
    }
}
