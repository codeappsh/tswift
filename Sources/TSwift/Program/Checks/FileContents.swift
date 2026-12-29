/// Tells whether a file is what it was when it was checked last, and whether other files can notice the difference.
struct FileContents {
    /// Of everything that its own errors depend on, apart from the types of other files.
    let own: UInt64
    /// Of all that others can see of it. That leaves out what is inside functions that say what they return.
    let visible: UInt64
    /// The same without what is inside other functions, as long as `returned` is also the same.
    let outline: UInt64
    /// Of the types of those functions. Only a checker can tell, so nothing if none did.
    var returned: UInt64?

    /// For a file that nobody looked into yet.
    static let unknown = FileContents(own: 0, visible: 0, outline: 0, returned: nil)
    var isUnknown: Bool { own == 0 }

    init(own: UInt64, visible: UInt64, outline: UInt64, returned: UInt64?) {
        (self.own, self.visible, self.outline, self.returned) = (own, visible, outline, returned)
    }

    /// Takes over what is known if the file is the same, as only `own` is quick to work out.
    init(of file: ProgramFile, _ references: FileReferences, before: FileContents? = nil) {
        if file.isPartOfPackage {
            // Conditions say already whether its text is the same. But what it imports can come and go.
            let links = references.keys(of: file).reduce(1) { TextHash.mix($0 ^ $1.fastHash, 0xe703_7ed1_a0b4_28db) }
            self.init(own: links, visible: links, outline: links, returned: nil)
            return
        }
        let source = file.source
        let text = source.source
        if source.isTextLost {
            self = .unknown
            return
        }
        let links = Self.links(of: file)
        let own = TextHash.mix(Self.hash(text, 0..<text.count), links)
        if let before, before.own == own {
            self = before
            return
        }
        // Nobody sees any of it, and its tree may be gone.
        if source.isLeaf {
            self.init(own: own, visible: own, outline: own, returned: nil)
            return
        }
        let bodies = FunctionBodies(source)
        self.init(own: own, visible: Self.hash(text, without: bodies.annotated, links),
                  outline: Self.hash(text, without: bodies.all, links), returned: nil)
    }

    /// Where its imports lead, and what kind of module it is.
    private static func links(of file: ProgramFile) -> UInt64 {
        let kind = UInt64(file.metaData.packageJsonType.hash) << 32 | UInt64(file.metaData.impliedNodeFormat.raw)
        var hash = TextHash.mix(kind, 0xa076_1d64_78bd_642f)
        for reference in file.references { hash = TextHash.mix(hash ^ reference.key.fastHash, 0xe703_7ed1_a0b4_28db) }
        for problem in file.diagnostics { hash = TextHash.mix(hash ^ PathKey(problem.text).fastHash, UInt64(problem.code)) }
        for table in [file.modules, file.typeReferences] {
            // In any order.
            hash &+= table.reduce(0) { sum, entry in
                let target = UInt64(entry.value.fileName.hash) << 32 | UInt64(entry.value.alternateResult.hash)
                return sum &+ TextHash.mix(UInt64(entry.key.name.hash) << 8 ^ UInt64(entry.key.mode.raw), target ^ 0x8ebc_6af0_9c88_c6e3)
            }
        }
        return hash
    }

    private static func hash(_ text: SourceText, without bodies: [Range<Int>], _ links: UInt64) -> UInt64 {
        var (hash, start) = (links, 0)
        for body in bodies + [text.count..<text.count] {
            hash = TextHash.mix(hash ^ self.hash(text, start..<max(start, body.lowerBound)), 0xe703_7ed1_a0b4_28db)
            start = body.upperBound
        }
        return hash
    }

    private static func hash(_ text: SourceText, _ range: Range<Int>) -> UInt64 {
        let start = text.start &+ UInt(range.lowerBound)
        // Padding makes the bytes after the end readable. A short piece is hashed with its length.
        if range.count > 16 { return TextHash.wide(start, range.count) }
        return UInt64(TextHash.of(start, range.count)) << 8 | UInt64(range.count)
    }
}
