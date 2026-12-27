/// Which message says that a symbol cannot be named, by the declaration that needs it.
enum AccessibilityMessages {
    static func accessorName(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        if isStatic(node) {
            return result.choose(
                unnamed: .public_static_property_0_of_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .public_static_property_0_of_exported_class_has_or_is_using_name_1_from_private_module_2,
                other: .public_static_property_0_of_exported_class_has_or_is_using_private_name_1)
        } else if node.parent.kind == .classDeclaration {
            return result.choose(
                unnamed: .public_property_0_of_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .public_property_0_of_exported_class_has_or_is_using_name_1_from_private_module_2,
                other: .public_property_0_of_exported_class_has_or_is_using_private_name_1)
        } else {
            return result.choose(
                module: .property_0_of_exported_interface_has_or_is_using_name_1_from_private_module_2,
                other: .property_0_of_exported_interface_has_or_is_using_private_name_1)
        }
    }

    static func methodName(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        if isStatic(node) {
            return result.choose(
                unnamed: .public_static_method_0_of_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .public_static_method_0_of_exported_class_has_or_is_using_name_1_from_private_module_2,
                other: .public_static_method_0_of_exported_class_has_or_is_using_private_name_1)
        } else if node.parent.kind == .classDeclaration {
            return result.choose(
                unnamed: .public_method_0_of_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .public_method_0_of_exported_class_has_or_is_using_name_1_from_private_module_2,
                other: .public_method_0_of_exported_class_has_or_is_using_private_name_1)
        } else {
            return result.choose(
                module: .method_0_of_exported_interface_has_or_is_using_name_1_from_private_module_2,
                other: .method_0_of_exported_interface_has_or_is_using_private_name_1)
        }
    }

    static func exportedVariable(_ result: SymbolAccessibilityResult) -> Message? {
        result.choose(
            unnamed: .exported_variable_0_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
            module: .exported_variable_0_has_or_is_using_name_1_from_private_module_2,
            other: .exported_variable_0_has_or_is_using_private_name_1)
    }

    static func variableType(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        if node.kind == .variableDeclaration || node.kind == .bindingElement {
            return exportedVariable(result)
            // This check is to ensure we don't report error on constructor parameter property as that error would be reported during parameter emit
            // The only exception here is if the constructor was marked as private. we are not emitting the constructor parameters at all.
        } else if node.kind == .propertyDeclaration || node.kind == .propertyAccessExpression || node.kind == .elementAccessExpression || node.kind == .binaryExpression || node.kind == .propertySignature || (node.kind == .parameter && hasSyntacticModifier(node.parent, .private)) {
            if isStatic(node) {
                return result.choose(
                    unnamed: .public_static_property_0_of_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                    module: .public_static_property_0_of_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .public_static_property_0_of_exported_class_has_or_is_using_private_name_1)
            } else if node.parent.kind == .classDeclaration || node.kind == .parameter {
                return result.choose(
                    unnamed: .public_property_0_of_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                    module: .public_property_0_of_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .public_property_0_of_exported_class_has_or_is_using_private_name_1)
            } else {
                // Interfaces cannot have types that cannot be named
                return result.choose(
                    module: .property_0_of_exported_interface_has_or_is_using_name_1_from_private_module_2,
                    other: .property_0_of_exported_interface_has_or_is_using_private_name_1)
            }
        }
        return nil
    }

    static func accessorType(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        if node.kind == .setAccessor {
            // Getters can infer the return type from the returned expression, but setters cannot, so the
            // "_from_external_module_1_but_cannot_be_named" case cannot occur.
            if isStatic(node) {
                return result.choose(
                    module: .parameter_type_of_public_static_setter_0_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .parameter_type_of_public_static_setter_0_from_exported_class_has_or_is_using_private_name_1)
            } else {
                return result.choose(
                    module: .parameter_type_of_public_setter_0_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .parameter_type_of_public_setter_0_from_exported_class_has_or_is_using_private_name_1)
            }
        } else {
            if isStatic(node) {
                return result.choose(
                    unnamed: .return_type_of_public_static_getter_0_from_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                    module: .return_type_of_public_static_getter_0_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .return_type_of_public_static_getter_0_from_exported_class_has_or_is_using_private_name_1)
            } else {
                return result.choose(
                    unnamed: .return_type_of_public_getter_0_from_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                    module: .return_type_of_public_getter_0_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .return_type_of_public_getter_0_from_exported_class_has_or_is_using_private_name_1)
            }
        }
    }

    static func returnType(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        switch node.kind {
        case .constructSignature:
            // Interfaces cannot have return types that cannot be named
            return result.choose(
                module: .return_type_of_constructor_signature_from_exported_interface_has_or_is_using_name_0_from_private_module_1,
                other: .return_type_of_constructor_signature_from_exported_interface_has_or_is_using_private_name_0)
        case .callSignature:
            // Interfaces cannot have return types that cannot be named
            return result.choose(
                module: .return_type_of_call_signature_from_exported_interface_has_or_is_using_name_0_from_private_module_1,
                other: .return_type_of_call_signature_from_exported_interface_has_or_is_using_private_name_0)
        case .indexSignature:
            // Interfaces cannot have return types that cannot be named
            return result.choose(
                module: .return_type_of_index_signature_from_exported_interface_has_or_is_using_name_0_from_private_module_1,
                other: .return_type_of_index_signature_from_exported_interface_has_or_is_using_private_name_0)
        case .methodDeclaration, .methodSignature:
            if isStatic(node) {
                return result.choose(
                    unnamed: .return_type_of_public_static_method_from_exported_class_has_or_is_using_name_0_from_external_module_1_but_cannot_be_named,
                    module: .return_type_of_public_static_method_from_exported_class_has_or_is_using_name_0_from_private_module_1,
                    other: .return_type_of_public_static_method_from_exported_class_has_or_is_using_private_name_0)
            } else if node.parent.kind == .classDeclaration {
                return result.choose(
                    unnamed: .return_type_of_public_method_from_exported_class_has_or_is_using_name_0_from_external_module_1_but_cannot_be_named,
                    module: .return_type_of_public_method_from_exported_class_has_or_is_using_name_0_from_private_module_1,
                    other: .return_type_of_public_method_from_exported_class_has_or_is_using_private_name_0)
            } else {
                // Interfaces cannot have return types that cannot be named
                return result.choose(
                    module: .return_type_of_method_from_exported_interface_has_or_is_using_name_0_from_private_module_1,
                    other: .return_type_of_method_from_exported_interface_has_or_is_using_private_name_0)
            }
        case .functionDeclaration:
            return result.choose(
                unnamed: .return_type_of_exported_function_has_or_is_using_name_0_from_external_module_1_but_cannot_be_named,
                module: .return_type_of_exported_function_has_or_is_using_name_0_from_private_module_1,
                other: .return_type_of_exported_function_has_or_is_using_private_name_0)
        default:
            fatalError("This is unknown kind for signature: \(node.kind.text)")
        }
    }

    static func parameterType(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        switch node.parent.kind {
        case .constructor:
            return result.choose(
                unnamed: .parameter_0_of_constructor_from_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .parameter_0_of_constructor_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                other: .parameter_0_of_constructor_from_exported_class_has_or_is_using_private_name_1)
        case .constructSignature, .constructorType:
            // Interfaces cannot have parameter types that cannot be named
            return result.choose(
                module: .parameter_0_of_constructor_signature_from_exported_interface_has_or_is_using_name_1_from_private_module_2,
                other: .parameter_0_of_constructor_signature_from_exported_interface_has_or_is_using_private_name_1)
        case .callSignature:
            // Interfaces cannot have parameter types that cannot be named
            return result.choose(
                module: .parameter_0_of_call_signature_from_exported_interface_has_or_is_using_name_1_from_private_module_2,
                other: .parameter_0_of_call_signature_from_exported_interface_has_or_is_using_private_name_1)
        case .indexSignature:
            // Interfaces cannot have parameter types that cannot be named
            return result.choose(
                module: .parameter_0_of_index_signature_from_exported_interface_has_or_is_using_name_1_from_private_module_2,
                other: .parameter_0_of_index_signature_from_exported_interface_has_or_is_using_private_name_1)
        case .methodDeclaration, .methodSignature:
            if isStatic(node.parent) {
                return result.choose(
                    unnamed: .parameter_0_of_public_static_method_from_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                    module: .parameter_0_of_public_static_method_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .parameter_0_of_public_static_method_from_exported_class_has_or_is_using_private_name_1)
            } else if node.parent.parent.kind == .classDeclaration {
                return result.choose(
                    unnamed: .parameter_0_of_public_method_from_exported_class_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                    module: .parameter_0_of_public_method_from_exported_class_has_or_is_using_name_1_from_private_module_2,
                    other: .parameter_0_of_public_method_from_exported_class_has_or_is_using_private_name_1)
            } else {
                // Interfaces cannot have parameter types that cannot be named
                return result.choose(
                    module: .parameter_0_of_method_from_exported_interface_has_or_is_using_name_1_from_private_module_2,
                    other: .parameter_0_of_method_from_exported_interface_has_or_is_using_private_name_1)
            }
        case .functionDeclaration, .functionType, .arrowFunction, .functionExpression:
            return result.choose(
                unnamed: .parameter_0_of_exported_function_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .parameter_0_of_exported_function_has_or_is_using_name_1_from_private_module_2,
                other: .parameter_0_of_exported_function_has_or_is_using_private_name_1)
        case .setAccessor, .getAccessor:
            return result.choose(
                unnamed: .parameter_0_of_accessor_has_or_is_using_name_1_from_external_module_2_but_cannot_be_named,
                module: .parameter_0_of_accessor_has_or_is_using_name_1_from_private_module_2,
                other: .parameter_0_of_accessor_has_or_is_using_private_name_1)
        default:
            fatalError("Unknown parent for parameter: \(node.parent.kind.text)")
        }
    }

    static func typeParameterConstraint(_ node: Node, _ result: SymbolAccessibilityResult) -> Message? {
        // Type parameter constraints are named by user so we should always be able to name it
        switch node.parent.kind {
        case .classDeclaration:
            return .type_parameter_0_of_exported_class_has_or_is_using_private_name_1
        case .interfaceDeclaration:
            return .type_parameter_0_of_exported_interface_has_or_is_using_private_name_1
        case .mappedType:
            return .type_parameter_0_of_exported_mapped_object_type_is_using_private_name_1
        case .constructorType, .constructSignature:
            return .type_parameter_0_of_constructor_signature_from_exported_interface_has_or_is_using_private_name_1
        case .callSignature:
            return .type_parameter_0_of_call_signature_from_exported_interface_has_or_is_using_private_name_1
        case .methodDeclaration, .methodSignature:
            if isStatic(node.parent) {
                return .type_parameter_0_of_public_static_method_from_exported_class_has_or_is_using_private_name_1
            } else if node.parent.parent.kind == .classDeclaration {
                return .type_parameter_0_of_public_method_from_exported_class_has_or_is_using_private_name_1
            } else {
                return .type_parameter_0_of_method_from_exported_interface_has_or_is_using_private_name_1
            }
        case .functionType, .functionDeclaration:
            return .type_parameter_0_of_exported_function_has_or_is_using_private_name_1
        case .inferType:
            return .extends_clause_for_inferred_type_0_has_or_is_using_private_name_1
        case .typeAliasDeclaration, .jsTypeAliasDeclaration:
            return .type_parameter_0_of_exported_type_alias_has_or_is_using_private_name_1
        default:
            fatalError("This is unknown parent for type parameter: \(node.parent.kind.text)")
        }
    }
}

extension SymbolAccessibilityResult {
    /// Messages differ in whether the symbol is in a module, and whether that module has a name.
    fileprivate func choose(unnamed: Message? = nil, module: Message, other: Message) -> Message {
        if errorModuleName.isEmpty { return other }
        if let unnamed, accessibility == .cannotBeNamed { return unnamed }
        return module
    }
}
