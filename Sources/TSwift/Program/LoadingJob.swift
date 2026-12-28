import Darwin

/// The files of a program on their way from disk to tree. A few threads read while the others parse and bind
/// what is ready, and look up what it refers to.
final class LoadingJob: @unchecked Sendable {
    private static let readerLimit = 4

    private let loader: ProgramLoader
    private let resolver: ModuleResolver
    private let memory: ProgramMemory

    private var mutex = pthread_mutex_t()
    private var changed = pthread_cond_t()
    // Guarded by the mutex.
    /// The numbers of all files that were referred to so far.
    private var numbers: PathMap<Int> = [:]
    private var unread: [ProgramFile.Reference] = []
    private var unparsed: [(reference: ProgramFile.Reference, text: SourceText)] = []
    private var readers = 0
    private var parsers = 0
    private var waiting = 0
    /// By their numbers. Nothing for those that cannot be read.
    private(set) var files: [ProgramFile?] = []
    private(set) var problems: Set<ResolutionProblem> = []

    init(_ loader: ProgramLoader, _ resolver: ModuleResolver, _ memory: ProgramMemory) {
        self.loader = loader
        self.resolver = resolver
        self.memory = memory
        if let saved = loader.saved { prepare(saved) }
        pthread_mutex_init(&mutex, nil)
        pthread_cond_init(&changed, nil)
    }

    /// Saved files have the first numbers, and need no work. What they refer to outside of them comes next.
    private func prepare(_ saved: SavedProgram) {
        numbers.reserveCapacity(saved.fileCount + 1000)
        for number in 0..<saved.fileCount { numbers[saved.file(number).key] = number }
        files = Array(repeating: nil, count: saved.fileCount)
        var loose = saved.looseReferences
        number(&loose)
    }

    deinit {
        pthread_mutex_destroy(&mutex)
        pthread_cond_destroy(&changed)
    }

    private enum Step {
        case read(ProgramFile.Reference)
        case parse(ProgramFile.Reference, SourceText)
        case stop
    }

    /// The work of one thread, until there is nothing left to load.
    func run() {
        let cache = TextCache()
        defer { cache.deallocate() }
        while true {
            switch next() {
            case .read(let reference): read(reference)
            case .parse(let reference, let text): finish(reference, load(reference, text, cache))
            case .stop: return
            }
        }
    }

    /// Adds files to load, and gives every reference the number of its file.
    func add(_ references: inout [ProgramFile.Reference]) {
        pthread_mutex_lock(&mutex)
        number(&references)
        unlockAndWake()
    }

    private func number(_ references: inout [ProgramFile.Reference]) {
        var known: [ProgramFile] = []
        number(&references, &known)
        while let file = known.popLast() {
            problems.formUnion(Self.problems(of: file))
            number(&file.references, &known)
        }
    }

    /// Adds files that are loaded already to `known`. The rest has to be read.
    private func number(_ references: inout [ProgramFile.Reference], _ known: inout [ProgramFile]) {
        for index in references.indices {
            if let output = loader.references?.output(of: references[index].path) { references[index].redirect(to: output) }
            // Of the many copies of a path, only the first one stays.
            if let known = numbers.index(forKey: references[index].key) {
                references[index].refer(to: numbers[known].key, number: numbers[known].value)
                continue
            }
            let next = files.count
            references[index].number = next
            numbers[references[index].key] = next
            let file = loader.known.isEmpty ? nil : loader.known[references[index].key]
            files.append(file)
            if let file { known.append(file) } else { unread.append(references[index]) }
        }
    }

    private func unlockAndWake() {
        let wake = waiting > 0
        pthread_mutex_unlock(&mutex)
        if wake { pthread_cond_broadcast(&changed) }
    }

    private func next() -> Step {
        pthread_mutex_lock(&mutex)
        defer { pthread_mutex_unlock(&mutex) }
        while true {
            if readers < Self.readerLimit, let reference = unread.popLast() {
                readers += 1
                return .read(reference)
            }
            if let file = unparsed.popLast() {
                parsers += 1
                return .parse(file.reference, file.text)
            }
            // A file that is being parsed may still bring in others.
            if unread.isEmpty, readers == 0, parsers == 0 {
                pthread_cond_broadcast(&changed)
                return .stop
            }
            waiting += 1
            pthread_cond_wait(&changed, &mutex)
            waiting -= 1
        }
    }

    private func read(_ reference: ProgramFile.Reference) {
        let isCached = reference.library != nil && !reference.isReplaced && loader.libraryCache?[reference.path] != nil
        let text = isCached ? SourceText("") : loader.fileSystem.read(reference.path)
        pthread_mutex_lock(&mutex)
        if let text { unparsed.append((reference, text)) }
        readers -= 1
        unlockAndWake()
    }

    private static func problems(of file: ProgramFile) -> [ResolutionProblem] {
        [file.modules, file.typeReferences].joined().flatMap(\.value.problems)
    }

    private func finish(_ reference: ProgramFile.Reference, _ file: ProgramFile) {
        let found = Self.problems(of: file)
        pthread_mutex_lock(&mutex)
        files[reference.number] = file
        problems.formUnion(found)
        parsers -= 1
        number(&file.references)
        unlockAndWake()
    }

    // MARK: One file

    func load(_ reference: ProgramFile.Reference, _ text: SourceText, _ cache: TextCache) -> ProgramFile {
        let isLibrary = reference.library != nil
        // Library files are all scripts.
        let metaData = isLibrary && !reference.isReplaced ? SourceFileMetaData(impliedNodeFormat: .commonJS) : metaData(of: reference.path)
        let source = isLibrary && !reference.isReplaced ? library(reference.path, text, cache) : parse(reference.path, text, metaData, cache)
        let file = ProgramFile(source, metaData: metaData, isLibrary: isLibrary)
        var finder = ReferenceFinder(file: file, loader: loader, resolver: resolver, memory: memory)
        finder.find()
        return file
    }

    private func library(_ path: String, _ text: SourceText, _ cache: TextCache) -> SourceFile {
        guard let shared = loader.libraryCache else { return parse(path, text, SourceFileMetaData(), cache) }
        return shared[path] ?? shared.add(parse(path, text, SourceFileMetaData(), cache), at: path)
    }

    private func parse(_ path: String, _ text: SourceText, _ metaData: SourceFileMetaData, _ cache: TextCache) -> SourceFile {
        let format = ModuleFormat(options: loader.options, fileName: Text(path), metaData: metaData)
        let options = ParseOptions(fileName: path, jsxMakesModule: format.jsxMakesModule, isAlwaysModule: format.isAlwaysModule)
        let file = SourceFile.parse(text, options: options, scriptKind: ParseOptions.scriptKind(of: path), cache: cache)
        if loader.isForSaving || !file.canBeBoundLate { Binder.bind(file, cache: cache) }
        FileTable.add(file)
        return file
    }

    private func metaData(of path: String) -> SourceFileMetaData {
        let name = Text(path)
        let scope = resolver.packageScope(of: path)
        let resolution = loader.options.getModuleResolutionKind()
        let saysItself = name.hasExtension(among: [FileExtension.mts, FileExtension.cts, FileExtension.mjs, FileExtension.cjs])
        let counts = !saysItself && resolution >= .node16 && resolution <= .nodeNext || Path.isInPackages(path)
        let type = counts ? Text(scope?.type ?? "") : .none
        return SourceFileMetaData(packageJsonType: type, packageJsonDirectory: Text(scope?.directory ?? ""),
                                  impliedNodeFormat: ModuleFormat.implied(by: name, packageType: type))
    }
}
