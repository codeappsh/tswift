/// A syntax node: a handle to a header followed by the 32-bit fields its kind defines.
///
/// Header: kind (16 bits), packed small values (16 bits), flags, start, end, parent.
struct Node: Hashable, Sendable {
    var raw: UInt32

    static let none = Node(raw: 0)

    @inline(__always) init(raw: UInt32) { self.raw = raw }
    @inline(__always) var exists: Bool { raw != 0 }
    @inline(__always) var isNone: Bool { raw == 0 }
    @inline(__always) private var header: UnsafeMutableRawPointer { Heap.pointer(raw) }

    @inline(__always) var kind: Kind {
        get { header.load(as: Kind.self) }
        nonmutating set { header.storeBytes(of: newValue, as: Kind.self) }
    }

    @inline(__always) var flags: NodeFlags {
        get { NodeFlags(raw: header.load(fromByteOffset: 4, as: UInt32.self)) }
        nonmutating set { header.storeBytes(of: newValue.raw, toByteOffset: 4, as: UInt32.self) }
    }

    @inline(__always) var pos: Int {
        get { Int(header.load(fromByteOffset: 8, as: Int32.self)) }
        nonmutating set { header.storeBytes(of: Int32(truncatingIfNeeded: newValue), toByteOffset: 8, as: Int32.self) }
    }

    @inline(__always) var end: Int {
        get { Int(header.load(fromByteOffset: 12, as: Int32.self)) }
        nonmutating set { header.storeBytes(of: Int32(truncatingIfNeeded: newValue), toByteOffset: 12, as: Int32.self) }
    }

    @inline(__always) var range: TextRange {
        get { TextRange(pos, end) }
        nonmutating set { pos = newValue.pos; end = newValue.end }
    }

    @inline(__always) var parent: Node {
        get { Node(raw: slot(4)) }
        nonmutating set { setSlot(4, newValue.raw) }
    }

    // MARK: Raw field access, used by the generated accessors

    @inline(__always) func slot(_ index: Int) -> UInt32 { Heap.load(raw, index) }
    @inline(__always) func setSlot(_ index: Int, _ value: UInt32) { Heap.store(raw, index, value) }

    /// A looked-up field; slot 0 means this kind does not have it.
    @inline(__always) func field(_ index: Int) -> UInt32 { index == 0 ? 0 : slot(index) }

    @inline(__always) func setField(_ index: Int, _ value: UInt32) {
        precondition(index != 0, "This node kind has no such field")
        setSlot(index, value)
    }

    @inline(__always) func setChild(_ index: Int, _ child: Node) {
        setSlot(index, child.raw)
        if child.exists { child.parent = self }
    }

    @inline(__always) func setChildren(_ index: Int, _ list: NodeList) {
        setSlot(index, list.raw)
        for child in list { child.parent = self }
    }

    // MARK: Small values packed in the header

    @inline(__always) var packed: UInt16 {
        get { header.load(fromByteOffset: 2, as: UInt16.self) }
        nonmutating set { header.storeBytes(of: newValue, toByteOffset: 2, as: UInt16.self) }
    }

    @inline(__always) var packedKind: Kind {
        get { Kind(raw: packed & 0x1FF) }
        nonmutating set { packed = packed & ~0x1FF | newValue.raw }
    }

    @inline(__always) func packedBit(_ bit: UInt16) -> Bool { packed & (1 << bit) != 0 }

    @inline(__always) func setPackedBit(_ bit: UInt16, _ value: Bool) {
        packed = value ? packed | 1 << bit : packed & ~(1 << bit)
    }

    // MARK: Children

    /// Visits children in source order until `visit` returns true.
    @inline(__always) @discardableResult
    func forEachChild(_ visit: (Node) -> Bool) -> Bool {
        let shape = kind.shape
        if kind == .jsDocParameterTag || kind == .jsDocPropertyTag { return forEachParameterTagChild(visit) }
        for index in 0..<shape.childCount {
            let value = slot(NodeShape.headerSlots + index)
            if value == 0 { continue }
            if shape.isList(index) {
                for child in NodeList(raw: value) where visit(child) { return true }
            } else if visit(Node(raw: value)) {
                return true
            }
        }
        return false
    }

    /// The type may come before or after the name in these tags.
    private func forEachParameterTagChild(_ visit: (Node) -> Bool) -> Bool {
        let tag = asJSDocParameterOrPropertyTag
        let (first, second) = tag.isNameFirst ? (tag.name, tag.typeExpression) : (tag.typeExpression, tag.name)
        for child in [tag.tagName, first, second] where child.exists && visit(child) { return true }
        for child in tag.comment where visit(child) { return true }
        return false
    }
}

struct NodeShape {
    static let headerSlots = 5
    let packed: UInt32
    @inline(__always) var slotCount: Int { Int(packed & 0xFF) }
    @inline(__always) var childCount: Int { Int(packed >> 8 & 0xFF) }
    /// The last slots are for the binder.
    @inline(__always) var binderSlotCount: Int { Int(packed >> 28) }
    @inline(__always) func isList(_ index: Int) -> Bool { packed >> 16 & (1 << UInt32(truncatingIfNeeded: index)) != 0 }
}

extension Kind {
    @inline(__always) init(raw: UInt16) { self = unsafeBitCast(raw, to: Kind.self) }
    @inline(__always) var raw: UInt16 { unsafeBitCast(self, to: UInt16.self) }
    @inline(__always) static func < (a: Kind, b: Kind) -> Bool { a.raw < b.raw }
    @inline(__always) static func <= (a: Kind, b: Kind) -> Bool { a.raw <= b.raw }
    @inline(__always) static func > (a: Kind, b: Kind) -> Bool { a.raw > b.raw }
    @inline(__always) static func >= (a: Kind, b: Kind) -> Bool { a.raw >= b.raw }
    @inline(__always) public static func == (a: Kind, b: Kind) -> Bool { a.raw == b.raw }
    @inline(__always) public static func != (a: Kind, b: Kind) -> Bool { a.raw != b.raw }
    @inline(__always) func isBetween(_ first: Kind, _ last: Kind) -> Bool { raw &- first.raw <= last.raw &- first.raw }
}
