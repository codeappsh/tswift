/// Goes through folders for files that match the patterns of a project.
///
/// Most of the time goes to asking the system what is in a folder. So once there are many, several threads read them,
/// in any order. The results are put together afterwards, in the order that one thread would have found them.
final class FolderSearch: @unchecked Sendable {
    private let fileSystem: any FileSystem
    private let threads: Int
    private let extensions: [String]
    private let includedFiles: [GlobPattern?]
    private let includedFolders: [GlobPattern]
    private let excluded: [GlobPattern]

    /// More threads than this mostly wait for each other in the system.
    private static let threadLimit = 6
    /// With fewer folders than this waiting, starting threads takes longer than reading them.
    private static let fewFolders = 12

    init(_ finder: FileFinder, _ extensions: [String]) {
        fileSystem = finder.fileSystem
        threads = min(finder.threads, Self.threadLimit)
        self.extensions = extensions
        includedFiles = finder.include.map { GlobPattern($0, in: finder.directory, for: .files) }
        includedFolders = finder.include.compactMap { GlobPattern($0, in: finder.directory, for: .folders) }
        excluded = finder.exclude.compactMap { GlobPattern($0, in: finder.directory, for: .exclude) }
    }

    /// The files that each pattern was the first to match.
    func results(in bases: [String]) -> [[String]] {
        let folders = bases.map { Folder($0, progress(at: $0)) }
        if threads > 1 { readAhead(folders) }
        var results = [[String]](repeating: [], count: includedFiles.count)
        var visited: Set<String> = []
        // Links are only followed here, as they may lead back to a folder further up.
        func visit(_ folder: Folder) {
            if !folder.isRead { read(folder) }
            guard visited.insert(folder.realPath).inserted else { return }
            for (index, path) in folder.files { results[index].append(path) }
            folder.folders.forEach(visit)
        }
        folders.forEach(visit)
        return results
    }

    // MARK: One folder

    private final class Folder {
        let path: String
        let progress: Progress
        let isLink: Bool
        // Set by the thread that reads the folder.
        var isRead = false
        var realPath = ""
        /// With the number of the pattern that takes them.
        var files: [(pattern: Int, path: String)] = []
        var folders: [Folder] = []

        init(_ path: String, _ progress: Progress, isLink: Bool = false) {
            (self.path, self.progress, self.isLink) = (path, progress, isLink)
        }
    }

    /// How far a folder got in each pattern.
    private struct Progress {
        let files: [GlobPattern.Progress?]
        let folders: [GlobPattern.Progress]
        let excluded: [GlobPattern.Progress]
    }

    private func progress(at folder: String) -> Progress {
        Progress(files: includedFiles.map { $0?.progress(at: folder) }, folders: includedFolders.map { $0.progress(at: folder) },
                 excluded: excluded.map { $0.progress(at: folder) })
    }

    private func read(_ folder: Folder) {
        folder.isRead = true
        folder.realPath = fileSystem.realPath(folder.path)
        let start = folder.path == "/" ? "/" : folder.path + "/"
        let entries = fileSystem.entries(in: folder.path)
        for name in entries.files where extensions.contains(where: { name.hasSuffix($0) }) {
            if let pattern = pattern(for: name, folder.progress) { folder.files.append((pattern, start + name)) }
        }
        for name in entries.folders {
            guard let progress = progress(folder.progress, in: name) else { continue }
            folder.folders.append(Folder(start + name, progress, isLink: entries.links.contains(name)))
        }
    }

    /// The first pattern that takes a file, unless it is excluded.
    private func pattern(for name: String, _ progress: Progress) -> Int? {
        let taking = includedFiles.indices.first { index in
            guard let pattern = includedFiles[index], let progress = progress.files[index] else { return false }
            return pattern.matches(pattern.progress(progress, in: name))
        }
        guard let taking, !zip(excluded, progress.excluded).contains(where: { $0.matches($0.progress($1, in: name)) }) else { return nil }
        return taking
    }

    /// Nothing for a folder that no wanted file can be in.
    private func progress(_ progress: Progress, in name: String) -> Progress? {
        let folders = zip(includedFolders, progress.folders).map { $0.progress($1, in: name) }
        guard folders.contains(where: \.isPossible) else { return nil }
        let excludedHere = zip(excluded, progress.excluded).map { $0.progress($1, in: name) }
        if zip(excluded, excludedHere).contains(where: { $0.matches($1) }) { return nil }
        let files = zip(includedFiles, progress.files).map { pattern, progress in progress.flatMap { pattern?.progress($0, in: name) } }
        return Progress(files: files, folders: folders, excluded: excludedHere)
    }

    // MARK: Many folders

    private func readAhead(_ folders: [Folder]) {
        let queue = WorkQueue(folders)
        while queue.count <= Self.fewFolders {
            guard let folder = queue.takeWaiting() else { return }
            read(folder)
            queue.add(folder.folders.filter { !$0.isLink })
        }
        WorkerThreads.run(threads) { _ in
            queue.work { folder in
                self.read(folder)
                return folder.folders.filter { !$0.isLink }
            }
        }
    }
}
