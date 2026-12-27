extension DeclarationTransformer {
    func transformExpandoAssignment(_ node: BinaryExpression) {
        let left = node.left
        let symbol = node.node.symbol
        if symbol.isNone || !symbol.flags.has(.assignment) {
            return
        }
        let ns = getLeftmostAccessExpression(left)
        if ns.isNone || ns.kind != .identifier {
            return
        }
        let declaration = resolver.getReferencedValueDeclaration(ns)
        if declaration.isNone {
            return
        }
        if shouldStripInternal(declaration) {
            return
        }
        if declaration.kind == .variableDeclaration && declaration.type.exists {
            return
        }
        if declaration.kind == .functionDeclaration && declaration.functionLikeData.fullSignature.exists {
            return
        }
        if declaration.kind == .variableDeclaration && !declaration.initializer.isFunctionLike {
            return  // We're going to add a type, no need to dupe members with a namespace
        }
        let host = declaration.symbol
        if host.isNone {
            return
        }
        let name = f.makeIdentifier(text: ns.text)
        let property = tryGetPropertyName(left)
        if property.isEmpty || !isIdentifierText(property, .standard) {
            return
        }
        let hostId = getExpandoHostId(declaration)
        if isDeclaration(declaration) && isDeclarationAndNotVisible(context, resolver, declaration) {
            // The host isn't visible (yet) - printing the type of a visible declaration may still
            // late-mark it as visible (e.g. an exported variable whose type prints as `typeof host`),
            // so defer the assignment to be processed if and when that happens.
            deferredExpandoAssignments[hostId].append(node.node)
            return
        }
        if declaration.kind == .functionDeclaration && !shouldEmitFunctionProperties(declaration.asFunctionDeclaration) {
            return
        }
        transformExpandoHost(name, declaration)
        let exportName = f.makeIdentifier(text: property)
        var localName = tryGetNameOfAssignedExpression(node.node)
        if localName.isNone && !resolver.isNameResolvable(enclosingDeclaration, property) && !isNonContextualKeyword(exportName.text) {
            // use exportName as localName if there won't be any conflicts or keyword issues
            localName = exportName
        }
        if localName.isNone || isNonContextualKeyword(localName.text) {
            // fallback to a generated name if the localName doesn't exist or is a keyword
            localName = context.makeName(for: node.node)
        }
        let savedDiag = setupDiagnosticContext(node.node)
        defer { restoreDiagnosticContext(savedDiag) }
        let preexistingExpandoHasExport = expandoMembers[hostId].some({ $0.kind == .exportDeclaration })
        if node.right.kind == .identifier {
            if !preexistingExpandoHasExport {
                addExportModifierToExpandoMembers(hostId)
            }
            // alias-like, emit an `export {name}` or `export {name as alias}`
            let result = transformBinaryExpressionToExportDeclaration(node.node, exportName)
            expandoMembers[hostId].append(result)
            return
        }
        var varModifiers: NodeList = .none
        if preexistingExpandoHasExport {
            varModifiers = f.makeModifierList(createModifiersFromModifierFlags(.export, { f.makeModifier($0) }))
        }
        let synthesizedNamespace = f.makeModuleDeclaration(modifiers: .none, keyword: .namespaceKeyword, name: name, attributes: .none, body: f.makeModuleBlock(statements: f.makeNodeList(.empty)))
        synthesizedNamespace.parent = enclosingDeclaration
        synthesizedNamespace.symbol = host
        let locals = SymbolTable.make()
        locals.set(localName.text, symbol)
        synthesizedNamespace.asModuleDeclaration.locals = locals
        let oldEnclosing = enclosingDeclaration
        enclosingDeclaration = synthesizedNamespace
        defer {
            enclosingDeclaration = oldEnclosing
        }
        var statements = Slice<Node>.of(f.makeVariableStatement(modifiers: varModifiers, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(f.makeVariableDeclaration(name: localName, exclamationToken: .none, type: ensureType(node.node, false), initializer: .none))), flags: .none)))
        if localName.text != exportName.text {
            let namedExports = f.makeNamedExports(elements: f.makeNodeList(.of(f.makeExportSpecifier(isTypeOnly: false, propertyName: localName, name: exportName))))
            statements.append(f.makeExportDeclaration(modifiers: .none, isTypeOnly: false, exportClause: namedExports, moduleSpecifier: .none, attributes: .none))
            if !preexistingExpandoHasExport {
                // Done before adding statements to expando members to keep the initial variable statement, before we rename anything, private
                addExportModifierToExpandoMembers(hostId)
            }
        }
        expandoMembers[hostId].append(contentsOf: statements)
    }

    func addExportModifierToExpandoMembers(_ hostId: Int) {
        // Add an `export` modifier to all existing expando members so they remain exported after the `export {}` is added
        for decl in expandoMembers[hostId] {
            // only invoked when `tx.expandoMembers` does not *yet* contain an `export` declaration, so no need to skip one here to prevent `export export {}`
            let modifierFlags = ModifierFlags.export | decl.combinedModifierFlags
            decl.modifiers = f.makeModifierList(createModifiersFromModifierFlags(modifierFlags, { f.makeModifier($0) }))
        }
    }

    func getExpandoHostId(_ declaration: Node) -> Int {
        let root = declaration.kind == .variableDeclaration ? declaration.parent.parent : declaration
        let id = Int(context.mostOriginal(root).raw)
        return id
    }

    func transformExpandoHost(_ name: Node, _ declaration: Node) {
        let root = declaration.kind == .variableDeclaration ? declaration.parent.parent : declaration
        let id = getExpandoHostId(declaration)
        if case let (_, ok) = expandoHosts.lookup(id), ok {
            return
        }
        let saveNeedsDeclare = needsDeclare
        needsDeclare = true
        var modifierFlags = ensureModifierFlags(root)
        let defaultExport = modifierFlags.has(.export) && modifierFlags.has(.default)
        needsDeclare = saveNeedsDeclare
        if defaultExport {
            modifierFlags |= .ambient
            modifierFlags = modifierFlags ^ .default
            modifierFlags = modifierFlags ^ .export
        }
        let savedDiag = setupDiagnosticContext(declaration)
        defer { restoreDiagnosticContext(savedDiag) }
        let modifiers = f.makeModifierList(createModifiersFromModifierFlags(modifierFlags, { f.makeModifier($0) }))
        var replacement = Slice<Node>(zeros: 0)
        if declaration.kind == .functionDeclaration {
            let (typeParameters, parameters, asteriskToken) = extractExpandoHostParams(declaration)
            replacement.append(context.update(declaration.asFunctionDeclaration) { $0.modifiers = modifiers; $0.asteriskToken = asteriskToken; $0.typeParameters = ensureTypeParams(declaration, typeParameters); $0.parameters = updateParamList(declaration, parameters); $0.type = ensureType(declaration, false); $0.fullSignature = .none; $0.body = .none })
        } else if declaration.kind == .variableDeclaration && isFunctionExpressionOrArrowFunction(declaration.initializer) {
            let fn = declaration.initializer
            let (typeParameters, parameters, asteriskToken) = extractExpandoHostParams(fn)
            replacement.append(f.makeFunctionDeclaration(modifiers: modifiers, asteriskToken: asteriskToken, name: f.makeIdentifier(text: name.text), typeParameters: ensureTypeParams(fn, typeParameters), parameters: updateParamList(fn, parameters), type: ensureType(fn, false), fullSignature: .none, body: .none))
        } else {
            expandoHosts[id] = transformTopLevelDeclaration(declaration)
            return
        }
        tracker.reportExpandoFunctionErrors(declaration)
        if defaultExport {
            if declaration.parent.kind == .sourceFile {
                resultHasExternalModuleIndicator = true
            }
            resultHasScopeMarker = true
            replacement.append(f.makeExportAssignment(modifiers: .none, isExportEquals: false, type: .none, expression: name))
        }
        // store host result to be added to the output when it's actually visited
        expandoHosts[id] = f.makeSyntaxList(children: f.makeNodeList(replacement))
        if case let (_, ok) = lateStatementReplacementMap.lookup(id), ok {
            lateStatementReplacementMap[id] = createFullExpandoBlock(id)
        }
    }

    func createFullExpandoBlock(_ id: Int) -> Node {
        // Process any expando assignments on this host that were skipped because it wasn't
        // visible when they were collected - if it's still not visible, they simply get
        // re-deferred, and are dropped if the host is never late-marked visible.
        if case let (deferred, ok) = deferredExpandoAssignments.lookup(id), ok {
            deferredExpandoAssignments.remove(id)
            for assignment in deferred {
                transformExpandoAssignment(assignment.asBinaryExpression)
            }
        }
        let n = expandoHosts[id]
        if case let (addOns, ok) = expandoMembers.lookup(id), ok {
            var modifiers: NodeList = .none
            var name: Node = .none
            var host: Slice<Node> = .none
            if n.exists && n.kind == .syntaxList {
                // find the first named syntax list element and use its' name & modifiers
                for c in n.asSyntaxList.children {
                    if c.name.exists {
                        name = f.clone(c.name)
                        if c.modifiers.exists {
                            modifiers = c.modifiers
                        }
                        break
                    }
                }
                host = n.asSyntaxList.children.nodes
            } else if n.exists {
                name = f.clone(n.name)
                if n.modifiers.exists {
                    modifiers = n.modifiers
                }
                host = .of(n)
            }
            if name.exists {
                let moduleDecl = f.makeModuleDeclaration(modifiers: modifiers, keyword: .namespaceKeyword, name: name, attributes: .none, body: f.makeModuleBlock(statements: f.makeNodeList(addOns)))
                let members = host.appending(moduleDecl)
                return f.makeSyntaxList(children: f.makeNodeList(members))
            }
        }
        return n
    }

    func tryGetPropertyName(_ node: Node) -> Text {
        if node.kind == .elementAccessExpression {
            return resolver.getElementAccessExpressionName(node.asElementAccessExpression)
        }
        if node.kind == .propertyAccessExpression {
            return node.name.text
        }
        return Text.none
    }
}

func extractExpandoHostParams(_ node: Node) -> (NodeList, NodeList, Node) {
    switch node.kind {
    case .functionExpression:
        let fn = node.asFunctionExpression
        return (fn.typeParameters, fn.parameters, fn.asteriskToken)
    case .arrowFunction:
        let fn = node.asArrowFunction
        return (fn.typeParameters, fn.parameters, .none)
    default:
        let fn = node.asFunctionDeclaration
        return (fn.typeParameters, fn.parameters, fn.asteriskToken)
    }
}
