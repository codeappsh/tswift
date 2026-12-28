/// A file of a package that others can import, and by which name.
struct PackageEntryPoint: Sendable {
    /// How much of the name's end is up to the importing file.
    enum Ending: Sendable {
        case fixed
        /// The extension can be another one, but has to be there.
        case hasExtension
        /// The name is just the path of the file, so extension and `/index` can go.
        case free
    }

    /// Without links.
    let path: String
    let name: String
    let ending: Ending
    /// The conditions that an import has to meet to get here.
    var needed: Set<String> = []
    /// The conditions that would lead it somewhere else.
    var forbidden: Set<String> = []

    func isReachable(with conditions: Set<String>) -> Bool { needed.isSubset(of: conditions) && forbidden.isDisjoint(with: conditions) }
}

/// Goes through what the `package.json` of a package offers, and finds the files.
struct EntryPointFinder {
    private let resolver: ModuleResolver
    private let folder: String
    private let name: String
    private var search: ModuleSearch
    private var found: [PackageEntryPoint] = []
    /// The files in and below a folder, as several patterns can ask for them.
    private var listed: [String: [String]] = [:]

    /// - Parameter searchesFolder: Whether to take every file of a package without `exports`, not only the main one.
    static func find(in folder: String, of name: String, searchesFolder: Bool, _ resolver: ModuleResolver) -> [PackageEntryPoint] {
        var finder = EntryPointFinder(folder, name, resolver)
        finder.find(searchesFolder)
        return finder.found
    }

    private init(_ folder: String, _ name: String, _ resolver: ModuleResolver) {
        (self.resolver, self.folder, self.name) = (resolver, folder, name)
        search = ModuleSearch(name, in: folder, mode: .none, forTypes: false, resolver)
    }

    private mutating func find(_ searchesFolder: Bool) {
        let package = resolver.packages.info(in: folder)
        if let exports = package?.exports, !exports.isNull {
            guard exports.hasConditions == false, let places = exports.members else { return follow(exports, ".") }
            for (place, target) in places { follow(target, place) }
            return
        }
        let main = search.searchDirectory(folder, .typed, package)?.path ?? ""
        if !main.isEmpty { add(main, name, .fixed) }
        guard searchesFolder else { return }
        for path in files(in: folder) where path != main { add(path, "\(name)/\(path.dropFirst(folder.count + 1))", .free) }
    }

    private mutating func add(_ path: String, _ name: String, _ ending: PackageEntryPoint.Ending, _ needed: Set<String> = [], _ forbidden: Set<String> = []) {
        found.append(PackageEntryPoint(path: resolver.fileSystem.realPath(path), name: name, ending: ending, needed: needed, forbidden: forbidden))
    }

    // MARK: Exports

    private mutating func follow(_ target: JSONValue, _ place: String, _ needed: Set<String> = [], _ forbidden: Set<String> = []) {
        switch target {
        case .string(let path) where path.hasPrefix("./"):
            if path.contains("*") { addFiles(like: path, place, needed, forbidden) } else { addFile(path, place, needed, forbidden) }
        case .array(let targets): for target in targets { follow(target, place, needed, forbidden) }
        case .object(let members):
            var (forbidden, earlier) = (forbidden, [String]())
            for (condition, target) in members where !forbidden.contains(condition) {
                // Everybody who looks for types meets these, and nobody gets past them.
                if ModuleSearch.holds(condition, ["types"]) { return follow(target, place, needed, forbidden) }
                forbidden.formUnion(earlier)
                earlier.append(condition)
                follow(target, place, needed.union([condition]), forbidden)
            }
        default: break
        }
    }

    private mutating func addFile(_ path: String, _ place: String, _ needed: Set<String>, _ forbidden: Set<String>) {
        if path.dropFirst(2).split(separator: "/").contains(where: { $0 == ".." || $0 == "." || $0 == "node_modules" }) { return }
        guard let file = search.searchConfiguredFile(ModuleSearch.Candidate(path, in: folder), .typed) else { return }
        add(file.path, Path.joined(name, place), .fixed, needed, forbidden)
    }

    private mutating func addFiles(like path: String, _ place: String, _ needed: Set<String>, _ forbidden: Set<String>) {
        guard let pattern = PathPattern(String(path.dropFirst(2))) else { return }
        let base = Path.join(folder, Path.directory(of: "./" + pattern.prefix))
        for file in files(in: base) {
            let relative = String(file.dropFirst(folder.count + 1))
            let compiled = Path.withoutKnownExtension(relative) + Self.javaScriptExtension(of: relative)
            guard let star = pattern.match(relative) ?? pattern.match(compiled) else { continue }
            let place = place.replacingStar(with: star)
            let rest = place.hasPrefix("./") ? String(place.dropFirst(2)) : place
            if rest.isEmpty { continue }
            add(file, "\(name)/\(rest)", path.hasSuffix("*") ? .hasExtension : .fixed, needed, forbidden)
        }
    }

    private static func javaScriptExtension(of path: String) -> String {
        switch Text(path).knownExtension {
        case FileExtension.mts, FileExtension.dmts: ".mjs"
        case FileExtension.cts, FileExtension.dcts: ".cjs"
        default: ".js"
        }
    }

    // MARK: Folders

    private mutating func files(in folder: String) -> [String] {
        if let known = listed[folder] { return known }
        var (files, waiting) = ([String](), [folder])
        while let folder = waiting.popLast() {
            let entries = resolver.fileSystem.entries(in: folder)
            for name in entries.files where !name.hasPrefix(".") && Text(name).hasExtension(among: FileExtension.typeScript) {
                files.append("\(folder)/\(name)")
            }
            for name in entries.folders.reversed() where !name.hasPrefix(".") && !Self.isForPackages(name) { waiting.append("\(folder)/\(name)") }
        }
        listed[folder] = files
        return files
    }

    private static func isForPackages(_ name: String) -> Bool {
        name == "node_modules" || name == "bower_components" || name == "jspm_packages"
    }
}
