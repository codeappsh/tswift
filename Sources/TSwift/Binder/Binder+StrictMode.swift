/// Names and statements that strict mode forbids. All code TypeScript checks is strict.
extension Binder {
    /// A keyword used as an identifier, which is fine for most of them.
    mutating func checkReservedName(_ node: Node) {
        guard checksNames, !node.flags.has(.ambient | .jsDoc), !node.isMemberName else { return }
        let keyword = WellKnown.kind(of: node.asIdentifier.text)
        if keyword.isBetween(.firstFutureReservedWord, .lastFutureReservedWord) {
            error(reservedWordMessage(node), node, [file.nameText(node)])
        } else if keyword == .awaitKeyword, file.isExternalModule, node.isInTopLevelContext {
            error(.identifier_expected_0_is_a_reserved_word_at_the_top_level_of_a_module, node, [file.nameText(node)])
        } else if keyword == .awaitKeyword && node.flags.has(.awaitContext) || keyword == .yieldKeyword && node.flags.has(.yieldContext) {
            error(.identifier_expected_0_is_a_reserved_word_that_cannot_be_used_here, node, [file.nameText(node)])
        }
    }

    private func reservedWordMessage(_ node: Node) -> Message {
        if node.containingClass.exists {
            return .identifier_expected_0_is_a_reserved_word_in_strict_mode_Class_definitions_are_automatically_in_strict_mode
        }
        return file.isExternalModule
            ? .identifier_expected_0_is_a_reserved_word_in_strict_mode_Modules_are_automatically_in_strict_mode
            : .identifier_expected_0_is_a_reserved_word_in_strict_mode
    }

    mutating func checkPrivateName(_ node: Node) {
        if checksNames, node.asPrivateIdentifier.text == SymbolName.privateConstructor {
            error(.x_constructor_is_a_reserved_word, node, [file.nameText(node)])
        }
    }

    /// `eval` and `arguments` cannot be declared or assigned.
    @inline(__always)
    mutating func checkEvalOrArguments(_ context: Node, _ name: Node) {
        guard name.kind == .identifier else { return }
        let text = name.asIdentifier.text
        if text == SymbolName.eval || text == SymbolName.arguments { reportEvalOrArguments(context, name) }
    }

    private mutating func reportEvalOrArguments(_ context: Node, _ name: Node) {
        let message: Message = context.isClassLike || context.containingClass.exists
            ? .code_contained_in_a_class_is_evaluated_in_JavaScript_s_strict_mode_which_does_not_allow_this_use_of_0_For_more_information_see_https_Colon_Slash_Slashdeveloper_mozilla_org_Slashen_US_Slashdocs_SlashWeb_SlashJavaScript_SlashReference_SlashStrict_mode
            : file.isExternalModule ? .invalid_use_of_0_Modules_are_automatically_in_strict_mode
            : .invalid_use_of_0_in_strict_mode
        error(message, name, [name.text.string])
    }

    mutating func checkAssignedName(_ node: Node) {
        let expression = node.asBinaryExpression
        if expression.operatorToken.kind.isAssignmentOperator { checkEvalOrArguments(node, expression.left) }
    }

    mutating func checkCatchClause(_ node: Node) {
        let variable = node.asCatchClause.variableDeclaration
        if variable.exists { checkEvalOrArguments(node, variable.name) }
    }

    mutating func checkDelete(_ node: Node) {
        let target = node.asDeleteExpression.expression
        if target.kind == .identifier { error(.x_delete_cannot_be_called_on_an_identifier_in_strict_mode, target) }
    }

    mutating func checkLabeledStatement(_ node: Node) {
        let labeled = node.asLabeledStatement
        if labeled.statement.isDeclarationStatement || labeled.statement.kind == .variableStatement {
            errorOnFirstToken(.a_label_is_not_allowed_here, labeled.label)
        }
    }
}
