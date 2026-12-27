/// Paths as strings, with `/` between their parts.
enum Path {
    static func isAbsolute(_ path: String) -> Bool { path.utf8.first == UInt8(ascii: "/") }

    /// Paths to other computers, which start with two slashes or `/??/`.
    static func isOnNetwork(_ path: String) -> Bool {
        let start = path.prefix(4).replacing("\\", with: "/")
        return start.hasPrefix("//") || start == "/??" || start == "/??/"
    }

    /// A path as seen from a directory, without any `.` and `..`.
    static func join(_ directory: String, _ path: String) -> String {
        normalize(isAbsolute(path) ? path : "\(directory)/\(path)")
    }

    static func normalize(_ path: String) -> String {
        if isNormal(path) { return path }
        var parts: [Substring] = []
        for part in path.replacing("\\", with: "/").split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Most paths need no work. Looks for `//`, `/.` and what is not a slash but means one.
    private static func isNormal(_ path: String) -> Bool {
        var previous: UInt8 = 0
        for byte in path.utf8 {
            if previous == UInt8(ascii: "/"), byte == UInt8(ascii: "/") || byte == UInt8(ascii: ".") { return false }
            if byte == UInt8(ascii: "\\") { return false }
            previous = byte
        }
        return previous != UInt8(ascii: "/") || path.utf8.count == 1
    }

    static func directory(of path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return "" }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    static func fileName(of path: String) -> String {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return path }
        return String(path[path.utf8.index(after: slash)...])
    }

    /// The rest of a path that is in a folder, nothing if it is somewhere else.
    static func relative(_ path: String, below folder: String) -> String? {
        let start = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(start) ? String(path.dropFirst(start.count)) : nil
    }

    static func hasExtension(_ path: String) -> Bool { fileName(of: path).utf8.contains(UInt8(ascii: ".")) }
}
