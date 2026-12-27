import Darwin

/// What the command-line tool can do with the parser. For tests and timing.
package enum ParseTools {
    /// Parses one file and hands it to `body`.
    static func withFile<T>(_ path: String, _ body: (SourceFile) -> T) -> T? {
        guard let source = SourceText(path: path) else { return nil }
        let cache = TextCache()
        defer { cache.deallocate() }
        return body(SourceFile.parse(source, options: ParseOptions(fileName: path), scriptKind: ParseOptions.scriptKind(of: path), cache: cache))
    }

    /// One line per node: depth, kind, start, end, and the text of names and literals.
    package static func dumpTree(_ path: String) -> String {
        withFile(path) { file in
            var lines: [String] = []
            func visit(_ node: Node, _ depth: Int) {
                let text = node.kind == .identifier || node.isStringOrNumericLiteralLike ? " " + node.text.string.debugDescription : ""
                lines.append("\(depth) \(node.kind) \(node.pos) \(node.end)\(text)")
                node.forEachChild { visit($0, depth + 1); return false }
            }
            visit(file.node, 0)
            return lines.joined(separator: "\n") + "\n"
        } ?? "cannot read \(path)\n"
    }

    /// Syntax errors of all files, in the format of `tsc --pretty false`.
    package static func dumpErrors(_ paths: [String]) -> String {
        ParallelParser.parse(paths).compactMap { $0 }.map { file in
            (file.diagnostics + file.jsDiagnostics).map { diagnostic in
                let (line, column) = file.lineMap.position(diagnostic.range.pos, in: file.source)
                return "\(file.options.fileName)(\(line + 1),\(column + 1)): error TS\(diagnostic.message.code): \(diagnostic.text)\n"
            }.joined()
        }.joined()
    }
}

extension ParseTools {
    /// Parses all files, reading included, and prints how long it took.
    package static func time(_ paths: [String], threads: Int, rounds: Int) {
        if let limit = getenv("READERS") { ParallelParser.readerLimit = Int(atoi(limit)) }
        let threads = threads > 0 ? threads : ParallelParser.defaultThreadCount
        var times: [Double] = []
        var summary = ""
        for _ in 0..<rounds {
            let start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let files = ParallelParser.parse(paths, threads: threads)
            times.append(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - start) / 1e6)
            let parsed = files.compactMap { $0 }
            summary = "\(parsed.count) files, \(parsed.reduce(0) { $0 + $1.source.count }) bytes, \(parsed.reduce(0) { $0 + $1.nodeCount }) nodes, \(parsed.reduce(0) { $0 + $1.diagnostics.count }) errors"
        }
        times.sort()
        print("\(summary), \(threads) threads: best \(times[0]) ms, median \(times[times.count / 2]) ms")
    }
}
