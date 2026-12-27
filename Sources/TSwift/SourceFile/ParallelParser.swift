import Darwin
import Synchronization

/// Parses many files at once.
enum ParallelParser {
    /// Deeply nested code needs a deep stack. Only the pages that are used take memory.
    private static let stackBytes = 256 << 20

    static var defaultThreadCount: Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.activecpu", &count, &size, nil, 0)
        return max(1, Int(count))
    }

    /// Runs `work` for every index below `count`. Each thread takes the next index when it is ready
    /// for more, so slower cores do not hold up the rest.
    static func run(count: Int, threads: Int, _ work: @escaping @Sendable (Int, TextCache) -> Void) {
        let job = Job(count: count, work: work)
        let handles = (0..<max(1, min(threads, count))).map { _ in start(job) }
        for handle in handles { pthread_join(handle, nil) }
    }

    private final class Job: Sendable {
        let next = Atomic<Int>(0)
        let count: Int
        let work: @Sendable (Int, TextCache) -> Void

        init(count: Int, work: @escaping @Sendable (Int, TextCache) -> Void) {
            self.count = count
            self.work = work
        }

        func run() {
            let cache = TextCache()
            defer { cache.deallocate() }
            while true {
                let index = next.wrappingAdd(1, ordering: .relaxed).oldValue
                if index >= count { return }
                work(index, cache)
            }
        }
    }

    private static func start(_ job: Job) -> pthread_t {
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        pthread_attr_setstacksize(&attributes, stackBytes)
        pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INITIATED, 0)
        defer { pthread_attr_destroy(&attributes) }
        var handle: pthread_t?
        let status = pthread_create(&handle, &attributes, { argument in
            Unmanaged<Job>.fromOpaque(argument).takeRetainedValue().run()
            return nil
        }, Unmanaged.passRetained(job).toOpaque())
        precondition(status == 0, "Could not start a parser thread")
        return handle!
    }

    /// Files that cannot be read are left out as nil.
    static func parse(_ paths: [String], threads: Int = defaultThreadCount) -> [SourceFile?] {
        let results = Results(count: paths.count)
        run(count: paths.count, threads: threads) { index, cache in
            guard let source = SourceText(path: paths[index]) else { return }
            let options = ParseOptions(fileName: paths[index])
            results.slots[index] = SourceFile.parse(source, options: options, scriptKind: ParseOptions.scriptKind(of: paths[index]), cache: cache)
        }
        return Array(UnsafeBufferPointer(start: results.slots, count: paths.count))
    }

    /// Every thread writes only its own slots.
    private final class Results: @unchecked Sendable {
        let slots: UnsafeMutablePointer<SourceFile?>
        private let count: Int
        init(count: Int) {
            self.count = count
            slots = .allocate(capacity: count)
            slots.initialize(repeating: nil, count: count)
        }
        deinit {
            slots.deinitialize(count: count)
            slots.deallocate()
        }
    }
}
