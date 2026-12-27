import Darwin

/// One of Microsoft's test cases: a file with options in its comments, which may hold several files.
struct TestCase {
    struct Unit {
        let name: String
        let text: String
    }

    let name: String
    private(set) var settings: [String: String] = [:]
    private(set) var units: [Unit] = []
    private(set) var links: [String: String] = [:]
    private var config: Unit?

    static let defaultDirectory = "/.src"
    private static let requireCall = "require("

    init(_ path: String, _ text: String) {
        name = Path.fileName(of: path)
        var current: String?
        var lines: [Substring] = []
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            guard let (option, value) = Self.option(in: line) else {
                if !lines.isEmpty || !line.isEmpty { lines.append(line) }
                continue
            }
            switch option {
            case "filename":
                if let current { add(current, lines) }
                (current, lines) = (value, [])
            case "link":
                let ends = value.components(around: "->")
                if let ends { links[ends.1] = ends.0 }
            case "symlink" where current != nil:
                for link in value.split(separator: ",") { links[link.trimmed] = current }
            default: settings[option] = value.hasSuffix(";") ? String(value.dropLast()) : value
            }
        }
        add(current ?? name, lines)
    }

    private mutating func add(_ name: String, _ lines: [Substring]) {
        let unit = Unit(name: name, text: lines.joined(separator: "\n"))
        let base = Path.fileName(of: name).lowercased()
        if config == nil, base == "tsconfig.json" || base == "jsconfig.json" { config = unit } else { units.append(unit) }
    }

    /// Reads `// @name: value`.
    private static func option(in line: Substring) -> (String, String)? {
        guard line.hasPrefix("//") else { return nil }
        let rest = line.dropFirst(2).drop(while: \.isWhitespace)
        guard rest.first == "@", let colon = rest.firstIndex(of: ":") else { return nil }
        let name = rest[rest.index(after: rest.startIndex)..<colon].trimmed
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        return (name.lowercased(), rest[rest.index(after: colon)...].trimmed)
    }

    var hasConfig: Bool { config != nil }

    var directory: String { settings["currentdirectory"].map { Path.join(Self.defaultDirectory, $0) } ?? Self.defaultDirectory }

    /// Only the last file is given to the compiler if it is one that brings in the others itself.
    var rootUnits: ArraySlice<Unit> {
        guard let last = units.last else { return [] }
        let isReferring = last.text.contains(Self.requireCall) || last.text.contains(/reference\spath/)
        return settings["noimplicitreferences"]?.isEmpty == false || isReferring ? units.suffix(1) : units[...]
    }
}

extension StringProtocol {
    fileprivate var trimmed: String {
        String(drop(while: \.isWhitespace).reversed().drop(while: \.isWhitespace).reversed())
    }

    fileprivate func components(around separator: String) -> (String, String)? {
        guard let range = String(self).firstRange(of: separator) else { return nil }
        return (String(self)[..<range.lowerBound].trimmed, String(self)[range.upperBound...].trimmed)
    }
}

// MARK: Variants

extension TestCase {
    struct Variant {
        /// Such as `target=es2015`. Empty if the case is only run once.
        let name: String
        let settings: [String: String]
    }

    /// A case runs once for every combination of the values that its options list.
    var variants: [Variant] {
        var fixed = settings
        var varying: [(name: String, values: [String])] = []
        for (name, value) in settings.sorted(by: { $0.key < $1.key }) where Self.canVary(name) {
            let values = Self.values(value, of: name)
            if values.count > 1 {
                varying.append((name, values))
                fixed[name] = nil
            } else {
                fixed[name] = values.first
            }
        }
        var combinations: [[(String, String)]] = [[]]
        for (name, values) in varying { combinations = combinations.flatMap { start in values.map { start + [(name, $0)] } } }
        return combinations.map { combination in
            Variant(name: combination.map { "\($0)=\($1.lowercased())" }.joined(separator: ","),
                    settings: fixed.merging(combination) { _, new in new })
        }
    }

    private static let otherFlags: Set<String> = [
        "declarationmap", "sourcemap", "inlinesourcemap", "inlinesources", "removecomments", "stripinternal", "emitbom",
        "noemithelpers", "incremental", "pretty", "traceresolution", "checkorder", "runexternalcode", "emitdeclarationonly",
    ]

    private static func canVary(_ name: String) -> Bool {
        switch CompilerOptions.option(name) {
        case .flag, .choice: true
        case nil: otherFlags.contains(name)
        default: false
        }
    }

    /// Reads `a, b`, `*` for all and `-a` for all but one. Values that mean the same count once.
    private static func values(_ text: String, of name: String) -> [String] {
        let items = text.split(separator: ",").map(\.trimmed).filter { !$0.isEmpty }
        let excluded = Set(items.filter { $0.hasPrefix("-") || $0.hasPrefix("!") }.map { meaning(String($0.dropFirst()), of: name) })
        var included = items.filter { !$0.hasPrefix("-") && !$0.hasPrefix("!") && $0 != "*" }
        if items.contains("*") { included += allValues(of: name) }
        var seen = excluded
        return included.filter { seen.insert(meaning($0, of: name)).inserted }
    }

    private static func allValues(of name: String) -> [String] {
        if case .choice(let choices) = CompilerOptions.option(name) { return choices.map(\.name) }
        return ["true", "false"]
    }

    /// The same for all ways to write a value.
    private static func meaning(_ value: String, of name: String) -> String {
        let options = CompilerOptions()
        guard options.set(name, to: value) else { return value.lowercased() }
        switch name {
        case "module": return "\(options.module.raw)"
        case "target": return options.target.name
        case "moduleresolution": return "\(options.moduleResolution.raw)"
        default: return value.lowercased()
        }
    }
}
