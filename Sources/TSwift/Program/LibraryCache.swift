import os

/// Library files that several programs share. They do not depend on the options.
final class LibraryCache: Sendable {
    private let files = OSAllocatedUnfairLock<[String: SourceFile]>(initialState: [:])

    subscript(_ path: String) -> SourceFile? { files.withLock { $0[path] } }

    /// Returns the file that was first, if another thread also loaded it.
    func add(_ file: SourceFile, at path: String) -> SourceFile {
        files.withLock { files in
            if let first = files[path] { return first }
            files[path] = file
            return file
        }
    }
}
