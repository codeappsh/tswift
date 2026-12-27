import Testing
@testable import TSwift

/// Takes files for several threads in turn until all are gone.
private func takeAll(_ shares: FileShares, threads: [Int]) -> [Int: [Int]] {
    var taken: [Int: [Int]] = [:]
    var isDone = false
    while !isDone {
        isDone = true
        for thread in threads {
            guard let file = shares.next(for: thread) else { continue }
            taken[thread, default: []].append(file)
            isDone = false
        }
    }
    return taken
}

@Test func everyFileIsTakenOnce() {
    for (count, threads) in [(0, 3), (1, 4), (2, 6), (100, 1), (101, 7)] {
        let shares = FileShares((0..<count).map { ($0, $0 * 37 % 11) }, threads: threads)
        let taken = takeAll(shares, threads: Array(0..<threads))
        #expect(taken.values.joined().sorted() == Array(0..<count))
    }
}

@Test func neighborsGoToOneThread() {
    let taken = takeAll(FileShares((0..<8).map { ($0, 10) }, threads: 2), threads: [0, 1])
    #expect(taken == [0: [0, 1, 2, 3], 1: [4, 5, 6, 7]])
}

@Test func anIdleThreadTakesOverFromABusyOne() {
    // Nobody works for the second thread, so the first has to do all of it.
    let taken = takeAll(FileShares((0..<20).map { ($0, 5) }, threads: 2), threads: [0])
    #expect(taken[0]?.sorted() == Array(0..<20))
}

@Test func pathsAreKeys() {
    var map: PathMap<Int> = [:]
    let paths = (0..<500).map { "/folder/\($0 % 7)/file\($0).ts" }
    for (index, path) in paths.enumerated() { map[path] = index }
    #expect(map.count == 500)
    #expect(paths.enumerated().allSatisfy { map[$1] == $0 })
    // The same text, held in another way.
    #expect(map[String(paths[42].reversed().reversed())] == 42)
    #expect(map["/folder"] == nil)
}
