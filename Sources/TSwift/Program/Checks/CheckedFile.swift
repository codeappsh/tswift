/// What came out of checking one file.
struct CheckedFile {
    let path: String
    /// Whether it is from a package or a library. Those are not looked into, as every change of them counts.
    let isFromPackage: Bool
    /// Whether all other files can see what it declares, without importing it.
    let isGlobal: Bool
    /// The files of modules that this one adds to. Whoever imports those can see what it declares.
    let augmented: [String]
    var contents: FileContents
    /// The errors as they are written, one for each.
    var errors: [String]
    /// The same for errors about its declaration file. Nothing if nobody looked for them.
    var declarationErrors: [String]?

    init(_ file: ProgramFile, contents: FileContents, errors: [String], declarationErrors: [String]?) {
        path = file.path
        isFromPackage = file.isPartOfPackage
        isGlobal = file.isGlobal
        augmented = file.augmented
        self.contents = contents
        (self.errors, self.declarationErrors) = (errors, declarationErrors)
    }

    init(path: String, isFromPackage: Bool, isGlobal: Bool, augmented: [String], contents: FileContents, errors: [String],
         declarationErrors: [String]?) {
        (self.path, self.isFromPackage, self.isGlobal, self.augmented) = (path, isFromPackage, isGlobal, augmented)
        self.contents = contents
        (self.errors, self.declarationErrors) = (errors, declarationErrors)
    }
}

extension ProgramFile {
    var isPartOfPackage: Bool { isLibrary || Path.isInPackages(path) }

    /// The files of modules that this one adds to with `declare module`.
    var augmented: [String] {
        source.moduleAugmentations.lazy.filter { $0.kind == .stringLiteral }.flatMap { name in
            self.modules.lazy.filter { $0.name == name.text && $1.isResolved }.map(\.value.fileName.string)
        }
    }

    /// Whether the file declares something for all others: because it is not a module, or adds to what is outside of it.
    var isGlobal: Bool {
        if source.scriptKind == .json { return false }
        if source.externalModuleIndicator.isNone && source.commonJSModuleIndicator.isNone { return true }
        if !source.ambientModuleNames.isEmpty || source.globalExports.exists { return true }
        // Those that lead nowhere add to modules that are declared somewhere without a file of their own.
        let isForAll = source.moduleAugmentations.contains { name in
            name.kind != .stringLiteral || !modules.contains { $0.name == name.text && $1.isResolved }
        }
        if isForAll { return true }
        return saved == nil && source.isDeclarationFile
            && source.node.statements.contains { $0.kind == .namespaceExportDeclaration }
    }
}
