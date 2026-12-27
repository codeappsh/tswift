import Foundation

/// Reads `var Name = &Message{code: 1002, category: CategoryError, key: "...", text: "..."}` lines.
func emitDiagnostics(goSource path: String) throws -> Output {
    let source = try String(contentsOfFile: path, encoding: .utf8)
    var out = Output()
    out.line("extension Message {")
    for line in source.split(separator: "\n") where line.hasPrefix("var ") && line.contains("&Message{") {
        out.line(messageDeclaration(String(line)), indent: 1)
    }
    out.line("}")
    return out
}

private func messageDeclaration(_ line: String) -> String {
    let name = line.dropFirst(4).prefix { $0 != " " }
    let code = between(line, "code: ", ",")
    let category = lowerCamel(String(between(line, "category: Category", ",")))
    let textStart = line.range(of: "text: ")!.upperBound
    let literal = line[textStart...]
    let end = closingQuote(literal)
    let text = literal[...end]
    let options = literal[literal.index(after: end)...]
    var arguments = "code: \(code), category: .\(category), text: \(text)"
    if options.contains("elidedInCompatibilityPyramid: true") { arguments += ", isElided: true" }
    if options.contains("reportsUnnecessary: true") { arguments += ", reportsUnnecessary: true" }
    if options.contains("reportsDeprecated: true") { arguments += ", reportsDeprecated: true" }
    return "@inline(__always) static var \(messageName(String(name))): Message { Message(\(arguments)) }"
}

private func messageName(_ name: String) -> String { name.prefix(1).lowercased() + name.dropFirst() }

private func between(_ text: String, _ start: String, _ end: String) -> Substring {
    let from = text.range(of: start)!.upperBound
    let to = text.range(of: end, range: from..<text.endIndex)!.lowerBound
    return text[from..<to]
}

private func closingQuote(_ literal: Substring) -> Substring.Index {
    var index = literal.index(after: literal.startIndex)
    while literal[index] != "\"" {
        if literal[index] == "\\" { index = literal.index(after: index) }
        index = literal.index(after: index)
    }
    return index
}
