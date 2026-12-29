import Darwin
import os
import Synchronization

/// How to parse a file, beyond what its name says.
struct ParseOptions: Sendable {
    let fileName: String
    /// Whether using JSX makes the file a module.
    var jsxMakesModule = false
    /// Whether the file is a module even without imports and exports.
    var isAlwaysModule = false

    init(fileName: String, jsxMakesModule: Bool = false, isAlwaysModule: Bool = false) {
        self.fileName = fileName
        self.jsxMakesModule = jsxMakesModule
        self.isAlwaysModule = isAlwaysModule
        isDeclarationFile = Self.isDeclarationFile(fileName)
    }

    let isDeclarationFile: Bool

    /// Works on bytes, because walking the characters of a long path took as long as parsing a small file.
    static func isDeclarationFile(_ name: String) -> Bool {
        var name = name
        return name.withUTF8 { path in
            let slash = path.lastIndex { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "\\") }
            let base = path[(slash.map { $0 + 1 } ?? 0)...]
            func ends(with suffix: StaticString) -> Bool {
                suffix.withUTF8Buffer { base.count >= $0.count && memcmp(path.baseAddress! + path.count - $0.count, $0.baseAddress!, $0.count) == 0 }
            }
            if ends(with: ".d.ts") || ends(with: ".d.mts") || ends(with: ".d.cts") { return true }
            // `styles.d.css.ts` declares the types of `styles.css`.
            guard ends(with: ".ts"), base.count >= 3 else { return false }
            return base.indices.dropLast(2).contains { path[$0] == 0x2E && path[$0 + 1] == UInt8(ascii: "d") && path[$0 + 2] == 0x2E }
        }
    }

    /// The kind of file, from the end of its name. `.unknown` for anything that is not a script.
    static func scriptKind(of name: String) -> ScriptKind {
        guard let dot = name.utf8.lastIndex(of: 0x2E) else { return .unknown }
        return switch name.utf8[dot...].count > 5 ? "" : name[dot...].lowercased() {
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
    let name: Text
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

    private var ownJSDocInfos: [JSDocInfo] = []
    /// Where the file comes from, if an earlier run left it.
    private let saved: SavedFile?
    private let text: OSAllocatedUnfairLock<FileText>
    /// Copies of JSDoc nodes that take part in the tree, by position.
    var reparsedClones: [Node] = []
    var nodeCount = 0
    var identifierCount = 0

    // Set by the binder. The tree itself holds the symbols.
    private let boundState = Atomic(false)
    private let bindingLock = OSAllocatedUnfairLock()
    var isBound: Bool { boundState.load(ordering: .acquiring) }
    private(set) var symbolCount = 0
    private(set) var bindDiagnostics: [Diagnostic] = []
    var patternModules: [PatternModule] = []
    /// Names from `export as namespace`.
    var globalExports = SymbolTable.none

    private let savedLineMap = OSAllocatedUnfairLock<LineMap?>(initialState: nil)
    private var chunks: [Chunk]
    /// Whether no other file can get to anything in here, so that its tree can go once it is checked. See `LeafFiles`.
    var isLeaf = false
    private var isTreeReleased = false

    init(options: ParseOptions, source: SourceText, scriptKind: ScriptKind, node: Node, chunks: [Chunk]) {
        self.options = options
        name = Text(options.fileName)
        text = .init(initialState: FileText(loaded: source))
        saved = nil
        self.scriptKind = scriptKind
        self.node = node
        self.chunks = chunks
        isDeclarationFile = scriptKind != .json && options.isDeclarationFile
    }

    /// A file from an earlier run. Its tree is in the heap already, and belongs to all of the run.
    init(_ saved: SavedFile) {
        self.saved = saved
        text = .init(initialState: FileText())
        options = saved.options
        name = Text(options.fileName)
        scriptKind = .ts
        isDeclarationFile = true
        node = saved.node
        chunks = []
        externalModuleIndicator = saved.moduleIndicator
        commonJSModuleIndicator = saved.commonJSIndicator
        globalExports = saved.globalExports
        imports = saved.imports
        moduleAugmentations = saved.augmentations
        ambientModuleNames = saved.ambientNames
        usesNodePrefix = saved.usesNodePrefix
        nodeCount = saved.number(.nodeCount)
        identifierCount = saved.number(.identifierCount)
        symbolCount = saved.number(.symbolCount)
        boundState.store(true, ordering: .releasing)
    }

    /// The text. If it is not in memory, it is read when it is needed, which is for errors.
    var source: SourceText { text.withLock { $0.get(options.fileName) } }

    /// Gives back the memory of the text. The tree has copies of all it needs.
    func releaseText() { text.withLock { $0.release() } }

    /// Whether the file changed on disk after its text was released, so that `source` is not what was parsed.
    var isTextLost: Bool { text.withLock { $0.isLost } }

    var jsDocInfos: [JSDocInfo] {
        get { saved?.comments ?? ownJSDocInfos }
        set { ownJSDocInfos = newValue }
    }

    deinit {
        // The number of the file went with its tree.
        if isTreeReleased { return }
        FileTable.remove(self)
        ChunkPool.shared.give(chunks)
    }

    /// Gives back the memory of the tree and its symbols. Nobody may look at them after this.
    func releaseTree() {
        isTreeReleased = true
        ChunkPool.shared.retire(chunks)
    }

    /// The file now owns the memory of its symbols too.
    func finishBinding(chunks: [Chunk], symbolCount: Int, diagnostics: [Diagnostic]) {
        self.chunks += chunks
        self.symbolCount = symbolCount
        own(diagnostics)
        bindDiagnostics = diagnostics
        boundState.store(true, ordering: .releasing)
    }

    /// Binds the file if that was put off. Several checkers may ask at once.
    @inline(__always)
    func bindIfNeeded(_ cache: TextCache) {
        if !isBound { bindLate(cache) }
    }

    @inline(never)
    private func bindLate(_ cache: TextCache) {
        bindingLock.lock()
        defer { bindingLock.unlock() }
        if !isBound { Binder.bind(self, cache: cache) }
    }

    /// Whether nobody needs the symbols of this file before something is imported from it. That goes for the modules of
    /// packages, unless they add to what is global or to other modules.
    var canBeBoundLate: Bool {
        isDeclarationFile && externalModuleIndicator.exists && moduleAugmentations.isEmpty && ambientModuleNames.isEmpty
            && !statements.contains { $0.kind == .namespaceExportDeclaration }
    }

    /// Problems say where they are, but do not know in which file until they are given to it.
    func own(_ diagnostics: [Diagnostic]) {
        for diagnostic in diagnostics {
            diagnostic.file = node.asSourceFile
            for related in diagnostic.related where related.file.isNone { related.file = node.asSourceFile }
        }
    }

    /// Made when first needed, which is for the first error. Several checkers may ask at once.
    var lineMap: LineMap {
        savedLineMap.withLock { saved in
            if let saved { return saved }
            let map = LineMap(source)
            saved = map
            return map
        }
    }

    var statements: NodeList { node.asSourceFile.statements }
    var isExternalModule: Bool { externalModuleIndicator.exists }
}

/// Where each line starts.
struct LineMap: Sendable {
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
        let line = line(of: pos)
        return (line, source.string(starts[line], max(pos, starts[line])).utf16.count)
    }
}
