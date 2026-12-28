/// Names that are not in the file yet, but could be imported.
extension CompletionSearch {
    /// Adds them after all others. `names` has those that are in the list already, and whether they hide others. False if
    /// some may be missing, as not everything has been read.
    ///
    /// Leaves them out as long as nothing is typed. There can be tens of thousands, in no useful order.
    func addImports(to items: inout [CompletionItem], _ names: inout [Text: Bool]) -> Bool {
        guard takesImports, let catalog, let current = program.file(at: file.fileName.string) else { return true }
        if typedName.isEmpty, importStatement == nil { return true }
        let selection = catalog.selection(for: current, program, checker)
        let finder = ImportFixFinder(current, program, checker, selection.packages, catalog.paths(from: current))
        let request = ImportSuggestions.Request(typed: typedName, isTag: isAfterOpenTag, isType: isTypeExpected, isStatement: importStatement != nil)
        var hidden: Set<HashedKey> = []
        for (name, hides) in names where hides { hidden.insert(HashedKey(PathKey.hash(name.string))) }
        let found = ImportSuggestions(finder, request).find(in: selection.indexes, except: hidden)
        items.reserveCapacity(items.count + found.count)
        var seen: Set<HashedKey> = []
        let ending = importStatement == nil || !isInComment && navigator.usesSemicolons ? ";" : ""
        for suggestion in found {
            let (fix, export) = (suggestion.fix, suggestion.export)
            let nameHash = fix.name == export.name ? export.nameHash : PathKey.hash(fix.name)
            guard nameHash == export.nameHash || !hidden.contains(HashedKey(nameHash)),
                  seen.insert(HashedKey(TextHash.mix(nameHash, PathKey.hash(fix.path)))).inserted else { continue }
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
            items.append(item)
        }
        markTaken(found, &names)
        return selection.isComplete
    }

    /// Only names that could be added once more later are looked at, as making a `Text` of each takes time.
    private func markTaken(_ found: [ImportSuggestions.Suggestion], _ names: inout [Text: Bool]) {
        if !isChecked {
            for suggestion in found { names[Text(suggestion.fix.name)] = names[Text(suggestion.fix.name)] ?? false }
            return
        }
        let taken = Set(found.lazy.map { HashedKey($0.export.nameHash) })
        let added = (0..<WellKnown.keywordCount).map { WellKnown.text($0) } + [Text("assert")]
        for name in added where taken.contains(HashedKey(PathKey.hash(name.string))) { names[name] = names[name] ?? false }
    }

    /// Either the name says where it comes from, or the file needs an import.
    private func complete(_ item: inout CompletionItem, with fix: ImportFix) {
        switch fix.kind {
        case .useNamespace: item.insertText = "\(fix.namespace).\(fix.name)"
        case .qualifyType: item.insertText = "import(\(quoted(Text(fix.path)).string)).\(fix.name)"
        case .addToExisting, .addNew, .dropType: item.fix = fix
        }
        if item.insertText != nil { item.filterText = fix.name }
    }

    /// What is typed of the name so far. Nothing for `import type|`, where the word is part of the statement.
    private var typedName: String {
        if previousToken == contextToken, importStatement != nil { return "" }
        let word = wordAtCursor
        return file.source.string(word.lowerBound, max(word.lowerBound, min(position, word.upperBound)))
    }

    /// The whole statement, without a semicolon.
    private func text(of statement: ImportStatement, _ fix: ImportFix, _ form: ImportFix.Form) -> String {
        let start = isInComment ? "@import " : statement.isTypeOnly ? "import type " : "import "
        let path = quoted(Text(fix.path)).string
        return switch form {
        case .commonJS: "\(start)\(fix.name) = require(\(path))"
        case .default: "\(start)\(fix.name) from \(path)"
        case .namespace: "\(start)* as \(fix.name) from \(path)"
        case .named: "\(start){ \(statement.canBeTypeOnlyName ? "type " : "")\(fix.name) } from \(path)"
        }
    }
}
