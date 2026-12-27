import Darwin

/// Files on their way from disk to tree. A few threads read while the others parse what is ready.
/// The thread that parsed a file also binds it, while the tree is still in its cache.
final class ParsingJob: @unchecked Sendable {
    /// Reading takes files in small groups, so threads rarely meet at the lock.
    private static let groupSize = 8

    private let paths: [String]
    private let readerLimit: Int
    private let binds: Bool
    private let results: UnsafeMutablePointer<SourceFile?>

    private var mutex = pthread_mutex_t()
    private var changed = pthread_cond_t()
    // Guarded by the mutex.
    private var nextToRead = 0
    private var readers = 0
    private var ready: [(index: Int, source: SourceText)] = []
    private var waiting = 0

    init(_ paths: [String], readerLimit: Int, binds: Bool) {
        self.paths = paths
        self.readerLimit = readerLimit
        self.binds = binds
        results = .allocate(capacity: paths.count)
        results.initialize(repeating: nil, count: paths.count)
        ready.reserveCapacity(paths.count)
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&changed, nil)
    }

    deinit {
        results.deinitialize(count: paths.count)
        results.deallocate()
        pthread_mutex_destroy(&mutex)
        pthread_cond_destroy(&changed)
    }

    private enum Step {
        case read(Range<Int>)
        case parse(Int, SourceText)
        case stop
    }

    /// The work of one thread, until all files are done.
    func run() {
        let cache = TextCache()
        defer { cache.deallocate() }
        while true {
            switch next() {
            case .read(let range): read(range)
            case .parse(let index, let source): parse(index, source, cache)
            case .stop: return
            }
        }
    }

    /// Reading comes first: it is what everything else waits for.
    private func next() -> Step {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        while true {
            if nextToRead < paths.count, readers < readerLimit {
                let range = nextToRead..<min(nextToRead + Self.groupSize, paths.count)
                nextToRead = range.upperBound
                readers += 1
                return .read(range)
            }
            if let file = ready.popLast() { return .parse(file.index, file.source) }
            if nextToRead == paths.count, readers == 0 { return .stop }
            waiting += 1
            pthread_cond_wait(&changed, &mutex)
            waiting -= 1
        }
    }

    private func read(_ range: Range<Int>) {
        let sources = range.compactMap { index in SourceText(path: paths[index]).map { (index, $0) } }
        pthread_mutex_lock(&mutex)
        for (index, source) in sources { ready.append((index, source)) }
        readers -= 1
        let wake = waiting > 0
        pthread_mutex_unlock(&mutex)
        if wake { pthread_cond_broadcast(&changed) }
    }

    /// Every file has its own slot, so results need no lock.
    private func parse(_ index: Int, _ source: SourceText, _ cache: TextCache) {
        let file = SourceFile.parse(source, options: ParseOptions(fileName: paths[index]),
                                    scriptKind: ParseOptions.scriptKind(of: paths[index]), cache: cache)
        if binds { Binder.bind(file, cache: cache) }
        results[index] = file
    }

    func takeResults() -> [SourceFile?] {
        Array(UnsafeBufferPointer(start: results, count: paths.count))
    }
}
