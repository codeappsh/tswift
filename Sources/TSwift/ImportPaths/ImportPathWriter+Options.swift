/// Imports by the names that the `paths` option gives.
extension ImportPathWriter {
    func pathFromOptions(to path: String) -> String? {
        let directory = program.resolver.pathsDirectory
        return name(in: options.paths, for: Path.route(to: path, from: directory), of: path, directory, endings(for: mode))
    }

    /// Reads the table backwards. `relative` is the path as seen from the folder that the targets are relative to.
    func name(in table: PathMapping, for relative: String, of path: String, _ directory: String, _ endings: [ImportEnding]) -> String? {
        let candidates = endings.map { withEnding(relative, of: path, [$0]) }
        for entry in table.entries {
            for target in entry.targets {
                let target = Path.route(to: Path.join(directory, target), from: directory)
                // With an extension of its own, a target is the file itself.
                let isExact = !Text(target).knownExtension.isEmpty
                guard let pattern = PathPattern(target) else { continue }
                for candidate in isExact ? candidates + [relative] : candidates {
                    guard let star = pattern.match(candidate) else { continue }
                    if !pattern.hasStar { return entry.pattern }
                    if !Path.isRelative(String(star)) { return entry.pattern.replacingStar(with: star) }
                }
            }
        }
        return nil
    }
}

extension String {
    func replacingStar(with text: some StringProtocol) -> String {
        guard let star = firstIndex(of: "*") else { return self }
        return "\(self[..<star])\(text)\(self[index(after: star)...])"
    }
}
