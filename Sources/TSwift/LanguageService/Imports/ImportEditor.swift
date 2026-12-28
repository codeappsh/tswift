/// Writes imports into a file in the way its author does: sorted if the others are, and with the same quotes and line breaks.
struct ImportEditor {
    let navigator: FileNavigator
    let isVerbatim: Bool
    var edits: [TextEdit] = []

    var file: SourceFile { navigator.file }
    var source: SourceText { navigator.source }
    var statements: [Node] { file.node.asSourceFile.statements.nodes.filter { !$0.flags.has(.reparsed) } }
    private(set) lazy var lineBreak = findLineBreak()

    /// - Parameter isVerbatim: Whether imports stay in the output unless they say `type`.
    init(_ navigator: FileNavigator, isVerbatim: Bool) { (self.navigator, self.isVerbatim) = (navigator, isVerbatim) }

    /// The edits that `fix` takes, in the order of the file.
    static func edits(for fix: ImportFix, _ navigator: FileNavigator, isVerbatim: Bool) -> [TextEdit] {
        var editor = ImportEditor(navigator, isVerbatim: isVerbatim)
        switch fix.kind {
        // The name itself says it all.
        case .useNamespace, .qualifyType: break
        case .addToExisting:
            // The file may have changed since the fix was found.
            if let existing = editor.existingImport(for: fix) { editor.add(fix, to: existing) } else { editor.addStatement(for: fix) }
        case .addNew: editor.addStatement(for: fix)
        case .dropType: editor.dropType(of: fix.name)
        }
        return editor.edits.inOrder
    }

    private func existingImport(for fix: ImportFix) -> Node? {
        func fits(_ specifier: Node) -> Bool {
            specifier.text.string == fix.path && specifier.importAround.map { $0.canTake(fix.form, fix.typeUse) } == true
        }
        let imports = file.imports
        if imports.indices.contains(fix.importIndex), fits(imports[fix.importIndex]) { return imports[fix.importIndex].importAround }
        return imports.first(where: fits)?.importAround
    }

    // MARK: A new statement

    private mutating func addStatement(for fix: ImportFix) {
        let isTypeOnly = !fix.usesRequire && (fix.form == .named || fix.form == .default)
            && (fix.typeUse == .required || isVerbatim && fix.typeUse != .notAllowed)
        let text = text(for: fix, isTypeOnly) + (navigator.usesSemicolons ? ";" : "")
        let key = ImportSortKey(path: fix.path, form: form(of: fix, isTypeOnly))
        let others = statements.filter { fix.usesRequire ? $0.isRequireStatement : $0.isImportStatement }
        guard let last = others.last else { return insertAtTop(text) }
        let keys = others.map(\.importSortKey)
        let (order, isSorted) = NameOrder.detect(in: [keys.map(\.path)])
        let index = isSorted ? keys.insertionIndex(of: key) { ImportSortKey.compare($0, $1, order) } : others.count
        if index == 0 {
            // Comments at the top of the file are about the file.
            let place = others[0] == statements[0] ? navigator.start(of: others[0]) : startWithComments(of: others[0])
            edits.insert(text + lineBreak, at: place)
        } else {
            insert(text, after: isSorted ? others[index - 1] : last)
        }
    }

    private func text(for fix: ImportFix, _ isTypeOnly: Bool) -> String {
        let path = Text(fix.path).quoted(with: navigator.quote).string
        let name = fix.name
        if fix.usesRequire {
            let target = switch fix.form {
            case .named: "{ \(name) }"
            case .default: "{ default: \(name) }"
            case .namespace, .commonJS: name
            }
            return "const \(target) = require(\(path))"
        }
        let start = isTypeOnly ? "import type " : "import "
        return switch fix.form {
        case .named: "\(start){ \(name) } from \(path)"
        case .default: "\(start)\(name) from \(path)"
        case .namespace: "\(start)* as \(name) from \(path)"
        case .commonJS: "\(start)\(name) = require(\(path))"
        }
    }

    private func form(of fix: ImportFix, _ isTypeOnly: Bool) -> ImportSortKey.Form {
        if fix.usesRequire { return .require }
        if isTypeOnly { return .typeOnly }
        return switch fix.form {
        case .named: .named
        case .default: .default
        case .namespace: .namespace
        case .commonJS: .importEquals
        }
    }

    private mutating func insert(_ text: String, after statement: Node) {
        let place = Trivia.skip(source, statement.end, stopAfterLineBreak: true)
        let isNextLine = place > statement.end && source[place - 1].isLineBreak
        if isNextLine { return edits.insert(text + lineBreak, at: place) }
        // Something else on the same line stays there.
        edits.insert(lineBreak + text, at: place == source.count ? place : statement.end)
    }

    /// Where the comments start that are about a node. Those on the line before belong to what came before.
    func startWithComments(of node: Node) -> Int {
        let start = navigator.start(of: node)
        let next = Trivia.skip(source, node.pos, stopAfterLineBreak: true)
        return next > start ? start : Trivia.skip(source, next, stopAtComments: true)
    }

    private func findLineBreak() -> String {
        var pos = 0
        while pos < source.count, source[pos] != UInt8(ascii: "\n") { pos += 1 }
        return pos > 0 && pos < source.count && source[pos - 1] == UInt8(ascii: "\r") ? "\r\n" : "\n"
    }
}

extension Node {
    fileprivate var isImportStatement: Bool { kind == .importDeclaration || kind == .importEqualsDeclaration }

    /// `const a = require("a")`
    fileprivate var isRequireStatement: Bool {
        guard kind == .variableStatement else { return false }
        let variables = asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes
        return !variables.isEmpty && variables.every(isVariableDeclarationInitializedToRequire)
    }

    fileprivate var importSortKey: ImportSortKey {
        switch kind {
        case .importEqualsDeclaration:
            let reference = asImportEqualsDeclaration.moduleReference
            let path = reference.kind == .externalModuleReference ? reference.expression.moduleName : ""
            return ImportSortKey(path: path, form: .importEquals)
        case .variableStatement:
            let variable = asVariableStatement.declarationList.asVariableDeclarationList.declarations.nodes[0]
            return ImportSortKey(path: variable.requiredPath, form: .require)
        default:
            return ImportSortKey(path: moduleSpecifier.moduleName, form: importForm)
        }
    }

    private var importForm: ImportSortKey.Form {
        guard importClause.exists else { return .sideEffect }
        let clause = importClause.asImportClause
        if importClause.isTypeOnly { return .typeOnly }
        if clause.namedBindings.exists, clause.namedBindings.kind == .namespaceImport { return .namespace }
        return importClause.name.exists ? .default : .named
    }

    private var requiredPath: String {
        guard initializer.exists, initializer.kind == .callExpression, !initializer.arguments.isEmpty else { return "" }
        return initializer.arguments[0].moduleName
    }

    private var moduleName: String { exists && isStringLiteralLike ? text.string : "" }
}

extension UInt8 {
    var isLineBreak: Bool { self == UInt8(ascii: "\n") || self == UInt8(ascii: "\r") }
}
