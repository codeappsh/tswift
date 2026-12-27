extension DeclarationTracker {
    func reportCyclicStructureError() {
        let location = errorLocation()
        if location.exists {
            state.report(location, .the_inferred_type_of_0_references_a_type_with_a_cyclic_structure_which_cannot_be_trivially_serialized_A_type_annotation_is_necessary, [.string(errorDeclarationNameWithFallback())])
        }
    }

    func reportInaccessibleThisError() {
        let location = errorLocation()
        if location.exists {
            state.report(location, .the_inferred_type_of_0_references_an_inaccessible_1_type_A_type_annotation_is_necessary, [.string(errorDeclarationNameWithFallback()), .string(Text("this"))])
        }
    }

    func reportInaccessibleUniqueSymbolError() {
        let location = errorLocation()
        if location.exists {
            state.report(location, .the_inferred_type_of_0_references_an_inaccessible_1_type_A_type_annotation_is_necessary, [.string(errorDeclarationNameWithFallback()), .string(Text("unique symbol"))])
        }
    }

    func isBoundExpando(_ node: Node) -> Bool {
        if !(isExpandoPropertyDeclaration(node) && node.asBinaryExpression.left.kind == .propertyAccessExpression) {
            return false
        }
        // Match transformExpandoAssignment: only an assignment rooted at an identifier (`f.x = ...`) can bind an expando
        // property; `this.x = ...`, `super.x = ...`, `f().x = ...` and the like have no referenced declaration.
        let ns = getLeftmostAccessExpression(node.asBinaryExpression.left)
        if !(ns.kind == .identifier) {
            return false
        }
        let ref = resolver.getReferencedValueDeclarationUnsafe(ns)
        if ref.isNone {
            return false
        }
        return resolver.isExpandoFunctionDeclaration(ref)
    }

    func isChildOfBoundExpando(_ node: Node) -> Bool {
        return findAncestorOrQuit(node, { (n: Node) -> FindAncestorResult in
            if n.kind == .sourceFile || n.kind == .block {
                return .quit
            }
            return toFindAncestorResult(isBoundExpando(n))
        }).exists
    }

    func reportInferenceFallback(_ node: Node) {
        if !state.isolatedDeclarations {
            return
        }
        if node.sourceFile != state.file {
            return  // Nested error on a declaration in another file - ignore, will be reemitted if file is in the output file set
        }
        if resolver.isExpandoFunctionDeclaration(node) {
            reportExpandoFunctionErrors(node)
        }
        if !isChildOfBoundExpando(node) {
            state.diagnostics.append(IsolatedDeclarationErrors(resolver: resolver).error(for: node))
        }
    }

    func reportLikelyUnsafeImportRequiredError(_ specifier: Text, _ symbolName: Text) {
        let location = errorLocation()
        if location.exists {
            if !symbolName.isEmpty {
                state.report(location, .the_inferred_type_of_0_cannot_be_named_without_a_reference_to_2_from_1_This_is_likely_not_portable_A_type_annotation_is_necessary, [.string(errorDeclarationNameWithFallback()), .string(specifier), .string(symbolName)])
            } else {
                state.report(location, .the_inferred_type_of_0_cannot_be_named_without_a_reference_to_1_This_is_likely_not_portable_A_type_annotation_is_necessary, [.string(errorDeclarationNameWithFallback()), .string(specifier)])
            }
        }
    }

    func reportNonSerializableProperty(_ propertyName: Text) {
        let location = errorLocation()
        if location.exists {
            state.report(location, .the_type_of_this_node_cannot_be_serialized_because_its_property_0_cannot_be_serialized, [.string(propertyName)])
        }
    }

    func reportNonlocalAugmentation(_ containingFile: SourceFileNode, _ parentSymbol: Symbol, _ augmentingSymbol: Symbol) {
        let primaryDeclaration = parentSymbol.declarationList.find({ d in d.sourceFile == containingFile })
        let augmentingDeclarations = augmentingSymbol.declarationList.filtered({ d in d.sourceFile != containingFile })
        if primaryDeclaration.exists && !augmentingDeclarations.isEmpty {
            for augmentations in augmentingDeclarations {
                let diag: Diagnostic! = newDiagnosticForNode(augmentations, .declaration_augments_declaration_in_another_file_This_cannot_be_serialized)
                let related: Diagnostic! = newDiagnosticForNode(primaryDeclaration, .this_is_the_declaration_being_augmented_Consider_moving_the_augmenting_declaration_into_the_same_file)
                diag.addRelatedInfo(related)
                state.diagnostics.append(diag)
            }
        }
    }

    func reportPrivateInBaseOfClassExpression(_ propertyName: Text) {
        let location = errorLocation()
        if location.exists {
            let diag: Diagnostic! = newDiagnosticForNode(location, .property_0_of_exported_anonymous_class_type_may_not_be_private_or_protected, [.string(propertyName)])
            if location.parent.kind == .variableDeclaration {
                let related: Diagnostic! = newDiagnosticForNode(location, .add_a_type_annotation_to_the_variable_0, [.string(errorDeclarationNameWithFallback())])
                diag.addRelatedInfo(related)
            }
            state.diagnostics.append(diag)
        }
    }

    func reportTruncationError() {
        let location = errorLocation()
        if location.exists {
            state.report(location, .the_inferred_type_of_this_node_exceeds_the_maximum_length_the_compiler_will_serialize_An_explicit_type_annotation_is_needed)
        }
    }

    func errorLocation() -> Node {
        var location = state.errorNameNode
        if location.isNone {
            location = errorFallbackNode
        }
        return location
    }

    func errorDeclarationNameWithFallback() -> Text {
        if state.errorNameNode.exists {
            return declarationNameToString(state.errorNameNode)
        }
        if errorFallbackNode.exists && getNameOfDeclaration(errorFallbackNode).exists {
            return declarationNameToString(getNameOfDeclaration(errorFallbackNode))
        }
        if errorFallbackNode.exists && errorFallbackNode.kind == .exportAssignment {
            if errorFallbackNode.asExportAssignment.isExportEquals {
                return Text("export=")
            }
            return Text("default")
        }
        return Text("(Missing)")  // same fallback declarationNameToString uses when node is zero-width (ie, nameless)
    }

    /// Properties that are assigned to a function have no declaration that could be copied.
    func reportExpandoFunctionErrors(_ node: Node) {
        guard state.isolatedDeclarations else { return }
        for property in resolver.getPropertiesOfContainerFunction(node) where isExpandoPropertyDeclaration(property.valueDeclaration) {
            let declaration = property.valueDeclaration
            state.report(
                declaration.kind == .binaryExpression ? declaration.asBinaryExpression.left : declaration,
                .assigning_properties_to_functions_without_declaring_them_is_not_supported_with_isolatedDeclarations_Add_an_explicit_declaration_for_the_properties_assigned_to_this_function)
        }
    }
}
