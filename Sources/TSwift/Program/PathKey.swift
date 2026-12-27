/// A path as a key of dictionaries and sets. Swift hashes strings so that nobody can make them collide on
/// purpose, which takes several times as long. Paths of files that exist need no such care.
struct PathKey: Hashable, Sendable {
    let path: String
    /// Worked out once, by the thread that makes the key. Others may be waiting while it is looked up.
    let fastHash: UInt64

    init(_ path: String) {
        self.path = path
        fastHash = Self.hash(path)
    }

    /// For a path whose hash is known already.
    init(_ path: String, fastHash: UInt64) { (self.path, self.fastHash) = (path, fastHash) }

    static func == (a: Self, b: Self) -> Bool { a.fastHash == b.fastHash && a.path == b.path }
    func hash(into hasher: inout Hasher) { hasher.combine(fastHash) }
    /// What collections call. It leaves out the hasher.
    func _rawHashValue(seed: Int) -> Int { Int(truncatingIfNeeded: fastHash) ^ seed }

    private static func hash(_ path: String) -> UInt64 {
        path.utf8.withContiguousStorageIfAvailable { Self.hash(UnsafeRawBufferPointer($0)) } ?? UInt64(bitPattern: Int64(path.hashValue))
    }

    private static func hash(_ bytes: UnsafeRawBufferPointer) -> UInt64 {
        var state = UInt64(truncatingIfNeeded: bytes.count) ^ 0xa076_1d64_78bd_642f
        var at = 0
        while at &+ 8 <= bytes.count {
            state = TextHash.mix(bytes.loadUnaligned(fromByteOffset: at, as: UInt64.self) ^ state, 0xe703_7ed1_a0b4_28db)
            at &+= 8
        }
        var rest: UInt64 = 0
        while at < bytes.count {
            rest = rest << 8 | UInt64(bytes[at])
            at &+= 1
        }
        return TextHash.mix(rest ^ state, 0x8ebc_6af0_9c88_c6e3)
    }
}

typealias PathMap<Value> = [PathKey: Value]

extension Dictionary where Key == PathKey {
    @inline(__always)
    subscript(_ path: String) -> Value? {
        get { self[PathKey(path)] }
        set { self[PathKey(path)] = newValue }
    }
}
