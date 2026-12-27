/// Turns JSDoc in JavaScript files into the declarations and types it stands for, so the rest of the
/// compiler never needs to look at comments. The new nodes are copies marked as reparsed.
extension Parser {
    mutating func reparseTags(of parent: Node, _ comments: [Node]) {
        for (index, comment) in comments.enumerated() {
            for tag in comment.asJSDoc.tags {
                reparseDefinition(tag, parent, comment)
                // Only the comment right before a declaration describes it.
                if index == comments.count - 1 { reparseHosted(tag, parent, comment) }
            }
        }
    }

    // MARK: Making nodes

    func finishReparsed(_ node: Node, like location: Node) {
        node.flags = contextFlags | .reparsed
        node.range = location.range
        node.adoptChildren()
    }

    mutating func finishMutated(_ node: Node) {
        node.adoptChildren()
        // Wrapping the right side of an assignment can make it a CommonJS export.
        noteCommonJS(node)
    }

    mutating func cloneReparsed(_ node: Node) -> Node {
        let clone = factory.deepClone(node)
        if clone.exists { clone.flags |= .reparsed }
        return clone
    }

    /// Clones a node and remembers the clone, so its symbol can be found from the original later.
    mutating func reparse(_ node: Node) -> Node {
        let clone = cloneReparsed(node)
        if clone.exists { reparsedClones.append(clone) }
        return clone
    }

    /// The type in `{...}`, copied.
    mutating func reparseType(_ expression: Node) -> Node {
        expression.isNone ? .none : reparse(expression.asJSDocTypeExpression.type)
    }

    private mutating func addTransformed(_ node: Node, from old: Node) -> Node {
        finishReparsed(node, like: old)
        node.flags |= .reparserTransformedLiteral
        reparsedClones.append(node)
        return node
    }

    private mutating func makeReparsedToken(_ kind: Kind, like location: Node) -> Node {
        let token = factory.makeToken(kind)
        token.range = location.range
        token.flags = contextFlags | .reparsed
        return token
    }

    private mutating func requireIdentifier(_ name: Node) -> Node {
        guard name.exists, name.kind == .identifier, !name.asIdentifier.text.isValidIdentifier else { return name }
        // Point at the character before a missing name.
        error(.identifier_expected, at: name.pos == name.end ? TextRange(name.pos - 1, name.pos) : name.range)
        return name
    }

    // MARK: Definitions

    private mutating func reparseDefinition(_ tag: Node, _ parent: Node, _ comment: Node) {
        switch tag.kind {
        case .jsDocTypedefTag:
            let expression = tag.typeExpression
            if expression.isNone { return }
            let name = reparse(requireIdentifier(innermostName(tag.name)))
            let typeParameters = gatherTypeParameters(comment, isDefinition: true)
            let type = expression.kind == .jsDocTypeLiteral ? reparseTypeLiteral(expression) : reparseType(expression)
            addTypeAlias(tag, comment, name, typeParameters, type)
        case .jsDocCallbackTag:
            let signature = tag.typeExpression
            if signature.isNone { return }
            let type = reparseSignature(signature, .none, comment, tag)
            let name = reparse(innermostName(tag.name))
            addTypeAlias(tag, comment, name, gatherTypeParameters(comment, isDefinition: true), type)
        case .jsDocImportTag: reparseImport(tag)
        case .jsDocOverloadTag:
            guard parsingContexts & ParsingContext.objectLiteralMembers.bit == 0 else { return }
            guard parent.kind == .functionDeclaration || parent.kind == .methodDeclaration || parent.kind == .constructor else { return }
            reparseList.append(reparseSignature(tag.typeExpression, parent, comment, tag))
        default: break
        }
    }

    private mutating func addTypeAlias(_ tag: Node, _ comment: Node, _ name: Node, _ typeParameters: NodeList, _ type: Node) {
        let isInNamespace = tag.name.kind == .moduleDeclaration
        let modifiers = isInNamespace ? makeExportModifier(like: tag) : .none
        let alias = factory.makeTypeAliasDeclaration(.jsTypeAliasDeclaration, modifiers: modifiers, name: name,
                                                     typeParameters: typeParameters, type: type)
        finishReparsed(alias, like: tag)
        alias.flags |= .hasJSDoc
        jsDocInfos.append(JSDocInfo(parent: alias, comments: [comment]))
        reparseList.append(wrap(alias, inNamespacesOf: tag.name, isNested: false))
    }

    private mutating func reparseImport(_ tag: Node) {
        let source = tag.asJSDocImportTag
        guard source.importClause.exists else { return }
        let clause = reparse(source.importClause)
        clause.asImportClause.phaseModifier = .typeKeyword
        let specifier = reparse(source.moduleSpecifier)
        let attributes = reparse(source.attributes)
        let declaration = factory.makeImportDeclaration(.jsImportDeclaration, modifiers: .none, importClause: clause,
                                                        moduleSpecifier: specifier, attributes: attributes)
        finishReparsed(declaration, like: tag)
        reparseList.append(declaration)
    }

    // MARK: Namespaces

    private mutating func makeExportModifier(like location: Node) -> NodeList {
        let modifier = makeReparsedToken(.exportKeyword, like: location)
        return factory.makeModifierList([modifier], pos: location.pos, end: location.end)
    }

    /// `C` in `A.B.C`.
    private func innermostName(_ name: Node) -> Node {
        var name = name
        while name.exists, name.kind == .moduleDeclaration {
            let body = name.asModuleDeclaration.body
            if body.isNone { return name.asModuleDeclaration.name }
            name = body
        }
        return name
    }

    /// `type C = ...` named `A.B.C` becomes `namespace A { export namespace B { export type C = ... } }`.
    /// The outermost namespace counts as exported in modules, which the binder takes care of.
    private mutating func wrap(_ statement: Node, inNamespacesOf name: Node, isNested: Bool) -> Node {
        guard name.exists, name.kind == .moduleDeclaration else { return statement }
        let inner = wrap(statement, inNamespacesOf: name.asModuleDeclaration.body, isNested: true)
        let block = factory.makeModuleBlock(statements: factory.makeList([inner], pos: name.pos, end: name.end))
        finishReparsed(block, like: name)
        let modifiers = isNested ? makeExportModifier(like: name) : .none
        let moduleName = reparse(name.asModuleDeclaration.name)
        let result = factory.makeModuleDeclaration(modifiers: modifiers, keyword: .namespaceKeyword, name: moduleName,
                                                   attributes: .none, body: block)
        finishReparsed(result, like: name)
        reparsedClones.append(result)
        return result
    }

    // MARK: Signatures

    /// The signature a `@callback` or `@overload` describes. For an overload, `function` is what it belongs to.
    private mutating func reparseSignature(_ signature: Node, _ function: Node, _ comment: Node, _ tag: Node) -> Node {
        let isOverload = tag.kind == .jsDocOverloadTag
        let modifiers = isOverload ? factory.deepClone(function.modifiers) : .none
        for modifier in modifiers { modifier.flags |= .reparsed }
        let name = isOverload && function.kind != .constructor ? cloneReparsed(requireIdentifier(function.name)) : .none
        let typeParameters = isOverload ? gatherTypeParameters(comment, isDefinition: false) : .none
        let source = signature.asJSDocSignature
        var parameters: [Node] = []
        for (index, parameter) in source.parameters.enumerated() {
            let result = reparseParameter(parameter, index)
            if result.isNone { continue }
            finishReparsed(result, like: parameter)
            parameters.append(result)
            reparseComment(of: parameter, for: result)
        }
        let list = factory.makeList(parameters, pos: source.parameters.pos, end: source.parameters.end)
        var type = source.type.exists ? reparseType(source.type.typeExpression) : .none
        if type.isNone, !isOverload { type = factory.makeKeywordTypeNode(.anyKeyword) }
        let result = switch isOverload ? function.kind : .functionType {
        case .functionDeclaration:
            factory.makeFunctionDeclaration(modifiers: modifiers, asteriskToken: .none, name: name, typeParameters: typeParameters,
                                            parameters: list, type: type, fullSignature: .none, body: .none)
        case .methodDeclaration:
            factory.makeMethodDeclaration(modifiers: modifiers, asteriskToken: .none, name: name, postfixToken: .none,
                                          typeParameters: typeParameters, parameters: list, type: type,
                                          fullSignature: .none, body: .none)
        case .constructor:
            factory.makeConstructorDeclaration(modifiers: modifiers, typeParameters: typeParameters, parameters: list,
                                               type: type, fullSignature: .none, body: .none)
        default: factory.makeFunctionTypeNode(typeParameters: .none, parameters: list, type: type)
        }
        finishReparsed(result, like: isOverload ? tag.tagName : signature)
        return result
    }

    private mutating func reparseParameter(_ tag: Node, _ index: Int) -> Node {
        if tag.kind == .jsDocThisTag {
            let name = factory.makeIdentifier(text: WellKnown.text(of: .thisKeyword))
            name.range = tag.range
            name.flags = contextFlags | .reparsed
            let type = reparseType(tag.typeExpression)
            return factory.makeParameterDeclaration(modifiers: .none, dotDotDotToken: .none, name: name, questionToken: .none,
                                                    type: type, initializer: .none)
        }
        let source = tag.asJSDocParameterOrPropertyTag
        // `a.b` describes a part of the parameter `a`.
        if source.name.kind == .qualifiedName { return .none }
        var (dots, type) = (Node.none, Node.none)
        if source.typeExpression.exists {
            type = source.typeExpression.asJSDocTypeExpression.type
            if type.kind == .jsDocVariadicType {
                dots = makeReparsedToken(.dotDotDotToken, like: tag)
                type = type.asJSDocVariadicType.type
            }
            type = reparseTypeLiteral(type)
        }
        let name = reparseParameterName(source.name, index)
        let question = makeQuestionIfOptional(tag)
        return factory.makeParameterDeclaration(modifiers: .none, dotDotDotToken: dots, name: name, questionToken: question,
                                                type: type, initializer: .none)
    }

    /// Replaces characters a name cannot have, because declaration files will need to repeat it.
    private mutating func reparseParameterName(_ name: Node, _ index: Int) -> Node {
        guard name.kind == .identifier, !name.asIdentifier.text.isValidIdentifier else { return reparse(name) }
        var valid = ""
        for scalar in name.asIdentifier.text.string.unicodeScalars {
            let char = Char(unicodeScalarLiteral: scalar)
            let isAllowed = valid.isEmpty ? char.isIdentifierStart : char.isIdentifierPart
            valid.unicodeScalars.append(isAllowed ? scalar : "_")
        }
        if valid.isEmpty { valid = "_\(index)" }
        return addTransformed(factory.makeIdentifier(text: scanner.makeText(Array(valid.utf8))), from: name)
    }

    mutating func makeQuestionIfOptional(_ tag: Node) -> Node {
        let source = tag.asJSDocParameterOrPropertyTag
        let isOptional = source.isBracketed
            || source.typeExpression.exists && source.typeExpression.asJSDocTypeExpression.type.kind == .jsDocOptionalType
        return isOptional ? makeReparsedToken(.questionToken, like: tag) : .none
    }

    private mutating func reparseComment(of tag: Node, for node: Node) {
        guard tag.comment.exists else { return }
        let comment = factory.deepClone(tag.comment)
        for part in comment { part.flags |= .reparsed }
        let jsDoc = factory.makeJSDoc(comment: comment, tags: .none)
        finishReparsed(jsDoc, like: tag)
        jsDoc.parent = node
        jsDocInfos.append(JSDocInfo(parent: node, comments: [jsDoc]))
        node.flags |= .hasJSDoc
    }

    // MARK: Types

    /// Copies a type. One described by `@property` tags becomes an ordinary object type.
    mutating func reparseTypeLiteral(_ type: Node) -> Node {
        guard type.exists, type.kind == .jsDocTypeLiteral else { return reparse(type) }
        let source = type.asJSDocTypeLiteral
        var properties: [Node] = []
        for tag in source.jsDocPropertyTags where tag.kind == .jsDocPropertyTag || tag.kind == .jsDocParameterTag {
            properties.append(reparseProperty(tag))
        }
        let members = factory.makeList(properties, pos: type.pos, end: type.end)
        var result = factory.makeTypeLiteralNode(members: members)
        finishReparsed(result, like: type)
        if source.isArrayType {
            result = factory.makeArrayTypeNode(elementType: result)
            finishReparsed(result, like: type)
        }
        return result
    }

    private mutating func reparseProperty(_ tag: Node) -> Node {
        let source = tag.asJSDocParameterOrPropertyTag
        var name = source.name.kind == .qualifiedName ? source.name.asQualifiedName.right : source.name
        if name.kind == .identifier, !name.asIdentifier.text.isValidIdentifier {
            name = addTransformed(factory.makeStringLiteral(text: name.asIdentifier.text, tokenFlags: .none), from: name)
        } else {
            name = reparse(name)
        }
        let question = makeQuestionIfOptional(tag)
        let type = source.typeExpression.exists ? reparseTypeLiteral(source.typeExpression.asJSDocTypeExpression.type) : .none
        let property = factory.makePropertySignatureDeclaration(modifiers: .none, name: name, postfixToken: question, type: type,
                                                                initializer: .none)
        finishReparsed(property, like: tag)
        reparseComment(of: tag, for: property)
        return property
    }

    /// The type parameters of all `@template` tags. If the comment also defines a type, they belong to
    /// that type and not to the function below it.
    mutating func gatherTypeParameters(_ comment: Node, isDefinition: Bool) -> NodeList {
        var parameters: [Node] = []
        var (pos, end) = (-1, -1)
        for tag in comment.asJSDoc.tags {
            if !isDefinition, tag.kind == .jsDocTypedefTag || tag.kind == .jsDocCallbackTag { return .none }
            guard tag.kind == .jsDocTemplateTag else { continue }
            if pos < 0 { pos = tag.pos }
            end = tag.end
            let template = tag.asJSDocTemplateTag
            for (index, parameter) in template.typeParameters.enumerated() {
                // A constraint only applies to the first name after it.
                let constraint = index == 0 ? template.constraint : .none
                parameters.append(constraint.exists ? reparseTypeParameter(parameter, constraint) : reparse(parameter))
            }
        }
        return parameters.isEmpty ? .none : factory.makeList(parameters, pos: pos, end: end)
    }

    private mutating func reparseTypeParameter(_ parameter: Node, _ constraint: Node) -> Node {
        let source = parameter.asTypeParameterDeclaration
        let modifiers = factory.deepClone(source.modifiers)
        for modifier in modifiers { modifier.flags |= .reparsed }
        let name = reparse(requireIdentifier(source.name))
        let type = reparseType(constraint)
        let defaultType = reparse(source.defaultType)
        let result = factory.makeTypeParameterDeclaration(modifiers: modifiers, name: name, constraint: type, expression: .none,
                                                          defaultType: defaultType)
        finishReparsed(result, like: parameter)
        return result
    }
}

extension Text {
    var isValidIdentifier: Bool {
        var isFirst = true
        for scalar in string.unicodeScalars {
            let char = Char(unicodeScalarLiteral: scalar)
            guard isFirst ? char.isIdentifierStart : char.isIdentifierPart else { return false }
            isFirst = false
        }
        return !isFirst
    }
}
