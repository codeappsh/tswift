extension ProgramFile {
    /// Where this file first refers to another one. Nothing if the reference is not written down, like the JSX runtime.
    func place(of file: ProgramFile) -> TextRange? {
        let path = Text(file.path)
        let names = Set(modules.lazy.filter { $1.fileName == path }.map(\.key.name))
        if let specifier = source.imports.first(where: { names.contains($0.text) }) {
            let cache = TextCache()
            defer { cache.deallocate() }
            return source.errorRange(of: specifier, cache: cache)
        }
        let packages = Set(typeReferences.lazy.filter { $1.fileName == path }.map(\.key.name))
        let folder = Path.directory(of: self.path)
        return source.referencedFiles.first { file.path.hasPrefix(Path.join(folder, $0.fileName)) }?.range
            ?? source.typeReferences.first { packages.contains(Text($0.fileName)) }?.range
    }
}
