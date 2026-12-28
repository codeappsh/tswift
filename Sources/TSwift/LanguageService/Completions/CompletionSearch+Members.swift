/// Names after a dot.
extension CompletionSearch {
    func collectMembers() {
        group = .propertyAccess
        let isImportType = isLiteralImportTypeNode(owner)
        let isType = isImportType && !owner.asImportTypeNode.isTypeOf || isPartOfTypeNode(owner.parent) || isTypeArgument(contextToken)
        if isEntityName(owner) || isImportType || owner.kind == .propertyAccessExpression {
            if owner.parent.kind == .moduleDeclaration { allowsNewNames = true }
            let symbol = checker.getSymbolAtLocation(owner, true)
            let target = symbol.exists ? skipAlias(symbol, checker) : .none
            if target.exists, target.flags.has(.module | .enum) {
                addExports(of: target, isType: isType, isImportType: isImportType)
                return
            }
        }
        guard !isType || isInTypeQuery(owner) else { return }
        // Asking for the type of something in a `return` first could go around in circles where `this` has a type.
        _ = checker.tryGetThisTypeAtEx(owner, false, .none)
        let type = checker.getNonOptionalType(checker.getTypeAtLocation(owner))
        if isType {
            addProperties(of: checker.getNonNullableType(type), canAwait: false, needsQuestionDot: false)
        } else {
            addValueProperties(of: type)
        }
    }

    /// Members of a value, which may be missing.
    private func addValueProperties(of type: Type) {
        let isNullable = checker.isNullableType(type)
        addProperties(of: isNullable ? checker.getNonNullableType(type) : type, canAwait: owner.flags.has(.awaitContext),
                      needsQuestionDot: isNullable && isAfterDot)
    }

    /// Names that a module, namespace or enum exports.
    private func addExports(of symbol: Symbol, isType: Bool, isImportType: Bool) {
        let isNamespaceName = owner.parent.kind == .moduleDeclaration
        let isAlias = owner.isRightOfInternalImport
        let place = isImportType ? owner : owner.parent
        for export in symbolsToArray(checker.getExportsOfModule(symbol)) {
            let fits: Bool = if isNamespaceName {
                // At `namespace N.M`, that same declaration is no reason to suggest `M`.
                export.flags.has(.namespace) && export.declarationList.some { $0.parent != owner.parent }
            } else if isAlias {
                self.isType(export) || checker.isValidPropertyAccess(place, export.name)
            } else {
                isType ? self.isType(export) : checker.isValidPropertyAccess(place, export.name)
            }
            if fits { add(export) }
        }
        // A class or function can be a namespace as well.
        let isValueToo = symbol.declarationList.some {
            $0.kind != .sourceFile && $0.kind != .moduleDeclaration && $0.kind != .enumDeclaration
        }
        if !isType, isValueToo { addValueProperties(of: checker.getNonOptionalType(checker.getTypeOfSymbolAtLocation(symbol, owner))) }
    }

    private func addProperties(of type: Type, canAwait: Bool, needsQuestionDot: Bool) {
        if checker.getStringIndexType(type).exists { allowsNewNames = true }
        if isAfterQuestionDot, !checker.getCallSignatures(type).isEmpty { allowsNewNames = true }
        let place = owner.kind == .importType ? owner : owner.parent
        let properties = isChecked ? checker.getApparentProperties(type) : allProperties(of: type)
        var seen: Set<Symbol> = []
        for property in properties where checker.isValidPropertyAccessForCompletions(place, type, property) {
            isChecked ? addProperty(property, needsQuestionDot ? .nullable : [], &seen) : add(property)
        }
        guard canAwait else { return }
        let promised = checker.getPromisedTypeOfPromise(type)
        if promised.isNone { return }
        for property in checker.getApparentProperties(promised)
        where checker.isValidPropertyAccessForCompletions(place, promised, property) {
            addProperty(property, needsQuestionDot ? [.promise, .nullable] : .promise, &seen)
        }
    }

    private func addProperty(_ property: Symbol, _ origin: NameCandidate.Origin, _ seen: inout Set<Symbol>) {
        let computed = property.declarationList.firstNonNil { (declaration: Node) -> Node in
            let name = getNameOfDeclaration(declaration)
            return name.exists && name.kind == .computedPropertyName ? name : .none
        }
        if computed.exists {
            // For `[Symbol.iterator]`, the suggestion is `Symbol`.
            let first = computed.expression.leftmostName
            let symbol = first.exists ? checker.getSymbolAtLocation(first, true) : .none
            let visible = symbol.exists ? firstVisible(symbol, from: contextToken) : .none
            if visible.exists {
                guard seen.insert(visible).inserted else { return }
                let isExported = visible.parent.exists && isExternalModuleSymbol(visible.parent)
                    && checker.tryGetMemberInModuleExportsAndProperties(visible.name, visible.parent) == visible
                return add(visible, .global, isExported ? [] : origin.intersection(.nullable).union(.bracketed))
            }
        }
        var origin = origin
        if origin.contains(.promise), !seen.insert(property).inserted { origin.remove(.promise) }
        add(property, property.isStaticMember ? .local : .normal, origin)
    }

    /// The symbol itself if it can be used from a place, or else what it can be reached through.
    func firstVisible(_ symbol: Symbol, from place: Node) -> Symbol {
        let chain = checker.getAccessibleSymbolChain(symbol, place, .all, false)
        if !chain.isEmpty { return chain[0] }
        guard symbol.parent.exists else { return .none }
        let isInModule = symbol.parent.declarationList.some { $0.kind == .sourceFile }
        return isInModule ? symbol : firstVisible(symbol.parent, from: place)
    }

    /// All properties that any of the types in a union has.
    func allProperties(of type: Type) -> Slice<Symbol> {
        type.isUnion ? checker.getAllPossiblePropertiesOfTypes(type.types) : checker.getApparentProperties(type)
    }

    // MARK: Types

    /// Whether a symbol is a type, or a module with types in it.
    func isType(_ symbol: Symbol) -> Bool {
        var seen: Set<Symbol> = []
        return isType(symbol, &seen)
    }

    private func isType(_ symbol: Symbol, _ seen: inout Set<Symbol>) -> Bool {
        // A name can be both an import and something of the file, so both sides of it count.
        let target = skipAlias(symbol.exportSymbol.exists ? symbol.exportSymbol : symbol, checker)
        return isTypeItself(symbol, &seen) || isTypeItself(target, &seen)
    }

    private func isTypeItself(_ symbol: Symbol, _ seen: inout Set<Symbol>) -> Bool {
        if symbol.flags.has(.type) || checker.isUnknownSymbol(symbol) { return true }
        guard symbol.flags.has(.module), seen.insert(symbol).inserted else { return false }
        for export in symbolsToArray(checker.getExportsOfModule(symbol)) where isType(export, &seen) { return true }
        return false
    }
}

extension Symbol {
    var isStaticMember: Bool {
        valueDeclaration.exists && valueDeclaration.modifierFlags.has(.static) && valueDeclaration.parent.isClassLike
    }
}

extension Node {
    /// `a` in `a.b.c`.
    fileprivate var leftmostName: Node {
        var node = self
        while node.kind == .propertyAccessExpression { node = node.expression }
        return node.kind == .identifier ? node : .none
    }

    /// Whether this is what `import x = ` stands for.
    var isRightOfInternalImport: Bool {
        guard parent.exists else { return false }
        var node = self
        while node.parent.kind == .qualifiedName { node = node.parent }
        return isInternalModuleImportEqualsDeclaration(node.parent) && node.parent.asImportEqualsDeclaration.moduleReference == node
    }
}
