import Darwin

/// Saves the packages and libraries of a program for later runs.
struct SavedWriter {
    /// How much there was right after loading. Checkers use the heap too, but what they add is not saved.
    struct Extent {
        let heapEnd = ChunkPool.shared.end
        let nextFileID = FileTable.nextNumber
        /// When loading started. What changed on disk since then may not be what was loaded.
        let started: UInt64
    }

    private let files: [ProgramFile]
    private let conditions: [SavedCondition]
    private let extent: Extent
    private var words = SavedWords()
    private var header = SavedLayout.Header()
    /// The numbers of the saved files, and after them of those they refer to that are not saved.
    private var numbers: PathMap<Int> = [:]
    private var loose: [ProgramFile.Reference] = []

    /// Returns whether it was saved. It is not if anything might not be the same next time.
    static func save(_ program: Program, _ fileSystem: DiskFileSystem, _ extent: Extent, at path: String) -> Bool {
        guard SavedSelection.allows(program.options) else { return false }
        let selection = SavedSelection(program, fileSystem)
        let files = selection.files
        let conditions = selection.conditions(for: files)
        guard !files.isEmpty, conditions.allSatisfy({ $0.rule == .kind || $0.stamp.changed < extent.started }) else { return false }
        var writer = SavedWriter(files, conditions, extent)
        writer.describe(program)
        return writer.write(path)
    }

    private init(_ files: [ProgramFile], _ conditions: [SavedCondition], _ extent: Extent) {
        (self.files, self.conditions, self.extent) = (files, conditions, extent)
        for (number, file) in files.enumerated() { numbers[file.path] = number }
    }

    // MARK: Words

    private mutating func describe(_ program: Program) {
        (header.magic, header.build) = (SavedLayout.magic, SavedProgram.build)
        (header.heapEnd, header.nextFileID) = (SavedLayout.aligned(Int(extent.heapEnd)), extent.nextFileID)
        (header.conditionStart, header.conditionCount) = (words.words.count, conditions.count)
        for condition in conditions { words.add(condition) }

        let packages = packages(program)
        let libraries = libraries(program)
        header.fileCount = files.count
        header.fileStart = words.reserve(files.count * SavedLayout.File.count)
        for (number, file) in files.enumerated() {
            describe(file, packages[file.path], libraries[file.path], at: header.fileStart + number * SavedLayout.File.count)
        }
        (header.looseStart, header.looseCount) = (words.words.count, loose.count)
        for reference in loose {
            words.add(reference.path)
            words.add(reference.library ?? "")
            words.add(reference.package)
        }
        words.finish()
    }

    /// The package that each entry file is from.
    private func packages(_ program: Program) -> PathMap<PackageID> {
        var packages: PathMap<PackageID> = [:]
        for file in program.files + program.unusedFiles {
            for reference in file.references where !reference.package.name.isEmpty { packages[reference.key] = reference.package }
        }
        return packages
    }

    private func libraries(_ program: Program) -> PathMap<String> {
        var libraries: PathMap<String> = [:]
        for file in program.files where file.isLibrary { libraries[file.path] = Path.fileName(of: file.path) }
        return libraries
    }

    private mutating func describe(_ file: ProgramFile, _ package: PackageID?, _ library: String?, at start: Int) {
        let source = file.source
        var lists: [(start: Int, count: Int)] = []
        func note(_ start: Int, _ count: Int) { lists.append((start, count)) }

        note(words.words.count, source.imports.count)
        words.add(source.imports)
        note(words.words.count, source.moduleAugmentations.count)
        words.add(source.moduleAugmentations)
        note(words.words.count, source.ambientModuleNames.count)
        for name in source.ambientModuleNames { words.add(name) }
        let comments = source.jsDocInfos
        note(words.words.count, comments.count)
        for info in comments {
            words.add([info.parent])
            words.add(info.comments.count)
            words.add(info.comments)
        }
        note(words.words.count, file.references.count)
        for reference in file.references { words.add(number(of: reference)) }
        for table in [file.modules, file.typeReferences] {
            note(words.words.count, table.count)
            for (key, module) in table { describe(key, module) }
        }

        let first = words.words.count
        words.add(file.path)
        words.add(PathKey(file.path).fastHash)
        for number in [source.node.raw, SavedFile.flags(of: source), UInt32(source.nodeCount), UInt32(source.identifierCount),
                       UInt32(source.symbolCount), source.externalModuleIndicator.raw, source.commonJSModuleIndicator.raw,
                       source.globalExports.raw] { words.add(number) }
        words.add(file.metaData.packageJsonType)
        words.add(file.metaData.packageJsonDirectory)
        words.add(file.metaData.impliedNodeFormat.raw)
        for list in lists {
            words.add(list.start)
            words.add(list.count)
        }
        words.add(package ?? PackageID())
        words.add(library ?? "")
        words.moveEnd(SavedLayout.File.count, from: first, to: start)
    }

    private mutating func number(of reference: ProgramFile.Reference) -> Int {
        if let known = numbers[reference.key] { return known }
        let number = files.count + loose.count
        numbers[reference.key] = number
        loose.append(reference)
        return number
    }

    private mutating func describe(_ key: ProgramFile.ResolutionKey, _ module: ResolvedModule) {
        words.add(key.name)
        words.add(key.mode.raw)
        words.add(module.fileName)
        words.add(module.fileExtension)
        words.add((module.isExternalLibrary ? 1 : 0) | (module.usesTSExtension ? 2 : 0) as UInt32)
        words.add(module.alternateResult)
        words.add(module.packageName)
        words.add(module.linkName)
        words.add(module.package)
        words.add(key.name.isInterned && key.name.raw < UInt32(header.heapEnd >> 2) ? key.name.raw : 0)
    }

    // MARK: The file

    /// Writes to another name first, so that nobody ever finds half a file.
    private mutating func write(_ path: String) -> Bool {
        let temporary = "\(path).\(getpid())"
        let file = Darwin.open(temporary, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        guard file >= 0 else { return false }
        let page = Int(Heap.pageBytes)
        let texts = InternTable.shared.saved(upTo: UInt32(header.heapEnd >> 2))
        header.heap = page
        header.texts = header.heap + header.heapEnd - page
        header.words = header.texts + texts.count * 8
        header.strings = header.words + words.words.count * 4
        header.totalBytes = header.strings + words.strings.count

        let isWritten = withUnsafeBytes(of: header) { Self.put($0, file, at: 0) }
            && Self.put(UnsafeRawBufferPointer(start: UnsafeRawPointer(bitPattern: Heap.base + Heap.pageBytes), count: header.heapEnd - page),
                        file, at: header.heap)
            && texts.withUnsafeBytes { Self.put($0, file, at: header.texts) }
            && words.words.withUnsafeBytes { Self.put($0, file, at: header.words) }
            && words.strings.withUnsafeBytes { Self.put($0, file, at: header.strings) }
        close(file)
        if isWritten, rename(temporary, path) == 0 { return true }
        unlink(temporary)
        return false
    }

    private static func put(_ bytes: UnsafeRawBufferPointer, _ file: Int32, at offset: Int) -> Bool {
        var written = 0
        while written < bytes.count {
            let count = pwrite(file, bytes.baseAddress! + written, min(bytes.count - written, 1 << 30), off_t(offset + written))
            if count <= 0 { return false }
            written += count
        }
        return true
    }
}
