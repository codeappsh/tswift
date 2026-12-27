/// Giving a declaration its symbol, and putting that where others can find it.
extension Binder {
    /// Whether the file is a module. A CommonJS file becomes one at its first `require` or `exports`.
    var isModule: Bool { file.externalModuleIndicator.exists || seenCommonJSIndicator }

    /// Declares in the nearest function, class, module or file.
    mutating func declareInContainer(_ node: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) {
        switch container.kind {
        case .moduleDeclaration: declareInModule(node, flags, excludes)
        case .sourceFile:
            if file.isExternalModule { declareInModule(node, flags, excludes) }
            else { declareLocal(node, in: container, flags, excludes) }
        case .classExpression, .classDeclaration:
            let owner = container.symbol
            let table = node.isStatic ? exports(of: owner) : members(of: owner)
            declare(node, in: table, parent: owner, flags, excludes)
        case .enumDeclaration: declareExport(node, flags, excludes)
        case .typeLiteral, .objectLiteralExpression, .interfaceDeclaration, .jsxAttributes:
            declare(node, in: members(of: container.symbol), parent: container.symbol, flags, excludes)
        default: declareLocal(node, in: container, flags, excludes)
        }
    }

    /// Declares in the nearest block.
    mutating func declareInBlock(_ node: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) {
        if blockContainer.kind == .moduleDeclaration || blockContainer.kind == .sourceFile && isModule {
            declareInModule(node, flags, excludes)
        } else {
            declareLocal(node, in: blockContainer, flags, excludes)
        }
    }

    private mutating func declareLocal(_ node: Node, in container: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) {
        declare(node, in: locals(of: container), parent: .none, flags, excludes)
    }

    @discardableResult
    mutating func declareExport(_ node: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) -> Symbol {
        declare(node, in: exports(of: container.symbol), parent: container.symbol, flags, excludes)
    }

    /// Exported members get two symbols. The local one is what the module's own code finds; it is
    /// marked `exportValue` and points at the exported one, which has the real flags. That makes
    /// locals and exports of the same name clash, and tells the emitter which names to qualify.
    private mutating func declareInModule(_ node: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) {
        let isExported = node.combinedModifierFlags.has(.export) || isJavaScript && isExportedByJSDoc(node)
        if flags.has(.alias) {
            if node.kind == .exportSpecifier || node.kind == .importEqualsDeclaration && isExported {
                declareExport(node, flags, excludes)
            } else {
                declareLocal(node, in: container, flags, excludes)
            }
            return
        }
        // Ambient modules inside modules are augmentations. The checker merges those itself.
        guard isExported || container.flags.has(.exportContext), !node.isAmbientModule else {
            declareLocal(node, in: container, flags, excludes)
            return
        }
        // An unnamed default export has no local side.
        if node.hasModifier(.default), declarationName(node) == SymbolName.missing {
            declareExport(node, flags, excludes)
            return
        }
        let local = declare(node, in: locals(of: container), parent: .none, flags.has(.value) ? .exportValue : .none, excludes)
        local.exportSymbol = declareExport(node, flags, excludes)
        node.localSymbol = local
    }

    private func isExportedByJSDoc(_ node: Node) -> Bool {
        guard node.parent.kind == .sourceFile, file.isExternalModule || file.commonJSModuleIndicator.exists else { return false }
        return node.kind == .jsTypeAliasDeclaration || node.kind == .moduleDeclaration && node.flags.has(.reparsed)
    }

    /// A symbol that nothing can look up by name.
    mutating func declareAnonymous(_ node: Node, _ flags: SymbolFlags, _ name: Text) {
        let symbol = makeSymbol(flags, name)
        if flags.has(.enumMember | .classMember) { symbol.parent = container.symbol }
        addDeclaration(node, to: symbol, flags)
    }

    enum Replacement { case never, byMethod }

    /// Declares a node in a table. Merges with a symbol of the same name if `excludes` allows it,
    /// and reports a duplicate if not.
    ///
    /// Properties set in a JavaScript constructor are replaceable by methods: they lose to any other
    /// member, so that `this.a = this.a.bind(this)` keeps the method `a`.
    @discardableResult
    mutating func declare(_ node: Node, in table: SymbolTable, parent: Symbol, _ includes: SymbolFlags, _ excludes: SymbolFlags,
                          replaceable: Replacement = .never, name givenName: Text = .none) -> Symbol {
        let isDefault = node.hasModifier(.default) || node.kind == .exportSpecifier && node.asExportSpecifier.name.text == SymbolName.default
        let name = !givenName.isEmpty ? givenName : isDefault && parent.exists ? SymbolName.default : declarationName(node)
        var symbol = name == SymbolName.missing ? .none : table[name]
        if symbol.isNone {
            symbol = makeSymbol(replaceable == .byMethod ? .replaceableByMethod : .none, name)
            if name != SymbolName.missing { table.add(name, symbol, in: &arena) }
        } else if replaceable == .byMethod, !symbol.flags.has(.replaceableByMethod) {
            return symbol
        } else if symbol.flags.has(excludes) {
            symbol = resolveConflict(node, symbol, name, in: table, includes, isDefault: isDefault)
        }
        addDeclaration(node, to: symbol, includes)
        if symbol.parent.isNone { symbol.parent = parent }
        return symbol
    }

    private mutating func resolveConflict(_ node: Node, _ symbol: Symbol, _ name: Text, in table: SymbolTable,
                                          _ includes: SymbolFlags, isDefault: Bool) -> Symbol {
        if symbol.flags.has(.replaceableByMethod) {
            let winner = makeSymbol(.none, name)
            table.set(name, winner, in: &arena)
            return winner
        }
        // Assignments merge with variables, whatever else those are.
        if includes.has(.variable) && symbol.flags.has(.assignment) || includes.has(.assignment) && symbol.flags.has(.variable) {
            return symbol
        }
        reportDuplicate(node, symbol, includes, isDefault: isDefault)
        // A getter, then a property, then a setter are all duplicates, not a pair of accessors.
        if symbol.flags.has(.accessor), symbol.flags & .accessor != includes & .accessor { symbol.flags |= .accessor }
        return makeSymbol(.none, name)
    }

    mutating func addDeclaration(_ node: Node, to symbol: Symbol, _ flags: SymbolFlags) {
        var all = symbol.flags | flags
        node.symbol = symbol
        var declarations = symbol.declarations
        if !declarations.contains(node) {
            declarations.append(node, in: &arena)
            symbol.declarations = declarations
        }
        // A module of const enums that merges with a function or class is a real module after all.
        if all.has(.constEnumOnlyModule), all.has(.function | .class | .regularEnum) {
            all &= ~SymbolFlags.constEnumOnlyModule
            fullModules.insert(symbol)
        }
        symbol.flags = all
        if flags.has(.value) { symbol.setValueDeclaration(node) }
    }
}

extension Symbol {
    /// Real declarations win over assignments, and anything wins over a namespace.
    func setValueDeclaration(_ node: Node) {
        let current = valueDeclaration
        if current.isNone || current.isAssignmentDeclaration && !node.isAssignmentDeclaration
            || current.kind != node.kind && (current.kind == .moduleDeclaration || current.kind == .identifier) {
            valueDeclaration = node
        }
    }
}

extension Node {
    fileprivate var isAssignmentDeclaration: Bool {
        kind == .binaryExpression || isAccessExpression || kind == .identifier || kind == .callExpression
    }
}
