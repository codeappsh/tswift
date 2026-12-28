/// What type of value the code around the cursor expects.
extension CompletionSearch {
    /// Finds values that could be typed as they are, and the name that is most likely meant.
    func findExpectedValues() {
        guard previousToken.exists else { return }
        var expected = expectedType
        if expected.isNone { expected = constraint(ofTypeArgumentAround: previousToken) }
        guard expected.exists else { return }
        let types: Slice<Type> = expected.isUnion ? expected.types : .of(expected)
        if !previousToken.isStringLiteralLike, !isJSXNameExpected {
            literals = types.filter { ($0.isStringLiteral || $0.isNumberLiteral || $0.isBigIntLiteral) && !$0.isEnumLiteral }.map(\.value)
        }
        recommended = types.firstNonNil { type in
            let symbol = type.symbol
            guard symbol.exists, symbol.flags.has(.enumMember | .enum | .class), !symbol.isAbstractClass else { return .none }
            return firstVisible(symbol, from: previousToken)
        }
    }

    private var expectedType: Type {
        let parent = previousToken.parent
        switch previousToken.kind {
        case .identifier: return expectedType(of: previousToken, .none)
        case .equalsToken:
            return switch parent.kind {
            case .variableDeclaration: checker.contextualType(parent.initializer, .none)
            case .binaryExpression: checker.getTypeAtLocation(parent.asBinaryExpression.left)
            case .jsxAttribute: checker.getContextualTypeForJsxAttribute(parent, .none)
            default: .none
            }
        case .newKeyword: return checker.contextualType(parent, .none)
        case .caseKeyword: return parent.kind == .caseClause ? switchedType(parent) : .none
        case .openBraceToken:
            let isAttribute = parent.kind == .jsxExpression && parent.parent.kind != .jsxElement && parent.parent.kind != .jsxFragment
            return isAttribute ? checker.getContextualTypeForJsxAttribute(parent.parent, .none) : .none
        case .openBracketToken: return parent.kind == .arrayLiteralExpression ? expectedElement(of: parent) : .none
        case .commaToken where parent.kind == .arrayLiteralExpression: return expectedElement(of: parent)
        case .closeBracketToken: return .none
        case .questionToken: return parent.kind == .conditionalExpression ? expectedArgumentOrType(parent) : .none
        case .colonToken where parent.kind == .conditionalExpression: return expectedArgumentOrType(parent)
        case .equalsEqualsToken, .equalsEqualsEqualsToken, .exclamationEqualsToken, .exclamationEqualsEqualsToken:
            return parent.kind == .binaryExpression ? checker.getTypeAtLocation(parent.asBinaryExpression.left) : .none
        default: return expectedArgumentOrType(previousToken)
        }
    }

    private func expectedElement(of array: Node) -> Type {
        let type = checker.contextualType(array, .none)
        return type.exists ? checker.getContextualTypeForArrayLiteralAtPosition(type, array, position) : .none
    }

    private func expectedArgumentOrType(_ node: Node) -> Type {
        if let argument = argument(at: node) { return checker.getContextualTypeForArgumentAtIndex(argument.call, argument.index) }
        let type = checker.contextualType(node, .ignoreNodeInferences)
        return type.exists ? type : checker.contextualType(node, .none)
    }

    func switchedType(_ clause: Node) -> Type { checker.getTypeAtLocation(clause.parent.parent.expression) }

    /// What a value has to be because of what is around it, comparisons included.
    func expectedType(of value: Node, _ flags: ContextFlags) -> Type {
        let parent = walkUpParenthesizedExpressions(value.parent)
        switch parent.kind {
        case .newExpression: return checker.contextualType(parent, flags)
        case .caseClause: return switchedType(parent)
        case .binaryExpression where parent.asBinaryExpression.operatorToken.kind.isEquality:
            let (left, right) = (parent.asBinaryExpression.left, parent.asBinaryExpression.right)
            return checker.getTypeAtLocation(value == right ? left : right)
        default: return checker.contextualType(value, flags)
        }
    }

    // MARK: Arguments

    struct Argument {
        let call: Node
        let index: Int
        /// How many arguments the call has, with one that is about to be typed.
        let count: Int
    }

    /// The argument that `node` is, comes before, or is a part of.
    func argument(at node: Node) -> Argument? {
        let parent = node.parent
        if isJsxOpeningLikeElement(parent) { return Argument(call: parent, index: 0, count: 1) }
        if parent.kind == .callExpression || parent.kind == .newExpression { return argument(at: node, of: parent) }
        let isInside = navigator.isInString(position, after: node)
        if parent.kind == .taggedTemplateExpression, node.kind == .noSubstitutionTemplateLiteral {
            return isInside ? Argument(call: parent, index: 0, count: 1) : nil
        }
        let template = parent.kind == .templateSpan ? parent.parent : parent
        guard template.kind == .templateExpression, template.parent.kind == .taggedTemplateExpression else { return nil }
        let spans = template.asTemplateExpression.templateSpans
        let call = template.parent
        if node.kind == .templateHead { return Argument(call: call, index: isInside ? 0 : 1, count: spans.count + 1) }
        if node.kind == .templateTail, !isInside { return nil }
        let span = spans.nodes.index(of: parent)
        let index = !isTemplateLiteralKind(node.kind) ? span + 1 : isInside ? 0 : span + 2
        return Argument(call: call, index: index, count: spans.count + 1)
    }

    private func argument(at node: Node, of call: Node) -> Argument? {
        let list = call.arguments
        guard list.exists, node.kind != .lessThanToken else { return nil }
        let isOpening = node.kind == .openParenToken
        guard isOpening || list.pos <= node.pos && node.end <= list.end else { return nil }
        let parts = partsOfList(list, in: call)
        let before = isOpening ? 0 : countArguments(parts.prefix { $0 != node })
        // A comma counts for the argument after it.
        let index = node.kind == .commaToken ? countArguments(parts.prefix { $0 != node } + [node]) : before
        let endsWithComma = parts.last.map { $0.kind == .commaToken } ?? false
        return Argument(call: call, index: index, count: countArguments(parts[...]) + (endsWithComma ? 1 : 0))
    }

    private func partsOfList(_ list: NodeList, in call: Node) -> [Node] {
        var (parts, pos) = ([Node](), list.pos)
        for node in list.nodes {
            parts += navigator.tokens(from: pos, to: node.pos, in: call)
            parts.append(node)
            pos = node.end
        }
        return parts + navigator.tokens(from: pos, to: list.end, in: call)
    }

    /// How many arguments are complete, which is one for each comma and for the last one without. A spread tuple counts
    /// for as many as it has.
    private func countArguments(_ parts: ArraySlice<Node>) -> Int {
        var (count, isAfterArgument) = (0, false)
        for part in parts {
            if part.kind == .commaToken {
                if !isAfterArgument { count += 1 }
                isAfterArgument = false
            } else {
                count += part.kind == .spreadElement ? requiredLength(ofSpread: part) : 1
                isAfterArgument = true
            }
        }
        return count
    }

    private func requiredLength(ofSpread spread: Node) -> Int {
        let type = checker.getTypeAtLocation(spread.expression)
        guard isTupleType(type) else { return 0 }
        let tuple = type.target
        let fixed = tuple.elementInfos.prefix(tuple.fixedLength)
        let optional = fixed.findIndex { !$0.flags.has(.required) }
        return optional < 0 ? tuple.fixedLength : optional
    }
}

extension Kind {
    var isEquality: Bool {
        self == .equalsEqualsToken || self == .equalsEqualsEqualsToken || self == .exclamationEqualsToken
            || self == .exclamationEqualsEqualsToken
    }
}

extension Symbol {
    fileprivate var isAbstractClass: Bool {
        guard flags.has(.class) else { return false }
        let declaration = getClassLikeDeclarationOfSymbol(self)
        return declaration.exists && hasSyntacticModifier(declaration, .abstract)
    }
}
