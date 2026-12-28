import Darwin

/// Work for several threads, where each piece can bring in more.
final class WorkQueue<Item>: @unchecked Sendable {
    private var mutex = pthread_mutex_t()
    private var changed = pthread_cond_t()
    // Guarded by the mutex.
    private var waiting: [Item]
    private var idleThreads = 0
    private var busyThreads = 0

    init(_ items: [Item]) {
        waiting = items
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&changed, nil)
    }

    deinit {
        pthread_mutex_destroy(&mutex)
        pthread_cond_destroy(&changed)
    }

    // MARK: Before there are several threads

    var count: Int { waiting.count }
    func takeWaiting() -> Item? { waiting.popLast() }
    func add(_ items: [Item]) { waiting += items }

    // MARK: On each of the threads

    /// Takes one piece after the other, until there are none left and no thread can bring in more.
    func work(_ body: (Item) -> [Item]) {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        while true {
            if let item = waiting.popLast() {
                busyThreads += 1
                pthread_mutex_unlock(&mutex)
                let more = body(item)
                pthread_mutex_lock(&mutex)
                busyThreads -= 1
                waiting += more
                // This thread takes one of them itself.
                if idleThreads > 0, more.count > 1 { pthread_cond_broadcast(&changed) }
            } else if busyThreads == 0 {
                pthread_cond_broadcast(&changed)
                return
            } else {
                idleThreads += 1
                pthread_cond_wait(&changed, &mutex)
                idleThreads -= 1
            }
        }
    }
}
