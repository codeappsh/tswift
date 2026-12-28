import Synchronization

/// Files whose text is in an editor and may not be on disk yet, in front of the disk.
final class EditedFiles: FileSystem {
    private let disk: any FileSystem
    private let texts = Mutex<PathMap<SourceText>>([:])

    init(_ disk: any FileSystem) { self.disk = disk }

    /// Nothing to go back to what is on disk.
    func set(_ text: SourceText?, at path: String) { texts.withLock { $0[path] = text } }

    var paths: [String] { texts.withLock { $0.keys.map(\.path) } }

    func read(_ path: String) -> SourceText? { texts.withLock { $0[path] } ?? disk.read(path) }
    func fileExists(_ path: String) -> Bool { texts.withLock { $0[path] != nil } || disk.fileExists(path) }
    func directoryExists(_ path: String) -> Bool { disk.directoryExists(path) }
    func entries(in path: String) -> FolderEntries { disk.entries(in: path) }
    func realPath(_ path: String) -> String { disk.realPath(path) }
}
