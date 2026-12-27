/// Where a node type keeps each field.
struct Layout {
    static let headerSlots = 5
    let type: NodeType
    let children: [Field]
    let slots: [Field]
    let packed: [Field]

    init(_ type: NodeType) {
        self.type = type
        children = type.fields.filter { $0.storage == .child || $0.storage == .list }
        let scalars = type.fields.filter { [.text, .flags, .raw].contains($0.storage) }
        slots = children + scalars.filter { !$0.isBinderField } + scalars.filter(\.isBinderField)
        packed = type.fields.filter { $0.storage == .kind || $0.storage == .bool }
    }

    var slotCount: Int { Layout.headerSlots + slots.count }
    var binderSlotCount: Int { slots.filter(\.isBinderField).count }
    var listMask: Int {
        children.enumerated().reduce(0) { $1.element.storage == .list ? $0 | 1 << $1.offset : $0 }
    }
    func slot(_ name: String) -> Int? {
        slots.firstIndex { $0.name == name }.map { $0 + Layout.headerSlots }
    }
    /// Booleans use the top bits; the low nine hold a kind.
    func boolBit(_ field: Field) -> Int {
        15 - packed.filter { $0.storage == .bool }.firstIndex { $0.name == field.name }!
    }
    var swiftName: String { type.name == "SourceFile" ? "SourceFileNode" : type.name }
}

private func swiftType(_ field: Field) -> String {
    switch field.storage {
    case .child: "Node"
    case .list: "NodeList"
    case .text: "Text"
    case .flags: "TokenFlags"
    case .raw: binderType(field.name)
    case .kind: "Kind"
    case .bool: "Bool"
    }
}

/// What the binder keeps in a node.
private func binderType(_ name: String) -> String {
    switch name {
    case "symbol", "localSymbol": "Symbol"
    case "locals": "SymbolTable"
    case "nextContainer": "Node"
    case _ where name.lowercased().hasSuffix("flownode"): "FlowNode"
    default: "UInt32"
    }
}

func emitNodes(_ schema: Schema) -> Output {
    let layouts = schema.types.map(Layout.init)
    var out = Output()
    emitShapes(layouts, &out)
    emitFieldLookup(layouts, &out)
    for layout in layouts { emitView(layout, &out) }
    return out
}

func emitFactory(_ schema: Schema) -> Output {
    var out = Output()
    out.line("extension NodeFactory {")
    for layout in schema.types.map(Layout.init) { emitMaker(layout, &out) }
    out.line("}")
    return out
}

private func caseList(_ kinds: [String]) -> String {
    kinds.map { "." + lowerCamel($0) }.joined(separator: ", ")
}

private func emitShapes(_ layouts: [Layout], _ out: inout Output) {
    out.line("extension Kind {")
    out.line("/// How a node of this kind is laid out: its size, how many leading slots are children, and which are lists.", indent: 1)
    out.line("@inline(__always) var shape: NodeShape {", indent: 1)
    out.line("NodeShape(packed: packedShape)", indent: 2)
    out.line("}", indent: 1)
    out.line()
    out.line("private var packedShape: UInt32 {", indent: 1)
    out.line("switch self {", indent: 2)
    var groups: [Int: [String]] = [:]
    for layout in layouts where !(layout.children.isEmpty && layout.slots.isEmpty) {
        let packed = layout.slotCount | layout.children.count << 8 | layout.listMask << 16 | layout.binderSlotCount << 28
        precondition(layout.children.count <= 12 && layout.binderSlotCount < 16, "NodeShape has no room for \(layout.type.name)")
        groups[packed, default: []] += layout.type.kinds
    }
    for packed in groups.keys.sorted() { out.line("case \(caseList(groups[packed]!)): \(packed)", indent: 2) }
    out.line("default: \(Layout.headerSlots)", indent: 2)
    out.line("}", indent: 2)
    out.line("}", indent: 1)
    out.line("}")
    out.line()
}

/// These do more than look up a slot, and are written by hand in `Node+Fields.swift`.
private let handWritten: Set = ["questionToken", "text", "type"]

/// `node.name` for a node of any kind: looks up the slot for the kind, or gives nothing.
private func emitFieldLookup(_ layouts: [Layout], _ out: inout Output) {
    var fields: [String: (type: String, slots: [Int: [String]])] = [:]
    for layout in layouts {
        for field in layout.slots {
            let slot = layout.slot(field.name)!
            fields[field.name, default: (swiftType(field), [:])].slots[slot, default: []] += layout.type.kinds
        }
    }
    var columns: [String] = []
    out.line("extension Node {")
    for name in fields.keys.sorted() {
        let (type, slots) = fields[name]!
        // The binder asks whether a kind has a field before setting it.
        var function = "static func \(name)Slot"
        if slots.count > 1 {
            out.line("@inline(__always) \(function)(_ kind: Kind) -> Int { SlotTable.slot(\(columns.count), kind) }", indent: 1)
            columns.append("find\(name.prefix(1).uppercased())\(name.dropFirst())Slot")
            function = "private static func \(columns.last!)"
        }
        out.line("\(function)(_ kind: Kind) -> Int {", indent: 1)
        out.line("switch kind {", indent: 2)
        for slot in slots.keys.sorted() { out.line("case \(caseList(slots[slot]!)): \(slot)", indent: 2) }
        out.line("default: 0", indent: 2)
        out.line("}", indent: 2)
        out.line("}", indent: 1)
        if handWritten.contains(name) {
            out.line()
            continue
        }
        out.line("var \(name): \(type) {", indent: 1)
        out.line("get { \(wrap(type, "field(Self.\(name)Slot(kind))")) }", indent: 2)
        out.line("nonmutating set { setField(Self.\(name)Slot(kind), \(type == "UInt32" ? "newValue" : "newValue.raw")) }", indent: 2)
        out.line("}", indent: 1)
        out.line()
    }
    out.line("/// What fills the columns of `SlotTable`.", indent: 1)
    out.line("static let slotColumns: [@Sendable (Kind) -> Int] = [", indent: 1)
    for column in columns { out.line("\(column),", indent: 2) }
    out.line("]", indent: 1)
    out.line("}")
    out.line()
}

private func wrap(_ type: String, _ value: String) -> String {
    type == "UInt32" ? value : "\(type)(raw: \(value))"
}

/// A typed view of one node type, with every field at a fixed offset.
private func emitView(_ layout: Layout, _ out: inout Output) {
    let name = layout.swiftName
    out.line("struct \(name): NodeView {")
    out.line("var node: Node", indent: 1)
    out.line("@inline(__always) init(_ node: Node) { self.node = node }", indent: 1)
    for (index, field) in layout.slots.enumerated() {
        let type = swiftType(field)
        out.line("@inline(__always) var \(field.name): \(type) {", indent: 1)
        out.line("get { \(wrap(type, "node.slot(\(index + Layout.headerSlots))")) }", indent: 2)
        out.line("nonmutating set { node.setSlot(\(index + Layout.headerSlots), \(type == "UInt32" ? "newValue" : "newValue.raw")) }", indent: 2)
        out.line("}", indent: 1)
    }
    for field in layout.packed {
        out.line("@inline(__always) var \(field.name): \(swiftType(field)) {", indent: 1)
        if field.storage == .kind {
            out.line("get { node.packedKind }", indent: 2)
            out.line("nonmutating set { node.packedKind = newValue }", indent: 2)
        } else {
            out.line("get { node.packedBit(\(layout.boolBit(field))) }", indent: 2)
            out.line("nonmutating set { node.setPackedBit(\(layout.boolBit(field)), newValue) }", indent: 2)
        }
        out.line("}", indent: 1)
    }
    out.line("}")
    out.line("extension Node { @inline(__always) var as\(name == "SourceFileNode" ? "SourceFile" : name): \(name) { \(name)(self) } }")
    out.line()
}

private func emitMaker(_ layout: Layout, _ out: inout Output) {
    let inputs = layout.type.fields.filter { !$0.isBinderField }
    var parameters = inputs.map { "\($0.name): \(swiftType($0))" }
    let takesKind = layout.type.takesKind || layout.type.kinds.isEmpty
    if takesKind { parameters.insert("_ kind: Kind", at: 0) }
    let kind = takesKind ? "kind" : "." + lowerCamel(layout.type.kinds[0])
    let binderSlots = layout.binderSlotCount
    let made = "mutating func make\(layout.type.name)(\(parameters.joined(separator: ", "))) -> Node {"
    out.line("@inline(__always) @discardableResult", indent: 1)
    out.line(made, indent: 1)
    out.line("let node = allocate(\(kind), slots: \(layout.slotCount), packed: \(packedValue(layout)))", indent: 2)
    for (index, field) in layout.slots.enumerated() where !field.isBinderField {
        let slot = index + Layout.headerSlots
        switch field.storage {
        case .child: out.line("setChild(of: node, \(slot), \(field.name))", indent: 2)
        case .list: out.line("setChildren(of: node, \(slot), \(field.name))", indent: 2)
        case .raw: out.line("node.setSlot(\(slot), \(field.name))", indent: 2)
        case .flags where field.mask != nil:
            out.line("node.setSlot(\(slot), \(field.name).raw & TokenFlags.\(maskName(field.mask!)).raw)", indent: 2)
        default: out.line("node.setSlot(\(slot), \(field.name).raw)", indent: 2)
        }
    }
    for index in 0..<binderSlots { out.line("node.setSlot(\(layout.slotCount - binderSlots + index), 0)", indent: 2) }
    out.line("return node", indent: 2)
    out.line("}", indent: 1)
    out.line()
}

private func maskName(_ goName: String) -> String { lowerCamel(String(goName.dropFirst("TokenFlags".count))) }

private func packedValue(_ layout: Layout) -> String {
    let parts = layout.packed.map { field in
        field.storage == .kind ? "\(field.name).raw" : "(\(field.name) ? 1 << \(layout.boolBit(field)) : 0)"
    }
    return parts.isEmpty ? "0" : parts.joined(separator: " | ")
}
