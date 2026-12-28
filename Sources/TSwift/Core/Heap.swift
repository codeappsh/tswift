import Darwin

/// Every syntax node, list and piece of text lives in one reserved address range.
///
/// A handle is a 32-bit count of 4-byte units from the start of that range. The start is a
/// compile-time constant, so following a handle costs the same as following a pointer while
/// taking half the space and needing no reference counting. Handle 0 means "nothing"; it points
/// at a read-only page of zeros, so reading a field of nothing gives nothing.
enum Heap {
    static let base: UInt = 0x1000_0000_0000
    static let reservedBytes: UInt = 16 << 30
    static let pageBytes: UInt = 16 << 10
    /// From here on, the heap has nothing but symbols that checkers made.
    static let checkerSymbols: UInt32 = 3 << 30

    @inline(__always)
    static func pointer(_ handle: UInt32) -> UnsafeMutableRawPointer {
        UnsafeMutableRawPointer(UnsafeMutablePointer<UInt32>(bitPattern: base).unsafelyUnwrapped + Int(handle))
    }

    @inline(__always)
    static func handle(_ address: UInt) -> UInt32 {
        UInt32(truncatingIfNeeded: (address &- base) >> 2)
    }

    @inline(__always)
    static func load(_ handle: UInt32, _ slot: Int) -> UInt32 {
        UnsafePointer<UInt32>(bitPattern: base).unsafelyUnwrapped[Int(handle) &+ slot]
    }

    @inline(__always)
    static func store(_ handle: UInt32, _ slot: Int, _ value: UInt32) {
        UnsafeMutablePointer<UInt32>(bitPattern: base).unsafelyUnwrapped[Int(handle) &+ slot] = value
    }
}
