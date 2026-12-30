/// Something that a file declares, for a list to jump to it.
public struct OutlineItem: Sendable, Equatable {
    public let name: String
    public let kind: CompletionItem.Kind
    /// The name in the text, in UTF-16 units.
    public var range: Range<Int>
    /// The names of what it is in, such as its class. The outermost one is first.
    public let containers: [String]
}

extension OutlineItem {
    /// The functions, classes, types and top variables of a file, in the order of its text. It only reads the text, so it needs
    /// no project, and code that isn't finished is fine.
    public static func all(in text: String, path: String) -> [OutlineItem] {
        nonisolated(unsafe) var items: [OutlineItem] = []
        // Code can be nested deeply, so it gets a thread with a large stack.
        WorkerThreads.run(1) { _ in
            let cache = TextCache()
            defer { cache.deallocate() }
            let file = SourceFile.parse(SourceText(text), options: ParseOptions(fileName: path), scriptKind: ParseOptions.scriptKind(of: path), cache: cache)
            var reader = OutlineReader(source: file.source)
            reader.read(file.node)
            items = reader.items
        }
        return items
    }
}
