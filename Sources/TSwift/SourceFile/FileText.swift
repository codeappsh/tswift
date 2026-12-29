/// The text of a file, which is a tenth of what checking a project takes. Hardly anyone asks for it once the file is
/// parsed and checked, so it can be released and read again.
struct FileText {
    private var loaded: SourceText?
    /// What the text was like before it was released. Nothing for the files of an earlier run.
    private var released: (count: Int, changed: UInt64)?
    /// Whether the file was no longer the same when it was read again.
    private(set) var isLost = false

    init(loaded: SourceText? = nil) { self.loaded = loaded }

    mutating func get(_ path: String) -> SourceText {
        if let loaded { return loaded }
        var text = SourceText(path: path) ?? SourceText("")
        if let released, text.count != released.count || text.changed != released.changed {
            isLost = true
            // Positions in the tree have to be in the text.
            text = SourceText(text, count: released.count)
        }
        loaded = text
        return text
    }

    /// Does nothing if the text is not what is on disk.
    mutating func release() {
        guard let text = loaded, text.changed != 0 else { return }
        released = (text.count, text.changed)
        loaded = nil
    }
}
