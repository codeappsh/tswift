extension Parser {
    mutating func parseStatement() -> Node {
        switch token {
        case .semicolonToken: return parseEmptyStatement()
        case .openBraceToken: return parseBlock()
        case .varKeyword: return parseVariableStatement(nodePos, jsDocMark, .none)
        case .letKeyword:
            if isLetDeclaration() { return parseVariableStatement(nodePos, jsDocMark, .none) }
        case .awaitKeyword:
            if isAwaitUsingDeclaration() { return parseVariableStatement(nodePos, jsDocMark, .none) }
        case .usingKeyword:
            if isUsingDeclaration() { return parseVariableStatement(nodePos, jsDocMark, .none) }
        case .functionKeyword: return parseFunctionDeclaration(nodePos, jsDocMark, .none)
        case .classKeyword: return parseClass(.classDeclaration, nodePos, jsDocMark, .none)
        case .ifKeyword: return parseIfStatement()
        case .doKeyword: return parseDoStatement()
        case .whileKeyword: return parseWhileStatement()
        case .forKeyword: return parseForStatement()
        case .continueKeyword, .breakKeyword: return parseBreakOrContinueStatement()
        case .returnKeyword: return parseReturnStatement()
        case .withKeyword: return parseWithStatement()
        case .switchKeyword: return parseSwitchStatement()
        case .throwKeyword: return parseThrowStatement()
        case .tryKeyword, .catchKeyword, .finallyKeyword: return parseTryStatement()
        case .debuggerKeyword: return parseDebuggerStatement()
        case .atToken: return parseDeclaration()
        case .asyncKeyword, .interfaceKeyword, .typeKeyword, .moduleKeyword, .namespaceKeyword, .declareKeyword,
             .constKeyword, .enumKeyword, .exportKeyword, .importKeyword, .privateKeyword, .protectedKeyword,
             .publicKeyword, .abstractKeyword, .accessorKeyword, .staticKeyword, .readonlyKeyword, .globalKeyword:
            if isStartOfDeclaration() { return parseDeclaration() }
        default: break
        }
        return parseExpressionOrLabeledStatement()
    }

    /// `let` starts a declaration if a name, `{` or `[` follows.
    private mutating func isLetDeclaration() -> Bool {
        lookAhead {
            $0.nextToken()
            return $0.isBindingIdentifier() || $0.token == .openBraceToken || $0.token == .openBracketToken
        }
    }

    /// Finishes a node and attaches the JSDoc comments that came before it.
    @inline(__always)
    mutating func finish(_ node: Node, _ pos: Int, _ jsDoc: JSDocMark) -> Node {
        let result = finish(node, pos)
        if _slowPath(jsDoc.exists) { attachJSDoc(to: result, jsDoc) }
        return result
    }

    // MARK: Blocks

    mutating func parseBlock(ignoreMissingOpenBrace: Bool = false, orReport message: Message? = nil) -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let openBracePosition = scanner.tokenStart
        let openBraceParsed: Bool
        if let message { openBraceParsed = parseExpected(.openBraceToken, or: message) }
        else { openBraceParsed = parseExpected(.openBraceToken) }
        guard openBraceParsed || ignoreMissingOpenBrace else {
            return finish(factory.makeBlock(statements: makeMissingList(), multiLine: false), pos, jsDoc)
        }
        let multiLine = hasPrecedingLineBreak
        let statements = parseList(.blockStatements) { $0.parseStatement() }
        parseExpectedMatchingBrackets(.openBraceToken, .closeBraceToken, openParsed: openBraceParsed,
                                      openPosition: openBracePosition)
        let result = finish(factory.makeBlock(statements: statements, multiLine: multiLine), pos, jsDoc)
        if token == .equalsToken {
            error(.declaration_or_statement_expected_This_follows_a_block_of_statements_so_if_you_intended_to_write_a_destructuring_assignment_you_might_need_to_wrap_the_whole_assignment_in_parentheses)
            nextToken()
        }
        return result
    }

    private mutating func parseEmptyStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.semicolonToken)
        return finish(factory.makeEmptyStatement(), pos, jsDoc)
    }

    // MARK: Conditions and loops

    private mutating func parseParenthesizedCondition() -> Node {
        let openParenPosition = scanner.tokenStart
        let openParenParsed = parseExpected(.openParenToken)
        let expression = parseExpressionAllowIn()
        parseExpectedMatchingBrackets(.openParenToken, .closeParenToken, openParsed: openParenParsed,
                                      openPosition: openParenPosition)
        return expression
    }

    private mutating func parseIfStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.ifKeyword)
        let expression = parseParenthesizedCondition()
        let thenStatement = parseStatement()
        let elseStatement = parseOptional(.elseKeyword) ? parseStatement() : .none
        return finish(factory.makeIfStatement(expression: expression, thenStatement: thenStatement,
                                              elseStatement: elseStatement), pos, jsDoc)
    }

    private mutating func parseDoStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.doKeyword)
        let statement = parseStatement()
        parseExpected(.whileKeyword)
        let expression = parseParenthesizedCondition()
        // Browsers accept `do;while(0) x`, so the semicolon is optional even without a line break.
        _ = parseOptional(.semicolonToken)
        return finish(factory.makeDoStatement(statement: statement, expression: expression), pos, jsDoc)
    }

    private mutating func parseWhileStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.whileKeyword)
        let expression = parseParenthesizedCondition()
        let statement = parseStatement()
        return finish(factory.makeWhileStatement(expression: expression, statement: statement), pos, jsDoc)
    }

    private mutating func parseForStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.forKeyword)
        let awaitToken = parseOptionalToken(.awaitKeyword)
        parseExpected(.openParenToken)
        let initializer = parseForInitializer()
        let result: Node
        if awaitToken.exists ? parseExpected(.ofKeyword) : parseOptional(.ofKeyword) {
            let expression = withContext(.disallowInContext, false) { $0.parseAssignmentExpression() }
            parseExpected(.closeParenToken)
            let statement = parseStatement()
            result = factory.makeForInOrOfStatement(.forOfStatement, awaitModifier: awaitToken, initializer: initializer,
                                                    expression: expression, statement: statement)
        } else if parseOptional(.inKeyword) {
            let expression = parseExpressionAllowIn()
            parseExpected(.closeParenToken)
            let statement = parseStatement()
            result = factory.makeForInOrOfStatement(.forInStatement, awaitModifier: .none, initializer: initializer,
                                                    expression: expression, statement: statement)
        } else {
            parseExpected(.semicolonToken)
            let hasCondition = token != .semicolonToken && token != .closeParenToken
            let condition = hasCondition ? parseExpressionAllowIn() : .none
            parseExpected(.semicolonToken)
            let incrementor = token != .closeParenToken ? parseExpressionAllowIn() : .none
            parseExpected(.closeParenToken)
            let statement = parseStatement()
            result = factory.makeForStatement(initializer: initializer, condition: condition,
                                              incrementor: incrementor, statement: statement)
        }
        return finish(result, pos, jsDoc)
    }

    private mutating func parseForInitializer() -> Node {
        let isDeclaration = switch token {
        case .semicolonToken: false
        case .varKeyword, .letKeyword, .constKeyword: true
        case .usingKeyword: lookAhead { $0.nextIsBindingIdentifierOrObjectPatternOnSameLine(disallowOf: true) }
        case .awaitKeyword: isAwaitUsingDeclaration()
        default: false
        }
        if isDeclaration { return parseVariableDeclarationList(inForInitializer: true) }
        if token == .semicolonToken { return .none }
        return withContext(.disallowInContext, true) { $0.parseExpression() }
    }

    // MARK: Jumps

    private mutating func parseBreakOrContinueStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let isBreak = token == .breakKeyword
        nextToken()
        let label = canParseSemicolon() ? .none : parseIdentifier()
        parseSemicolon()
        let result = isBreak ? factory.makeBreakStatement(label: label) : factory.makeContinueStatement(label: label)
        return finish(result, pos, jsDoc)
    }

    private mutating func parseReturnStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.returnKeyword)
        let expression = canParseSemicolon() ? .none : parseExpressionAllowIn()
        parseSemicolon()
        return finish(factory.makeReturnStatement(expression: expression), pos, jsDoc)
    }

    private mutating func parseThrowStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.throwKeyword)
        // A line break ends the statement here. The checker reports the missing expression.
        let expression = hasPrecedingLineBreak ? makeMissingIdentifier() : parseExpressionAllowIn()
        if !tryParseSemicolon() { reportMissingSemicolon(after: expression) }
        return finish(factory.makeThrowStatement(expression: expression), pos, jsDoc)
    }

    // MARK: Other statements

    private mutating func parseWithStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.withKeyword)
        let expression = parseParenthesizedCondition()
        let statement = withContext(.inWithStatement, true) { $0.parseStatement() }
        return finish(factory.makeWithStatement(expression: expression, statement: statement), pos, jsDoc)
    }

    private mutating func parseSwitchStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.switchKeyword)
        parseExpected(.openParenToken)
        let expression = parseExpressionAllowIn()
        parseExpected(.closeParenToken)
        let caseBlock = parseCaseBlock()
        return finish(factory.makeSwitchStatement(expression: expression, caseBlock: caseBlock), pos, jsDoc)
    }

    private mutating func parseCaseBlock() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.openBraceToken)
        let clauses = parseList(.switchClauses) { $0.parseCaseOrDefaultClause() }
        parseExpected(.closeBraceToken)
        return finish(factory.makeCaseBlock(clauses: clauses), pos, jsDoc)
    }

    private mutating func parseCaseOrDefaultClause() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        let isCase = token == .caseKeyword
        parseExpected(isCase ? .caseKeyword : .defaultKeyword)
        let expression = isCase ? parseExpressionAllowIn() : .none
        parseExpected(.colonToken)
        let statements = parseList(.switchClauseStatements) { $0.parseStatement() }
        let result = isCase ? factory.makeCaseClause(expression: expression, statements: statements)
            : factory.makeDefaultClause(statements: statements)
        return finish(result, pos, jsDoc)
    }

    private mutating func parseTryStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.tryKeyword)
        let tryBlock = parseBlock()
        let catchClause = token == .catchKeyword ? parseCatchClause() : .none
        var finallyBlock = Node.none
        // Without a catch clause there must be a finally block, so parse one whatever comes.
        if catchClause.isNone || token == .finallyKeyword {
            parseExpected(.finallyKeyword, or: .x_catch_or_finally_expected)
            finallyBlock = parseBlock()
        }
        return finish(factory.makeTryStatement(tryBlock: tryBlock, catchClause: catchClause,
                                               finallyBlock: finallyBlock), pos, jsDoc)
    }

    private mutating func parseCatchClause() -> Node {
        let pos = nodePos
        parseExpected(.catchKeyword)
        var variable = Node.none
        if parseOptional(.openParenToken) {
            variable = parseVariableDeclaration(allowExclamation: false)
            parseExpected(.closeParenToken)
        }
        let block = parseBlock()
        return finish(factory.makeCatchClause(variableDeclaration: variable, block: block), pos)
    }

    private mutating func parseDebuggerStatement() -> Node {
        let (pos, jsDoc) = (nodePos, jsDocMark)
        parseExpected(.debuggerKeyword)
        parseSemicolon()
        return finish(factory.makeDebuggerStatement(), pos, jsDoc)
    }

    private mutating func parseExpressionOrLabeledStatement() -> Node {
        let pos = nodePos
        // In `/** ... */ (x)`, the comment belongs to the parentheses, not to the statement.
        let jsDoc = token == .openParenToken ? JSDocMark(flags: .none) : jsDocMark
        let labelJSDoc = jsDocMark
        // Parse an expression first; if it is just a name and a colon follows, it was a label.
        let expression = parseExpression()
        if expression.kind == .identifier, parseOptional(.colonToken) {
            let statement = parseStatement()
            return finish(factory.makeLabeledStatement(label: expression, statement: statement), pos, labelJSDoc)
        }
        if !tryParseSemicolon() { reportMissingSemicolon(after: expression) }
        return finish(factory.makeExpressionStatement(expression: expression), pos, jsDoc)
    }
}
