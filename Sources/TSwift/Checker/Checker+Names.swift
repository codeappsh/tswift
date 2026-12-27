/// Types, symbols and signatures as people read them in messages.
extension Checker {
    func typeToString(_ type: Type, _ enclosing: Node = .none) -> Text {
        typeToStringEx(type, enclosing, .allowUniqueESSymbolType | .useAliasDefinedOutsideCurrentScope)
    }

    func typeToStringEx(_ type: Type, _ enclosing: Node, _ flags: TypeFormatFlags) -> Text {
        // Writing a type can resolve its members, which can report an error that has a type to write.
        // That could go on forever, so it stops here.
        guard serializationLevel < Self.maxSerializationLevel else { return Text("?") }
        let isWhole = compilerOptions.noErrorTruncation == .true || flags.has(.noTruncation)
        var builderFlags = NodeBuilderFlags(flags) | .ignoreErrors
        if isWhole { builderFlags |= .noTruncation }

        return withNodeBuilder { builder in
            serializationLevel += 1
            let node = builder.typeToTypeNode(type, enclosing, builderFlags, .none, nil)
            serializationLevel -= 1

            let lineBreak: TypeWriter.LineBreak = flags.has(.multilineObjectLiterals) ? .newLine : .nothing
            // An unresolved type is written as `any` with a comment that says so.
            var printer = TypePrinter(
                builder.impl.e, TypeWriter(lineBreak: lineBreak, dropsLastSemicolon: false),
                withComments: type == unresolvedType)
            printer.print(node)
            let limit = 2 * (isWhole ? NameLength.unlimited : NameLength.normal)
            return printer.out.count >= limit ? printer.out.text(cutTo: limit - 3) : printer.out.text
        }
    }

    func symbolToString(_ symbol: Symbol) -> Text { symbolToStringEx(symbol, .none, .all, .allowAnyNodeKind) }

    func symbolToStringEx(_ symbol: Symbol, _ enclosing: Node, _ meaning: SymbolFlags, _ flags: SymbolFormatFlags) -> Text {
        var builderFlags = NodeBuilderFlags.ignoreErrors
        if flags.has(.useOnlyExternalAliasing) { builderFlags |= .useOnlyExternalAliasing }
        if flags.has(.writeTypeParametersOrArguments) { builderFlags |= .writeTypeParametersInQualifiedName }
        if flags.has(.useAliasDefinedOutsideCurrentScope) { builderFlags |= .useAliasDefinedOutsideCurrentScope }
        var internalFlags = NodeBuilderInternalFlags.none
        if flags.has(.doNotIncludeSymbolChain) { internalFlags |= .doNotIncludeSymbolChain }
        if flags.has(.writeComputedProps) { internalFlags |= .writeComputedProps }

        return withNodeBuilder { builder in
            let write = flags.has(.allowAnyNodeKind) ? builder.symbolToNode : builder.symbolToEntityName
            let node = write(symbol, meaning, enclosing, builderFlags, internalFlags, nil)
            return singleLine(node, builder, keepsUnicode: enclosing.exists && enclosing.kind == .sourceFile)
        }
    }

    func signatureToString(_ signature: Signature) -> Text { signatureToStringEx(signature, .none, .none) }

    func signatureToStringEx(_ signature: Signature, _ enclosing: Node, _ flags: TypeFormatFlags) -> Text {
        let isConstructor = signature.flags.has(.construct) && !flags.has(.writeCallStyleSignature)
        let kind: Kind =
            flags.has(.writeArrowStyleSignature)
            ? (isConstructor ? .constructorType : .functionType)
            : (isConstructor ? .constructSignature : .callSignature)
        let builderFlags = NodeBuilderFlags(flags) | .ignoreErrors | .writeTypeParametersInQualifiedName
        return withNodeBuilder { builder in
            let node = builder.signatureToSignatureDeclaration(signature, kind, enclosing, builderFlags, .none, nil)
            return singleLine(node, builder, keepsUnicode: true)
        }
    }

    func typePredicateToString(_ predicate: TypePredicate) -> Text {
        let flags = NodeBuilderFlags(.useAliasDefinedOutsideCurrentScope) | .ignoreErrors | .writeTypeParametersInQualifiedName
        return withNodeBuilder { builder in
            singleLine(builder.typePredicateToTypePredicateNode(predicate, .none, flags, .none, nil), builder)
        }
    }

    func valueToString(_ value: LiteralValue) -> Text { TSwift.valueToString(value) }

    // MARK: How

    private func withNodeBuilder(_ write: (NodeBuilder) -> Text) -> Text {
        let builder = nodeBuilder ?? NodeBuilder(self)
        nodeBuilder = builder
        defer {
            // Requests can be nested, so only the outermost one clears.
            if builder.impl.ctx == nil { builder.impl.e.clearDisplayTypeArguments() }
        }
        return write(builder)
    }

    private func singleLine(_ node: Node, _ builder: NodeBuilder, keepsUnicode: Bool = false) -> Text {
        guard node.exists else { return .none }
        var printer = TypePrinter(
            builder.impl.e, TypeWriter(lineBreak: .space, dropsLastSemicolon: true), keepsUnicode: keepsUnicode)
        printer.print(node)
        return printer.out.text
    }
}

extension NodeBuilderFlags {
    fileprivate init(_ flags: TypeFormatFlags) { self.init(raw: (flags & .nodeBuilderFlagsMask).raw) }
}

extension Checker {
    /// Names that are often missing because of how a project is set up, which the error then explains.
    nonisolated(unsafe) static let namesWithAdvice = HandleSet<Text>.shared([
        "document", "console", "$", "beforeEach", "describe", "suite", "it", "test", "process", "require", "Buffer", "module",
        "NodeJS", "Bun", "Map", "Set", "Promise", "Symbol", "WeakMap", "WeakSet", "Iterator", "AsyncIterator",
        "SharedArrayBuffer", "Atomics", "AsyncIterable", "AsyncIterableIterator", "AsyncGenerator", "AsyncGeneratorFunction",
        "BigInt", "Reflect", "BigInt64Array", "BigUint64Array", "await",
    ])

    /// The name under which a module declared as `declare module "name"` is found.
    func quoted(_ name: Text) -> Text {
        let known = quotedNames[name]
        if !known.isEmpty { return known }
        let quoted = Text("\"") + name + Text("\"")
        quotedNames[name] = quoted
        return quoted
    }
}
