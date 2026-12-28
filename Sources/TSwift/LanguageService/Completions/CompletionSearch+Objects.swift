/// Property names inside of object literals, destructuring and types.
extension CompletionSearch {
    // MARK: Object literals and destructuring

    func collectObjectMembers() -> Outcome {
        guard contextToken.exists, contextToken.kind != .dotDotDotToken else { return .notThisPlace }
        let container = objectAroundCursor
        guard container.exists else { return .notThisPlace }
        group = .objectProperty
        return container.kind == .objectLiteralExpression ? collectLiteralMembers(container) : collectPatternMembers(container)
    }

    private func collectLiteralMembers(_ literal: Node) -> Outcome {
        let expected = expectedType(ofObject: literal)
        guard expected.exists else { return literal.flags.has(.inWithStatement) ? .nothingFits : .notThisPlace }
        let withoutOwnNames = checker.contextualType(literal, .ignoreNodeInferences)
        let type = withoutOwnNames.exists ? withoutOwnNames : expected
        let hasNumbers = checker.getNumberIndexType(type).exists
        allowsNewNames = hasNumbers || checker.getStringIndexType(type).exists
        let members = properties(expected, withoutOwnNames, for: literal)
        if members.isEmpty, !hasNumbers { return .notThisPlace }
        addMissing(members, existing: literal.properties.nodes)
        return .found
    }

    private func collectPatternMembers(_ pattern: Node) -> Outcome {
        allowsNewNames = false
        guard hasKnownType(pattern.parent.rootDeclaration) else { return .found }
        let type = checker.getTypeAtLocation(pattern)
        if type.isNone { return .nothingFits }
        let members = checker.getPropertiesOfType(type).filtered { checker.isPropertyAccessible(pattern, false, false, type, $0) }
        addMissing(members, existing: pattern.elements.nodes)
        return .found
    }

    /// Whether the type of a variable comes from elsewhere than from the pattern that takes it apart.
    private func hasKnownType(_ declaration: Node) -> Bool {
        if declaration.initializer.exists || declaration.type.exists { return true }
        if declaration.parent.parent.kind == .forOfStatement { return true }
        guard declaration.kind == .parameter else { return false }
        let function = declaration.parent
        if isExpression(function) { return checker.contextualType(function, .none).exists }
        guard function.kind == .methodDeclaration || function.kind == .setAccessor else { return false }
        return isExpression(function.parent) && checker.contextualType(function.parent, .none).exists
    }

    private func expectedType(ofObject literal: Node) -> Type {
        let type = checker.contextualType(literal, .none)
        if type.exists { return type }
        let parent = walkUpParenthesizedExpressions(literal.parent)
        if parent.kind == .binaryExpression, parent.asBinaryExpression.operatorToken.kind == .equalsToken,
           literal == parent.asBinaryExpression.left {
            return checker.getTypeAtLocation(parent)
        }
        return isExpression(parent) ? checker.contextualType(parent, .none) : .none
    }

    /// The literal or pattern whose property names can be typed at the cursor.
    private var objectAroundCursor: Node {
        let parent = contextToken.parent
        func literal(_ node: Node) -> Node { node.exists && node.kind == .objectLiteralExpression ? node : .none }
        switch contextToken.kind {
        case .openBraceToken, .commaToken: return parent.kind == .objectBindingPattern ? parent : literal(parent)
        case .asteriskToken: return parent.kind == .methodDeclaration ? literal(parent.parent) : .none
        case .asyncKeyword: return literal(parent.parent)
        case .identifier:
            if parent.kind == .shorthandPropertyAssignment, contextToken.text == "async" || !isOnCursorLine(contextToken.end) {
                return literal(parent.parent)
            }
        default:
            let member = parent.parent
            if member.exists, member.kind == .methodDeclaration || member.kind == .getAccessor || member.kind == .setAccessor,
               literal(member.parent).exists { return member.parent }
        }
        if parent.kind == .spreadAssignment, literal(parent.parent).exists { return parent.parent }
        // A property that is finished, with only its comma missing.
        let property = contextToken.kind == .colonToken ? .none : propertyEnding(with: contextToken)
        return property.exists ? literal(property.parent) : .none
    }

    func propertyEnding(with token: Node) -> Node {
        let property = findAncestor(token.parent) { $0.kind == .propertyAssignment }
        return property.exists && navigator.lastToken(of: property) == token ? property : .none
    }

    // MARK: Members that are missing

    /// The properties an object or a list of attributes should have. `withoutOwnNames` is the same type without what
    /// it takes from the object itself, or else every name that is typed would be its own suggestion.
    func properties(_ expected: Type, _ withoutOwnNames: Type, for object: Node) -> Slice<Symbol> {
        let isDifferent = withoutOwnNames.exists && withoutOwnNames != expected
        let types: Slice<Type> = expected.isUnion ? expected.types : .of(expected)
        var type = checker.getUnionType(types.filtered { checker.getPromisedTypeOfPromise($0).isNone })
        if isDifferent, !withoutOwnNames.flags.has(.anyOrUnknown) { type = checker.getUnionType(.of(type, withoutOwnNames)) }
        let members = membersOfObjects(in: type, for: object)
        if type.isClass, hasHiddenMembers(members) { return .none }
        guard isDifferent else { return members }
        return members.filtered { $0.declarationList.isEmpty || $0.declarationList.some { $0.parent != object } }
    }

    /// Leaves out what is no plain object, such as arrays and functions.
    private func membersOfObjects(in type: Type, for object: Node) -> Slice<Symbol> {
        guard type.isUnion else { return checker.getApparentProperties(type) }
        return checker.getAllPossiblePropertiesOfTypes(type.types.filtered {
            !($0.flags.has(.primitive) || checker.isArrayLikeType($0) || checker.isTypeInvalidDueToUnionDiscriminant($0, object)
                || checker.typeHasCallOrConstructSignatures($0) || $0.isClass && hasHiddenMembers(checker.getApparentProperties($0)))
        })
    }

    private func hasHiddenMembers(_ members: Slice<Symbol>) -> Bool {
        members.some { getDeclarationModifierFlagsFromSymbol($0).has(.nonPublicAccessibilityModifier) }
    }

    /// Adds the members that are not there yet. Those that a spread brings come last.
    func addMissing(_ members: Slice<Symbol>, existing: Slice<Node>) {
        var (names, spread): (Set<Text>, Set<Text>) = ([], [])
        for member in existing where !isEditing(member) {
            if member.kind == .spreadAssignment || member.kind == .jsxSpreadAttribute {
                spread.formUnion(namesInSpread(member.expression))
            } else if let name = member.typedPropertyName {
                names.insert(name)
            }
        }
        for member in members where !names.contains(member.name) {
            let rank: CompletionItem.Rank = spread.contains(member.name) ? .spreadMember
                : member.flags.has(.optional) ? .optionalMember : .normal
            add(member, rank)
        }
    }

    private func namesInSpread(_ expression: Node) -> [Text] {
        let symbol = checker.getSymbolAtLocation(expression, true)
        guard symbol.exists else { return [] }
        let type = checker.getTypeOfSymbolAtLocation(symbol, expression)
        return type.exists && type.flags.has(.structuredType) ? checker.getPropertiesOfType(type).map(\.name) : []
    }

    // MARK: Type literals

    /// `f<{ | }>()`, where the type has to have certain properties.
    func collectTypeLiteralMembers() -> Outcome {
        let literal = typeLiteralAroundCursor
        guard literal.exists else { return .notThisPlace }
        let type = literal.parent.kind == .intersectionType ? literal.parent : literal
        let expected = constraint(ofTypeArgumentAround: type)
        guard expected.exists else { return .notThisPlace }
        let existing = Set(allProperties(of: checker.getTypeFromTypeNode(type)).map(\.name))
        add(allProperties(of: expected).filtered { !existing.contains($0.name) })
        group = .objectProperty
        allowsNewNames = true
        return .found
    }

    private var typeLiteralAroundCursor: Node {
        guard contextToken.exists else { return .none }
        let parent = contextToken.parent
        switch contextToken.kind {
        case .openBraceToken: return parent.kind == .typeLiteral ? parent : .none
        case .semicolonToken, .commaToken, .identifier:
            return parent.kind == .propertySignature && parent.parent.kind == .typeLiteral ? parent.parent : .none
        default: return .none
        }
    }

    /// What a part of a type argument has to be, such as the value of `x` in `f<{ x: | }>()`.
    func constraint(ofTypeArgumentAround node: Node) -> Type {
        if node.isNone { return .none }
        if isTypeNode(node) {
            let constraint = checker.getTypeArgumentConstraint(node)
            if constraint.exists { return constraint }
        }
        let outer = constraint(ofTypeArgumentAround: node.parent)
        if outer.isNone { return .none }
        switch node.kind {
        case .propertySignature: return checker.getTypeOfPropertyOfContextualType(outer, node.symbol.name)
        case .colonToken: return node.parent.kind == .propertySignature ? outer : .none
        case .intersectionType, .typeLiteral, .unionType: return outer
        case .openBracketToken: return checker.getElementTypeOfArrayType(outer)
        default: return .none
        }
    }
}

extension Node {
    /// The property that a member of an object, a pattern or a tag is about, if it is written out.
    fileprivate var typedPropertyName: Text? {
        switch kind {
        case .jsxAttribute: return name.text
        case .bindingElement where propertyName.exists: return propertyName.kind == .identifier ? propertyName.text : nil
        case .propertyAssignment, .shorthandPropertyAssignment, .bindingElement, .methodDeclaration, .getAccessor, .setAccessor:
            let name = getNameOfDeclaration(self)
            return name.exists && isPropertyNameLiteral(name) && !name.text.isEmpty ? name.text : nil
        default: return nil
        }
    }
}
