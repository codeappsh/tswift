import Darwin

/// Parses, and if asked binds, many files at once.
enum ParallelParser {
    /// Deeply nested code needs a deep stack. Only the pages that are used take memory.
    private static let stackBytes = 256 << 20

    /// How many threads may read files at a time. Opening files is most of the work, and macOS gets
    /// slower at it with more: 14,000 files took 147 ms with 1 thread, 80 with 4 and 126 with 8 (M5).
    nonisolated(unsafe) static var readerLimit = 4

    static var defaultThreadCount: Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.activecpu", &count, &size, nil, 0)
        return max(1, Int(count))
    }

    private static func start(_ job: ParsingJob) -> pthread_t {
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        pthread_attr_setstacksize(&attributes, stackBytes)
        pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INITIATED, 0)
        defer { pthread_attr_destroy(&attributes) }
        var handle: pthread_t?
        let status = pthread_create(&handle, &attributes, { argument in
            Unmanaged<ParsingJob>.fromOpaque(argument).takeRetainedValue().run()
            return nil
        }, Unmanaged.passRetained(job).toOpaque())
        precondition(status == 0, "Could not start a parser thread")
        return handle!
    }

    /// Files that cannot be read are left out as nil.
    static func parse(_ paths: [String], threads: Int = defaultThreadCount, binds: Bool = false) -> [SourceFile?] {
        let job = ParsingJob(paths, readerLimit: readerLimit, binds: binds)
        let handles = (0..<max(1, min(threads, paths.count))).map { _ in start(job) }
        for handle in handles { pthread_join(handle, nil) }
        return job.takeResults()
    }
}
