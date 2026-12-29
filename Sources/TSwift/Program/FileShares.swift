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
/// Parts of files that are too long for one thread come before the rest, as everybody can help with them.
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
        /// What is left of the files that the thread keeps to itself, the next one last.
        var kept: [File] = []
        /// The package that the thread is at.
        var package: Int?
    }

    private struct State {
        /// The next one last.
        var parts: [Int]
        var shares: [Share]
    }

    /// All but those that a thread keeps to itself.
    private let files: [Int]
    /// How much text comes before each file, and in the end all of it.
    private let sizes: [Int]
    private let state: Mutex<State>

    /// - Parameter parts: The numbers of parts of files.
    init(_ all: [File], parts: [Int] = [], threads: Int) {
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
        state = Mutex(State(parts: parts.reversed(), shares: shares))
    }

    /// The files that each thread keeps to itself, and the rest. They go to the thread that gets their neighbors, but nobody
    /// gets more than an average share, half of it from the top, as nobody else can help with them.
    /// The longest packages come first: one of them can take longer than everything else that is left.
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
        for thread in room.indices { room[thread] += total / threads / 2 }
        var sizes: [Int: Int] = [:]
        for file in others { if let package = file.package { sizes[package, default: 0] += file.size + 1 } }
        /// 0 for files from the top, which come after all packages.
        func size(of file: File) -> Int { file.package.map { sizes[$0] ?? 0 } ?? 0 }
        var owners: [Int: Int?] = [:]
        let rest = distribute(others) { file, thread in
            guard let package = file.package else { return nil }
            if let owner = owners[package] { return owner }
            let owner = take(sizes[package]!, thread)
            owners[package] = .some(owner)
            return owner
        }
        for thread in kept.indices {
            let bySize = kept[thread].enumerated().sorted { first, second in
                let (one, other) = (size(of: first.element), size(of: second.element))
                return one == other ? first.offset < second.offset : one > other
            }
            kept[thread] = bySize.map(\.element)
        }
        return (kept, rest)
    }

    /// The next file for a thread, nothing if all are taken.
    func next(for thread: Int) -> Int? {
        state.withLock { state in
            if let part = state.parts.popLast() { return part }
            if let file = Self.nextKept(for: thread, &state.shares) { return file.index }
            if state.shares[thread].start == state.shares[thread].end, !takeOver(for: thread, &state.shares) {
                Self.takeOverPackage(for: thread, &state.shares)
                return Self.nextKept(for: thread, &state.shares)?.index
            }
            let place = state.shares[thread].start
            state.shares[thread].start += 1
            return files[place]
        }
    }

    private static func nextKept(for thread: Int, _ shares: inout [Share]) -> File? {
        guard let file = shares[thread].kept.popLast() else { return nil }
        shares[thread].package = file.package
        return file
    }

    /// Takes over all of the longest package that nobody has started on, when nothing else is left.
    private static func takeOverPackage(for thread: Int, _ shares: inout [Share]) {
        var longest: (owner: Int, package: Int, size: Int)?
        for (owner, share) in shares.enumerated() {
            var sizes: [Int: Int] = [:]
            for file in share.kept { if let package = file.package, package != share.package { sizes[package, default: 0] += file.size + 1 } }
            for (package, size) in sizes where (size, -package) > (longest?.size ?? 0, -(longest?.package ?? 0)) { longest = (owner, package, size) }
        }
        guard let longest else { return }
        shares[thread].kept = shares[longest.owner].kept.filter { $0.package == longest.package }
        shares[longest.owner].kept.removeAll { $0.package == longest.package }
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
