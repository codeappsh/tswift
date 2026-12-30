extension Checker {
    @discardableResult
    func grammarErrorOnFirstToken(_ node: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Bool {
        let sourceFile = node.sourceFile
        if !hasParseDiagnostics(sourceFile) {
            let span = sourceFile.rangeOfToken(at: node.pos)
            addDiagnostic(newDiagnostic(sourceFile, span, message, args))
            return true
        }
        return false
    }

    @discardableResult
    func grammarErrorAtPos(_ nodeForSourceFile: Node, _ start: Int, _ length: Int, _ message: Message!, _ args: [LiteralValue] = []) -> Bool {
        let sourceFile = nodeForSourceFile.sourceFile
        if !hasParseDiagnostics(sourceFile) {
            addDiagnostic(newDiagnostic(sourceFile, TextRange(start, start + length), message, args))
            return true
        }
        return false
    }

    @discardableResult
    func grammarErrorOnNode(_ node: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Bool {
        let sourceFile = node.sourceFile
        if !hasParseDiagnostics(sourceFile) {
            error(node, message, args)
            return true
        }
        return false
    }

    func grammarErrorOnNodeSkippedOnNoEmit(_ node: Node, _ message: Message!, _ args: [LiteralValue] = []) -> Bool {
        let sourceFile = node.sourceFile
        if !hasParseDiagnostics(sourceFile) {
            let d: Diagnostic! = newDiagnosticForNode(node, message, args)
            d.setSkippedOnNoEmit()
            addDiagnostic(d)
            return true
        }
        return false
    }

    @discardableResult
    func checkGrammarPrivateIdentifierExpression(_ privId: PrivateIdentifier) -> Bool {
        let privIdAsNode = privId.node
        if privId.node.containingClass.isNone {
            return grammarErrorOnNode(privId.node, .private_identifiers_are_not_allowed_outside_class_bodies)
        }
        if !(privId.parent.kind == .forInStatement) {
            if !isExpressionNode(privIdAsNode) {
                return grammarErrorOnNode(privIdAsNode, .private_identifiers_are_only_allowed_in_class_bodies_and_may_only_be_used_as_part_of_a_class_member_declaration_property_access_or_on_the_left_hand_side_of_an_in_expression)
            }
            let isInOperation = privId.parent.kind == .binaryExpression && privId.parent.asBinaryExpression.operatorToken.kind == .inKeyword
            if getSymbolForPrivateIdentifierExpression(privIdAsNode).isNone && !isInOperation {
                return grammarErrorOnNode(privIdAsNode, .cannot_find_name_0, [.string(privId.text)])
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarMappedType(_ node: MappedTypeNode) -> Bool {
        if !node.members.nodes.isEmpty {
            return grammarErrorOnNode(node.members.nodes[0], .a_mapped_type_may_not_declare_properties_or_methods)
        }
        return false
    }

    @discardableResult
    func checkGrammarDecorator(_ decorator: Decorator) -> Bool {
        let sourceFile = decorator.node.sourceFile
        if !hasParseDiagnostics(sourceFile) {
            var node = decorator.expression
            // DecoratorParenthesizedExpression :
            //   `(` Expression `)`
            if node.kind == .parenthesizedExpression {
                return false
            }
            var canHaveCallExpression = true
            var errorNode: Node = .none
            while true {
                // Allow TS syntax such as non-null assertions and instantiation expressions
                if node.kind == .expressionWithTypeArguments || node.kind == .nonNullExpression {
                    node = node.expression
                    continue
                }
                // DecoratorCallExpression :
                //   DecoratorMemberExpression Arguments
                if node.kind == .callExpression {
                    let callExpr = node.asCallExpression
                    if !canHaveCallExpression {
                        errorNode = node
                    }
                    if callExpr.questionDotToken.exists {
                        // Even if we already have an error node, error at the `?.` token since it appears earlier.
                        errorNode = callExpr.questionDotToken
                    }
                    node = callExpr.expression
                    canHaveCallExpression = false
                    continue
                }
                // DecoratorMemberExpression :
                //   IdentifierReference
                //   DecoratorMemberExpression `.` IdentifierName
                //   DecoratorMemberExpression `.` PrivateIdentifier
                if node.kind == .propertyAccessExpression {
                    let propertyAccessExpr = node.asPropertyAccessExpression
                    if propertyAccessExpr.questionDotToken.exists {
                        // Even if we already have an error node, error at the `?.` token since it appears earlier.
                        errorNode = propertyAccessExpr.questionDotToken
                    }
                    node = propertyAccessExpr.expression
                    canHaveCallExpression = false
                    continue
                }
                if !(node.kind == .identifier) {
                    // Even if we already have an error node, error at this node since it appears earlier.
                    errorNode = node
                }
                break
            }
            if errorNode.exists {
                let err: Diagnostic! = error(decorator.expression, .expression_must_be_enclosed_in_parentheses_to_be_used_as_a_decorator)
                err.addRelatedInfo(createDiagnosticForNode(errorNode, .invalid_syntax_in_decorator))
                return true
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarExportDeclaration(_ node: ExportDeclaration) -> Bool {
        if node.isTypeOnly && node.exportClause.exists && node.exportClause.kind == .namedExports {
            return checkGrammarTypeOnlyNamedImportsOrExports(node.exportClause)
        }
        return false
    }

    func checkGrammarModuleElementContext(_ node: Node, _ errorMessage: Message!) -> Bool {
        let isInAppropriateContext = node.parent.kind == .sourceFile || node.parent.kind == .moduleBlock || node.parent.kind == .moduleDeclaration
        if !isInAppropriateContext {
            grammarErrorOnFirstToken(node, errorMessage)
        }
        return !isInAppropriateContext
    }

    @discardableResult
    func checkGrammarModifiers(_ node: Node) -> Bool {
        if node.modifiers.isNone {
            return false
        }
        if reportObviousDecoratorErrors(node) || reportObviousModifierErrors(node) {
            return true
        }
        if isThisParameter(node) {
            return grammarErrorOnFirstToken(node, .neither_decorators_nor_modifiers_may_be_applied_to_this_parameters)
        }
        var blockScopeKind = NodeFlags.none
        if node.kind == .variableStatement {
            blockScopeKind = node.asVariableStatement.declarationList.flags & .blockScoped
        }
        var lastStatic: Node = .none
        var lastDeclare: Node = .none
        var lastAsync: Node = .none
        var lastOverride: Node = .none
        var firstDecorator: Node = .none
        var flags = ModifierFlags.none
        var sawExportBeforeDecorators = false
        // We parse decorators and modifiers in four contiguous chunks:
        // [...leadingDecorators, ...leadingModifiers, ...trailingDecorators, ...trailingModifiers]. It is an error to
        // have both leading and trailing decorators.
        var hasLeadingDecorators = false
        let modifiers = node.modifiers.nodes
        for modifier in modifiers {
            if modifier.kind == .decorator {
                if !nodeCanBeDecorated(legacyDecorators, node, node.parent, node.parent.parent) {
                    if node.kind == .methodDeclaration && !node.body.isPresent {
                        return grammarErrorOnFirstToken(node, .a_decorator_can_only_decorate_a_method_implementation_not_an_overload)
                    } else {
                        return grammarErrorOnFirstToken(node, .decorators_are_not_valid_here)
                    }
                } else if legacyDecorators && (node.kind == .getAccessor || node.kind == .setAccessor) {
                    let accessors = getAllAccessorDeclarationsForDeclaration(node, getSymbolOfDeclaration(node).declarationList)
                    if hasDecorators(accessors.firstAccessor) && node == accessors.secondAccessor {
                        return grammarErrorOnFirstToken(node, .decorators_cannot_be_applied_to_multiple_get_Slashset_accessors_of_the_same_name)
                    }
                }
                // if we've seen any modifiers aside from `export`, `default`, or another decorator, then this is an invalid position
                if !(flags & ~(.exportDefault | .decorator)).isEmpty {
                    return grammarErrorOnNode(modifier, .decorators_are_not_valid_here)
                }
                // if we've already seen leading decorators and leading modifiers, then trailing decorators are an invalid position
                if hasLeadingDecorators && flags.has(.modifier) {
                    if firstDecorator.isNone {
                        fatalError("Expected firstDecorator to be set")
                    }
                    let sourceFile = modifier.sourceFile
                    if !hasParseDiagnostics(sourceFile) {
                        let err: Diagnostic! = error(modifier, .decorators_may_not_appear_after_export_or_export_default_if_they_also_appear_before_export)
                        err.addRelatedInfo(createDiagnosticForNode(firstDecorator, .decorator_used_before_export_here))
                        return true
                    }
                    return false
                }
                flags |= .decorator
                // if we have not yet seen a modifier, then these are leading decorators
                if !flags.has(.modifier) {
                    hasLeadingDecorators = true
                } else if flags.has(.export) {
                    sawExportBeforeDecorators = true
                }
                if firstDecorator.isNone {
                    firstDecorator = modifier
                }
            } else {
                if modifier.kind != .readonlyKeyword {
                    if node.kind == .propertySignature || node.kind == .methodSignature {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_type_member, [.string(Text(modifier.kind.text))])
                    }
                    if node.kind == .indexSignature && (modifier.kind != .staticKeyword || !node.parent.isClassLike) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_an_index_signature, [.string(Text(modifier.kind.text))])
                    }
                }
                if modifier.kind != .inKeyword && modifier.kind != .outKeyword && modifier.kind != .constKeyword {
                    if node.kind == .typeParameter {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_type_parameter, [.string(Text(modifier.kind.text))])
                    }
                }
                switch modifier.kind {
                case .constKeyword:
                    if node.kind != .enumDeclaration && node.kind != .typeParameter {
                        return grammarErrorOnNode(node, .a_class_member_cannot_have_the_0_keyword, [.string(Text(Kind.constKeyword.text))])
                    }
                    let parent = node.parent
                    if node.kind == .typeParameter {
                        if !(isFunctionLikeDeclaration(parent) || parent.isClassLike || parent.kind == .functionType || parent.kind == .constructorType || parent.kind == .callSignature || parent.kind == .constructSignature || parent.kind == .methodSignature) {
                            return grammarErrorOnNode(modifier, .x_0_modifier_can_only_appear_on_a_type_parameter_of_a_function_method_or_class, [.string(Text(modifier.kind.text))])
                        }
                    }
                case .overrideKeyword:
                    // If node.kind === SyntaxKind.Parameter, checkParameter reports an error if it's not a parameter property.
                    if flags.has(.override) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("override"))])
                    } else if flags.has(.ambient) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("override")), .string(Text("declare"))])
                    } else if flags.has(.readonly) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("override")), .string(Text("readonly"))])
                    } else if flags.has(.accessor) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("override")), .string(Text("accessor"))])
                    } else if flags.has(.async) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("override")), .string(Text("async"))])
                    }
                    flags |= .override
                    lastOverride = modifier
                case .publicKeyword, .protectedKeyword, .privateKeyword:
                    let text = visibilityToString(modifierToFlag(modifier.kind))
                    if flags.has(.accessibilityModifier) {
                        return grammarErrorOnNode(modifier, .accessibility_modifier_already_seen)
                    } else if flags.has(.override) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(text), .string(Text("override"))])
                    } else if flags.has(.static) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(text), .string(Text("static"))])
                    } else if flags.has(.accessor) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(text), .string(Text("accessor"))])
                    } else if flags.has(.readonly) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(text), .string(Text("readonly"))])
                    } else if flags.has(.async) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(text), .string(Text("async"))])
                    } else if node.parent.kind == .moduleBlock || node.parent.kind == .sourceFile {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_module_or_namespace_element, [.string(text)])
                    } else if flags.has(.abstract) {
                        if modifier.kind == .privateKeyword {
                            return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(text), .string(Text("abstract"))])
                        } else if !modifier.flags.has(.reparsed) {
                            return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(text), .string(Text("abstract"))])
                        }
                    } else if isPrivateIdentifierClassElementDeclaration(node) {
                        return grammarErrorOnNode(modifier, .an_accessibility_modifier_cannot_be_used_with_a_private_identifier)
                    }
                    flags |= modifierToFlag(modifier.kind)
                case .staticKeyword:
                    if flags.has(.static) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("static"))])
                    } else if flags.has(.readonly) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("static")), .string(Text("readonly"))])
                    } else if flags.has(.async) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("static")), .string(Text("async"))])
                    } else if flags.has(.accessor) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("static")), .string(Text("accessor"))])
                    } else if node.parent.kind == .moduleBlock || node.parent.kind == .sourceFile {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_module_or_namespace_element, [.string(Text("static"))])
                    } else if node.kind == .parameter {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_parameter, [.string(Text("static"))])
                    } else if flags.has(.abstract) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("static")), .string(Text("abstract"))])
                    } else if flags.has(.override) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("static")), .string(Text("override"))])
                    }
                    flags |= .static
                    lastStatic = modifier
                case .accessorKeyword:
                    if flags.has(.accessor) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("accessor"))])
                    } else if flags.has(.readonly) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("accessor")), .string(Text("readonly"))])
                    } else if flags.has(.ambient) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("accessor")), .string(Text("declare"))])
                    } else if node.kind != .propertyDeclaration {
                        return grammarErrorOnNode(modifier, .x_accessor_modifier_can_only_appear_on_a_property_declaration)
                    }
                    flags |= .accessor
                case .readonlyKeyword:
                    if flags.has(.readonly) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("readonly"))])
                    } else if node.kind != .propertyDeclaration && node.kind != .propertySignature && node.kind != .indexSignature && node.kind != .parameter {
                        // If node.kind === SyntaxKind.Parameter, checkParameter reports an error if it's not a parameter property.
                        return grammarErrorOnNode(modifier, .x_readonly_modifier_can_only_appear_on_a_property_declaration_or_index_signature)
                    } else if flags.has(.accessor) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("readonly")), .string(Text("accessor"))])
                    }
                    flags |= .readonly
                case .exportKeyword:
                    if compilerOptions.verbatimModuleSyntax == .true && !node.flags.has(.ambient) && node.kind != .typeAliasDeclaration && node.kind != .interfaceDeclaration && node.kind != .moduleDeclaration && node.parent.kind == .sourceFile && program.getEmitModuleFormatOfFile(node.sourceFile) == .commonJS {
                        return grammarErrorOnNode(modifier, .a_top_level_export_modifier_cannot_be_used_on_value_declarations_in_a_CommonJS_module_when_verbatimModuleSyntax_is_enabled)
                    }
                    if flags.has(.export) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("export"))])
                    } else if flags.has(.ambient) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("export")), .string(Text("declare"))])
                    } else if flags.has(.abstract) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("export")), .string(Text("abstract"))])
                    } else if flags.has(.async) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("export")), .string(Text("async"))])
                    } else if node.parent.isClassLike && !(node.kind == .jsTypeAliasDeclaration) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_class_elements_of_this_kind, [.string(Text("export"))])
                    } else if node.kind == .parameter {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_parameter, [.string(Text("export"))])
                    } else if blockScopeKind == .using {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_using_declaration, [.string(Text("export"))])
                    } else if blockScopeKind == .awaitUsing {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_an_await_using_declaration, [.string(Text("export"))])
                    }
                    flags |= .export
                case .defaultKeyword:
                    var container: Node = .none
                    if node.parent.kind == .sourceFile {
                        container = node.parent
                    } else {
                        container = node.parent.parent
                    }
                    if container.kind == .moduleDeclaration && !isAmbientModule(container) {
                        return grammarErrorOnNode(modifier, .a_default_export_can_only_be_used_in_an_ECMAScript_style_module)
                    } else if blockScopeKind == .using {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_using_declaration, [.string(Text("default"))])
                    } else if blockScopeKind == .awaitUsing {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_an_await_using_declaration, [.string(Text("default"))])
                    } else if !flags.has(.export) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("export")), .string(Text("default"))])
                    } else if sawExportBeforeDecorators {
                        return grammarErrorOnNode(firstDecorator, .decorators_are_not_valid_here)
                    }
                    flags |= .default
                case .declareKeyword:
                    if flags.has(.ambient) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("declare"))])
                    } else if flags.has(.abstract) && !modifier.flags.has(.reparsed) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("declare")), .string(Text("abstract"))])
                    } else if flags.has(.async) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_in_an_ambient_context, [.string(Text("async"))])
                    } else if flags.has(.override) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_in_an_ambient_context, [.string(Text("override"))])
                    } else if node.parent.isClassLike && !(node.kind == .propertyDeclaration) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_class_elements_of_this_kind, [.string(Text("declare"))])
                    } else if node.kind == .parameter {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_parameter, [.string(Text("declare"))])
                    } else if blockScopeKind == .using {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_using_declaration, [.string(Text("declare"))])
                    } else if blockScopeKind == .awaitUsing {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_an_await_using_declaration, [.string(Text("declare"))])
                    } else if node.parent.flags.has(.ambient) && node.parent.kind == .moduleBlock {
                        return grammarErrorOnNode(modifier, .a_declare_modifier_cannot_be_used_in_an_already_ambient_context)
                    } else if isPrivateIdentifierClassElementDeclaration(node) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_a_private_identifier, [.string(Text("declare"))])
                    } else if flags.has(.accessor) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("declare")), .string(Text("accessor"))])
                    }
                    flags |= .ambient
                    lastDeclare = modifier
                case .abstractKeyword:
                    if flags.has(.abstract) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("abstract"))])
                    }
                    if node.kind != .classDeclaration && node.kind != .constructorType {
                        if node.kind != .methodDeclaration && node.kind != .propertyDeclaration && node.kind != .getAccessor && node.kind != .setAccessor {
                            return grammarErrorOnNode(modifier, .x_abstract_modifier_can_only_appear_on_a_class_method_or_property_declaration)
                        }
                        if !(node.parent.kind == .classDeclaration && hasSyntacticModifier(node.parent, .abstract)) {
                            var message: Message!
                            if node.kind == .propertyDeclaration {
                                message = .abstract_properties_can_only_appear_within_an_abstract_class
                            } else {
                                message = .abstract_methods_can_only_appear_within_an_abstract_class
                            }
                            return grammarErrorOnNode(modifier, message)
                        }
                        if flags.has(.static) {
                            return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("static")), .string(Text("abstract"))])
                        }
                        if flags.has(.private) {
                            return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("private")), .string(Text("abstract"))])
                        }
                        if flags.has(.async) && lastAsync.exists {
                            return grammarErrorOnNode(lastAsync, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("async")), .string(Text("abstract"))])
                        }
                        if flags.has(.override) && !modifier.flags.has(.reparsed) {
                            return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("abstract")), .string(Text("override"))])
                        }
                        if flags.has(.accessor) && !modifier.flags.has(.reparsed) {
                            return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("abstract")), .string(Text("accessor"))])
                        }
                    }
                    if case let name = node.name, name.exists, name.kind == .privateIdentifier {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_a_private_identifier, [.string(Text("abstract"))])
                    }
                    flags |= .abstract
                case .asyncKeyword:
                    if flags.has(.async) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(Text("async"))])
                    } else if flags.has(.ambient) || node.parent.flags.has(.ambient) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_in_an_ambient_context, [.string(Text("async"))])
                    } else if node.kind == .parameter {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_appear_on_a_parameter, [.string(Text("async"))])
                    }
                    if flags.has(.abstract) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_cannot_be_used_with_1_modifier, [.string(Text("async")), .string(Text("abstract"))])
                    }
                    flags |= .async
                    lastAsync = modifier
                case .inKeyword, .outKeyword:
                    var inOutFlag: ModifierFlags = .none
                    if modifier.kind == .inKeyword {
                        inOutFlag = .in
                    } else {
                        inOutFlag = .out
                    }
                    var inOutText: Text = .none
                    if modifier.kind == .inKeyword {
                        inOutText = Text("in")
                    } else {
                        inOutText = Text("out")
                    }
                    let parent = node.parent
                    if node.kind != .typeParameter || parent.exists && !(parent.kind == .interfaceDeclaration || parent.isClassLike || isTypeOrJSTypeAliasDeclaration(parent)) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_can_only_appear_on_a_type_parameter_of_a_class_interface_or_type_alias, [.string(inOutText)])
                    }
                    if flags.has(inOutFlag) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_already_seen, [.string(inOutText)])
                    }
                    if inOutFlag.has(.in) && flags.has(.out) {
                        return grammarErrorOnNode(modifier, .x_0_modifier_must_precede_1_modifier, [.string(Text("in")), .string(Text("out"))])
                    }
                    flags |= inOutFlag
                default:
                    break
                }
            }
        }
        if node.kind == .constructor {
            if flags.has(.static) {
                return grammarErrorOnNode(lastStatic, .x_0_modifier_cannot_appear_on_a_constructor_declaration, [.string(Text("static"))])
            }
            if flags.has(.override) {
                return grammarErrorOnNode(lastOverride, .x_0_modifier_cannot_appear_on_a_constructor_declaration, [.string(Text("override"))])
            }
            if flags.has(.async) {
                return grammarErrorOnNode(lastAsync, .x_0_modifier_cannot_appear_on_a_constructor_declaration, [.string(Text("async"))])
            }
            return false
        } else if (node.kind == .importDeclaration || node.kind == .jsImportDeclaration || node.kind == .importEqualsDeclaration) && flags.has(.ambient) {
            return grammarErrorOnNode(lastDeclare, .a_0_modifier_cannot_be_used_with_an_import_declaration, [.string(Text("declare"))])
        } else if node.kind == .parameter && flags.has(.parameterPropertyModifier) && isBindingPattern(node.name) {
            return grammarErrorOnNode(node, .a_parameter_property_may_not_be_declared_using_a_binding_pattern)
        } else if node.kind == .parameter && flags.has(.parameterPropertyModifier) && node.asParameterDeclaration.dotDotDotToken.exists {
            return grammarErrorOnNode(node, .a_parameter_property_cannot_be_declared_using_a_rest_parameter)
        }
        if flags.has(.async) {
            return checkGrammarAsyncModifier(node, lastAsync)
        }
        return false
    }

    func reportObviousModifierErrors(_ node: Node) -> Bool {
        let modifier = findFirstIllegalModifier(node)
        if modifier.isNone {
            return false
        }
        return grammarErrorOnFirstToken(modifier, .modifiers_cannot_appear_here)
    }

    func findFirstModifierExcept(_ node: Node, _ allowedModifier: Kind) -> Node {
        let modifier = node.modifiers.nodes.find(isModifier)
        if modifier.exists && modifier.kind != allowedModifier {
            return modifier
        }
        return .none
    }

    func findFirstIllegalModifier(_ node: Node) -> Node {
        switch node.kind {
        case .getAccessor, .setAccessor, .constructor, .propertyDeclaration, .propertySignature, .methodDeclaration, .methodSignature, .indexSignature, .moduleDeclaration, .importDeclaration, .jsImportDeclaration, .importEqualsDeclaration, .exportDeclaration, .exportAssignment, .functionExpression, .arrowFunction, .parameter, .typeParameter, .jsTypeAliasDeclaration:
            return .none
        case .classStaticBlockDeclaration, .propertyAssignment, .shorthandPropertyAssignment, .namespaceExportDeclaration, .missingDeclaration:
            return node.modifiers.nodes.find(isModifier)
        default:
            if node.parent.kind == .moduleBlock || node.parent.kind == .sourceFile {
                return .none
            }
            switch node.kind {
            case .functionDeclaration:
                return findFirstModifierExcept(node, .asyncKeyword)
            case .classDeclaration, .constructorType:
                return findFirstModifierExcept(node, .abstractKeyword)
            case .classExpression, .interfaceDeclaration, .typeAliasDeclaration:
                return node.modifiers.nodes.find(isModifier)
            case .variableStatement:
                if node.asVariableStatement.declarationList.flags.has(.using) {
                    return findFirstModifierExcept(node, .awaitKeyword)
                }
                return node.modifiers.nodes.find(isModifier)
            case .enumDeclaration:
                return findFirstModifierExcept(node, .constKeyword)
            default:
                fatalError("Unhandled case in findFirstIllegalModifier.")
            }
        }
    }

    func reportObviousDecoratorErrors(_ node: Node) -> Bool {
        let decorator = findFirstIllegalDecorator(node)
        if decorator.isNone {
            return false
        }
        return grammarErrorOnFirstToken(decorator, .decorators_are_not_valid_here)
    }

    func findFirstIllegalDecorator(_ node: Node) -> Node {
        if canHaveIllegalDecorators(node) {
            let decorator = node.modifiers.nodes.find({ $0.kind == .decorator })
            return decorator
        } else {
            return .none
        }
    }

    func checkGrammarAsyncModifier(_ node: Node, _ asyncModifier: Node) -> Bool {
        switch node.kind {
        case .methodDeclaration, .functionDeclaration, .functionExpression, .arrowFunction:
            return false
        default:
            break
        }
        return grammarErrorOnNode(asyncModifier, .x_0_modifier_cannot_be_used_here, [.string(Text("async"))])
    }

    @discardableResult
    func checkGrammarForDisallowedTrailingComma(_ list: NodeList, _ diag: Message!) -> Bool {
        if list.exists && list.hasTrailingComma {
            return grammarErrorAtPos(list.nodes[0], list.end - Text(",").count, Text(",").count, diag)
        }
        return false
    }

    func checkGrammarTypeParameterList(_ typeParameters: NodeList, _ file: SourceFileNode) -> Bool {
        if typeParameters.exists && typeParameters.nodes.isEmpty {
            let start = typeParameters.pos - Text("<").count
            let end = skipTrivia(file.source, typeParameters.end) + Text(">").count
            return grammarErrorAtPos(file.node, start, end - start, .type_parameter_list_cannot_be_empty)
        }
        return false
    }

    func checkGrammarParameterList(_ parameters: NodeList) -> Bool {
        var seenOptionalParameter = false
        let parameterCount = parameters.nodes.count
        for i in 0..<parameterCount {
            let parameter = parameters.nodes[i].asParameterDeclaration
            if parameter.dotDotDotToken.exists {
                if i != parameterCount - 1 {
                    return grammarErrorOnNode(parameter.dotDotDotToken, .a_rest_parameter_must_be_last_in_a_parameter_list)
                }
                if !parameter.flags.has(.ambient) {
                    checkGrammarForDisallowedTrailingComma(parameters, .a_rest_parameter_or_binding_pattern_may_not_have_a_trailing_comma)
                }
                if parameter.questionToken.exists {
                    return grammarErrorOnNode(parameter.questionToken, .a_rest_parameter_cannot_be_optional)
                }
                if parameter.initializer.exists {
                    return grammarErrorOnNode(parameter.name, .a_rest_parameter_cannot_have_an_initializer)
                }
            } else if isOptionalDeclaration(parameter.node) {
                seenOptionalParameter = true
                // A reparsed '?' token indicates a bracketed name in @param tag
                if parameter.questionToken.exists && !parameter.questionToken.flags.has(.reparsed) && parameter.initializer.exists {
                    return grammarErrorOnNode(parameter.name, .parameter_cannot_have_question_mark_and_initializer)
                }
            } else if seenOptionalParameter && parameter.initializer.isNone {
                return grammarErrorOnNode(parameter.name, .a_required_parameter_cannot_follow_an_optional_parameter)
            }
        }
        return false
    }

    func checkGrammarForUseStrictSimpleParameterList(_ node: Node) -> Bool {
        if languageVersion >= .es2016 {
            let body = node.body
            var useStrictDirective: Node = .none
            if body.exists && body.kind == .block {
                useStrictDirective = node.sourceFile.useStrictDirective(in: body.statements.nodes)
            }
            if useStrictDirective.exists {
                let nonSimpleParameters = node.parameters.nodes.filtered({ (n: Node) -> Bool in
                    let parameter = n.asParameterDeclaration
                    return parameter.initializer.exists || isBindingPattern(parameter.name) || isRestParameter(parameter.node)
                })
                if !nonSimpleParameters.isEmpty {
                    for parameter in nonSimpleParameters {
                        let err: Diagnostic! = error(parameter, .this_parameter_is_not_allowed_with_use_strict_directive)
                        err.addRelatedInfo(createDiagnosticForNode(useStrictDirective, .x_use_strict_directive_used_here))
                    }
                    let err: Diagnostic! = error(useStrictDirective, .x_use_strict_directive_cannot_be_used_with_non_simple_parameter_list)
                    for (index, parameter) in nonSimpleParameters.enumerated() {
                        var relatedMessage: Message!
                        if index == 0 {
                            relatedMessage = .non_simple_parameter_declared_here
                        } else {
                            relatedMessage = .x_and_here
                        }
                        err.addRelatedInfo(createDiagnosticForNode(parameter, relatedMessage))
                    }
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarFunctionLikeDeclaration(_ node: Node) -> Bool {
        // Prevent cascading error by short-circuit
        let file = node.sourceFile
        let funcData = node.functionLikeData
        return checkGrammarModifiers(node) || checkGrammarTypeParameterList(funcData.typeParameters, file) || checkGrammarParameterList(funcData.parameters) || checkGrammarArrowFunction(node, file) || (isFunctionLikeDeclaration(node) && checkGrammarForUseStrictSimpleParameterList(node))
    }

    @discardableResult
    func checkGrammarClassLikeDeclaration(_ node: Node) -> Bool {
        let file = node.sourceFile
        return checkGrammarClassDeclarationHeritageClauses(node, file) || checkGrammarTypeParameterList(node.typeParameters, file)
    }

    func checkGrammarArrowFunction(_ node: Node, _ file: SourceFileNode) -> Bool {
        if !(node.kind == .arrowFunction) {
            return false
        }
        let arrowFunc = node.asArrowFunction
        let typeParameters = arrowFunc.typeParameters
        if typeParameters.exists {
            let typeParamNodes = typeParameters.nodes
            let hasConstraint = !typeParamNodes.isEmpty && typeParamNodes[0].asTypeParameterDeclaration.constraint.exists
            if !(typeParamNodes.count > 1 || typeParameters.hasTrailingComma || hasConstraint) {
                if file.fileName.hasExtension(among: [FileExtension.mts, FileExtension.cts]) {
                    // TODO(danielr): should we return early here?
                    grammarErrorOnNode(typeParameters.nodes[0], .this_syntax_is_reserved_in_files_with_the_mts_or_cts_extension_Add_a_trailing_comma_or_explicit_constraint)
                }
            }
        }
        let equalsGreaterThanToken = arrowFunc.equalsGreaterThanToken
        if equalsGreaterThanToken.end - equalsGreaterThanToken.pos <= 3 && file.source.byte(equalsGreaterThanToken.pos) == 0x20 {
            return false
        }
        let arrowFullText = file.source.slice(equalsGreaterThanToken.pos, equalsGreaterThanToken.end)
        return arrowFullText.string.unicodeScalars.contains { Char(Int32($0.value)).isLineBreak } && grammarErrorOnNode(equalsGreaterThanToken, .line_terminator_not_permitted_before_arrow)
    }

    func checkGrammarIndexSignatureParameters(_ node: IndexSignatureDeclaration) -> Bool {
        let paramNodes = node.parameters.nodes
        if paramNodes.isEmpty {
            return grammarErrorOnNode(node.node, .an_index_signature_must_have_exactly_one_parameter)
        }
        let parameter = paramNodes[0].asParameterDeclaration
        if paramNodes.count != 1 {
            return grammarErrorOnNode(parameter.name, .an_index_signature_must_have_exactly_one_parameter)
        }
        checkGrammarForDisallowedTrailingComma(node.parameters, .an_index_signature_cannot_have_a_trailing_comma)
        if parameter.dotDotDotToken.exists {
            return grammarErrorOnNode(parameter.dotDotDotToken, .an_index_signature_cannot_have_a_rest_parameter)
        }
        if parameter.modifiers.exists {
            return grammarErrorOnNode(parameter.name, .an_index_signature_parameter_cannot_have_an_accessibility_modifier)
        }
        if parameter.questionToken.exists {
            return grammarErrorOnNode(parameter.questionToken, .an_index_signature_parameter_cannot_have_a_question_mark)
        }
        if parameter.initializer.exists {
            return grammarErrorOnNode(parameter.name, .an_index_signature_parameter_cannot_have_an_initializer)
        }
        let typeNode = parameter.type
        if typeNode.isNone {
            return grammarErrorOnNode(parameter.name, .an_index_signature_parameter_must_have_a_type_annotation)
        }
        let t = getTypeFromTypeNode(typeNode)
        if someType(t, { t in t.flags.has(.stringOrNumberLiteralOrUnique) }) || isGenericType(t) {
            return grammarErrorOnNode(parameter.name, .an_index_signature_parameter_type_cannot_be_a_literal_type_or_generic_type_Consider_using_a_mapped_object_type_instead)
        }
        if !everyType(t, isValidIndexKeyType) {
            return grammarErrorOnNode(parameter.name, .an_index_signature_parameter_type_must_be_string_number_symbol_or_a_template_literal_type)
        }
        return false
    }

    @discardableResult
    func checkGrammarIndexSignature(_ node: IndexSignatureDeclaration) -> Bool {
        // Prevent cascading error by short-circuit
        return checkGrammarModifiers(node.node) || checkGrammarIndexSignatureParameters(node)
    }

    func checkGrammarForAtLeastOneTypeArgument(_ node: Node, _ typeArguments: NodeList) -> Bool {
        if typeArguments.exists && typeArguments.nodes.isEmpty {
            let sourceFile = node.sourceFile
            let start = typeArguments.pos - Text("<").count
            let end = skipTrivia(sourceFile.source, typeArguments.end) + Text(">").count
            return grammarErrorAtPos(sourceFile.node, start, end - start, .type_argument_list_cannot_be_empty)
        }
        return false
    }

    @discardableResult
    func checkGrammarTypeArguments(_ node: Node, _ typeArguments: NodeList) -> Bool {
        return checkGrammarForDisallowedTrailingComma(typeArguments, .trailing_comma_not_allowed) || checkGrammarForAtLeastOneTypeArgument(node, typeArguments)
    }

    func checkGrammarTaggedTemplateChain(_ node: TaggedTemplateExpression) -> Bool {
        if node.questionDotToken.exists || node.flags.has(.optionalChain) {
            return grammarErrorOnNode(node.template, .tagged_template_expressions_are_not_permitted_in_an_optional_chain)
        }
        return false
    }

    func checkGrammarHeritageClause(_ node: HeritageClause) -> Bool {
        let types = node.types
        if checkGrammarForDisallowedTrailingComma(types, .trailing_comma_not_allowed) {
            return true
        }
        if types.exists && types.nodes.isEmpty {
            let listType = Text(node.token.text)
            // TODO(danielr): why not error on the token?
            return grammarErrorAtPos(node.node, types.pos, 0, .x_0_list_cannot_be_empty, [.string(listType)])
        }
        for node in types.nodes {
            if checkGrammarExpressionWithTypeArguments(node) {
                return true
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarExpressionWithTypeArguments(_ node: Node) -> Bool {
        if node.kind == .expressionWithTypeArguments && node.expression.kind == .importKeyword && node.typeArguments.exists {
            return grammarErrorOnNode(node, .this_use_of_import_is_invalid_import_calls_can_be_written_but_they_must_have_parentheses_and_cannot_have_type_arguments)
        }
        return checkGrammarTypeArguments(node, node.typeArguments)
    }

    func checkGrammarClassDeclarationHeritageClauses(_ node: Node, _ file: SourceFileNode) -> Bool {
        var seenExtendsClause = false
        var seenImplementsClause = false
        let classLikeData = node.classLikeData
        if !checkGrammarModifiers(node) && classLikeData.heritageClauses.exists {
            for heritageClauseNode in classLikeData.heritageClauses.nodes {
                let heritageClause = heritageClauseNode.asHeritageClause
                if heritageClause.token == .extendsKeyword {
                    if seenExtendsClause {
                        return grammarErrorOnFirstToken(heritageClauseNode, .x_extends_clause_already_seen)
                    }
                    if seenImplementsClause {
                        return grammarErrorOnFirstToken(heritageClauseNode, .x_extends_clause_must_precede_implements_clause)
                    }
                    let typeNodes = heritageClause.types.nodes
                    if typeNodes.count > 1 {
                        return grammarErrorOnFirstToken(typeNodes[1], .classes_can_only_extend_a_single_class)
                    }
                    seenExtendsClause = true
                } else {
                    if heritageClause.token != .implementsKeyword {
                        fatalError("Unexpected token \(heritageClause.token)")
                    }
                    if seenImplementsClause {
                        return grammarErrorOnFirstToken(heritageClauseNode, .x_implements_clause_already_seen)
                    }
                    seenImplementsClause = true
                }
                // Grammar checking heritageClause inside class declaration
                checkGrammarHeritageClause(heritageClause)
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarInterfaceDeclaration(_ node: InterfaceDeclaration) -> Bool {
        if node.heritageClauses.exists {
            var seenExtendsClause = false
            for heritageClauseNode in node.heritageClauses.nodes {
                let heritageClause = heritageClauseNode.asHeritageClause
                switch heritageClause.token {
                case .extendsKeyword:
                    if seenExtendsClause {
                        return grammarErrorOnFirstToken(heritageClauseNode, .x_extends_clause_already_seen)
                    }
                    seenExtendsClause = true
                case .implementsKeyword:
                    return grammarErrorOnFirstToken(heritageClauseNode, .interface_declaration_cannot_have_implements_clause)
                default:
                    fatalError("Unexpected token \(heritageClause.token)")
                }
                // Grammar checking heritageClause inside class declaration
                checkGrammarHeritageClause(heritageClause)
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarComputedPropertyName(_ node: Node) -> Bool {
        // If node is not a computedPropertyName, just skip the grammar checking
        if node.kind != .computedPropertyName {
            return false
        }
        let computedPropertyName = node.asComputedPropertyName
        if computedPropertyName.expression.kind == .binaryExpression && computedPropertyName.expression.asBinaryExpression.operatorToken.kind == .commaToken {
            return grammarErrorOnNode(computedPropertyName.expression, .a_comma_expression_is_not_allowed_in_a_computed_property_name)
        }
        return false
    }

    @discardableResult
    func checkGrammarForGenerator(_ node: Node) -> Bool {
        if case let bodyData = node.bodyData, bodyData.exists, bodyData.asteriskToken.exists {
            if node.kind != .functionDeclaration && node.kind != .functionExpression && node.kind != .methodDeclaration {
                fatalError("Unexpected node kind \(node.kind)")
            }
            if node.flags.has(.ambient) {
                return grammarErrorOnNode(bodyData.asteriskToken, .generators_are_not_allowed_in_an_ambient_context)
            }
            if bodyData.body.isNone {
                return grammarErrorOnNode(bodyData.asteriskToken, .an_overload_signature_cannot_be_declared_as_a_generator)
            }
        }
        return false
    }

    func checkGrammarForInvalidQuestionMark(_ postfixToken: Node, _ message: Message!) -> Bool {
        return postfixToken.exists && postfixToken.kind == .questionToken && grammarErrorOnNode(postfixToken, message)
    }

    func checkGrammarForInvalidExclamationToken(_ postfixToken: Node, _ message: Message!) -> Bool {
        return postfixToken.exists && postfixToken.kind == .exclamationToken && grammarErrorOnNode(postfixToken, message)
    }

    @discardableResult
    func checkGrammarObjectLiteralExpression(_ node: ObjectLiteralExpression, _ inDestructuring: Bool) -> Bool {
        let seen = Map<Text, DeclarationMeaning>.make()
        defer { seen.discard() }
        var properties: Slice<Node> = .none
        if node.properties.exists {
            properties = node.properties.nodes
        }
        for prop in properties {
            if prop.kind == .spreadAssignment {
                let spreadAssignment = prop.asSpreadAssignment
                if inDestructuring {
                    // a rest property cannot be destructured any further
                    let expression = spreadAssignment.expression.skippingParentheses
                    if expression.kind == .arrayLiteralExpression || expression.kind == .objectLiteralExpression {
                        return grammarErrorOnNode(spreadAssignment.expression, .a_rest_element_cannot_contain_a_binding_pattern)
                    }
                }
                continue
            }
            let name = prop.name
            if name.kind == .computedPropertyName {
                // If the name is not a ComputedPropertyName, the grammar checking will skip it
                checkGrammarComputedPropertyName(name)
            }
            if prop.kind == .shorthandPropertyAssignment && !inDestructuring {
                let shorthandProp = prop.asShorthandPropertyAssignment
                if shorthandProp.objectAssignmentInitializer.exists {
                    // having objectAssignmentInitializer is only valid in an ObjectAssignmentPattern.
                    // Outside of destructuring, it is a syntax error.
                    // Try to grab the last node prior to the initializer,
                    // then error on the first token following (which should be the `=` token).
                    var lastNodeBeforeInitializer: Node = .none
                    shorthandProp.forEachChild({ (child: Node) -> Bool in
                        if child != shorthandProp.objectAssignmentInitializer {
                            lastNodeBeforeInitializer = child
                            return false
                        }
                        return true
                    })
                    grammarErrorOnFirstToken(lastNodeBeforeInitializer, .did_you_mean_to_use_a_Colon_An_can_only_follow_a_property_name_when_the_containing_object_literal_is_part_of_a_destructuring_pattern)
                }
            }
            if name.kind == .privateIdentifier {
                grammarErrorOnNode(name, .private_identifiers_are_not_allowed_outside_class_bodies)
            }
            // Modifiers are never allowed on properties except for 'async' on a method declaration
            if case let modifiers = prop.modifiers.nodes, !modifiers.isEmpty {
                if canHaveModifiers(prop) {
                    for mod in modifiers {
                        if isModifier(mod) && (mod.kind != .asyncKeyword || prop.kind != .methodDeclaration) {
                            grammarErrorOnNode(mod, .x_0_modifier_cannot_be_used_here, [.string(getTextOfNode(mod))])
                        }
                    }
                } else if canHaveIllegalModifiers(prop) {
                    for mod in modifiers {
                        if isModifier(mod) {
                            grammarErrorOnNode(mod, .x_0_modifier_cannot_be_used_here, [.string(getTextOfNode(mod))])
                        }
                    }
                }
            }
            // ECMA-262 11.1.5 Object Initializer
            // If previous is not undefined then throw a SyntaxError exception if any of the following conditions are true
            // a.This production is contained in strict code and IsDataDescriptor(previous) is true and
            // IsDataDescriptor(propId.descriptor) is true.
            //    b.IsDataDescriptor(previous) is true and IsAccessorDescriptor(propId.descriptor) is true.
            //    c.IsAccessorDescriptor(previous) is true and IsDataDescriptor(propId.descriptor) is true.
            //    d.IsAccessorDescriptor(previous) is true and IsAccessorDescriptor(propId.descriptor) is true
            // and either both previous and propId.descriptor have[[Get]] fields or both previous and propId.descriptor have[[Set]] fields
            var currentKind: DeclarationMeaning = .none
            switch prop.kind {
            case .shorthandPropertyAssignment, .propertyAssignment:
                var commonProp: Node = .none
                if prop.kind == .shorthandPropertyAssignment {
                    commonProp = prop.asShorthandPropertyAssignment.node
                } else {
                    commonProp = prop.asPropertyAssignment.node
                }
                // Grammar checking for computedPropertyName and shorthandPropertyAssignment
                checkGrammarForInvalidExclamationToken(commonProp.postfixToken, .a_definite_assignment_assertion_is_not_permitted_in_this_context)
                checkGrammarForInvalidQuestionMark(commonProp.postfixToken, .an_object_member_cannot_be_declared_optional)
                if name.kind == .numericLiteral {
                    checkGrammarNumericLiteral(name.asNumericLiteral)
                }
                if name.kind == .bigIntLiteral {
                    addErrorOrSuggestion(true, createDiagnosticForNode(name, .a_bigint_literal_cannot_be_used_as_a_property_name))
                }
                currentKind = .propertyAssignment
            case .methodDeclaration:
                currentKind = .method
            case .getAccessor:
                currentKind = .getAccessor
            case .setAccessor:
                currentKind = .setAccessor
            default:
                fatalError("Unexpected node kind \(prop.kind)")
            }
            if !inDestructuring {
                let (effectiveName, ok) = getEffectivePropertyNameForPropertyNameNode(name)
                if !ok {
                    continue
                }
                let existingKind = seen[effectiveName]
                if existingKind.isEmpty {
                    seen[effectiveName] = currentKind
                } else {
                    if currentKind.has(.method) && existingKind.has(.method) {
                        grammarErrorOnNode(name, .duplicate_identifier_0, [.string(getTextOfNode(name))])
                    } else if currentKind.has(.propertyAssignment) && existingKind.has(.propertyAssignment) {
                        grammarErrorOnNode(name, .an_object_literal_cannot_have_multiple_properties_with_the_same_name, [.string(getTextOfNode(name))])
                    } else if currentKind.has(.getOrSetAccessor) && existingKind.has(.getOrSetAccessor) {
                        if existingKind != .getOrSetAccessor && currentKind != existingKind {
                            seen[effectiveName] = currentKind | existingKind
                        } else {
                            return grammarErrorOnNode(name, .an_object_literal_cannot_have_multiple_get_Slashset_accessors_with_the_same_name)
                        }
                    } else {
                        return grammarErrorOnNode(name, .an_object_literal_cannot_have_property_and_accessor_with_the_same_name)
                    }
                }
            }
        }
        return false
    }

    func checkGrammarJsxElement(_ node: Node) -> Bool {
        checkGrammarJsxName(node.tagName)
        checkGrammarTypeArguments(node, node.typeArguments)
        var seen: HandleSet<Text> = .none
        for attrNode in node.attributes.properties.nodes {
            if attrNode.kind == .jsxSpreadAttribute {
                continue
            }
            let attr = attrNode.asJsxAttribute
            let name = attr.name
            let initializer = attr.initializer
            let textOfName = name.text
            if !seen.contains(textOfName) {
                seen.insert(textOfName)
            } else {
                return grammarErrorOnNode(name, .jSX_elements_cannot_have_multiple_attributes_with_the_same_name)
            }
            if initializer.exists && initializer.kind == .jsxExpression && initializer.expression.isNone {
                return grammarErrorOnNode(initializer, .jSX_attributes_must_only_be_assigned_a_non_empty_expression)
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarJsxName(_ node: Node) -> Bool {
        if node.kind == .propertyAccessExpression && node.expression.kind == .jsxNamespacedName {
            return grammarErrorOnNode(node.expression, .jSX_property_access_expressions_cannot_include_JSX_namespace_names)
        }
        if node.kind == .jsxNamespacedName && compilerOptions.getJSXTransformEnabled() && !isIntrinsicJsxName(node.asJsxNamespacedName.namespace.text) {
            return grammarErrorOnNode(node, .react_components_cannot_include_JSX_namespace_names)
        }
        return false
    }

    func checkGrammarJsxExpression(_ node: JsxExpression) -> Bool {
        if node.expression.exists && isCommaSequence(node.expression) {
            return grammarErrorOnNode(node.expression, .jSX_expressions_may_not_use_the_comma_operator_Did_you_mean_to_write_an_array)
        }
        return false
    }

    @discardableResult
    func checkGrammarForInOrForOfStatement(_ forInOrOfStatement: ForInOrOfStatement) -> Bool {
        let asNode = forInOrOfStatement.node
        if checkGrammarStatementInAmbientContext(asNode) {
            return true
        }
        if forInOrOfStatement.kind == .forOfStatement && forInOrOfStatement.awaitModifier.exists {
            if !forInOrOfStatement.flags.has(.awaitContext) {
                let sourceFile = asNode.sourceFile
                if isInTopLevelContext(asNode) {
                    if !hasParseDiagnostics(sourceFile) {
                        if !isEffectiveExternalModule(sourceFile, compilerOptions) {
                            addDiagnostic(createDiagnosticForNode(forInOrOfStatement.awaitModifier, .x_for_await_loops_are_only_allowed_at_the_top_level_of_a_file_when_that_file_is_a_module_but_this_file_has_no_imports_or_exports_Consider_adding_an_empty_export_to_make_this_file_a_module))
                        }
                        switch moduleKind {
                        case .node16, .node18, .node20, .nodeNext:
                            let sourceFileMetaData = program.getSourceFileMetaData(sourceFile)
                            if sourceFileMetaData.impliedNodeFormat == .commonJS {
                                addDiagnostic(createDiagnosticForNode(forInOrOfStatement.awaitModifier, .the_current_file_is_a_CommonJS_module_and_cannot_use_await_at_the_top_level))
                                break
                            }
                            fallthrough
                        case .es2022, .esNext, .preserve, .system:
                            if languageVersion >= .es2017 {
                                break
                            }
                            fallthrough
                        default:
                            addDiagnostic(createDiagnosticForNode(forInOrOfStatement.awaitModifier, .top_level_for_await_loops_are_only_allowed_when_the_module_option_is_set_to_es2022_esnext_system_node16_node18_node20_nodenext_or_preserve_and_the_target_option_is_set_to_es2017_or_higher))
                        }
                    }
                } else {
                    // use of 'for-await-of' in non-async function
                    if !hasParseDiagnostics(sourceFile) {
                        let diagnostic: Diagnostic! = createDiagnosticForNode(forInOrOfStatement.awaitModifier, .x_for_await_loops_are_only_allowed_within_async_functions_and_at_the_top_levels_of_modules)
                        let containingFunc = getContainingFunction(forInOrOfStatement.node)
                        if containingFunc.exists && containingFunc.kind != .constructor {
                            assert(!getFunctionFlags(containingFunc).has(.async))
                            let relatedInfo: Diagnostic! = createDiagnosticForNode(containingFunc, .did_you_mean_to_mark_this_function_as_async)
                            diagnostic.addRelatedInfo(relatedInfo)
                        }
                        addDiagnostic(diagnostic)
                        return true
                    }
                }
            }
        }
        if asNode.kind == .forOfStatement && !forInOrOfStatement.flags.has(.awaitContext) && forInOrOfStatement.initializer.kind == .identifier && forInOrOfStatement.initializer.text == "async" {
            grammarErrorOnNode(forInOrOfStatement.initializer, .the_left_hand_side_of_a_for_of_statement_may_not_be_async)
            return false
        }
        if forInOrOfStatement.initializer.kind == .variableDeclarationList {
            let variableList = forInOrOfStatement.initializer.asVariableDeclarationList
            if !checkGrammarVariableDeclarationList(variableList) {
                let declarations = variableList.declarations
                // declarations.length can be zero if there is an error in variable declaration in for-of or for-in
                // See http://www.ecma-international.org/ecma-262/6.0/#sec-for-in-and-for-of-statements for details
                // For example:
                //      var let = 10;
                //      for (let of [1,2,3]) {} // this is invalid ES6 syntax
                //      for (let in [1,2,3]) {} // this is invalid ES6 syntax
                // We will then want to skip on grammar checking on variableList declaration
                if declarations.nodes.isEmpty {
                    return false
                }
                if declarations.nodes.count > 1 {
                    var diagnostic: Message!
                    if forInOrOfStatement.kind == .forInStatement {
                        diagnostic = .only_a_single_variable_declaration_is_allowed_in_a_for_in_statement
                    } else {
                        diagnostic = .only_a_single_variable_declaration_is_allowed_in_a_for_of_statement
                    }
                    return grammarErrorOnFirstToken(declarations.nodes[1], diagnostic)
                }
                let firstVariableDeclaration = declarations.nodes[0].asVariableDeclaration
                if firstVariableDeclaration.initializer.exists {
                    var diagnostic: Message!
                    if forInOrOfStatement.kind == .forInStatement {
                        diagnostic = .the_variable_declaration_of_a_for_in_statement_cannot_have_an_initializer
                    } else {
                        diagnostic = .the_variable_declaration_of_a_for_of_statement_cannot_have_an_initializer
                    }
                    return grammarErrorOnNode(firstVariableDeclaration.name, diagnostic)
                }
                if firstVariableDeclaration.type.exists {
                    var diagnostic: Message!
                    if forInOrOfStatement.kind == .forInStatement {
                        diagnostic = .the_left_hand_side_of_a_for_in_statement_cannot_use_a_type_annotation
                    } else {
                        diagnostic = .the_left_hand_side_of_a_for_of_statement_cannot_use_a_type_annotation
                    }
                    return grammarErrorOnNode(firstVariableDeclaration.node, diagnostic)
                }
            }
        }
        return false
    }

    func checkGrammarAccessor(_ accessor: Node) -> Bool {
        let body = accessor.body
        if !accessor.flags.has(.ambient) && (accessor.parent.kind != .typeLiteral) && (accessor.parent.kind != .interfaceDeclaration) {
            if body.isNone && !hasSyntacticModifier(accessor, .abstract) {
                return grammarErrorAtPos(accessor, accessor.end - 1, Text(";").count, .x_0_expected, [.string(Text("{"))])
            }
        }
        if body.exists {
            if hasSyntacticModifier(accessor, .abstract) {
                return grammarErrorOnNode(accessor, .an_abstract_accessor_cannot_have_an_implementation)
            }
            if accessor.parent.kind == .typeLiteral || accessor.parent.kind == .interfaceDeclaration {
                return grammarErrorOnNode(body, .an_implementation_cannot_be_declared_in_ambient_contexts)
            }
        }
        let funcData = accessor.functionLikeData
        var typeParameters: NodeList = .none
        if funcData.exists {
            typeParameters = funcData.typeParameters
        }
        if typeParameters.exists {
            return grammarErrorOnNode(accessor.name, .an_accessor_cannot_have_type_parameters)
        }
        if !doesAccessorHaveCorrectParameterCount(accessor) {
            return grammarErrorOnNode(accessor.name, accessor.kind == .getAccessor ? .a_get_accessor_cannot_have_parameters : .a_set_accessor_must_have_exactly_one_parameter)
        }
        if accessor.kind == .setAccessor {
            if funcData.type.exists {
                return grammarErrorOnNode(accessor.name, .a_set_accessor_cannot_have_a_return_type_annotation)
            }
            let parameterNode = getSetAccessorValueParameter(accessor)
            if parameterNode.isNone {
                fatalError("Return value does not match parameter count assertion.")
            }
            let parameter = parameterNode.asParameterDeclaration
            if parameter.dotDotDotToken.exists {
                return grammarErrorOnNode(parameter.dotDotDotToken, .a_set_accessor_cannot_have_rest_parameter)
            }
            if parameter.questionToken.exists {
                return grammarErrorOnNode(parameter.questionToken, .a_set_accessor_cannot_have_an_optional_parameter)
            }
            if parameter.initializer.exists {
                return grammarErrorOnNode(accessor.name, .a_set_accessor_parameter_cannot_have_an_initializer)
            }
        }
        return false
    }

    // Does the accessor have the right number of parameters?
    //
    //	A `get` accessor has no parameters or a single `this` parameter.
    //	A `set` accessor has one parameter or a `this` parameter and one more parameter.
    func doesAccessorHaveCorrectParameterCount(_ accessor: Node) -> Bool {
        // `getAccessorThisParameter` returns `nil` if the accessor's arity is incorrect,
        // even if there is a `this` parameter declared.
        return getAccessorThisParameter(accessor).exists || accessor.parameters.nodes.count == (accessor.kind == .getAccessor ? 0 : 1)
    }

    @discardableResult
    func checkGrammarTypeOperatorNode(_ node: TypeOperatorNode) -> Bool {
        if node.operatorKind == .uniqueKeyword {
            let innerType = node.type
            if innerType.kind != .symbolKeyword {
                return grammarErrorOnNode(innerType, .x_0_expected, [.string(Text(Kind.symbolKeyword.text))])
            }
            let parent = walkUpParenthesizedTypes(node.parent)
            switch parent.kind {
            case .variableDeclaration:
                let decl = parent.asVariableDeclaration
                if decl.name.kind != .identifier {
                    return grammarErrorOnNode(node.node, .x_unique_symbol_types_may_not_be_used_on_a_variable_declaration_with_a_binding_name)
                }
                if !isVariableDeclarationInVariableStatement(decl.node) {
                    return grammarErrorOnNode(node.node, .x_unique_symbol_types_are_only_allowed_on_variables_in_a_variable_statement)
                }
                if !decl.parent.flags.has(.const) {
                    return grammarErrorOnNode(parent.asVariableDeclaration.name, .a_variable_whose_type_is_a_unique_symbol_type_must_be_const)
                }
            case .propertyDeclaration:
                if !isStatic(parent) || !hasReadonlyModifier(parent) {
                    return grammarErrorOnNode(parent.asPropertyDeclaration.name, .a_property_of_a_class_whose_type_is_a_unique_symbol_type_must_be_both_static_and_readonly)
                }
            case .propertySignature:
                if !hasSyntacticModifier(parent, .readonly) {
                    return grammarErrorOnNode(parent.asPropertySignatureDeclaration.name, .a_property_of_an_interface_or_type_literal_whose_type_is_a_unique_symbol_type_must_be_readonly)
                }
            default:
                return grammarErrorOnNode(node.node, .x_unique_symbol_types_are_not_allowed_here)
            }
        } else if node.operatorKind == .readonlyKeyword {
            let innerType = node.type
            if innerType.kind != .arrayType && innerType.kind != .tupleType {
                return grammarErrorOnFirstToken(node.node, .x_readonly_type_modifier_is_only_permitted_on_array_and_tuple_literal_types, [.string(Text(Kind.symbolKeyword.text))])
            }
        }
        return false
    }

    func checkGrammarForInvalidDynamicName(_ node: Node, _ message: Message!) -> Bool {
        if !isNonBindableDynamicName(node) {
            return false
        }
        var expression: Node = .none
        if node.kind == .elementAccessExpression {
            expression = node.asElementAccessExpression.argumentExpression.skippingParentheses
        } else {
            expression = node.expression
        }
        if !isEntityNameExpression(expression) {
            return grammarErrorOnNode(node, message)
        }
        return false
    }

    // Indicates whether a declaration name is a dynamic name that cannot be late-bound.
    func isNonBindableDynamicName(_ node: Node) -> Bool {
        return isDynamicName(node) && !isLateBindableName(node)
    }

    @discardableResult
    func checkGrammarMethod(_ node: Node) -> Bool {
        if checkGrammarFunctionLikeDeclaration(node) {
            return true
        }
        if node.kind == .methodDeclaration {
            if node.parent.kind == .objectLiteralExpression {
                // We only disallow modifier on a method declaration if it is a property of object-literal-expression
                if case let modifiers = node.modifiers, modifiers.exists, !(modifiers.nodes.count == 1 && modifiers.nodes[0].kind == .asyncKeyword) {
                    return grammarErrorOnFirstToken(node, .modifiers_cannot_appear_here)
                }
                let methodDecl = node.asMethodDeclaration
                if checkGrammarForInvalidQuestionMark(methodDecl.postfixToken, .an_object_member_cannot_be_declared_optional) {
                    return true
                }
                if checkGrammarForInvalidExclamationToken(methodDecl.postfixToken, .a_definite_assignment_assertion_is_not_permitted_in_this_context) {
                    return true
                }
                if node.body.isNone {
                    return grammarErrorAtPos(node, node.end - 1, Text(";").count, .x_0_expected, [.string(Text("{"))])
                }
            }
            if checkGrammarForGenerator(node) {
                return true
            }
        }
        if node.parent.isClassLike {
            // Technically, computed properties in ambient contexts is disallowed
            // for property declarations and accessors too, not just methods.
            // However, property declarations disallow computed names in general,
            // and accessors are not allowed in ambient contexts in general,
            // so this error only really matters for methods.
            if node.flags.has(.ambient) {
                return checkGrammarForInvalidDynamicName(node.name, .a_computed_property_name_in_an_ambient_context_must_refer_to_an_expression_whose_type_is_a_literal_type_or_a_unique_symbol_type)
            } else if node.kind == .methodDeclaration && node.body.isNone {
                return checkGrammarForInvalidDynamicName(node.name, .a_computed_property_name_in_a_method_overload_must_refer_to_an_expression_whose_type_is_a_literal_type_or_a_unique_symbol_type)
            }
        } else if node.parent.kind == .interfaceDeclaration {
            return checkGrammarForInvalidDynamicName(node.name, .a_computed_property_name_in_an_interface_must_refer_to_an_expression_whose_type_is_a_literal_type_or_a_unique_symbol_type)
        } else if node.parent.kind == .typeLiteral {
            return checkGrammarForInvalidDynamicName(node.name, .a_computed_property_name_in_a_type_literal_must_refer_to_an_expression_whose_type_is_a_literal_type_or_a_unique_symbol_type)
        }
        return false
    }

    @discardableResult
    func checkGrammarBreakOrContinueStatement(_ node: Node) -> Bool {
        let targetLabel = node.label
        var current: Node = node
        while current.exists {
            if isFunctionLikeOrClassStaticBlockDeclaration(current) {
                return grammarErrorOnNode(node, .jump_target_cannot_cross_function_boundary)
            }
            switch current.kind {
            case .labeledStatement:
                if targetLabel.exists && current.label.text == targetLabel.text {
                    // found matching label - verify that label usage is correct
                    // continue can only target labels that are on iteration statements
                    let isMisplacedContinueLabel = node.kind == .continueStatement && !isIterationStatement(current.statement, true)
                    if isMisplacedContinueLabel {
                        return grammarErrorOnNode(node, .a_continue_statement_can_only_jump_to_a_label_of_an_enclosing_iteration_statement)
                    }
                    return false
                }
            case .switchStatement:
                if node.kind == .breakStatement && targetLabel.isNone {
                    // unlabeled break within switch statement - ok
                    return false
                }
            default:
                if isIterationStatement(current, false) && targetLabel.isNone {
                    // unlabeled break or continue within iteration statement - ok
                    return false
                }
            }
            current = current.parent
        }
        if targetLabel.exists {
            var message: Message!
            if node.kind == .breakStatement {
                message = .a_break_statement_can_only_jump_to_a_label_of_an_enclosing_statement
            } else {
                message = .a_continue_statement_can_only_jump_to_a_label_of_an_enclosing_iteration_statement
            }
            return grammarErrorOnNode(node, message)
        } else {
            var message: Message!
            if node.kind == .breakStatement {
                message = .a_break_statement_can_only_be_used_within_an_enclosing_iteration_or_switch_statement
            } else {
                message = .a_continue_statement_can_only_be_used_within_an_enclosing_iteration_statement
            }
            return grammarErrorOnNode(node, message)
        }
    }

    @discardableResult
    func checkGrammarBindingElement(_ node: BindingElement) -> Bool {
        if node.dotDotDotToken.exists {
            let elements = node.parent.elements
            if node.node != elements.nodes.last {
                return grammarErrorOnNode(node.node, .a_rest_element_must_be_last_in_a_destructuring_pattern)
            }
            checkGrammarForDisallowedTrailingComma(elements, .a_rest_parameter_or_binding_pattern_may_not_have_a_trailing_comma)
            if node.propertyName.exists {
                return grammarErrorOnNode(node.name, .a_rest_element_cannot_have_a_property_name)
            }
        }
        if node.dotDotDotToken.exists && node.initializer.exists {
            // Error on equals token which immediately precedes the initializer
            return grammarErrorAtPos(node.node, node.initializer.pos - 1, 1, .a_rest_element_cannot_have_an_initializer)
        }
        return false
    }

    @discardableResult
    func checkGrammarVariableDeclaration(_ node: VariableDeclaration) -> Bool {
        let nodeFlags = getCombinedNodeFlagsCached(node.node)
        let blockScopeKind = nodeFlags & .blockScoped
        if isBindingPattern(node.name) {
            switch blockScopeKind {
            case .awaitUsing:
                return grammarErrorOnNode(node.node, .x_0_declarations_may_not_have_binding_patterns, [.string(Text("await using"))])
            case .using:
                return grammarErrorOnNode(node.node, .x_0_declarations_may_not_have_binding_patterns, [.string(Text("using"))])
            default:
                break
            }
        }
        if node.parent.parent.kind != .forInStatement && node.parent.parent.kind != .forOfStatement {
            if nodeFlags.has(.ambient) {
                checkAmbientInitializer(node.node)
            } else if node.initializer.isNone {
                if isBindingPattern(node.name) && !isBindingPattern(node.parent) {
                    return grammarErrorOnNode(node.node, .a_destructuring_declaration_must_have_an_initializer)
                }
                switch blockScopeKind {
                case .awaitUsing:
                    return grammarErrorOnNode(node.node, .x_0_declarations_must_be_initialized, [.string(Text("await using"))])
                case .using:
                    return grammarErrorOnNode(node.node, .x_0_declarations_must_be_initialized, [.string(Text("using"))])
                case .const:
                    return grammarErrorOnNode(node.node, .x_0_declarations_must_be_initialized, [.string(Text("const"))])
                default:
                    break
                }
            }
        }
        if node.exclamationToken.exists && (node.parent.parent.kind != .variableStatement || node.type.isNone || node.initializer.exists || nodeFlags.has(.ambient)) {
            var message: Message!
            if node.initializer.exists {
                message = .declarations_with_initializers_cannot_also_have_definite_assignment_assertions
            } else if node.type.isNone {
                message = .declarations_with_definite_assignment_assertions_must_also_have_type_annotations
            } else {
                message = .a_definite_assignment_assertion_is_not_permitted_in_this_context
            }
            return grammarErrorOnNode(node.exclamationToken, message)
        }
        if program.getEmitModuleFormatOfFile(node.node.sourceFile) < .system && (!node.parent.parent.flags.has(.ambient)) && hasSyntacticModifier(node.parent.parent, .export) {
            checkGrammarForEsModuleMarkerInBindingName(node.name)
        }
        // 1. LexicalDeclaration : LetOrConst BindingList ;
        // It is a Syntax Error if the BoundNames of BindingList contains "let".
        // 2. ForDeclaration: ForDeclaration : LetOrConst ForBinding
        // It is a Syntax Error if the BoundNames of ForDeclaration contains "let".
        // It is a SyntaxError if a VariableDeclaration or VariableDeclarationNoIn occurs within strict code
        // and its Identifier is eval or arguments
        return !blockScopeKind.isEmpty && checkGrammarNameInLetOrConstDeclarations(node.name)
    }

    @discardableResult
    func checkGrammarForEsModuleMarkerInBindingName(_ name: Node) -> Bool {
        if name.kind == .identifier {
            if name.text == "__esModule" {
                return grammarErrorOnNodeSkippedOnNoEmit(name, .identifier_expected_esModule_is_reserved_as_an_exported_marker_when_transforming_ECMAScript_modules)
            }
        } else {
            for element in name.elements.nodes {
                if element.name.exists {
                    return checkGrammarForEsModuleMarkerInBindingName(element.name)
                }
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarNameInLetOrConstDeclarations(_ name: Node) -> Bool {
        if name.kind == .identifier {
            if name.text == "let" {
                return grammarErrorOnNode(name, .x_let_is_not_allowed_to_be_used_as_a_name_in_let_or_const_declarations)
            }
        } else {
            let elements = name.elements.nodes
            for element in elements {
                let bindingElement = element.asBindingElement
                if bindingElement.name.exists {
                    checkGrammarNameInLetOrConstDeclarations(bindingElement.name)
                }
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarVariableDeclarationList(_ declarationList: VariableDeclarationList) -> Bool {
        let declarations = declarationList.declarations
        if checkGrammarForDisallowedTrailingComma(declarations, .trailing_comma_not_allowed) {
            return true
        }
        if declarations.nodes.isEmpty {
            return grammarErrorAtPos(declarationList.node, declarations.pos, declarations.end - declarations.pos, .variable_declaration_list_cannot_be_empty)
        }
        let blockScopeFlags = declarationList.flags & .blockScoped
        if blockScopeFlags == .using || blockScopeFlags == .awaitUsing {
            if declarationList.parent.kind == .forInStatement {
                return grammarErrorOnNode(declarationList.node, blockScopeFlags == .using ? .the_left_hand_side_of_a_for_in_statement_cannot_be_a_using_declaration : .the_left_hand_side_of_a_for_in_statement_cannot_be_an_await_using_declaration)
            }
            if declarationList.flags.has(.ambient) {
                return grammarErrorOnNode(declarationList.node, blockScopeFlags == .using ? .x_using_declarations_are_not_allowed_in_ambient_contexts : .x_await_using_declarations_are_not_allowed_in_ambient_contexts)
            }
            if declarationList.parent.kind == .variableStatement && (declarationList.parent.parent.kind == .caseClause || declarationList.parent.parent.kind == .defaultClause) {
                return grammarErrorOnNode(declarationList.node, blockScopeFlags == .using ? .x_using_declarations_are_not_allowed_in_case_or_default_clauses_unless_contained_within_a_block : .x_await_using_declarations_are_not_allowed_in_case_or_default_clauses_unless_contained_within_a_block)
            }
        }
        if blockScopeFlags == .awaitUsing {
            return checkGrammarAwaitOrAwaitUsing(declarationList.node)
        }
        return false
    }

    @discardableResult
    func checkGrammarAwaitOrAwaitUsing(_ node: Node) -> Bool {
        // Grammar checking
        var hasError = false
        let container = getContainingFunctionOrClassStaticBlock(node)
        if container.exists && container.kind == .classStaticBlockDeclaration {
            // NOTE: We report this regardless as to whether there are parse diagnostics.
            var message: Message!
            if node.kind == .awaitExpression {
                message = .x_await_expression_cannot_be_used_inside_a_class_static_block
            } else {
                message = .x_await_using_statements_cannot_be_used_inside_a_class_static_block
            }
            error(node, message)
            hasError = true
        } else if !node.flags.has(.awaitContext) {
            if isInTopLevelContext(node) {
                let sourceFile = node.sourceFile
                if !hasParseDiagnostics(sourceFile) {
                    var span: TextRange = .none
                    var spanCalculated: Bool = false
                    if !isEffectiveExternalModule(sourceFile, compilerOptions) {
                        span = sourceFile.rangeOfToken(at: node.pos)
                        spanCalculated = true
                        var message: Message!
                        if node.kind == .awaitExpression {
                            message = .x_await_expressions_are_only_allowed_at_the_top_level_of_a_file_when_that_file_is_a_module_but_this_file_has_no_imports_or_exports_Consider_adding_an_empty_export_to_make_this_file_a_module
                        } else {
                            message = .x_await_using_statements_are_only_allowed_at_the_top_level_of_a_file_when_that_file_is_a_module_but_this_file_has_no_imports_or_exports_Consider_adding_an_empty_export_to_make_this_file_a_module
                        }
                        let diagnostic: Diagnostic! = newDiagnostic(sourceFile, span, message)
                        addDiagnostic(diagnostic)
                        hasError = true
                    }
                    switch moduleKind {
                    case .node16, .node18, .node20, .nodeNext:
                        let sourceFileMetaData = program.getSourceFileMetaData(sourceFile)
                        if sourceFileMetaData.impliedNodeFormat == .commonJS {
                            if !spanCalculated {
                                span = sourceFile.rangeOfToken(at: node.pos)
                            }
                            addDiagnostic(newDiagnostic(sourceFile, span, .the_current_file_is_a_CommonJS_module_and_cannot_use_await_at_the_top_level))
                            hasError = true
                            break
                        }
                        fallthrough
                    case .es2022, .esNext, .preserve, .system:
                        if languageVersion >= .es2017 {
                            break
                        }
                        fallthrough
                    default:
                        if !spanCalculated {
                            span = sourceFile.rangeOfToken(at: node.pos)
                        }
                        var message: Message!
                        if node.kind == .awaitExpression {
                            message = .top_level_await_expressions_are_only_allowed_when_the_module_option_is_set_to_es2022_esnext_system_node16_node18_node20_nodenext_or_preserve_and_the_target_option_is_set_to_es2017_or_higher
                        } else {
                            message = .top_level_await_using_statements_are_only_allowed_when_the_module_option_is_set_to_es2022_esnext_system_node16_node18_node20_nodenext_or_preserve_and_the_target_option_is_set_to_es2017_or_higher
                        }
                        addDiagnostic(newDiagnostic(sourceFile, span, message))
                        hasError = true
                    }
                }
            } else {
                // use of 'await' in non-async function
                let sourceFile = node.sourceFile
                if !hasParseDiagnostics(sourceFile) {
                    let span = sourceFile.rangeOfToken(at: node.pos)
                    var message: Message!
                    if node.kind == .awaitExpression {
                        message = .x_await_expressions_are_only_allowed_within_async_functions_and_at_the_top_levels_of_modules
                    } else {
                        message = .x_await_using_statements_are_only_allowed_within_async_functions_and_at_the_top_levels_of_modules
                    }
                    let diagnostic: Diagnostic! = newDiagnostic(sourceFile, span, message)
                    if container.exists && container.kind != .constructor && !hasAsyncModifier(container) {
                        let relatedInfo: Diagnostic! = newDiagnosticForNode(container, .did_you_mean_to_mark_this_function_as_async)
                        diagnostic.addRelatedInfo(relatedInfo)
                    }
                    addDiagnostic(diagnostic)
                    hasError = true
                }
            }
        }
        if node.kind == .awaitExpression && isInParameterInitializerBeforeContainingFunction(node) {
            // NOTE: We report this regardless as to whether there are parse diagnostics.
            error(node, .x_await_expressions_cannot_be_used_in_a_parameter_initializer)
            hasError = true
        }
        return hasError
    }

    @discardableResult
    func checkGrammarYieldExpression(_ node: Node) -> Bool {
        var hasError = false
        if !node.flags.has(.yieldContext) {
            grammarErrorOnFirstToken(node, .a_yield_expression_is_only_allowed_in_a_generator_body)
            hasError = true
        }
        if isInParameterInitializerBeforeContainingFunction(node) {
            error(node, .x_yield_expressions_cannot_be_used_in_a_parameter_initializer)
            hasError = true
        }
        return hasError
    }

    @discardableResult
    func checkGrammarForDisallowedBlockScopedVariableStatement(_ node: VariableStatement) -> Bool {
        if !containerAllowsBlockScopedVariable(node.parent) {
            let blockScopeKind = getCombinedNodeFlagsCached(node.declarationList) & .blockScoped
            if !blockScopeKind.isEmpty {
                var keyword: Text = .none
                if blockScopeKind == .let {
                    keyword = Text("let")
                } else if blockScopeKind == .const {
                    keyword = Text("const")
                } else if blockScopeKind == .using {
                    keyword = Text("using")
                } else if blockScopeKind == .awaitUsing {
                    keyword = Text("await using")
                } else {
                    fatalError("Unknown BlockScope flag")
                }
                error(node.node, .x_0_declarations_can_only_be_declared_inside_a_block, [.string(keyword)])
            }
        }
        return false
    }

    func containerAllowsBlockScopedVariable(_ parent: Node) -> Bool {
        switch parent.kind {
        case .ifStatement, .doStatement, .whileStatement, .withStatement, .forStatement, .forInStatement, .forOfStatement:
            return false
        case .labeledStatement:
            return containerAllowsBlockScopedVariable(parent.parent)
        default:
            break
        }
        return true
    }

    @discardableResult
    func checkGrammarMetaProperty(_ node: MetaProperty) -> Bool {
        let nodeName = node.name
        let nameText = nodeName.text
        switch node.keywordToken {
        case .newKeyword:
            if nameText != "target" {
                return grammarErrorOnNode(nodeName, .x_0_is_not_a_valid_meta_property_for_keyword_1_Did_you_mean_2, [.string(nameText), .string(Text(node.keywordToken.text)), .string(Text("target"))])
            }
        case .importKeyword:
            if nameText != "meta" {
                let isCallee = node.parent.kind == .callExpression && node.parent.expression == node.node
                if isImportPhaseMetaProperty(node.node) {
                    if !isCallee {
                        return grammarErrorAtPos(node.node, node.node.end, 0, .x_0_expected, [.string(Text("("))])
                    }
                } else {
                    if isCallee {
                        return grammarErrorOnNode(nodeName, .x_0_is_not_a_valid_meta_property_for_keyword_import_Did_you_mean_meta_defer_or_source, [.string(nameText)])
                    }
                    return grammarErrorOnNode(nodeName, .x_0_is_not_a_valid_meta_property_for_keyword_1_Did_you_mean_2, [.string(nameText), .string(Text(node.keywordToken.text)), .string(Text("meta"))])
                }
            }
        default:
            break
        }
        return false
    }

    func checkGrammarConstructorTypeParameters(_ node: ConstructorDeclaration) -> Bool {
        let range_ = node.typeParameters
        if range_.exists {
            var pos: Int = 0
            if range_.pos == range_.end {
                pos = range_.pos
            } else {
                pos = skipTrivia(node.node.sourceFile.source, range_.pos)
            }
            return grammarErrorAtPos(node.node, pos, range_.end - pos, .type_parameters_cannot_appear_on_a_constructor_declaration)
        }
        return false
    }

    @discardableResult
    func checkGrammarConstructorTypeAnnotation(_ node: ConstructorDeclaration) -> Bool {
        let t = node.type
        if t.exists {
            return grammarErrorOnNode(t, .type_annotation_cannot_appear_on_a_constructor_declaration)
        }
        return false
    }

    func checkGrammarProperty(_ node: Node) -> Bool {
        let propertyName = node.name
        if propertyName.kind == .computedPropertyName && propertyName.expression.kind == .binaryExpression && propertyName.expression.asBinaryExpression.operatorToken.kind == .inKeyword {
            return grammarErrorOnNode(node.parent.members.nodes[0], .a_mapped_type_may_not_declare_properties_or_methods)
        }
        if node.parent.isClassLike {
            if propertyName.kind == .stringLiteral && propertyName.text == "constructor" {
                return grammarErrorOnNode(propertyName, .classes_may_not_have_a_field_named_constructor)
            }
            if checkGrammarForInvalidDynamicName(propertyName, .a_computed_property_name_in_a_class_property_declaration_must_have_a_simple_literal_type_or_a_unique_symbol_type) {
                return true
            }
            if isAutoAccessorPropertyDeclaration(node) && checkGrammarForInvalidQuestionMark(node.postfixToken, .an_accessor_property_cannot_be_declared_optional) {
                return true
            }
        } else if node.parent.kind == .interfaceDeclaration {
            if checkGrammarForInvalidDynamicName(propertyName, .a_computed_property_name_in_an_interface_must_refer_to_an_expression_whose_type_is_a_literal_type_or_a_unique_symbol_type) {
                return true
            }
            if !(node.kind == .propertySignature) {
                // Interfaces cannot contain property declarations
                fatalError("Unexpected node kind \(node.kind)")
            }
            if case let initializer = node.initializer, initializer.exists {
                return grammarErrorOnNode(initializer, .an_interface_property_cannot_have_an_initializer)
            }
        } else if node.parent.kind == .typeLiteral {
            if checkGrammarForInvalidDynamicName(node.name, .a_computed_property_name_in_a_type_literal_must_refer_to_an_expression_whose_type_is_a_literal_type_or_a_unique_symbol_type) {
                return true
            }
            if !(node.kind == .propertySignature) {
                // Type literals cannot contain property declarations
                fatalError("Unexpected node kind \(node.kind)")
            }
            if case let initializer = node.initializer, initializer.exists {
                return grammarErrorOnNode(initializer, .a_type_literal_property_cannot_have_an_initializer)
            }
        }
        if node.flags.has(.ambient) {
            checkAmbientInitializer(node)
        }
        if node.kind == .propertyDeclaration {
            let propDecl = node.asPropertyDeclaration
            let postfixToken = propDecl.postfixToken
            if postfixToken.exists && postfixToken.kind == .exclamationToken {
                if propDecl.initializer.exists {
                    return grammarErrorOnNode(postfixToken, .declarations_with_initializers_cannot_also_have_definite_assignment_assertions)
                } else if propDecl.type.isNone {
                    return grammarErrorOnNode(postfixToken, .declarations_with_definite_assignment_assertions_must_also_have_type_annotations)
                } else if !node.parent.isClassLike || node.flags.has(.ambient) || isStatic(node) || hasAbstractModifier(node) {
                    return grammarErrorOnNode(postfixToken, .a_definite_assignment_assertion_is_not_permitted_in_this_context)
                }
            }
        }
        return false
    }

    @discardableResult
    func checkAmbientInitializer(_ node: Node) -> Bool {
        var initializer: Node = .none
        var typeNode: Node = .none
        switch node.kind {
        case .variableDeclaration:
            let varDecl = node.asVariableDeclaration
            initializer = varDecl.initializer
            typeNode = varDecl.type
        case .propertyDeclaration:
            let propDecl = node.asPropertyDeclaration
            initializer = propDecl.initializer
            typeNode = propDecl.type
        case .propertySignature:
            let propSig = node.asPropertySignatureDeclaration
            initializer = propSig.initializer
            typeNode = propSig.type
        default:
            fatalError("Unexpected node kind \(node.kind)")
        }
        if initializer.exists {
            let isInvalidInitializer = !(isInitializerStringOrNumberLiteralExpression(initializer) || isInitializerSimpleLiteralEnumReference(initializer) || initializer.kind == .trueKeyword || initializer.kind == .falseKeyword || isInitializerBigIntLiteralExpression(initializer))
            let isConstOrReadonly = isDeclarationReadonly(node) || node.kind == .variableDeclaration && isVarConstLike(node)
            if isConstOrReadonly && typeNode.isNone {
                if isInvalidInitializer {
                    return grammarErrorOnNode(initializer, .a_const_initializer_in_an_ambient_context_must_be_a_string_or_numeric_literal_or_literal_enum_reference)
                }
            } else {
                return grammarErrorOnNode(initializer, .initializers_are_not_allowed_in_ambient_contexts)
            }
        }
        return false
    }

    func isInitializerSimpleLiteralEnumReference(_ expr: Node) -> Bool {
        if expr.kind == .propertyAccessExpression {
            return checkExpressionCached(expr).flags.has(.enumLike)
        }
        if expr.kind == .elementAccessExpression {
            let elementAccess = expr.asElementAccessExpression
            return isInitializerStringOrNumberLiteralExpression(elementAccess.argumentExpression) && isEntityNameExpression(elementAccess.expression) && checkExpressionCached(expr).flags.has(.enumLike)
        }
        return false
    }

    func checkGrammarTopLevelElementForRequiredDeclareModifier(_ node: Node) -> Bool {
        // A declare modifier is required for any top level .d.ts declaration except export=, export default, export as namespace
        // interfaces and imports categories:
        //
        //  DeclarationElement:
        //     ExportAssignment
        //     export_opt   InterfaceDeclaration
        //     export_opt   TypeAliasDeclaration
        //     export_opt   ImportDeclaration
        //     export_opt   ExternalImportDeclaration
        //     export_opt   AmbientDeclaration
        //
        // TODO: The spec needs to be amended to reflect this grammar.
        if node.kind == .interfaceDeclaration || node.kind == .typeAliasDeclaration || node.kind == .importDeclaration || node.kind == .jsImportDeclaration || node.kind == .importEqualsDeclaration || node.kind == .exportDeclaration || node.kind == .exportAssignment || node.kind == .namespaceExportDeclaration || hasSyntacticModifier(node, .ambient | .export | .default) {
            return false
        }
        return grammarErrorOnFirstToken(node, .top_level_declarations_in_d_ts_files_must_start_with_either_a_declare_or_export_modifier)
    }

    func checkGrammarTopLevelElementsForRequiredDeclareModifier(_ file: SourceFileNode) -> Bool {
        for decl in file.statements.nodes {
            if isDeclarationNode(decl) || decl.kind == .variableStatement {
                if checkGrammarTopLevelElementForRequiredDeclareModifier(decl) {
                    return true
                }
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarSourceFile(_ node: SourceFileNode) -> Bool {
        return node.flags.has(.ambient) && checkGrammarTopLevelElementsForRequiredDeclareModifier(node)
    }

    @discardableResult
    func checkGrammarStatementInAmbientContext(_ node: Node) -> Bool {
        if node.flags.has(.ambient) {
            // Find containing block which is either Block, ModuleBlock, SourceFile
            let links = nodeLinks.get(node)
            if !links.hasReportedStatementInAmbientContext && (node.parent.isFunctionLike || isAccessor(node.parent)) {
                links.hasReportedStatementInAmbientContext = grammarErrorOnFirstToken(node, .an_implementation_cannot_be_declared_in_ambient_contexts)
                return links.hasReportedStatementInAmbientContext
            }
            // We are either parented by another statement, or some sort of block.
            // If we're in a block, we only want to really report an error once
            // to prevent noisiness.  So use a bit on the block to indicate if
            // this has already been reported, and don't report if it has.
            //
            if node.parent.kind == .block || node.parent.kind == .moduleBlock || node.parent.kind == .sourceFile {
                let links = nodeLinks.get(node.parent)
                // Check if the containing block ever report this error
                if !links.hasReportedStatementInAmbientContext {
                    links.hasReportedStatementInAmbientContext = grammarErrorOnFirstToken(node, .statements_are_not_allowed_in_ambient_contexts)
                    return links.hasReportedStatementInAmbientContext
                }
            } else {
                // We must be parented by a statement.  If so, there's no need
                // to report the error as our parent will have already done it.
                // debug.Assert(ast.IsStatement(node.Parent)) // !!! commented out in strada - fails if uncommented
            }
        }
        return false
    }

    func checkGrammarNumericLiteral(_ node: NumericLiteral) {
        // Anything this short is far below the limit.
        if node.node.end - node.node.pos <= 15 {
            return
        }
        let nodeText = getTextOfNode(node.node)
        // Realism (size) checking
        // We should test against `getTextOfNode(node)` rather than `node.text`, because `node.text` for large numeric literals can contain "."
        // e.g. `node.text` for numeric literal `1100000000000000000000` is `1.1e21`.
        let isFractional = nodeText.contains(0x2e)
        let isScientific = node.tokenFlags.has(.scientific)
        // Scientific notation (e.g. 2e54 and 1e00000000010) can't be converted to bigint
        // Fractional numbers (e.g. 9000000000000000.001) are inherently imprecise anyway
        if isFractional || isScientific {
            return
        }
        // Here `node` is guaranteed to be a numeric literal representing an integer.
        // We need to judge whether the integer `node` represents is <= 2 ** 53 - 1, which can be accomplished by comparing to `value` defined below because:
        // 1) when `node` represents an integer <= 2 ** 53 - 1, `node.text` is its exact string representation and thus `value` precisely represents the integer.
        // 2) otherwise, although `node.text` may be imprecise string representation, its mathematical value and consequently `value` cannot be less than 2 ** 53,
        //    thus the result of the predicate won't be affected.
        let value = Double(javaScript: node.text)
        if value <= 9_007_199_254_740_991 {
            return
        }
        addErrorOrSuggestion(false, createDiagnosticForNode(node.node, .numeric_literals_with_absolute_values_equal_to_2_53_or_greater_are_too_large_to_be_represented_accurately_as_integers))
    }

    @discardableResult
    func checkGrammarBigIntLiteral(_ node: BigIntLiteral) -> Bool {
        let literalType = node.parent.kind == .literalType || node.parent.kind == .prefixUnaryExpression && node.parent.parent.kind == .literalType
        if !literalType {
            // Don't error on BigInt literals in ambient contexts
            if !node.flags.has(.ambient) && languageVersion < .es2020 {
                if grammarErrorOnNode(node.node, .bigInt_literals_are_not_available_when_targeting_lower_than_ES2020) {
                    return true
                }
            }
        }
        return false
    }

    func checkGrammarImportClause(_ node: ImportClause) -> Bool {
        switch node.phaseModifier {
        case .typeKeyword:
            if !node.flags.has(.jsDoc) && node.name.exists && node.namedBindings.exists {
                return grammarErrorOnNode(node.node, .a_type_only_import_can_specify_a_default_import_or_named_bindings_but_not_both)
            }
            if node.namedBindings.exists && node.namedBindings.kind == .namedImports {
                return checkGrammarTypeOnlyNamedImportsOrExports(node.namedBindings)
            }
        case .deferKeyword:
            if node.name.exists {
                return grammarErrorOnNode(node.node, .default_imports_are_not_allowed_in_a_deferred_import)
            }
            if node.namedBindings.isNone {
                return grammarErrorOnNode(node.node, .a_deferred_import_must_specify_a_namespace_binding)
            }
            if node.namedBindings.kind == .namedImports {
                return grammarErrorOnNode(node.node, .named_imports_are_not_allowed_in_a_deferred_import)
            }
            if moduleKind.supportsDeferredImports {
                break
            }
            return grammarErrorOnNode(node.node, .deferred_imports_are_only_supported_when_the_module_flag_is_set_to_esnext_or_preserve)
        case .sourceKeyword:
            if node.namedBindings.exists {
                return grammarErrorOnNode(node.node, .named_and_namespace_imports_are_not_allowed_in_a_source_phase_import)
            }
            if node.name.isNone {
                return grammarErrorOnNode(node.node, .a_source_phase_import_must_specify_a_local_binding)
            }
            if moduleKind.supportsSourcePhaseImports {
                let moduleSpecifier = getModuleSpecifierFromNode(node.parent)
                if getEmitSyntaxForModuleSpecifierExpression(moduleSpecifier) == .commonJS {
                    return grammarErrorOnNode(node.node, .source_phase_imports_are_not_allowed_on_statements_that_compile_to_CommonJS_require_calls)
                }
                break
            }
            return grammarErrorOnNode(node.node, .source_phase_imports_are_only_supported_when_the_module_option_is_set_to_esnext_nodenext_or_preserve)
        default:
            break
        }
        return false
    }

    @discardableResult
    func checkGrammarImportAttributeValues(_ node: ImportAttributes) -> Bool {
        var hasError = false
        for attribute in node.attributes.nodes {
            let value = attribute.asImportAttribute.value
            if value.kind == .stringLiteral {
                continue
            }
            hasError = true
            error(value, .import_attribute_values_must_be_string_literal_expressions)
        }
        return hasError
    }

    func checkGrammarTypeOnlyNamedImportsOrExports(_ namedBindings: Node) -> Bool {
        let nodeList = namedBindings.elements
        for specifier in nodeList.nodes {
            var specifierIsTypeOnly: Bool = false
            var message: Message!
            if specifier.kind == .importSpecifier {
                specifierIsTypeOnly = specifier.isTypeOnly
                message = .the_type_modifier_cannot_be_used_on_a_named_import_when_import_type_is_used_on_its_import_statement
            } else {
                specifierIsTypeOnly = specifier.isTypeOnly
                message = .the_type_modifier_cannot_be_used_on_a_named_export_when_export_type_is_used_on_its_export_statement
            }
            if specifierIsTypeOnly {
                return grammarErrorOnFirstToken(specifier, message)
            }
        }
        return false
    }

    @discardableResult
    func checkGrammarImportCallExpression(_ node: Node) -> Bool {
        if compilerOptions.verbatimModuleSyntax == .true && moduleKind == .commonJS {
            return grammarErrorOnNode(node, getVerbatimModuleSyntaxErrorMessage(node))
        }
        switch true {
        case isImportSourceMetaProperty(node.expression):
            if moduleKind.supportsSourcePhaseImports {
                break
            }
            return grammarErrorOnNode(node, .source_phase_imports_are_only_supported_when_the_module_option_is_set_to_esnext_nodenext_or_preserve)
        case isImportDeferMetaProperty(node.expression):
            if moduleKind.supportsDeferredImports {
                break
            }
            return grammarErrorOnNode(node, .deferred_imports_are_only_supported_when_the_module_flag_is_set_to_esnext_or_preserve)
        case moduleKind == .es2015:
            return grammarErrorOnNode(node, .dynamic_imports_are_only_supported_when_the_module_flag_is_set_to_es2020_es2022_esnext_commonjs_amd_system_umd_node16_node18_node20_or_nodenext)
        default:
            break
        }
        let nodeAsCall = node.asCallExpression
        if isSourcePhaseImportCall(node) && nodeAsCall.questionDotToken.exists {
            return grammarErrorOnNode(nodeAsCall.questionDotToken, .optional_chaining_cannot_be_used_with_import_source)
        }
        if nodeAsCall.typeArguments.exists {
            return grammarErrorOnNode(node, .this_use_of_import_is_invalid_import_calls_can_be_written_but_they_must_have_parentheses_and_cannot_have_type_arguments)
        }
        let nodeArguments = nodeAsCall.arguments
        let argumentNodes = nodeArguments.nodes
        if !(ModuleKind.node16 <= moduleKind && moduleKind <= .nodeNext) && moduleKind != .esNext && moduleKind != .preserve {
            // We are allowed trailing comma after proposal-import-assertions.
            checkGrammarForDisallowedTrailingComma(nodeArguments, .trailing_comma_not_allowed)
            if argumentNodes.count > 1 {
                let importAttributesArgument = argumentNodes[1]
                return grammarErrorOnNode(importAttributesArgument, .dynamic_imports_only_support_a_second_argument_when_the_module_option_is_set_to_esnext_node16_node18_node20_nodenext_or_preserve)
            }
        }
        if argumentNodes.isEmpty || argumentNodes.count > 2 {
            return grammarErrorOnNode(node, .dynamic_imports_can_only_accept_a_module_specifier_and_an_optional_set_of_attributes_as_arguments)
        }
        // see: parseArgumentOrArrayLiteralElement...we use this function which parse arguments of callExpression to parse specifier for dynamic import.
        // parseArgumentOrArrayLiteralElement allows spread element to be in an argument list which is not allowed as specifier in dynamic import.
        let spreadElement = argumentNodes.find({ $0.kind == .spreadElement })
        if spreadElement.exists {
            return grammarErrorOnNode(spreadElement, .argument_of_dynamic_import_cannot_be_spread_element)
        }
        return false
    }

    @discardableResult
    func checkGrammarImportAttributesType(_ attributes: TypeLiteralNode) -> Bool {
        let members = attributes.members
        if members.isNone {
            return false
        }
        for member in members.nodes {
            if member.kind != .propertySignature {
                return grammarErrorOnNode(member, .an_import_attributes_type_may_only_contain_property_signatures)
            }
            let propertySignature = member.asPropertySignatureDeclaration
            if case let modifiers = propertySignature.modifiers, modifiers.exists {
                for modifier in modifiers.nodes {
                    if modifier.kind == .readonlyKeyword {
                        return grammarErrorOnNode(modifier, .an_import_attributes_property_cannot_have_a_readonly_modifier)
                    }
                }
            }
            if propertySignature.type.isNone {
                return grammarErrorOnNode(member, .an_import_attributes_property_must_have_a_type_annotation)
            }
            if propertySignature.postfixToken.exists {
                return grammarErrorOnNode(member, .an_import_attributes_property_cannot_be_optional)
            }
            let name = propertySignature.name
            if !(name.isStringLiteralLike || name.kind == .identifier) {
                return grammarErrorOnNode(name, .an_import_attributes_property_must_have_a_string_literal_or_identifier_name)
            }
            if name.text == "resolution-mode" {
                return grammarErrorOnNode(name, .x_0_is_not_a_valid_key_for_an_import_attributes_type, [.string(name.text)])
            }
            let typeNode = propertySignature.type
            if !(typeNode.kind == .literalType) || !(typeNode.asLiteralTypeNode.literal.kind == .stringLiteral) {
                return grammarErrorOnNode(typeNode, .an_import_attributes_property_must_have_a_string_literal_type_annotation)
            }
        }
        return false
    }
}

func getLastIdentifierOfEntityName(_ name: Node) -> Node {
    if name.kind == .qualifiedName {
        return name.asQualifiedName.right
    }
    return name
}

func getIdentifierFromEntityNameExpression(_ node: Node) -> Node {
    switch node.kind {
    case .identifier:
        return node
    case .propertyAccessExpression:
        return node.asPropertyAccessExpression.name
    default:
        return .none
    }
}

func isInitializerStringOrNumberLiteralExpression(_ expr: Node) -> Bool {
    return isStringOrNumericLiteralLike(expr) || expr.kind == .prefixUnaryExpression && expr.asPrefixUnaryExpression.operatorKind == .minusToken && expr.asPrefixUnaryExpression.operand.kind == .numericLiteral
}

func isInitializerBigIntLiteralExpression(_ expr: Node) -> Bool {
    if expr.kind == .bigIntLiteral {
        return true
    }
    if expr.kind == .prefixUnaryExpression {
        let unaryExpr = expr.asPrefixUnaryExpression
        return unaryExpr.operatorKind == .minusToken && unaryExpr.operand.kind == .bigIntLiteral
    }
    return false
}
