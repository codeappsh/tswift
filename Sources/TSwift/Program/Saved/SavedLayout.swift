/// How a saved program is laid out in its file: a header, the heap, the table of texts, words and strings.
///
/// The heap comes back at the address it had, so everything in it can stay as it is. What the program kept
/// elsewhere is in the words, which are read when somebody asks for it.
enum SavedLayout {
    /// To be raised with every change of the layout. A rebuilt program never reads what another build saved.
    static let version: UInt64 = 3
    static let magic: UInt64 = 0x7473_7769_6674_0000 | version

    struct Header {
        var magic: UInt64 = 0
        var build: (UInt64, UInt64) = (0, 0)
        var totalBytes = 0
        /// Where the heap ends, in bytes from its start.
        var heapEnd = 0
        var nextFileID = 0
        var heap = 0
        var texts = 0
        var words = 0
        var strings = 0
        var conditionStart = 0
        var conditionCount = 0
        var fileStart = 0
        var fileCount = 0
        var looseStart = 0
        var looseCount = 0
    }

    /// The words of one file. Strings take two, lists have a start and a count.
    enum File: Int {
        case path = 0, pathHash = 2, node = 4, flags = 5, nodeCount = 6, identifierCount = 7, symbolCount = 8
        case moduleIndicator = 9, commonJSIndicator = 10, globalExports = 11
        case packageType = 12, packageDirectory = 14, format = 16
        case imports = 17, augmentations = 19, ambientNames = 21, comments = 23, references = 25, modules = 27, types = 29
        case package = 31, library = 39
        static let count = 41
    }

    /// The words of a resolved module.
    enum Module: Int {
        case name = 0, mode = 2, fileName = 3, fileExtension = 5, flags = 7, alternate = 8, packageName = 10, link = 12, package = 14
        /// The name as a text in the heap, or 0 if it is not one that was interned.
        case nameHandle = 22
        static let count = 23
    }

    static let conditionWords = 12
    static let looseWords = 12

    static func aligned(_ offset: Int) -> Int { (offset + Int(Heap.pageBytes) - 1) & ~(Int(Heap.pageBytes) - 1) }
}
