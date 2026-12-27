/// Parses, and if asked binds, many files at once.
enum ParallelParser {
    /// How many threads may read files at a time. Opening files is most of the work, and macOS gets
    /// slower at it with more: 14,000 files took 147 ms with 1 thread, 80 with 4 and 126 with 8 (M5).
    nonisolated(unsafe) static var readerLimit = 4

    static var defaultThreadCount: Int { WorkerThreads.coreCount }

    /// Files that cannot be read are left out as nil.
    static func parse(_ paths: [String], threads: Int = defaultThreadCount, binds: Bool = false) -> [SourceFile?] {
        let job = ParsingJob(paths, readerLimit: readerLimit, binds: binds)
        WorkerThreads.run(min(threads, paths.count)) { _ in job.run() }
        return job.takeResults()
    }
}
