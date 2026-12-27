import Darwin

/// What tells whether something on disk is still what it was.
struct FileStamp: Equatable {
    var kind: UInt32 = 0
    var changed: UInt64 = 0
    var size: UInt64 = 0
    var number: UInt64 = 0

    static let missing = FileStamp()

    /// Follows links.
    init(of path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return }
        kind = UInt32(info.st_mode & S_IFMT)
        changed = UInt64(info.st_mtimespec.tv_sec) * 1_000_000_000 + UInt64(info.st_mtimespec.tv_nsec)
        size = UInt64(info.st_size)
        number = info.st_ino
    }

    init() {}
    init(kind: UInt32, changed: UInt64, size: UInt64, number: UInt64) {
        (self.kind, self.changed, self.size, self.number) = (kind, changed, size, number)
    }

    var exists: Bool { kind != 0 }
}

/// Something a saved program relies on.
struct SavedCondition {
    enum Rule: UInt32 {
        /// A file has the same contents, going by its stamp.
        case file
        /// A folder has the same things in it.
        case folder
        /// There is still something of this kind at a path, or still nothing. What is in it does not matter.
        case kind
    }

    let rule: Rule
    let path: String
    let stamp: FileStamp
    /// Of the names in a folder. Its stamp also changes when something is added and taken away again.
    var contents: UInt64 = 0

    init(_ rule: Rule, _ path: String, contents: UInt64 = 0) {
        self.init(rule, path, FileStamp(of: path), contents: contents)
    }

    init(_ rule: Rule, _ path: String, _ stamp: FileStamp, contents: UInt64) {
        (self.rule, self.path, self.stamp, self.contents) = (rule, path, stamp, contents)
    }

    var holds: Bool {
        let now = FileStamp(of: path)
        return switch rule {
        case .file: now == stamp
        case .kind: now.kind == stamp.kind
        case .folder: now == stamp || now.kind == stamp.kind && hasSameNames
        }
    }

    /// Whether a folder has the same things in it, no matter what happened in between.
    var hasSameNames: Bool { rule == .folder && DiskFolder(path, isCaseSensitive: true).contentsHash(in: path) == contents }
}
