import Darwin

/// Works out what is being typed from the tokens around the cursor.
extension CompletionSearch {
    /// False if nothing can be suggested here.
    func readPlace() -> Bool {
        guard contextToken.exists else {
            isTypeExpected = isTypePlace
            return true
        }
        let statement = readImportStatement()
        if let keyword = statement.keyword {
            keywords = keyword == .typeKeyword ? .typeKeyword : .fromKeyword
            if statement.isKeywordOnly {
                allowsNewNames = statement.allowsNewNames
                return false
            }
        }
        if statement.replacement != nil, catalog != nil {
            importStatement = statement
            allowsNewNames = statement.allowsNewNames
        } else if statement.replacement == nil, isBlocked {
            allowsNewNames = newNamesAllowed
            return false
        }
        if contextToken.kind == .dotToken || contextToken.kind == .questionDotToken {
            guard readAccess() else {
                keywords = .none
                return false
            }
        } else if importStatement == nil {
            readJSX()
        }
        isTypeExpected = isTypePlace
        return true
    }

    /// Finds what comes before the dot.
    private func readAccess() -> Bool {
        isAfterDot = contextToken.kind == .dotToken
        isAfterQuestionDot = !isAfterDot
        let parent = contextToken.parent
        switch parent.kind {
        case .propertyAccessExpression:
            propertyAccess = parent
            owner = parent.expression
            // The dot may be the start of `...`, as in `Math.min(.)`.
            if getLeftmostAccessExpression(parent).isMissing { return false }
            let isCall = owner.kind == .callExpression || owner.isFunctionLike
            return !(isCall && owner.end == contextToken.pos && navigator.lastChild(of: owner).kind != .closeParenToken)
        case .qualifiedName: owner = parent.asQualifiedName.left
        case .moduleDeclaration: owner = parent.name
        case .importType: owner = parent
        case .metaProperty: owner = navigator.firstToken(of: parent)
        default: return false
        }
        return true
    }

    private func readJSX() {
        let current = owner
        var parent = contextToken.parent
        // In `<UI.Test |`, what counts is the element around the name.
        if parent.exists, parent.kind == .propertyAccessExpression {
            contextToken = parent
            parent = parent.parent
        }
        if parent == location {
            if current.kind == .greaterThanToken, parent.kind == .jsxElement || parent.kind == .jsxOpeningElement { location = current }
            if current.kind == .lessThanSlashToken, parent.kind == .jsxSelfClosingElement { location = current }
        }
        switch parent.kind {
        case .jsxClosingElement where contextToken.kind == .lessThanSlashToken:
            isAfterCloseTag = true
            location = contextToken
        case .binaryExpression where !parent.asBinaryExpression.left.isMissing: break
        case .binaryExpression, .jsxSelfClosingElement, .jsxElement, .jsxOpeningElement:
            isJSXNameExpected = true
            if contextToken.kind == .lessThanToken {
                isAfterOpenTag = true
                location = contextToken
            }
        case .jsxExpression, .jsxSpreadAttribute:
            // After `foo={true}`, another attribute can follow. Inside of the braces, none can.
            isJSXNameExpected = previousToken.kind == .closeBraceToken
                || previousToken.kind == .identifier && previousToken.parent.kind == .jsxAttribute
        case .jsxAttribute: readJSXAttribute(parent)
        default: break
        }
    }

    private func readJSXAttribute(_ attribute: Node) {
        if attribute.initializer == previousToken, previousToken.end < position {
            isJSXNameExpected = true
        } else if previousToken.kind == .equalsToken {
            isJSXValueExpected = true
        } else if previousToken.kind == .identifier {
            isJSXNameExpected = true
            // In `x=f`, the `f` is an attribute of its own as far as the parser is concerned.
            if attribute != previousToken.parent, attribute.initializer.isNone, navigator.hasChild(attribute, .equalsToken) {
                isJSXValueExpected = true
                startedJSXValue = previousToken
            }
        }
    }

    // MARK: Types or values

    private var isTypePlace: Bool {
        if importStatement != nil, location.parent.exists, isTypeOnlyImportOrExportDeclaration(location.parent) { return true }
        if contextToken.isBeforeValue { return false }
        if isInComment { return true }
        return isTypeArgument(contextToken) || isPartOfTypeNode(location) || contextToken.isBeforeType
    }

    /// Whether what follows `token` could be a type argument, as in `f<` before anything closes it.
    func isTypeArgument(_ token: Node) -> Bool {
        guard let (called, count) = startedTypeArguments(at: token) else { return false }
        if isPartOfTypeNode(called) || isTypeArgument(called) { return true }
        var type = checker.getTypeAtLocation(called)
        if called.parent.isOptionalChain {
            let isRoot = isOptionalChainRoot(called.parent)
            type = isRoot ? checker.getNonNullableType(type) : checker.getNonOptionalType(type)
        }
        let signatures = checker.getSignaturesOfType(type, called.parent.kind == .newExpression ? .construct : .call)
        return signatures.some { $0.typeParameters.exists && $0.typeParameters.count >= count }
    }

    /// The name before an open `<`, and how many commas follow. The tree can have any shape while a list is not
    /// closed yet, so this goes back token by token.
    func startedTypeArguments(at start: Node) -> (called: Node, count: Int)? {
        guard start.exists, file.source.contains(UInt8(ascii: "<"), before: start.end) else { return nil }
        var (token, closed, count) = (start, 0, 0)
        while token.exists {
            switch token.kind {
            case .lessThanToken:
                token = navigator.precedingToken(before: token.pos)
                if token.exists, token.kind == .questionDotToken { token = navigator.precedingToken(before: token.pos) }
                guard token.exists, token.kind == .identifier else { return nil }
                if closed == 0 { return isDeclarationName(token) ? nil : (token, count) }
                closed -= 1
            case .greaterThanGreaterThanGreaterThanToken: closed += 3
            case .greaterThanGreaterThanToken: closed += 2
            case .greaterThanToken: closed += 1
            case .closeBraceToken: token = opening(.openBraceToken, of: token)
            case .closeParenToken: token = opening(.openParenToken, of: token)
            case .closeBracketToken: token = opening(.openBracketToken, of: token)
            case .commaToken: count += 1
            case .equalsGreaterThanToken, .identifier, .stringLiteral, .numericLiteral, .bigIntLiteral, .trueKeyword,
                 .falseKeyword, .typeOfKeyword, .extendsKeyword, .keyOfKeyword, .dotToken, .barToken, .questionToken, .colonToken:
                break
            default:
                if !isTypeNode(token) { return nil }
            }
            if token.isNone { return nil }
            token = navigator.precedingToken(before: token.pos)
        }
        return nil
    }

    /// The bracket that `close` belongs to.
    private func opening(_ kind: Kind, of close: Node) -> Node {
        var (token, inner) = (close, 0)
        while true {
            token = navigator.precedingToken(before: token.pos)
            if token.isNone { return .none }
            if token.kind == close.kind { inner += 1 }
            if token.kind == kind {
                if inner == 0 { return token }
                inner -= 1
            }
        }
    }
}

extension Node {
    /// Whether this is a token that only a type can follow.
    fileprivate var isBeforeType: Bool {
        guard exists else { return false }
        let around = parent.kind
        return switch kind {
        case .colonToken: around == .propertyDeclaration || around == .propertySignature || around == .parameter
            || around == .variableDeclaration || isFunctionLikeKind(around)
        case .equalsToken: around == .typeAliasDeclaration || around == .typeParameter
        case .asKeyword: around == .asExpression
        case .lessThanToken: around == .typeReference || around == .typeAssertionExpression
        case .extendsKeyword: around == .typeParameter
        case .satisfiesKeyword: around == .satisfiesExpression
        case .openBracketToken, .commaToken: around == .tupleType
        default: false
        }
    }

    /// Whether this is a token inside of a type that a value follows.
    fileprivate var isBeforeValue: Bool {
        guard exists else { return false }
        return kind == .typeOfKeyword && (parent.kind == .typeQuery || parent.kind == .typeOfExpression)
            || kind == .assertsKeyword && parent.kind == .typePredicate
    }

    var isWord: Bool { kind == .identifier || kind == .privateIdentifier }

    /// The keyword this is, even where the parser took it for a name.
    var keyword: Kind {
        guard kind == .identifier else { return kind }
        let keyword = WellKnown.kind(of: text)
        return keyword == .identifier ? .unknown : keyword
    }

    var isObjectType: Bool { isClassLike || kind == .interfaceDeclaration || kind == .typeLiteral }
    var isNamedImportsOrExports: Bool { kind == .namedImports || kind == .namedExports }
    /// `type`, as a keyword or as a name.
    var isTypeWord: Bool { keyword == .typeKeyword }
}

func isFunctionLikeKind(_ kind: Kind) -> Bool {
    switch kind {
    case .methodSignature, .callSignature, .constructSignature, .indexSignature, .functionType, .constructorType: true
    default: isFunctionLikeDeclarationKind(kind)
    }
}

extension SourceText {
    fileprivate func contains(_ byte: UInt8, before end: Int) -> Bool {
        memchr(UnsafeRawPointer(bitPattern: start), Int32(byte), end) != nil
    }
}
