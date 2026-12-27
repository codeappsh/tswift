extension DeclarationTransformer {
    func transformVariableDeclaration(_ input: VariableDeclaration) -> Node {
        if state.file.commonJSModuleIndicator.exists && isVariableDeclarationInitializedToRequire(input.node) {
            if canTransformCjsRequireToImport(input.node) {
                return transformCjsRequireVariableDeclaration(input)
            }
            // Declare dynamic, nested and rest bindings with their types; the remaining bindings are imported by transformVariableStatement.
            return recreateBindingElements(input.name.asBindingPattern.elements.nodes.filtered({ elem in !isCjsRequireImportableBinding(elem) }))
        }
        if isBindingPattern(input.name) && hasAnyBindingInitializers(input.name.asBindingPattern) {
            return recreateBindingPattern(input.name.asBindingPattern)
        }
        // Variable declaration types also suppress new diagnostic contexts, provided the contexts wouldn't be made for binding pattern types
        suppressNewDiagnosticContexts = true
        return context.update(input) { $0.name = bindingNameVisitor.visitNode(input.name); $0.exclamationToken = .none; $0.type = ensureType(input.node, false); $0.initializer = ensureNoInitializer(input.node) }
    }

    func transformVariableStatement(_ input: VariableStatement) -> Node {
        var visible = false
        for decl in input.declarationList.asVariableDeclarationList.declarations.nodes {
            visible = getBindingNameVisible(resolver, decl)
            if visible {
                break
            }
        }
        if !visible {
            return .none
        }
        var inputNodes = input.declarationList.asVariableDeclarationList.declarations.nodes
        var extraImports: Slice<Node> = .none
        if state.file.commonJSModuleIndicator.exists {
            var normalDeclarations: Slice<Node> = .none
            var imports: Slice<Node> = .none
            var partialImports: Slice<Node> = .none
            for n in inputNodes {
                if !isVariableDeclarationInitializedToRequire(n) {
                    normalDeclarations.append(n)
                } else if canTransformCjsRequireToImport(n) {
                    imports.append(n)
                } else {
                    // dynamic, nested and rest bindings are declared as variables, and static identifier bindings are imported
                    normalDeclarations.append(n)
                    partialImports.append(n)
                }
            }
            inputNodes = normalDeclarations
            extraImports = visitor.visitSlice(imports)
            for n in partialImports {
                // match visitDeclarationSubtree's @internal and visibility checks
                if shouldStripInternal(n) || isDeclarationAndNotVisible(context, resolver, n) {
                    continue
                }
                if case let imp = transformCjsRequireVariableDeclaration(n.asVariableDeclaration), imp.exists {
                    extraImports.append(imp)
                }
            }
        }
        let nodes = visitor.visitSlice(inputNodes)
        if nodes.isEmpty {
            if !extraImports.isEmpty {
                return f.makeSyntaxList(children: f.makeNodeList(extraImports))
            }
            return .none
        }
        let nodeList = f.makeNodeList(nodes)
        let modifiers = ensureModifiers(input.node)
        var declList: Node = .none
        if isVarUsing(input.declarationList) || isVarAwaitUsing(input.declarationList) {
            declList = f.makeVariableDeclarationList(declarations: nodeList, flags: .const)
            context.setOriginal(declList, input.declarationList)
            context.takeComments(declList, from: input.declarationList)
            declList.range = input.declarationList.range
        } else {
            declList = context.update(input.declarationList.asVariableDeclarationList) { $0.declarations = nodeList }
        }
        let res = context.update(input) { $0.modifiers = modifiers; $0.declarationList = declList }
        if !extraImports.isEmpty {
            return f.makeSyntaxList(children: f.makeNodeList(extraImports.appending(res)))
        }
        return res
    }

    func recreateBindingPattern(_ input: BindingPattern) -> Node {
        return recreateBindingElements(input.elements.nodes)
    }

    func recreateBindingElements(_ elements: Slice<Node>) -> Node {
        var results: Slice<Node> = .none
        for elem in elements {
            let result = recreateBindingElement(elem.asBindingElement)
            if result.isNone {
                continue
            }
            if result.kind == .syntaxList {
                results.append(contentsOf: result.asSyntaxList.children.nodes)
            } else {
                results.append(result)
            }
        }
        if results.isEmpty {
            return .none
        }
        if results.count == 1 {
            return results[0]
        }
        return f.makeSyntaxList(children: f.makeNodeList(results))
    }

    func recreateBindingElement(_ e: BindingElement) -> Node {
        if e.name.isNone {
            return .none
        }
        if !getBindingNameVisible(resolver, e.node) {
            return .none
        }
        if isBindingPattern(e.name) {
            return recreateBindingPattern(e.name.asBindingPattern)
        }
        return f.makeVariableDeclaration(name: e.name, exclamationToken: .none, type: ensureType(e.node, false), initializer: .none)
    }

    func visitBindingName(_ node: Node) -> Node {
        switch node.kind {
        case .identifier, .omittedExpression:
            return node
        case .arrayBindingPattern, .objectBindingPattern:
            return bindingNameVisitor.visitEachChild(node)
        case .bindingElement:
            if node.propertyName.exists && node.propertyName.kind == .computedPropertyName && isEntityNameExpression(node.propertyName.expression) {
                checkEntityNameVisibility(node.propertyName.expression, enclosingDeclaration)
            }
            return context.update(node.asBindingElement) { $0.name = bindingNameVisitor.visitNode(node.name); $0.initializer = .none }
        default:
            return node
        }
    }
}

func hasAnyBindingInitializers(_ bindingPattern: BindingPattern) -> Bool {
    for elem in bindingPattern.elements.nodes {
        if !(elem.kind == .bindingElement) {
            continue
        }
        let e = elem.asBindingElement
        if e.initializer.exists {
            return true
        }
        if e.name.exists && isBindingPattern(e.name) && hasAnyBindingInitializers(e.name.asBindingPattern) {
            return true
        }
    }
    return false
}
