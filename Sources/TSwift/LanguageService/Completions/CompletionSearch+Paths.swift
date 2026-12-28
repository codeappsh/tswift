/// The paths of imports.
extension CompletionSearch {
    /// Whether a string is the name of a module.
    func isModulePath(_ string: Node, in parent: Node) -> Bool {
        switch parent.kind {
        case .importDeclaration, .exportDeclaration, .externalModuleReference, .jsImportDeclaration, .jsDocImportTag: true
        case .literalType: parent.parent.kind == .importType
        case .callExpression: isImportCall(parent) || isJavaScript && isRequireCall(parent, false)
        default: false
        }
    }

    func pathList(for string: Node, _ content: Range<Int>) -> CompletionList? {
        guard let importer = program.file(at: file.fileName.string) else { return nil }
        let typed = string.text.string.replacing("\\", with: "/")
        var search = ModulePathSearch(importer, program.resolver, mode: importer.format(program.options).resolutionMode(at: string),
                                      declaredModules: checker.getAmbientModules().map { $0.name.withoutQuotes.string })
        search.search(typed)
        let quote = file.source[content.lowerBound - 1]
        let items = search.found.sorted { $0.key < $1.key }.map { name, kind in
            let escaped = Text(name).escaped(quote: quote).string
            var item = CompletionItem(label: name, kind: kind == .folder ? .folder : kind == .file ? .file : .module)
            if escaped != name { item.insertText = escaped }
            return item
        }
        // Something new is fine too, as the file may be created later.
        return CompletionList(items: items, word: lastPart(of: content), allowsNewNames: true)
    }

    private func lastPart(of content: Range<Int>) -> Range<Int> {
        let slash = content.last { file.source[$0] == UInt8(ascii: "/") }
        return (slash.map { $0 + 1 } ?? content.lowerBound)..<content.upperBound
    }
}
