/// Errors for `isolatedDeclarations`, where every file has to say enough to get its declarations without the checker.
struct IsolatedDeclarationErrors {
    let resolver: DeclarationResolver

    func error(for node: Node) -> Diagnostic {
        let heritageClause = findAncestor(node, { $0.kind == .heritageClause })
        if heritageClause.exists {
            return problem(node, .extends_clause_can_t_contain_an_expression_with_isolatedDeclarations)
        }
        if isPartOfTypeNode(node) || node.kind == .typeQuery {
            return createEntityInTypeNodeError(node)
        }
        if isEntityName(node) || isEntityNameExpression(node) {
            return createEntityInTypeNodeError(node)
        }
        switch node.kind {
        case .getAccessor, .setAccessor:
            return createAccessorTypeError(node)
        case .computedPropertyName, .shorthandPropertyAssignment, .spreadAssignment:
            return createObjectLiteralError(node)
        case .arrayLiteralExpression, .spreadElement:
            return createArrayLiteralError(node)
        case .methodDeclaration, .constructSignature, .functionExpression, .arrowFunction, .functionDeclaration:
            return createReturnTypeError(node)
        case .bindingElement:
            return createBindingElementError(node)
        case .propertyDeclaration, .variableDeclaration:
            return createVariableOrPropertyError(node)
        case .parameter:
            return createParameterError(node)
        case .propertyAssignment:
            return createExpressionError(node.initializer)
        case .classExpression:
            return createClassExpressionError(node)
        default:
            return createExpressionError(node)
        }
    }

    func createParameterError(_ node: Node) -> Diagnostic {
        if node.parent.kind == .setAccessor {
            return createAccessorTypeError(node.parent)
        }
        let addUndefined = resolver.requiresAddingImplicitUndefined(node, .none, .none)
        if !addUndefined && node.initializer.exists {
            return createExpressionError(node.initializer)
        }
        var message: Message? = getErrorByDeclarationKind(node.kind)
        if addUndefined {
            message = .declaration_emit_for_this_parameter_requires_implicitly_adding_undefined_to_its_type_This_is_not_supported_with_isolatedDeclarations
        }
        let diag = problem(node, message)
        let targetStr = getTextOfNode(node.name)
        _ = diag.addRelatedInfo(problem(node, getRelatedSuggestionByDeclarationKind(node.kind), [.string(targetStr)]))
        return diag
    }
}

private func getRelatedSuggestionByDeclarationKind(_ kind: Kind) -> Message? {
    switch kind {
    case .arrowFunction:
        return .add_a_return_type_to_the_function_expression
    case .functionExpression:
        return .add_a_return_type_to_the_function_expression
    case .methodDeclaration:
        return .add_a_return_type_to_the_method
    case .getAccessor:
        return .add_a_return_type_to_the_get_accessor_declaration
    case .setAccessor:
        return .add_a_type_to_parameter_of_the_set_accessor_declaration
    case .functionDeclaration:
        return .add_a_return_type_to_the_function_declaration
    case .constructSignature:
        return .add_a_return_type_to_the_function_declaration
    case .parameter:
        return .add_a_type_annotation_to_the_parameter_0
    case .variableDeclaration:
        return .add_a_type_annotation_to_the_variable_0
    case .propertyDeclaration:
        return .add_a_type_annotation_to_the_property_0
    case .propertySignature:
        return .add_a_type_annotation_to_the_property_0
    case .exportAssignment:
        return .move_the_expression_in_default_export_to_a_variable_and_add_a_type_annotation_to_it
    default:
        return nil
    }
}

private func getErrorByDeclarationKind(_ kind: Kind) -> Message? {
    switch kind {
    case .functionExpression:
        return .function_must_have_an_explicit_return_type_annotation_with_isolatedDeclarations
    case .functionDeclaration:
        return .function_must_have_an_explicit_return_type_annotation_with_isolatedDeclarations
    case .arrowFunction:
        return .function_must_have_an_explicit_return_type_annotation_with_isolatedDeclarations
    case .methodDeclaration:
        return .method_must_have_an_explicit_return_type_annotation_with_isolatedDeclarations
    case .constructSignature:
        return .method_must_have_an_explicit_return_type_annotation_with_isolatedDeclarations
    case .getAccessor:
        return .at_least_one_accessor_must_have_an_explicit_type_annotation_with_isolatedDeclarations
    case .setAccessor:
        return .at_least_one_accessor_must_have_an_explicit_type_annotation_with_isolatedDeclarations
    case .parameter:
        return .parameter_must_have_an_explicit_type_annotation_with_isolatedDeclarations
    case .variableDeclaration:
        return .variable_must_have_an_explicit_type_annotation_with_isolatedDeclarations
    case .propertyDeclaration:
        return .property_must_have_an_explicit_type_annotation_with_isolatedDeclarations
    case .propertySignature:
        return .property_must_have_an_explicit_type_annotation_with_isolatedDeclarations
    case .computedPropertyName:
        return .computed_property_names_on_class_or_object_literals_cannot_be_inferred_with_isolatedDeclarations
    case .spreadAssignment:
        return .objects_that_contain_spread_assignments_can_t_be_inferred_with_isolatedDeclarations
    case .shorthandPropertyAssignment:
        return .objects_that_contain_shorthand_properties_can_t_be_inferred_with_isolatedDeclarations
    case .arrayLiteralExpression:
        return .only_const_arrays_can_be_inferred_with_isolatedDeclarations
    case .exportAssignment:
        return .default_exports_can_t_be_inferred_with_isolatedDeclarations
    case .spreadElement:
        return .arrays_with_spread_elements_can_t_inferred_with_isolatedDeclarations
    default:
        return nil
    }
}

private func isDeclarationEnoughForErrors(_ node: Node) -> Bool {
    return node.kind == .exportAssignment || isStatement(node) || node.kind == .variableDeclaration || node.kind == .propertyDeclaration || node.kind == .parameter
}

private func isFunctionLikeAndNotConstructor(_ node: Node) -> Bool {
    return isFunctionLikeDeclaration(node) && !(node.kind == .constructor)
}

private func findNearestDeclaration(_ node: Node) -> Node {
    let result = findAncestor(node, isDeclarationEnoughForErrors)
    if result.isNone {
        return .none
    }
    if result.kind == .exportAssignment {
        return result
    }
    if result.kind == .returnStatement {
        return findAncestor(result, isFunctionLikeAndNotConstructor)
    }
    if isStatement(result) {
        return .none
    }
    return result
}

private func createEntityInTypeNodeError(_ node: Node) -> Diagnostic {
    let diag = problem(node, .type_containing_private_name_0_can_t_be_used_with_isolatedDeclarations, [.string(getTextOfNode(node))])
    addParentDeclarationRelatedInfo(node, diag)
    return diag
}

private func addParentDeclarationRelatedInfo(_ node: Node, _ diag: Diagnostic) {
    let parentDeclaration = findNearestDeclaration(node)
    if parentDeclaration.isNone {
        return
    }
    var targetStr = Text.none
    if !(parentDeclaration.kind == .exportAssignment) && parentDeclaration.name.exists {
        targetStr = getTextOfNode(parentDeclaration.name)
    }
    _ = diag.addRelatedInfo(problem(parentDeclaration, getRelatedSuggestionByDeclarationKind(parentDeclaration.kind), [.string(targetStr)]))
}

private func createAccessorTypeError(_ node: Node) -> Diagnostic {
    let allDeclarations = getAllAccessorDeclarationsForDeclaration(node, node.symbol.declarationList)
    let getAccessor = allDeclarations.getAccessor
    let setAccessor = allDeclarations.setAccessor
    var targetNode = node
    if node.kind == .setAccessor && !node.parameters.nodes.isEmpty {
        targetNode = node.parameters.nodes[0]
    }
    let diag = problem(targetNode, getErrorByDeclarationKind(node.kind))
    if setAccessor.exists {
        _ = diag.addRelatedInfo(problem(setAccessor.node, getRelatedSuggestionByDeclarationKind(setAccessor.kind)))
    }
    if getAccessor.exists {
        _ = diag.addRelatedInfo(problem(getAccessor.node, getRelatedSuggestionByDeclarationKind(getAccessor.kind)))
    }
    return diag
}

private func createObjectLiteralError(_ node: Node) -> Diagnostic {
    let diag = problem(node, getErrorByDeclarationKind(node.kind))
    addParentDeclarationRelatedInfo(node, diag)
    return diag
}

private func createArrayLiteralError(_ node: Node) -> Diagnostic {
    let diag = problem(node, getErrorByDeclarationKind(node.kind))
    addParentDeclarationRelatedInfo(node, diag)
    return diag
}

private func createReturnTypeError(_ node: Node) -> Diagnostic {
    let diag = problem(node, getErrorByDeclarationKind(node.kind))
    addParentDeclarationRelatedInfo(node, diag)
    _ = diag.addRelatedInfo(problem(node, getRelatedSuggestionByDeclarationKind(node.kind)))
    return diag
}

private func createBindingElementError(_ node: Node) -> Diagnostic {
    return problem(node, .binding_elements_with_initializers_can_t_be_exported_directly_with_isolatedDeclarations)
}

private func createVariableOrPropertyError(_ node: Node) -> Diagnostic {
    let diag = problem(node, getErrorByDeclarationKind(node.kind))
    _ = diag.addRelatedInfo(problem(node, getRelatedSuggestionByDeclarationKind(node.kind), [.string(getTextOfNode(node.name))]))
    return diag
}

private func createExpressionError(_ node: Node) -> Diagnostic {
    return createExpressionErrorEx(node, nil)
}

private func createClassExpressionError(_ node: Node) -> Diagnostic {
    return createExpressionErrorEx(node, .inference_from_class_expressions_is_not_supported_with_isolatedDeclarations)
}

private func isParentForIDDIagnostic(_ node: Node) -> FindAncestorResult {
    if node.kind == .exportAssignment {
        return .true
    }
    if isStatement(node) {
        return .quit
    }
    return toFindAncestorResult(!(node.kind == .parenthesizedExpression) && !isAssertionExpression(node))
}

private func createExpressionErrorEx(_ node: Node, _ diagnosticMessage: Message?) -> Diagnostic {
    var diagnosticMessage: Message? = diagnosticMessage
    let parentDeclaration = findNearestDeclaration(node)
    if parentDeclaration.isNone {
        if diagnosticMessage == nil {
            diagnosticMessage = .expression_type_can_t_be_inferred_with_isolatedDeclarations
        }
        return problem(node, diagnosticMessage)
    }
    var targetStr = Text.none
    if !(parentDeclaration.kind == .exportAssignment) && parentDeclaration.name.exists {
        targetStr = getTextOfNode(parentDeclaration.name)
    }
    let parent = findAncestorOrQuit(node.parent, isParentForIDDIagnostic)
    if parentDeclaration == parent {
        if diagnosticMessage == nil {
            diagnosticMessage = getErrorByDeclarationKind(parentDeclaration.kind)
        }
        let diag = problem(node, diagnosticMessage)
        _ = diag.addRelatedInfo(problem(parentDeclaration, getRelatedSuggestionByDeclarationKind(parentDeclaration.kind), [.string(targetStr)]))
        return diag
    }
    if diagnosticMessage == nil {
        diagnosticMessage = .expression_type_can_t_be_inferred_with_isolatedDeclarations
    }
    let diag = problem(node, diagnosticMessage)
    _ = diag.addRelatedInfo(problem(parentDeclaration, getRelatedSuggestionByDeclarationKind(parentDeclaration.kind), [.string(targetStr)]))
    _ = diag.addRelatedInfo(problem(node, .add_satisfies_and_a_type_assertion_to_this_expression_satisfies_T_as_T_to_make_the_type_explicit))
    return diag
}

private func problem(_ node: Node, _ message: Message?, _ arguments: [LiteralValue] = []) -> Diagnostic {
    newDiagnosticForNode(node, message, arguments)!
}
