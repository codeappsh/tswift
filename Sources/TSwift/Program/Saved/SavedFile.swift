/// One file of a saved program. What it holds is read when it is asked for.
struct SavedFile {
    private typealias Layout = SavedLayout.File
    let program: SavedProgram
    /// The first of its words.
    let start: Int

    private func at(_ field: SavedLayout.File) -> Int { start + field.rawValue }
    private func word(_ field: SavedLayout.File) -> UInt32 { program.word(at(field)) }
    func number(_ field: SavedLayout.File) -> Int { Int(word(field)) }

    var key: PathKey { PathKey(program.string(at(.path)), fastHash: program.long(at(.pathHash))) }
    var path: String { program.string(at(.path)) }
    var node: Node { Node(raw: word(.node)) }
    var moduleIndicator: Node { Node(raw: word(.moduleIndicator)) }
    var commonJSIndicator: Node { Node(raw: word(.commonJSIndicator)) }
    var globalExports: SymbolTable { SymbolTable(raw: word(.globalExports)) }

    // MARK: Flags

    static func flags(of file: SourceFile) -> UInt32 {
        (file.options.jsxMakesModule ? 1 : 0) | (file.options.isAlwaysModule ? 2 : 0)
            | (file.usesNodePrefix == nil ? 0 : file.usesNodePrefix == true ? 4 : 8)
    }

    var options: ParseOptions {
        ParseOptions(fileName: path, jsxMakesModule: word(.flags) & 1 != 0, isAlwaysModule: word(.flags) & 2 != 0)
    }
    var usesNodePrefix: Bool? { word(.flags) & 12 == 0 ? nil : word(.flags) & 4 != 0 }

    // MARK: Lists

    /// Where each entry of a list starts, if they all take `size` words.
    private func entries(_ field: SavedLayout.File, size: Int = 1) -> StrideTo<Int> {
        let first = number(field)
        return stride(from: first, to: first + Int(program.word(at(field) + 1)) * size, by: size)
    }

    var imports: [Node] { entries(.imports).map { Node(raw: program.word($0)) } }
    var augmentations: [Node] { entries(.augmentations).map { Node(raw: program.word($0)) } }
    var ambientNames: [String] { entries(.ambientNames, size: 2).map(program.string) }
    /// The numbers of the files it refers to.
    var references: LazyMapSequence<StrideTo<Int>, Int> { entries(.references).lazy.map(program.number) }

    var comments: [JSDocInfo] {
        var at = number(.comments)
        return (0..<Int(program.word(self.at(.comments) + 1))).map { _ in
            let count = program.number(at + 1)
            defer { at += 2 + count }
            return JSDocInfo(parent: Node(raw: program.word(at)), comments: (at + 2..<at + 2 + count).map { Node(raw: program.word($0)) })
        }
    }

    // MARK: For the program

    var metaData: SourceFileMetaData {
        SourceFileMetaData(packageJsonType: program.text(at(.packageType)), packageJsonDirectory: program.text(at(.packageDirectory)),
                           impliedNodeFormat: ModuleKind(raw: word(.format)))
    }
    /// The package that it is the entry of.
    var package: PackageID? {
        let package = program.package(at(.package))
        return package.name.isEmpty ? nil : package
    }
    /// Its name, if it is a library.
    var library: String? { program.word(at(.library) + 1) == 0 ? nil : program.string(at(.library)) }

    func module(_ key: ProgramFile.ResolutionKey) -> ResolvedModule? {
        for at in entries(.modules, size: SavedLayout.Module.count)
        where program.word(at + SavedLayout.Module.mode.rawValue) == key.mode.raw && hasName(at, key.name) {
            return module(at)
        }
        return nil
    }

    /// The same text is only interned once, so it mostly takes one comparison.
    private func hasName(_ at: Int, _ name: Text) -> Bool {
        let handle = program.word(at + SavedLayout.Module.nameHandle.rawValue)
        return handle != 0 && name.isInterned ? handle == name.raw : program.isText(at, name)
    }

    var modules: [ProgramFile.ResolutionKey: ResolvedModule] { table(.modules) }
    var typeReferences: [ProgramFile.ResolutionKey: ResolvedModule] { table(.types) }

    private func table(_ field: SavedLayout.File) -> [ProgramFile.ResolutionKey: ResolvedModule] {
        Dictionary(uniqueKeysWithValues: entries(field, size: SavedLayout.Module.count).map { at in
            let mode = ModuleKind(raw: program.word(at + SavedLayout.Module.mode.rawValue))
            return (ProgramFile.ResolutionKey(name: program.text(at), mode: mode), module(at))
        })
    }

    private func module(_ at: Int) -> ResolvedModule {
        func text(_ field: SavedLayout.Module) -> Text { program.text(at + field.rawValue) }
        var module = ResolvedModule()
        module.fileName = text(.fileName)
        module.fileExtension = text(.fileExtension)
        module.alternateResult = text(.alternate)
        module.packageName = text(.packageName)
        module.linkName = text(.link)
        module.package = program.package(at + SavedLayout.Module.package.rawValue)
        let flags = program.word(at + SavedLayout.Module.flags.rawValue)
        module.isExternalLibrary = flags & 1 != 0
        module.usesTSExtension = flags & 2 != 0
        return module
    }
}
