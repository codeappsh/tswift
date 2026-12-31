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
        if let path = uncheckedFile(node.text.string, importedIn: file.path) { return path }
        // `declare module "name"` is in the middle of a file, and says more than the JavaScript of a package.
        if checker.getSymbolAtLocation(getReparsedNodeForNode(node), true).exists { return nil }
        return module.flatMap { $0.isResolved ? $0.fileName.string : nil }
    }

    /// The file behind a name that is imported from something that isn't checked, such as a component of Vue. All that is known
    /// about it otherwise is a `declare module "*.vue"`, if there is one. Also follows files that only pass it on.
    func path(ofFileImportedAs node: Node) -> String? {
        guard node.kind == .identifier else { return nil }
        var symbol = node.parent.kind == .shorthandPropertyAssignment
            ? checker.getResolvedSymbol(node) : checker.getSymbolAtLocation(getReparsedNodeForNode(node), true)
        var seen: [Symbol] = []
        while symbol.exists, symbol.flags.has(.alias), !seen.contains(symbol), !symbol.declarations.isEmpty {
            seen.append(symbol)
            let declaration = symbol.declarations[0]
            let statement = findAncestor(declaration) { $0.kind == .importDeclaration || $0.kind == .jsImportDeclaration || $0.kind == .exportDeclaration }
            if statement.exists, statement.moduleSpecifier.exists, let path = uncheckedFile(statement.moduleSpecifier) { return path }
            symbol = checker.getImmediateAliasedSymbol(symbol)
        }
        return nil
    }

    private func uncheckedFile(_ specifier: Node) -> String? {
        let source = specifier.sourceFile
        let module = program.getResolvedModule(source, specifier.text, program.getModeForUsageLocation(source, specifier))
        if program.getSourceFileForResolvedModule(module).exists { return nil }
        return uncheckedFile(specifier.text.string, importedIn: specifier.sourceFile.file.options.fileName)
    }

    /// A file with exactly this name, whatever is in it. The name can start with something from the `paths` option.
    /// Reads the file to know, because which files a folder has is only looked up once, and these can be new.
    private func uncheckedFile(_ name: String, importedIn file: String) -> String? {
        let (folder, files) = (Path.directory(of: file), program.resolver.fileSystem)
        if Path.isRelative(name) {
            let path = Path.join(folder, name)
            return files.read(path) != nil ? path : nil
        }
        let options = program.options
        if options.paths.isEmpty { return nil }
        var search = ModuleSearch(name, in: folder, mode: .esNext, forTypes: false, program.resolver)
        return search.search(options.paths, for: name, in: program.resolver.pathsDirectory, search.kinds) { _, candidate, _ in
            files.read(candidate.path) != nil ? ModuleSearch.Found(path: candidate.path) : nil
        }?.path
    }
}
