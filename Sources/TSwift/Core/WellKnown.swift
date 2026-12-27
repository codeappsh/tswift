/// Keywords and other fixed names, placed at the start of the heap when it is created so that
/// their handles are compile-time constants. A keyword is recognized by its handle being small.
enum WellKnown {
    /// Each record is 32 bytes: the text record, then the keyword's kind.
    static let recordUnits: UInt32 = 8
    static let first = UInt32(Heap.pageBytes >> 2)
    static let keywordCount: UInt32 = 85
    static let keywordLimit = first + keywordCount * recordUnits

    @inline(__always)
    static func text(_ index: UInt32) -> Text { Text(raw: first &+ index &* recordUnits) }

    /// The name that decides whether a file must be parsed again for top-level await.
    @inline(__always) static var await: Text { text(keywordCount - 2) }

    /// The keyword kind of a text, or `.identifier`.
    @inline(__always)
    static func kind(of text: Text) -> Kind {
        text.raw < keywordLimit ? Kind(raw: UInt16(truncatingIfNeeded: Heap.load(text.raw, 6))) : .identifier
    }

    static func text(of keyword: Kind) -> Text {
        text(UInt32(keywords.firstIndex { $0.1 == keyword }!))
    }

    /// Fills the page after the zero page. Called once, before anything else uses the heap.
    static func writeRecords() {
        assert(keywords.count == Int(keywordCount))
        assert(keywords[Int(keywordCount) - 2].1 == .awaitKeyword)
        for (index, (name, kind)) in keywords.enumerated() {
            let record = Heap.pointer(first + UInt32(index) * recordUnits)
            let count = name.utf8CodeUnitCount
            (record + 8).copyMemory(from: name.utf8Start, byteCount: count)
            let block = loadBlock(UInt(bitPattern: record + 8))
            record.storeBytes(of: UInt32(count), as: UInt32.self)
            record.storeBytes(of: TextHash.short(block, count), toByteOffset: 4, as: UInt32.self)
            record.storeBytes(of: UInt32(kind.raw), toByteOffset: 24, as: UInt32.self)
        }
        SymbolName.writeRecords()
    }

    static let keywords: [(StaticString, Kind)] = [
        ("abstract", .abstractKeyword), ("accessor", .accessorKeyword), ("any", .anyKeyword),
        ("as", .asKeyword), ("asserts", .assertsKeyword), ("assert", .assertKeyword),
        ("bigint", .bigIntKeyword), ("boolean", .booleanKeyword), ("break", .breakKeyword),
        ("case", .caseKeyword), ("catch", .catchKeyword), ("class", .classKeyword),
        ("continue", .continueKeyword), ("const", .constKeyword), ("constructor", .constructorKeyword),
        ("debugger", .debuggerKeyword), ("declare", .declareKeyword), ("default", .defaultKeyword),
        ("defer", .deferKeyword), ("delete", .deleteKeyword), ("do", .doKeyword), ("else", .elseKeyword),
        ("enum", .enumKeyword), ("export", .exportKeyword), ("extends", .extendsKeyword),
        ("false", .falseKeyword), ("finally", .finallyKeyword), ("for", .forKeyword), ("from", .fromKeyword),
        ("function", .functionKeyword), ("get", .getKeyword), ("if", .ifKeyword),
        ("implements", .implementsKeyword), ("import", .importKeyword), ("in", .inKeyword),
        ("infer", .inferKeyword), ("instanceof", .instanceOfKeyword), ("interface", .interfaceKeyword),
        ("intrinsic", .intrinsicKeyword), ("is", .isKeyword), ("keyof", .keyOfKeyword), ("let", .letKeyword),
        ("module", .moduleKeyword), ("namespace", .namespaceKeyword), ("never", .neverKeyword),
        ("new", .newKeyword), ("null", .nullKeyword), ("number", .numberKeyword), ("object", .objectKeyword),
        ("package", .packageKeyword), ("private", .privateKeyword), ("protected", .protectedKeyword),
        ("public", .publicKeyword), ("override", .overrideKeyword), ("out", .outKeyword),
        ("readonly", .readonlyKeyword), ("require", .requireKeyword), ("global", .globalKeyword),
        ("return", .returnKeyword), ("satisfies", .satisfiesKeyword), ("set", .setKeyword),
        ("source", .sourceKeyword), ("static", .staticKeyword), ("string", .stringKeyword),
        ("super", .superKeyword), ("switch", .switchKeyword), ("symbol", .symbolKeyword),
        ("this", .thisKeyword), ("throw", .throwKeyword), ("true", .trueKeyword), ("try", .tryKeyword),
        ("type", .typeKeyword), ("typeof", .typeOfKeyword), ("undefined", .undefinedKeyword),
        ("unique", .uniqueKeyword), ("unknown", .unknownKeyword), ("using", .usingKeyword),
        ("var", .varKeyword), ("void", .voidKeyword), ("while", .whileKeyword), ("with", .withKeyword),
        ("yield", .yieldKeyword), ("async", .asyncKeyword), ("await", .awaitKeyword), ("of", .ofKeyword),
    ]
}
