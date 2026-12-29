/// Something that is wrong in a file, or that could be better.
public struct Problem: Sendable, Equatable {
    public enum Severity: Sendable { case error, warning }

    public let severity: Severity
    /// Empty where something is missing.
    public var range: Range<Int>
    /// What TypeScript says about it. More lines explain the first one, each further to the right than what it explains.
    public let message: String
    /// TypeScript's number for this kind of problem.
    public let code: Int
}

extension Problem {
    init(_ diagnostic: Diagnostic, _ severity: Severity) {
        self.init(severity: severity, range: diagnostic.range.pos..<max(diagnostic.range.pos, diagnostic.range.end),
                  message: Self.lines(diagnostic, depth: 0).joined(separator: "\n"), code: Int(diagnostic.code))
    }

    private static func lines(_ diagnostic: Diagnostic, depth: Int) -> [String] {
        [String(repeating: "  ", count: depth) + diagnostic.text] + diagnostic.chain.flatMap { lines($0, depth: depth + 1) }
    }
}
