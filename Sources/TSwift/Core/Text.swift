/// A piece of text: a handle to a record of `[byte count][hash][UTF-8 bytes, zero padded]`.
///
/// Short text is interned for the life of the process, so equal names have equal handles and
/// symbol tables can hash and compare integers. Text longer than `internLimit` belongs to the
/// file that contains it (its handle is odd) and is compared by content.
struct Text: Hashable, Sendable {
    var raw: UInt32

    static let none = Text(raw: 0)
    /// Whether no other text has the same contents. Not so for long ones.
    @inline(__always) var isInterned: Bool { raw & 1 == 0 }
    static let internLimit = 128

    @inline(__always) init(raw: UInt32) { self.raw = raw }

    @inline(__always) var record: UInt32 { raw & ~1 }
    @inline(__always) var count: Int { Int(Heap.load(record, 0)) }
    @inline(__always) var hash: UInt32 { Heap.load(record, 1) }
    @inline(__always) var start: UInt { UInt(bitPattern: Heap.pointer(record)) &+ 8 }
    @inline(__always) var isEmpty: Bool { count == 0 }

    @inline(__always)
    subscript(_ index: Int) -> UInt8 { loadByte(start &+ UInt(bitPattern: index)) }

    var bytes: UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: UnsafeRawPointer(bitPattern: start), count: count)
    }

    var string: String { String(decoding: bytes, as: UTF8.self) }

    @inline(__always)
    static func == (a: Text, b: Text) -> Bool {
        a.raw == b.raw || (a.raw & b.raw & 1 != 0 && sameContents(a, b))
    }

    @inline(never)
    private static func sameContents(_ a: Text, _ b: Text) -> Bool {
        a.hash == b.hash && a.count == b.count && bytesEqual(a.start, b.start, a.count)
    }

    func hash(into hasher: inout Hasher) { hasher.combine(raw & 1 == 0 ? raw : hash) }

    func hasPrefix(_ prefix: StaticString) -> Bool {
        count >= prefix.utf8CodeUnitCount
            && bytesEqual(start, UInt(bitPattern: prefix.utf8Start), prefix.utf8CodeUnitCount)
    }

    static func == (a: Text, b: StaticString) -> Bool {
        a.count == b.utf8CodeUnitCount && a.hasPrefix(b)
    }

    static func != (a: Text, b: StaticString) -> Bool { !(a == b) }
}

enum TextHash {
    private static let k0: UInt64 = 0xa076_1d64_78bd_642f
    private static let k1: UInt64 = 0xe703_7ed1_a0b4_28db

    @inline(__always)
    static func mix(_ a: UInt64, _ b: UInt64) -> UInt64 {
        let product = a.multipliedFullWidth(by: b)
        return product.high ^ product.low
    }

    /// Hash of up to 16 bytes, already zero padded.
    @inline(__always)
    static func short(_ block: ByteBlock, _ count: Int) -> UInt32 {
        let words = unsafeBitCast(block, to: SIMD2<UInt64>.self)
        let h = mix(words[0] ^ k0, words[1] ^ k1 ^ UInt64(truncatingIfNeeded: count))
        return UInt32(truncatingIfNeeded: h ^ (h >> 32))
    }

    /// Hash of any text. The 16 bytes from `start` must be readable.
    static func of(_ start: UInt, _ count: Int) -> UInt32 {
        count <= 16 ? short(keepPrefix(loadBlock(start), count), count) : long(start, count)
    }

    static func long(_ start: UInt, _ count: Int) -> UInt32 {
        let state = wide(start, count)
        return UInt32(truncatingIfNeeded: state ^ (state >> 32))
    }

    /// Hash of more than 16 bytes, all of it.
    @inline(__always)
    static func wide(_ start: UInt, _ count: Int) -> UInt64 {
        var state = k0 ^ UInt64(truncatingIfNeeded: count)
        var at = start
        let end = start &+ UInt(bitPattern: count)
        while at &+ 16 < end {
            state = mix(loadWord(at) ^ state, loadWord(at &+ 8) ^ k1)
            at &+= 16
        }
        return mix(loadWord(end &- 16) ^ state, loadWord(end &- 8) ^ k0)
    }
}

/// Keeps the first `count` bytes of a block and zeroes the rest.
@inline(__always)
func keepPrefix(_ block: ByteBlock, _ count: Int) -> ByteBlock {
    let ramp = ByteBlock(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15)
    return block & lessThan(ramp, UInt8(truncatingIfNeeded: count))
}
