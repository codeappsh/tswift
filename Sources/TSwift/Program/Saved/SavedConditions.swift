import Synchronization

/// The conditions in a saved file.
struct SavedConditions: Sendable {
    let reader: SavedReader
    let start: Int
    let count: Int

    subscript(_ index: Int) -> SavedCondition {
        let at = start + index * SavedLayout.conditionWords
        let stamp = FileStamp(
            kind: reader.word(at + 3), changed: reader.long(at + 4), size: reader.long(at + 6), number: reader.long(at + 8))
        return SavedCondition(SavedCondition.Rule(rawValue: reader.word(at)).unsafelyUnwrapped, reader.string(at + 1), stamp,
                              contents: reader.long(at + 10))
    }

    var all: [SavedCondition] { (0..<count).map { self[$0] } }

    private final class Progress: Sendable {
        let next = Atomic(0)
        let isStopped = Atomic(false)
        let broken = Mutex<[SavedCondition]>([])
    }

    /// The conditions that do not hold any more. One is enough with `stopsAtFirst`.
    func broken(threads: Int, stopsAtFirst: Bool = false) -> [SavedCondition] {
        let progress = Progress()
        // More threads only wait for each other in the system.
        WorkerThreads.run(min(threads, 4)) { _ in
            while !progress.isStopped.load(ordering: .relaxed) {
                let start = progress.next.wrappingAdd(64, ordering: .relaxed).oldValue
                if start >= count { return }
                for index in start..<min(start + 64, count) {
                    let condition = self[index]
                    if condition.holds { continue }
                    progress.broken.withLock { $0.append(condition) }
                    if stopsAtFirst { return progress.isStopped.store(true, ordering: .relaxed) }
                }
            }
        }
        return progress.broken.withLock { $0 }
    }
}
