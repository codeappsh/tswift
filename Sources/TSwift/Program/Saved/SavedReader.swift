import Darwin

/// Reads the words and strings of a saved file, as `SavedWords` wrote them.
struct SavedReader: @unchecked Sendable {
    let words: UnsafeRawPointer
    let strings: UnsafeRawPointer

    @inline(__always)
    func word(_ index: Int) -> UInt32 { words.load(fromByteOffset: index * 4, as: UInt32.self) }
    func number(_ index: Int) -> Int { Int(word(index)) }
    func long(_ index: Int) -> UInt64 { UInt64(word(index)) | UInt64(word(index + 1)) << 32 }
    func bytes(_ index: Int) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: strings + number(index), count: number(index + 1))
    }
    func string(_ index: Int) -> String { String(decoding: bytes(index), as: UTF8.self) }
}
