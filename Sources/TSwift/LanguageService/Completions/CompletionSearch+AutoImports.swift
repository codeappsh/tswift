/// Names that are not in the file yet, but could be imported.
extension CompletionSearch {
    /// Adds them after all others. `names` has those that are in the list already, and whether they hide others. False if
    /// some may be missing, as not everything has been read.
    func addImports(to items: inout [CompletionItem], _ names: inout [Text: Bool]) -> Bool {
        guard takesImports, let catalog, let current = program.file(at: file.fileName.string) else { return true }
        let selection = catalog.selection(for: current, program, checker)
        let finder = ImportFixFinder(current, program, checker, selection.packages, catalog.paths(from: current))
        let request = ImportSuggestions.Request(typed: typedName, isTag: isAfterOpenTag, isType: isTypeExpected, isStatement: importStatement != nil)
        let hiding = names
        let found = ImportSuggestions(finder, request).find(in: selection.indexes) { hiding[Text($0)] == true }
        var seen: Set<[String]> = []
        let ending = importStatement == nil || navigator.usesSemicolons ? ";" : ""
        for suggestion in found {
            let (fix, export) = (suggestion.fix, suggestion.export)
            guard hiding[Text(fix.name)] != true, seen.insert([fix.name, fix.path]).inserted else { continue }
            var item = CompletionItem(label: fix.name, kind: export.kind, rank: .autoImport)
            item.importPath = fix.path
            if let importStatement {
                item.rank = .normal
                item.insertText = text(of: importStatement, fix, finder.form(for: export, isStatement: true)) + ending
                item.filterText = item.insertText
                item.replacement = importStatement.replacement.map { $0.pos..<$0.end }
            } else {
                complete(&item, with: fix)
            }
            names[Text(fix.name)] = false
            items.append(item)
        }
        return selection.isComplete
    }

    /// Either the name says where it comes from, or the file needs an import.
    private func complete(_ item: inout CompletionItem, with fix: ImportFix) {
        switch fix.kind {
        case .useNamespace: item.insertText = "\(fix.namespace).\(fix.name)"
        case .qualifyType: item.insertText = "import(\(quoted(Text(fix.path)))).\(fix.name)"
        case .addToExisting, .addNew, .dropType: item.fix = fix
        }
        if item.insertText != nil { item.filterText = fix.name }
    }

    /// What is typed of the name so far. Nothing for `import type|`, where the word is part of the statement.
    private var typedName: String {
        guard previousToken.exists, previousToken.kind == .identifier else { return "" }
        return previousToken == contextToken && importStatement != nil ? "" : previousToken.text.string
    }

    /// The whole statement, without a semicolon.
    private func text(of statement: ImportStatement, _ fix: ImportFix, _ form: ImportFix.Form) -> String {
        let start = statement.isTypeOnly ? "import type " : "import "
        let path = quoted(Text(fix.path)).string
        return switch form {
        case .commonJS: "\(start)\(fix.name) = require(\(path))"
        case .default: "\(start)\(fix.name) from \(path)"
        case .namespace: "\(start)* as \(fix.name) from \(path)"
        case .named: "\(start){ \(statement.canBeTypeOnlyName ? "type " : "")\(fix.name) } from \(path)"
        }
    }
}
