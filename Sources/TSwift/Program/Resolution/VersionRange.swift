/// A range of versions as `package.json` writes it, such as `>=4.7 <6` or `^7.1 || ~8`.
struct VersionRange {
    typealias Version = (major: UInt32, minor: UInt32, patch: UInt32)

    /// The version of TypeScript that this checker behaves like.
    static let typeScript: Version = (7, 1, 2)

    private enum Comparison { case less, lessOrEqual, equal, greaterOrEqual, greater }

    private struct Comparator {
        let comparison: Comparison
        let version: Version
        /// Such versions come before the version they are for.
        let isPrerelease: Bool

        func allows(_ other: Version) -> Bool {
            let isLess = other < version
            let isEqual = other == version && !isPrerelease
            return switch comparison {
            case .less: isLess
            case .lessOrEqual: isLess || isEqual
            case .equal: isEqual
            case .greaterOrEqual: !isLess
            case .greater: !isLess && !isEqual
            }
        }
    }

    /// One of these has to fit, with all it says.
    private let alternatives: [[Comparator]]

    /// Nothing if the text is not a range.
    init?(_ text: String) {
        var alternatives: [[Comparator]] = []
        for part in text.split(separator: "||") {
            let words = part.split(whereSeparator: \.isWhitespace)
            if words.isEmpty { continue }
            if words.count == 3, words[1] == "-" {
                guard let span = Self.span(words[0], words[2]) else { return nil }
                alternatives.append(span)
                continue
            }
            var comparators: [Comparator] = []
            for word in words {
                guard let parsed = Self.comparators(word) else { return nil }
                comparators += parsed
            }
            alternatives.append(comparators)
        }
        self.alternatives = alternatives
    }

    func contains(_ version: Version) -> Bool {
        alternatives.isEmpty || alternatives.contains { $0.allSatisfy { $0.allows(version) } }
    }

    // MARK: Parsing

    /// A version of which the last parts may be missing or `*`.
    private struct Partial {
        var parts: [UInt32] = []
        var isPrerelease = false

        init?(_ text: Substring) {
            let core = text.prefix { $0 != "-" && $0 != "+" }
            isPrerelease = text.dropFirst(core.count).first == "-"
            let words = core.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...3).contains(words.count), core.count == text.count || words.count == 3 else { return nil }
            var isOpen = false
            for word in words {
                if word == "*" || word.lowercased() == "x" {
                    isOpen = true
                } else {
                    guard let number = UInt32(word), word == "0" || word.first != "0" else { return nil }
                    if !isOpen { parts.append(number) }
                }
            }
        }

        var version: Version { (parts.first ?? 0, parts.count > 1 ? parts[1] : 0, parts.count > 2 ? parts[2] : 0) }

        /// The first version after all those that start with the first `count` parts.
        func next(after count: Int) -> Version {
            switch count {
            case 1: (version.major + 1, 0, 0)
            case 2: (version.major, version.minor + 1, 0)
            default: (version.major, version.minor, version.patch + 1)
            }
        }
    }

    private static func span(_ first: Substring, _ last: Substring) -> [Comparator]? {
        guard let first = Partial(first), let last = Partial(last) else { return nil }
        var result: [Comparator] = []
        if !first.parts.isEmpty { result.append(Comparator(comparison: .greaterOrEqual, version: first.version, isPrerelease: first.isPrerelease)) }
        switch last.parts.count {
        case 0: break
        case 3: result.append(Comparator(comparison: .lessOrEqual, version: last.version, isPrerelease: last.isPrerelease))
        default: result.append(Comparator(comparison: .less, version: last.next(after: last.parts.count), isPrerelease: false))
        }
        return result
    }

    private static func comparators(_ word: Substring) -> [Comparator]? {
        let sign = word.prefix { "~^<>=".contains($0) }
        guard ["", "~", "^", "<", ">", "=", "<=", ">="].contains(sign), let partial = Partial(word.dropFirst(sign.count)) else { return nil }
        let count = partial.parts.count
        func comparator(_ comparison: Comparison, _ version: Version? = nil) -> Comparator {
            Comparator(comparison: comparison, version: version ?? partial.version, isPrerelease: version == nil && partial.isPrerelease)
        }
        // Any version will do, or none.
        if count == 0 { return sign == "<" || sign == ">" ? [comparator(.less, (0, 0, 0))] : [] }
        switch sign {
        case "~": return [comparator(.greaterOrEqual), comparator(.less, partial.next(after: min(count, 2)))]
        case "^":
            let fixed = partial.version.major > 0 || count == 1 ? 1 : partial.version.minor > 0 || count == 2 ? 2 : 3
            return [comparator(.greaterOrEqual), comparator(.less, partial.next(after: fixed))]
        case "<": return [comparator(.less)]
        case ">=": return [comparator(.greaterOrEqual)]
        case "<=": return [count == 3 ? comparator(.lessOrEqual) : comparator(.less, partial.next(after: count))]
        case ">": return [count == 3 ? comparator(.greater) : comparator(.greaterOrEqual, partial.next(after: count))]
        default: return count == 3 ? [comparator(.equal)] : [comparator(.greaterOrEqual), comparator(.less, partial.next(after: count))]
        }
    }
}
