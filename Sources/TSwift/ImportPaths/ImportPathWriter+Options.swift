/// Imports by the names that the `paths` option gives.
extension ImportPathWriter {
    func pathFromOptions(to path: String) -> String? {
        if options.paths.isEmpty { return nil }
        let directory = program.resolver.pathsDirectory
        let endings = endings(for: mode)
        return program.namesFromOptions.name(NamesFromOptions.Key(path: path, endings: endings)) {
            ReversedPaths(options.paths, in: directory)
        } find: {
            name(in: $0, for: Path.route(to: path, from: directory), of: path, endings)
        }
    }

    /// `relative` is the path as seen from the folder that the targets are relative to.
    func name(in table: ReversedPaths, for relative: String, of path: String, _ endings: [ImportEnding]) -> String? {
        table.name(for: endings.map { withEnding(relative, of: path, [$0]) }, file: relative)
    }
}

extension String {
    func replacingStar(with text: some StringProtocol) -> String {
        guard let star = firstIndex(of: "*") else { return self }
        return "\(self[..<star])\(text)\(self[index(after: star)...])"
    }
}
