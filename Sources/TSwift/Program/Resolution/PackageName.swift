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

    /// The folder of the package that a file belongs to, if it is in `node_modules`.
    static func directory(of path: String) -> String? {
        let folder = "/node_modules/"
        guard let start = path.lastRange(of: folder)?.upperBound else { return nil }
        let isScoped = path[start...].hasPrefix("@")
        guard var end = path[start...].firstIndex(of: "/") else { return String(path[..<path.index(before: start)]) }
        if isScoped, let next = path[path.index(after: end)...].firstIndex(of: "/") { end = next }
        return String(path[..<end])
    }
}

/// Which package a file is from. Two copies of the same one are interchangeable.
struct PackageID: Hashable, Sendable {
    var name = ""
    var version = ""
    /// The path within the package.
    var file = ""
    /// The versions of the packages it is used with.
    var peers = ""
}

extension StringProtocol {
    func lastRange(of other: String) -> Range<Index>? { ranges(of: other).last }
}
