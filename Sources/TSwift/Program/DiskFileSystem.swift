import Darwin
import Synchronization

/// The files on disk.
///
/// Finding modules means asking for many files that are not there. Every question to the system takes
/// microseconds, and threads that ask at the same time wait for each other. So each folder is listed once, and
/// everything about what is in it is answered from memory. Changes on disk after that are not seen: use a new
/// one for every program.
final class DiskFileSystem: FileSystem {
    private let folders = OnceMap<DiskFolder>()

    /// Settled by the first folder, as a program is seldom spread over disks of both kinds.
    private let caseSensitivity = Mutex<Bool?>(nil)

    func fileExists(_ path: String) -> Bool {
        let (parent, name) = split(path)
        guard let entry = folder(parent).entry(name) else { return status(path) == S_IFREG }
        return entry.kind == .file || entry.kind == .link && status(path) == S_IFREG
    }

    /// Finds the folder once for all endings.
    func firstEnding(_ stem: String, _ endings: [String]) -> Int? {
        let (parent, name) = split(stem)
        let folder = folder(parent)
        if !folder.exists { return nil }
        return endings.firstIndex { ending in
            guard let entry = folder.entry(name, ending) else { return status(stem + ending) == S_IFREG }
            return entry.kind == .file || entry.kind == .link && status(stem + ending) == S_IFREG
        }
    }

    func directoryExists(_ path: String) -> Bool { folder(path).exists }
    func read(_ path: String) -> SourceText? { SourceText(path: path) }
    func entries(in path: String) -> FolderEntries { folder(path).sortedEntries { self.status("\(path)/\($0)") == S_IFDIR } }

    func realPath(_ path: String) -> String {
        let (parent, name) = split(path)
        // Nothing has to be listed for a folder that knows where it is.
        if let known = folders.known(path)?.realPath.withLock({ $0 }) { return known }
        let folder = folder(parent)
        guard folder.exists, let entry = folder.entry(name), entry.kind == .file || entry.kind == .folder else { return resolved(path) }
        let start = realPath(ofFolder: folder, parent)
        return start == "/" ? "/\(entry.name)" : "\(start)/\(entry.name)"
    }

    private func realPath(ofFolder folder: DiskFolder, _ path: String) -> String {
        if let known = folder.realPath.withLock({ $0 }) { return known }
        let found = path == "/" ? path : realPath(path)
        folder.realPath.withLock { $0 = found }
        return found
    }

    // MARK: Folders

    /// Every folder that was asked about, unless the one above it says already that it is not there.
    var listedFolders: [(path: String, folder: DiskFolder)] {
        folders.all.map { ($0.path, $0.value) }.filter { $0.folder.exists || !isKnownToBeMissing($0.path) }
    }

    private func folder(_ path: String) -> DiskFolder {
        folders.value(for: path) {
            isKnownToBeMissing(path) ? DiskFolder.missing : folderElsewhere(path) ?? DiskFolder(path, isCaseSensitive: isCaseSensitive(path))
        }
    }

    /// The same folder by its real path, if a link leads to it. Packages are often linked from many places.
    private func folderElsewhere(_ path: String) -> DiskFolder? {
        let (parent, name) = split(path)
        guard let above = folders.known(parent), above.exists, let entry = above.entry(name) else { return nil }
        if entry.kind == .link {
            let target = resolved(path)
            if target == path { return nil }
            let folder = folder(target)
            if folder.exists { folder.realPath.withLock { $0 = target } }
            return folder
        }
        guard let start = above.realPath.withLock({ $0 }), start != parent, start != "/" else { return nil }
        return folder("\(start)/\(entry.name)")
    }

    /// Whether the closest folder above that was listed already does not have it, or what it would be in.
    private func isKnownToBeMissing(_ path: String) -> Bool {
        let (parent, name) = split(path)
        guard let folder = folders.known(parent) else { return parent.utf8.count > 1 && isKnownToBeMissing(parent) }
        guard let entry = folder.entry(name) else { return false }
        return entry.kind == .missing || entry.kind == .file
    }

    private func split(_ path: String) -> (parent: String, name: Substring) {
        guard let slash = path.utf8.lastIndex(of: UInt8(ascii: "/")) else { return ("", path[...]) }
        return (slash == path.startIndex ? "/" : String(path[..<slash]), path[path.utf8.index(after: slash)...])
    }

    private func isCaseSensitive(_ path: String) -> Bool {
        caseSensitivity.withLock { known in
            if let known { return known }
            let answer = pathconf(path, _PC_CASE_SENSITIVE)
            // No answer if there is no such folder.
            if answer >= 0 { known = answer == 1 }
            return answer == 1
        }
    }

    // MARK: Questions to the system

    private func status(_ path: String) -> mode_t? {
        var info = stat()
        return stat(path, &info) == 0 ? info.st_mode & S_IFMT : nil
    }

    private func resolved(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
