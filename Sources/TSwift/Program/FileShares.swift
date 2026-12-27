import Synchronization

/// Divides the files of a program among the threads that check them.
///
/// Every thread has a checker of its own, which must work out for itself each type that its files use. So files
/// that use the same types should go to the same thread. Those are mostly neighbors, as files come right after what
/// they import. Each thread gets a run of neighbors, and one that is done early takes over half of what is left of
/// the longest run.
final class FileShares: Sendable {
    /// Files that nobody has started on: some neighbors in `files`.
    private struct Share {
        var start: Int
        var end: Int
    }

    private let files: [Int]
    /// How much text comes before each file, and in the end all of it.
    private let sizes: [Int]
    private let shares: Mutex<[Share]>

    /// - Parameter files: The numbers of the files to check, and how long each is.
    init(_ files: [(index: Int, size: Int)], threads: Int) {
        self.files = files.map(\.index)
        var sizes = [0]
        for file in files { sizes.append(sizes.last! + file.size + 1) }
        self.sizes = sizes
        var shares: [Share] = []
        for thread in 1...threads {
            let start = shares.last?.end ?? 0
            let end = thread == threads ? files.count : Self.place(of: sizes.last! * thread / threads, in: sizes, start, files.count)
            shares.append(Share(start: start, end: end))
        }
        self.shares = Mutex(shares)
    }

    /// The next file for a thread, nothing if all are taken.
    func next(for thread: Int) -> Int? {
        shares.withLock { shares in
            if shares[thread].start == shares[thread].end, !takeOver(for: thread, &shares) { return nil }
            defer { shares[thread].start += 1 }
            return files[shares[thread].start]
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
