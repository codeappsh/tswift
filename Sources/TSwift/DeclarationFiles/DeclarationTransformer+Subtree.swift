extension DeclarationTransformer {
    func visitDeclarationSubtree(_ input: Node) -> Node {
        if shouldStripInternal(input) {
            return .none
        }
        if isDeclaration(input) {
            if isDeclarationAndNotVisible(context, resolver, input) {
                return .none
            }
            if hasDynamicName(input) {
                if state.isolatedDeclarations {
                    // Classes and object literals usually elide properties with computed names that are not of a literal type
                    // In isolated declarations TSC needs to error on these as we don't know the type in a DTE.
                    if !resolver.isDefinitelyReferenceToGlobalSymbolObject(input.name.expression) {
                        if input.parent.kind == .classDeclaration || input.parent.kind == .objectLiteralExpression {
                            state.report(input, .computed_property_names_on_class_or_object_literals_cannot_be_inferred_with_isolatedDeclarations)
                            return .none
                        } else if (input.parent.kind == .interfaceDeclaration || input.parent.kind == .typeLiteral) && !isEntityNameExpression(input.name.expression) {
                            // Type declarations just need to double-check that the input computed name is an entity name expression
                            state.report(input, .computed_properties_must_be_number_or_string_literals_variables_or_dotted_expressions_with_isolatedDeclarations)
                            return .none
                        }
                    }
                } else if !resolver.isLateBound(context.parseNode(input)) || !isEntityNameExpression(input.name.expression) {
                    return .none
                }
            }
        }
        // Elide implementation signatures from overload sets
        if input.isFunctionLike && resolver.isImplementationOfOverload(input) {
            return .none
        }
        if input.kind == .semicolonClassElement {
            return .none
        }
        if input.kind == .heritageClause && (input.asHeritageClause.types.nodes.isEmpty || (input.asHeritageClause.types.nodes.count == 1 && input.asHeritageClause.types.nodes[0].isMissing)) {
            return .none
        }
        let previousEnclosingDeclaration = enclosingDeclaration
        if isEnclosingDeclaration(input) {
            enclosingDeclaration = input
        }
        let canProduceDiagnostic = canProduceDiagnostics(input)
        let savedDiag = setupDiagnosticContext(input)
        defer { restoreDiagnosticContext(savedDiag) }
        var result: Node = .none
        switch input.kind {
        case .mappedType:
            result = transformMappedTypeNode(input.asMappedTypeNode)
        case .heritageClause:
            result = transformHeritageClause(input.asHeritageClause)
        case .methodSignature:
            result = transformMethodSignatureDeclaration(input.asMethodSignatureDeclaration)
        case .methodDeclaration:
            result = transformMethodDeclaration(input.asMethodDeclaration)
        case .constructSignature:
            result = transformConstructSignatureDeclaration(input.asConstructSignatureDeclaration)
        case .constructor:
            result = transformConstructorDeclaration(input.asConstructorDeclaration)
        case .getAccessor:
            result = transformGetAccesorDeclaration(input.asGetAccessorDeclaration)
        case .setAccessor:
            result = transformSetAccessorDeclaration(input.asSetAccessorDeclaration)
        case .propertyDeclaration:
            result = transformPropertyDeclaration(input.asPropertyDeclaration)
        case .propertySignature:
            result = transformPropertySignatureDeclaration(input.asPropertySignatureDeclaration)
        case .callSignature:
            result = transformCallSignatureDeclaration(input.asCallSignatureDeclaration)
        case .indexSignature:
            result = transformIndexSignatureDeclaration(input.asIndexSignatureDeclaration)
        case .variableDeclaration:
            result = transformVariableDeclaration(input.asVariableDeclaration)
        case .typeParameter:
            result = transformTypeParameterDeclaration(input.asTypeParameterDeclaration)
        case .expressionWithTypeArguments:
            result = transformExpressionWithTypeArguments(input.asExpressionWithTypeArguments)
        case .typeReference:
            result = transformTypeReference(input.asTypeReferenceNode)
        case .conditionalType:
            result = transformConditionalTypeNode(input.asConditionalTypeNode)
        case .functionType:
            result = transformFunctionTypeNode(input.asFunctionTypeNode)
        case .constructorType:
            result = transformConstructorTypeNode(input.asConstructorTypeNode)
        case .importType:
            result = transformImportTypeNode(input.asImportTypeNode)
        case .typeQuery:
            checkEntityNameVisibility(input.asTypeQueryNode.exprName, enclosingDeclaration)
            result = visitor.visitEachChild(input)
        case .qualifiedName:
            if input.asQualifiedName.right.kind == .privateIdentifier {
                state.report(input, .declaration_emit_elides_private_members_but_0_refers_to_a_private_member_Write_an_explicit_type_here, [.string(input.asQualifiedName.right.text)])
            }
            result = visitor.visitEachChild(input)
        case .tupleType:
            result = visitor.visitEachChild(input)
            if result.exists && isOnOneLine(input) { context.addEmitFlags(result, .singleLine) }
        case .jsDocTypeExpression:
            result = transformJSDocTypeExpression(input.asJSDocTypeExpression)
        case .jsDocTypeLiteral:
            result = transformJSDocTypeLiteral(input.asJSDocTypeLiteral)
        case .jsDocPropertyTag:
            result = transformJSDocPropertyTag(input.asJSDocParameterOrPropertyTag)
        case .jsDocAllType:
            result = transformJSDocAllType(input.asJSDocAllType)
        case .jsDocNullableType:
            result = transformJSDocNullableType(input.asJSDocNullableType)
        case .jsDocNonNullableType:
            result = transformJSDocNonNullableType(input.asJSDocNonNullableType)
        case .jsDocOptionalType:
            result = transformJSDocOptionalType(input.asJSDocOptionalType)
        case .jsDocVariadicType:
            result = transformJSDocVariadicType(input.asJSDocVariadicType)
        default:
            result = visitor.visitEachChild(input)
        }
        if result.exists && canProduceDiagnostic && hasDynamicName(input) {
            checkName(input)
        }
        enclosingDeclaration = previousEnclosingDeclaration
        return result
    }
}
