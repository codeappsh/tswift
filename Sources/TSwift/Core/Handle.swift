/// Anything that fits in one 32-bit slot of the heap.
protocol SlotValue {
    init(slot: UInt32)
    var slot: UInt32 { get }
}

/// A 32-bit reference to a record in the heap. Zero refers to nothing, and reading from it gives zeros.
protocol Handle: Hashable, Sendable, SlotValue {
    var raw: UInt32 { get set }
    init(raw: UInt32)
}

extension Handle {
    @inline(__always) static var none: Self { Self(raw: 0) }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }
    @inline(__always) init(slot: UInt32) { self.init(raw: slot) }
    @inline(__always) var slot: UInt32 { raw }
    /// This one, or the other if this is nothing.
    @inline(__always) func or(_ other: @autoclosure () -> Self) -> Self { raw != 0 ? self : other() }
}

extension Node: Handle {}
extension Symbol: Handle {}
extension SymbolTable: Handle {}
extension Text: Handle {}

extension FlagSet {
    @inline(__always) init(slot: UInt32) { self.init(raw: Raw(truncatingIfNeeded: slot)) }
    @inline(__always) var slot: UInt32 { UInt32(truncatingIfNeeded: raw) }
}

extension UInt32: SlotValue {
    @inline(__always) init(slot: UInt32) { self = slot }
    @inline(__always) var slot: UInt32 { self }
}

extension Int: SlotValue {
    @inline(__always) init(slot: UInt32) { self = Int(Int32(bitPattern: slot)) }
    @inline(__always) var slot: UInt32 { UInt32(truncatingIfNeeded: self) }
}

extension Bool: SlotValue {
    @inline(__always) init(slot: UInt32) { self = slot != 0 }
    @inline(__always) var slot: UInt32 { self ? 1 : 0 }
}


/// A node seen as one particular kind of node. It is no more than the node's own handle.
protocol NodeView: Handle {
    var node: Node { get set }
    init(_ node: Node)
}

extension NodeView {
    @inline(__always) init(raw: UInt32) { self.init(Node(raw: raw)) }
    @inline(__always) var raw: UInt32 {
        get { node.raw }
        set { node = Node(raw: newValue) }
    }
}
extension FlowNode: Handle {}
extension FlowList: Handle {}
extension NodeList: Handle {}
