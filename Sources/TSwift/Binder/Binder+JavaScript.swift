/// Declarations made by assignment: `module.exports = a`, `this.a = b` and `f.a = b`.
extension Binder {
    mutating func bindAssignmentDeclaration(_ node: Node) {
        switch node.jsDeclarationKind {
        case .none: break
        case .moduleExports: bindModuleExports(node)
        case .exportsProperty: bindExportsProperty(node)
        case .property: deferAssignment(node)
        case .thisProperty: bindThisProperty(node)
        case .definePropertyValue, .definePropertyExports: break
        }
    }

    mutating func bindJavaScriptCall(_ node: Node) {
        switch node.jsDeclarationKind {
        case .definePropertyValue: deferAssignment(node)
        case .definePropertyExports: bindExportsProperty(node)
        default: break
        }
        if !seenCommonJSIndicator, node.isRequireCall { _ = noteCommonJS() }
    }

    // MARK: CommonJS

    /// Makes the file a module at its first sign of CommonJS, as the parser found there would be one.
    /// Returns false for files with imports or exports, where `module` and `exports` mean nothing.
    private mutating func noteCommonJS() -> Bool {
        guard file.commonJSModuleIndicator.exists else { return false }
        if !seenCommonJSIndicator {
            seenCommonJSIndicator = true
            if !file.isExternalModule { declareFileAsModule() }
        }
        return true
    }

    private mutating func bindModuleExports(_ node: Node) {
        guard noteCommonJS() else { return }
        let symbol = declareFileExport(node, node.asBinaryExpression.right.isAliasExpression ? .alias : .property, .none)
        symbol.setValueDeclaration(node)
    }

    private mutating func bindExportsProperty(_ node: Node) {
        guard noteCommonJS() else { return }
        let isAlias = node.kind == .binaryExpression && node.asBinaryExpression.right.isAliasExpression
        declareFileExport(node, isAlias ? .alias : .functionScopedVariable, .functionScopedVariableExcludes)
    }

    @discardableResult
    private mutating func declareFileExport(_ node: Node, _ flags: SymbolFlags, _ excludes: SymbolFlags) -> Symbol {
        let symbol = file.node.symbol
        return declare(node, in: exports(of: symbol), parent: symbol, flags, excludes)
    }

    /// After the walk, when it is known whether the file is a CommonJS module.
    mutating func finishJavaScriptFile() {
        for statement in file.statements where statement.kind == .jsTypeAliasDeclaration {
            declareInBlock(statement, .typeAlias, .typeAliasExcludes)
        }
        guard seenCommonJSIndicator else { return }
        if let module = declareCommonJSVariable(SymbolName.module) {
            let property = makeCommonJSSymbol(.moduleExports | .property, SymbolName.exports)
            property.parent = module
            members(of: module).add(property.name, property, in: &arena)
        }
        _ = declareCommonJSVariable(SymbolName.exports)
    }

    private mutating func declareCommonJSVariable(_ name: Text) -> Symbol? {
        let locals = locals(of: file.node)
        if locals[name].exists { return nil }
        let symbol = makeCommonJSSymbol(.functionScopedVariable | .moduleExports, name)
        locals.add(name, symbol, in: &arena)
        return symbol
    }

    private mutating func makeCommonJSSymbol(_ flags: SymbolFlags, _ name: Text) -> Symbol {
        let symbol = makeSymbol(flags, name)
        var declarations = symbol.declarations
        declarations.append(file.node, in: &arena)
        symbol.declarations = declarations
        symbol.valueDeclaration = file.node
        return symbol
    }

    // MARK: this.a = b

    private mutating func bindThisProperty(_ node: Node) {
        let left = node.asBinaryExpression.left
        if left.kind == .propertyAccessExpression, left.name.kind == .privateIdentifier { return }
        guard let (owner, table) = thisMembers() else { return }
        if node.hasDynamicName {
            declare(node, in: table, parent: owner, .property, .none, replaceable: .byMethod, name: SymbolName.computed)
            addLateAssignment(node, to: owner)
        } else {
            declare(node, in: table, parent: owner, .property | .assignment, .none, replaceable: .byMethod)
        }
    }

    /// The class `this` belongs to, and the table for its static or instance members.
    private mutating func thisMembers() -> (Symbol, SymbolTable)? {
        switch thisContainer.kind {
        case .constructor, .propertyDeclaration, .methodDeclaration, .getAccessor, .setAccessor, .classStaticBlockDeclaration:
            let owner = thisContainer.parent.symbol
            return (owner, thisContainer.isStatic ? exports(of: owner) : members(of: owner))
        default: return nil
        }
    }

    /// Properties whose names need the checker wait together under one name.
    private mutating func addLateAssignment(_ node: Node, to symbol: Symbol) {
        let exports = exports(of: symbol)
        var late = exports[SymbolName.assignment]
        if late.isNone {
            late = makeSymbol(.none, SymbolName.assignment)
            exports.add(late.name, late, in: &arena)
        }
        var declarations = late.declarations
        declarations.append(node, in: &arena)
        late.declarations = declarations
    }

    // MARK: f.a = b

    private mutating func deferAssignment(_ node: Node) {
        deferredAssignments.append(DeferredAssignment(node: node, container: container, blockContainer: blockContainer))
    }

    mutating func bindDeferredAssignments() {
        for assignment in deferredAssignments {
            container = assignment.container
            blockContainer = assignment.blockContainer
            bindDeferred(assignment.node)
        }
    }

    private mutating func bindDeferred(_ node: Node) {
        let target = node.kind == .binaryExpression ? node.asBinaryExpression.left.expression : node.asCallExpression.arguments[0]
        var found = lookUp(target, in: blockContainer)
        if found.isNone { found = lookUp(target, in: container) }
        let symbol = found.assignedFunction
        if symbol.isNone { return }
        if node.hasDynamicName {
            declareAnonymous(node, .property | .assignment, SymbolName.computed)
            addLateAssignment(node, to: symbol)
            return
        }
        // Real declarations of the same name leave no room for assignments.
        let exports = exports(of: symbol)
        let existing = exports[declarationName(node)]
        if existing.isNone || existing.flags.has(.assignment) {
            declare(node, in: exports, parent: symbol, .property | .assignment, .propertyExcludes)
        }
    }

    private mutating func lookUp(_ node: Node, in container: Node) -> Symbol {
        if node.kind == .identifier { return container.declared(node.asIdentifier.text) }
        if node.expression.kind == .thisKeyword {
            guard let (_, table) = thisMembers() else { return .none }
            let name = node.accessedName
            return name.exists ? table[name.text] : .none
        }
        let exports = lookUp(node.expression, in: container).assignedFunction.exports
        if exports.isNone { return .none }
        let name = node.accessedName
        return name.exists ? exports[name.text] : .none
    }
}

extension Node {
    /// What a name means directly in this container, seen from inside.
    fileprivate func declared(_ name: Text) -> Symbol {
        let local = locals[name]
        if local.exists { return local.exportSymbol.exists ? local.exportSymbol : local }
        return symbol.exports[name]
    }

    /// Whether properties assigned to a variable with this initial value count as declarations.
    fileprivate func acceptsProperties(as declaration: Node) -> Bool {
        if isFunctionExpressionOrArrow { return true }
        guard isInJavaScriptFile else { return false }
        return kind == .classExpression
            || kind == .objectLiteralExpression && asObjectLiteralExpression.properties.isEmpty && declaration.type.isNone
    }
}

extension Symbol {
    /// The function itself, or the one a constant holds, if properties can be added to it by assignment.
    /// In JavaScript also classes and empty objects.
    fileprivate var assignedFunction: Symbol {
        let declaration = valueDeclaration
        let isJavaScript = declaration.isInJavaScriptFile
        switch declaration.kind {
        case .functionDeclaration: return self
        case .classDeclaration: return isJavaScript ? self : .none
        case .variableDeclaration where isJavaScript || declaration.parent.flags.has(.const):
            let value = declaration.initializer
            return value.acceptsProperties(as: declaration) ? value.symbol : .none
        case .binaryExpression where isJavaScript:
            let value = declaration.asBinaryExpression.right
            return value.acceptsProperties(as: declaration) ? value.symbol : .none
        default: return .none
        }
    }
}
