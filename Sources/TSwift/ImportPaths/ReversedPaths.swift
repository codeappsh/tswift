import Synchronization

/// A table such as the `paths` option, ready to be read backwards: from a file to the name that leads there.
struct ReversedPaths: Sendable {
    private struct Target: Sendable {
        /// What the table calls it, with a star if it has one.
        let name: String
        let pattern: PathPattern
        /// With an extension of its own, a target is the file itself.
        let isExact: Bool
    }

    private let targets: [Target]

    /// - Parameter directory: The folder that the targets are relative to.
    init(_ table: PathMapping, in directory: String) {
        targets = table.entries.flatMap { entry in
            entry.targets.compactMap { target in
                let target = Path.route(to: Path.join(directory, target), from: directory)
                return PathPattern(target).map { Target(name: entry.pattern, pattern: $0, isExact: !Text(target).knownExtension.isEmpty) }
            }
        }
    }

    /// The first name that leads to one of the candidates, which are ways to write the relative path of a file.
    func name(for candidates: [String], file: String) -> String? {
        let withFile = candidates + [file]
        for target in targets {
            for candidate in target.isExact ? withFile : candidates {
                guard let star = target.pattern.match(candidate) else { continue }
                if !target.pattern.hasStar { return target.name }
                if !Path.isRelative(String(star)) { return target.name.replacingStar(with: star) }
            }
        }
        return nil
    }
}

/// The names that the `paths` option gives to files. They are the same for all files that import in the same way.
final class NamesFromOptions: Sendable {
    struct Key: Hashable, Sendable {
        let path: String
        let endings: [ImportEnding]
    }

    private struct State {
        var paths: ReversedPaths?
        var names: [Key: String?] = [:]
    }

    private let state = Mutex(State())

    func name(_ key: Key, prepare: () -> ReversedPaths, find: (ReversedPaths) -> String?) -> String? {
        let (known, prepared) = state.withLock { ($0.names[key], $0.paths) }
        if let known { return known }
        // Several threads may look for the same name, but all find the same one.
        let paths = prepared ?? prepare()
        let name = find(paths)
        state.withLock { state in
            state.paths = paths
            state.names[key] = .some(name)
        }
        return name
    }
}
