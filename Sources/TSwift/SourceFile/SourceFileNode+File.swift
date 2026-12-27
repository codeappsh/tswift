import Darwin
import os

/// Finds the `SourceFile` a tree belongs to. Its root holds the number of the file here.
///
/// Checkers ask all the time, so this is an array that never moves: finding a file takes no lock.
enum FileTable {
    private static let capacity = 1 << 22
    private struct Free { var next: UInt32 = 1; var numbers: [UInt32] = [] }
    private static let free = OSAllocatedUnfairLock(initialState: Free())

    /// Reserved address space. The system adds memory where something is written.
    nonisolated(unsafe) fileprivate static let files: UnsafeMutablePointer<Unmanaged<SourceFile>?> = {
        let bytes = capacity * MemoryLayout<Unmanaged<SourceFile>?>.stride
        let region = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0)
        precondition(region != MAP_FAILED, "TSwift could not reserve memory for its files")
        return region!.bindMemory(to: Unmanaged<SourceFile>?.self, capacity: capacity)
    }()

    /// Must come before other threads get to see the tree.
    static func add(_ file: SourceFile) {
        let root = file.node.asSourceFile
        if root.fileID != 0 { return }
        let number = free.withLock { free in
            if let number = free.numbers.popLast() { return number }
            defer { free.next += 1 }
            return free.next
        }
        precondition(number < capacity, "TSwift ran out of file numbers")
        files[Int(number)] = Unmanaged.passUnretained(file)
        root.fileID = number
    }

    /// Leaves the numbers below `next` to files from an earlier run, which are put back with `restore`.
    static func reserve(_ next: Int) { free.withLock { $0.next = max($0.next, UInt32(next)) } }

    /// Every number so far is below this one.
    static var nextNumber: Int { free.withLock { Int($0.next) } }

    static func restore(_ file: SourceFile) { files[Int(file.node.asSourceFile.fileID)] = Unmanaged.passUnretained(file) }

    /// For files that go away.
    static func remove(_ file: SourceFile) {
        let number = file.node.asSourceFile.fileID
        if number == 0 { return }
        files[Int(number)] = nil
        free.withLock { $0.numbers.append(number) }
    }
}

/// What the checker asks about a file.
extension SourceFileNode {
    var file: SourceFile { FileTable.files[Int(fileID)].unsafelyUnwrapped.takeUnretainedValue() }

    var source: SourceText { file.source }
    var fileName: Text { file.name }
    var isDeclarationFile: Bool { file.isDeclarationFile }
    var scriptKind: ScriptKind { file.scriptKind }
    var externalModuleIndicator: Node { file.externalModuleIndicator }
    var commonJSModuleIndicator: Node { file.commonJSModuleIndicator }
    var isExternalModule: Bool { file.isExternalModule }
    var pragmas: [Pragma] { file.pragmas }
    var checkJsDirective: CheckJSDirective? { file.checkJSDirective }
    var globalExports: SymbolTable { file.globalExports }
    var moduleAugmentations: Slice<Node> { Slice(file.moduleAugmentations) }
    var imports: Slice<Node> { Slice(file.imports) }
}
