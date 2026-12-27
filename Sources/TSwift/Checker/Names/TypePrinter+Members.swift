/// Object types, their members, and signatures.
extension TypePrinter {
    mutating func typeLiteral(_ node: Node) {
        let members = node.asTypeLiteralNode.members
        out.write("{")
        if !members.isEmpty {
            if hasFlag(.singleLine, node) {
                out.write(" ")
                list(members, separator: " ") { $0.member($1) }
                out.write(" ")
            } else {
                out.line()
                out.indent += 1
                for item in members {
                    member(item)
                    out.line()
                }
                out.indent -= 1
            }
        }
        out.write("}")
    }

    mutating func mappedType(_ node: Node) {
        let view = node.asMappedTypeNode
        let isSingleLine = hasFlag(.singleLine, node)
        out.write("{")
        if isSingleLine {
            out.write(" ")
        } else {
            out.line()
            out.indent += 1
        }
        if view.readonlyToken.exists {
            if view.readonlyToken.kind != .readonlyKeyword { out.write(view.readonlyToken.kind) }
            out.write("readonly ")
        }
        out.write("[")
        let parameter = view.typeParameter.asTypeParameterDeclaration
        name(parameter.name)
        out.write(" in ")
        type(parameter.constraint)
        if view.nameType.exists {
            out.write(" as ")
            type(view.nameType)
        }
        out.write("]")
        if view.questionToken.exists {
            if view.questionToken.kind != .questionToken { out.write(view.questionToken.kind) }
            out.write("?")
        }
        annotation(view.type)
        out.semicolon()
        for item in view.members {
            isSingleLine ? out.write(" ") : out.line()
            member(item)
        }
        if isSingleLine {
            out.write(" ")
        } else {
            out.line()
            out.indent -= 1
        }
        out.write("}")
    }

    mutating func member(_ node: Node) {
        if node.kind == .notEmittedTypeElement { return notEmitted(node) }
        modifiers(node)
        switch node.kind {
        case .propertySignature, .propertyDeclaration:
            propertyName(node.name)
            questionOrExclamation(node.postfixToken)
            annotation(node.type)
        case .methodSignature, .methodDeclaration:
            propertyName(node.name)
            questionOrExclamation(node.postfixToken)
            signature(node)
        case .constructSignature:
            out.write("new ")
            signature(node)
        case .getAccessor, .setAccessor:
            out.write(node.kind == .getAccessor ? "get " : "set ")
            propertyName(node.name)
            signature(node)
        case .indexSignature:
            out.write("[")
            list(node.parameters, separator: ", ") { $0.parameter($1) }
            out.write("]")
            annotation(node.type)
        default: signature(node)
        }
        out.semicolon()
    }

    /// A place that only holds a comment, such as `... 3 more ...`.
    private mutating func notEmitted(_ node: Node) {
        guard withComments, let hints = context.hints(for: node) else { return }
        for comment in hints.leadingComments + hints.trailingComments {
            out.write("/*")
            out.write(comment.text)
            out.write("*/")
        }
    }

    // MARK: Signatures

    mutating func signature(_ node: Node) {
        typeParameters(of: node)
        parameters(node.parameters)
        annotation(node.type)
    }

    mutating func typeParameters(of node: Node) {
        if let arguments = context.displayTypeArguments[node] { return typeArguments(arguments) }
        typeArguments(node.typeParameters)
    }

    mutating func parameters(_ parameters: NodeList) {
        out.write("(")
        list(parameters, separator: ", ") { $0.parameter($1) }
        out.write(")")
    }

    mutating func parameter(_ node: Node) {
        let view = node.asParameterDeclaration
        modifiers(node)
        if view.dotDotDotToken.exists { out.write("...") }
        bindingName(view.name)
        if view.questionToken.exists { out.write("?") }
        annotation(view.type)
        initializer(view.initializer)
    }

    mutating func typeParameter(_ node: Node) {
        let view = node.asTypeParameterDeclaration
        modifiers(node)
        name(view.name)
        if view.constraint.exists {
            out.write(" extends ")
            type(view.constraint)
        }
        if view.defaultType.exists {
            out.write(" = ")
            type(view.defaultType)
        }
    }

    mutating func modifiers(_ node: Node) {
        for modifier in node.modifiers where modifier.kind != .decorator {
            out.write(modifier.kind)
            out.write(" ")
        }
    }

    private mutating func annotation(_ node: Node) {
        guard node.exists else { return }
        out.write(": ")
        type(node)
    }

    private mutating func initializer(_ node: Node) {
        guard node.exists else { return }
        out.write(" = ")
        expression(node)
    }

    private mutating func questionOrExclamation(_ token: Node) {
        if token.exists { out.write(token.kind) }
    }

    // MARK: Destructured parameters

    private mutating func bindingName(_ node: Node) {
        switch node.kind {
        case .objectBindingPattern:
            let elements = node.asBindingPattern.elements
            out.write(elements.isEmpty ? "{" : "{ ")
            list(elements, separator: ", ") { $0.bindingElement($1.asBindingElement) }
            out.write(elements.isEmpty ? "}" : " }")
        case .arrayBindingPattern:
            out.write("[")
            list(node.asBindingPattern.elements, separator: ", ") { $0.bindingElement($1.asBindingElement) }
            out.write("]")
        default: name(node)
        }
    }

    private mutating func bindingElement(_ node: BindingElement) {
        guard node.kind == .bindingElement else { return }
        if node.dotDotDotToken.exists { out.write("...") }
        if node.propertyName.exists {
            propertyName(node.propertyName)
            out.write(": ")
        }
        guard node.name.exists else { return }
        bindingName(node.name)
        initializer(node.initializer)
    }
}
