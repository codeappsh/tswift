import Darwin

/// Finishes work in a copy of this process, so that nobody has to wait for it.
///
/// A copy shares all memory with the original until one of them writes to it, which makes it the cheapest way
/// to save what is in memory while the original ends.
enum BackgroundCopy {
    /// Swift hides `fork`, as a copy has only the thread that made it. That is enough here: all others have ended.
    private static let fork: (@convention(c) () -> pid_t)? = {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), "fork").map { unsafeBitCast($0, to: (@convention(c) () -> pid_t).self) }
    }()

    /// Runs `body` in the copy, or right here if there cannot be one. No other thread may be running.
    static func run(_ body: () -> Void) {
        fflush(nil)
        guard let process = fork?(), process >= 0 else { return body() }
        if process > 0 { return }
        // Whoever reads the output waits until nobody can write to it any more.
        let nothing = open("/dev/null", O_RDWR)
        for stream: Int32 in 0...2 { dup2(nothing, stream) }
        setsid()
        setpriority(PRIO_PROCESS, 0, 10)
        body()
        _exit(0)
    }
}
