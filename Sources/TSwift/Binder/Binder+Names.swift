/// The names symbols are stored under.
extension Binder {
    /// Not for computed names, unless a literal is all there is to compute.
    mutating func declarationName(_ node: Node) -> Text {
        if node.kind == .exportAssignment {
            return node.asExportAssignment.isExportEquals ? SymbolName.exportEquals : SymbolName.default
        }
        let name = node.declarationName
        if name.isNone { return node.kind.unnamedSymbolName }
        if name.kind == .identifier, node.kind != .moduleDeclaration { return name.asIdentifier.text }
        if node.isAmbientModule { return ambientModuleName(node, name) }
        switch name.kind {
        case .identifier, .stringLiteral, .noSubstitutionTemplateLiteral, .numericLiteral: return name.text
        case .jsxNamespacedName: return text("\(name.asJsxNamespacedName.namespace.text.string):\(name.name.text.string)")
        case .privateIdentifier:
            let owner = node.containingClass
            return owner.exists ? privateName(owner.symbol, name.text) : SymbolName.missing
        case .computedPropertyName:
            let expression = name.asComputedPropertyName.expression
            if expression.isStringOrNumericLiteralLike { return expression.text }
            let signed = expression.asPrefixUnaryExpression
            return text((signed.operatorKind == .minusToken ? "-" : "+") + signed.operand.text.string)
        default: return SymbolName.missing
        }
    }

    /// Modules are stored under their quoted name. A pattern with attributes gets a name of its own.
    private mutating func ambientModuleName(_ node: Node, _ name: Node) -> Text {
        if node.isGlobalAugmentation { return SymbolName.global }
        let quoted = [0x22] + Array(name.text.bytes) + [0x22]
        let attributes = node.asModuleDeclaration.attributes
        guard attributes.exists, name.text.wildcards == 1 else { return text(quoted) }
        return text([SymbolName.internalPrefix] + quoted + Array("pattern@\(attributes.raw)".utf8))
    }

    /// `#a` of one class is not `#a` of another, so the class is part of the name.
    private mutating func privateName(_ owner: Symbol, _ name: Text) -> Text {
        fileText([SymbolName.internalPrefix] + Array("#\(owner.raw)@".utf8) + Array(name.bytes))
    }

    /// `function f({ a }) {}` has a parameter without a name. It is called by its position.
    mutating func patternParameterName(_ node: Node) -> Text {
        let index = node.parent.parameters.firstIndex(of: node)
        return index == 0 ? SymbolName.firstParameter : text("__\(index)")
    }

    // MARK: Making text

    mutating func text(_ string: String) -> Text { text(Array(string.utf8)) }

    mutating func text(_ bytes: [UInt8]) -> Text {
        padded(bytes).withUnsafeBytes { cache.text(UInt(bitPattern: $0.baseAddress), bytes.count, in: &arena) }
    }

    /// Text that belongs to the file, for names no other file can have.
    private mutating func fileText(_ bytes: [UInt8]) -> Text {
        padded(bytes).withUnsafeBytes {
            let start = UInt(bitPattern: $0.baseAddress)
            return Text(raw: makeText(start, bytes.count, TextHash.of(start, bytes.count), in: &arena).raw | 1)
        }
    }

    /// Text is hashed and copied 16 bytes at a time.
    private func padded(_ bytes: [UInt8]) -> [UInt8] { bytes + Array(repeating: 0, count: 16) }
}

extension Kind {
    fileprivate var unnamedSymbolName: Text {
        switch self {
        case .constructor: SymbolName.constructor
        case .functionType, .callSignature: SymbolName.call
        case .constructorType, .constructSignature: SymbolName.new
        case .indexSignature: SymbolName.index
        case .exportDeclaration: SymbolName.exportStar
        case .sourceFile, .binaryExpression: SymbolName.exportEquals
        default: SymbolName.missing
        }
    }
}

extension Text {
    /// How many `*` a module name has. One makes it a pattern, more are an error.
    var wildcards: Int { bytes.count { $0 == UInt8(ascii: "*") } }
}

extension NodeList {
    func firstIndex(of node: Node) -> Int { (0..<count).first { self[$0] == node } ?? -1 }
}
