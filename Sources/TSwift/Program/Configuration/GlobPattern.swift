/// A path with wildcards from `include` or `exclude`: `*` and `?` within a name, `**` for any folders.
struct GlobPattern {
    private enum Part {
        case name(Substring)
        case wildcard([UInt8])
        case anyFolders
    }

    enum Use { case files, folders, exclude }

    private let parts: [Part]
    private let use: Use

    private static let star = UInt8(ascii: "*"), question = UInt8(ascii: "?"), dot = UInt8(ascii: ".")

    /// Nothing if it can only match folders but has to match files.
    init?(_ text: String, in directory: String, for use: Use) {
        self.use = use
        var names = Path.join(directory, text).split(separator: "/")
        if use != .exclude, names.last == "**" { return nil }
        // A name without an extension stands for all that is in the folder.
        if !(names.last ?? "").utf8.contains(where: { $0 == Self.star || $0 == Self.question || $0 == Self.dot }) { names += ["**", "*"] }
        parts = names.map { name in
            if name == "**" { return .anyFolders }
            return name.utf8.contains { $0 == Self.star || $0 == Self.question } ? .wildcard(Array(name.utf8)) : .name(name)
        }
    }

    /// The folder to start looking in: all before the first wildcard.
    static func base(of text: String, in directory: String) -> String {
        let path = Path.join(directory, text)
        guard let wildcard = path.firstIndex(where: { $0 == "*" || $0 == "?" }) else {
            return Path.hasExtension(path) ? Path.directory(of: path) : path
        }
        return Path.directory(of: String(path[..<wildcard]))
    }

    /// With `isStart`, whether something in the folder could match.
    func matches(_ path: String, isStart: Bool = false) -> Bool {
        matches(path.split(separator: "/")[...], parts[...], isStart)
    }

    private func matches(_ names: ArraySlice<Substring>, _ parts: ArraySlice<Part>, _ isStart: Bool) -> Bool {
        guard let name = names.first else {
            return isStart || parts.allSatisfy { if case .anyFolders = $0 { true } else { false } }
        }
        // What is inside an excluded folder is excluded too.
        guard let part = parts.first else { return use == .exclude && !isStart }
        switch part {
        case .anyFolders:
            if matches(names, parts.dropFirst(), isStart) { return true }
            return (use == .exclude || !Self.isUnwanted(name)) && matches(names.dropFirst(), parts, isStart)
        case .name(let text): return text == name && matches(names.dropFirst(), parts.dropFirst(), isStart)
        case .wildcard(let pattern): return matches(name, pattern) && matches(names.dropFirst(), parts.dropFirst(), isStart)
        }
    }

    /// Wildcards do not go into hidden folders and packages.
    private static func isUnwanted(_ name: Substring) -> Bool { name.hasPrefix(".") || isPackageFolder(name) }

    private static func isPackageFolder(_ name: Substring) -> Bool {
        ["node_modules", "jspm_packages", "bower_components"].contains(name.lowercased())
    }

    private func matches(_ name: Substring, _ pattern: [UInt8]) -> Bool {
        if use != .exclude {
            if Self.isPackageFolder(name) || name.hasPrefix("."), pattern[0] == Self.star || pattern[0] == Self.question { return false }
            if Self.isPackageFolder(name) { return false }
        }
        guard Self.matches(Array(name.unicodeScalars), String(decoding: pattern, as: UTF8.self).unicodeScalars.map(\.self)) else { return false }
        return use != .files || !name.hasSuffix(".min.js") || String(decoding: pattern, as: UTF8.self).contains(".min.")
    }

    /// Goes back to the last star when what follows it does not fit.
    private static func matches(_ name: [Unicode.Scalar], _ pattern: [Unicode.Scalar]) -> Bool {
        var (position, index) = (0, 0)
        var lastStar: (index: Int, position: Int)?
        while position < name.count {
            if index < pattern.count, pattern[index] == "*" {
                lastStar = (index, position)
                index += 1
            } else if index < pattern.count, pattern[index] == "?" || pattern[index] == name[position] {
                (position, index) = (position + 1, index + 1)
            } else if let star = lastStar {
                lastStar = (star.index, star.position + 1)
                (position, index) = (star.position + 1, star.index + 1)
            } else {
                return false
            }
        }
        return pattern[index...].allSatisfy { $0 == "*" }
    }
}
