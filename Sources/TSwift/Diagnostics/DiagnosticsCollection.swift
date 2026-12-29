/// Problems by file, each only once.
final class DiagnosticsCollection {
    private struct Place: Hashable {
        let file: SourceFileNode
        let range: TextRange
        let code: Int32
    }

    private var byPlace: [Place: [Diagnostic]] = [:]
    private var byFile: [SourceFileNode: [Diagnostic]] = [:]

    /// How often something was added, even if it was here already.
    private(set) var addedCount = 0

    /// Returns the problem already here if it is the same.
    @discardableResult
    func add(_ diagnostic: Diagnostic) -> Diagnostic {
        addedCount += 1
        let place = Place(file: diagnostic.file, range: diagnostic.range, code: diagnostic.code)
        if let same = byPlace[place]?.first(where: { $0.isSame(as: diagnostic) }) { return same }
        byPlace[place, default: []].append(diagnostic)
        byFile[diagnostic.file, default: []].append(diagnostic)
        return diagnostic
    }

    /// Problems that are not about a file.
    var globalDiagnostics: [Diagnostic] { diagnostics(in: .none) }

    func diagnostics(in file: SourceFileNode) -> [Diagnostic] {
        // Swift's sort keeps the order of equals.
        (byFile[file] ?? []).sorted { $0.compare($1) < 0 }
    }
}

extension Diagnostic {
    func isSame(as other: Diagnostic) -> Bool {
        self === other || compare(other) == 0
    }

    /// By place, code, arguments, then by what explains and relates to them.
    func compare(_ other: Diagnostic) -> Int {
        if range.pos != other.range.pos { return range.pos - other.range.pos }
        if range.end != other.range.end { return range.end - other.range.end }
        if code != other.code { return Int(code) - Int(other.code) }
        if arguments != other.arguments { return arguments.lexicographicallyPrecedes(other.arguments) ? -1 : 1 }
        if chain.count != other.chain.count { return other.chain.count - chain.count }
        for (a, b) in zip(chain, other.chain) where a.compare(b) != 0 { return a.compare(b) }
        if related.count != other.related.count { return other.related.count - related.count }
        for (a, b) in zip(related, other.related) where a.compare(b) != 0 { return a.compare(b) }
        return 0
    }
}
