/// The start shared by all tags: `@name`, and how far the text after it is indented.
struct JSDocTagStart {
    let pos: Int
    let name: Node
    let margin: Int
    let indentation: TextRange
}

extension Parser {
    /// One tag, starting at the `@`. `previous` holds the tags before it in the same comment.
    mutating func parseJSDocTag(_ previous: [Node], _ margin: Int) -> Node {
        let pos = scanner.tokenStart
        nextJSDocToken()
        let name = parseJSDocIdentifierName(orReport: .identifier_expected)
        let start = JSDocTagStart(pos: pos, name: name, margin: margin, indentation: skipJSDocSpaceOrAsterisk())
        switch name.asIdentifier.text.string {
        case "implements": return parseHeritageTag(start, isImplements: true)
        case "augments", "extends": return parseHeritageTag(start, isImplements: false)
        case "public": return parseSimpleTag(start) { $0.makeJSDocPublicTag(tagName: $1, comment: $2) }
        case "private": return parseSimpleTag(start) { $0.makeJSDocPrivateTag(tagName: $1, comment: $2) }
        case "protected": return parseSimpleTag(start) { $0.makeJSDocProtectedTag(tagName: $1, comment: $2) }
        case "readonly": return parseSimpleTag(start) { $0.makeJSDocReadonlyTag(tagName: $1, comment: $2) }
        case "override": return parseSimpleTag(start) { $0.makeJSDocOverrideTag(tagName: $1, comment: $2) }
        case "deprecated":
            hasDeprecatedTag = true
            return parseSimpleTag(start) { $0.makeJSDocDeprecatedTag(tagName: $1, comment: $2) }
        case "this": return parseThisTag(start)
        case "arg", "argument", "param": return parseParameterOrPropertyTag(pos, name, .parameter, margin)
        case "return", "returns": return parseReturnTag(start, previous)
        case "template": return parseTemplateTag(start)
        case "type": return parseTypeTag(start, previous)
        case "typedef": return parseTypedefTag(start)
        case "callback": return parseCallbackTag(start)
        case "overload": return parseOverloadTag(start)
        case "satisfies": return parseSatisfiesTag(start)
        case "see": return parseSeeTag(start)
        case "exception", "throws": return parseThrowsTag(start)
        case "import": return parseImportTag(start)
        default: return parseSimpleTag(start) { $0.makeJSDocUnknownTag(tagName: $1, comment: $2) }
        }
    }

    mutating func parseComment(_ start: JSDocTagStart) -> NodeList {
        parseTrailingTagComments(start.pos, nodePos, start.margin, start.indentation)
    }

    // MARK: Tags with little or no structure

    private mutating func parseSimpleTag(_ start: JSDocTagStart,
                                         _ make: (inout NodeFactory, Node, NodeList) -> Node) -> Node {
        let comment = parseComment(start)
        return finish(make(&factory, start.name, comment), start.pos)
    }

    private mutating func parseHeritageTag(_ start: JSDocTagStart, isImplements: Bool) -> Node {
        let className = parseJSDocClassReference()
        let comment = parseComment(start)
        return finish(isImplements
            ? factory.makeJSDocImplementsTag(tagName: start.name, className: className, comment: comment)
            : factory.makeJSDocAugmentsTag(tagName: start.name, className: className, comment: comment), start.pos)
    }

    private mutating func parseJSDocClassReference() -> Node {
        let hasBrace = parseOptional(.openBraceToken)
        let pos = nodePos
        var name = parseJSDocIdentifierName(orReport: .identifier_expected)
        while parseOptional(.dotToken) {
            let right = parseJSDocIdentifierName(orReport: .identifier_expected)
            name = finish(factory.makeQualifiedName(left: name, right: right), pos)
        }
        scanner.state.jsDocAsteriskDepth += 1
        let typeArguments = parseTypeArguments()
        scanner.state.jsDocAsteriskDepth -= 1
        let result = finish(factory.makeTypeReferenceNode(typeName: name, typeArguments: typeArguments), pos)
        if hasBrace {
            skipJSDocSpace()
            parseExpected(.closeBraceToken)
        }
        return result
    }

    mutating func parseThisTag(_ start: JSDocTagStart) -> Node {
        let type = parseJSDocTypeExpression(mayOmitBraces: true)
        skipJSDocSpace()
        let comment = parseComment(start)
        return finish(factory.makeJSDocThisTag(tagName: start.name, typeExpression: type, comment: comment), start.pos)
    }

    private mutating func reportRepeated(_ kind: Kind, _ start: JSDocTagStart, _ previous: [Node]) {
        guard previous.contains(where: { $0.kind == kind }) else { return }
        error(.x_0_tag_already_specified, from: start.name.pos, to: scanner.tokenStart, start.name.asIdentifier.text.string)
    }

    private mutating func parseReturnTag(_ start: JSDocTagStart, _ previous: [Node]) -> Node {
        reportRepeated(.jsDocReturnTag, start, previous)
        let type = tryParseJSDocTypeExpression()
        let comment = parseComment(start)
        return finish(factory.makeJSDocReturnTag(tagName: start.name, typeExpression: type, comment: comment), start.pos)
    }

    /// Inside a typedef, text after the type is left alone.
    mutating func parseTypeTag(_ start: JSDocTagStart, _ previous: [Node], hasComment: Bool = true) -> Node {
        reportRepeated(.jsDocTypeTag, start, previous)
        let type = parseJSDocTypeExpression(mayOmitBraces: true)
        let comment = hasComment ? parseComment(start) : .none
        return finish(factory.makeJSDocTypeTag(tagName: start.name, typeExpression: type, comment: comment), start.pos)
    }

    private mutating func parseSatisfiesTag(_ start: JSDocTagStart) -> Node {
        let type = parseJSDocTypeExpression(mayOmitBraces: false)
        let comment = parseComment(start)
        return finish(factory.makeJSDocSatisfiesTag(tagName: start.name, typeExpression: type, comment: comment), start.pos)
    }

    private mutating func parseThrowsTag(_ start: JSDocTagStart) -> Node {
        let type = tryParseJSDocTypeExpression()
        let comment = parseComment(start)
        return finish(factory.makeJSDocThrowsTag(tagName: start.name, typeExpression: type, comment: comment), start.pos)
    }

    private mutating func parseSeeTag(_ start: JSDocTagStart) -> Node {
        // `@see https://...` names nothing.
        let hasName = isIdentifier() && !scanner.starts(at: scanner.tokenEnd, with: "://")
            || token == .openBraceToken && lookAhead { $0.nextToken().isIdentifierOrKeyword }
        let name = hasName ? parseJSDocNameReference() : .none
        let comment = parseComment(start)
        return finish(factory.makeJSDocSeeTag(tagName: start.name, nameExpression: name, comment: comment), start.pos)
    }

    private mutating func parseJSDocNameReference() -> Node {
        let pos = nodePos
        let hasBrace = parseOptional(.openBraceToken)
        let name = parseJSDocLinkName()
        if hasBrace { parseExpectedJSDoc(.closeBraceToken) }
        scanner.resetPosition(scanner.tokenFullStart)
        nextJSDocToken()
        return finish(factory.makeJSDocNameReference(name: name), pos)
    }

    private mutating func parseImportTag(_ start: JSDocTagStart) -> Node {
        let pos = nodePos
        let name = isIdentifier() ? parseIdentifier() : .none
        let clause = tryParseImportClause(name, pos, .typeKeyword, inJSDoc: true)
        let specifier = parseModuleSpecifier()
        let attributes = tryParseImportAttributes()
        let comment = parseComment(start)
        return finish(factory.makeJSDocImportTag(tagName: start.name, importClause: clause, moduleSpecifier: specifier,
                                                 attributes: attributes, comment: comment), start.pos)
    }

    // MARK: Types and names

    mutating func parseJSDocTypeExpression(mayOmitBraces: Bool) -> Node {
        let pos = nodePos
        let hasBrace = mayOmitBraces ? parseOptional(.openBraceToken) : parseExpected(.openBraceToken)
        let type = withContext(.jsDoc, true) { $0.parseJSDocType() }
        if hasBrace { parseExpectedJSDoc(.closeBraceToken) }
        return finish(factory.makeJSDocTypeExpression(type: type), pos)
    }

    mutating func tryParseJSDocTypeExpression() -> Node {
        skipJSDocSpaceOrAsterisk()
        // A link in braces starts the description. It is no type.
        guard token == .openBraceToken, lookAhead({ $0.parseJSDocLinkStart() == nil }) else { return .none }
        return parseJSDocTypeExpression(mayOmitBraces: false)
    }

    mutating func parseJSDocIdentifierName(orReport message: Message? = nil) -> Node {
        guard token.isIdentifierOrKeyword else {
            if let message { error(message) }
            else if token.isReservedWord {
                error(.identifier_expected_0_is_a_reserved_word_that_cannot_be_used_here, scanner.tokenText().string)
            }
            return finish(makeIdentifier(.none), nodePos)
        }
        let range = scanner.tokenRange
        let text = scanner.tokenValue()
        nextJSDocToken()
        return finish(makeIdentifier(text), range.pos, range.end)
    }

    /// `a.b[].c`. The brackets are allowed, but mean nothing.
    private mutating func parseJSDocEntityName(orReport message: Message?) -> Node {
        var name = parseJSDocIdentifierName(orReport: message)
        if parseOptional(.openBracketToken) { parseExpected(.closeBracketToken) }
        while parseOptional(.dotToken) {
            let right = parseJSDocIdentifierName(orReport: .identifier_expected)
            if parseOptional(.openBracketToken) { parseExpected(.closeBracketToken) }
            name = finish(factory.makeQualifiedName(left: name, right: right), name.pos)
        }
        return name
    }

    // MARK: Parameters and properties

    enum PropertyTarget { case property, parameter, callbackParameter }

    mutating func parseParameterOrPropertyTag(_ pos: Int, _ tagName: Node, _ target: PropertyTarget, _ margin: Int) -> Node {
        var type = tryParseJSDocTypeExpression()
        var isNameFirst = type.isNone
        skipJSDocSpaceOrAsterisk()
        let (name, isBracketed) = parseParameterTagName(target)
        let indentation = skipJSDocSpaceOrAsterisk()
        if isNameFirst { type = tryParseJSDocTypeExpression() }
        let comment = parseTrailingTagComments(pos, nodePos, margin, indentation)
        let literal = parseNestedTypeLiteral(type, name, target, margin)
        if literal.exists {
            type = literal
            isNameFirst = true
        }
        let kind: Kind = target == .property ? .jsDocPropertyTag : .jsDocParameterTag
        return finish(factory.makeJSDocParameterOrPropertyTag(
            kind, tagName: tagName, name: name, isBracketed: isBracketed, typeExpression: type, isNameFirst: isNameFirst,
            comment: comment), pos)
    }

    /// `a`, `a.b`, `[a]` or `[a = 1]`, perhaps in backticks.
    private mutating func parseParameterTagName(_ target: PropertyTarget) -> (Node, isBracketed: Bool) {
        let isBracketed = parseOptionalJSDoc(.openBracketToken)
        if isBracketed { skipJSDocSpace() }
        let isQuoted = parseOptionalJSDoc(.backtickToken)
        let name = parseJSDocEntityName(orReport: target == .parameter ? nil : .identifier_expected)
        if isQuoted { parseExpectedJSDoc(.backtickToken) }
        if isBracketed {
            skipJSDocSpace()
            if parseOptional(.equalsToken) { _ = parseExpression() }
            parseExpected(.closeBracketToken)
        }
        return (name, isBracketed)
    }

    /// `@param {Object} a` followed by `@param {string} a.b` describes a type together.
    private mutating func parseNestedTypeLiteral(_ type: Node, _ name: Node, _ target: PropertyTarget, _ margin: Int) -> Node {
        guard type.exists, type.asJSDocTypeExpression.type.isObjectOrObjectArray else { return .none }
        let pos = nodePos
        var children: [Node] = []
        while true {
            let child = attempt { $0.parseChildTag(target, margin, of: name) }
            if child.isNone { break }
            if child.kind == .jsDocParameterTag || child.kind == .jsDocPropertyTag { children.append(child) }
            else if child.kind == .jsDocTemplateTag { reportMisplacedTemplate(child) }
        }
        if children.isEmpty { return .none }
        let isArray = type.asJSDocTypeExpression.type.kind == .arrayType
        let literal = finish(factory.makeJSDocTypeLiteral(jsDocPropertyTags: factory.makeList(children), isArrayType: isArray), pos)
        return finish(factory.makeJSDocTypeExpression(type: literal), pos)
    }

    private mutating func reportMisplacedTemplate(_ tag: Node) {
        error(.a_JSDoc_template_tag_may_not_follow_a_typedef_callback_or_overload_tag, at: tag.tagName.range)
    }

    /// Finds the next tag that describes a part of `parent`, or of the type being defined.
    private mutating func parseChildTag(_ target: PropertyTarget, _ margin: Int, of parent: Node = .none) -> Node {
        var canStartTag = true
        var seenAsterisk = false
        while true {
            switch nextJSDocToken() {
            case .atToken:
                if canStartTag, scanner.canFollowJSDocAt() {
                    let child = tryParseChildTag(target, margin)
                    return child.exists && parent.exists && !belongs(child, to: parent) ? .none : child
                }
                seenAsterisk = false
            case .newLineTrivia:
                canStartTag = true
                seenAsterisk = false
            case .asteriskToken:
                if seenAsterisk { canStartTag = false }
                seenAsterisk = true
            case .identifier: canStartTag = false
            case .endOfFile: return .none
            default: break
            }
        }
    }

    private func belongs(_ child: Node, to parent: Node) -> Bool {
        guard child.kind == .jsDocParameterTag || child.kind == .jsDocPropertyTag, child.name.isPresent else { return true }
        return child.name.kind == .qualifiedName && sameEntityName(parent, child.name.asQualifiedName.left)
    }

    private func sameEntityName(_ a: Node, _ b: Node) -> Bool {
        if a.kind == .identifier, b.kind == .identifier { return a.asIdentifier.text == b.asIdentifier.text }
        guard a.kind == .qualifiedName, b.kind == .qualifiedName else { return false }
        let (a, b) = (a.asQualifiedName, b.asQualifiedName)
        return a.right.asIdentifier.text == b.right.asIdentifier.text && sameEntityName(a.left, b.left)
    }

    private mutating func tryParseChildTag(_ target: PropertyTarget, _ margin: Int) -> Node {
        let pos = nodePos
        nextJSDocToken()
        let name = parseJSDocIdentifierName(orReport: .identifier_expected)
        let start = JSDocTagStart(pos: pos, name: name, margin: margin, indentation: skipJSDocSpaceOrAsterisk())
        switch name.asIdentifier.text.string {
        case "type": return target == .property ? parseTypeTag(start, [], hasComment: false) : .none
        case "prop", "property": return target == .property ? parseParameterOrPropertyTag(pos, name, target, margin) : .none
        case "arg", "argument", "param":
            return target == .property ? .none : parseParameterOrPropertyTag(pos, name, target, margin)
        case "template": return parseTemplateTag(start)
        case "this": return parseThisTag(start)
        default: return .none
        }
    }

    // MARK: Definitions

    /// `Name` or `Outer.Inner.Name`, which puts the type in namespaces.
    private mutating func parseJSDocTypeName(isNested: Bool = false) -> Node {
        let pos = scanner.tokenStart
        guard token.isIdentifierOrKeyword else { return .none }
        let name = parseJSDocIdentifierName()
        if parseOptionalJSDoc(.dotToken) {
            let body = parseJSDocTypeName(isNested: true)
            let module = factory.makeModuleDeclaration(modifiers: .none, keyword: .namespaceKeyword, name: name,
                                                       attributes: .none, body: body)
            if isNested { module.flags |= .nestedNamespace }
            return finish(module, pos)
        }
        if isNested { name.flags |= .identifierIsInJSDocNamespace }
        return name
    }

    private mutating func parseJSDocDefinitionName() -> Node {
        let name = parseJSDocTypeName()
        return name.exists ? name : parseJSDocIdentifierName(orReport: .identifier_expected)
    }

    private mutating func parseTypedefTag(_ start: JSDocTagStart) -> Node {
        var type = tryParseJSDocTypeExpression()
        skipJSDocSpaceOrAsterisk()
        let name = parseJSDocDefinitionName()
        skipJSDocSpace()
        var comment = parseTagComments(start.margin)
        var end = -1
        if type.isNone || type.asJSDocTypeExpression.type.isObjectOrObjectArray {
            let described = parseTypedefChildren(type, start)
            if described.exists {
                type = described
                end = type.end
            }
        }
        // Without a comment, what lies between the name and the next token is only space.
        if end < 0 { end = comment.exists ? nodePos : name.end }
        if comment.isNone { comment = parseTrailingTagComments(start.pos, end, start.margin, start.indentation) }
        return finish(factory.makeJSDocTypedefTag(tagName: start.name, typeExpression: type, name: name, comment: comment),
                      start.pos, end)
    }

    /// The type that `@property` and `@type` tags after a typedef describe. Nothing if there are none.
    private mutating func parseTypedefChildren(_ type: Node, _ start: JSDocTagStart) -> Node {
        var (typeTag, properties, hasChildren) = (Node.none, [Node](), false)
        while true {
            let child = attempt { $0.parseChildTag(.property, start.margin) }
            if child.isNone { break }
            hasChildren = true
            switch child.kind {
            case .jsDocTemplateTag: reportMisplacedTemplate(child)
            case .jsDocTypeTag where typeTag.isNone: typeTag = child
            case .jsDocTypeTag:
                let last = error(.a_JSDoc_typedef_comment_may_not_contain_multiple_type_tags)
                last?.related.append(Diagnostic(.the_tag_was_first_specified_here, TextRange(0, 0)))
            default: properties.append(child)
            }
        }
        guard hasChildren else { return .none }
        if typeTag.exists, !typeTag.typeExpression.asJSDocTypeExpression.type.isObjectOrObjectArray { return typeTag.typeExpression }
        let isArray = type.exists && type.asJSDocTypeExpression.type.kind == .arrayType
        let literal = factory.makeJSDocTypeLiteral(jsDocPropertyTags: factory.makeList(properties), isArrayType: isArray)
        return finish(literal, properties.first?.pos ?? start.pos)
    }

    private mutating func parseCallbackTag(_ start: JSDocTagStart) -> Node {
        let name = parseJSDocDefinitionName()
        skipJSDocSpace()
        var comment = parseTagComments(start.margin)
        let signature = parseJSDocSignature(nodePos, start.margin)
        if comment.isNone { comment = parseComment(start) }
        return finish(factory.makeJSDocCallbackTag(tagName: start.name, typeExpression: signature, name: name, comment: comment),
                      start.pos, comment.exists ? nodePos : signature.end)
    }

    private mutating func parseOverloadTag(_ start: JSDocTagStart) -> Node {
        skipJSDocSpace()
        var comment = parseTagComments(start.margin)
        let signature = parseJSDocSignature(start.pos, start.margin)
        if comment.isNone { comment = parseComment(start) }
        return finish(factory.makeJSDocOverloadTag(tagName: start.name, typeExpression: signature, comment: comment),
                      start.pos, comment.exists ? nodePos : signature.end)
    }

    private mutating func parseJSDocSignature(_ pos: Int, _ margin: Int) -> Node {
        let parametersPos = nodePos
        var parameters: [Node] = []
        while true {
            let child = attempt { $0.parseChildTag(.callbackParameter, margin) }
            if child.isNone { break }
            if child.kind == .jsDocTemplateTag { reportMisplacedTemplate(child) } else { parameters.append(child) }
        }
        let list = factory.makeList(parameters, pos: parametersPos, end: nodePos)
        let returnTag = attempt { $0.parseSignatureReturnTag(margin) }
        return finish(factory.makeJSDocSignature(typeParameters: .none, parameters: list, type: returnTag), pos)
    }

    private mutating func parseSignatureReturnTag(_ margin: Int) -> Node {
        // The text before a tag ends by going back to its `@`, so this scans the same one again.
        guard parseOptionalJSDoc(.atToken), token == .atToken else { return .none }
        let tag = parseJSDocTag([], margin)
        return tag.kind == .jsDocReturnTag ? tag : .none
    }

    // MARK: Type parameters

    /// `@template T, U` or `@template {Constraint} T`.
    mutating func parseTemplateTag(_ start: JSDocTagStart) -> Node {
        let constraint = token == .openBraceToken ? parseJSDocTypeExpression(mayOmitBraces: false) : .none
        var parameters: [Node] = []
        repeat {
            skipJSDocSpace()
            let parameter = parseTemplateTagParameter()
            if parameter.exists { parameters.append(parameter) }
            skipJSDocSpaceOrAsterisk()
        } while parseOptionalJSDoc(.commaToken)
        let comment = parseComment(start)
        return finish(factory.makeJSDocTemplateTag(tagName: start.name, constraint: constraint,
                                                   typeParameters: factory.makeList(parameters), comment: comment), start.pos)
    }

    /// `T`, or `[T = Default]`.
    private mutating func parseTemplateTagParameter() -> Node {
        let pos = nodePos
        let isBracketed = parseOptionalJSDoc(.openBracketToken)
        if isBracketed { skipJSDocSpace() }
        let modifiers = parseModifiers(permitConst: true)
        let name = parseJSDocIdentifierName(orReport: .unexpected_token_A_type_parameter_name_was_expected_without_curly_braces)
        var defaultType = Node.none
        if isBracketed {
            skipJSDocSpace()
            parseExpected(.equalsToken)
            defaultType = withContext(.jsDoc, true) { $0.parseJSDocType() }
            parseExpected(.closeBracketToken)
        }
        if name.isMissing { return .none }
        return finish(factory.makeTypeParameterDeclaration(modifiers: modifiers, name: name, constraint: .none,
                                                           expression: .none, defaultType: defaultType), pos)
    }
}

extension Node {
    /// `object`, `Object`, or an array of them: types that following tags can describe further.
    fileprivate var isObjectOrObjectArray: Bool {
        switch kind {
        case .objectKeyword: true
        case .arrayType: asArrayTypeNode.elementType.isObjectOrObjectArray
        case .typeReference:
            asTypeReferenceNode.typeName.isIdentifier(named: "Object") && asTypeReferenceNode.typeArguments.isNone
        default: false
        }
    }
}
