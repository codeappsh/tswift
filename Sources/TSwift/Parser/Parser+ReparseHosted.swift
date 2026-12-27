/// Tags that add something to the declaration below the comment.
extension Parser {
    mutating func reparseHosted(_ tag: Node, _ host: Node, _ comment: Node) {
        switch tag.kind {
        case .jsDocTypeTag: if tag.typeExpression.exists { applyType(tag.typeExpression, host) }
        case .jsDocSatisfiesTag: if tag.typeExpression.exists { applySatisfies(tag.typeExpression, host) }
        case .jsDocTemplateTag: applyTemplate(host, comment)
        case .jsDocParameterTag: applyParameter(tag, host, comment)
        case .jsDocThisTag: applyThis(tag, host)
        case .jsDocReturnTag: applyReturn(tag, host)
        case .jsDocReadonlyTag: applyModifier(.readonlyKeyword, tag, host)
        case .jsDocPrivateTag: applyModifier(.privateKeyword, tag, host)
        case .jsDocPublicTag: applyModifier(.publicKeyword, tag, host)
        case .jsDocProtectedTag: applyModifier(.protectedKeyword, tag, host)
        case .jsDocOverrideTag: applyModifier(.overrideKeyword, tag, host)
        case .jsDocImplementsTag: applyImplements(tag, host)
        case .jsDocAugmentsTag: applyAugments(tag, host)
        default: break
        }
    }

    // MARK: @type

    private mutating func applyType(_ expression: Node, _ host: Node) {
        if applyTypeToValue(expression, host) { return }
        // A type on a function gives its whole signature, if nothing in the function says otherwise.
        let function = functionHost(host)
        guard function.exists, function.typeParameters.isNone, function.type.isNone else { return }
        guard function.parameters.allSatisfy({ $0.type.isNone }), function.kind.hasFullSignature else { return }
        function.fullSignature = reparseType(expression)
        finishMutated(function)
    }

    private mutating func applyTypeToValue(_ expression: Node, _ host: Node) -> Bool {
        var target = host
        switch host.kind {
        case .variableStatement:
            target = host.declarationList.declarations.first { $0.type.isNone } ?? .none
        case .variableDeclaration, .exportAssignment, .propertyDeclaration, .propertyAssignment, .shorthandPropertyAssignment,
             .getAccessor, .parameter: break
        case .expressionStatement:
            target = host.expression
            guard target.kind == .binaryExpression, target.jsDeclarationKind != .none else { return false }
        case .returnStatement, .parenthesizedExpression:
            guard host.expression.exists else { return false }
            let type = reparseType(expression)
            host.expression = makeCast(type, host.expression, isAssertion: true)
            finishMutated(host)
            return true
        default: return false
        }
        guard target.exists, target.type.isNone else { return false }
        target.type = host.kind == .parameter ? reparseTypeLiteral(expression.asJSDocTypeExpression.type) : reparseType(expression)
        finishMutated(target)
        return true
    }

    private mutating func makeCast(_ type: Node, _ value: Node, isAssertion: Bool) -> Node {
        let (pos, end) = (value.pos, value.end)
        return finish(isAssertion ? factory.makeAsExpression(expression: value, type: type)
            : factory.makeSatisfiesExpression(expression: value, type: type), pos, end)
    }

    // MARK: @satisfies

    private mutating func applySatisfies(_ expression: Node, _ host: Node) {
        switch host.kind {
        case .variableStatement:
            if let declaration = host.declarationList.declarations.first(where: { $0.initializer.exists }) {
                wrapInitializer(declaration, expression)
            }
        case .variableDeclaration, .propertyDeclaration, .propertyAssignment: wrapInitializer(host, expression)
        case .shorthandPropertyAssignment:
            guard host.objectAssignmentInitializer.exists else { return }
            let type = reparseType(expression)
            host.objectAssignmentInitializer = makeCast(type, host.objectAssignmentInitializer, isAssertion: false)
            finishMutated(host)
        case .returnStatement, .parenthesizedExpression, .exportAssignment:
            guard host.expression.exists else { return }
            let type = reparseType(expression)
            host.expression = makeCast(type, host.expression, isAssertion: false)
            finishMutated(host)
        case .expressionStatement:
            let assignment = host.expression
            guard assignment.kind == .binaryExpression, assignment.jsDeclarationKind != .none else { return }
            let type = reparseType(expression)
            assignment.right = makeCast(type, assignment.right, isAssertion: false)
            finishMutated(assignment)
        default: break
        }
    }

    private mutating func wrapInitializer(_ node: Node, _ expression: Node) {
        guard node.initializer.exists else { return }
        let type = reparseType(expression)
        node.initializer = makeCast(type, node.initializer, isAssertion: false)
        finishMutated(node)
    }

    // MARK: Functions

    /// The function a comment describes: the declaration itself, or the function it assigns.
    private func functionHost(_ host: Node) -> Node {
        var function = host
        switch host.kind {
        case .variableStatement:
            let first = host.declarationList.declarations.first
            if first.exists { function = first.initializer }
        case .propertyAssignment, .propertyDeclaration: function = host.initializer
        case .exportAssignment, .returnStatement: function = host.expression
        case .expressionStatement: function = host.expression.rightMostAssigned
        default: break
        }
        while function.exists, function.kind == .satisfiesExpression { function = function.expression }
        return function.exists && function.kind.isFunctionLike ? function : .none
    }

    private mutating func applyTemplate(_ host: Node, _ comment: Node) {
        var target = functionHost(host)
        if target.exists {
            guard target.typeParameters.isEmpty, target.fullSignature.isNone else { return }
        } else {
            target = host
            guard target.kind.isClass, target.typeParameters.isNone else { return }
        }
        target.typeParameters = gatherTypeParameters(comment, isDefinition: false)
        finishMutated(target)
    }

    private mutating func applyParameter(_ tag: Node, _ host: Node, _ comment: Node) {
        let function = functionHost(host)
        guard function.exists, function.fullSignature.isNone else { return }
        let parameter = findParameter(of: function, tag, comment)
        guard parameter.exists else { return }
        if parameter.type.isNone, tag.typeExpression.exists {
            parameter.type = reparseTypeLiteral(tag.typeExpression.asJSDocTypeExpression.type)
        }
        if parameter.questionToken.isNone {
            let question = makeQuestionIfOptional(tag)
            if question.exists { parameter.questionToken = question }
        }
        finishMutated(parameter)
    }

    /// By name. Patterns and tags without a name go by position.
    private func findParameter(of function: Node, _ tag: Node, _ comment: Node) -> Node {
        let tags = comment.asJSDoc.tags.filter { $0.kind == .jsDocParameterTag }
        let tagIndex = tags.firstIndex(of: tag) ?? -1
        for (index, parameter) in function.parameters.enumerated() {
            guard parameter.name.kind == .identifier else {
                if index == tagIndex { return parameter }
                continue
            }
            guard tag.name.kind == .identifier else { continue }
            let name = tag.name.asIdentifier.text
            if parameter.name.asIdentifier.text == name || index == tagIndex && name.isEmpty { return parameter }
        }
        return .none
    }

    private mutating func applyThis(_ tag: Node, _ host: Node) {
        let function = functionHost(host)
        guard function.exists else { return }
        let old = function.parameters
        if let first = old.first(where: { _ in true }), first.name.kind == .thisKeyword || first.name.isIdentifier(named: "this") { return }
        let name = factory.makeIdentifier(text: WellKnown.text(of: .thisKeyword))
        let type = reparseType(tag.typeExpression)
        let parameter = factory.makeParameterDeclaration(modifiers: .none, dotDotDotToken: .none, name: name,
                                                         questionToken: .none, type: type, initializer: .none)
        finishReparsed(parameter, like: tag.tagName)
        function.parameters = factory.makeList([parameter] + old, pos: old.pos, end: old.end)
        finishMutated(function)
    }

    private mutating func applyReturn(_ tag: Node, _ host: Node) {
        let function = functionHost(host)
        guard function.exists, function.fullSignature.isNone, function.type.isNone, tag.typeExpression.exists else { return }
        function.type = reparseType(tag.typeExpression)
        finishMutated(function)
    }

    // MARK: Classes

    private mutating func applyModifier(_ keyword: Kind, _ tag: Node, _ host: Node) {
        let target = host.kind == .expressionStatement ? host.expression : host
        switch target.kind {
        case .methodDeclaration, .getAccessor, .setAccessor:
            // Members of an object literal have no modifiers.
            if parsingContexts & ParsingContext.objectLiteralMembers.bit != 0 { return }
        case .propertyDeclaration, .constructor, .binaryExpression: break
        default: return
        }
        let modifier = factory.makeToken(keyword)
        modifier.range = tag.range
        modifier.flags = contextFlags | .reparsed
        let old = target.modifiers
        let range = old.exists ? TextRange(old.pos, old.end) : tag.range
        target.modifiers = factory.makeModifierList(Array(old) + [modifier], pos: range.pos, end: range.end)
        finishMutated(target)
    }

    private func heritageClause(of host: Node, _ keyword: Kind) -> Node {
        host.heritageClauses.first { $0.asHeritageClause.token == keyword } ?? .none
    }

    private mutating func applyImplements(_ tag: Node, _ host: Node) {
        guard host.kind.isClass else { return }
        let name = tag.className
        let copy = reparse(name)
        let clause = heritageClause(of: host, .implementsKeyword)
        if clause.exists {
            let old = clause.types
            clause.types = factory.makeList(Array(old) + [copy], pos: old.pos, end: old.end)
            finishMutated(clause)
            return
        }
        let types = factory.makeList([copy], pos: name.pos, end: name.end)
        let added = factory.makeHeritageClause(token: .implementsKeyword, types: types)
        finishReparsed(added, like: name)
        let old = host.heritageClauses
        let range = old.exists ? TextRange(old.pos, old.end) : name.range
        host.heritageClauses = factory.makeList(Array(old) + [added], pos: range.pos, end: range.end)
        finishMutated(host)
    }

    /// `@extends {Base<string>}` gives the type arguments for `extends Base`.
    private mutating func applyAugments(_ tag: Node, _ host: Node) {
        guard host.kind.isClass else { return }
        let clause = heritageClause(of: host, .extendsKeyword)
        guard clause.exists, clause.types.count == 1 else { return }
        let target = clause.types[0]
        let source = tag.className.asTypeReferenceNode
        guard target.typeArguments.isNone, source.typeArguments.exists, target.expression.kind != .nullKeyword else { return }
        guard !target.expression.isEntityName() || isSameName(target.expression, source.typeName) else { return }
        let copies = source.typeArguments.map { reparse($0) }
        target.typeArguments = factory.makeList(copies, pos: source.typeArguments.pos, end: source.typeArguments.end)
        finishMutated(target)
    }

    private func isSameName(_ expression: Node, _ name: Node) -> Bool {
        if expression.kind == .identifier, name.kind == .identifier { return expression.text == name.text }
        guard expression.kind == .propertyAccessExpression, name.kind == .qualifiedName else { return false }
        return expression.name.text == name.asQualifiedName.right.text && isSameName(expression.expression, name.asQualifiedName.left)
    }
}

extension Kind {
    fileprivate var isClass: Bool { self == .classDeclaration || self == .classExpression }

    fileprivate var hasFullSignature: Bool {
        switch self {
        case .functionDeclaration, .functionExpression, .arrowFunction, .methodDeclaration, .constructor, .getAccessor,
             .setAccessor: true
        default: false
        }
    }
}
