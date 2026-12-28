extension ProgramFile {
    /// Where this file first refers to another one. Nothing if the reference is not written down, like the JSX runtime.
    func place(of filePath: String) -> TextRange? {
        let path = Text(filePath)
        let names = Set(modules.lazy.filter { $1.fileName == path }.map(\.key.name))
        if let specifier = source.imports.first(where: { names.contains($0.text) }) {
            let cache = TextCache()
            defer { cache.deallocate() }
            return source.errorRange(of: specifier, cache: cache)
        }
        let packages = Set(typeReferences.lazy.filter { $1.fileName == path }.map(\.key.name))
        let folder = Path.directory(of: self.path)
        return source.referencedFiles.first { filePath.hasPrefix(Path.join(folder, $0.fileName)) }?.range
            ?? source.typeReferences.first { packages.contains(Text($0.fileName)) }?.range
    }

    /// Adds a problem with a file at the place where this one refers to it. False if there is no such place.
    func report(_ message: Message, _ arguments: [String], whereItRefersTo path: String) -> Bool {
        guard let place = place(of: path) else { return false }
        let diagnostic = Diagnostic(message, place, arguments)
        diagnostic.file = source.node.asSourceFile
        diagnostics.append(diagnostic)
        return true
    }
}
