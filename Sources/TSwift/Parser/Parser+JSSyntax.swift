/// Reports TypeScript-only syntax in JavaScript files. The checker reports the same things
/// differently in TypeScript files, so these errors are kept apart.
extension Parser {
    @inline(__always)
    mutating func checkJSSyntax(_ node: Node) {
        if _slowPath(isJavaScript), !node.flags.has(.jsDoc | .reparsed) { checkJavaScriptNode(node) }
    }

    @inline(never)
    private mutating func checkJavaScriptNode(_ node: Node) {
        checkDeclaration(node)
        checkDecorators(node)
        checkTypeParametersAndModifiers(node)
    }

    private mutating func jsError(_ message: Message, _ range: TextRange, _ arguments: String...) {
        jsDiagnostics.append(Diagnostic(message, skipTrivia(range), arguments))
    }

    private mutating func jsError(declaring what: String, _ range: TextRange) {
        jsError(.x_0_declarations_can_only_be_used_in_TypeScript_files, range, what)
    }

    private mutating func checkDeclaration(_ node: Node) {
        switch node.kind {
        case .parameter, .propertyDeclaration, .methodDeclaration:
            let question = node.kind == .parameter ? node.questionToken : node.postfixToken
            if question.kind == .questionToken, !question.flags.has(.reparsed) {
                jsError(.the_0_modifier_can_only_be_used_in_TypeScript_files, question.range, "?")
            }
            checkSignature(node)
        case .methodSignature, .constructor, .getAccessor, .setAccessor, .functionExpression, .functionDeclaration,
             .arrowFunction, .variableDeclaration, .indexSignature:
            checkSignature(node)
        case .importDeclaration:
            let clause = node.importClause
            if clause.exists, clause.asImportClause.phaseModifier == .typeKeyword { jsError(declaring: "import type", node.range) }
        case .exportDeclaration:
            if node.asExportDeclaration.isTypeOnly { jsError(declaring: "export type", node.range) }
        case .importSpecifier:
            if node.asImportSpecifier.isTypeOnly { jsError(declaring: "import...type", node.range) }
        case .exportSpecifier:
            if node.asExportSpecifier.isTypeOnly { jsError(declaring: "export...type", node.range) }
        case .importEqualsDeclaration: jsError(.x_import_can_only_be_used_in_TypeScript_files, node.range)
        case .exportAssignment:
            if node.asExportAssignment.isExportEquals { jsError(.x_export_can_only_be_used_in_TypeScript_files, node.range) }
        case .heritageClause:
            if node.asHeritageClause.token == .implementsKeyword {
                jsError(.x_implements_clauses_can_only_be_used_in_TypeScript_files, node.range)
            }
        case .interfaceDeclaration: jsError(declaring: "interface", node.name.range)
        case .moduleDeclaration: jsError(declaring: node.asModuleDeclaration.keyword.text, node.name.range)
        case .typeAliasDeclaration: jsError(.type_aliases_can_only_be_used_in_TypeScript_files, node.name.range)
        case .enumDeclaration: jsError(declaring: "enum", node.name.range)
        case .nonNullExpression: jsError(.non_null_assertions_can_only_be_used_in_TypeScript_files, node.range)
        case .asExpression: jsError(.type_assertion_expressions_can_only_be_used_in_TypeScript_files, node.type.range)
        case .satisfiesExpression: jsError(.type_satisfaction_expressions_can_only_be_used_in_TypeScript_files, node.type.range)
        default: break
        }
    }

    private mutating func checkSignature(_ node: Node) {
        if node.kind.isFunctionLike, node.body.isNone {
            jsError(.signature_declarations_can_only_be_used_in_TypeScript_files, node.range)
        } else if node.type.exists, !node.type.flags.has(.reparsed) {
            jsError(.type_annotations_can_only_be_used_in_TypeScript_files, node.type.range)
        }
    }

    private mutating func checkTypeParametersAndModifiers(_ node: Node) {
        switch node.kind {
        case .classDeclaration, .classExpression, .methodDeclaration, .constructor, .getAccessor, .setAccessor,
             .functionExpression, .functionDeclaration, .arrowFunction:
            let list = node.typeParameters
            if list.exists, list.contains(where: { !$0.flags.has(.reparsed) }) {
                jsError(.type_parameter_declarations_can_only_be_used_in_TypeScript_files, TextRange(list.pos, list.end))
            }
            checkModifiers(node.modifiers)
        case .variableStatement, .propertyDeclaration: checkModifiers(node.modifiers)
        case .parameter:
            let list = node.modifiers
            if list.contains(where: { $0.kind.isModifier }) {
                jsError(.parameter_modifiers_can_only_be_used_in_TypeScript_files, TextRange(list.pos, list.end))
            }
        case .callExpression, .newExpression, .expressionWithTypeArguments, .jsxSelfClosingElement, .jsxOpeningElement,
             .taggedTemplateExpression:
            let list = node.typeArguments
            if list.exists, list.contains(where: { !$0.flags.has(.reparsed) }) {
                jsError(.type_arguments_can_only_be_used_in_TypeScript_files, TextRange(list.pos, list.end))
            }
        default: break
        }
    }

    private mutating func checkModifiers(_ modifiers: NodeList) {
        for modifier in modifiers where !modifier.flags.has(.reparsed) && modifier.kind != .decorator {
            if !ModifierFlags(modifier: modifier.kind).has(.javaScript) {
                jsError(.the_0_modifier_can_only_be_used_in_TypeScript_files, modifier.range, modifier.kind.text)
            }
        }
    }

    // MARK: Decorators

    private mutating func checkDecorators(_ node: Node) {
        guard let first = node.modifiers.firstIndex(of: .decorator) else { return }
        let modifiers = node.modifiers
        switch node.kind {
        case .propertyAssignment, .shorthandPropertyAssignment, .functionDeclaration, .constructor, .indexSignature,
             .classStaticBlockDeclaration, .missingDeclaration, .variableStatement, .interfaceDeclaration,
             .typeAliasDeclaration, .enumDeclaration, .moduleDeclaration, .importEqualsDeclaration, .importDeclaration,
             .jsImportDeclaration, .namespaceExportDeclaration, .exportDeclaration, .exportAssignment:
            jsError(.decorators_are_not_valid_here, modifiers[first].range)
        case .classDeclaration: checkClassDecorators(modifiers, first)
        default: break
        }
    }

    /// Decorators may come before or after `export`, but not both, and not before `default`.
    private mutating func checkClassDecorators(_ modifiers: NodeList, _ first: Int) {
        guard let export = modifiers.firstIndex(of: .exportKeyword) else { return }
        if first > export {
            if let position = modifiers.firstIndex(of: .defaultKeyword), first < position {
                jsError(.decorators_are_not_valid_here, modifiers[first].range)
            }
            return
        }
        guard let second = (export..<modifiers.count).first(where: { modifiers[$0].kind == .decorator }) else { return }
        jsError(.decorators_may_not_appear_after_export_or_export_default_if_they_also_appear_before_export, modifiers[second].range)
        jsDiagnostics.last?.related.append(Diagnostic(.decorator_used_before_export_here, skipTrivia(modifiers[first].range)))
    }
}

extension NodeList {
    fileprivate func firstIndex(of kind: Kind) -> Int? { (0..<count).first { self[$0].kind == kind } }
}

extension Kind {
    var isFunctionLike: Bool {
        switch self {
        case .methodSignature, .callSignature, .constructSignature, .indexSignature, .functionType, .constructorType,
             .functionDeclaration, .methodDeclaration, .constructor, .getAccessor, .setAccessor, .functionExpression,
             .arrowFunction: true
        default: false
        }
    }
}
