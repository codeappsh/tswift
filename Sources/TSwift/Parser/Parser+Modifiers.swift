extension Parser {
    @inline(__always)
    mutating func parseModifiers(allowDecorators: Bool = false, permitConst: Bool = false,
                                 stopAtStaticBlock: Bool = false) -> NodeList {
        guard token.isModifier || allowDecorators && token == .atToken else { return .none }
        return parseModifierList(allowDecorators, permitConst, stopAtStaticBlock)
    }

    /// Decorators go together, but can come before or after `export default`. Having both, or other
    /// modifiers before them, is for the checker to report.
    private mutating func parseModifierList(_ allowDecorators: Bool, _ permitConst: Bool,
                                            _ stopAtStaticBlock: Bool) -> NodeList {
        let pos = nodePos
        let start = scratch.count
        var flags = ModifierFlags.none
        var (hasLeadingModifier, hasTrailingDecorator, hasTrailingModifier) = (false, false, false)
        while true {
            if allowDecorators, token == .atToken, !hasTrailingModifier {
                let decorator = parseDecorator()
                scratch.push(decorator)
                flags |= .decorator
                if hasLeadingModifier { hasTrailingDecorator = true }
                continue
            }
            let modifier = tryParseModifier(hasStatic: flags.has(.static), permitConst, stopAtStaticBlock)
            if modifier.isNone { break }
            scratch.push(modifier)
            flags |= ModifierFlags(modifier: modifier.kind)
            if hasTrailingDecorator { hasTrailingModifier = true } else { hasLeadingModifier = true }
        }
        if scratch.count == start { return .none }
        return popList(start, pos: pos, end: nodePos, flags: flags.raw)
    }

    private mutating func tryParseModifier(hasStatic: Bool, _ permitConst: Bool, _ stopAtStaticBlock: Bool) -> Node {
        let pos = nodePos
        let kind = token
        guard kind.isModifier else { return .none }
        if kind == .constKeyword, permitConst {
            // Must share a line with what it modifies, so that `const` alone is no error.
            guard lookAhead({ $0.nextIsOnSameLineAndCanFollowModifier() }) else { return .none }
            nextToken()
        } else if kind == .staticKeyword, hasStatic || stopAtStaticBlock && isNext(.openBraceToken) {
            return .none
        } else if !tryParseCurrentModifier() {
            return .none
        }
        return finish(factory.makeToken(kind), pos)
    }

    /// Consumes `get` or `set` if it is a modifier here and not a name.
    @inline(__always)
    mutating func parseContextualModifier(_ kind: Kind) -> Bool {
        token == kind && tryParseCurrentModifier()
    }

    private mutating func tryParseCurrentModifier() -> Bool {
        let start = mark()
        if nextCanFollowModifier() { return true }
        rewind(start)
        return false
    }

    // MARK: What can follow

    private mutating func nextCanFollowModifier() -> Bool {
        switch token {
        case .constKeyword:
            return nextToken() == .enumKeyword
        case .exportKeyword:
            nextToken()
            if token == .defaultKeyword { return lookAhead { $0.nextCanFollowDefaultKeyword() } }
            if token == .typeKeyword {
                return lookAhead {
                    $0.nextToken()
                    return $0.canFollowExportModifier()
                }
            }
            return canFollowExportModifier()
        case .defaultKeyword:
            return nextCanFollowDefaultKeyword()
        case .staticKeyword:
            nextToken()
            return canFollowModifier()
        case .getKeyword, .setKeyword:
            nextToken()
            return token == .openBracketToken || isLiteralPropertyName
        default:
            return nextIsOnSameLineAndCanFollowModifier()
        }
    }

    private mutating func nextCanFollowDefaultKeyword() -> Bool {
        switch nextToken() {
        case .classKeyword, .functionKeyword, .interfaceKeyword, .atToken: true
        case .abstractKeyword: lookAhead { $0.nextToken() == .classKeyword && !$0.hasPrecedingLineBreak }
        case .asyncKeyword: lookAhead { $0.nextToken() == .functionKeyword && !$0.hasPrecedingLineBreak }
        default: false
        }
    }

    private func canFollowExportModifier() -> Bool {
        token == .atToken || token != .asteriskToken && token != .asKeyword && token != .openBraceToken && canFollowModifier()
    }

    private func canFollowModifier() -> Bool {
        token == .openBracketToken || token == .openBraceToken || token == .asteriskToken || token == .dotDotDotToken
            || isLiteralPropertyName
    }

    private mutating func nextIsOnSameLineAndCanFollowModifier() -> Bool {
        nextToken()
        return !hasPrecedingLineBreak && canFollowModifier()
    }

    // MARK: Decorators

    private mutating func parseDecorator() -> Node {
        let pos = nodePos
        parseExpected(.atToken)
        let expression = withContext(.decoratorContext, true) { $0.parseDecoratorExpression() }
        return finish(factory.makeDecorator(expression: expression), pos)
    }

    private mutating func parseDecoratorExpression() -> Node {
        guard token == .awaitKeyword, contextFlags.has(.awaitContext) else { return parseLeftHandSideExpressionOrHigher() }
        // `@await` is not allowed here and would derail what follows. Take it as a missing name.
        let pos = nodePos
        let name = parseIdentifier(orReport: .expression_expected)
        nextToken()
        let member = parseMemberExpressionRest(pos, name, allowOptionalChain: true)
        return parseCallExpressionRest(pos, member)
    }

    // MARK: Declare

    /// Runs `body` in an ambient context if the modifiers include `declare`.
    @inline(__always)
    mutating func withAmbientContext(if modifiers: NodeList, _ body: (inout Parser) -> Node) -> Node {
        guard modifiers.modifierFlags.has(.ambient) else { return body(&self) }
        for modifier in modifiers { modifier.flags |= .ambient }
        return withContext(.ambient, true, body)
    }
}
