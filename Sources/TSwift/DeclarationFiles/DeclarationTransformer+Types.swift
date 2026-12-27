extension DeclarationTransformer {
    func transformMappedTypeNode(_ input: MappedTypeNode) -> Node {
        // handle missing template type nodes, since the printer does not
        var typeNode: Node = .none
        if input.type.isNone {
            typeNode = f.makeKeywordTypeNode(.anyKeyword)
        } else {
            typeNode = visitor.visitNode(input.type)
        }
        return context.update(input) { $0.typeParameter = visitor.visitNode(input.typeParameter); $0.nameType = visitor.visitNode(input.nameType); $0.type = typeNode; $0.members = .none }
    }

    func transformHeritageClause(_ clause: HeritageClause) -> Node {
        let retainedClauses = clause.types.nodes.filtered({ (t: Node) -> Bool in
            let name = getHeritageClauseElementName(t)
            return isEntityName(name) || isEntityNameExpression(name) || (clause.token == .extendsKeyword && t.kind == .expressionWithTypeArguments && t.expression.kind == .nullKeyword)
        })
        if retainedClauses.isEmpty {
            return .none  // elide empty clause
        }
        if retainedClauses.count == clause.types.nodes.count {
            return visitor.visitEachChild(clause.node)
        }
        return context.update(clause) { $0.types = visitor.visitNodes(f.makeNodeList(retainedClauses)) }
    }

    func transformImportTypeNode(_ input: ImportTypeNode) -> Node {
        if !isLiteralImportTypeNode(input.node) {
            return input.node
        }
        return context.update(input) { $0.argument = context.update(input.argument.asLiteralTypeNode) { $0.literal = rewriteModuleSpecifier(input.node, input.argument.asLiteralTypeNode.literal) }; $0.typeArguments = visitor.visitNodes(input.typeArguments) }
    }

    func transformConstructorTypeNode(_ input: ConstructorTypeNode) -> Node {
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = visitor.visitNodes(input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = visitor.visitNode(input.type) }
    }

    func transformFunctionTypeNode(_ input: FunctionTypeNode) -> Node {
        return context.update(input) { $0.typeParameters = visitor.visitNodes(input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = visitor.visitNode(input.type) }
    }

    func transformConditionalTypeNode(_ input: ConditionalTypeNode) -> Node {
        let checkType = visitor.visitNode(input.checkType)
        let extendsType = visitor.visitNode(input.extendsType)
        let oldEnclosingDecl = enclosingDeclaration
        enclosingDeclaration = input.trueType
        let trueType = visitor.visitNode(input.trueType)
        enclosingDeclaration = oldEnclosingDecl
        let falseType = visitor.visitNode(input.falseType)
        return context.update(input) { $0.checkType = checkType; $0.extendsType = extendsType; $0.trueType = trueType; $0.falseType = falseType }
    }

    func transformTypeReference(_ input: TypeReferenceNode) -> Node {
        checkEntityNameVisibility(input.typeName, enclosingDeclaration)
        return visitor.visitEachChild(input.node)
    }

    func transformExpressionWithTypeArguments(_ input: ExpressionWithTypeArguments) -> Node {
        if isEntityName(input.expression) || isEntityNameExpression(input.expression) {
            checkEntityNameVisibility(input.expression, enclosingDeclaration)
        }
        return visitor.visitEachChild(input.node)
    }

    func transformTypeParameterDeclaration(_ input: TypeParameterDeclaration) -> Node {
        if isPrivateMethodTypeParameter(resolver, input) && (input.defaultType.exists || input.constraint.exists) {
            return context.update(input) { $0.constraint = .none; $0.defaultType = .none }
        }
        return visitor.visitEachChild(input.node)
    }
}
