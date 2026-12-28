import Darwin

/// Threads for a job that all of them do together.
enum WorkerThreads {
    /// Deeply nested code needs a deep stack. Only the pages that are used take memory.
    private static let stackBytes = 256 << 20

    private static let largeTextSize = 40_000_000

    static let coreCount = max(1, number("hw.activecpu"))

    /// What `body` makes of each number below `count`, worked out in runs of 32 numbers.
    static func map<Value>(_ count: Int, threads: Int, _ body: @escaping (Int) -> Value) -> [Value] {
        let runLength = 32
        let runs = (count + runLength - 1) / runLength
        if threads <= 1 || runs <= 1 { return (0..<count).map(body) }
        var (lock, next) = (os_unfair_lock_s(), 0)
        var results = [[Value]](repeating: [], count: runs)
        withUnsafeMutablePointer(to: &lock) { lock in
            withUnsafeMutablePointer(to: &next) { next in
                results.withUnsafeMutableBufferPointer { results in
                    let results = results
                    run(min(threads, runs)) { _ in
                        while true {
                            os_unfair_lock_lock(lock)
                            let run = next.pointee
                            next.pointee += 1
                            os_unfair_lock_unlock(lock)
                            if run >= runs { return }
                            results[run] = (run * runLength..<min((run + 1) * runLength, count)).map(body)
                        }
                    }
                }
            }
        }
        return Array(results.joined())
    }

    /// What macOS goes by to give threads a fast core. The command-line tool raises it, as somebody waits for the result:
    /// that made first runs 3 to 12% faster on nine of ten projects. An app has windows to draw too.
    nonisolated(unsafe) static var priority = QOS_CLASS_USER_INITIATED

    /// How many checkers to use on `threads` threads. Each works out many of the same types again, so the last ones
    /// take memory and hardly save time: use the fast cores and a third of the others. In very large programs, going by
    /// the text to check, the checkers on slow cores made it slower and took a fifth more memory.
    static func checkerCount(_ threads: Int, textSize: Int) -> Int {
        let fast = number("hw.perflevel0.logicalcpu")
        guard fast > 0, threads > fast else { return threads }
        if textSize > largeTextSize { return fast }
        return fast + (threads - fast + 2) / 3
    }

    /// What the system says about the hardware, 0 if it does not know.
    private static func number(_ name: String) -> Int {
        var number: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname(name, &number, &size, nil, 0)
        return Int(number)
    }

    private final class Job {
        let body: () -> Void
        init(_ body: @escaping () -> Void) { self.body = body }
    }

    private static func start(_ job: Job) -> pthread_t {
        var attributes = pthread_attr_t()
        pthread_attr_init(&attributes)
        pthread_attr_setstacksize(&attributes, stackBytes)
        pthread_attr_set_qos_class_np(&attributes, priority, 0)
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
