/// A name that may have a `*` in it, which stands for any text.
struct PathPattern {
    let prefix: Substring
    let suffix: Substring
    let hasStar: Bool

    /// Nothing if there are several stars.
    init?(_ text: String) {
        let parts = text.split(separator: "*", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        prefix = parts[0]
        suffix = parts.count == 2 ? parts[1] : ""
        hasStar = parts.count == 2
    }

    /// What the star stands for in `text`, if the pattern fits.
    func match(_ text: String) -> Substring? {
        guard hasStar else { return text == prefix ? "" : nil }
        guard text.utf8.count >= prefix.utf8.count + suffix.utf8.count, text.hasPrefix(prefix), text.hasSuffix(suffix) else { return nil }
        return text.dropFirst(prefix.count).dropLast(suffix.count)
    }
}

/// A table from patterns to other places to look, as in the `paths` option.
struct PathMapping: Sendable {
    let entries: [(pattern: String, targets: [String])]

    var isEmpty: Bool { entries.isEmpty }

    /// The targets for a name, by the pattern with the longest start, and what its star stands for.
    func best(for name: String) -> (targets: [String], star: Substring)? {
        if let exact = entries.last(where: { $0.pattern == name && !$0.pattern.utf8.contains(UInt8(ascii: "*")) }) {
            return (exact.targets, "")
        }
        var best: (targets: [String], star: Substring)?
        var bestLength = -1
        for entry in entries {
            guard let pattern = PathPattern(entry.pattern), pattern.hasStar, pattern.prefix.utf8.count > bestLength,
                  let star = pattern.match(name) else { continue }
            best = (entry.targets, star)
            bestLength = pattern.prefix.utf8.count
        }
        return best
    }
}
