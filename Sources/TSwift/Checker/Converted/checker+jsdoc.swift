extension Checker {
    func checkUnmatchedJSDocParameters(_ node: Node) {
        var jsdocParameters: Slice<Node> = .none
        for tag in getAllJSDocTags(node) {
            if tag.kind == .jsDocParameterTag {
                let name = tag.asJSDocParameterOrPropertyTag.name
                if name.kind == .identifier && name.text.isEmpty {
                    continue
                }
                jsdocParameters.append(tag)
            }
        }
        if jsdocParameters.isEmpty {
            return
        }
        let isJs = node.isInJavaScriptFile
        let parameters = HandleSet<Text>.make()
        let excludedParameters = HandleSet<Int>.make()
        for (i, param) in node.parameters.nodes.enumerated() {
            let name = param.asParameterDeclaration.name
            if name.kind == .identifier {
                parameters.insert(name.text)
            }
            if isBindingPattern(name) {
                excludedParameters.insert(i)
            }
        }
        if containsArgumentsReference(node) {
            if isJs {
                let lastJSDocParamIndex = jsdocParameters.count - 1
                let lastJSDocParam = jsdocParameters[lastJSDocParamIndex].asJSDocParameterOrPropertyTag
                if lastJSDocParam.isNone || !(lastJSDocParam.name.kind == .identifier) {
                    return
                }
                if excludedParameters.contains(lastJSDocParamIndex) || parameters.contains(lastJSDocParam.name.text) {
                    return
                }
                if lastJSDocParam.typeExpression.isNone || lastJSDocParam.typeExpression.type.isNone {
                    return
                }
                if isArrayType(getTypeFromTypeNode(lastJSDocParam.typeExpression.type)) {
                    return
                }
                error(lastJSDocParam.name, .jSDoc_param_tag_has_name_0_but_there_is_no_parameter_with_that_name_It_would_match_arguments_if_it_had_an_array_type, [.string(lastJSDocParam.name.text)])
            }
        } else {
            for (index, tag) in jsdocParameters.enumerated() {
                let name = tag.asJSDocParameterOrPropertyTag.name
                let isNameFirst = tag.asJSDocParameterOrPropertyTag.isNameFirst
                if excludedParameters.contains(index) || (name.kind == .identifier && parameters.contains(name.text)) {
                    continue
                }
                if name.kind == .qualifiedName {
                    if isJs {
                        error(name, .qualified_name_0_is_not_allowed_without_a_leading_param_object_1, [.string(entityNameToString(name)), .string(entityNameToString(name.asQualifiedName.left))])
                    }
                } else {
                    if !isNameFirst {
                        errorOrSuggestion(isJs, name, .jSDoc_param_tag_has_name_0_but_there_is_no_parameter_with_that_name, [.string(name.text)])
                    }
                }
            }
        }
    }

    func checkJSDocAugmentsTagMatchesExtends(_ node: Node, _ baseTypeNode: Node, _ baseType: Type) {
        if !node.isInJavaScriptFile {
            return
        }
        let file = node.sourceFile
        for j in node.eagerJSDoc(file) {
            if j.asJSDoc.tags.isNone {
                continue
            }
            for tag in j.asJSDoc.tags.nodes {
                if tag.kind != .jsDocAugmentsTag {
                    continue
                }
                let sourceTypeNode = tag.className
                let sourceType = getTypeFromTypeNode(sourceTypeNode)
                let sourceName = getLastIdentifierOfEntityName(sourceTypeNode.asTypeReferenceNode.typeName)
                if isEntityNameExpression(baseTypeNode.expression) {
                    if isTypeIdenticalTo(sourceType, baseType) {
                        continue
                    }
                    let targetName = getIdentifierFromEntityNameExpression(baseTypeNode.expression)
                    if targetName.exists && sourceName.exists {
                        error(sourceName, .jSDoc_0_1_does_not_match_the_extends_2_clause, [.string(tag.tagName.text), .string(sourceName.text), .string(targetName.text)])
                    }
                } else if sourceName.exists && !isTypeAssignableTo(baseType, sourceType) {
                    error(sourceName, .jSDoc_0_1_does_not_match_the_extends_2_clause, [.string(tag.tagName.text), .string(sourceName.text), .string(getTextOfNode(baseTypeNode.expression))])
                }
            }
        }
    }
}

func getAllJSDocTags(_ node: Node) -> Slice<Node> {
    if !node.flags.has(.jsDoc) {
        var current = node
        while current.exists {
            defer { current = getNextJSDocCommentLocation(current) }
            let jsdocs = current.jsDoc(.none)
            if jsdocs.isEmpty {
                continue
            }
            let lastJSDoc = jsdocs[jsdocs.count - 1].asJSDoc
            if lastJSDoc.tags.exists {
                return lastJSDoc.tags.nodes
            }
        }
    }
    return .none
}
