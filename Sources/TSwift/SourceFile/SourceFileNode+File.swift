import os

/// Finds the `SourceFile` a tree belongs to. Its root holds the number of the file here.
enum FileTable {
    private static let files = OSAllocatedUnfairLock(initialState: [SourceFile?]([nil]))

    /// Files stay here for as long as the program that uses them.
    static func add(_ file: SourceFile) {
        files.withLock { files in
            if file.node.asSourceFile.fileID != 0 { return }
            files.append(file)
            file.node.asSourceFile.fileID = UInt32(files.count - 1)
        }
    }

    static func file(_ id: Int) -> SourceFile { files.withLock { $0[id].unsafelyUnwrapped } }
}

/// What the checker asks about a file.
extension SourceFileNode {
    var file: SourceFile { FileTable.file(Int(fileID)) }

    var source: SourceText { file.source }
    var fileName: Text { Text(file.options.fileName) }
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
