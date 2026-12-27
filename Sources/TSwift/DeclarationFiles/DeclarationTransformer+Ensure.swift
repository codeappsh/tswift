extension DeclarationTransformer {
    func ensureType(_ node: Node, _ ignorePrivate: Bool) -> Node {
        if !ignorePrivate && !resolver.getEffectiveDeclarationFlags(context.parseNode(node), .private).isEmpty {
            // Private nodes emit no types (except private parameter properties, whose parameter types are actually visible)
            return .none
        }
        if shouldPrintWithInitializer(node) {
            // Literal const declarations will have an initializer ensured rather than a type
            return .none
        }
        // Should be removed createTypeOfDeclaration will actually now reuse the existing annotation so there is no real need to duplicate type walking
        // Left in for now to minimize diff during syntactic type node builder refactor
        if !(node.kind == .exportAssignment) && !(node.kind == .bindingElement) && node.type.exists && (!(node.kind == .parameter) || !resolver.requiresAddingImplicitUndefined(node, .none, enclosingDeclaration)) {
            if state.file.node.isInJavaScriptFile {
                // JS types have a heap of constructs we can't directly emit into .d.ts files; the node builder contains logic to remap those where possible, so we invoke it here
                // In strada we always built js declarations symbolically, so all js type nodes went through this postprocessing
                var jsFlags = NodeBuilderFlags.forDeclarationFiles
                if inClassExpressionDeclaration {
                    jsFlags &= ~.writeClassExpressionAsTypeLiteral
                }
                let res = resolver.tryJSTypeNodeToTypeNode(node.type, enclosingDeclaration, jsFlags, .forDeclarationFiles, tracker)
                if res.exists {
                    return res
                }
                // otherwise, fall back to full serialization
            } else {
                return visitor.visitNode(node.type)
            }
        }
        let oldErrorNameNode = state.errorNameNode
        state.errorNameNode = node.name
        var oldDiag = AccessibilityContext.none
        if !suppressNewDiagnosticContexts {
            oldDiag = state.diagnosticContext
            if canProduceDiagnostics(node) {
                state.diagnosticContext = .declaration(node)
            }
        }
        var typeNode: Node = .none
        var flags = NodeBuilderFlags.forDeclarationFiles
        if inClassExpressionDeclaration {
            flags &= ~.writeClassExpressionAsTypeLiteral
        }
        if hasInferredType(node) {
            typeNode = resolver.createTypeOfDeclaration(node, enclosingDeclaration, flags, .forDeclarationFiles, tracker)
        } else if node.isFunctionLike {
            typeNode = resolver.createReturnTypeOfSignatureDeclaration(node, enclosingDeclaration, flags, .forDeclarationFiles, tracker)
        } else {
            fatalError("Unexpected value")
        }
        state.errorNameNode = oldErrorNameNode
        if !suppressNewDiagnosticContexts {
            state.diagnosticContext = oldDiag
        }
        if typeNode.isNone {
            return f.makeKeywordTypeNode(.anyKeyword)
        }
        return typeNode
    }

    func shouldPrintWithInitializer(_ node: Node) -> Bool {
        return canHaveLiteralInitializer(resolver, node) && node.initializer.exists && resolver.isLiteralConstDeclaration(context.mostOriginal(node))
    }

    func ensureModifiers(_ node: Node) -> NodeList {
        let currentFlags = context.parseNode(node).combinedModifierFlags & .all
        let newFlags = ensureModifierFlags(node)
        if currentFlags == newFlags {
            // Elide decorators
            let mods = node.modifiers
            if mods.isNone {
                return mods
            }
            if canReuseModifierNodes(mods.nodes) {
                return f.makeModifierList(mods.nodes.filtered(isModifier))
            }
        }
        let result = createModifiersFromModifierFlags(newFlags, { f.makeModifier($0) })
        if result.isEmpty {
            return .none
        }
        return f.makeModifierList(result)
    }

    func ensureModifierFlags(_ node: Node) -> ModifierFlags {
        var mask = ModifierFlags.all ^ (.public | .async | .override)  // No async and override modifiers in declaration files
        var additions = ModifierFlags.none
        if needsDeclare && !isAlwaysType(node) {
            additions = .ambient
        }
        let parentIsFile = node.parent.kind == .sourceFile
        if !parentIsFile {
            mask = mask ^ .ambient
            additions = .none
        }
        if isImplicitlyExportedJSDocDeclaration(node) {
            additions |= .export
        }
        return maskModifierFlags(node, mask, additions)
    }

    func ensureTypeParams(_ node: Node, _ params: NodeList) -> NodeList {
        if !resolver.getEffectiveDeclarationFlags(context.parseNode(node), .private).isEmpty {
            return .none
        }
        var typeParameters: NodeList = .none
        typeParameters = visitor.visitNodes(params)
        if typeParameters.exists {
            return typeParameters
        }
        let oldErrorNameNode = state.errorNameNode
        state.errorNameNode = node.name
        var oldDiag = AccessibilityContext.none
        if !suppressNewDiagnosticContexts {
            oldDiag = state.diagnosticContext
            if canProduceDiagnostics(node) {
                state.diagnosticContext = .declaration(node)
            }
        }
        if case let data = node.functionLikeData, data.exists, data.fullSignature.exists {
            if case let nodes = resolver.createTypeParametersOfSignatureDeclaration(node, enclosingDeclaration, .forDeclarationFiles, .forDeclarationFiles, tracker), nodes.exists {
                typeParameters = f.makeNodeList(nodes)
            }
        }
        state.errorNameNode = oldErrorNameNode
        if !suppressNewDiagnosticContexts {
            state.diagnosticContext = oldDiag
        }
        return typeParameters
    }

    func updateParamList(_ node: Node, _ params: NodeList) -> NodeList {
        if !resolver.getEffectiveDeclarationFlags(context.parseNode(node), .private).isEmpty || params.nodes.isEmpty {
            return f.makeNodeList(.empty)
        }
        let results = Slice<Node>(zeros: params.nodes.count)
        for (i, p) in params.nodes.enumerated() {
            results[i] = ensureParameter(p.asParameterDeclaration)
        }
        return f.makeNodeList(results)
    }

    func ensureParameter(_ p: ParameterDeclaration) -> Node {
        let oldDiag = state.diagnosticContext
        if !suppressNewDiagnosticContexts {
            state.diagnosticContext = .declaration(p.node)
        }
        var questionToken: Node = .none
        if resolver.isOptionalParameter(p.node) {
            if p.questionToken.exists {
                questionToken = p.questionToken
            } else {
                questionToken = f.makeToken(.questionToken)
            }
        }
        let result = context.update(p) { $0.modifiers = .none; $0.name = bindingNameVisitor.visitNode(p.name); $0.questionToken = questionToken; $0.type = ensureType(p.node, true); $0.initializer = ensureNoInitializer(p.node) }
        state.diagnosticContext = oldDiag
        return result
    }

    func ensureNoInitializer(_ node: Node) -> Node {
        if shouldPrintWithInitializer(node) {
            let unwrappedInitializer = unwrapParenthesizedExpression(node.initializer)
            if !isPrimitiveLiteralValue(unwrappedInitializer, true) {
                tracker.reportInferenceFallback(node)
            }
            return resolver.createLiteralConstValue(context.parseNode(node), tracker)
        }
        return .none
    }

    func preserveJsDoc(_ updated: Node, _ original: Node) {
        context.takeComments(updated, from: original)
    }

    func removeAllComments(_ node: Node) {
        context.addEmitFlags(node, .noComments)
    }
}
