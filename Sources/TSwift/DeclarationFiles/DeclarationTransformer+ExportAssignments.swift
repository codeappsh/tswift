extension DeclarationTransformer {
    func tryGetNameOfAssignedExpression(_ unwrapped: Node) -> Node {
        var nameNode: Node = .none
        var nameText: Text = .none
        if !(unwrapped.kind == .propertyAccessExpression) && unwrapped.name.exists {
            nameText = unwrapped.name.text
        } else if unwrapped.kind == .identifier {
            nameText = unwrapped.text
        }
        if !nameText.isEmpty && nameText != "default" {
            if resolver.isNameResolvable(enclosingDeclaration, nameText) {
                // create a unique name that shares the same text as its' base
                nameNode = context.makeUniqueName(nameText)
            } else {
                // use the node's name as-is, since it's not otherwise in-scope
                nameNode = f.makeIdentifier(text: nameText)
            }
        }
        return nameNode
    }

    func getNameOfExportedAssignedExpression(_ unwrapped: Node, _ isExportEquals: Bool) -> Node {
        var nameNode = tryGetNameOfAssignedExpression(unwrapped)
        if nameNode.isNone {
            // fallback to a default name
            if isExportEquals && state.file.node.isInJavaScriptFile {
                // only JS files prefer to use `_exports` for export assignments - TS has always used `_default` for both `export=` and `export default`
                nameNode = context.makeUniqueName(Text("_exports"))
            } else {
                nameNode = context.makeUniqueName(Text("_default"))
            }
        }
        cjsExportAssignmentName = nameNode
        return nameNode
    }

    func transformExportAssignment(_ input: Node, _ assignment: Node, _ expression: Node, _ isExportEquals: Bool) -> Node {
        if input.parent.kind == .sourceFile {
            resultHasExternalModuleIndicator = true
        }
        resultHasScopeMarker = true
        if expression.kind == .identifier && (input.parent.kind == .sourceFile || input.parent.kind == .moduleBlock) {
            let exportAssignment = f.makeExportAssignment(modifiers: .none, isExportEquals: isExportEquals, type: .none, expression: expression)
            preserveJsDoc(exportAssignment, input)
            return exportAssignment
        }
        state.diagnosticContext = .custom(AccessibilityProblem(node: input, message: .default_export_of_the_module_has_or_is_using_private_name_0))
        tracker.pushErrorFallbackNode(assignment)
        // Check if the expression is a class expression - emit as a class declaration + export assignment
        let unwrapped = skipOuterExpressions(expression, .expressionTypePassthrough)
        let newId = getNameOfExportedAssignedExpression(unwrapped, isExportEquals)
        if unwrapped.kind == .classExpression {
            var mods: Slice<Node> = .none
            if needsDeclare {
                mods.append(f.makeModifier(.declareKeyword))
            }
            let classDecl = transformClassExpressionToDeclaration(unwrapped, newId, f.makeModifierList(mods))
            tracker.popErrorFallbackNode()
            preserveJsDoc(classDecl, input)
            // Reuse the same name node for the export so unique names resolve consistently
            let exportAssignment = f.makeExportAssignment(modifiers: .none, isExportEquals: isExportEquals, type: .none, expression: newId)
            removeAllComments(exportAssignment)
            return f.makeSyntaxList(children: f.makeNodeList(.of(exportAssignment, classDecl)))
        } else if unwrapped.isFunctionLike {
            // Promote function or arrow function expressions to a function declaration
            var mods: Slice<Node> = .none
            if needsDeclare {
                mods.append(f.makeModifier(.declareKeyword))
            }
            let fullSignatureType = assignment.type
            let funcDecl = transformFunctionLikeToDeclaration(unwrapped, newId, f.makeModifierList(mods), fullSignatureType)
            tracker.popErrorFallbackNode()
            preserveJsDoc(funcDecl, input)
            // Reuse the same name node for the export so unique names resolve consistently
            let exportAssignment = f.makeExportAssignment(modifiers: .none, isExportEquals: isExportEquals, type: .none, expression: newId)
            removeAllComments(exportAssignment)
            return f.makeSyntaxList(children: f.makeNodeList(.of(exportAssignment, funcDecl)))
        }
        // expression is non-identifier, create _default typed variable to reference
        cjsExportAssignmentName = newId
        var type_: Node = .none
        var initializer: Node = .none
        if isPrimitiveLiteralValue(unwrapParenthesizedExpression(expression), true) {
            initializer = resolver.createLiteralConstValue(context.parseNode(assignment), tracker)
        }
        if initializer.isNone {
            type_ = ensureType(assignment, false)
        }
        let varDecl = f.makeVariableDeclaration(name: newId, exclamationToken: .none, type: type_, initializer: initializer)
        tracker.popErrorFallbackNode()
        var modList: NodeList = .none
        if needsDeclare {
            modList = f.makeModifierList(.of(f.makeModifier(.declareKeyword)))
        } else {
            modList = f.makeModifierList(.empty)
        }
        let statement = f.makeVariableStatement(modifiers: modList, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(varDecl)), flags: .const))
        let exportAssignment = f.makeExportAssignment(modifiers: .none, isExportEquals: isExportEquals, type: .none, expression: newId)
        // Remove comments from the export declaration and copy them onto the synthetic _default declaration
        preserveJsDoc(statement, input)
        return f.makeSyntaxList(children: f.makeNodeList(.of(statement, exportAssignment)))
    }

    func transformFunctionLikeToDeclaration(_ unwrapped: Node, _ funcName: Node, _ mods: NodeList, _ fullSignatureType: Node) -> Node {
        let d = unwrapped.functionLikeData
        var sig = d.fullSignature
        if sig.isNone {
            sig = fullSignatureType
        }
        if sig.isNone {
            return f.makeFunctionDeclaration(modifiers: mods, asteriskToken: .none, name: funcName, typeParameters: ensureTypeParams(unwrapped, d.typeParameters), parameters: updateParamList(unwrapped, d.parameters), type: ensureType(unwrapped, false), fullSignature: visitor.visitNode(sig), body: .none)
        } else {
            // If a full signature type node is present, emit as a variable statement to reuse it
            return f.makeVariableStatement(modifiers: mods, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(f.makeVariableDeclaration(name: funcName, exclamationToken: .none, type: visitor.visitNode(sig), initializer: .none))), flags: .const))
        }
    }
}
