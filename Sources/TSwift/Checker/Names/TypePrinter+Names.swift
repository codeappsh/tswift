/// Names, literals, and the few expressions that types contain.
extension TypePrinter {
    mutating func entityName(_ node: Node) {
        guard node.kind == .qualifiedName else { return expression(node) }
        entityName(node.asQualifiedName.left)
        out.write(".")
        name(node.asQualifiedName.right)
    }

    mutating func propertyName(_ node: Node) {
        guard node.kind == .computedPropertyName else { return name(node) }
        out.write("[")
        expression(node.asComputedPropertyName.expression)
        out.write("]")
    }

    /// An identifier, or a literal in its place.
    mutating func name(_ node: Node) {
        guard node.kind == .identifier || node.kind == .privateIdentifier else { return expression(node) }
        out.write(node.text)
        if let arguments = context.displayTypeArguments[node] { typeArguments(arguments) }
    }

    mutating func expression(_ node: Node) {
        switch node.kind {
        case .identifier, .privateIdentifier: name(node)
        case .stringLiteral, .numericLiteral, .bigIntLiteral, .noSubstitutionTemplateLiteral: literal(node)
        case .trueKeyword, .falseKeyword, .nullKeyword, .thisKeyword, .superKeyword, .importKeyword:
            out.write(node.kind)
        case .prefixUnaryExpression:
            out.write(node.asPrefixUnaryExpression.operatorKind)
            expression(node.asPrefixUnaryExpression.operand)
        case .propertyAccessExpression:
            let view = node.asPropertyAccessExpression
            expression(view.expression)
            out.write(view.questionDotToken.exists ? "?." : ".")
            name(view.name)
        case .elementAccessExpression:
            let view = node.asElementAccessExpression
            expression(view.expression)
            if view.questionDotToken.exists { out.write("?.") }
            out.write("[")
            expression(view.argumentExpression)
            out.write("]")
        case .parenthesizedExpression:
            out.write("(")
            expression(node.asParenthesizedExpression.expression)
            out.write(")")
        case .expressionWithTypeArguments: type(node)
        default: sourceText(node)
        }
    }

    /// Anything else can only come from a file, where it is written out already.
    private mutating func sourceText(_ node: Node) {
        let original = context.mostOriginal(node)
        let file = original.sourceFile
        if file.exists { out.write(file.text(of: original)) }
    }

    mutating func literal(_ node: Node) {
        switch node.kind {
        case .stringLiteral:
            let isSingle = node.asStringLiteral.tokenFlags.has(.singleQuote)
            let quote: StaticString = isSingle ? "'" : "\""
            let keepsUnicode = keepsUnicode || hasFlag(.noAsciiEscaping, node)
            out.write(quote)
            out.write(node.text.escaped(quote: UInt8(ascii: isSingle ? "'" : "\""), keepsUnicode: keepsUnicode))
            out.write(quote)
        case .noSubstitutionTemplateLiteral: template(node, .none, "`", "`")
        case .templateHead: template(node, node.asTemplateHead.rawText, "`", "${")
        case .templateMiddle: template(node, node.asTemplateMiddle.rawText, "}", "${")
        case .templateTail: template(node, node.asTemplateTail.rawText, "}", "`")
        default: out.write(node.text)
        }
    }

    private mutating func template(_ node: Node, _ raw: Text, _ open: StaticString, _ close: StaticString) {
        let keepsUnicode = keepsUnicode || hasFlag(.noAsciiEscaping, node)
        out.write(open)
        out.write(raw.isEmpty ? node.text.escaped(quote: UInt8(ascii: "`"), keepsUnicode: keepsUnicode) : raw)
        out.write(close)
    }
}
