import Synchronization

/// Divides the files of a program among the threads that check them.
///
/// Every thread has a checker of its own, which must work out for itself each type that its files use. So files
/// that use the same types should go to the same thread. Those are mostly neighbors, as files come right after what
/// they import. Each thread gets a run of neighbors, and one that is done early takes over half of what is left of
/// the longest run.
///
/// The files at the top of the program are different. They need the types of nearly everything, which can take a second to
/// work out, and hardly any time after that. So their threads start with them, and no other takes them over. In one
/// project, six threads that each took one of them over made the whole check half as long again.
///
/// The same goes for the declaration files of a package, where those are checked. In NestJS, eight of ten threads took one of
/// Mongoose's each, and all eight worked out the same types for 80 ms.
///
/// Parts of files that are too long for one thread come before the rest, as everybody can help with them. But they only start
/// when it is decided who helps, since they say little about that.
///
/// Some threads only help, once the others have shown that it pays: see `isWorthHelping`.
final class FileShares: Sendable {
    struct File {
        /// Its number, or that of the part of it.
        let index: Int
        /// How long its text is.
        let size: Int
        /// Whether it imports most of the program, or is imported by a file that does.
        var isAtTop = false
        /// The same for all declaration files of a package.
        var package: Int?
    }

    /// Files that nobody has started on: some neighbors in `files`.
    private struct Share {
        var start: Int
        var end: Int
        /// What is left of the files that no other thread takes over, the next one last.
        var kept: [File] = []
        /// How long the file is that the thread works on.
        var current = 0
    }

    private struct State {
        /// The next one last.
        var parts: [Int]
        var shares: [Share]
        var done = 0
        var isWorthHelping: Bool?
    }

    /// How much text is checked before it is decided whether to help, and how soon that must be. In most projects it takes
    /// 5 to 35 milliseconds. In some, every file needs types that take hundreds of them to work out, and as each checker
    /// has to do that for itself, more of them make it slower.
    private static let trialSize = 1_000_000
    static let trialTime = Duration.milliseconds(50)
    private let trialTime: Duration

    /// All but those that a thread keeps to itself.
    private let files: [Int]
    private let start = ContinuousClock.now
    /// How much text comes before each file, and in the end all of it.
    private let sizes: [Int]
    private let state: Mutex<State>
    /// Those after them only help.
    private let threads: Int

    /// - Parameters:
    ///   - parts: The numbers of parts of files.
    ///   - helpers: How many threads there are besides those that get a share, with the numbers after theirs.
    init(_ all: [File], parts: [Int] = [], threads: Int, helpers: Int = 0, trialTime: Duration = trialTime) {
        self.trialTime = trialTime
        self.threads = threads
        let (kept, others) = Self.separateKept(all, threads: threads)
        files = others.map(\.index)
        var sizes = [0]
        for file in others { sizes.append(sizes.last! + file.size + 1) }
        self.sizes = sizes
        var shares: [Share] = []
        for thread in 1...threads {
            let start = shares.last?.end ?? 0
            let end = thread == threads ? files.count : Self.place(of: sizes.last! * thread / threads, in: sizes, start, files.count)
            shares.append(Share(start: start, end: end, kept: kept[thread - 1].reversed()))
        }
        shares += Array(repeating: Share(start: files.count, end: files.count), count: helpers)
        state = Mutex(State(parts: parts.reversed(), shares: shares))
    }

    /// The files that each thread keeps to itself, and the rest. They go to the thread that gets their neighbors, but nobody
    /// gets more than half of an average share, as nobody else can help with them.
    private static func separateKept(_ all: [File], threads: Int) -> (kept: [[File]], others: [File]) {
        var kept = [[File]](repeating: [], count: threads)
        if threads == 1 { return (kept, all) }
        let total = all.reduce(0) { $0 + $1.size + 1 }
        var room = Array(repeating: total / threads / 2, count: threads)

        /// Leaves the files that belong to nobody.
        func distribute(_ files: [File], _ owner: (File, _ thread: Int) -> Int?) -> [File] {
            var before = 0
            return files.filter { file in
                let thread = before * threads / total
                before += file.size + 1
                guard let owner = owner(file, thread) else { return true }
                kept[owner].append(file)
                return false
            }
        }
        func take(_ size: Int, _ thread: Int) -> Int? {
            if size > room[thread] { return nil }
            room[thread] -= size
            return thread
        }

        let others = distribute(all) { file, thread in file.isAtTop ? take(file.size + 1, thread) : nil }
        var sizes: [Int: Int] = [:]
        for file in others { if let package = file.package { sizes[package, default: 0] += file.size + 1 } }
        var owners: [Int: Int?] = [:]
        let rest = distribute(others) { file, thread in
            guard let package = file.package else { return nil }
            if let owner = owners[package] { return owner }
            let owner = take(sizes[package]!, thread)
            owners[package] = .some(owner)
            return owner
        }
        return (kept, rest)
    }

    /// The next file for a thread, nothing if all are taken.
    func next(for thread: Int) -> Int? {
        state.withLock { state in
            state.done += state.shares[thread].current
            state.shares[thread].current = 0
            if state.isWorthHelping == nil, state.done >= Self.trialSize {
                let isWorthIt = sizes.last! > 2 * state.done && ContinuousClock.now - start < trialTime
                state.isWorthHelping = isWorthIt
                if isWorthIt { shareWithHelpers(&state.shares) }
            }
            if state.isWorthHelping != nil, let part = state.parts.popLast() { return part }
            if let file = state.shares[thread].kept.popLast() {
                state.shares[thread].current = file.size
                return file.index
            }
            if state.shares[thread].start == state.shares[thread].end, !takeOver(for: thread, &state.shares) { return state.parts.popLast() }
            let place = state.shares[thread].start
            state.shares[thread].start += 1
            state.shares[thread].current = sizes[place + 1] - sizes[place]
            return files[place]
        }
    }

    /// Whether more threads would make it faster, nothing if that is not known yet.
    var isWorthHelping: Bool? { state.withLock { $0.isWorthHelping } }

    /// Divides what is left of each run evenly among its thread and some helpers, more of them for longer runs.
    private func shareWithHelpers(_ shares: inout [Share]) {
        func size(_ share: Share) -> Int { sizes[share.end] - sizes[share.start] }
        var helpers = [[Int]](repeating: [], count: threads)
        for helper in threads..<shares.count {
            let longest = helpers.indices.max { size(shares[$0]) / (helpers[$0].count + 1) < size(shares[$1]) / (helpers[$1].count + 1) }!
            helpers[longest].append(helper)
        }
        for (thread, helpers) in helpers.enumerated() {
            let (whole, length) = (shares[thread], size(shares[thread]))
            for (index, helper) in helpers.enumerated() {
                let start = Self.place(of: sizes[whole.start] + length * (index + 1) / (helpers.count + 1), in: sizes, whole.start, whole.end)
                shares[helper].start = start
                shares[helper].end = whole.end
                shares[index == 0 ? thread : helpers[index - 1]].end = start
            }
        }
    }

    private func takeOver(for thread: Int, _ shares: inout [Share]) -> Bool {
        func size(_ share: Share) -> Int { sizes[share.end] - sizes[share.start] }
        let longest = shares.indices.max { size(shares[$0]) < size(shares[$1]) }!
        let share = shares[longest]
        guard share.start < share.end else { return false }
        let middle = min(Self.place(of: sizes[share.start] + size(share) / 2, in: sizes, share.start, share.end), share.end - 1)
        shares[thread] = Share(start: middle, end: share.end)
        shares[longest].end = middle
        return true
    }

    /// The first file from `start` on that has this much text before it.
    private static func place(of size: Int, in sizes: [Int], _ start: Int, _ end: Int) -> Int {
        var (low, high) = (start, end)
        while low < high {
            let middle = (low + high) / 2
            if sizes[middle] < size { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
