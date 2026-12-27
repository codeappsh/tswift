/// How to parse a file, beyond what its name says.
struct ParseOptions: Sendable {
    var fileName: String
    /// Whether using JSX makes the file a module.
    var jsxMakesModule = false
    /// Whether the file is a module even without imports and exports.
    var isAlwaysModule = false

    var isDeclarationFile: Bool { Self.isDeclarationFile(fileName) }

    static func isDeclarationFile(_ name: String) -> Bool {
        let base = name.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last ?? ""
        if base.hasSuffix(".d.ts") || base.hasSuffix(".d.mts") || base.hasSuffix(".d.cts") { return true }
        // `styles.d.css.ts` declares the types of `styles.css`.
        return base.hasSuffix(".ts") && base.contains(".d.")
    }

    /// The kind of file, from the end of its name. `.unknown` for anything that is not a script.
    static func scriptKind(of name: String) -> ScriptKind {
        guard let dot = name.lastIndex(of: ".") else { return .unknown }
        return switch name[dot...].lowercased() {
        case ".js", ".cjs", ".mjs": .js
        case ".jsx": .jsx
        case ".ts", ".cts", ".mts": .ts
        case ".tsx": .tsx
        case ".json": .json
        default: .unknown
        }
    }
}

/// A parsed file. Owns the memory of its tree, which goes away with it.
final class SourceFile: @unchecked Sendable {
    let options: ParseOptions
    let source: SourceText
    let scriptKind: ScriptKind
    let isDeclarationFile: Bool
    /// The root of the tree.
    let node: Node

    var diagnostics: [Diagnostic] = []
    /// TypeScript-only syntax used in a JavaScript file.
    var jsDiagnostics: [Diagnostic] = []
    var jsDocDiagnostics: [Diagnostic] = []

    var directives: [CommentDirective] = []
    var pragmas: [Pragma] = []
    var checkJSDirective: CheckJSDirective?
    var referencedFiles: [FileReference] = []
    var typeReferences: [FileReference] = []
    var libReferences: [FileReference] = []

    var imports: [Node] = []
    var moduleAugmentations: [Node] = []
    var ambientModuleNames: [String] = []
    /// Whether the file imports `node:fs` rather than `fs`. Nothing if it does neither.
    var usesNodePrefix: Bool?

    /// The first thing that makes the file a module, or the file itself if an option does.
    var externalModuleIndicator = Node.none
    var commonJSModuleIndicator = Node.none

    var jsDocInfos: [JSDocInfo] = []
    /// Copies of JSDoc nodes that take part in the tree, by position.
    var reparsedClones: [Node] = []
    var nodeCount = 0
    var identifierCount = 0

    private(set) lazy var lineMap = LineMap(source)
    private let chunks: [Chunk]

    init(options: ParseOptions, source: SourceText, scriptKind: ScriptKind, node: Node, chunks: [Chunk]) {
        self.options = options
        self.source = source
        self.scriptKind = scriptKind
        self.node = node
        self.chunks = chunks
        isDeclarationFile = scriptKind != .json && options.isDeclarationFile
    }

    deinit { ChunkPool.shared.give(chunks) }

    var statements: NodeList { node.asSourceFile.statements }
    var isExternalModule: Bool { externalModuleIndicator.exists }
}

/// Where each line starts.
struct LineMap {
    let starts: [Int]

    init(_ source: SourceText) {
        var starts = [0]
        var pos = 0
        while pos < source.count {
            let current = source.decoded(at: pos)
            pos += current.size
            guard current.char.isLineBreak else { continue }
            if current.char == "\r", source.byte(pos) == 0x0A { pos += 1 }
            starts.append(pos)
        }
        self.starts = starts
    }

    /// Zero-based line, and column in UTF-16 units as editors count them.
    func position(_ pos: Int, in source: SourceText) -> (line: Int, column: Int) {
        var (low, high) = (0, starts.count)
        while high - low > 1 {
            let middle = (low + high) / 2
            if starts[middle] <= pos { low = middle } else { high = middle }
        }
        return (low, source.string(starts[low], max(pos, starts[low])).utf16.count)
    }
}
