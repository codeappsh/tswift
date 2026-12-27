extension Parser {
    /// Parses the statements that used `await` as a name again, now as part of a module. Everything
    /// else is kept, along with its errors.
    mutating func parseTopLevelAwaitAgain(_ root: Node, _ pos: Int) -> Node {
        let old = root.asSourceFile.statements
        let oldErrors = scanner.diagnostics.items
        scanner.diagnostics.items = []
        var statements: [Node] = []
        var next = 0
        var span = 0
        while span < possibleAwaitSpans.count {
            let start = possibleAwaitSpans[span]
            keep(old, next, start, oldErrors, &statements)
            next = possibleAwaitSpans[span + 1]
            parseAgain(old, from: start, &next, &span, &statements)
            span += 2
        }
        keep(old, next, old.count, oldErrors, &statements)
        let list = factory.makeList(statements, pos: old.pos, end: old.end)
        return finish(factory.makeSourceFile(statements: list, endOfFileToken: root.asSourceFile.endOfFileToken), pos, root.end)
    }

    /// Keeps statements `first..<last` as they are.
    private mutating func keep(_ old: NodeList, _ first: Int, _ last: Int, _ errors: [Diagnostic], _ statements: inout [Node]) {
        guard first < old.count else { return }
        for index in first..<max(first, last) { statements.append(old[index]) }
        guard let start = errors.firstIndex(where: { $0.range.pos >= old[first].pos }) else { return }
        let end = last < old.count ? errors[start...].firstIndex { $0.range.pos >= old[last].pos } : nil
        scanner.diagnostics.items += errors[start..<(end ?? errors.count)]
    }

    private mutating func parseAgain(_ old: NodeList, from start: Int, _ next: inout Int, _ span: inout Int,
                                     _ statements: inout [Node]) {
        var saved = mark()
        contextFlags |= .awaitContext
        scanner.resetPosition(old[start].pos)
        nextToken()
        // Imports in here will be found again.
        let imports = dynamicImports.count
        while token != .endOfFile {
            let position = nodePos
            let statement = parseStatement()
            statements.append(statement)
            if position == nodePos { nextToken() }
            guard next < old.count else { continue }
            let end = old[next - 1].end
            if statement.end == end { break }
            if statement.end > end {
                // This took some of the next statement too, so go on with the span after it.
                span += 2
                next = span < possibleAwaitSpans.count ? possibleAwaitSpans[span + 1] : old.count
            }
        }
        let reached = token == .endOfFile ? source.count : nodePos
        let found = dynamicImports[imports...]
        dynamicImports = dynamicImports[..<imports].filter { $0.node.pos < old[start].pos || $0.node.pos >= reached } + found
        saved.keepResults(of: self)
        rewind(saved)
    }
}
