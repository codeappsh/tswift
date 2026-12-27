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

extension NodeBuilderImpl {
    /// How to import a file from another one.
    ///
    /// Microsoft's compiler also considers `paths`, `exports` of packages and what is imported already.
    func moduleSpecifier(for file: SourceFileNode, from importer: SourceFileNode, isESM: Bool) -> Text {
        let path = file.fileName
        let packages = Text("/node_modules/")
        let inPackages = path.lastIndex(of: packages)
        if inPackages >= 0, importer.fileName.hasPrefix(path.prefix(inPackages)) {
            return path.dropFirst(inPackages + packages.count).trimmingPrefix(Text("@types/")).withoutScriptExtension
                .trimmingSuffix(Text("/index"))
        }
        let relative = path.relative(toDirectory: importer.fileName.directory)
        return relative.withoutScriptExtension + Text(isESM ? ".js" : "")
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

    fileprivate var withoutScriptExtension: Text {
        for ending in [".d.ts", ".d.mts", ".d.cts", ".ts", ".tsx", ".mts", ".cts", ".js", ".jsx", ".mjs", ".cjs"]
        where hasSuffix(Text(ending)) {
            return prefix(count - ending.utf8.count)
        }
        return self
    }
}
