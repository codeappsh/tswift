/// Writes type nodes, signatures and names as source text.
struct TypePrinter {
    let context: EmitContext
    /// Whether text beyond ASCII is kept as it is.
    let keepsUnicode: Bool
    let withComments: Bool
    var out: TypeWriter
    /// Whether this is the `extends` part of a conditional type, where another one needs parentheses.
    private var isInExtends = false

    init(_ context: EmitContext, _ out: TypeWriter, keepsUnicode: Bool = false, withComments: Bool = false) {
        self.context = context
        self.out = out
        self.keepsUnicode = keepsUnicode
        self.withComments = withComments
    }

    // MARK: Any node

    mutating func print(_ node: Node) {
        switch node.kind {
        case .typeParameter: typeParameter(node)
        case .parameter: parameter(node)
        case .callSignature, .constructSignature, .methodSignature, .propertySignature, .indexSignature, .getAccessor,
             .setAccessor:
            member(node)
        default: isTypeNode(node) ? type(node) : expression(node)
        }
    }

    mutating func list(_ nodes: NodeList, separator: StaticString, _ write: (inout Self, Node) -> Void) {
        var isFirst = true
        for node in nodes {
            if !isFirst { out.write(separator) }
            isFirst = false
            write(&self, node)
        }
    }

    // MARK: Types

    mutating func type(_ node: Node) {
        let saved = isInExtends
        isInExtends = false
        type(node, atLeast: .conditional)
        isInExtends = saved
    }

    mutating func typeInExtends(_ node: Node) {
        let saved = isInExtends
        isInExtends = true
        type(node, atLeast: .conditional)
        isInExtends = saved
    }

    mutating func type(_ node: Node, atLeast wanted: TypePrecedence) {
        let wanted = isInExtends && wanted == .conditional ? .function : wanted
        guard TypePrecedence(of: node) < wanted else { return bareType(node) }
        let saved = isInExtends
        isInExtends = false
        out.write("(")
        bareType(node)
        out.write(")")
        isInExtends = saved
    }

    private mutating func bareType(_ node: Node) {
        guard withComments, let hints = context.hints(for: node) else { return typeWithoutComments(node) }
        for comment in hints.leadingComments {
            write(comment)
            comment.hasTrailingNewLine ? out.line() : out.write(" ")
        }
        typeWithoutComments(node)
        for comment in hints.trailingComments {
            out.write(" ")
            write(comment)
        }
    }

    private mutating func write(_ comment: SyntheticComment) {
        out.write("/*")
        out.write(comment.text)
        out.write("*/")
    }

    private mutating func typeWithoutComments(_ node: Node) {
        switch node.kind {
        case .typePredicate: predicate(node.asTypePredicateNode)
        case .typeReference:
            entityName(node.asTypeReferenceNode.typeName)
            typeArguments(node.asTypeReferenceNode.typeArguments)
        case .functionType: functionType(node)
        case .constructorType:
            modifiers(node)
            out.write("new ")
            functionType(node)
        case .typeQuery:
            out.write("typeof ")
            entityName(node.asTypeQueryNode.exprName)
            typeArguments(node.asTypeQueryNode.typeArguments)
        case .typeLiteral: typeLiteral(node)
        case .arrayType:
            type(node.asArrayTypeNode.elementType, atLeast: .postfix)
            out.write("[]")
        case .tupleType: tuple(node)
        case .optionalType:
            type(node.asOptionalTypeNode.type, atLeast: .postfix)
            out.write("?")
        case .restType, .jsDocVariadicType:
            out.write("...")
            type(node.type)
        case .unionType: list(node.asUnionTypeNode.types, separator: " | ") { $0.type($1, atLeast: .typeOperator) }
        case .intersectionType:
            list(node.asIntersectionTypeNode.types, separator: " & ") { $0.type($1, atLeast: .typeOperator) }
        case .conditionalType: conditional(node.asConditionalTypeNode)
        case .inferType: infer(node.asInferTypeNode.typeParameter.asTypeParameterDeclaration)
        case .parenthesizedType:
            out.write("(")
            type(node.type)
            out.write(")")
        case .thisType: out.write("this")
        case .typeOperator:
            let view = node.asTypeOperatorNode
            out.write(view.operatorKind)
            out.write(" ")
            type(view.type, atLeast: view.operatorKind == .readonlyKeyword ? .postfix : .typeOperator)
        case .indexedAccessType:
            type(node.asIndexedAccessTypeNode.objectType, atLeast: .postfix)
            out.write("[")
            type(node.asIndexedAccessTypeNode.indexType)
            out.write("]")
        case .mappedType: mappedType(node)
        case .literalType: expression(node.asLiteralTypeNode.literal)
        case .namedTupleMember: tupleMember(node.asNamedTupleMember)
        case .templateLiteralType:
            literal(node.asTemplateLiteralTypeNode.head)
            list(node.asTemplateLiteralTypeNode.templateSpans, separator: "") { printer, span in
                printer.type(span.asTemplateLiteralTypeSpan.type)
                printer.literal(span.asTemplateLiteralTypeSpan.literal)
            }
        case .importType: importType(node.asImportTypeNode)
        case .expressionWithTypeArguments:
            expression(node.asExpressionWithTypeArguments.expression)
            typeArguments(node.asExpressionWithTypeArguments.typeArguments)
        case .jsDocAllType: out.write("*")
        case .jsDocNonNullableType:
            out.write("!")
            type(node.type, atLeast: .nonArray)
        case .jsDocNullableType:
            out.write("?")
            type(node.type, atLeast: .nonArray)
        case .jsDocOptionalType:
            type(node.type)
            out.write("=")
        default: out.write(node.kind)
        }
    }

    mutating func typeArguments(_ arguments: NodeList) {
        guard !arguments.isEmpty else { return }
        out.write("<")
        list(arguments, separator: ", ") { $1.kind == .typeParameter ? $0.typeParameter($1) : $0.type($1) }
        out.write(">")
    }

    private mutating func functionType(_ node: Node) {
        typeParameters(of: node)
        parameters(node.parameters)
        out.write(" => ")
        let result = node.type
        let needsParentheses = isInExtends && result.kind == .inferType && TypePrecedence(of: result) == .function
        type(result, atLeast: needsParentheses ? .nonArray : .conditional)
    }

    private mutating func predicate(_ node: TypePredicateNode) {
        if node.assertsModifier.exists { out.write("asserts ") }
        node.parameterName.kind == .thisType ? out.write("this") : entityName(node.parameterName)
        guard node.type.exists else { return }
        out.write(" is ")
        type(node.type)
    }

    private mutating func tuple(_ node: Node) {
        let elements = node.asTupleTypeNode.elements
        let isSingleLine = elements.isEmpty || hasFlag(.singleLine, node)
        out.write("[")
        if isSingleLine {
            list(elements, separator: ", ") { $0.type($1) }
        } else {
            out.line()
            out.indent += 1
            var isFirst = true
            for element in elements {
                if !isFirst {
                    out.write(",")
                    out.line()
                }
                isFirst = false
                type(element)
            }
            out.indent -= 1
            out.line()
        }
        out.write("]")
    }

    private mutating func tupleMember(_ node: NamedTupleMember) {
        if node.dotDotDotToken.exists { out.write("...") }
        name(node.name)
        if node.questionToken.exists { out.write("?") }
        out.write(": ")
        type(node.type)
    }

    private mutating func conditional(_ node: ConditionalTypeNode) {
        type(node.checkType, atLeast: .union)
        out.write(" extends ")
        typeInExtends(node.extendsType)
        out.write(" ? ")
        type(node.trueType)
        out.write(" : ")
        type(node.falseType)
    }

    private mutating func infer(_ node: TypeParameterDeclaration) {
        out.write("infer ")
        name(node.name)
        guard node.constraint.exists else { return }
        out.write(" extends ")
        typeInExtends(node.constraint)
    }

    private mutating func importType(_ node: ImportTypeNode) {
        if node.isTypeOf { out.write("typeof ") }
        out.write("import(")
        type(node.argument)
        if node.attributes.exists {
            out.write(node.attributes.asImportAttributes.token == .assertKeyword ? ", { assert: " : ", { with: ")
            out.write("{ ")
            list(node.attributes.asImportAttributes.attributes, separator: ", ") { printer, attribute in
                printer.name(attribute.asImportAttribute.name)
                printer.out.write(": ")
                printer.expression(attribute.asImportAttribute.value)
            }
            out.write(" } }")
        }
        out.write(")")
        if node.qualifier.exists {
            out.write(".")
            entityName(node.qualifier)
        }
        typeArguments(node.typeArguments)
    }

    func hasFlag(_ flag: EmitFlags, _ node: Node) -> Bool { context.hints(for: node)?.flags.has(flag) ?? false }
}
