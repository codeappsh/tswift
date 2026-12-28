import Darwin
import Synchronization

/// What is in one folder on disk, as it was when it was first asked for.
final class DiskFolder: Sendable {
    enum Kind: UInt8 { case missing, file, folder, link, other }

    struct Entry {
        let name: String
        let kind: Kind
    }

    static let missing = DiskFolder(exists: false, names: [], isCaseSensitive: false)

    let exists: Bool
    /// Set when somebody asks for it.
    let realPath = Mutex<String?>(nil)
    private let names: [Entry]
    /// Entry numbers plus one, by the hash of the name. Twice as many as there are names, at least.
    private let index: [UInt32]
    private let isCaseSensitive: Bool

    private init(exists: Bool, names: [Entry], isCaseSensitive: Bool) {
        self.isCaseSensitive = isCaseSensitive
        self.exists = exists
        self.names = names
        let size = 1 << (Int.bitWidth - (names.count * 2 | 1).leadingZeroBitCount)
        var index = [UInt32](repeating: 0, count: size)
        for (number, entry) in names.enumerated() {
            var place = Self.hash(entry.name.utf8, "".utf8) & (size - 1)
            while index[place] != 0 { place = (place + 1) & (size - 1) }
            index[place] = UInt32(number + 1)
        }
        self.index = index
    }

    /// Lists a folder. One that cannot be listed counts as missing if it is not there, or else answers nothing.
    convenience init(_ path: String, isCaseSensitive: Bool) {
        guard let directory = opendir(path) else {
            self.init(exists: errno == EACCES || errno == EPERM, names: [], isCaseSensitive: isCaseSensitive)
            return
        }
        defer { closedir(directory) }
        var names: [Entry] = []
        while let entry = readdir(directory) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                String(decoding: UnsafeRawBufferPointer(start: $0, count: length), as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(Entry(name: name, kind: Self.kind(entry.pointee.d_type))) }
        }
        self.init(exists: true, names: names, isCaseSensitive: isCaseSensitive)
    }

    private static func kind(_ type: UInt8) -> Kind {
        switch Int32(type) {
        case DT_REG: .file
        case DT_DIR: .folder
        case DT_LNK: .link
        default: .other
        }
    }

    /// What has this name, which can be nothing. No answer means that only the system knows: about folders that
    /// may not be listed, and names beyond ASCII, which can be written in several ways.
    func entry(_ name: Substring, _ ending: String = "") -> Entry? {
        guard exists else { return Entry(name: "", kind: .missing) }
        if names.isEmpty || name.utf8.contains(where: { $0 >= 0x80 }) { return nil }
        let mask = index.count - 1
        var place = Self.hash(name.utf8, ending.utf8) & mask
        while index[place] != 0 {
            let entry = names[Int(index[place]) - 1]
            if isSame(entry.name.utf8, name.utf8, ending.utf8) { return entry }
            place = (place + 1) & mask
        }
        return Entry(name: "", kind: .missing)
    }

    func sortedEntries(isFolder: (String) -> Bool) -> FolderEntries {
        var entries = FolderEntries()
        for entry in names {
            // Only links have to be followed to know what is there.
            let isFolder = entry.kind == .folder || entry.kind == .link && isFolder(entry.name)
            if isFolder, entry.kind == .link { entries.links.insert(entry.name) }
            if isFolder { entries.folders.append(entry.name) } else { entries.files.append(entry.name) }
        }
        entries.files.sort()
        entries.folders.sort()
        return entries
    }

    /// The same for every listing with the same names, in any order, and with links that lead to the same places.
    func contentsHash(in path: String) -> UInt64 {
        names.reduce(UInt64(names.count)) { hash, entry in
            let kind = UInt64(entry.kind.rawValue) &+ 0x9E37_79B9_7F4A_7C15
            let target = entry.kind == .link ? PathKey(Self.target(ofLink: "\(path)/\(entry.name)")).fastHash : 0
            return hash &+ TextHash.mix(PathKey(entry.name).fastHash ^ target, kind)
        }
    }

    private static func target(ofLink path: String) -> String {
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: Int(PATH_MAX)) { buffer in
            let count = readlink(path, buffer.baseAddress!, buffer.count)
            return String(decoding: buffer[..<max(count, 0)], as: UTF8.self)
        }
    }

    // MARK: Names

    // The disk of a Mac normally does not tell upper from lower case, so names are hashed without it.

    @inline(__always)
    private static func folded(_ byte: UInt8) -> UInt8 { byte &- UInt8(ascii: "A") < 26 ? byte | 0x20 : byte }

    private static func hash(_ name: some Sequence<UInt8>, _ ending: String.UTF8View) -> Int {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in name { hash = (hash ^ UInt64(folded(byte))) &* 0x100_0000_01B3 }
        for byte in ending { hash = (hash ^ UInt64(folded(byte))) &* 0x100_0000_01B3 }
        return Int(truncatingIfNeeded: hash ^ hash >> 32)
    }

    /// Whether an entry is called `name` with `ending` behind it.
    private func isSame(_ entry: String.UTF8View, _ name: Substring.UTF8View, _ ending: String.UTF8View) -> Bool {
        guard entry.count == name.count + ending.count else { return false }
        var bytes = entry.makeIterator()
        func isNext(_ byte: UInt8) -> Bool {
            let next = bytes.next().unsafelyUnwrapped
            return next == byte || !isCaseSensitive && Self.folded(next) == Self.folded(byte)
        }
        return name.allSatisfy(isNext) && ending.allSatisfy(isNext)
    }
}
