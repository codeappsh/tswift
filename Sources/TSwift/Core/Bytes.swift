import _Builtin_intrinsics.arm.neon

typealias ByteBlock = SIMD16<UInt8>

/// Small wrappers over NEON. Swift's own SIMD comparisons compile to per-lane loops here, so the
/// scanner uses the intrinsics directly.
@inline(__always)
func loadBlock(_ address: UInt) -> ByteBlock {
    UnsafeRawPointer(bitPattern: address).unsafelyUnwrapped.loadUnaligned(as: ByteBlock.self)
}

@inline(__always)
func loadByte(_ address: UInt) -> UInt8 {
    UnsafeRawPointer(bitPattern: address).unsafelyUnwrapped.load(as: UInt8.self)
}

@inline(__always)
func loadWord(_ address: UInt) -> UInt64 {
    UnsafeRawPointer(bitPattern: address).unsafelyUnwrapped.loadUnaligned(as: UInt64.self)
}

/// Squeezes a per-byte mask (0x00 or 0xFF) to four bits per byte, lowest byte first.
@inline(__always)
func nibbles(_ mask: ByteBlock) -> UInt64 {
    let wide = unsafeBitCast(mask, to: SIMD8<UInt16>.self) &>> 4
    return unsafeBitCast(SIMD8<UInt8>(truncatingIfNeeded: wide), to: UInt64.self)
}

/// The index of the first set byte in a mask, or 16 if none is set.
@inline(__always)
func firstSet(_ mask: ByteBlock) -> Int {
    nibbles(mask).trailingZeroBitCount >> 2
}

@inline(__always)
func equal(_ block: ByteBlock, _ byte: UInt8) -> ByteBlock {
    vceqq_u8(block, vdupq_n_u8(byte))
}

/// Matches bytes against a set given as two 16-entry tables, one per half of the byte.
struct ByteSet {
    let low: ByteBlock
    let high: ByteBlock

    /// 0xFF where the byte is in the set.
    @inline(__always)
    func matches(_ block: ByteBlock) -> ByteBlock {
        let lowBits = vqtbl1q_u8(low, block & ByteBlock(repeating: 15))
        let highBits = vqtbl1q_u8(high, vshrq_u8_4(block))
        return vtstq_u8(lowBits, highBits)
    }
}

@inline(__always)
private func vshrq_u8_4(_ block: ByteBlock) -> ByteBlock { block &>> 4 }

@inline(__always)
func bytesEqual(_ a: UInt, _ b: UInt, _ count: Int) -> Bool {
    var offset: UInt = 0
    let count = UInt(bitPattern: count)
    while offset &+ 8 <= count {
        if loadWord(a &+ offset) != loadWord(b &+ offset) { return false }
        offset &+= 8
    }
    while offset < count {
        if loadByte(a &+ offset) != loadByte(b &+ offset) { return false }
        offset &+= 1
    }
    return true
}

@inline(__always)
func lessThan(_ block: ByteBlock, _ byte: UInt8) -> ByteBlock {
    vcltq_u8(block, vdupq_n_u8(byte))
}

@inline(__always)
func sameBlock(_ a: ByteBlock, _ b: ByteBlock) -> Bool {
    let difference = unsafeBitCast(a ^ b, to: SIMD2<UInt64>.self)
    return difference[0] | difference[1] == 0
}
