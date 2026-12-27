/// A type, symbol, signature or node, where any of them will do. All live at different addresses.
struct Entity: Hashable, Sendable {
    var raw: UInt32 = 0

    init() {}
    @inline(__always) init(_ handle: some Handle) { raw = handle.raw }

    @inline(__always) var type: Type { Type(raw: raw) }
    @inline(__always) var symbol: Symbol { Symbol(raw: raw) }
    @inline(__always) var signature: Signature { Signature(raw: raw) }
    @inline(__always) var node: Node { Node(raw: raw) }
}
