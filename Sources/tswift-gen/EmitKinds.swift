func emitKinds(_ schema: Schema) -> Output {
    var out = Output()
    out.line("/// Every token and node kind, in Microsoft's order.")
    out.line("@frozen public enum Kind: Sendable {")
    for kind in schema.kinds { out.line("case \(lowerCamel(kind))", indent: 1) }
    out.line("}")
    out.line()
    out.line("extension Kind {")
    for marker in schema.markers {
        out.line("@inline(__always) static var \(lowerCamel(marker.name)): Kind { .\(lowerCamel(marker.value)) }", indent: 1)
    }
    out.line()
    out.line("static let count = \(schema.kinds.count)", indent: 1)
    out.line("}")
    return out
}
