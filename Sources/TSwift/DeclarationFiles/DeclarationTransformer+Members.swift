extension DeclarationTransformer {
    func transformIndexSignatureDeclaration(_ input: IndexSignatureDeclaration) -> Node {
        var t = visitor.visitNode(input.type)
        if t.isNone {
            t = f.makeKeywordTypeNode(.anyKeyword)
        }
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.parameters = updateParamList(input.node, input.parameters); $0.type = t }
    }

    func transformCallSignatureDeclaration(_ input: CallSignatureDeclaration) -> Node {
        return context.update(input) { $0.typeParameters = ensureTypeParams(input.node, input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = ensureType(input.node, false) }
    }

    func transformPropertySignatureDeclaration(_ input: PropertySignatureDeclaration) -> Node {
        if input.name.kind == .privateIdentifier {
            return .none
        }
        let result = context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.type = ensureType(input.node, false); $0.initializer = ensureNoInitializer(input.node) }
        preserveJsDoc(result, input.node)
        return result
    }

    func transformPropertyDeclaration(_ input: PropertyDeclaration) -> Node {
        if input.name.kind == .privateIdentifier {
            return .none
        }
        // Remove definite assignment assertion (!) from declaration files
        var postfixToken = input.postfixToken
        if postfixToken.exists && postfixToken.kind == .exclamationToken {
            postfixToken = .none
        }
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.postfixToken = postfixToken; $0.type = ensureType(input.node, false); $0.initializer = ensureNoInitializer(input.node) }
    }

    func transformSetAccessorDeclaration(_ input: SetAccessorDeclaration) -> Node {
        if input.name.kind == .privateIdentifier {
            return .none
        }
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = .none; $0.parameters = updateAccessorParamList(input.node, !resolver.getEffectiveDeclarationFlags(context.parseNode(input.node), .private).isEmpty); $0.type = .none; $0.fullSignature = .none; $0.body = .none }
    }

    func transformGetAccesorDeclaration(_ input: GetAccessorDeclaration) -> Node {
        if input.name.kind == .privateIdentifier {
            return .none
        }
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = .none; $0.parameters = updateAccessorParamList(input.node, !resolver.getEffectiveDeclarationFlags(context.parseNode(input.node), .private).isEmpty); $0.type = ensureType(input.node, false); $0.fullSignature = .none; $0.body = .none }
    }

    func updateAccessorParamList(_ input: Node, _ isPrivate: Bool) -> NodeList {
        var newParams: Slice<Node> = .none
        if !isPrivate {
            let thisParam = getThisParameter(input)
            if thisParam.exists {
                newParams.append(ensureParameter(thisParam.asParameterDeclaration))
            }
        }
        if input.kind == .setAccessor {
            var valueParam: Node = .none
            if !isPrivate {
                if newParams.count == 1 && input.asSetAccessorDeclaration.parameters.nodes.count >= 2 {
                    valueParam = ensureParameter(input.asSetAccessorDeclaration.parameters.nodes[1].asParameterDeclaration)
                } else if newParams.isEmpty && input.asSetAccessorDeclaration.parameters.nodes.count >= 1 {
                    valueParam = ensureParameter(input.asSetAccessorDeclaration.parameters.nodes[0].asParameterDeclaration)
                }
            }
            if valueParam.isNone {
                // When synthesizing a missing value parameter, emit `value: any` for non-private accessors to match TypeScript's declaration emit behavior.
                var t: Node = .none
                if !isPrivate {
                    t = f.makeKeywordTypeNode(.anyKeyword)
                }
                valueParam = f.makeParameterDeclaration(modifiers: .none, dotDotDotToken: .none, name: f.makeIdentifier(text: Text("value")), questionToken: .none, type: t, initializer: .none)
            }
            newParams.append(valueParam)
        }
        return f.makeNodeList(newParams)
    }

    func transformConstructorDeclaration(_ input: ConstructorDeclaration) -> Node {
        // A constructor declaration may not have a type annotation
        return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = .none; $0.parameters = updateParamList(input.node, input.parameters); $0.type = .none; $0.fullSignature = .none; $0.body = .none }
    }

    func transformConstructSignatureDeclaration(_ input: ConstructSignatureDeclaration) -> Node {
        return context.update(input) { $0.typeParameters = ensureTypeParams(input.node, input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = ensureType(input.node, false) }
    }

    func omitPrivateMethodType(_ input: Node) -> Node {
        if input.symbol.exists && !input.symbol.declarationList.isEmpty && input.symbol.declarationList[0] != input {
            return .none
        }
        var result: Node = .none
        if input.kind == .methodSignature {
            result = f.makePropertySignatureDeclaration(modifiers: ensureModifiers(input), name: input.name, postfixToken: .none, type: .none, initializer: .none)
        } else {
            result = f.makePropertyDeclaration(modifiers: ensureModifiers(input), name: input.name, postfixToken: .none, type: .none, initializer: .none)
        }
        preserveJsDoc(result, input)
        return result
    }

    func transformMethodSignatureDeclaration(_ input: MethodSignatureDeclaration) -> Node {
        if !resolver.getEffectiveDeclarationFlags(context.parseNode(input.node), .private).isEmpty {
            return omitPrivateMethodType(input.node)
        } else if input.name.kind == .privateIdentifier {
            return .none
        } else {
            return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.typeParameters = ensureTypeParams(input.node, input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = ensureType(input.node, false) }
        }
    }

    func transformMethodDeclaration(_ input: MethodDeclaration) -> Node {
        if !resolver.getEffectiveDeclarationFlags(context.parseNode(input.node), .private).isEmpty {
            return omitPrivateMethodType(input.node)
        } else if input.name.kind == .privateIdentifier {
            return .none
        } else {
            return context.update(input) { $0.modifiers = ensureModifiers(input.node); $0.asteriskToken = .none; $0.typeParameters = ensureTypeParams(input.node, input.typeParameters); $0.parameters = updateParamList(input.node, input.parameters); $0.type = ensureType(input.node, false); $0.fullSignature = .none; $0.body = .none }
        }
    }
}
