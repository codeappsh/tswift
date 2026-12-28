import Darwin

/// Saves what came out of checking a program.
struct SavedChecksWriter {
    let program: Program
    let fileSystem: DiskFileSystem
    /// When the run started. What changed on disk since then may not be what was checked.
    let started: UInt64
    let directory: String
    /// All errors as they were written.
    let errors: String

    @discardableResult
    func save(_ files: [CheckedFile], at path: String) -> Bool {
        let conditions = conditions
        var words = SavedWords()
        var header = SavedChecks.Header()
        (header.magic, header.build) = (SavedChecks.magic, SavedProgram.build)
        header.isComplete = conditions.allSatisfy { $0.rule == .kind || $0.stamp.changed < started || $0.hasSameNames }
        (header.conditionStart, header.conditionCount) = (words.words.count, conditions.count)
        for condition in conditions { words.add(condition) }
        (header.fileStart, header.fileCount) = (words.words.count, files.count)
        for file in files { Self.add(file, to: &words) }
        header.texts = words.words.count
        for text in [directory, errors] { words.add(text) }
        words.add(program.files.count)
        words.finish()

        header.words = MemoryLayout<SavedChecks.Header>.stride
        header.strings = header.words + words.words.count * 4
        header.totalBytes = header.strings + words.strings.count
        return NewFile.write(path) { file in
            withUnsafeBytes(of: header) { file.put($0, at: 0) }
                && words.words.withUnsafeBytes { file.put($0, at: header.words) }
                && words.strings.withUnsafeBytes { file.put($0, at: header.strings) }
        }
    }

    private static func add(_ file: CheckedFile, to words: inout SavedWords) {
        typealias Flag = SavedChecks.FileFlag
        words.add((file.isFromPackage ? Flag.package : 0) | (file.isGlobal ? Flag.global : 0)
            | (file.declarationErrors == nil ? 0 : Flag.hasDeclarationErrors) | (file.contents.returned == nil ? 0 : Flag.hasReturned))
        words.add(file.path)
        let contents = file.contents
        for hash in [contents.own, contents.visible, contents.outline, contents.returned ?? 0] { words.add(hash) }
        for list in [file.augmented, file.errors, file.declarationErrors].compactMap(\.self) {
            words.add(list.count)
            for error in list { words.add(error) }
        }
    }

    /// Everything on disk that led to the program.
    private var conditions: [SavedCondition] {
        var conditions = (program.files + program.unusedFiles).map { SavedCondition(.file, $0.path) }
        conditions += (program.options.configuration?.allPaths ?? []).map { SavedCondition(.file, $0) }
        conditions += pathsOfOtherProjects.map { SavedCondition(.file, $0) }
        let above = foldersAbove
        for (path, folder) in fileSystem.listedFolders where !above.contains(path) {
            conditions.append(SavedCondition(.folder, path, contents: folder.contentsHash(in: path)))
        }
        for folder in above {
            let start = folder == "/" ? "" : folder
            conditions += ["node_modules", "package.json"].map { SavedCondition(.kind, "\(start)/\($0)") }
        }
        conditions += program.resolver.packages.directories
            .map { SavedCondition(.file, $0 == "/" ? "/package.json" : "\($0)/package.json") }
        // Nobody asked again about what saved packages rely on.
        if let saved = program.savedPackages {
            var known = Set(conditions.map { PathKey($0.path) })
            conditions += saved.conditions.all.filter { known.insert(PathKey($0.path)).inserted }
        }
        return conditions
    }

    /// How the projects that this one refers to are configured, and what still has to be built from them.
    private var pathsOfOtherProjects: [String] {
        guard let references = program.references else { return [] }
        let modules = Set(program.files.lazy.filter { !$0.isPartOfPackage }.flatMap { $0.modules.values.map(\.fileName.string) })
        return references.configurationPaths + modules.compactMap(references.output).filter { program.file(at: $0) == nil }
    }

    /// The folders above all files of the project. Things come and go there that have nothing to do with it, and only
    /// packages are looked for in them. The exception is where an import leads to a file that is not there.
    private var foldersAbove: Set<String> {
        let files = program.files.filter { !$0.isPartOfPackage }
        guard let configuration = program.options.configuration?.path else { return [] }
        var folder = Path.directory(of: configuration)
        for path in files.map(\.path) + program.options.configuration!.allPaths {
            while folder != "/", !path.hasPrefix(folder + "/") { folder = Path.directory(of: folder) }
        }
        var above: Set<String> = []
        while folder != "/", !folder.isEmpty {
            folder = Path.directory(of: folder)
            above.insert(folder)
        }
        for file in files {
            for (key, module) in file.modules where !module.isResolved && Path.isRelative(key.name.string) {
                above.remove(Path.directory(of: Path.join(Path.directory(of: file.path), key.name.string)))
            }
        }
        return above
    }
}
