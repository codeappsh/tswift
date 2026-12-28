import Synchronization

/// What a `package.json` says about finding the package's files.
final class PackageInfo: Sendable {
    let directory: String
    let name: String?
    let version: String?
    /// `module` or `commonjs`.
    let type: String?
    let main: String?
    let types: String?
    let typings: String?
    /// For looking up a configuration file.
    let configuration: String?
    let exports: JSONValue?
    let imports: JSONValue?
    /// Set for packages in `@types` that are only there because the real one has its own types.
    let hasNoTypes: Bool
    let peerDependencies: [String]
    /// Every package it needs when it runs.
    let dependencies: [String]
    /// The same without those that may be missing.
    let requiredPackages: [String]
    let developmentDependencies: [String]
    /// Where the files for this version of TypeScript are, from `typesVersions`.
    let versionPaths: PathMapping?
    /// The versions of the peers, once they have been looked up.
    private let knownPeers = Mutex<String?>(nil)

    /// A file that cannot be read counts as an empty one.
    init(directory: String, _ json: JSONValue?) {
        self.directory = directory
        name = json?["name"]?.string
        version = json?["version"]?.string
        type = json?["type"]?.string
        main = json?["main"]?.string
        types = json?["types"]?.string
        typings = json?["typings"]?.string
        hasNoTypes = json?["typings"]?.isNull ?? false
        configuration = json?["tsconfig"]?.string
        exports = json?["exports"]
        imports = json?["imports"]
        peerDependencies = json?["peerDependencies"]?.members?.map(\.name).sorted() ?? []
        dependencies = ["dependencies", "peerDependencies", "optionalDependencies"].flatMap { json?[$0]?.members?.map(\.name) ?? [] }
        requiredPackages = ["dependencies", "peerDependencies"].flatMap { json?[$0]?.members?.map(\.name) ?? [] }
        developmentDependencies = json?["devDependencies"]?.members?.map(\.name) ?? []
        versionPaths = json?["typesVersions"].flatMap(Self.versionPaths)
    }

    /// Which versions of other packages this one is used with. `find` is only called the first time.
    func peers(_ find: () -> String) -> String {
        if peerDependencies.isEmpty { return "" }
        if let known = knownPeers.withLock({ $0 }) { return known }
        let found = find()
        knownPeers.withLock { $0 = found }
        return found
    }

    /// `exports` and `imports` can say what a package offers only if they have a value.
    var hasExports: Bool { exports.map { !$0.isFalsy } ?? false }

    private static func versionPaths(_ versions: JSONValue) -> PathMapping? {
        let entry = versions.members?.first { VersionRange($0.name)?.contains(VersionRange.typeScript) ?? false }
        guard let paths = entry?.value.members else { return nil }
        return PathMapping(entries: paths.compactMap { path in path.value.array.map { (path.name, $0.map { $0.string ?? "" }) } })
    }
}

extension JSONValue {
    /// Whether the members of `exports` are conditions such as `import`, or places in the package that start with a dot.
    var hasConditions: Bool? {
        guard let members else { return nil }
        let names = members.map(\.name).filter { !$0.isEmpty }
        let special = names.filter { $0.hasPrefix(".") || $0.hasPrefix("#") }
        if special.isEmpty { return true }
        // A mixture means nothing.
        return special.count == names.count ? false : nil
    }
}

/// The `package.json` files that were read, by their folder.
final class PackageInfoCache: Sendable {
    private let fileSystem: any FileSystem
    /// Folders without the file are remembered too.
    private let entries = Mutex<PathMap<PackageInfo?>>([:])

    init(_ fileSystem: any FileSystem) { self.fileSystem = fileSystem }

    func info(in directory: String) -> PackageInfo? {
        if let known = entries.withLock({ $0[directory] }) { return known }
        // Several threads may read the same file, but all get the same result.
        let info = read(directory)
        return entries.withLock { entries in
            if let known = entries[directory] { return known }
            entries[directory] = .some(info)
            return info
        }
    }

    /// The folders where one was found.
    var directories: [String] { entries.withLock { $0.compactMap { $0.value == nil ? nil : $0.key.path } } }

    private func read(_ directory: String) -> PackageInfo? {
        let path = directory == "/" ? "/package.json" : "\(directory)/package.json"
        guard fileSystem.fileExists(path), let text = fileSystem.read(path) else { return nil }
        return PackageInfo(directory: directory, JSONReader.read(text.bytes))
    }

    /// The nearest one from a folder upwards.
    func scope(of directory: String) -> PackageInfo? {
        var directory = directory
        while true {
            if let info = info(in: directory) { return info }
            let parent = Path.directory(of: directory)
            if parent.isEmpty || parent == directory { return nil }
            directory = parent
        }
    }
}
