/// How long types may get in messages, in characters.
enum NameLength {
    static let normal = 160
    static let unlimited = 1_000_000
    /// How deep reverse mapped types are looked into for themselves.
    static let reverseMappedDepth = 3
}

/// What a signature gets besides its own parts when it is written as a declaration.
struct SignatureOptions {
    var modifiers: Slice<Node> = .none
    var name: Node = .none
    var questionToken: Node = .none
}

struct SortedSymbolNamePair {
    let sym: Symbol
    let name: Text
}

extension Checker {
    /// Whether a symbol comes with the language. Editors do not write such types out.
    func isFromLibrary(_ symbol: Symbol) -> Bool {
        symbol.exists
            && symbol.declarationList.some { (node: Node) -> Bool in
                program.isSourceFileDefaultLibrary(node.sourceFile)
            }
    }

    func isFromLibrary(_ type: Type) -> Bool {
        isFromLibrary(type.objectFlags.has(.reference) ? type.target.symbol : type.symbol) || isTupleType(type)
    }
}

extension Checker {
    /// The module declared as `declare module "name"` that a symbol is, or that exports the symbol with `export =`.
    func ambientModule(of symbol: Symbol) -> (name: Text, symbol: Symbol)? {
        for declaration in symbol.declarationList where isModuleWithStringLiteralName(declaration) {
            if !isModuleAugmentationExternal(declaration) || !isExternalModuleNameRelative(declaration.name.text) {
                return (declaration.name.text, symbol)
            }
        }
        for declaration in symbol.declarationList where declaration.kind == .moduleDeclaration {
            let container = findAncestor(declaration, isModuleWithStringLiteralName)
            guard container.exists, container.parent.kind == .sourceFile else { continue }
            let assignment = container.symbol.exports.lookup(SymbolName.exportEquals).0.valueDeclaration
            guard assignment.kind == .exportAssignment else { continue }
            var exported = getSymbolAtLocation(assignment.expression, false)
            if exported.flags.has(.alias) { exported = getAliasedSymbol(exported) }
            if exported.exists, exported == declaration.symbol { return (container.name.text, container.symbol) }
        }
        return nil
    }
}

func isIdentifierText(_ name: Text, _ variant: LanguageVariant) -> Bool {
    guard name.decodedValue(at: 0).char.isIdentifierStart, !name.isEmpty else { return false }
    var index = name.decodedValue(at: 0).size
    while index < name.count {
        let next = name.decodedValue(at: index)
        guard next.char.isIdentifierPart(jsx: variant == .jsx) else { return false }
        index += next.size
    }
    return true
}

/// Drops the quotes and every backslash that is before something else.
func unquoteString(_ text: Text) -> Text {
    var result = TextBuilder()
    var isEscaped = false
    for byte in text.withoutQuotes.bytes {
        if byte == UInt8(ascii: "\\"), !isEscaped {
            isEscaped = true
            continue
        }
        isEscaped = false
        result.append(byte)
    }
    if isEscaped { result.append(UInt8(ascii: "\\")) }
    return result.text
}

/// Names the binder makes up start with a byte that cannot be shown.
func escapeInternalSymbolName(_ name: Text) -> Text {
    guard !name.isEmpty, name[0] == SymbolName.internalPrefix else { return name }
    return Text("__") + name.dropFirst(1)
}

extension Text {
    init(copying bytes: [UInt8]) { self = bytes.withUnsafeBytes { Text(copying: $0) } }

    fileprivate var withoutQuotes: Text {
        guard count >= 2, self[0] == self[count - 1], "\"'`".utf8.contains(self[0]) else { return self }
        return slice(1, count - 1)
    }

    var pathPartCount: Int { bytes.reduce(0) { $1 == UInt8(ascii: "/") ? $0 + 1 : $0 } }
    var droppingDigits: Text { dropFirst(bytes.prefix { (0x30...0x39).contains($0) }.count) }
}
