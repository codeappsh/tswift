/// What can be typed between quotes.
extension CompletionSearch {
    private enum StringSuggestions {
        case values([Type], allowsOthers: Bool)
        case names([Symbol], allowsOthers: Bool)

        var isEmpty: Bool {
            switch self {
            case .values(let types, _): types.isEmpty
            case .names(let symbols, _): symbols.isEmpty
            }
        }

        /// Without the values that are there already.
        func without(_ used: Set<Text>) -> StringSuggestions {
            switch self {
            case .values(let types, let others): .values(types.filter { !used.contains($0.value.text) }, allowsOthers: others)
            case .names(let symbols, let others): .names(symbols.filter { !used.contains($0.name) }, allowsOthers: others)
            }
        }
    }

    func stringList() -> CompletionList? {
        guard previousToken.isStringLiteralLike else { return nil }
        if isModulePath(previousToken, in: previousToken.parent.outsideParentheses) { return pathList(for: previousToken, contentOfString) }
        guard let found = suggestions(for: previousToken), !found.isEmpty else { return nil }
        contextToken = previousToken
        location = file.node
        let content = contentOfString
        switch found {
        case .values(let types, let others):
            let items = types.compactMap { item(forValue: $0.value.text, content) }
            return CompletionList(items: items, word: content, allowsNewNames: others)
        case .names(let symbols, let others):
            group = .string
            symbols.forEach { add($0) }
            var list = list() ?? CompletionList(items: [], word: content)
            (list.word, list.allowsNewNames) = (content, others)
            return list
        }
    }

    /// What is between the quotes.
    private var contentOfString: Range<Int> {
        let start = navigator.start(of: previousToken) + 1
        let end = isUnterminatedLiteral(previousToken) ? min(position, previousToken.end) : previousToken.end - 1
        return start..<max(start, end)
    }

    private func item(forValue value: Text, _ content: Range<Int>) -> CompletionItem? {
        let quote = file.source[content.lowerBound - 1]
        guard previousToken.parent.kind == .jsxAttribute else {
            return CompletionItem(label: value.escaped(quote: quote).string, kind: .constant)
        }
        if value.canBeAttribute(quote) { return CompletionItem(label: value.string, kind: .constant) }
        // Strings of attributes have no escapes, so the value needs braces instead of the quotes.
        if isUnterminatedLiteral(previousToken) { return nil }
        var item = CompletionItem(label: value.string, kind: .constant)
        item.insertText = "{" + quoted(value).string + "}"
        item.filterText = String(UnicodeScalar(quote)) + value.string
        item.replacement = navigator.start(of: previousToken)..<previousToken.end
        return item
    }

    // MARK: By place

    private func suggestions(for string: Node) -> StringSuggestions? {
        let parent = string.parent.outsideParentheses
        switch parent.kind {
        case .literalType:
            let around = parent.parent.outsideParentheses
            return around.kind == .importType ? nil : suggestions(forType: around, parent)
        case .propertyAssignment: return suggestions(inProperty: parent, string)
        case .elementAccessExpression:
            guard parent.asElementAccessExpression.argumentExpression.skippingParentheses == string else { return nil }
            return names(of: checker.getTypeAtLocation(parent.expression))
        case .callExpression, .newExpression, .jsxAttribute:
            if isImportCall(parent) || isRequireCall(parent, false) { return nil }
            guard let argument = argument(at: parent.kind == .jsxAttribute ? parent.parent : string) else { return nil }
            return values(ofParameter: argument, string) ?? values(string, .none)
        case .caseClause: return values(string, .ignoreNodeInferences)?.without(usedCases(parent))
        case .importSpecifier, .exportSpecifier: return exports(for: parent, string)
        case .binaryExpression where parent.asBinaryExpression.operatorToken.kind == .inKeyword:
            let all = allProperties(of: checker.getTypeAtLocation(parent.asBinaryExpression.right))
            return .names(all.filter { !$0.isHashPrivate }, allowsOthers: false)
        case .binaryExpression: return values(string, .none)
        default: return values(string, .ignoreNodeInferences) ?? values(string, .none)
        }
    }

    private func suggestions(inProperty property: Node, _ string: Node) -> StringSuggestions? {
        let object = property.parent
        if object.kind == .objectLiteralExpression, property.name == string {
            let expected = checker.contextualType(object, .none)
            guard expected.exists else { return nil }
            let withoutOwnNames = checker.contextualType(object, .ignoreNodeInferences)
            return .names(Array(properties(expected, withoutOwnNames, for: object)), allowsOthers: hasIndex(expected))
        }
        guard findAncestor(object, isCallLikeExpression).exists else { return values(string, .none) }
        var seen: Set<Text> = []
        let types = strings(in: checker.contextualType(string, .none), &seen)
            + strings(in: checker.contextualType(string, .ignoreNodeInferences), &seen)
        return types.isEmpty ? nil : .values(types, allowsOthers: false)
    }

    /// A string that is a type.
    private func suggestions(forType around: Node, _ literal: Node) -> StringSuggestions? {
        var seen: Set<Text> = []
        switch around.kind {
        case .callExpression, .expressionWithTypeArguments, .jsxOpeningElement, .jsxSelfClosingElement, .newExpression,
             .taggedTemplateExpression, .typeReference:
            let argument = findAncestor(literal) { $0.parent == around }
            guard argument.exists else { return nil }
            return .values(strings(in: checker.getTypeArgumentConstraint(argument), &seen), allowsOthers: false)
        case .indexedAccessType:
            let access = around.asIndexedAccessTypeNode
            guard access.indexType.loc.containsInclusive(position) else { return nil }
            return names(of: checker.getTypeFromTypeNode(access.objectType))
        case .unionType:
            let others = around.asUnionTypeNode.types.nodes.filter {
                $0 != literal && $0.kind == .literalType && $0.asLiteralTypeNode.literal.kind == .stringLiteral
            }
            return suggestions(forType: around.parent.outsideParentheses, literal)?
                .without(Set(others.map(\.asLiteralTypeNode.literal.text)))
        case .propertySignature: return .values(strings(in: constraint(ofTypeArgumentAround: around), &seen), allowsOthers: false)
        default: return nil
        }
    }

    private func exports(for specifier: Node, _ string: Node) -> StringSuggestions? {
        // The new name in `export { a as "b" }` can be anything.
        if specifier.propertyName.exists, specifier.propertyName != string { return nil }
        let names = specifier.parent
        let module = (names.kind == .namedImports ? names.parent.parent : names.parent).moduleSpecifier
        let symbol = module.exists ? checker.getSymbolAtLocation(module, true) : .none
        guard symbol.exists else { return nil }
        return .names(Array(unusedExports(of: symbol, in: names) { _ in false }), allowsOthers: false)
    }

    // MARK: By type

    private func values(_ string: Node, _ flags: ContextFlags) -> StringSuggestions? {
        var seen: Set<Text> = []
        let types = strings(in: expectedType(of: string, flags), &seen)
        return types.isEmpty ? nil : .values(types, allowsOthers: false)
    }

    /// Goes through all signatures that a call could mean, as the string may be what decides between them.
    private func values(ofParameter argument: Argument, _ string: Node) -> StringSuggestions? {
        let isElement = isJsxOpeningLikeElement(argument.call)
        let edited = isElement ? findAncestor(string.parent) { $0.kind == .jsxAttribute } : string
        var (types, seen, allowsOthers) = ([Type](), Set<Text>(), false)
        for signature in checker.getCandidateSignaturesForStringLiteralCompletions(argument.call, edited) {
            if !signature.hasRestParameter, argument.count > signature.parameters.count { continue }
            var type = checker.getTypeParameterAtPosition(signature, argument.index)
            if isElement {
                let property = checker.getTypeOfPropertyOfType(type, edited.name.text)
                if property.exists { type = property }
            }
            allowsOthers = allowsOthers || type.isString
            types += strings(in: type, &seen)
        }
        return types.isEmpty ? nil : .values(types, allowsOthers: allowsOthers)
    }

    private func names(of type: Type) -> StringSuggestions {
        .names(checker.getApparentProperties(type).filter { !$0.isHashPrivate }, allowsOthers: hasIndex(type))
    }

    private func hasIndex(_ type: Type) -> Bool {
        checker.getStringIndexType(type).exists || checker.getNumberIndexType(type).exists
    }

    /// The string literals a type is made of.
    private func strings(in type: Type, _ seen: inout Set<Text>) -> [Type] {
        guard type.exists else { return [] }
        var type = type
        if type.isTypeParameter {
            let constraint = checker.getBaseConstraintOfType(type)
            if constraint.exists { type = constraint }
        }
        if type.isUnion { return type.types.flatMap { strings(in: $0, &seen) } }
        let isNew = type.isStringLiteral && !type.isEnumLiteral && seen.insert(type.value.text).inserted
        return isNew ? [type] : []
    }
}

extension Node {
    fileprivate var outsideParentheses: Node {
        switch kind {
        case .parenthesizedType: walkUpParenthesizedTypes(self)
        case .parenthesizedExpression: walkUpParenthesizedExpressions(self)
        default: self
        }
    }
}

extension Symbol {
    /// Whether this is a member like `#name`.
    var isHashPrivate: Bool { valueDeclaration.exists && isPrivateIdentifierClassElementDeclaration(valueDeclaration) }
}

extension Text {
    /// Whether an attribute in these quotes can have this value. It would be read differently with a quote or an entity in it.
    func canBeAttribute(_ quote: UInt8) -> Bool { !contains(quote) && !contains(UInt8(ascii: "&")) && !contains(UInt8(ascii: "\n")) }
}
