extension DeclarationTransformer {
    // buildClassMembers builds the member list for a class-like node (ClassDeclaration or ClassExpression).
    // It handles parameter properties, private identifiers, late-bound index signatures, and visited members.
    // Extra members (e.g., this-property assignments from JS files) can be passed via extraMembers.
    func buildClassMembers(_ classNode: Node, _ extraMembers: Slice<Node>) -> NodeList {
        let ctor = getFirstConstructorWithBody(classNode)
        var parameterProperties: Slice<Node> = .none
        if ctor.exists {
            let oldDiag = state.diagnosticContext
            for param in ctor.asConstructorDeclaration.parameters.nodes {
                if !hasSyntacticModifier(param, .parameterPropertyModifier) || shouldStripInternal(param) {
                    continue
                }
                state.diagnosticContext = .declaration(param)
                if param.name.kind == .identifier {
                    let updated = f.makePropertyDeclaration(modifiers: ensureModifiers(param), name: param.name, postfixToken: param.questionToken, type: ensureType(param, false), initializer: ensureNoInitializer(param))
                    preserveJsDoc(updated, param)
                    parameterProperties.append(updated)
                } else {
                    // Pattern - this is currently an error, but we emit declarations for it somewhat correctly
                    parameterProperties.append(contentsOf: walkBindingPattern(param.name.asBindingPattern, param))
                }
            }
            state.diagnosticContext = oldDiag
        }
        // When the class has at least one private identifier, create a unique constant identifier to retain the nominal typing behavior
        // Prevents other classes with the same public members from being used in place of the current class
        var privateIdentifier: Node = .none
        if classNode.classLikeData.members.nodes.some({ member in member.name.exists && member.name.kind == .privateIdentifier }) {
            privateIdentifier = f.makePropertyDeclaration(modifiers: .none, name: f.makePrivateIdentifier(text: Text("#private")), postfixToken: .none, type: .none, initializer: .none)
        }
        let lateIndexes = resolver.createLateBoundIndexSignatures(classNode, enclosingDeclaration, .forDeclarationFiles, .forDeclarationFiles, tracker)
        var memberNodes = Slice<Node>(capacity: classNode.classLikeData.members.nodes.count)
        if privateIdentifier.exists {
            memberNodes.append(privateIdentifier)
        }
        memberNodes.append(contentsOf: lateIndexes)
        memberNodes.append(contentsOf: parameterProperties)
        memberNodes.append(contentsOf: extraMembers)
        let visitResult = visitor.visitNodes(classNode.classLikeData.members)
        if visitResult.exists && !visitResult.nodes.isEmpty {
            memberNodes.append(contentsOf: visitResult.nodes)
        }
        return f.makeNodeList(memberNodes)
    }

    func transformClassDeclaration(_ input: ClassDeclaration) -> Node {
        let previousEnclosingDeclaration = enclosingDeclaration
        enclosingDeclaration = input.node
        defer {
            enclosingDeclaration = previousEnclosingDeclaration
        }
        state.errorNameNode = input.name
        tracker.pushErrorFallbackNode(input.node)
        defer { tracker.popErrorFallbackNode() }
        let modifiers = ensureModifiers(input.node)
        let typeParameters = ensureTypeParams(input.node, input.typeParameters)
        // Collect this.x property assignments from constructors and static blocks in JS files
        var extraMembers: Slice<Node> = .none
        if input.node.isInJavaScriptFile {
            extraMembers = collectThisPropertyAssignments(input.node)
        }
        let members = buildClassMembers(input.node, extraMembers)
        let extendsClause = getClassExtendsHeritageElement(input.node)
        if extendsClause.exists && !isEntityNameExpression(extendsClause.asExpressionWithTypeArguments.expression) && extendsClause.asExpressionWithTypeArguments.expression.kind != .nullKeyword {
            tracker.reportInferenceFallback(extendsClause.asExpressionWithTypeArguments.expression)  // Add an isolated declarations error on this extends clause
            var oldId = Text("default")
            if input.name.isPresent && input.name.kind == .identifier && !input.name.text.isEmpty {
                oldId = input.name.text
            }
            let newId = context.makeUniqueName(oldId + Text("_base"))
            state.diagnosticContext = .custom(AccessibilityProblem(node: extendsClause, message: .x_extends_clause_of_exported_class_0_has_or_is_using_private_name_1, name: input.name))
            let varDecl = f.makeVariableDeclaration(name: newId, exclamationToken: .none, type: resolver.createTypeOfExpression(extendsClause.expression, input.node, .forDeclarationFiles, .forDeclarationFiles, tracker), initializer: .none)
            var mods: NodeList = .none
            if needsDeclare {
                mods = f.makeModifierList(.of(f.makeModifier(.declareKeyword)))
            }
            let statement = f.makeVariableStatement(modifiers: mods, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(varDecl)), flags: .const))
            let newHeritageClause = context.update(extendsClause.parent.asHeritageClause) { $0.types = f.makeNodeList(.of(context.update(extendsClause.asExpressionWithTypeArguments) { $0.expression = newId; $0.typeArguments = visitor.visitNodes(extendsClause.asExpressionWithTypeArguments.typeArguments) })) }
            let retainedHeritageClauses = visitor.visitNodes(input.heritageClauses)  // should just be `implements`
            var heritageList = Slice<Node>.of(newHeritageClause)
            if retainedHeritageClauses.exists && !retainedHeritageClauses.nodes.isEmpty {
                heritageList.append(contentsOf: retainedHeritageClauses.nodes)
            }
            let heritageClauses = f.makeNodeList(heritageList)
            return f.makeSyntaxList(children: f.makeNodeList(.of(statement, context.update(input) { $0.modifiers = modifiers; $0.typeParameters = typeParameters; $0.heritageClauses = heritageClauses; $0.members = members })))
        }
        return context.update(input) { $0.modifiers = modifiers; $0.typeParameters = typeParameters; $0.heritageClauses = visitor.visitNodes(input.heritageClauses); $0.members = members }
    }

    func walkBindingPattern(_ pattern: BindingPattern, _ param: Node) -> Slice<Node> {
        var elems: Slice<Node> = .none
        for elem in pattern.elements.nodes {
            if elem.kind == .omittedExpression {
                continue
            }
            if isBindingPattern(elem.name) {
                elems.append(contentsOf: walkBindingPattern(elem.name.asBindingPattern, param))
                continue
            }
            elems.append(f.makePropertyDeclaration(modifiers: ensureModifiers(param), name: elem.name, postfixToken: .none, type: ensureType(elem, false), initializer: .none))
        }
        return elems
    }

    // transformClassExpressionToDeclaration converts a class expression into a class declaration
    // for use in CJS export declarations (e.g., exports.K = class K {} or module.exports = class Thing {}).
    // This delegates to the shared buildClassMembers helper to stay in sync with transformClassDeclaration.
    func transformClassExpressionToDeclaration(_ classExpr: Node, _ className: Node, _ modifiers: NodeList) -> Node {
        let previousEnclosingDeclaration = enclosingDeclaration
        enclosingDeclaration = classExpr
        let previousInClassExpressionDeclaration = inClassExpressionDeclaration
        inClassExpressionDeclaration = true
        defer {
            enclosingDeclaration = previousEnclosingDeclaration
            inClassExpressionDeclaration = previousInClassExpressionDeclaration
        }
        var extraMembers: Slice<Node> = .none
        if classExpr.isInJavaScriptFile {
            extraMembers = collectThisPropertyAssignments(classExpr)
        }
        let members = buildClassMembers(classExpr, extraMembers)
        let typeParameters = ensureTypeParams(classExpr, classExpr.asClassExpression.typeParameters)
        let heritageClauses = visitor.visitNodes(classExpr.asClassExpression.heritageClauses)
        return f.makeClassDeclaration(modifiers: modifiers, name: className, typeParameters: typeParameters, heritageClauses: heritageClauses, members: members)
    }
}
