import Darwin

/// The checker that runs on this thread, for what is too far from it to be handed one.
extension Checker {
    private static let key: pthread_key_t = {
        var key = pthread_key_t()
        let status = pthread_key_create(&key, nil)
        precondition(status == 0, "TSwift could not reserve thread storage")
        return key
    }()

    static var current: Checker {
        guard let checker = pthread_getspecific(key) else { fatalError("No checker is running on this thread") }
        return Unmanaged<Checker>.fromOpaque(checker).takeUnretainedValue()
    }

    /// Runs `body` with this as the thread's checker, whose types, lists and maps go into its own arena.
    func run<Result>(_ body: () throws -> Result) rethrows -> Result {
        let previous = pthread_getspecific(Self.key)
        pthread_setspecific(Self.key, Unmanaged.passUnretained(self).toOpaque())
        defer { pthread_setspecific(Self.key, previous) }
        return try CurrentArena.with(arena, body)
    }
}
