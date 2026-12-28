import Synchronization

/// What belongs to paths, worked out once for each, when it is first asked for. Used by several threads.
///
/// A thread that asks while another one is at it waits for its answer. For questions to the system that is faster
/// than asking twice, as the system lets only one thread at a time look at the same folder.
final class OnceMap<Value: Sendable>: Sendable {
    private final class Entry: Sendable { let value = Mutex<Value?>(nil) }
    private final class Shard: Sendable { let entries = Mutex<PathMap<Entry>>([:]) }

    private static var shardCount: Int { 32 }
    private let shards = (0..<shardCount).map { _ in Shard() }

    private func shard(of key: PathKey) -> Shard { shards[Int(key.fastHash >> 40) % Self.shardCount] }

    /// `make` may ask for other paths, as long as those do not ask for this one.
    func value(for path: String, _ make: () -> Value) -> Value {
        let key = PathKey(path)
        let entry = shard(of: key).entries.withLock { entries in
            if let known = entries[key] { return known }
            let entry = Entry()
            entries[key] = entry
            return entry
        }
        return entry.value.withLock { value in
            if let value { return value }
            let made = make()
            value = made
            return made
        }
    }

    /// Nothing if it was not asked for yet, or is still being worked out.
    func known(_ path: String) -> Value? {
        let key = PathKey(path)
        return shard(of: key).entries.withLock({ $0[key] })?.value.withLockIfAvailable { $0 } ?? nil
    }

    var all: [(path: String, value: Value)] {
        shards.flatMap { shard in
            shard.entries.withLock { $0.compactMap { key, entry in entry.value.withLock { $0 }.map { (key.path, $0) } } }
        }
    }
}
