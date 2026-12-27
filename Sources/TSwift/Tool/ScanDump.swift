/// Lists every token of a file, to compare with other scanners.
package func dumpTokens(path: String, isJSX: Bool) -> String {
    guard let source = SourceText(path: path) else { return "" }
    let cache = TextCache()
    defer { cache.deallocate() }
    var scanner = Scanner(source: source, variant: isJSX ? .jsx : .standard, cache: cache)
    var lines: [String] = []
    while scanner.scan() != .endOfFile {
        lines.append("\(scanner.tokenFullStart) \(scanner.tokenStart) \(scanner.tokenEnd) \(scanner.hasPrecedingLineBreak) \(value(&scanner))")
    }
    return lines.joined(separator: "\n") + "\n"
}

private func value(_ scanner: inout Scanner) -> String {
    switch scanner.token {
    case .identifier, .stringLiteral, .numericLiteral, .bigIntLiteral, .privateIdentifier,
         .noSubstitutionTemplateLiteral, .templateHead: scanner.tokenValue().string.debugDescription
    default: scanner.tokenText().string.debugDescription
    }
}

/// Seconds to scan the given text `rounds` times, and the number of tokens.
package func timeScan(path: String, rounds: Int) -> (seconds: Double, tokens: Int, bytes: Int) {
    guard let source = SourceText(path: path) else { return (0, 0, 0) }
    let cache = TextCache()
    defer { cache.deallocate() }
    var tokens = 0
    let clock = ContinuousClock()
    let time = clock.measure {
        for _ in 0..<rounds {
            var scanner = Scanner(source: source, variant: .standard, cache: cache)
            while scanner.scan() != .endOfFile { tokens += 1 }
        }
    }
    return (time / .seconds(1), tokens / rounds, source.count)
}
