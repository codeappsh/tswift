/// Names that lead to whole files.
extension DefinitionSearch {
    /// The file that `/// <reference path="…" />` and the like bring in.
    var reference: DefinitionList? {
        let source = file.source
        func touched(_ references: [FileReference]) -> FileReference? {
            references.first { $0.range.pos <= position && position <= $0.range.end }
        }
        if let reference = touched(source.referencedFiles) {
            let target = Path.join(Path.directory(of: file.path), reference.fileName)
            let lookup = SourceFileLookup(options: program.options, fileSystem: program.resolver.fileSystem)
            return list(reference, try? lookup.find(target, named: reference.fileName).get())
        }
        if let reference = touched(source.typeReferences) {
            let module = file.typeReferences.first { $0.key.name == Text(reference.fileName) }?.value
            return list(reference, module.flatMap { $0.isResolved ? $0.fileName.string : nil })
        }
        if let reference = touched(source.libReferences) {
            let name = StandardLibrary.fileName(for: reference.fileName)
            return list(reference, name.flatMap { name in file.references.first { $0.library == name }?.path })
        }
        return nil
    }

    private func list(_ reference: FileReference, _ path: String?) -> DefinitionList? {
        guard let path, program.file(at: path) != nil else { return nil }
        return DefinitionList(word: reference.range.pos..<reference.range.end, places: [Definition(path: path, range: 0..<0)])
    }

    /// Whether a string says which module an `import` or `export` is about.
    func isModuleName(_ node: Node) -> Bool {
        guard node.kind == .stringLiteral || node.kind == .noSubstitutionTemplateLiteral else { return false }
        let parent = node.parent
        switch parent.kind {
        case .importDeclaration, .jsImportDeclaration, .exportDeclaration, .externalModuleReference: return true
        case .literalType: return parent.parent.kind == .importType
        case .callExpression: return (isImportCall(parent) || isRequireCall(parent, false)) && parent.arguments.nodes.first == node
        default: return false
        }
    }

    /// Also finds what isn't checked, such as style sheets and packages without types.
    func path(ofModule node: Node) -> String? {
        let source = file.source.node.asSourceFile
        let module = program.getResolvedModule(source, node.text, program.getModeForUsageLocation(source, node))
        let found = program.getSourceFileForResolvedModule(module)
        if found.exists { return found.fileName.string }
        let name = node.text.string
        if Path.isRelative(name), case let path = Path.join(Path.directory(of: file.path), name), program.resolver.fileSystem.fileExists(path) {
            return path
        }
        // `declare module "name"` is in the middle of a file, and says more than the JavaScript of a package.
        if checker.getSymbolAtLocation(getReparsedNodeForNode(node), true).exists { return nil }
        return module.flatMap { $0.isResolved ? $0.fileName.string : nil }
    }
}
