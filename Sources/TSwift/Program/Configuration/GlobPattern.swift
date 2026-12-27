/// A path with wildcards from `include` or `exclude`: `*` and `?` within a name, `**` for any folders.
///
/// A search goes down from folder to folder, so paths are matched one name at a time: `Progress` says which parts
/// of the pattern can come next, and is the same for all that is in a folder.
struct GlobPattern {
    private enum Part {
        case name(String)
        case wildcard([UInt8])
        case anyFolders
    }

    enum Use { case files, folders, exclude }

    /// The places in the pattern that a path can have come to, as bits. The one after the last part is the end.
    struct Progress {
        fileprivate var places: UInt128
        /// Whether a path further down can still match.
        var isPossible: Bool { places != 0 }
    }

    private let parts: [Part]
    private let use: Use
    /// Whether scripts that were made smaller, which nobody wants to check, are asked for by name.
    private let takesMinified: Bool

    private static let star = UInt8(ascii: "*"), question = UInt8(ascii: "?"), dot = UInt8(ascii: ".")

    /// Nothing if it can only match folders but has to match files.
    init?(_ text: String, in directory: String, for use: Use) {
        self.use = use
        var names = Path.join(directory, text).split(separator: "/")
        if use != .exclude, names.last == "**" { return nil }
        // A name without an extension stands for all that is in the folder.
        if !(names.last ?? "").utf8.contains(where: { $0 == Self.star || $0 == Self.question || $0 == Self.dot }) { names += ["**", "*"] }
        // No path on disk is that deep.
        guard names.count < UInt128.bitWidth else { return nil }
        parts = names.map { name in
            if name == "**" { return .anyFolders }
            return name.utf8.contains { $0 == Self.star || $0 == Self.question } ? .wildcard(Array(name.utf8)) : .name(String(name))
        }
        takesMinified = names.last?.contains(".min.") == true
    }

    /// The folder to start looking in: all before the first wildcard.
    static func base(of text: String, in directory: String) -> String {
        let path = Path.join(directory, text)
        guard let wildcard = path.firstIndex(where: { $0 == "*" || $0 == "?" }) else {
            return Path.hasExtension(path) ? Path.directory(of: path) : path
        }
        return Path.directory(of: String(path[..<wildcard]))
    }

    // MARK: Matching

    func matches(_ path: String) -> Bool { matches(progress(at: path)) }

    /// How far a whole path gets.
    func progress(at path: String) -> Progress {
        path.split(separator: "/").reduce(entering(1)) { progress($0, in: String($1)) }
    }

    /// Whether a path that got here is a match.
    func matches(_ progress: Progress) -> Bool { progress.places >> parts.count & 1 != 0 }

    /// How far the path gets with one more name.
    func progress(_ progress: Progress, in name: String) -> Progress {
        var next: UInt128 = 0
        var places = progress.places
        while places != 0 {
            let place = places.trailingZeroBitCount
            places &= places - 1
            guard place < parts.count else {
                // What is inside an excluded folder is excluded too.
                if use == .exclude { next |= 1 << place }
                continue
            }
            switch parts[place] {
            case .anyFolders: if use == .exclude || !Self.isUnwanted(name) { next |= 1 << place }
            case .name(let text): if text == name { next |= 2 << place }
            case .wildcard(let pattern): if matches(name, pattern) { next |= 2 << place }
            }
        }
        return entering(next)
    }

    /// Any number of folders can be none.
    private func entering(_ places: UInt128) -> Progress {
        var places = places
        for (place, part) in parts.enumerated() where places >> place & 1 != 0 {
            if case .anyFolders = part { places |= 2 << place }
        }
        return Progress(places: places)
    }

    // MARK: Names

    /// Wildcards do not go into hidden folders and packages.
    private static func isUnwanted(_ name: String) -> Bool { name.utf8.first == dot || isPackageFolder(name) }

    private static func isPackageFolder(_ name: String) -> Bool {
        // Of these lengths there are few, and most names need no more than that.
        switch name.utf8.count {
        case 12: name.lowercased() == "node_modules"
        case 13: name.lowercased() == "jspm_packages"
        case 16: name.lowercased() == "bower_components"
        default: false
        }
    }

    private func matches(_ name: String, _ pattern: [UInt8]) -> Bool {
        if use != .exclude {
            if name.utf8.first == Self.dot, pattern[0] == Self.star || pattern[0] == Self.question { return false }
            if Self.isPackageFolder(name) { return false }
        }
        var name = name
        guard name.withUTF8({ Self.matches($0, pattern) }) else { return false }
        return use != .files || takesMinified || !name.hasSuffix(".min.js")
    }

    /// Goes back to the last star when what follows it does not fit.
    private static func matches(_ name: UnsafeBufferPointer<UInt8>, _ pattern: [UInt8]) -> Bool {
        var (position, index) = (0, 0)
        var lastStar: (index: Int, position: Int)?
        while position < name.count {
            if index < pattern.count, pattern[index] == star {
                lastStar = (index, position)
                index += 1
            } else if index < pattern.count, pattern[index] == question {
                (position, index) = (afterCharacter(position, name), index + 1)
            } else if index < pattern.count, pattern[index] == name[position] {
                (position, index) = (position + 1, index + 1)
            } else if let star = lastStar {
                let next = afterCharacter(star.position, name)
                lastStar = (star.index, next)
                (position, index) = (next, star.index + 1)
            } else {
                return false
            }
        }
        return pattern[index...].allSatisfy { $0 == star }
    }

    private static func afterCharacter(_ position: Int, _ name: UnsafeBufferPointer<UInt8>) -> Int {
        var next = position + 1
        while next < name.count, name[next] & 0xC0 == 0x80 { next += 1 }
        return next
    }
}
