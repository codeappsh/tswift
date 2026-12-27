extension DeclarationTransformer {
    func transformJSDocTypeExpression(_ input: JSDocTypeExpression) -> Node {
        return visitor.visitNode(input.type)
    }

    func transformJSDocTypeLiteral(_ input: JSDocTypeLiteral) -> Node {
        let members = visitor.visitSlice(input.jsDocPropertyTags.nodes)
        let replacement = f.makeTypeLiteralNode(members: f.makeNodeList(members))
        context.setOriginal(replacement, input.node)
        return replacement
    }

    func transformJSDocPropertyTag(_ input: JSDocParameterOrPropertyTag) -> Node {
        let replacement = f.makePropertySignatureDeclaration(modifiers: .none, name: visitor.visitNode(input.tagName), postfixToken: .none, type: visitor.visitNode(input.typeExpression), initializer: .none)
        context.setOriginal(replacement, input.node)
        return replacement
    }

    func transformJSDocAllType(_ input: JSDocAllType) -> Node {
        let replacement = f.makeKeywordTypeNode(.anyKeyword)
        context.setOriginal(replacement, input.node)
        return replacement
    }

    func transformJSDocNullableType(_ input: JSDocNullableType) -> Node {
        let replacement = f.makeUnionTypeNode(types: f.makeNodeList(.of(visitor.visitNode(input.type), f.makeLiteralTypeNode(literal: f.makeKeywordExpression(.nullKeyword)))))
        context.setOriginal(replacement, input.node)
        return replacement
    }

    func transformJSDocNonNullableType(_ input: JSDocNonNullableType) -> Node {
        return visitor.visitNode(input.type)
    }

    func transformJSDocVariadicType(_ input: JSDocVariadicType) -> Node {
        let replacement = f.makeArrayTypeNode(elementType: visitor.visitNode(input.type))
        context.setOriginal(replacement, input.node)
        return replacement
    }

    func transformJSDocOptionalType(_ input: JSDocOptionalType) -> Node {
        let replacement = f.makeUnionTypeNode(types: f.makeNodeList(.of(visitor.visitNode(input.type), f.makeKeywordTypeNode(.undefinedKeyword))))
        context.setOriginal(replacement, input.node)
        return replacement
    }
}
