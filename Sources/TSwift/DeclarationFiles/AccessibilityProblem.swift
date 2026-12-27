/// An error about a symbol that cannot be named.
struct AccessibilityProblem {
    let node: Node
    let message: Message
    /// Named first in the message, if it is there.
    var name: Node = .none
}

extension AccessibilityProblem {
    /// For the name of a declaration.
    init?(ofName node: Node, _ result: SymbolAccessibilityResult) {
        switch node.kind {
        case .setAccessor, .getAccessor: self.init(node, AccessibilityMessages.accessorName(node, result))
        case .methodDeclaration, .methodSignature: self.init(node, AccessibilityMessages.methodName(node, result))
        default: self.init(ofDeclaration: node, result)
        }
    }

    /// For the type of a declaration, or what else is behind its name.
    init?(ofDeclaration node: Node, _ result: SymbolAccessibilityResult) {
        switch node.kind {
        case .setAccessor, .getAccessor:
            guard let message = AccessibilityMessages.accessorType(node, result) else { return nil }
            let name = getNameOfDeclaration(node)
            self.init(node: name, message: message, name: name)
        case .constructSignature, .callSignature, .methodDeclaration, .methodSignature, .functionDeclaration, .indexSignature:
            guard let message = AccessibilityMessages.returnType(node, result) else { return nil }
            let name = getNameOfDeclaration(node)
            self.init(node: name.exists ? name : node, message: message)
        case .parameter:
            let isPrivateProperty = isParameterPropertyDeclaration(node, node.parent) && hasSyntacticModifier(node.parent, .private)
            self.init(node, isPrivateProperty ? AccessibilityMessages.variableType(node, result) : AccessibilityMessages.parameterType(node, result))
        case .typeParameter:
            self.init(node, AccessibilityMessages.typeParameterConstraint(node, result))
        case .expressionWithTypeArguments, .typeReference:
            self.init(ofHeritage: node)
        case .importEqualsDeclaration:
            self.init(node, .import_declaration_0_is_using_private_name_1)
        case .typeAliasDeclaration, .jsTypeAliasDeclaration:
            let message: Message = result.errorModuleName.isEmpty ? .exported_type_alias_0_has_or_is_using_private_name_1
                : .exported_type_alias_0_has_or_is_using_private_name_1_from_module_2
            self.init(node: node.type, message: message, name: node.name)
        case .callExpression:
            // Object.defineProperty(exports, "name", …)
            let name = node.arguments.nodes[1]
            guard let message = AccessibilityMessages.exportedVariable(result) else { return nil }
            self.init(node: name, message: message, name: name)
        default:
            self.init(node, AccessibilityMessages.variableType(node, result))
        }
    }

    private init?(_ node: Node, _ message: Message?) {
        guard let message else { return nil }
        self.init(node: node, message: message, name: getNameOfDeclaration(node))
    }

    /// For what a class or interface extends or implements. That is written in the source, so it always has a name.
    private init(ofHeritage node: Node) {
        let owner = node.parent.parent
        let message: Message
        if owner.kind != .classDeclaration {
            message = .x_extends_clause_of_exported_interface_0_has_or_is_using_private_name_1
        } else if node.parent.kind == .heritageClause && node.parent.asHeritageClause.token == .implementsKeyword {
            message = owner.name.exists ? .implements_clause_of_exported_class_0_has_or_is_using_private_name_1
                : .default_export_of_the_module_has_or_is_using_private_name_0
        } else {
            message = owner.name.exists ? .x_extends_clause_of_exported_class_0_has_or_is_using_private_name_1
                : .x_extends_clause_of_exported_class_has_or_is_using_private_name_0
        }
        self.init(node: node, message: message, name: getNameOfDeclaration(owner))
    }
}
