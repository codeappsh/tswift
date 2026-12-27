/// Deciding what the current token can start, without consuming it.
extension Parser {
    // MARK: Peeking

    /// The first byte after the current token that is not a space, or 0 when it takes the scanner to
    /// tell (line breaks, comments, characters outside ASCII). Often saves looking ahead.
    @inline(__always)
    func byteAfterToken() -> UInt8 {
        var pos = scanner.tokenEnd
        while scanner.byte(pos) == 0x20 { pos &+= 1 }
        let byte = scanner.byte(pos)
        return byte > 0x20 && byte < 0x80 && byte != UInt8(ascii: "/") ? byte : 0
    }

    @inline(__always)
    mutating func isNext(_ kind: Kind) -> Bool { lookAhead { $0.nextToken() == kind } }

    mutating func isNextIdentifierOrKeywordOnSameLine() -> Bool {
        lookAhead { $0.nextToken().isIdentifierOrKeyword && !$0.hasPrecedingLineBreak }
    }

    // MARK: Names

    /// Strict mode is ignored here; the checker reports its reserved words.
    @inline(__always)
    func isIdentifier() -> Bool {
        if _fastPath(token == .identifier) { return true }
        if token == .yieldKeyword { return !contextFlags.has(.yieldContext) }
        if token == .awaitKeyword { return !contextFlags.has(.awaitContext) }
        return token > .lastReservedWord
    }

    @inline(__always)
    func isBindingIdentifier() -> Bool { token == .identifier || token > .lastReservedWord }

    @inline(__always)
    func isBindingIdentifierOrPrivateIdentifierOrPattern() -> Bool {
        isBindingIdentifier() || token == .openBraceToken || token == .openBracketToken || token == .privateIdentifier
    }

    @inline(__always) var isLiteralPropertyName: Bool {
        token.isIdentifierOrKeyword || token == .stringLiteral || token == .numericLiteral || token == .bigIntLiteral
    }

    @inline(__always) var isImportAttributeName: Bool { token.isIdentifierOrKeyword || token == .stringLiteral }

    // MARK: Semicolons

    /// Whether a semicolon is here, or can be left out here.
    @inline(__always)
    func canParseSemicolon() -> Bool {
        token == .semicolonToken || token == .closeBraceToken || token == .endOfFile || hasPrecedingLineBreak
    }

    @inline(__always)
    mutating func tryParseSemicolon() -> Bool {
        guard canParseSemicolon() else { return false }
        if token == .semicolonToken { nextToken() }
        return true
    }

    @inline(__always)
    mutating func parseSemicolon() {
        if !tryParseSemicolon() { parseExpected(.semicolonToken) }
    }

    // MARK: Statements

    @inline(__always)
    mutating func isStartOfStatement() -> Bool {
        if token == .identifier { return true }
        return isKeywordOrPunctuationStartOfStatement()
    }

    private mutating func isKeywordOrPunctuationStartOfStatement() -> Bool {
        switch token {
        // 'catch' and 'finally' start nothing, but taking them lets us parse them and report it later.
        case .atToken, .semicolonToken, .openBraceToken, .varKeyword, .letKeyword, .usingKeyword, .functionKeyword,
             .classKeyword, .enumKeyword, .ifKeyword, .doKeyword, .whileKeyword, .forKeyword, .continueKeyword,
             .breakKeyword, .returnKeyword, .withKeyword, .switchKeyword, .throwKeyword, .tryKeyword,
             .debuggerKeyword, .catchKeyword, .finallyKeyword:
            return true
        case .importKeyword:
            return isStartOfDeclaration() || isNextOpenParenOrLessThanOrDot()
        case .constKeyword, .exportKeyword:
            return isStartOfDeclaration()
        case .asyncKeyword, .declareKeyword, .interfaceKeyword, .moduleKeyword, .namespaceKeyword, .typeKeyword,
             .globalKeyword, .deferKeyword, .sourceKeyword:
            // A declaration, or else an identifier in an expression.
            return true
        case .accessorKeyword, .publicKeyword, .privateKeyword, .protectedKeyword, .staticKeyword, .readonlyKeyword:
            // If no declaration follows, a name right after makes this a class member.
            return isStartOfDeclaration() || !isNextIdentifierOrKeywordOnSameLine()
        default:
            return isStartOfExpression()
        }
    }

    @inline(__always)
    mutating func isStartOfDeclaration() -> Bool {
        switch token {
        case .varKeyword, .letKeyword, .constKeyword, .functionKeyword, .classKeyword, .enumKeyword: true
        default: lookAhead { $0.scanStartOfDeclaration() }
        }
    }

    private mutating func scanStartOfDeclaration() -> Bool {
        while true {
            switch token {
            case .varKeyword, .letKeyword, .constKeyword, .functionKeyword, .classKeyword, .enumKeyword:
                return true
            case .usingKeyword:
                return isUsingDeclaration()
            case .awaitKeyword:
                return isAwaitUsingDeclaration()
            // These words are also legal names, but a name cannot be followed by another name on the
            // same line. That is what tells `namespace n` from a use of the variable `namespace`.
            case .interfaceKeyword, .typeKeyword, .deferKeyword, .sourceKeyword:
                nextToken()
                return isIdentifier() && !hasPrecedingLineBreak
            case .moduleKeyword, .namespaceKeyword:
                nextToken()
                return (isIdentifier() || token == .stringLiteral) && !hasPrecedingLineBreak
            case .abstractKeyword, .accessorKeyword, .asyncKeyword, .declareKeyword, .privateKeyword,
                 .protectedKeyword, .publicKeyword, .readonlyKeyword:
                let previous = token
                nextToken()
                if hasPrecedingLineBreak { return false }
                // Commit to a type alias; it reports a misplaced line break itself.
                if previous == .declareKeyword, token == .typeKeyword { return true }
            case .globalKeyword:
                nextToken()
                return token == .openBraceToken || token == .identifier || token == .exportKeyword
            case .importKeyword:
                nextToken()
                return token == .stringLiteral || token == .asteriskToken || token == .openBraceToken
                    || token.isIdentifierOrKeyword
            case .exportKeyword:
                nextToken()
                if token == .equalsToken || token == .asteriskToken || token == .openBraceToken
                    || token == .defaultKeyword || token == .asKeyword || token == .atToken { return true }
                if token == .typeKeyword {
                    nextToken()
                    return token == .asteriskToken || token == .openBraceToken || isIdentifier() && !hasPrecedingLineBreak
                }
            case .staticKeyword:
                nextToken()
            default:
                return false
            }
        }
    }

    /// `using` starts a declaration if a name or `{` follows. Not `[`, as in `using[x]`.
    mutating func isUsingDeclaration() -> Bool {
        lookAhead { $0.nextIsBindingIdentifierOrObjectPatternOnSameLine(disallowOf: false) }
    }

    mutating func isAwaitUsingDeclaration() -> Bool {
        lookAhead {
            $0.nextToken() == .usingKeyword && $0.nextIsBindingIdentifierOrObjectPatternOnSameLine(disallowOf: false)
        }
    }

    mutating func nextIsBindingIdentifierOrObjectPatternOnSameLine(disallowOf: Bool) -> Bool {
        nextToken()
        if disallowOf, token == .ofKeyword {
            return lookAhead {
                let next = $0.nextToken()
                return next == .equalsToken || next == .semicolonToken || next == .colonToken
            }
        }
        return (isBindingIdentifier() || token == .openBraceToken) && !hasPrecedingLineBreak
    }

    // MARK: Expressions

    @inline(__always)
    mutating func isStartOfExpression() -> Bool {
        if token == .identifier || token == .stringLiteral { return true }
        return isOtherStartOfExpression()
    }

    private mutating func isOtherStartOfExpression() -> Bool {
        if isStartOfLeftHandSideExpression() { return true }
        switch token {
        case .plusToken, .minusToken, .tildeToken, .exclamationToken, .deleteKeyword, .typeOfKeyword, .voidKeyword,
             .plusPlusToken, .minusMinusToken, .lessThanToken, .awaitKeyword, .yieldKeyword, .privateIdentifier, .atToken:
            return true
        default:
            // A binary operator means the left side was forgotten. Taking it as an expression gives a
            // good message about that and consumes the rest.
            return isBinaryOperator() || isIdentifier()
        }
    }

    mutating func isStartOfLeftHandSideExpression() -> Bool {
        switch token {
        case .thisKeyword, .superKeyword, .nullKeyword, .trueKeyword, .falseKeyword, .numericLiteral, .bigIntLiteral,
             .stringLiteral, .noSubstitutionTemplateLiteral, .templateHead, .openParenToken, .openBracketToken,
             .openBraceToken, .functionKeyword, .classKeyword, .newKeyword, .slashToken, .slashEqualsToken, .identifier:
            true
        case .importKeyword: isNextOpenParenOrLessThanOrDot()
        default: isIdentifier()
        }
    }

    func isBinaryOperator() -> Bool {
        if token == .inKeyword, contextFlags.has(.disallowInContext) { return false }
        return Precedence(operator: token) != .none
    }

    mutating func isNextOpenParenOrLessThanOrDot() -> Bool {
        lookAhead {
            let next = $0.nextToken()
            return next == .openParenToken || next == .lessThanToken || next == .dotToken
        }
    }

    // MARK: Types and parameters

    mutating func isStartOfType(inStartOfParameter: Bool = false) -> Bool {
        switch token {
        case .anyKeyword, .unknownKeyword, .stringKeyword, .numberKeyword, .bigIntKeyword, .booleanKeyword,
             .readonlyKeyword, .symbolKeyword, .uniqueKeyword, .voidKeyword, .undefinedKeyword, .nullKeyword,
             .thisKeyword, .typeOfKeyword, .neverKeyword, .openBraceToken, .openBracketToken, .lessThanToken,
             .barToken, .ampersandToken, .newKeyword, .stringLiteral, .numericLiteral, .bigIntLiteral, .trueKeyword,
             .falseKeyword, .objectKeyword, .asteriskToken, .questionToken, .exclamationToken, .dotDotDotToken,
             .inferKeyword, .importKeyword, .assertsKeyword, .noSubstitutionTemplateLiteral, .templateHead:
            return true
        case .functionKeyword:
            return !inStartOfParameter
        case .minusToken:
            return !inStartOfParameter && isNextNumericOrBigIntLiteral()
        case .openParenToken:
            // Only if `)`, `...`, a name, a modifier or a type follows: `(1)` is no type.
            return !inStartOfParameter && lookAhead {
                $0.nextToken() == .closeParenToken || $0.isStartOfParameter(isJSDocParameter: false) || $0.isStartOfType()
            }
        default:
            return isIdentifier()
        }
    }

    mutating func isNextNumericOrBigIntLiteral() -> Bool {
        lookAhead {
            let next = $0.nextToken()
            return next == .numericLiteral || next == .bigIntLiteral
        }
    }

    mutating func isStartOfParameter(isJSDocParameter: Bool) -> Bool {
        token == .dotDotDotToken || isBindingIdentifierOrPrivateIdentifierOrPattern() || token.isModifier
            || token == .atToken || isStartOfType(inStartOfParameter: !isJSDocParameter)
    }

    // MARK: Members

    @inline(__always)
    mutating func isTypeMemberStart() -> Bool {
        if token == .identifier || token == .stringLiteral {
            // A property or method name; what follows decides, and one byte usually tells.
            switch byteAfterToken() {
            case UInt8(ascii: ":"), UInt8(ascii: "("), UInt8(ascii: ";"), UInt8(ascii: ","), UInt8(ascii: "}"): return true
            default: break
            }
        }
        return lookAhead { $0.scanTypeMemberStart() }
    }

    private mutating func scanTypeMemberStart() -> Bool {
        if token == .openParenToken || token == .lessThanToken || token == .getKeyword || token == .setKeyword { return true }
        var hasName = false
        // Skip modifiers, though the last one may turn out to be the name.
        while token.isModifier {
            hasName = true
            nextToken()
        }
        if token == .openBracketToken { return true }
        if isLiteralPropertyName {
            hasName = true
            nextToken()
        }
        return hasName && (token == .openParenToken || token == .lessThanToken || token == .questionToken
            || token == .colonToken || token == .commaToken || canParseSemicolon())
    }

    @inline(__always)
    mutating func isClassMemberStart() -> Bool {
        if !token.isKeyword && isLiteralPropertyName || token.isClassMemberModifier || token == .getKeyword
            || token == .setKeyword || token == .atToken || token == .asteriskToken || token == .openBracketToken { return true }
        return lookAhead { $0.scanClassMemberStart() }
    }

    private mutating func scanClassMemberStart() -> Bool {
        var name = Kind.unknown
        if token == .atToken { return true }
        while token.isModifier {
            name = token
            // These always start a class member, whatever follows. Errors are reported later.
            if name.isClassMemberModifier { return true }
            nextToken()
        }
        if token == .asteriskToken { return true }
        if isLiteralPropertyName {
            name = token
            nextToken()
        }
        if token == .openBracketToken { return true }
        guard name != .unknown else { return false }
        if !name.isKeyword || name == .setKeyword || name == .getKeyword { return true }
        // A keyword used as a name: see if what follows fits a member.
        switch token {
        case .openParenToken, .lessThanToken, .exclamationToken, .colonToken, .equalsToken, .questionToken: return true
        default: return canParseSemicolon()
        }
    }

    // MARK: Heritage clauses

    mutating func isValidHeritageClauseObjectLiteral() -> Bool {
        lookAhead {
            guard $0.nextToken() == .closeBraceToken else { return true }
            // In `extends {}`, the braces are what is extended only if one of these comes next.
            let next = $0.nextToken()
            return next == .commaToken || next == .openBraceToken || next == .extendsKeyword || next == .implementsKeyword
        }
    }

    mutating func isHeritageClauseExtendsOrImplementsKeyword() -> Bool {
        (token == .extendsKeyword || token == .implementsKeyword) && lookAhead {
            $0.nextToken()
            return $0.isStartOfExpression()
        }
    }
}
