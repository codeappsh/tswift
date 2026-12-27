import Darwin

/// A file that is being written, in a folder that is made if need be. It gets its name when it is done, so that nobody ever finds half of it.
struct NewFile {
    private let file: Int32

    /// Returns whether `body` did, and the file is there.
    static func write(_ path: String, _ body: (NewFile) -> Bool) -> Bool {
        mkdir(Path.directory(of: path), 0o700)
        let temporary = "\(path).\(getpid())"
        let file = Darwin.open(temporary, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard file >= 0 else { return false }
        let isWritten = body(NewFile(file: file))
        close(file)
        if isWritten, rename(temporary, path) == 0 { return true }
        unlink(temporary)
        return false
    }

    func put(_ bytes: UnsafeRawBufferPointer, at offset: Int) -> Bool {
        var written = 0
        while written < bytes.count {
            let count = pwrite(file, bytes.baseAddress! + written, min(bytes.count - written, 1 << 30), off_t(offset + written))
            if count <= 0 { return false }
            written += count
        }
        return true
    }
}
