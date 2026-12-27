/// Names the binder and checker compare against, kept next to the keywords so that each handle is
/// a compile-time constant and a comparison is one integer compare.
///
/// Names TypeScript makes up start with a byte that no source text can contain.
enum SymbolName {
    static let internalPrefix: UInt8 = 0xFE
    private static let recordUnits: UInt32 = 16
    private static let first = WellKnown.keywordLimit

    @inline(__always)
    private static func name(_ index: UInt32) -> Text { Text(raw: first &+ index &* recordUnits) }

    @inline(__always) static var call: Text { name(0) }
    @inline(__always) static var constructor: Text { name(1) }
    @inline(__always) static var new: Text { name(2) }
    @inline(__always) static var index: Text { name(3) }
    @inline(__always) static var exportStar: Text { name(4) }
    @inline(__always) static var global: Text { name(5) }
    @inline(__always) static var missing: Text { name(6) }
    @inline(__always) static var type: Text { name(7) }
    @inline(__always) static var object: Text { name(8) }
    @inline(__always) static var jsxAttributes: Text { name(9) }
    @inline(__always) static var `class`: Text { name(10) }
    @inline(__always) static var function: Text { name(11) }
    @inline(__always) static var computed: Text { name(12) }
    @inline(__always) static var assignment: Text { name(13) }
    @inline(__always) static var instantiationExpression: Text { name(14) }
    @inline(__always) static var importAttributes: Text { name(15) }

    @inline(__always) static var exportEquals: Text { name(16) }
    @inline(__always) static var moduleExports: Text { name(17) }
    @inline(__always) static var prototype: Text { name(18) }
    @inline(__always) static var exports: Text { name(19) }
    @inline(__always) static var eval: Text { name(20) }
    @inline(__always) static var arguments: Text { name(21) }
    @inline(__always) static var push: Text { name(22) }
    @inline(__always) static var unshift: Text { name(23) }
    @inline(__always) static var privateConstructor: Text { name(24) }
    /// The first parameter of a function, when it is a pattern and has no name of its own.
    @inline(__always) static var firstParameter: Text { name(25) }

    // Properties and globals the checker asks for by name.
    @inline(__always) static var bind: Text { name(26) }
    @inline(__always) static var zero: Text { name(27) }
    @inline(__always) static var length: Text { name(28) }
    @inline(__always) static var objectClass: Text { name(29) }
    @inline(__always) static var promise: Text { name(30) }
    @inline(__always) static var then: Text { name(31) }
    @inline(__always) static var value: Text { name(32) }
    @inline(__always) static var done: Text { name(33) }
    @inline(__always) static var children: Text { name(34) }
    @inline(__always) static var esModule: Text { name(35) }

    /// The name of a member such as `[Symbol.iterator]`.
    static func wellKnownSymbol(_ name: Text) -> Text {
        var builder = TextBuilder()
        builder.append(internalPrefix)
        builder.append(UInt8(0x40))
        builder.append(name)
        return builder.text
    }

    /// These are also keywords.
    @inline(__always) static var `default`: Text { WellKnown.text(17) }
    @inline(__always) static var `defer`: Text { WellKnown.text(18) }
    @inline(__always) static var module: Text { WellKnown.text(42) }
    @inline(__always) static var require: Text { WellKnown.text(56) }
    @inline(__always) static var source: Text { WellKnown.text(61) }
    @inline(__always) static var this: Text { WellKnown.text(67) }

    private static let internalNames: [StaticString] = [
        "call", "constructor", "new", "index", "export", "global", "missing", "type", "object", "jsxAttributes",
        "class", "function", "computed", "assignment", "instantiationExpression", "importAttributes",
    ]
    private static let plainNames: [StaticString] = [
        "export=", "module.exports", "prototype", "exports", "eval", "arguments", "push", "unshift", "#constructor", "__0",
        "bind", "0", "length", "Object", "Promise", "then", "value", "done", "children", "__esModule",
    ]

    static var all: [Text] { (0..<UInt32(internalNames.count + plainNames.count)).map(name) }

    /// Called once, right after the keywords are written.
    static func writeRecords() {
        for (index, text) in internalNames.enumerated() { write(name(UInt32(index)), text, prefix: internalPrefix) }
        for (index, text) in plainNames.enumerated() { write(name(UInt32(internalNames.count + index)), text, prefix: nil) }
        assert(self.default == "default" && module == "module" && this == "this" && firstParameter == "__0")
        assert(self.defer == "defer" && require == "require" && source == "source" && esModule == "__esModule")
    }

    private static func write(_ name: Text, _ text: StaticString, prefix: UInt8?) {
        let record = Heap.pointer(name.raw)
        let body = record + 8
        if let prefix { body.storeBytes(of: prefix, as: UInt8.self) }
        let offset = prefix == nil ? 0 : 1
        (body + offset).copyMemory(from: text.utf8Start, byteCount: text.utf8CodeUnitCount)
        let count = text.utf8CodeUnitCount + offset
        record.storeBytes(of: UInt32(count), as: UInt32.self)
        record.storeBytes(of: TextHash.of(name.start, count), toByteOffset: 4, as: UInt32.self)
    }
}
