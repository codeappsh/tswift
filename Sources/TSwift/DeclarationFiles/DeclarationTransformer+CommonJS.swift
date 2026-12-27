extension DeclarationTransformer {
    func appendCjsExports(_ combinedStatements: NodeList) -> NodeList {
        var combinedStatements = combinedStatements
        var result = Slice<Node>.empty
        if cjsExportAssignment.exists {
            result.append(cjsExportAssignment)
        }
        result.append(contentsOf: cjsExportMembers)
        result.append(contentsOf: combinedStatements.nodes)
        let statementNodes = flattenSyntaxLists(result)
        if statementNodes.count != combinedStatements.nodes.count {
            combinedStatements = f.makeNodeList(statementNodes)
        }
        return combinedStatements
    }

    func transformBinaryExpressionToExportDeclaration(_ input: Node, _ name: Node) -> Node {
        var propertyName = input.asBinaryExpression.right
        // track alias target so referenced declarations are included in the output
        tracker.handleSymbolAccessibilityError(resolver.isEntityNameVisible(propertyName, enclosingDeclaration))
        if name.kind == .identifier && propertyName.text == name.text {
            propertyName = .none
        }
        return f.makeExportDeclaration(modifiers: .none, isTypeOnly: false, exportClause: f.makeNamedExports(elements: f.makeNodeList(.of(f.makeExportSpecifier(isTypeOnly: false, propertyName: propertyName, name: name)))), moduleSpecifier: .none, attributes: .none)
    }

    func transformCommonJSExport(_ input: Node, _ name: Node) -> Node {
        let res = transformCommonJSExportWorker(input, name)
        if res.isNone {
            return res
        }
        return wrapInCJSExportNamespace(res)
    }

    func transformCommonJSExportWorker(_ input: Node, _ name: Node) -> Node {
        var nameText: Text = .none
        if name.kind == .identifier || name.kind == .stringLiteral {
            nameText = name.text
        }
        if witnessedCjsExports.contains(nameText) && !nameText.isEmpty {
            return .none  // Already emitted this export name
        }
        witnessedCjsExports.insert(nameText)
        resultHasExternalModuleIndicator = true
        resultHasScopeMarker = true
        // only transform cjs exports to shorthand at the top-level of a source file, otherwise we uniformly emit nested exports with a type annotation
        if isCommonJSAliasExport(input) && input.parent.kind == .expressionStatement && input.parent.parent.kind == .sourceFile {
            // export { name }
            // export { source as name }
            return transformBinaryExpressionToExportDeclaration(input, name)
        }
        // Check if the RHS is a class expression - emit as a class declaration instead of a typed variable
        if input.kind == .binaryExpression {
            if case let rhs = unwrapParenthesizedExpression(input.asBinaryExpression.right), rhs.kind == .classExpression {
                let ce = rhs.asClassExpression
                let classExprName = ce.name
                let hasExprName = classExprName.exists && !classExprName.text.isEmpty
                if hasExprName {
                    // Set up TrackSymbol watch to detect if the class expression's own
                    // symbol is referenced during member type serialization.
                    tracker.watchedClassSymbol = rhs.symbol
                    tracker.classSymbolTracked = false
                    defer {
                        tracker.watchedClassSymbol = .none
                        tracker.classSymbolTracked = false
                    }
                    // Serialize class members using the class expression name, which
                    // triggers TrackSymbol for any self-referential member types.
                    let className = f.makeIdentifier(text: classExprName.text)
                    let classMods = Slice<Node>.of(f.makeModifier(.exportKeyword))
                    var classDecl = transformClassExpressionToDeclaration(rhs, className, f.makeModifierList(classMods))
                    preserveJsDoc(classDecl, input)
                    // Determine if namespace isolation is needed:
                    // - The class expression name differs from the export name, OR
                    // - The class's own symbol was used in a member's serialized type
                    let namesDiffer = !(name.kind == .identifier) || classExprName.text != name.text
                    let needsIsolation = namesDiffer || tracker.classSymbolTracked
                    if needsIsolation {
                        let nsName = context.makeUniqueName(Text("_ns"))
                        var nsMods: Slice<Node> = .none
                        if needsDeclare {
                            nsMods.append(f.makeModifier(.declareKeyword))
                        }
                        let nsDecl = f.makeModuleDeclaration(modifiers: f.makeModifierList(nsMods), keyword: .namespaceKeyword, name: nsName, attributes: .none, body: f.makeModuleBlock(statements: f.makeNodeList(.of(classDecl))))
                        var aliasBase = Text("_exported")
                        if case let nameText = name.text, name.kind == .identifier, isIdentifierText(Text("_") + nameText, .standard) {
                            aliasBase = Text("_") + nameText
                        }
                        let importAlias = context.makeUniqueName(aliasBase)
                        let qualifiedName = f.makeQualifiedName(left: nsName, right: className)
                        let importDecl = f.makeImportEqualsDeclaration(modifiers: .none, isTypeOnly: false, name: importAlias, moduleReference: qualifiedName)
                        let exportSpecifier = f.makeExportSpecifier(isTypeOnly: false, propertyName: importAlias, name: name)
                        let exportDecl = f.makeExportDeclaration(modifiers: .none, isTypeOnly: false, exportClause: f.makeNamedExports(elements: f.makeNodeList(.of(exportSpecifier))), moduleSpecifier: .none, attributes: .none)
                        removeAllComments(exportDecl)
                        return f.makeSyntaxList(children: f.makeNodeList(.of(nsDecl, importDecl).appending(exportDecl)))
                    }
                    // No isolation needed: names match and no self-references.
                    // Update modifiers to include declare if needed.
                    var mods: Slice<Node> = .none
                    mods.append(f.makeModifier(.exportKeyword))
                    if needsDeclare {
                        mods.append(f.makeModifier(.declareKeyword))
                    }
                    classDecl = context.update(classDecl.asClassDeclaration) { $0.modifiers = f.makeModifierList(mods) }
                    return classDecl
                }
                var mods: Slice<Node> = .none
                mods.append(f.makeModifier(.exportKeyword))
                if needsDeclare {
                    mods.append(f.makeModifier(.declareKeyword))
                }
                var className = name
                if !(className.kind == .identifier) {
                    className = context.makeUniqueName(Text("_class"))
                }
                let classDecl = transformClassExpressionToDeclaration(rhs, className, f.makeModifierList(mods))
                preserveJsDoc(classDecl, input)
                if !(name.kind == .identifier) {
                    // Non-identifier name: emit class declaration + named export
                    let exportDecl = f.makeExportDeclaration(modifiers: .none, isTypeOnly: false, exportClause: f.makeNamedExports(elements: f.makeNodeList(.of(f.makeExportSpecifier(isTypeOnly: false, propertyName: className, name: name)))), moduleSpecifier: .none, attributes: .none)
                    removeAllComments(exportDecl)
                    return f.makeSyntaxList(children: f.makeNodeList(.of(classDecl, exportDecl)))
                }
                return classDecl
            }
        }
        if name.kind == .identifier {
            if name.text == "default" {
                // const _default: Type; export default _default;
                let newId = context.makeUniqueName(Text("_default"))
                state.diagnosticContext = .custom(AccessibilityProblem(node: input, message: .default_export_of_the_module_has_or_is_using_private_name_0))
                tracker.pushErrorFallbackNode(input)
                let type_ = ensureType(input, false)
                let varDecl = f.makeVariableDeclaration(name: newId, exclamationToken: .none, type: type_, initializer: .none)
                tracker.popErrorFallbackNode()
                var modList: NodeList = .none
                if needsDeclare {
                    modList = f.makeModifierList(.of(f.makeModifier(.declareKeyword)))
                } else {
                    modList = f.makeModifierList(.empty)
                }
                let statement = f.makeVariableStatement(modifiers: modList, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(varDecl)), flags: .const))
                let assignment = f.makeExportAssignment(modifiers: input.modifiers, isExportEquals: false, type: .none, expression: newId)
                // Remove comments from the export declaration and copy them onto the synthetic _default declaration
                preserveJsDoc(statement, input)
                removeAllComments(assignment)
                return f.makeSyntaxList(children: f.makeNodeList(.of(statement, assignment)))
            } else if resolver.getReferencedValueDeclaration(name) == input || resolver.getReferencedValueDeclaration(name).isNone {
                // only inline to a export var if the `name` lookup points at this assignment or nothing - if it points at something else, we must use a temp name
                // export var name: Type
                tracker.pushErrorFallbackNode(input)
                let type_ = ensureType(input, false)
                let varDecl = f.makeVariableDeclaration(name: name, exclamationToken: .none, type: type_, initializer: .none)
                tracker.popErrorFallbackNode()
                var modList: NodeList = .none
                if needsDeclare {
                    modList = f.makeModifierList(.of(f.makeModifier(.exportKeyword), f.makeModifier(.declareKeyword)))
                } else {
                    modList = f.makeModifierList(.of(f.makeModifier(.exportKeyword)))
                }
                return f.makeVariableStatement(modifiers: modList, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(varDecl)), flags: .none))
            }
        }
        // const _exported: Type; export {_exported as "name"};
        let newId = context.makeUniqueName(Text("_exported"))
        state.diagnosticContext = .custom(AccessibilityProblem(node: input, message: .default_export_of_the_module_has_or_is_using_private_name_0))
        tracker.pushErrorFallbackNode(input)
        let type_ = ensureType(input, false)
        let varDecl = f.makeVariableDeclaration(name: newId, exclamationToken: .none, type: type_, initializer: .none)
        tracker.popErrorFallbackNode()
        var modList: NodeList = .none
        if needsDeclare {
            modList = f.makeModifierList(.of(f.makeModifier(.declareKeyword)))
        } else {
            modList = f.makeModifierList(.empty)
        }
        let statement = f.makeVariableStatement(modifiers: modList, declarationList: f.makeVariableDeclarationList(declarations: f.makeNodeList(.of(varDecl)), flags: .const))
        let assignment = f.makeExportDeclaration(modifiers: .none, isTypeOnly: false, exportClause: f.makeNamedExports(elements: f.makeNodeList(.of(f.makeExportSpecifier(isTypeOnly: false, propertyName: newId, name: name)))), moduleSpecifier: .none, attributes: .none)
        // Remove comments from the export declaration and copy them onto the synthetic _default declaration
        preserveJsDoc(statement, input)
        removeAllComments(assignment)
        return f.makeSyntaxList(children: f.makeNodeList(.of(statement, assignment)))
    }

    func wrapInCJSExportNamespace(_ content: Node) -> Node {
        if cjsExportAssignmentName.isNone {
            return content
        }
        // Reuse the same name node so unique names resolve consistently with the class/export
        let nsName = cjsExportAssignmentName
        var members: Slice<Node> = .none
        if content.kind == .syntaxList {
            members = content.asSyntaxList.children.nodes
        } else {
            members = .of(content)
        }
        var nsMods: Slice<Node> = .none
        if needsDeclare {
            nsMods.append(f.makeModifier(.declareKeyword))
        }
        members = declareStrippingVisitor.visitSlice(members)
        return f.makeModuleDeclaration(modifiers: f.makeModifierList(nsMods), keyword: .namespaceKeyword, name: nsName, attributes: .none, body: f.makeModuleBlock(statements: f.makeNodeList(members)))
    }

    func stripDeclareModifiers(_ node: Node) -> Node {
        if node.isNone {
            return .none
        }
        let mods = node.modifiers
        if mods.exists {
            let flags = node.modifierFlags
            if flags.has(.ambient) {
                let filtered = mods.nodes.filtered(isNotDeclareModifier)
                node.modifiers = f.makeModifierList(filtered)
            }
        }
        return node  // no need to recur into children, only strip at top-level
    }

    func getNameExpressionPreferringIdentifier(_ nameExpr: Node) -> Node {
        var nameExpr = nameExpr
        if nameExpr.kind == .numericLiteral {
            // Numeric property names are string properties in JS; convert to string literal
            nameExpr = f.makeStringLiteral(text: nameExpr.text, tokenFlags: .none)
        }
        if nameExpr.isStringLiteralLike && isIdentifierText(nameExpr.text, .standard) {
            let result = f.makeIdentifier(text: nameExpr.text)  // prefer non-string literal names where possible
            let keyword = WellKnown.kind(of: result.text)
            // keep keywords as strings, except `default`, which has special reformulations in the transformer
            if keyword == .identifier || keyword == .defaultKeyword {
                // fake this into a parse tree node so the reference resolver resolves the node via `resolveName`
                result.parent = nameExpr.parent
                result.flags &= ~.synthesized
                // intentionally leave Loc unset so the string isn't used as the text source of the identifier
                return result
            }
        }
        if nameExpr.kind == .noSubstitutionTemplateLiteral {
            // template literals aren't valid module export names
            return f.makeStringLiteral(text: nameExpr.text, tokenFlags: .none)
        }
        return nameExpr
    }

    func visitCJSExportAssignments(_ expression: Node) -> Node {
        if expression.exists {
            let savedDiag = setupDiagnosticContext(expression)
            defer { restoreDiagnosticContext(savedDiag) }
            switch getAssignmentDeclarationKind(expression) {
            case .moduleExports:
                if state.file.commonJSModuleIndicator.exists {
                    let result = transformExportAssignment(expression.parent, expression, expression.asBinaryExpression.right, true)
                    if result.exists {
                        cjsExportAssignment = result
                        resultHasScopeMarker = true
                        resultHasExternalModuleIndicator = true
                    }
                }
            default:
                break
            }
            return cjsExportAssignmentVisitor.visitEachChild(expression)  // recur through the whole tree, looking for module.exports=
        }
        return .none
    }

    func visitNestedExpression(_ expression: Node) -> Node {
        if expression.exists {
            let savedDiag = setupDiagnosticContext(expression)
            defer { restoreDiagnosticContext(savedDiag) }
            switch getAssignmentDeclarationKind(expression) {
            case .property:
                transformExpandoAssignment(expression.asBinaryExpression)
            case .exportsProperty:
                if state.file.commonJSModuleIndicator.exists {
                    let result = transformCommonJSExport(expression, getNameExpressionPreferringIdentifier(getElementOrPropertyAccessName(expression.asBinaryExpression.left)))
                    if result.exists {
                        cjsExportMembers.append(result)
                    }
                }
            case .definePropertyExports:
                if state.file.commonJSModuleIndicator.exists {
                    let result = transformCommonJSExport(expression, getNameExpressionPreferringIdentifier(expression.arguments.nodes[1]))
                    if result.exists {
                        cjsExportMembers.append(result)
                    }
                }
            default:
                break
            }
            return expressionVisitor.visitEachChild(expression)  // recur through the whole tree, looking for special assignments
        }
        return .none
    }
}

func nodeOrSyntaxListChildren(_ node: Node) -> Slice<Node> {
    if node.kind == .syntaxList {
        return node.asSyntaxList.children.nodes
    }
    return .of(node)
}

func flattenSyntaxLists(_ nodes: Slice<Node>) -> Slice<Node> {
    return nodes.flatMapped(nodeOrSyntaxListChildren)
}

func isCommonJSAliasExport(_ node: Node) -> Bool {
    if node.kind == .binaryExpression && node.asBinaryExpression.right.kind == .identifier {
        if case let symbol = node.symbol, symbol.exists, symbol.declarationList.count == 1 {
            return true
        }
    }
    return false
}

func isNotDeclareModifier(_ mod: Node) -> Bool {
    return mod.kind != .declareKeyword
}
