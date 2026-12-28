/// Places where nothing should be suggested, because something new is being named.
extension CompletionSearch {
    var isBlocked: Bool {
        isInLiteral || isNaming || isAfterNumberDot || isInJSXText || contextToken.kind == .bigIntLiteral
    }

    private var isInLiteral: Bool {
        let isRegularExpression = contextToken.kind == .regularExpressionLiteral
        if position == contextToken.end { return isRegularExpression || isUnterminatedLiteral(contextToken) }
        let isText = isRegularExpression || contextToken.kind == .stringLiteral || isTemplateLiteralKind(contextToken.kind)
        return isText && contextToken.pos < position && position < contextToken.end
    }

    /// `1.` is a number, not something with members.
    private var isAfterNumberDot: Bool {
        contextToken.kind == .numericLiteral && file.source[contextToken.end - 1] == UInt8(ascii: ".")
    }

    private var isInJSXText: Bool {
        if contextToken.kind == .jsxText { return true }
        guard contextToken.kind == .greaterThanToken else { return false }
        let tag = contextToken.parent
        // In `<Component<string> | />`, the `>` does not end the tag.
        if location == tag, isJsxOpeningLikeElement(location) { return false }
        if tag.kind == .jsxOpeningElement { return location.parent.kind != .jsxOpeningElement }
        return (tag.kind == .jsxClosingElement || tag.kind == .jsxSelfClosingElement) && tag.parent.kind == .jsxElement
    }

    // MARK: Naming

    /// Whether what comes here can only be a new name.
    private var isNaming: Bool {
        if let answer = isNamingAfterToken { return answer }
        let keyword = contextToken.keyword
        if keyword.isClassMemberKeyword, contextToken.isInObjectType { return false }
        if contextToken.isConstructorParameter {
            let isDone = contextToken.kind != .identifier || keyword.isParameterPropertyModifier || isEditing(contextToken)
            if isDone { return false }
        }
        switch keyword {
        case .abstractKeyword, .classKeyword, .declareKeyword, .enumKeyword, .functionKeyword, .interfaceKeyword, .letKeyword,
             .privateKeyword, .protectedKeyword, .publicKeyword, .staticKeyword, .varKeyword: return true
        case .asyncKeyword: return contextToken.parent.kind == .propertyDeclaration
        default: break
        }
        if let answer = isNamingInClass { return answer }
        return keyword == .constKeyword || isAfterNewName
    }

    /// Goes by the token before the cursor. Nothing if that does not say.
    private var isNamingAfterToken: Bool? {
        let parent = contextToken.parent
        let kind = parent.kind
        let isFunction = isFunctionLikeKind(kind) && kind != .constructor
        switch contextToken.kind {
        case .commaToken: return isNamingAfterComma(parent, isFunction)
        case .dotToken, .openBracketToken: return kind == .arrayBindingPattern
        case .colonToken: return kind == .bindingElement
        case .openParenToken: return kind == .catchClause || isFunction
        case .openBraceToken: return kind == .enumDeclaration
        case .lessThanToken:
            return parent.isClassLike || kind == .interfaceDeclaration || kind == .typeAliasDeclaration || isFunctionLikeKind(kind)
        case .staticKeyword: return kind == .propertyDeclaration && !parent.parent.isClassLike
        case .dotDotDotToken: return kind == .parameter || parent.parent.exists && parent.parent.kind == .arrayBindingPattern
        case .publicKeyword, .privateKeyword, .protectedKeyword: return kind == .parameter && parent.parent.kind != .constructor
        case .asKeyword: return kind == .importSpecifier || kind == .exportSpecifier || kind == .namespaceImport
        case .getKeyword, .setKeyword: return !contextToken.isInObjectType
        case .identifier:
            // After `import { type`, another name can follow.
            let isSpecifier = kind == .importSpecifier || kind == .exportSpecifier
            if isSpecifier, contextToken == parent.name, contextToken.isTypeWord { return false }
            // `let a` and then a new line.
            let isInVariable = findAncestor(parent) { $0.kind == .variableDeclaration }.exists
            return isInVariable && !isOnCursorLine(contextToken.end) ? false : nil
        case .classKeyword, .enumKeyword, .interfaceKeyword, .functionKeyword, .varKeyword, .importKeyword, .letKeyword,
             .constKeyword, .inferKeyword: return true
        case .typeKeyword: return kind != .importSpecifier
        case .asteriskToken: return parent.isFunctionLike && kind != .methodDeclaration
        default: return nil
        }
    }

    private func isNamingAfterComma(_ parent: Node, _ isFunction: Bool) -> Bool {
        switch parent.kind {
        case .variableDeclaration, .variableStatement, .enumDeclaration, .interfaceDeclaration, .arrayBindingPattern,
             .typeAliasDeclaration: true
        case .variableDeclarationList: !isTypeArgument(contextToken)
        case .classDeclaration, .classExpression:
            parent.typeParameters.exists && parent.typeParameters.end >= contextToken.pos
        default: isFunction
        }
    }

    /// Whether a class member is being named. Nothing if the cursor is not among the members of a class.
    private var isNamingInClass: Bool? {
        let parent = contextToken.parent
        let isInClass = findAncestor(parent) { $0.isClassLike }.exists
        if isInClass, contextToken == previousToken, isMemberFinished(before: position) { return false }
        let property = findAncestor(parent) { $0.kind == .propertyDeclaration }
        guard property.exists, contextToken != previousToken, previousToken.parent.parent.exists,
              previousToken.parent.parent.isClassLike, position <= previousToken.end else { return nil }
        if isMemberFinished(before: previousToken.end) { return false }
        return contextToken.kind != .equalsToken && (isInitializedProperty(property) || property.type.exists) ? true : nil
    }

    private func isMemberFinished(before pos: Int) -> Bool {
        contextToken.kind == .semicolonToken || contextToken.kind != .equalsToken && !navigator.areOnSameLine(contextToken.end, pos)
    }

    private var isAfterNewName: Bool {
        let parent = contextToken.parent
        guard isDeclarationName(contextToken), parent.kind != .shorthandPropertyAssignment, parent.kind != .jsxAttribute else { return false }
        let canHaveMore = parent.isClassLike || parent.kind == .interfaceDeclaration || parent.kind == .typeParameter
        return !(canHaveMore && (contextToken != previousToken || position > previousToken.end))
    }

    // MARK: New names next to suggestions

    /// Whether a new name can be typed here just as well as a suggested one.
    var newNamesAllowed: Bool {
        guard contextToken.exists else { return false }
        let parent = contextToken.parent.kind
        let keyword = contextToken.keyword
        return switch keyword == .unknown ? contextToken.kind : keyword {
        case .commaToken: parent == .callExpression || parent == .newExpression || parent == .binaryExpression || parent == .constructor
            || parent == .functionType || parent == .objectLiteralExpression || parent == .arrayLiteralExpression
        case .openParenToken: parent == .callExpression || parent == .newExpression || parent == .parenthesizedExpression
            || parent == .constructor || parent == .parenthesizedType
        case .openBracketToken: parent == .arrayLiteralExpression || parent == .indexSignature || parent == .tupleType
            || parent == .computedPropertyName
        case .moduleKeyword, .namespaceKeyword, .importKeyword: true
        case .dotToken: parent == .moduleDeclaration
        case .openBraceToken: parent == .classDeclaration || parent == .objectLiteralExpression
        case .equalsToken: parent == .variableDeclaration || parent == .binaryExpression
        case .templateHead: parent == .templateExpression
        case .templateMiddle: parent == .templateSpan
        case .asyncKeyword: parent == .methodDeclaration || parent == .shorthandPropertyAssignment
        case .asteriskToken: parent == .methodDeclaration
        case let kind: kind.isClassMemberKeyword
        }
    }
}

extension Node {
    /// Whether this belongs to a member of a class, interface or type literal.
    var isInObjectType: Bool {
        guard parent.exists, parent.parent.exists, parent.parent.isObjectType else { return false }
        return TSwift.isClassElement(parent) || parent.kind.isTypeMember
    }

    /// Whether this is the name or a modifier of a constructor's parameter.
    var isConstructorParameter: Bool {
        parent.exists && parent.kind == .parameter && parent.parent.kind == .constructor
            && (kind.isParameterPropertyModifier || isDeclarationName(self))
    }
}

extension Kind {
    fileprivate var isTypeMember: Bool {
        switch self {
        case .constructSignature, .callSignature, .propertySignature, .methodSignature, .indexSignature, .getAccessor, .setAccessor: true
        default: false
        }
    }
}
