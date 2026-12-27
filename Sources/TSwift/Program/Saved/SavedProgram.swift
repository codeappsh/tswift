import Darwin
import MachO
import Synchronization

/// The packages and libraries of a program as an earlier run left them, parsed and bound.
///
/// Most of what a program loads is in `node_modules`, and changes only when something is installed. This takes all
/// of it from one file, as long as nothing that led to it changed on disk. Files outside of packages are never saved.
final class SavedProgram: @unchecked Sendable {
    private let base: UnsafeRawPointer
    let header: SavedLayout.Header
    let path: String

    private init(_ base: UnsafeRawPointer, _ header: SavedLayout.Header, _ path: String) {
        (self.base, self.header, self.path) = (base, header, path)
    }

    /// Opens what was saved, if it is still right. Has to come before anything else that uses the heap.
    static func open(_ path: String, threads: Int) -> SavedProgram? {
        let file = Darwin.open(path, O_RDONLY)
        guard file >= 0 else { return nil }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_size > MemoryLayout<SavedLayout.Header>.size,
              let base = mmap(nil, Int(info.st_size), PROT_READ, MAP_PRIVATE, file, 0), base != MAP_FAILED else { return nil }
        let header = base.load(as: SavedLayout.Header.self)
        let saved = SavedProgram(base, header, path)
        guard header.magic == SavedLayout.magic, header.build == build, header.totalBytes == Int(info.st_size),
              saved.isUnchanged(threads), HeapImage.adopt(saved.heapImage(file)) else {
            munmap(base, Int(info.st_size))
            return nil
        }
        FileTable.reserve(header.nextFileID)
        return saved
    }

    private func heapImage(_ file: Int32) -> HeapImage {
        HeapImage(file: file, offset: header.heap, end: UInt(header.heapEnd), texts: base + header.texts)
    }

    /// Tells apart every build of the program that uses this. Two of them may not agree on the layout of a node.
    static let build: (UInt64, UInt64) = {
        var info = Dl_info()
        guard dladdr(#dsohandle, &info) != 0, let start = info.dli_fbase else { return (0, 0) }
        var command = start + MemoryLayout<mach_header_64>.size
        for _ in 0..<start.load(as: mach_header_64.self).ncmds {
            let header = command.load(as: load_command.self)
            if header.cmd == UInt32(LC_UUID) { return (command + 8).loadUnaligned(as: (UInt64, UInt64).self) }
            command += Int(header.cmdsize)
        }
        return (0, 0)
    }()

    private final class Progress: Sendable {
        let next = Atomic(0)
        let isRight = Atomic(true)
    }

    private func isUnchanged(_ threads: Int) -> Bool {
        let progress = Progress()
        let count = header.conditionCount
        // More threads only wait for each other in the system.
        WorkerThreads.run(min(threads, 4)) { [self] _ in
            while progress.isRight.load(ordering: .relaxed) {
                let start = progress.next.wrappingAdd(64, ordering: .relaxed).oldValue
                if start >= count { return }
                for index in start..<min(start + 64, count) where !condition(index).holds {
                    progress.isRight.store(false, ordering: .relaxed)
                }
            }
        }
        return progress.isRight.load(ordering: .relaxed)
    }

    private func condition(_ index: Int) -> SavedCondition {
        let at = header.conditionStart + index * SavedLayout.conditionWords
        let stamp = FileStamp(kind: word(at + 3), changed: long(at + 4), size: long(at + 6), number: long(at + 8))
        return SavedCondition(SavedCondition.Rule(rawValue: word(at)).unsafelyUnwrapped, string(at + 1), stamp, contents: long(at + 10))
    }

    // MARK: Words

    @inline(__always)
    func word(_ index: Int) -> UInt32 { base.load(fromByteOffset: header.words + index * 4, as: UInt32.self) }
    func number(_ index: Int) -> Int { Int(word(index)) }
    func long(_ index: Int) -> UInt64 { UInt64(word(index)) | UInt64(word(index + 1)) << 32 }

    private func bytes(_ index: Int) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: base + header.strings + number(index), count: number(index + 1))
    }
    func string(_ index: Int) -> String { String(decoding: bytes(index), as: UTF8.self) }
    func text(_ index: Int) -> Text { word(index + 1) == 0 ? .none : Text(copying: bytes(index)) }
    func isText(_ index: Int, _ text: Text) -> Bool {
        let saved = bytes(index)
        return saved.count == text.count && memcmp(saved.baseAddress!, text.bytes.baseAddress!, saved.count) == 0
    }
    func package(_ index: Int) -> PackageID {
        if word(index + 1) == 0 { return PackageID() }
        return PackageID(name: string(index), version: string(index + 2), file: string(index + 4), peers: string(index + 6))
    }

    // MARK: Files

    var fileCount: Int { header.fileCount }
    func file(_ number: Int) -> SavedFile { SavedFile(program: self, start: header.fileStart + number * SavedLayout.File.count) }

    /// Files that packages refer to but that could not be saved. Their numbers come right after the saved ones.
    var looseReferences: [ProgramFile.Reference] {
        (0..<header.looseCount).map { index in
            let at = header.looseStart + index * SavedLayout.looseWords
            let library = string(at + 2)
            return ProgramFile.Reference(path: string(at), library: library.isEmpty ? nil : library, package: package(at + 4))
        }
    }
}
