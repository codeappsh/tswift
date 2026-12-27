/// Prints everything the binder made for a file, to compare with another binder.
///
/// Symbols and flow nodes are numbered as they come up, and described once.
struct BindingDump {
    private var lines: [String] = []
    private var symbols: [Symbol: Int] = [:]
    private var flows: [FlowNode: Int] = [:]
    private var newSymbols: [Symbol] = []
    private var newFlows: [FlowNode] = []

    static func text(of file: SourceFile) -> String {
        var dump = BindingDump()
        dump.visit(file.node)
        return dump.lines.joined(separator: "\n") + "\n"
    }

    private mutating func visit(_ node: Node) {
        let symbol = node.symbol, flow = node.flowNode, end = node.endFlowNode, returns = node.returnFlowNode
        let fallthroughFlow = node.fallthroughFlowNode
        var parts: [String] = []
        if symbol.exists { parts.append("symbol=" + id(symbol)) }
        if node.localSymbol.exists { parts.append("local=" + id(node.localSymbol)) }
        if node.locals.exists, node.locals.count > 0 { parts.append("locals=" + id(node.locals)) }
        for (name, value) in [("flow", flow), ("end", end), ("return", returns), ("fallthrough", fallthroughFlow)] where value.exists && !value.isUnreachable {
            parts.append("\(name)=" + id(value))
        }
        if !parts.isEmpty { lines.append("\(place(node)) " + parts.joined(separator: " ")) }
        describeNew()
        node.forEachChild { visit($0); return false }
    }

    private func place(_ node: Node) -> String { node.isNone ? "-" : "\(node.pos):\(node.end)" }

    private mutating func id(_ symbol: Symbol) -> String {
        if symbol.isNone { return "-" }
        if let known = symbols[symbol] { return "S\(known)" }
        symbols[symbol] = symbols.count
        newSymbols.append(symbol)
        return "S\(symbols.count - 1)"
    }

    private mutating func id(_ table: SymbolTable) -> String {
        "(" + table.map { "\(Self.name($0.name))=\(id($0.symbol))" }.joined(separator: ",") + ")"
    }

    private mutating func id(_ flow: FlowNode) -> String {
        if flow.isUnreachable { return "unreachable" }
        if flow.flags.has(.start) { return "start(\(place(flow.node)))" }
        if let known = flows[flow] { return "F\(known)" }
        flows[flow] = flows.count
        newFlows.append(flow)
        return "F\(flows.count - 1)"
    }

    private static func name(_ text: Text) -> String {
        text.count > 0 && text[0] == SymbolName.internalPrefix ? "__" + String(decoding: text.bytes.dropFirst(), as: UTF8.self) : text.string
    }

    private mutating func describeNew() {
        while !newSymbols.isEmpty || !newFlows.isEmpty {
            if !newSymbols.isEmpty { describe(newSymbols.removeFirst()) } else { describe(newFlows.removeFirst()) }
        }
    }

    private mutating func describe(_ symbol: Symbol) {
        let own = id(symbol)
        let flags = symbol.flags & ~(SymbolFlags.constEnumOnlyModule | .replaceableByMethod)
        lines.append("\(own) \(Self.name(symbol.name)) \(flags.raw) [\(symbol.declarations.map(place).joined(separator: ","))]"
            + " value=\(place(symbol.valueDeclaration)) parent=\(id(symbol.parent)) export=\(id(symbol.exportSymbol))"
            + " members=\(id(symbol.members)) exports=\(id(symbol.exports))")
    }

    private mutating func describe(_ flow: FlowNode) {
        let own = id(flow), flags = flow.flags
        var line = "\(own) \(flags.raw)"
        if flags.has(.label) {
            line += " " + flow.antecedents.map { id($0) }.joined(separator: ",")
        } else if flags.has(.reduceLabel) {
            line += " \(id(flow.target)) [\(flow.reducedAntecedents.map { id($0) }.joined(separator: ","))] \(id(flow.antecedent))"
        } else {
            let clauses = flags.has(.switchClause) ? "[\(flow.clauses.lowerBound),\(flow.clauses.upperBound)]" : ""
            line += " \(place(flow.node))\(clauses) \(id(flow.antecedent))"
        }
        lines.append(line)
    }
}
