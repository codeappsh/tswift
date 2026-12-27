import Darwin

/// What came out of checking a program in an earlier run.
///
/// If nothing changed on disk since then, all of it is still right, and nothing has to be loaded to know.
struct SavedChecks {
    static let magic: UInt64 = 0x7473_7763_0000_0002

    struct Header {
        var magic: UInt64 = 0
        var build: (UInt64, UInt64) = (0, 0)
        var totalBytes = 0
        var words = 0
        var strings = 0
        var conditionStart = 0
        var conditionCount = 0
        /// Whether the conditions say all that the errors depend on.
        var isComplete = false
        var fileStart = 0
        var fileCount = 0
        /// The folder that the paths in errors start from, all errors as they were written, and a summary.
        var texts = 0
    }

    enum FileFlag {
        static let package: UInt32 = 1, global: UInt32 = 2, hasDeclarationErrors: UInt32 = 4, hasReturned: UInt32 = 8
    }

    let files: [CheckedFile]
    /// What has changed on disk since.
    let broken: [SavedCondition]
    /// All errors as they were written, and how many files there were. Nothing if they may not be right any more.
    let report: (errors: String, fileCount: Int)?

    /// Opens what was saved. The paths in the errors start from `directory`.
    static func open(_ path: String, directory: String, threads: Int) -> SavedChecks? {
        let file = Darwin.open(path, O_RDONLY)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        let size = MemoryLayout<Header>.size
        guard fstat(file, &info) == 0, info.st_size > size,
              let base = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, file, 0), base != MAP_FAILED else { return nil }
        // Everything is copied out of it.
        defer { munmap(base, Int(info.st_size)) }
        let header = base.load(as: Header.self)
        guard header.magic == magic, header.build == SavedProgram.build, header.totalBytes == Int(info.st_size) else { return nil }
        let reader = SavedReader(words: UnsafeRawPointer(base) + header.words, strings: UnsafeRawPointer(base) + header.strings)
        guard reader.string(header.texts) == directory else { return nil }
        let broken = SavedConditions(reader: reader, start: header.conditionStart, count: header.conditionCount).broken(threads: threads)
        if broken.isEmpty, header.isComplete {
            let count = reader.number(header.texts + 4)
            return SavedChecks(files: [], broken: [], report: (reader.string(header.texts + 2), count))
        }
        return SavedChecks(files: files(header, reader), broken: broken, report: nil)
    }

    private static func files(_ header: Header, _ reader: SavedReader) -> [CheckedFile] {
        var at = header.fileStart
        func list() -> [String] {
            let count = reader.number(at)
            defer { at += 1 + count * 2 }
            return (0..<count).map { reader.string(at + 1 + $0 * 2) }
        }
        return (0..<header.fileCount).map { _ in
            let flags = reader.word(at)
            let path = reader.string(at + 1)
            let contents = FileContents(own: reader.long(at + 3), visible: reader.long(at + 5), outline: reader.long(at + 7),
                                        returned: flags & FileFlag.hasReturned != 0 ? reader.long(at + 9) : nil)
            at += 11
            let augmented = list()
            let errors = list()
            let declarationErrors = flags & FileFlag.hasDeclarationErrors != 0 ? list() : nil
            return CheckedFile(path: path, isFromPackage: flags & FileFlag.package != 0, isGlobal: flags & FileFlag.global != 0,
                               augmented: augmented, contents: contents, errors: errors, declarationErrors: declarationErrors)
        }
    }
}
