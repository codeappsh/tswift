/// The places that the options `paths` and `rootDirs` name.
extension ModuleSearch {
    mutating func searchConfiguredPlaces() -> Found? {
        if !options.paths.isEmpty, !name.hasPrefix("./"), !name.hasPrefix("../"), name != ".", name != "..",
           let found = search(options.paths, for: name, in: resolver.pathsDirectory, kinds, { $0.search($1, $2) }) {
            return found
        }
        return isRelative && !options.rootDirs.isEmpty ? searchRoots() : nil
    }

    mutating func search(_ paths: PathMapping, for name: String, in directory: String, _ kinds: Kinds,
                         _ search: (inout ModuleSearch, Candidate, Kinds) -> Found?) -> Found? {
        guard let (targets, star) = paths.best(for: name) else { return nil }
        for target in targets {
            let place = target.firstIndex(of: "*").map { "\(target[..<$0])\(star)\(target[target.index(after: $0)...])" } ?? target
            let candidate = Candidate(place, in: directory)
            let fileExtension = Self.knownExtension(target)
            if let fileExtension, !candidate.isDirectory, let path = existing(candidate.path) { return Found(path: path, fileExtension: fileExtension) }
            let saved = hasConfiguredExtension
            if fileExtension != nil { hasConfiguredExtension = true }
            let found = search(&self, candidate, kinds)
            hasConfiguredExtension = saved
            if let found { return found }
        }
        return nil
    }

    /// Treats several folders as if their files were in one.
    private mutating func searchRoots() -> Found? {
        let candidate = Candidate(name, in: directory)
        let roots = options.rootDirs.map { resolver.absolute($0) }
        func contains(_ root: String) -> Bool { root == "/" || candidate.path.hasPrefix(root + "/") || candidate.isDirectory && candidate.path == root }
        guard let own = roots.filter(contains).max(by: { $0.count < $1.count }) else { return nil }
        if let found = search(candidate, kinds) { return found }
        let rest = String(candidate.path.dropFirst(own == "/" ? 1 : own.count + 1))
        for root in roots where root != own {
            var other = Candidate(rest, in: root)
            other.isDirectory = candidate.isDirectory || rest.isEmpty
            if let found = search(other, kinds) { return found }
        }
        return nil
    }
}
