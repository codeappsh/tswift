extension Parser {
    /// Parses a dotted name on its own, such as the value of the `jsxFactory` option. Nothing if there is more or less.
    static func parseEntityName(_ text: String, cache: TextCache) -> Node {
        var parser = Parser(source: SourceText(text), options: ParseOptions(fileName: "name.js"), scriptKind: .js, cache: cache)
        parser.nextToken()
        let name = parser.parseEntityName(allowReservedWords: true)
        return parser.token == .endOfFile && !parser.scanner.diagnostics.hasError ? name : .none
    }
}
