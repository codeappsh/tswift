/// Paths, with `/` between their parts.
extension Text {
    var isRelativePath: Bool {
        if self == "." || self == ".." { return true }
        func isSeparator(_ index: Int) -> Bool { index < count && (self[index] == UInt8(ascii: "/") || self[index] == UInt8(ascii: "\\")) }
        let dot = UInt8(ascii: ".")
        guard count >= 2, self[0] == dot else { return false }
        return isSeparator(1) || self[1] == dot && isSeparator(2)
    }

    /// Whether this path starts at the root of a disk.
    var isRootedPath: Bool {
        guard count > 0 else { return false }
        if self[0] == UInt8(ascii: "/") || self[0] == UInt8(ascii: "\\") { return true }
        let isLetter = (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self[0] | 0x20)
        return isLetter && count >= 2 && self[1] == UInt8(ascii: ":") && (count == 2 || self[2] == UInt8(ascii: "/") || self[2] == UInt8(ascii: "\\"))
    }

    /// The part after the last separator.
    var lastPathPart: Text {
        let start = (bytes.lastIndex { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "\\") } ?? -1) + 1
        return dropFirst(start)
    }

    /// The part before the last separator.
    var directory: Text {
        guard let end = bytes.lastIndex(of: UInt8(ascii: "/")) else { return .none }
        return prefix(max(end, 1))
    }

    /// This directory followed by a relative path, without any `.` and `..`.
    func resolvingPath(_ path: Text) -> Text {
        if path.isRootedPath { return path }
        var parts: [Substring] = []
        for part in "\(string)/\(path.string)".split(separator: "/") where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        return Text("/" + parts.joined(separator: "/"))
    }
}

/// Whether a module name says where the module is, rather than what it is called.
func isExternalModuleNameRelative(_ name: Text) -> Bool { name.isRelativePath || name.isRootedPath }

extension Text {
    /// This path as seen from a directory, starting with `./` or `../`.
    func relative(toDirectory directory: Text) -> Text {
        let from = directory.string.split(separator: "/")
        let to = string.split(separator: "/")
        let shared = zip(from, to).prefix { $0 == $1 }.count
        let ups = Array(repeating: "..", count: from.count - shared)
        let path = (ups + to.dropFirst(shared).map(String.init)).joined(separator: "/")
        return Text(ups.isEmpty ? "./" + path : path)
    }
}
