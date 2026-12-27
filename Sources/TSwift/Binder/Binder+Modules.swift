/// Files, namespaces, and what they export.
extension Binder {
    mutating func bindSourceFileSymbol() {
        setExportContext(file.node)
        if isModule {
            declareFileAsModule()
        } else if file.scriptKind == .json {
            declareFileAsModule()
            // As if the file said `module.exports = {}`.
            let symbol = file.node.symbol
            declare(file.node, in: exports(of: symbol), parent: symbol, .property, .all)
            file.node.symbol = symbol
        }
    }

    mutating func declareFileAsModule() {
        let path = Array(file.options.fileName.utf8)
        let name = text([0x22] + path.dropLast(ParseOptions.extensionLength(path)) + [0x22])
        declareAnonymous(file.node, .valueModule, name)
    }

    /// In declarations without any `export { }`, everything is exported.
    private func setExportContext(_ node: Node) {
        let statements = node.kind == .sourceFile ? file.statements
            : node.asModuleDeclaration.body.kind == .moduleBlock ? node.asModuleDeclaration.body.statements : .none
        let isContext = node.flags.has(.ambient)
            && !statements.contains { $0.kind == .exportDeclaration || $0.kind == .exportAssignment }
        node.setFlag(.exportContext, isContext)
    }

    mutating func bindModule(_ node: Node) {
        setExportContext(node)
        if node.isAmbientModule { bindAmbientModule(node) } else { bindNamespace(node) }
    }

    private mutating func bindAmbientModule(_ node: Node) {
        if node.hasModifier(.export) {
            errorOnFirstToken(.x_export_modifier_cannot_be_applied_to_ambient_modules_and_module_augmentations_since_they_are_always_visible, node)
        }
        if isAugmentation(node) {
            declareModule(node, node.moduleInstanceState)
            return
        }
        declareInContainer(node, .valueModule, .valueModuleExcludes)
        let name = node.asModuleDeclaration.name
        guard name.kind == .stringLiteral else { return }
        switch name.text.wildcards {
        case 0:
            if node.asModuleDeclaration.attributes.exists {
                error(.an_ambient_module_declaration_with_import_attributes_must_use_a_pattern_name_with_an_Asterisk_character, name)
            }
        case 1: file.patternModules.append(PatternModule(pattern: name.text, symbol: node.symbol))
        default: errorOnFirstToken(.pattern_0_can_have_at_most_one_Asterisk_character, name, [name.text.string])
        }
    }

    /// An ambient module in a module, or in an ambient module of a script, adds to a module elsewhere.
    private func isAugmentation(_ node: Node) -> Bool {
        if node.parent.kind == .sourceFile { return file.isExternalModule }
        let outer = node.parent.parent
        return node.parent.kind == .moduleBlock && outer.isAmbientModule && outer.parent.kind == .sourceFile && !file.isExternalModule
    }

    private mutating func bindNamespace(_ node: Node) {
        let state = node.moduleInstanceState
        declareModule(node, state)
        if state == .nonInstantiated { return }
        let symbol = node.symbol
        // Merged with a function, class, enum or fuller namespace, it exists while running.
        if state == .constEnumOnly, !symbol.flags.has(.function | .class | .regularEnum), !fullModules.contains(symbol) {
            symbol.flags |= .constEnumOnlyModule
        } else {
            symbol.flags &= ~SymbolFlags.constEnumOnlyModule
            fullModules.insert(symbol)
        }
    }

    private mutating func declareModule(_ node: Node, _ state: ModuleInstanceState) {
        if state == .nonInstantiated {
            declareInContainer(node, .namespaceModule, .namespaceModuleExcludes)
        } else {
            declareInContainer(node, .valueModule, .valueModuleExcludes)
        }
    }

    /// `export as namespace React;`
    mutating func bindNamespaceExport(_ node: Node) {
        if node.modifiers.exists { error(.modifiers_cannot_appear_here, node) }
        if node.parent.kind != .sourceFile {
            error(.global_module_exports_may_only_appear_at_top_level, node)
        } else if !file.isExternalModule {
            error(.global_module_exports_may_only_appear_in_module_files, node)
        } else if !isDeclarationFile {
            error(.global_module_exports_may_only_appear_in_declaration_files, node)
        } else {
            if file.globalExports.isNone { file.globalExports = .make(in: &arena) }
            declare(node, in: file.globalExports, parent: file.node.symbol, .alias, .aliasExcludes)
        }
    }

    mutating func bindExportDeclaration(_ node: Node) {
        let clause = node.asExportDeclaration.exportClause
        if container.symbol.isNone {
            // Inside a block, which is an error reported elsewhere.
            declareAnonymous(node, .exportStar, declarationName(node))
        } else if clause.isNone {
            declareExport(node, .exportStar, .none)
        } else if clause.kind == .namespaceExport {
            declareExport(clause, .alias, .aliasExcludes)
        }
    }

    mutating func bindExportAssignment(_ node: Node) {
        if container.symbol.isNone {
            declareAnonymous(node, .value, declarationName(node))
            return
        }
        // After `export default x` there can be no other default, not even a type.
        let flags: SymbolFlags = node.asExportAssignment.expression.isAliasExpression ? .alias : .property
        let symbol = declareExport(node, flags, .all)
        if node.asExportAssignment.isExportEquals { symbol.setValueDeclaration(node) }
    }

    /// With `export =`, types exported next to it become reachable through the exported thing.
    mutating func promoteTypeExports(of module: Symbol) {
        let target = module.exports[SymbolName.exportEquals]
        if target.isNone { return }
        for (name, symbol) in module.exports where name != SymbolName.exportEquals && symbol.flags.has(.type | .namespace) {
            exports(of: target).set(name, symbol, in: &arena)
            target.flags |= .namespaceModule
        }
    }
}

/// `declare module "*.css"`.
struct PatternModule {
    let pattern: Text
    let symbol: Symbol
}

extension ParseOptions {
    /// The length of the extension at the end of a path, if it is one of TypeScript's own.
    static func extensionLength(_ path: [UInt8]) -> Int {
        let known = [".d.ts", ".d.mts", ".d.cts", ".mjs", ".mts", ".cjs", ".cts", ".ts", ".js", ".tsx", ".jsx", ".json"]
        return known.first { path.suffix($0.utf8.count).elementsEqual($0.utf8) }?.utf8.count ?? 0
    }
}
