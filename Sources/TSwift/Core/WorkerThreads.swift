import Darwin

/// Threads for a job that all of them do together.
enum WorkerThreads {
    /// Deeply nested code needs a deep stack. Only the pages that are used take memory.
    private static let stackBytes = 256 << 20

    static let coreCount: Int = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.activecpu", &count, &size, nil, 0)
        return max(1, Int(count))
    }()

    private final class Job {
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
    }

    private static func start(_ job: Job) -> pthread_t {
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        pthread_attr_setstacksize(&attributes, stackBytes)
        pthread_attr_set_qos_class_np(&attributes, QOS_CLASS_USER_INITIATED, 0)
        defer { pthread_attr_destroy(&attributes) }
        var handle: pthread_t?
        let status = pthread_create(&handle, &attributes, { argument in
            Unmanaged<Job>.fromOpaque(argument).takeRetainedValue().body()
            return nil
        }, Unmanaged.passRetained(job).toOpaque())
        precondition(status == 0, "TSwift could not start a thread")
        return handle!
    }

    /// Runs `body` on `count` threads at once, and returns when all are done. It is given the number of its thread.
    static func run(_ count: Int, _ body: @escaping (Int) -> Void) {
        let handles = (0..<max(1, count)).map { index in start(Job { body(index) }) }
        for handle in handles { pthread_join(handle, nil) }
    }
}
