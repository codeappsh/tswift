/// The names of packages.
enum PackageName {
    /// Splits `@scope/name/some/file` into the package and the rest.
    static func split(_ name: String) -> (package: String, rest: String) {
        let parts = name.split(separator: "/", maxSplits: name.hasPrefix("@") ? 2 : 1, omittingEmptySubsequences: false)
        let count = name.hasPrefix("@") ? 2 : 1
        guard parts.count > count else { return (name, "") }
        return (parts[..<count].joined(separator: "/"), String(parts[count]))
    }

    /// How a package is called within `@types`, where there are no scopes: `scope__name`.
    static func mangled(_ name: String) -> String {
        guard name.hasPrefix("@"), let slash = name.firstIndex(of: "/") else { return name }
        return "\(name[name.index(after: name.startIndex)..<slash])__\(name[name.index(after: slash)...])"
    }

    /// The other way around, for a path that may start with `@types`.
    static func ofTypes(_ name: String) -> String {
        guard name.hasPrefix("@types/") else { return name }
        let name = name.dropFirst(7)
        guard let separator = name.firstRange(of: "__") else { return String(name) }
        return "@\(name[..<separator.lowerBound])/\(name[separator.upperBound...])"
    }

    /// The folder of the package that a file belongs to, if it is in `node_modules`.
    static func directory(of path: String) -> String? {
        guard let start = Path.startOfPackage(path) else { return nil }
        let (bytes, slash) = (path.utf8, UInt8(ascii: "/"))
        let isScoped = bytes[start...].first == UInt8(ascii: "@")
        guard var end = bytes[start...].firstIndex(of: slash) else { return String(path[..<bytes.index(before: start)]) }
        if isScoped, let next = bytes[bytes.index(after: end)...].firstIndex(of: slash) { end = next }
        return String(path[..<end])
    }
}

/// Which package a file is from. Two copies of the same one are interchangeable.
struct PackageID: Hashable, Sendable {
    var name = Text.none
    var version = Text.none
    /// The path within the package.
    var file = Text.none
    /// The versions of the packages it is used with.
    var peers = Text.none
}

extension PackageID {
    init(name: String, version: String, file: String, peers: String) {
        func text(_ part: String) -> Text { part.isEmpty ? .none : Text(part) }
        self.init(name: text(name), version: text(version), file: text(file), peers: text(peers))
    }
}
