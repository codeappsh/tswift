/// Finds out how the function at the cursor is called, to write the rest of the call. Must run inside of its checker.
struct CallSearch {
    let checker: Checker
    let navigator: FileNavigator
    /// Right behind the name.
    let position: Int

    /// What to put behind the name. Nothing if that isn't a function, or if it is only passed along or called already.
    func run() -> String? {
        guard let function = calledExpression, !isFollowedByMore else { return nil }
        let isNew = function.parent.kind == .newExpression && function.parent.expression == function
        // Classes and components can be called sometimes, but mostly aren't.
        guard isNew || !startsWithCapital, isNew || !isPassedAlong(function) else { return nil }
        let signatures = checker.getSignaturesOfType(checker.getTypeAtLocation(function), isNew ? .construct : .call)
        guard !signatures.isEmpty else { return nil }
        if let arguments = CallArguments(of: signatures, checker, receiver: receiver(of: function)) { return arguments.snippet }
        return signatures.every { $0.parameters.isEmpty } ? "()$0" : "($1)$0"
    }

    // MARK: The name

    private var name: Node { navigator.nameTouching(position) }

    /// `list.map` for its `map`.
    private var calledExpression: Node? {
        guard navigator.comment(at: position) == nil else { return nil }
        let name = name
        guard name.kind == .identifier || name.kind == .privateIdentifier, !name.isMissing, name.end == position else { return nil }
        let isMember = name.parent.kind == .propertyAccessExpression && name.parent.asPropertyAccessExpression.name == name
        let expression = isMember ? name.parent : name
        guard isExpressionNode(expression), !isPartOfTypeNode(expression), !isInTypeQuery(name), !isJsxTagName(expression) else { return nil }
        return isUsedAsValue(expression) ? nil : expression
    }

    private var startsWithCapital: Bool {
        let first = name.text[0]
        return first >= UInt8(ascii: "A") && first <= UInt8(ascii: "Z")
    }

    private var isFollowedByMore: Bool {
        let source = navigator.source
        var next = position
        while next < source.count, source[next] == UInt8(ascii: " ") || source[next] == UInt8(ascii: "\t") { next += 1 }
        guard next < source.count else { return false }
        return "(.`[<=!".utf8.contains(source[next]) || source[next] == UInt8(ascii: "?") && next + 1 < source.count && source[next + 1] == UInt8(ascii: ".")
    }

    private func receiver(of function: Node) -> Type {
        function.kind == .propertyAccessExpression ? checker.getTypeAtLocation(function.expression) : .none
    }

    // MARK: Functions that aren't called

    /// Places where the function itself is meant.
    private func isUsedAsValue(_ expression: Node) -> Bool {
        let parent = expression.parent
        switch parent.kind {
        case .typeOfExpression, .deleteExpression, .exportAssignment, .shorthandPropertyAssignment, .exportSpecifier, .expressionWithTypeArguments:
            return true
        case .binaryExpression:
            let binary = parent.asBinaryExpression
            return binary.right == expression && binary.operatorToken.kind == .equalsToken && isCommonJSExport(binary.left)
        default: return isEventProperty(expression)
        }
    }

    private func isCommonJSExport(_ node: Node) -> Bool {
        let text = getTextOfNode(node).string
        return text.hasPrefix("module.exports") || text.hasPrefix("exports.")
    }

    /// `window.onload`, which can be missing and is there to be set. Without strict checks, its type doesn't say that.
    private func isEventProperty(_ expression: Node) -> Bool {
        let symbol = checker.getSymbolAtLocation(expression.kind == .propertyAccessExpression ? expression.name : expression, true)
        guard symbol.exists, symbol.valueDeclaration.exists else { return false }
        let declaration = symbol.valueDeclaration
        guard declaration.kind == .propertySignature || declaration.kind == .propertyDeclaration else { return false }
        return declaration.questionToken.exists || declaration.type.exists && declaration.type.kind == .unionType
    }

    private func takesFunction(_ wanted: Type) -> Bool {
        guard wanted.exists, !isTypeAny(wanted) else { return false }
        return someType(wanted) { !checker.getCallSignatures($0).isEmpty || $0 == checker.globalFunctionType }
    }

    /// The value of something like `onClick`, also when nobody knows its type.
    private func isHandler(_ function: Node) -> Bool {
        let parent = function.parent
        let owner = parent.kind == .jsxExpression ? parent.parent : parent
        guard owner.kind == .jsxAttribute || owner.kind == .propertyAssignment, owner.name.exists, owner.name.kind == .identifier else { return false }
        let name = owner.name.text
        return name.count > 2 && name.hasPrefix(Text("on")) && name[2] >= UInt8(ascii: "A") && name[2] <= UInt8(ascii: "Z")
    }

    /// `onClick={handle}`: what is wanted here is a function, and calling this one doesn't give another.
    private func isPassedAlong(_ function: Node) -> Bool {
        guard isHandler(function) || takesFunction(checker.contextualType(function, .none)) else { return false }
        return !checker.getCallSignatures(checker.getTypeAtLocation(function)).some {
            !checker.getCallSignatures(checker.getReturnTypeOfSignature($0)).isEmpty
        }
    }
}
