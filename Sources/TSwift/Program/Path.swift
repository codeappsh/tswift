import Darwin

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
        var path = path
        return path.withUTF8 { source in
            String(unsafeUninitializedCapacity: source.count + 1) { normalize(source, into: $0) }
        }
    }

    /// Copies one part after the other, and goes back over the last one for `..`. Returns how long the result is.
    private static func normalize(_ source: UnsafeBufferPointer<UInt8>, into target: UnsafeMutableBufferPointer<UInt8>) -> Int {
        let (slash, dot) = (UInt8(ascii: "/"), UInt8(ascii: "."))
        func isSlash(_ byte: UInt8) -> Bool { byte == slash || byte == UInt8(ascii: "\\") }
        var (count, start) = (0, 0)
        while start < source.count {
            var end = start
            while end < source.count, !isSlash(source[end]) { end += 1 }
            let length = end - start
            if length == 2, source[start] == dot, source[start + 1] == dot {
                while count > 0 {
                    count -= 1
                    if target[count] == slash { break }
                }
            } else if length > 0, length != 1 || source[start] != dot {
                target[count] = slash
                for index in 0..<length { target[count + 1 + index] = source[start + index] }
                count += length + 1
            }
            start = end + 1
        }
        if count > 0 { return count }
        target[0] = slash
        return 1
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

    static func isInPackages(_ path: String) -> Bool { startOfPackage(path) != nil }

    /// Where the name of the innermost package in a path starts, if it is in `node_modules`.
    static func startOfPackage(_ path: String) -> String.Index? {
        let folder: StaticString = "/node_modules/"
        let length = folder.utf8CodeUnitCount
        let bytes = path.utf8
        // Every slash but the last few characters could be the one after the name.
        let offset = bytes.withContiguousStorageIfAvailable { bytes -> Int? in
            guard bytes.count >= length, let start = bytes.baseAddress else { return nil }
            var end = bytes.count
            while end >= length {
                if start[end - 1] == UInt8(ascii: "/"), memcmp(start + end - length, folder.utf8Start, length) == 0 { return end }
                end -= 1
            }
            return nil
        }
        guard let offset else { return startOfPackage(String(decoding: Array(bytes), as: UTF8.self)) }
        return offset.map { bytes.index(bytes.startIndex, offsetBy: $0) }
    }

    static func hasExtension(_ path: String) -> Bool { fileName(of: path).utf8.contains(UInt8(ascii: ".")) }
}

/// Paths as they are written in imports.
extension Path {
    static func isRelative(_ path: String) -> Bool { path == "." || path == ".." || path.hasPrefix("./") || path.hasPrefix("../") }

    static func contains(_ folder: String, _ path: String) -> Bool { path == folder || relative(path, below: folder) != nil }

    /// The way from a folder to a file, such as `../other/file` or `file`.
    static func route(to path: String, from folder: String) -> String {
        let (start, end) = (folder.split(separator: "/"), path.split(separator: "/"))
        let shared = zip(start, end).prefix { $0 == $1 }.count
        return (Array(repeating: "..", count: start.count - shared) + end.dropFirst(shared)).joined(separator: "/")
    }

    /// The same, but it always starts with a dot.
    static func relative(_ path: String, from folder: String) -> String {
        let route = route(to: path, from: folder)
        return isRelative(route) ? route : "./" + route
    }

    /// Adds to the name of a package or of a folder in one.
    static func joined(_ name: String, _ path: String) -> String { String(normalize("/\(name)/\(path)").dropFirst()) }

    static func withoutKnownExtension(_ path: String) -> String { String(path.dropLast(Text(path).knownExtension.count)) }

    static func partCount(_ path: String) -> Int { path.utf8.count { $0 == UInt8(ascii: "/") } }

    /// Files that tools keep for themselves.
    static func isInternal(_ path: String) -> Bool {
        path.contains("/node_modules/.") || path.contains("/.git") || path.contains(".#")
    }
}
