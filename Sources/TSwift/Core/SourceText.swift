import Darwin

/// The bytes of a file, followed by zeros so scanners can read ahead in whole blocks.
final class SourceText: @unchecked Sendable {
    static let padding = 64

    let start: UInt
    let count: Int
    /// When the file last changed, in a way that nobody can set back. Nothing for texts that are not what is on disk.
    let changed: UInt64
    private let storage: UnsafeMutableRawPointer

    private init(storage: UnsafeMutableRawPointer, offset: Int, count: Int, changed: UInt64 = 0) {
        self.changed = changed
        self.storage = storage
        self.count = count
        start = UInt(bitPattern: storage) + UInt(offset)
        memset(storage + offset + count, 0, Self.padding)
    }

    deinit { free(storage) }

    convenience init(_ text: String) {
        self.init(Array(text.utf8))
    }

    convenience init(_ bytes: [UInt8]) {
        let storage = malloc(bytes.count + Self.padding)!
        bytes.withUnsafeBytes { if let base = $0.baseAddress { memcpy(storage, base, $0.count) } }
        self.init(storage: storage, offset: 0, count: bytes.count)
    }

    /// Reads a file in one call. A plain read is faster than mapping for files of this size.
    convenience init?(path: String) {
        let file = open(path, O_RDONLY)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        let size = Int(info.st_size)
        let storage = malloc(size + Self.padding)!
        var filled = 0
        while filled < size {
            let got = read(file, storage + filled, size - filled)
            if got <= 0 { break }
            filled += got
        }
        let bytes = UnsafeRawBufferPointer(start: storage, count: filled)
        if let decoded = Self.fromUTF16(bytes) {
            free(storage)
            self.init(decoded)
            return
        }
        let mark = filled >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF ? 3 : 0
        let changed = UInt64(info.st_ctimespec.tv_sec) * 1_000_000_000 + UInt64(info.st_ctimespec.tv_nsec)
        self.init(storage: storage, offset: mark, count: filled - mark, changed: changed)
    }

    /// The same text with exactly this length, cut off or followed by spaces.
    convenience init(_ other: SourceText, count: Int) {
        self.init(Array(other.bytes.prefix(count)) + [UInt8](repeating: 0x20, count: max(0, count - other.count)))
    }

    /// Converts a file that starts with a UTF-16 byte order mark.
    private static func fromUTF16(_ bytes: UnsafeRawBufferPointer) -> [UInt8]? {
        guard bytes.count >= 2 else { return nil }
        let isLittle = bytes[0] == 0xFF && bytes[1] == 0xFE
        guard isLittle || (bytes[0] == 0xFE && bytes[1] == 0xFF) else { return nil }
        let units = stride(from: 2, to: bytes.count - 1, by: 2).map { index in
            let (a, b) = (UInt16(bytes[index]), UInt16(bytes[index + 1]))
            return isLittle ? b << 8 | a : a << 8 | b
        }
        return Array(String(decoding: units, as: UTF16.self).utf8)
    }

    @inline(__always) func byte(_ pos: Int) -> UInt8 { loadByte(start &+ UInt(bitPattern: pos)) }
    @inline(__always) func decoded(at pos: Int) -> Decoded {
        decode(start &+ UInt(bitPattern: pos), limit: start &+ UInt(bitPattern: count))
    }

    var bytes: UnsafeBufferPointer<UInt8> { UnsafeBufferPointer(start: UnsafePointer(bitPattern: start), count: count) }

    func string(_ start: Int, _ end: Int) -> String {
        String(decoding: UnsafeRawBufferPointer(start: UnsafeRawPointer(bitPattern: self.start), count: count)[start..<end], as: UTF8.self)
    }
}
