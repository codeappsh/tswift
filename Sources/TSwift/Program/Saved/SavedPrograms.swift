import Darwin

/// The folder with what was saved for each project. All of it can be deleted at any time.
struct SavedPrograms {
    let folder: String
    /// Those not used for the longest time go first when all of them take more than this.
    var limit = 1 << 30
    /// Those that nobody used for this long go too: 30 days, in nanoseconds.
    var longestUnused: UInt64 = 30 * 24 * 60 * 60 * 1_000_000_000

    /// In the user's folder for caches. Nothing if there is none.
    static var standard: SavedPrograms? {
        guard let home = getenv("HOME") else { return nil }
        return SavedPrograms(folder: String(cString: home) + "/Library/Caches/tswift")
    }

    /// Where a project is saved, given its configuration file and the folder of the standard library.
    func path(for configuration: String, _ libraries: String) -> String {
        let hash = TextHash.mix(PathKey(configuration).fastHash, PathKey(libraries).fastHash &+ 0x9E37_79B9_7F4A_7C15)
        return "\(folder)/\(String(hash, radix: 16)).program"
    }

    /// Where the errors of a project are saved, given the path of the rest.
    func checksPath(_ path: String) -> String { String(path.dropLast("program".count)) + "checks" }

    func openChecks(_ path: String, directory: String, threads: Int) -> SavedChecks? {
        let path = checksPath(path)
        guard let checks = SavedChecks.open(path, directory: directory, threads: threads) else { return nil }
        utimes(path, nil)
        return checks
    }

    func open(_ path: String, threads: Int) -> SavedProgram? {
        guard let saved = SavedProgram.open(path, threads: threads) else { return nil }
        // Tells when it was last used.
        utimes(path, nil)
        return saved
    }

    @discardableResult
    func save(_ program: Program, _ fileSystem: DiskFileSystem, _ extent: SavedWriter.Extent, at path: String) -> Bool {
        guard SavedWriter.save(program, fileSystem, extent, at: path) else { return false }
        removeOldest(except: path)
        return true
    }

    /// Also takes away what a run that was stopped halfway left behind.
    func removeOldest(except newest: String) {
        let now = UInt64(clock_gettime_nsec_np(CLOCK_REALTIME))
        let paths = DiskFileSystem().entries(in: folder).files.map { "\(folder)/\($0)" }
        let files = paths.map { (path: $0, stamp: FileStamp(of: $0)) }.sorted { $0.stamp.changed > $1.stamp.changed }
        let newestSize = Int(FileStamp(of: newest).size)
        var total = 0
        for file in files where file.path != newest {
            let isOld = file.stamp.changed + longestUnused < now
            if isOld || total + Int(file.stamp.size) > limit - newestSize { unlink(file.path) } else { total += Int(file.stamp.size) }
        }
    }
}
