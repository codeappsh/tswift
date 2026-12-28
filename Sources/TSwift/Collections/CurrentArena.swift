import Darwin

/// The arena of the checker that runs on this thread. Lists and maps grow in it.
///
/// Passing the arena to everything that may add to a list would touch most of the checker. Only the
/// slow path, where a list is out of room, looks it up.
enum CurrentArena {
    private static let key: pthread_key_t = {
        var key = pthread_key_t()
        let status = pthread_key_create(&key, nil)
        precondition(status == 0, "TSwift could not reserve thread storage")
        return key
    }()

    /// Makes `arena` this thread's arena while `body` runs.
    static func with<Result>(_ arena: UnsafeMutablePointer<Arena>, _ body: () throws -> Result) rethrows -> Result {
        let previous = pthread_getspecific(key)
        pthread_setspecific(key, arena)
        defer { pthread_setspecific(key, previous) }
        return try body()
    }

    /// Makes a table that all checkers share. Its memory is never handed back, unlike that of a checker.
    static func shared<Result>(_ body: () -> Result) -> Result {
        var arena = Arena()
        return withUnsafeMutablePointer(to: &arena) { with($0, body) }
    }

    /// The handle of `slots` fresh slots with undefined contents.
    @inline(never)
    static func allocate(slots: Int) -> UInt32 {
        guard let arena = pthread_getspecific(key) else { fatalError("No checker is running on this thread") }
        return Heap.handle(arena.assumingMemoryBound(to: Arena.self).pointee.allocate(slots &* 4))
    }

    /// Like `allocate`, but looks first at what `reuseShort` took back.
    @inline(never)
    static func allocateShort(slots: Int) -> UInt32 { use { $0.allocateShort(slots: slots) } }

    /// Lets others use slots of this checker that nothing refers to any more.
    @inline(never)
    static func reuseShort(_ handle: UInt32, slots: Int) { use { $0.reuseShort(handle, slots: slots) } }

    /// For what takes an arena of its own accord.
    static func use<Result>(_ body: (inout Arena) -> Result) -> Result {
        guard let arena = pthread_getspecific(key) else { fatalError("No checker is running on this thread") }
        return body(&arena.assumingMemoryBound(to: Arena.self).pointee)
    }

    static func allocateZeroed(slots: Int) -> UInt32 {
        let handle = allocate(slots: slots)
        Heap.pointer(handle).initializeMemory(as: UInt32.self, repeating: 0, count: slots)
        return handle
    }
}
